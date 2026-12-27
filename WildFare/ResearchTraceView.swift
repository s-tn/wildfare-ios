import SwiftUI

/// The research shown as a search log: one collapsible row per step, the model's own text
/// under the step's title, a row per web search with the query it really ran, and under that
/// the pages the search returned as chips.
///
/// All of it is display only. The text is drawn as plain text, never as markup, and the only
/// thing that can be tapped to leave the app is a chip.
struct ResearchTraceView: View {
    let trace: ResearchTrace

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Steps and searches the reader opened or closed by hand; otherwise a step is open while it runs.
    @State private var stepChoice: [String: Bool] = [:]
    @State private var closedSearches: Set<String> = []

    private var fold: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(trace.steps) { step in
                stepView(step)
            }
            if let footnote {
                Text(footnote)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(fold, value: trace.steps.map(\.running))
    }

    /// Says what the text under the steps is, by what the server reported it to be.
    private var footnote: String? {
        let kinds = trace.thinkingKinds
        if kinds.isEmpty { return nil }
        if kinds == ["summary"] { return "The text under each step is a summary of the model's reasoning, not a transcript of it." }
        if kinds == ["note"] { return "The text under each step is the model's own progress notes." }
        return "The text under each step is the model's own: summaries of its reasoning and its progress notes."
    }

    private func isOpen(_ step: ResearchTrace.Step) -> Bool {
        stepChoice[step.id] ?? step.running
    }

    private func hasBody(_ step: ResearchTrace.Step) -> Bool {
        !step.thinking.isEmpty || !step.items.isEmpty
    }

    @ViewBuilder
    private func stepView(_ step: ResearchTrace.Step) -> some View {
        let open = isOpen(step)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(fold) { stepChoice[step.id] = !open }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote.weight(.regular))
                        .foregroundStyle(.secondary)
                        .symbolEffect(.pulse, isActive: step.running && !reduceMotion)
                        .frame(width: 16)
                    Text(verbatim: step.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(step.running ? .primary : .secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if hasBody(step) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.regular))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .disabled(!hasBody(step))
            .accessibilityLabel(step.title)
            .accessibilityValue(step.running ? "In progress" : "Done")
            .accessibilityHint(hasBody(step) ? (open ? "Collapses this step" : "Expands this step") : "")

            if open && hasBody(step) {
                HStack(alignment: .top, spacing: 0) {
                    // The hairline rule down the left of an open step.
                    Rectangle()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: 1)
                        .padding(.leading, 7.5)
                        .padding(.trailing, 15.5)
                    VStack(alignment: .leading, spacing: 8) {
                        if !step.thinking.isEmpty {
                            Text(verbatim: step.thinking.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(step.items) { item in
                            switch item {
                            case .search(let id):
                                if let search = trace.searches[id] { searchView(search) }
                            case .page(let id):
                                if let page = trace.pages[id] { openedPage(page) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
    }

    private func searchLine(_ search: ResearchTrace.Search) -> String {
        let query = search.query.map { "“\($0)”" }
        switch search.state {
        case .running:
            return query.map { "Searching the web for \($0)" } ?? "Searching the web…"
        case .done, .stopped:
            return query.map { "Searched the web for \($0)" } ?? "Searched the web"
        case .failed:
            let reason = search.reason.map { " (\($0))" } ?? ""
            return (query.map { "Search failed for \($0)" } ?? "Search failed") + reason
        }
    }

    @ViewBuilder
    private func searchView(_ search: ResearchTrace.Search) -> some View {
        let found = search.pageIds.compactMap { trace.pages[$0] }
        let open = !closedSearches.contains(search.id)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(fold) {
                    if open { closedSearches.insert(search.id) } else { closedSearches.remove(search.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: search.state == .failed ? "exclamationmark.magnifyingglass" : "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(search.state == .failed ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.tertiary))
                    // The query exactly as the model sent it, on one line.
                    Text(verbatim: searchLine(search))
                        .font(.footnote)
                        .foregroundStyle(search.state == .failed ? Theme.warning : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                    if search.state == .running {
                        SkyLoader()
                            .controlSize(.mini)
                    } else if !found.isEmpty {
                        Text("\(found.count)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.regular))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .disabled(found.isEmpty)
            .accessibilityLabel(searchLine(search))
            .accessibilityValue(found.isEmpty ? "" : "\(found.count) \(found.count == 1 ? "page" : "pages"), \(open ? "open" : "closed")")

            if open && !found.isEmpty {
                ResearchTraceFlow {
                    ForEach(found) { page in
                        ResearchTraceChip(page: page)
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .padding(.leading, 2)
            } else if search.state == .done && found.isEmpty {
                Text("No results")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func openedLabel(_ state: ResearchTrace.PageState) -> String {
        switch state {
        case .reading: return "Reading"
        case .read: return "Read"
        case .failed: return "Couldn't read"
        case .listed: return "Stopped before reading"
        }
    }

    /// A page the model opened that none of the searches on screen returned.
    private func openedPage(_ page: ResearchTrace.Page) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(openedLabel(page.state))
                .font(.footnote)
                .foregroundStyle(page.state == .failed ? Theme.warning : Color.secondary)
            ResearchTraceChip(page: page)
            Spacer(minLength: 0)
        }
    }
}
