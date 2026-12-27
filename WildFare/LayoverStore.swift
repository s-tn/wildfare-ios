import Foundation
import Observation
import SwiftUI

/// Reads one research stream and holds what the screen shows: the window, the trace, the ideas.
@MainActor
@Observable
final class LayoverStore {
    enum Phase: Equatable {
        case idle
        case researching
        case finished
        case failed(LayoverFailure)
    }

    private(set) var phase = Phase.idle
    private(set) var plan: LayoverPlan?
    private(set) var trace = ResearchTrace()
    private(set) var ideas: [LayoverIdea] = []
    private(set) var summary: LayoverSummary?
    /// Why a saved answer is being shown in place of a new one, when that is the case.
    private(set) var notice: LayoverFailure?

    var isCached: Bool { plan?.cached == true }
    var isResearching: Bool { phase == .researching }

    func reset() {
        phase = .idle
        plan = nil
        trace = ResearchTrace()
        ideas = []
        summary = nil
        notice = nil
    }

    /// Runs one research to its end. Cancelling the surrounding task (leaving the screen)
    /// closes the request, and the server stops the research.
    func research(
        _ request: LayoverRequest,
        interests: Set<LayoverInterest>,
        checkedBag: Bool,
        fresh: Bool,
        deviceId: String,
        animated: Bool
    ) async {
        reset()
        phase = .researching
        var ended = false
        do {
            let stream = try APIClient(baseURL: AppConfig.baseURL).layoverIdeas(
                request, interests: interests, checkedBag: checkedBag, fresh: fresh, deviceId: deviceId
            )
            for try await event in stream {
                if case .done = event { ended = true }
                apply(event, animated: animated)
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError {
                trace.settle()
                phase = .idle
                return
            }
            trace.settle()
            if case .failed = phase { return }
            phase = .failed(LayoverFailure(code: "REQUEST", message: APIError.describe(error)))
            return
        }
        trace.settle()
        if Task.isCancelled {
            if phase == .researching { phase = .idle }
            return
        }
        if phase == .researching {
            phase = ended
                ? .finished
                : .failed(LayoverFailure(code: "DISCONNECTED", message: "The connection closed before the research finished."))
        }
    }

    private func apply(_ event: LayoverEvent, animated: Bool) {
        switch event {
        case .plan(let plan):
            self.plan = plan
        case .notice(let notice):
            self.notice = notice
        case .thinking:
            // Text is appended as it arrives, with no animation of its own.
            trace.apply(event)
        case .step, .search, .results, .page, .icons:
            // A saved answer arrives all at once, so it simply appears.
            if animated && !isCached {
                withAnimation(.easeOut(duration: 0.2)) { trace.apply(event) }
            } else {
                trace.apply(event)
            }
        case .idea(let idea):
            guard !ideas.contains(where: { $0.id == idea.id }) else { return }
            if animated && !isCached {
                withAnimation(.easeOut(duration: 0.25)) { ideas.append(idea) }
            } else {
                ideas.append(idea)
            }
        case .result(let summary):
            self.summary = summary
        case .done:
            phase = .finished
        case .error(let failure):
            // Ideas already shown stay on screen.
            phase = .failed(failure)
        case .unknown:
            break
        }
    }
}

/// Whether the server has research set up. The entry buttons are not shown at all when it does not.
@MainActor
@Observable
final class LayoverAvailability {
    static let shared = LayoverAvailability()

    private(set) var status: LayoverStatus?
    @ObservationIgnored private var checkedAt = Date.distantPast
    @ObservationIgnored private var checkedServer: URL?
    @ObservationIgnored private var checking = false

    /// What a research is and how many are left, under the button that starts one.
    var allowance: String {
        var parts: [String] = []
        if let status, status.enabled {
            if status.budgetReached == true {
                parts.append("No research left today. Saved answers still open.")
            } else if let left = status.remainingToday, let limit = status.perDevice {
                parts.append("\(left) of \(limit) left today.")
            }
        }
        return parts.joined(separator: " ")
    }

    var isEnabled: Bool { status?.enabled == true && checkedServer == AppConfig.baseURL }

    /// Asks the server at most once a minute, and again whenever the server address changes.
    /// Safe to call while a view is being drawn: it changes nothing until the answer is in.
    func refreshIfStale(deviceId: String?) {
        guard !checking else { return }
        if checkedServer == AppConfig.baseURL, Date.now.timeIntervalSince(checkedAt) < 60 { return }
        checking = true
        Task {
            await refresh(deviceId: deviceId)
        }
    }

    func refresh(deviceId: String?) async {
        let server = AppConfig.baseURL
        checking = true
        defer { checking = false }
        let latest = try? await APIClient(baseURL: server).layoverStatus(deviceId: deviceId)
        // Left or stopped while asking: no answer is not the same as off.
        guard !Task.isCancelled else { return }
        checkedServer = server
        checkedAt = .now
        // A server without this feature answers 404, which reads as not set up.
        if status != latest { status = latest }
    }
}
