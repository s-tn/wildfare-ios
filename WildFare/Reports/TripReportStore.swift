import Foundation
import Observation
import SwiftUI

/// The trip report screen's data: the latest report, earlier ones, the schedule, and a manual run.
@MainActor
@Observable
final class TripReportStore {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var latest: TripReport?
    private(set) var history: [TripReportSummary] = []
    private(set) var settings: TripReportSettings?
    /// Why the last look for newer reports failed, while the ones already here stay on screen.
    private(set) var refreshFailure: String?

    private(set) var isRunning = false
    /// What the server is doing during a manual run, in plain words.
    private(set) var progress: String?
    private(set) var runFailure: String?

    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// The server the reports here came from. Another server has its own.
    @ObservationIgnored private var server: URL?

    private var client: APIClient { APIClient(baseURL: AppConfig.baseURL) }

    func load(deviceId: String) async {
        let client = self.client
        if server != client.baseURL {
            if server != nil { cancelRun() }
            server = client.baseURL
            (latest, history, settings, runFailure) = (nil, [], nil, nil)
        }
        if latest == nil && settings == nil { phase = .loading }
        do {
            async let fetchedSettings = client.tripReportSettings(deviceId: deviceId)
            async let fetchedLatest = client.latestTripReport(deviceId: deviceId)
            async let fetchedHistory = client.tripReportHistory(deviceId: deviceId)
            let (newSettings, newLatest, newHistory) = try await (fetchedSettings, fetchedLatest, fetchedHistory)
            guard server == client.baseURL else { return }
            settings = newSettings
            // A newer report makes an old failed run beside the point.
            if newLatest?.id != latest?.id { runFailure = nil }
            latest = newLatest
            history = newHistory
            refreshFailure = nil
            phase = .loaded
        } catch {
            if error is CancellationError { return }
            if let urlError = error as? URLError, urlError.code == .cancelled { return }
            guard server == client.baseURL else { return }
            if settings == nil {
                phase = .failed(APIError.describe(error))
            } else {
                refreshFailure = "Couldn't look for newer reports. \(APIError.describe(error))"
            }
        }
    }

    /// Asks the server for a report now and shows it when it arrives.
    /// Until a schedule has been saved the server would look at its own default airport, so the
    /// first run saves one (switched off) that leaves from `homeAirport`.
    func runNow(deviceId: String, homeAirport: String) {
        guard !isRunning else { return }
        isRunning = true
        runFailure = nil
        progress = "Starting…"
        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Asked again now: a schedule saved since the last look must not be written over.
                let current = try await self.client.tripReportSettings(deviceId: deviceId)
                try Task.checkCancellation()
                self.settings = current
                if !current.saved {
                    var schedule = current.schedule
                    schedule.enabled = false
                    schedule.origins = [homeAirport]
                    schedule.timeZone = TimeZone.current.identifier
                    self.settings = try await self.client.saveTripReportSettings(deviceId: deviceId, schedule: schedule)
                }
                for try await line in self.client.runTripReport(deviceId: deviceId) {
                    if Task.isCancelled { break }
                    switch line.type {
                    case "progress":
                        self.progress = Self.describe(line)
                    case "report":
                        if let report = line.report {
                            self.latest = report
                            self.phase = .loaded
                        }
                    case "error":
                        self.runFailure = line.error?.message ?? "The report couldn't be made."
                    default:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled { self.runFailure = APIError.describe(error) }
            }
            // A stopped run has been cleared away already, and another may have begun since.
            guard !Task.isCancelled else { return }
            self.isRunning = false
            self.progress = nil
            // Picks up the new entry in the list and the runs left today.
            await self.load(deviceId: deviceId)
        }
    }

    /// Closes the request, which also stops the server's searches.
    func cancelRun() {
        runTask?.cancel()
        runTask = nil
        isRunning = false
        progress = nil
    }

    private static func describe(_ line: TripReportLine) -> String {
        switch line.step {
        case "queued":
            return "Waiting for the server…"
        case "search":
            let place = line.origin.map { "from \(Airports.city($0))" } ?? ""
            let day = line.date.map { "for \(TripReportDate.dayLabel($0))" } ?? ""
            let count = (line.done != nil && line.total != nil) ? "Search \((line.done ?? 0) + 1) of \(line.total ?? 1)" : "Searching"
            return [count, place, day].filter { !$0.isEmpty }.joined(separator: " ") + "…"
        case "writing":
            return "Writing the report…"
        default:
            return "Working…"
        }
    }
}

// MARK: - Opening a report from its notification

/// Holds a tapped report notification until the app shows it.
///
/// The server's push for a scheduled report carries `kind: "report"` and the report's id (as
/// `reportId` when the server sends it, otherwise as `alertId`). The notification delegate
/// hands the payload to `handle(_:)`; `tripReportNotifications()` then presents the report.
@MainActor
@Observable
final class TripReportLink {
    static let shared = TripReportLink()

    struct Request: Identifiable, Equatable {
        let id = UUID()
        let reportId: String
    }

    var request: Request?
    /// A report asked for while Settings was up. Two sheets can't be shown at once, so this
    /// waits until Settings has gone, then becomes `request`.
    var held: Request?

    private init() {}

    func show(_ request: Request) {
        if AppNavigator.shared.settingsOpen {
            held = request
            AppNavigator.shared.settingsOpen = false
        } else {
            self.request = request
        }
    }

    /// Drops any report waiting to be shown, for a route that takes the screen instead.
    func clear() {
        request = nil
        held = nil
    }

    /// Called once Settings has gone.
    func releaseHeld() {
        guard let held else { return }
        self.held = nil
        request = held
    }

    /// Call with a tapped notification's `userInfo`. Resolves true when it was a trip report,
    /// in which case the app has been asked to show it and nothing else should handle the tap.
    nonisolated static func handle(_ userInfo: [AnyHashable: Any]) async -> Bool {
        guard userInfo["kind"] as? String == "report" else { return false }
        let id = (userInfo["reportId"] as? String) ?? (userInfo["alertId"] as? String)
        await MainActor.run {
            // Straight to the report itself; the list only when the notification named none.
            if let id { shared.show(Request(reportId: id)) } else { AppNavigator.shared.openReports() }
        }
        return true
    }
}

private struct TripReportNotifications: ViewModifier {
    @State private var link = TripReportLink.shared

    func body(content: Content) -> some View {
        content.sheet(item: $link.request) { request in
            NavigationStack {
                TripReportDetailView(reportId: request.reportId) { link.request = nil }
            }
            // Hangs off the tab bar, which wears the ink; inside, the system tint as on every screen.
            .tint(Theme.tint)
        }
    }
}

extension View {
    /// Presents the trip report when its notification is tapped. Attach once, inside the
    /// views that carry the app's environment (`AlertsStore`, `SavedStore`).
    func tripReportNotifications() -> some View {
        modifier(TripReportNotifications())
    }
}
