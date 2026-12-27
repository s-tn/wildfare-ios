import SwiftUI

/// A chat with the trip planner. The server answers with an AI model that runs live flight
/// searches; the flights it found appear as cards under the answer that used them.
/// This is the Ask tab; other screens bring a question here through `AppNavigator.ask`.
struct PlannerChatView: View {
    @Environment(AlertsStore.self) private var alerts
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport

    @State private var store = PlannerChatStore.shared
    @State private var draft = ""
    @State private var showingPreferences = false
    @State private var selected: PlannerFlightCard?
    @FocusState private var typing: Bool

    private static let bottom = "planner-bottom"

    private var home: String? {
        let code = homeAirport.trimmingCharacters(in: .whitespaces).uppercased()
        return code.count == 3 ? code : nil
    }

    private var canSend: Bool {
        !store.isAnswering && store.blockedReason == nil
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: with guessed heights, jumping to the end can land past it on an empty page.
                VStack(alignment: .leading, spacing: 14) {
                    if store.messages.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.messages) { message in
                            PlannerMessageView(
                                message: message,
                                isWriting: store.isAnswering && message.id == store.messages.last?.id
                            ) { card in
                                typing = false
                                selected = card
                            }
                        }
                        if !store.isAnswering, store.blockedReason == nil, let last = store.messages.last, last.role == .assistant {
                            followUps(PlannerQuestions.followUps(after: last))
                        }
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(.horizontal)
                .padding(.top, 12)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            .onChange(of: store.messages.last) { _, _ in
                // Follow the answer as it is written.
                if store.isAnswering { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            .onChange(of: store.isAnswering) { _, answering in
                // Once written, it is read from its start, with its flights underneath.
                guard !answering, let last = store.messages.last, last.role == .assistant else { return }
                Task { @MainActor in
                    // After the flights have been put in the answer's order and laid out.
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !store.isAnswering else { return }
                    withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(last.id, anchor: .top) }
                }
            }
        }
        .skyBackground()
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .modifier(SkyTitle(title: "Ask"))
        .navigationTitle("Ask")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingPreferences = true
                } label: {
                    Label("AI preferences", systemImage: "slider.horizontal.3")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.newChat()
                    draft = ""
                } label: {
                    Label("New chat", systemImage: "square.and.pencil")
                }
                .disabled(store.messages.isEmpty)
            }
        }
        .sheet(item: $selected) { card in
            FlightDetailView(result: card.result, query: card.query)
        }
        // Looked at again when the app comes back, as the day's messages may have been renewed.
        .task(id: "\(AppConfig.baseURL) \(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            await store.refreshStatus(deviceId: alerts.deviceId)
        }
        .navigationDestination(isPresented: $showingPreferences) {
            AIPreferencesView()
        }
        .onChange(of: AppNavigator.shared.question, initial: true) { _, waiting in
            // A question from another screen goes in the box, with nothing left in front of it.
            guard waiting != nil, let question = AppNavigator.shared.takeQuestion() else { return }
            selected = nil
            showingPreferences = false
            draft = question
        }
    }

    private func followUps(_ questions: [String]) -> some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(questions, id: \.self) { question in
                Button { ask(question) } label: { ChipLabel(text: question) }
                    .buttonStyle(.press)
            }
        }
        .padding(.top, 2)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Where to?")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Ask in your own words.")
                    .aside()
            }

            if store.blockedReason == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Try asking").capsLabel()
                    ForEach(PlannerQuestions.starters(home: home), id: \.self) { starter in
                        Button {
                            ask(starter)
                        } label: {
                            Text(starter)
                                .font(.serif(.body))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .glass(radius: Theme.cardRadius)
                        }
                        .buttonStyle(.press)
                        .disabled(store.availability == .checking || store.availability == .unknown)
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reason = store.blockedReason {
                VStack(alignment: .leading, spacing: 6) {
                    Label(reason, systemImage: store.isSetUp ? "hourglass" : "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(store.isSetUp ? Theme.muted : Theme.warning)
                    if case .unreachable = store.availability {
                        Button("Try again") {
                            Task { await store.refreshStatus(deviceId: alerts.deviceId) }
                        }
                        .font(.footnote)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 6) {
                TextField("Ask about a trip", text: $draft, prompt: Text("Ask about a trip").foregroundStyle(Theme.muted), axis: .vertical)
                    .lineLimit(1...5)
                    .foregroundStyle(Theme.ink)
                    .focused($typing)
                    .padding(.vertical, 11)
                    .disabled(store.blockedReason != nil)

                if store.isAnswering {
                    Button {
                        store.stop()
                    } label: {
                        PlannerSendIcon(systemImage: "stop.fill", on: true)
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Stop answering")
                } else {
                    Button {
                        ask(draft)
                    } label: {
                        PlannerSendIcon(systemImage: "arrow.up", on: canSend)
                    }
                    .buttonStyle(.press)
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                }
            }

            Text(footnote)
                .font(.caption2)
                .foregroundStyle(Theme.muted)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.top, store.blockedReason == nil ? 4 : 12)
        .padding(.bottom, 10)
        .frostedGlass(radius: Theme.glassRadius)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var footnote: String {
        var parts = ["AI can be wrong. Check before you book."]
        if let status = store.status, status.enabled, let left = status.remainingToday, let limit = status.dailyLimit, left > 0 {
            parts.append("\(left) of \(limit) left today.")
        }
        return parts.joined(separator: " ")
    }

    private func ask(_ text: String) {
        guard store.blockedReason == nil, !store.isAnswering else { return }
        store.send(text, home: home, deviceId: alerts.deviceId)
        draft = ""
    }
}

// MARK: - One message

private struct PlannerMessageView: View {
    let message: PlannerMessage
    let isWriting: Bool
    let open: (PlannerFlightCard) -> Void

    @State private var showingAllCards = false

    private static let cardsShown = 4

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .foregroundStyle(Theme.onInk)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You asked: \(message.text)")
        case .assistant:
            VStack(alignment: .leading, spacing: 10) {
                if !message.activities.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(message.activities) { activity in
                            PlannerActivityRow(activity: activity)
                        }
                    }
                }

                if !message.text.isEmpty {
                    Text(PlannerMarkdown.render(message.text))
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .reportCard()
                } else if isWriting && message.activities.isEmpty {
                    HStack(spacing: 8) {
                        SkyLoader()
                        Text("Thinking")
                            .aside()
                    }
                }

                if !message.cards.isEmpty { cards }

                if message.truncated {
                    note("The answer reached its length limit and was cut short.", icon: "scissors")
                }
                if message.stopped {
                    note("Stopped.", icon: "stop.circle")
                }
                if let failure = message.failure {
                    note(failure, icon: "exclamationmark.triangle", tint: Theme.warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cards: some View {
        // Left as found while the answer is being written, so cards do not jump about.
        let ordered = isWriting ? message.cards : message.orderedCards
        let visible = showingAllCards ? ordered : Array(ordered.prefix(Self.cardsShown))
        return VStack(alignment: .leading, spacing: 8) {
            Text(cardsTitle)
                .capsLabel()
            ForEach(visible) { card in
                Button {
                    open(card)
                } label: {
                    FlightCard(result: card.result)
                        .contentShape(RoundedRectangle(cornerRadius: FlightCard.radius, style: .continuous))
                }
                .buttonStyle(.press)
                .accessibilityHint("Opens the flight's details")
            }
            if message.cards.count > Self.cardsShown {
                Button(showingAllCards ? "Show fewer" : "Show all \(message.cards.count) flights") {
                    withAnimation(.easeInOut(duration: 0.2)) { showingAllCards.toggle() }
                }
                .font(.footnote)
            }
        }
    }

    private var cardsTitle: String {
        if message.cards.count == 1 { return "Flight found" }
        return isWriting || message.namedCards.isEmpty ? "Flights found, cheapest first" : "Flights in this answer"
    }

    private func note(_ text: String, icon: String, tint: Color = Theme.muted) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(tint)
    }
}

/// A search or lookup, shown small: a spinner while it runs, then what it found.
private struct PlannerActivityRow: View {
    let activity: PlannerActivity

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if activity.running {
                SkyLoader()
                    .controlSize(.mini)
            } else {
                Image(systemName: activity.ok == false ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(activity.ok == false ? Theme.warning : Theme.ember)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(activity.label)
                    .foregroundStyle(Theme.ink)
                if let summary = activity.summary, !activity.running {
                    Text(summary)
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if activity.running { return "\(activity.label), in progress" }
        return [activity.label, activity.summary].compactMap { $0 }.joined(separator: ", ")
    }
}
