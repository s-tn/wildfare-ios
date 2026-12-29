import Observation
import SwiftUI
import UIKit

/// One flight as the shared page shows it: numbers, airports and times, and nothing else of the trip.
struct SharedFlight: Codable, Hashable {
    var numbers: [String]
    var from: String
    var to: String
    var leavesAtMs: Int
    var landsAtMs: Int

    init(numbers: [String], from: String, to: String, leaves: Date, lands: Date) {
        // Without a number the page still shows the flight, only not how it is doing.
        let known = numbers.allSatisfy { $0.wholeMatch(of: /F9[0-9]{1,4}/) != nil }
        self.numbers = known && numbers.count <= 4 ? numbers : []
        self.from = from
        self.to = to
        leavesAtMs = Int((leaves.timeIntervalSince1970 * 1000).rounded())
        landsAtMs = Int((lands.timeIntervalSince1970 * 1000).rounded())
    }

    var lands: Date { Date(timeIntervalSince1970: Double(landsAtMs) / 1000) }
}

extension BookedLeg {
    /// Empty when its times were never known, as for one booked from a notification.
    var sharedFlights: [SharedFlight] {
        let hops = allHops
        if !hops.isEmpty {
            return hops.map { SharedFlight(numbers: [$0.number], from: $0.origin, to: $0.destination, leaves: $0.leaves, lands: $0.lands) }
        }
        guard let leaves, let lands, lands > leaves else { return [] }
        return [SharedFlight(numbers: flightNumbers, from: origin, to: destination, leaves: leaves, lands: lands)]
    }
}

extension BookedTrip {
    var sharedFlights: [SharedFlight] { (out + home).flatMap(\.sharedFlights) }
    var canBeShared: Bool { sharedFlights.contains { $0.lands > .now } }
    /// A flight whose times are not known is not on the page.
    var sharesOnlyPart: Bool { (out + home).contains { $0.sharedFlights.isEmpty } }
}

/// A trip's public web page.
struct TripShareLink: Decodable {
    /// "/r/t/…" on the flight server.
    let path: String
    let expiresAt: String
}

extension APIClient {
    private struct TripShareAnswer: Decodable { let share: TripShareLink? }

    private struct TripShareBody: Encodable {
        let deviceId: String
        let tripId: String
        let flights: [SharedFlight]
    }

    /// Shares a trip, or with `update` changes the page of one that is shared already. The server
    /// answers "not found" to an update of a share that has ended, and does not start it again.
    func shareTrip(deviceId: String, tripId: UUID, flights: [SharedFlight], update: Bool) async throws -> TripShareLink {
        let body = try JSONEncoder().encode(TripShareBody(deviceId: deviceId, tripId: tripId.uuidString, flights: flights))
        let answer: TripShareAnswer = try await send(update ? "PUT" : "POST", "v1/trip-share", body: body)
        guard let share = answer.share else { throw APIError.unexpectedResponse }
        return share
    }

    func stopSharingTrip(deviceId: String, tripId: UUID) async throws {
        let _: TripShareAnswer = try await send("DELETE", "v1/trip-share", query: [
            URLQueryItem(name: "deviceId", value: deviceId),
            URLQueryItem(name: "tripId", value: tripId.uuidString),
        ])
    }
}

/// Which trips are shared. A trip stays listed here until the server has said its page is gone.
@MainActor
@Observable
final class TripShareStore {
    static let shared = TripShareStore()

    struct Share: Codable, Equatable {
        /// The server the page is on, which need not be the one in Settings now.
        var server: URL
        var path: String
        var expires: Date
        /// What the page shows.
        var flights: [SharedFlight]
        /// The traveller wants it gone, and the server has not confirmed that yet.
        var stopping = false
        /// For naming it once the trip itself has been removed.
        var destination: String

        var url: URL? { URL(string: path, relativeTo: server)?.absoluteURL }

        var isOnCurrentServer: Bool {
            let current = AppConfig.baseURL
            return (server.scheme, server.host()?.lowercased(), server.port) == (current.scheme, current.host()?.lowercased(), current.port)
        }
    }

    private(set) var shares: [BookedTrip.ID: Share] = [:]
    /// Why the last change to a page did not get through.
    private(set) var problems: [BookedTrip.ID: String] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lastJob: Task<Void, Never>?
    private static let key = "tripShares"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shares = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([UUID: Share].self, from: $0) } ?? [:]
    }

    private func set(_ share: Share?, for id: BookedTrip.ID) {
        guard shares[id] != share else { return }
        shares[id] = share
        defaults.set(try? JSONEncoder().encode(shares), forKey: Self.key)
    }

    /// Pages of trips that are no longer in the app.
    var leftOver: [(id: BookedTrip.ID, share: Share)] {
        shares.filter { TripStore.shared.trip($0.key) == nil && $0.value.expires > .now }
            .map { ($0.key, $0.value) }
            .sorted { $0.share.expires < $1.share.expires }
    }

    /// One change at a time, so an update can't overtake a stop.
    private func inOrder<Value: Sendable>(_ job: @escaping @MainActor () async -> Value) async -> Value {
        let previous = lastJob
        let task = Task { @MainActor in
            await previous?.value
            return await job()
        }
        lastJob = Task { _ = await task.value }
        return await task.value
    }

    /// Makes the trip's page. Returns its address, or leaves the reason in `problems`.
    func share(_ id: BookedTrip.ID) async -> URL? {
        await inOrder {
            guard let trip = TripStore.shared.trip(id) else { return nil }
            self.problems[id] = nil
            let server = AppConfig.baseURL
            let flights = trip.sharedFlights
            do {
                let link = try await APIClient(baseURL: server).shareTrip(deviceId: AlertsStore.shared.deviceId, tripId: id, flights: flights, update: false)
                let share = Share(server: server, path: link.path, expires: self.expiry(link, flights), flights: flights, destination: trip.destination)
                self.set(share, for: id)
                return share.url
            } catch {
                self.problems[id] = "Couldn't share this trip. \(APIError.describe(error))"
                return nil
            }
        }
    }

    /// Takes the page down. False when the server has not confirmed it; it is then tried again later,
    /// and `problems` says why.
    @discardableResult
    func stop(_ id: BookedTrip.ID) async -> Bool {
        if var share = shares[id] {
            share.stopping = true
            set(share, for: id)
        }
        return await inOrder { await self.end(id) }
    }

    private func end(_ id: BookedTrip.ID) async -> Bool {
        guard let share = shares[id] else { return true }
        if share.expires <= .now {
            forget(id)
            return true
        }
        // The access token in Settings is for the server in Settings, so it is not sent to another one.
        guard share.isOnCurrentServer else {
            problems[id] = "The link is on \(share.server.host() ?? "another server"), and the app now uses a different server. Change it back in Settings, under the gear on Explore, to stop sharing."
            return false
        }
        do {
            try await APIClient(baseURL: share.server).stopSharingTrip(deviceId: AlertsStore.shared.deviceId, tripId: id)
            forget(id)
            return true
        } catch {
            problems[id] = "Couldn't stop sharing, so the link may still work. \(APIError.describe(error))"
            return false
        }
    }

    private func forget(_ id: BookedTrip.ID) {
        set(nil, for: id)
        problems[id] = nil
    }

    private func expiry(_ link: TripShareLink, _ flights: [SharedFlight]) -> Date {
        TripReportDate.parse(link.expiresAt) ?? (flights.map(\.lands).max() ?? .now).addingTimeInterval(86_400)
    }

    /// Brings the pages in line with the trips: changed ones are updated, those of removed trips and
    /// those that could not be stopped earlier are taken down. Runs when a trip changes and with every
    /// refresh of the alerts.
    func sync() async {
        await inOrder {
            for id in Array(self.shares.keys) {
                guard let share = self.shares[id] else { continue }
                let trip = TripStore.shared.trip(id)
                let flights = trip?.sharedFlights ?? []
                if share.stopping || flights.isEmpty || share.expires <= .now {
                    _ = await self.end(id)
                } else if flights != share.flights {
                    await self.update(id, share, flights)
                } else if self.problems[id] != nil {
                    self.problems[id] = nil
                }
            }
        }
    }

    private func update(_ id: BookedTrip.ID, _ share: Share, _ flights: [SharedFlight]) async {
        guard share.isOnCurrentServer else {
            problems[id] = "The shared page still shows the flights from before: it is on \(share.server.host() ?? "another server"), and the app now uses a different server."
            return
        }
        do {
            let link = try await APIClient(baseURL: share.server).shareTrip(deviceId: AlertsStore.shared.deviceId, tripId: id, flights: flights, update: true)
            // Stop may have been tapped while this was on its way.
            var changed = shares[id] ?? share
            changed.path = link.path
            changed.expires = expiry(link, flights)
            changed.flights = flights
            set(changed, for: id)
            problems[id] = nil
        } catch APIError.notFound {
            forget(id)
        } catch {
            problems[id] = "The shared page still shows the flights from before. \(APIError.describe(error))"
        }
    }
}

// MARK: - On the trip

/// Share, and once shared, that it is and how to stop.
struct TripShareSection: View {
    let trip: BookedTrip

    private struct Outgoing: Identifiable {
        let url: URL
        var id: URL { url }
    }

    @State private var store = TripShareStore.shared
    @State private var outgoing: Outgoing?
    @State private var working = false

    var body: some View {
        let flights = trip.sharedFlights
        let share = store.shares[trip.id].flatMap { $0.expires > .now ? $0 : nil }
        if share != nil || !trip.isPast() {
            SkySection(share == nil ? "Share" : "Shared") {
                // One row, so the sheet belongs to something that stays.
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(share))
                        .font(.serif(.title3))
                        .foregroundStyle(Theme.ink)
                    Text(explanation(share, flights))
                        .aside(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .sheet(item: $outgoing) { item in
                    SystemShareSheet(url: item.url)
                        .presentationDetents([.medium, .large])
                        .ignoresSafeArea()
                }

                if let share {
                    if let url = share.url, !share.stopping {
                        Button { outgoing = Outgoing(url: url) } label: {
                            Label("Send the link", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button { run { await store.stop(trip.id) } } label: {
                        Label(working ? "One moment…" : share.stopping ? "Try again to stop sharing" : "Stop sharing", systemImage: "xmark")
                            .foregroundStyle(Theme.warning)
                    }
                    .disabled(working)
                } else if trip.canBeShared {
                    Button {
                        run { if let url = await store.share(trip.id) { outgoing = Outgoing(url: url) } }
                    } label: {
                        Label(working ? "Making the link…" : "Share this trip", systemImage: "square.and.arrow.up")
                    }
                    .disabled(working)
                }

                if let problem = store.problems[trip.id] {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warning)
                }
            } footer: {
                if AppConfig.isLocal(share?.server ?? AppConfig.baseURL), share != nil || trip.canBeShared {
                    Text("This link opens only on your own network.")
                }
            }
        }
    }

    private func title(_ share: TripShareStore.Share?) -> String {
        guard let share else { return trip.canBeShared ? "Let someone follow along" : "Nothing to share yet" }
        return share.stopping ? "May still be shared" : "Anyone with the link can see these flights"
    }

    private func explanation(_ share: TripShareStore.Share?, _ flights: [SharedFlight]) -> String {
        let part = trip.sharesOnlyPart ? " Flights without known times are left out." : ""
        guard let share else {
            if flights.isEmpty { return "The times of these flights aren't known, so there is nothing to follow." }
            if !trip.canBeShared { return "The flights booked so far have landed. Once the way home is booked, you can share that." }
            return "Anyone with the link sees your flights and where the plane is, until a day after you land.\(part)"
        }
        if share.stopping { return "The server hasn't confirmed that the page is gone." }
        return "The page goes away \(share.expires.formatted(date: .abbreviated, time: .shortened)), or when you stop sharing.\(part)"
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        guard !working else { return }
        working = true
        Task {
            await action()
            working = false
        }
    }
}

/// Pages that are still up for trips already removed here.
struct LeftOverSharesSection: View {
    @State private var store = TripShareStore.shared
    @State private var working = false

    var body: some View {
        let leftOver = store.leftOver
        if !leftOver.isEmpty {
            SkySection("Still shared") {
                ForEach(leftOver, id: \.id) { id, share in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The trip to \(Airports.city(share.destination)) you removed")
                            .font(.serif(.title3))
                            .foregroundStyle(Theme.ink)
                        Text(store.problems[id] ?? "Its link may still work until \(share.expires.formatted(date: .abbreviated, time: .shortened)).")
                            .aside(.subheadline, color: Theme.warning)
                        Button(working ? "One moment…" : "Stop sharing") {
                            working = true
                            Task {
                                await store.stop(id)
                                working = false
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .disabled(working)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

/// The system's own share sheet. `ShareLink` needs the address before the tap; this one is made by it.
private struct SystemShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
