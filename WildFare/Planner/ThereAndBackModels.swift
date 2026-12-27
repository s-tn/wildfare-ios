import Observation
import SwiftUI

/// One line of the there-and-back stream.
struct ThereAndBackLine: Decodable, Sendable {
    /// What the server's record says about the flight home.
    struct Home: Decodable, Sendable {
        /// How the route home turned out on past days. Its `probability` is nil until three
        /// days are on record.
        let history: OutlookHistory
        /// The record's most recent look at the day home itself, if it has one.
        let lastSeen: GoWildDaySummary?
    }

    let type: String
    let code: String?
    /// A live look at the day home will follow for this destination.
    let liveCheck: Bool?
    let out: GoWildDaySummary?
    let home: Home?
    let live: GoWildDaySummary?
    let error: APIErrorBody?
}

extension APIClient {
    /// Streams the there-and-back score: every destination with GoWild seats out on `out`, each
    /// with what is known about a seat home on `back`. One Anywhere search, then a few live
    /// checks, so it can take as long as a few searches.
    func thereAndBack(origin: String, out: Date, back: Date, adults: Int) -> AsyncThrowingStream<ThereAndBackLine, Error> {
        lines("GET", "v1/weekend/stream", query: [
            URLQueryItem(name: "origin", value: origin),
            URLQueryItem(name: "out", value: Fmt.apiDay.string(from: out)),
            URLQueryItem(name: "back", value: Fmt.apiDay.string(from: back)),
            URLQueryItem(name: "adults", value: String(adults)),
        ], as: ThereAndBackLine.self)
    }
}

/// One run of the there-and-back score.
@MainActor
@Observable
final class ThereAndBackStore {
    enum Phase: Equatable {
        case idle
        case loading
        case finished
        case failed(String)
    }

    /// Where the live look at the day home stands for one destination.
    enum LiveCheck: Equatable {
        /// Not one of the few the server checks live.
        case notChecked
        case pending
        case checked(GoWildDaySummary)
        case failed
    }

    struct Destination: Identifiable, Equatable {
        let code: String
        /// The day out, live.
        let out: GoWildDaySummary
        /// Past days on the route home.
        let history: OutlookHistory
        let lastSeen: GoWildDaySummary?
        var live: LiveCheck

        var id: String { code }
    }

    private(set) var phase: Phase = .idle
    /// Cheapest fare out first, as the server sends them.
    private(set) var destinations: [Destination] = []
    private(set) var finishedAt: Date?
    /// The run the current results belong to.
    private(set) var loadedKey: String?
    /// So the same question can be asked again.
    var attempt = 0

    /// Loads one score. Calling again with the same `key` after it finished does nothing, so
    /// coming back to the screen does not repeat the searches.
    func load(key: String, origin: String, out: Date, back: Date, adults: Int) async {
        if key == loadedKey, phase == .finished { return }
        loadedKey = key
        destinations = []
        finishedAt = nil
        phase = .loading

        var sawEnd = false
        do {
            let stream = APIClient(baseURL: AppConfig.baseURL)
                .thereAndBack(origin: origin, out: out, back: back, adults: adults)
            for try await line in stream {
                if Task.isCancelled { return }
                switch line.type {
                case "destination":
                    guard let code = line.code, let out = line.out, let home = line.home else { break }
                    destinations.append(Destination(
                        code: code,
                        out: out,
                        history: home.history,
                        lastSeen: home.lastSeen,
                        live: line.liveCheck == true ? .pending : .notChecked
                    ))
                case "home":
                    guard let index = destinations.firstIndex(where: { $0.code == line.code }) else { break }
                    destinations[index].live = line.live.map { .checked($0) } ?? .failed
                case "done":
                    sawEnd = true
                    settlePending()
                    phase = .finished
                case "error":
                    throw APIError.server(line.error?.message ?? "The search could not be completed.")
                default:
                    break
                }
            }
            // Newer inputs replaced this run, or the screen went away.
            if Task.isCancelled { return }
            if !sawEnd {
                settlePending()
                phase = .failed("The search ended before it was complete.")
            }
            finishedAt = .now
        } catch {
            if Task.isCancelled { return }
            settlePending()
            phase = .failed(APIError.describe(error))
            finishedAt = .now
        }
    }

    /// Live checks the server never got to are no longer coming, so they count as failed.
    private func settlePending() {
        for index in destinations.indices where destinations[index].live == .pending {
            destinations[index].live = .failed
        }
    }
}

/// What to say about the flight home for one destination, and how sure it is.
struct HomeVerdict {
    let headline: String
    let detail: String
    let tint: Color
    /// The live look at the day home is still running.
    let checking: Bool
    /// For ordering by the chance of a seat home: higher is better.
    let rank: Double
    /// The live look at the day home did not work.
    var failed = false

    init(_ destination: ThereAndBackStore.Destination, origin: String, weekday: String, onSale: Bool) {
        let history = destination.history

        // The estimate from the record, used unless a live look settles the question.
        let estimateHeadline: String
        let estimateDetail: String
        let estimateTint: Color
        let estimateRank: Double
        if let percent = history.percent {
            estimateHeadline = "\(percent)% likely home \(weekday)"
            estimateDetail = "From \(history.daysObserved) past days"
            estimateTint = DateGridFace.tint(percent: percent)
            estimateRank = Double(percent) / 100
        } else {
            estimateHeadline = "No odds home yet"
            estimateDetail = history.daysObserved == 0 ? "" : "Seats on \(history.daysWithSeats) of \(history.daysObserved) past days"
            estimateTint = .secondary
            estimateRank = -0.5
        }

        switch destination.live {
        case .checked(let live) where !live.scheduled:
            headline = "No flight home \(weekday)"
            detail = ""
            tint = Theme.warning
            checking = false
            rank = -1
        case .checked(let live) where live.hasSeats:
            headline = "Seats home now"
            detail = "\(live.openText.prefix(1).uppercased())\(live.openText.dropFirst())"
            tint = Theme.ember
            checking = false
            rank = 2
        case .checked where onSale:
            headline = "No seats home now"
            detail = ""
            tint = Theme.muted
            checking = false
            rank = -0.75
        case .checked:
            headline = estimateHeadline
            detail = estimateDetail
            tint = estimateTint
            checking = false
            rank = estimateRank
        case .pending:
            headline = estimateHeadline
            detail = estimateDetail
            tint = estimateTint
            checking = true
            rank = estimateRank
        case .failed, .notChecked:
            // What was last seen still helps when the live look fails.
            failed = destination.live == .failed
            if let seen = destination.lastSeen, seen.hasSeats {
                let when = seen.checked.map { " " + $0.formatted(.relative(presentation: .named)) } ?? ""
                headline = "Seats home when last seen"
                detail = "\(seen.openText.prefix(1).uppercased())\(seen.openText.dropFirst()), seen\(when)"
                tint = Theme.ember
                rank = 1.5
            } else {
                headline = estimateHeadline
                detail = estimateDetail
                tint = estimateTint
                rank = estimateRank
            }
            checking = false
        }
    }
}
