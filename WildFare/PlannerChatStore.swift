import Foundation
import Observation

/// The planner conversation: what has been said, the answer being written, and whether the
/// server can answer at all. One conversation is kept, on this device, until "New chat".
@MainActor
@Observable
final class PlannerChatStore {
    static let shared = PlannerChatStore()

    enum Availability: Equatable {
        case unknown
        case checking
        case ready(PlannerStatus)
        /// The server could not be asked, or has no planner.
        case unreachable(String)
    }

    private(set) var messages: [PlannerMessage] = []
    private(set) var isAnswering = false
    private(set) var availability = Availability.unknown

    @ObservationIgnored private var nextCardId = 1
    @ObservationIgnored private var answering: Task<Void, Never>?
    @ObservationIgnored private var checkedServer: URL?
    @ObservationIgnored private let file: URL?

    init(file: URL? = PlannerChatStore.defaultFile) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(PlannerConversation.self, from: data) else { return }
        messages = saved.messages
        nextCardId = max(saved.nextCardId, (saved.messages.flatMap(\.cards).map(\.id).max() ?? 0) + 1)
        // An answer that was being written when the app closed never finished.
        for index in messages.indices {
            for activity in messages[index].activities.indices { messages[index].activities[activity].running = false }
        }
    }

    private nonisolated static var defaultFile: URL? {
        try? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("planner-chat.json")
    }

    // MARK: What the screen asks

    /// The status the server last gave, when it gave one.
    var status: PlannerStatus? {
        if case .ready(let status) = availability { return status }
        return nil
    }

    /// Why a question cannot be sent right now, or nil when it can.
    var blockedReason: String? {
        switch availability {
        case .unknown, .checking:
            return nil
        case .unreachable(let message):
            return message
        case .ready(let status):
            if !status.enabled { return status.reason ?? "Ask is not set up on the server." }
            if status.remainingToday == 0 { return status.reason ?? "Today's questions are used up." }
            return nil
        }
    }

    var isSetUp: Bool { status?.enabled == true }

    // MARK: Status

    /// Asks the server whether the planner is set up and what is left today.
    func refreshStatus(deviceId: String) async {
        let server = AppConfig.baseURL
        if status == nil || checkedServer != server { availability = .checking }
        do {
            let latest = try await APIClient(baseURL: server).plannerStatus(deviceId: deviceId)
            availability = .ready(latest)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            // An older server answers "Route not found", which is the plain truth here too.
            availability = .unreachable(APIError.describe(error))
        }
        checkedServer = server
    }

    // MARK: Asking

    func send(_ text: String, home: String?, deviceId: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering else { return }
        messages.append(PlannerMessage(role: .user, text: question))
        let history = messages
        messages.append(PlannerMessage(role: .assistant, text: ""))
        isAnswering = true
        save()
        answering = Task { [weak self] in
            await self?.answer(history: history, home: home, deviceId: deviceId)
        }
    }

    /// Stops the answer being written. What has arrived stays.
    func stop() {
        answering?.cancel()
    }

    func newChat() {
        answering?.cancel()
        answering = nil
        isAnswering = false
        messages = []
        save()
    }

    private func answer(history: [PlannerMessage], home: String?, deviceId: String) async {
        let id = messages.last?.id
        var ended = false
        var failure: String?
        var cancelled = false
        do {
            let stream = try APIClient(baseURL: AppConfig.baseURL).plannerChat(messages: history, home: home, deviceId: deviceId, discountDen: DiscountDen.shared.isMember)
            for try await line in stream {
                if line.type == "done" || line.type == "error" { ended = true }
                apply(line, to: id)
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError {
                cancelled = true
            } else {
                failure = APIError.describe(error)
            }
        }
        if Task.isCancelled { cancelled = true }

        // "New chat" may have cleared the conversation while this was running.
        if let index = messages.firstIndex(where: { $0.id == id }) {
            for activity in messages[index].activities.indices where messages[index].activities[activity].running {
                messages[index].activities[activity].running = false
            }
            if cancelled {
                messages[index].stopped = true
            } else if let failure {
                messages[index].failure = failure
            } else if !ended {
                messages[index].failure = "The connection closed before the answer finished."
            }
            isAnswering = false
            save()
        }
        // A refusal for a limit or a missing key changes what the status says.
        if !cancelled { await refreshStatus(deviceId: deviceId) }
    }

    private func apply(_ line: PlannerLine, to id: UUID?) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        switch line.type {
        case "text":
            messages[index].text += line.delta ?? ""
        case "tool":
            guard let toolId = line.id else { return }
            let running = line.state != "done"
            if let existing = messages[index].activities.firstIndex(where: { $0.id == toolId }) {
                messages[index].activities[existing].running = running
                messages[index].activities[existing].summary = line.summary
                messages[index].activities[existing].ok = line.ok
                if let label = line.label { messages[index].activities[existing].label = label }
            } else {
                messages[index].activities.append(PlannerActivity(
                    id: toolId, label: line.label ?? "Searching", summary: line.summary, ok: line.ok, running: running
                ))
            }
        case "flights":
            for raw in line.flights ?? [] {
                guard let card = PlannerFlightCard(id: nextCardId, adults: line.adults ?? 1, raw: raw) else { continue }
                // The same flight found by two searches is one card.
                if messages[index].cards.contains(where: { $0.kind == card.kind }) { continue }
                nextCardId += 1
                messages[index].cards.append(card)
            }
        case "done":
            messages[index].truncated = line.truncated == true
            if case .ready(let current) = availability, let remaining = line.remainingToday {
                availability = .ready(PlannerStatus(
                    enabled: current.enabled, model: current.model, remainingToday: remaining,
                    dailyLimit: line.dailyLimit ?? current.dailyLimit, budgetReached: current.budgetReached,
                    reason: remaining == 0 ? current.reason : nil
                ))
            }
        case "error":
            messages[index].failure = line.error?.message ?? "This answer could not be finished."
        default:
            break
        }
    }

    // MARK: Keeping it

    private func save() {
        guard let file else { return }
        let conversation = PlannerConversation(messages: messages, nextCardId: nextCardId)
        guard let data = try? JSONEncoder().encode(conversation) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
