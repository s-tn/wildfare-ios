import Foundation

/// The research as the screen shows it: steps, the model's text under each, the searches it
/// ran and the pages they returned or it opened.
///
/// Everything here is copied from the server's stream. Nothing is added: a step with no
/// thinking text shows none, and a search row exists only for a search that was made.
struct ResearchTrace {
    enum SearchState {
        case running
        case done
        case failed
        /// The research ended while this search was still out.
        case stopped
    }

    enum PageState {
        /// Returned by a search and not opened.
        case listed
        case reading
        case read
        case failed
    }

    enum Item: Hashable, Identifiable {
        case search(String)
        /// A page the model opened that no search on screen returned.
        case page(String)

        var id: String {
            switch self {
            case .search(let id): return "s:\(id)"
            case .page(let id): return "p:\(id)"
            }
        }
    }

    struct Step: Identifiable {
        let id: String
        var title: String
        var running = true
        /// The model's own text for this step, appended as it arrives.
        var thinking = ""
        var items: [Item] = []
        var sources = 0
        var pagesRead = 0
    }

    struct Search: Identifiable {
        let id: String
        var query: String?
        var state = SearchState.running
        var count: Int?
        var reason: String?
        var pageIds: [String] = []
    }

    struct Page: Identifiable {
        let id: String
        /// Only an http or https address is kept, so only those can be opened.
        var url: URL?
        var title: String?
        var domain: String?
        var hasIcon = false
        var state = PageState.listed
        var reason: String?

        /// The page title cut to fit a chip, or the stand-in for a page that gave none.
        var chipTitle: String {
            guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                return "[Unavailable]"
            }
            guard title.count > ResearchTrace.chipTitleLength else { return title }
            return title.prefix(ResearchTrace.chipTitleLength).trimmingCharacters(in: .whitespaces) + "…"
        }
    }

    static let chipTitleLength = 18

    private(set) var steps: [Step] = []
    private(set) var searches: [String: Search] = [:]
    private(set) var pages: [String: Page] = [:]
    /// Which kinds of model text arrived: "summary", "note" or "mixed".
    private(set) var thinkingKinds: Set<String> = []

    var isEmpty: Bool { steps.isEmpty }
    var sourceCount: Int { pages.count }
    var searchCount: Int { searches.count }

    /// An http or https URL, or nil. Anything else is never opened.
    static func webURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else {
            return nil
        }
        return url
    }

    private func stepIndex(_ id: String?) -> Int? {
        if let id, let index = steps.firstIndex(where: { $0.id == id }) { return index }
        return steps.indices.last
    }

    private mutating func remember(_ info: LayoverPageInfo) {
        var page = pages[info.id] ?? Page(id: info.id)
        if let url = ResearchTrace.webURL(info.url) { page.url = url }
        if let title = info.title { page.title = title }
        if let domain = info.domain { page.domain = domain }
        if info.icon != nil { page.hasIcon = true }
        pages[info.id] = page
    }

    /// Folds one stream event into the trace. Events about ideas and the window are not its concern.
    mutating func apply(_ event: LayoverEvent) {
        switch event {
        case .step(let id, let state, let title, let sources, let pagesRead):
            if let index = steps.firstIndex(where: { $0.id == id }) {
                if let title { steps[index].title = title }
                if state == "done" {
                    steps[index].running = false
                    steps[index].sources = sources ?? steps[index].sources
                    steps[index].pagesRead = pagesRead ?? steps[index].pagesRead
                }
            } else {
                var step = Step(id: id, title: title ?? "Researching…")
                step.running = state != "done"
                step.sources = sources ?? 0
                step.pagesRead = pagesRead ?? 0
                steps.append(step)
            }

        case .thinking(let stepId, let kind, let delta):
            guard !delta.isEmpty, let index = stepIndex(stepId) else { return }
            steps[index].thinking += delta
            thinkingKinds.insert(kind)

        case .search(let id, let stepId, let state, let query, let count, let reason):
            var search = searches[id] ?? Search(id: id)
            if searches[id] == nil, let index = stepIndex(stepId) {
                steps[index].items.append(.search(id))
            }
            if let query, !query.isEmpty { search.query = query }
            switch state {
            case "done":
                search.state = .done
                search.count = count
            case "failed":
                search.state = .failed
                search.reason = reason
            default:
                break
            }
            searches[id] = search

        case .results(let searchId, let found):
            for info in found { remember(info) }
            guard var search = searches[searchId] else { return }
            for info in found where !search.pageIds.contains(info.id) { search.pageIds.append(info.id) }
            searches[searchId] = search

        case .page(let id, let stepId, let state, let reason, let info):
            let known = pages[id] != nil
            remember(info)
            guard var page = pages[id] else { return }
            switch state {
            case "reading": page.state = .reading
            case "read": page.state = .read
            case "failed":
                page.state = .failed
                page.reason = reason
            default: break
            }
            pages[id] = page
            // A page no search returned gets its own row in the step that opened it.
            if !known, let index = stepIndex(stepId), !steps[index].items.contains(.page(id)) {
                steps[index].items.append(.page(id))
            }

        case .icons(let ready):
            for (id, page) in pages {
                if let domain = page.domain, ready[domain] != nil { pages[id]?.hasIcon = true }
            }

        default:
            break
        }
    }

    /// The research has ended, finished or not: nothing is running any more.
    mutating func settle() {
        for index in steps.indices where steps[index].running {
            steps[index].running = false
            if steps[index].title.hasSuffix("…") && steps[index].items.isEmpty && steps[index].thinking.isEmpty {
                steps[index].title = "Stopped"
            }
        }
        for (id, search) in searches where search.state == .running { searches[id]?.state = .stopped }
        for (id, page) in pages where page.state == .reading { pages[id]?.state = .listed }
    }
}
