import SwiftUI
import UniformTypeIdentifiers

/// What the flight server has been doing: searches per day, what it is tracking now, and any
/// other numbers its features report. Push it inside a tab's NavigationStack.
struct ServerUsageView: View {
    @State private var phase: Phase = .loading
    @State private var attempt = 0
    @State private var backup: Data?
    @State private var savingBackup = false
    @State private var backupMessage: String?

    private struct Loaded {
        let health: ServerUsageHealth
        let usage: ServerUsage?
        /// Why there are no per-day counts, when the server could not give them.
        let usageProblem: String?
        let loadedAt: Date
    }

    private enum Phase {
        case loading
        case failed(String)
        case loaded(Loaded)
    }

    var body: some View {
        SkyList {
            switch phase {
            case .loading:
                Section {
                    HStack(spacing: 12) {
                        SkyLoader()
                        Text("Asking the server…")
                            .foregroundStyle(.secondary)
                    }
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warning)
                    Button("Try again") { attempt += 1 }
                }
            case .loaded(let loaded):
                todaySection(loaded)
                recentSection(loaded)
                nowSection(loaded)
                sinceStartSection(loaded)
                extrasSection(loaded)
                backupSection
            }
        }
        .themedList()
        .navigationTitle("Server usage")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } }),
            document: JSONBackup(data: backup ?? Data()),
            contentType: .json,
            defaultFilename: "WildFare server \(Fmt.apiDay.string(from: .now)).json"
        ) { result in
            switch result {
            case .success: backupMessage = "Saved."
            case .failure(let error): backupMessage = error.localizedDescription
            }
        }
        .task(id: attempt) { await load(showProgress: true) }
        .refreshable { await load(showProgress: false) }
    }

    /// The seat history can't be gathered again, and the server keeps it in one place.
    private var backupSection: some View {
        Section {
            Button {
                Task {
                    savingBackup = true
                    defer { savingBackup = false }
                    do {
                        backup = try await APIClient(baseURL: AppConfig.baseURL).serverExport()
                        backupMessage = nil
                    } catch {
                        backupMessage = APIError.describe(error)
                    }
                }
            } label: {
                HStack {
                    Label("Save a copy of the server's data", systemImage: "square.and.arrow.down")
                    if savingBackup { Spacer(); SkyLoader() }
                }
            }
            .disabled(savingBackup)
        } footer: {
            Text(backupMessage ?? "Everything on the server, in one file.")
        }
    }

    // MARK: Loading

    private func load(showProgress: Bool) async {
        if showProgress { phase = .loading }
        let client = APIClient(baseURL: AppConfig.baseURL)
        do {
            let health = try await client.serverHealthFields()
            if health.needsToken {
                phase = .failed("Add the access token in Settings.")
                return
            }
            var usage: ServerUsage?
            var usageProblem: String?
            do {
                usage = try await client.serverUsage()
            } catch {
                if Task.isCancelled { return }
                usageProblem = APIError.describe(error)
            }
            phase = .loaded(Loaded(health: health, usage: usage, usageProblem: usageProblem, loadedAt: .now))
        } catch {
            if Task.isCancelled { return }
            phase = .failed(APIError.describe(error))
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func todaySection(_ loaded: Loaded) -> some View {
        Section {
            if let usage = loaded.usage {
                let today = usage.todayCounts
                countRows(today)
                LabeledContent("Searches asked for by apps", value: ServerUsageLabel.plain(Double(today?.searchRequests ?? 0)))
            } else {
                Label("No per-day counts from this server.", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(.secondary)
                if let problem = loaded.usageProblem {
                    Text("The server said: \(problem)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(loaded.usage.map { "Today · \(ServerUsageLabel.day($0.today))" } ?? "Today")
        } footer: {
            if loaded.usage != nil {
                Text("One search in the app can count as several.")
            }
        }
    }

    /// Searches, how many went upstream, how many the cache answered, and failures.
    @ViewBuilder
    private func countRows(_ counts: ServerUsage.Counts?) -> some View {
        let searches = counts?.searches ?? 0
        let cacheHits = counts?.cacheHits ?? 0
        LabeledContent("Searches", value: ServerUsageLabel.plain(Double(searches)))
        LabeledContent("Searched live", value: ServerUsageLabel.plain(Double(counts?.upstreamSearches ?? 0)))
        LabeledContent("Answered from cache", value: cacheText(hits: cacheHits, of: searches))
        LabeledContent("Failed", value: ServerUsageLabel.plain(Double(counts?.failures ?? 0)))
    }

    private func cacheText(hits: Int, of searches: Int) -> String {
        let count = ServerUsageLabel.plain(Double(hits))
        guard searches > 0 else { return count }
        return "\(count) (\(Int((Double(hits) / Double(searches) * 100).rounded()))%)"
    }

    @ViewBuilder
    private func recentSection(_ loaded: Loaded) -> some View {
        if let usage = loaded.usage {
            let days = usage.earlierDays
            Section {
                if days.isEmpty {
                    Text("No earlier days have been counted yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(days) { day in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(ServerUsageLabel.day(day.day))
                            Spacer()
                            Text(day.counts.searches == 1 ? "1 search" : "\(ServerUsageLabel.plain(Double(day.counts.searches))) searches")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Text(dayDetail(day.counts))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Earlier days").capsLabel()
            } footer: {
                if let keepDays = usage.keepDays {
                    Text("Kept for \(keepDays) days.")
                }
            }
        }
    }

    private func dayDetail(_ counts: ServerUsage.Counts) -> String {
        var parts = ["\(counts.upstreamSearches) searched live", "\(counts.cacheHits) from cache"]
        if counts.failures > 0 { parts.append("\(counts.failures) failed") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func nowSection(_ loaded: Loaded) -> some View {
        let health = loaded.health
        Section {
            if let watches = health.count("watches") {
                LabeledContent("Alerts saved", value: alertsText(saved: watches, active: health.count("activeWatches")))
            }
            if let minutes = health.count("alertPollMinutes") {
                LabeledContent("Alerts checked every", value: Fmt.duration(minutes) ?? "\(minutes) min")
            }
            if let push = health.flag("push") {
                LabeledContent("Push notifications", value: pushText(on: push, devices: health.count("pushDevices")))
            }
            if let problem = health.pushProblem {
                // Alerts still show in the app, but nothing reaches the lock screen.
                Label {
                    Text("The last notification did not go out, \(problem.at.formatted(.relative(presentation: .named))): \(problem.reason). Alerts still show here.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.subheadline)
                .foregroundStyle(Theme.warning)
            }
            if let tracked = health.count("trackedRoutes") {
                LabeledContent("Routes tracked for the way home", value: String(tracked))
            }
            if let routes = health.count("historyRoutes") {
                LabeledContent("Routes in the availability record", value: ServerUsageLabel.plain(Double(routes)))
            }
            if let bytes = loaded.usage?.now?.historyBytes {
                LabeledContent("Availability record size", value: ServerUsageLabel.bytes(bytes))
            }
            if let cached = health.count("cachedSearches") {
                LabeledContent("Searches held in cache", value: cachedText(cached, seconds: health.count("cacheTtlSeconds")))
            }
            if let active = health.count("activeSearches") {
                LabeledContent("Searches running", value: runningText(active: active, queued: health.count("queuedSearches") ?? 0))
            }
        } header: {
            Text("Right now").capsLabel()
        } footer: {
            Text("Checked at \(loaded.loadedAt.formatted(date: .omitted, time: .shortened))")
        }
    }

    private func alertsText(saved: Int, active: Int?) -> String {
        guard let active, active != saved else { return String(saved) }
        return "\(saved) (\(active) active)"
    }

    private func pushText(on: Bool, devices: Int?) -> String {
        guard on else { return "Not set up" }
        guard let devices else { return "On" }
        return devices == 1 ? "On · 1 device" : "On · \(devices) devices"
    }

    private func cachedText(_ cached: Int, seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return String(cached) }
        let life = seconds % 60 == 0 ? (Fmt.duration(seconds / 60) ?? "\(seconds) s") : "\(seconds) s"
        return "\(cached) (kept \(life))"
    }

    private func runningText(active: Int, queued: Int) -> String {
        queued > 0 ? "\(active) (\(queued) waiting)" : String(active)
    }

    @ViewBuilder
    private func sinceStartSection(_ loaded: Loaded) -> some View {
        let health = loaded.health
        if let upstream = health.count("upstreamSearches"), let cacheHits = health.count("cacheHits") {
            Section {
                LabeledContent("Searches", value: ServerUsageLabel.plain(Double(upstream + cacheHits)))
                LabeledContent("Searched live", value: ServerUsageLabel.plain(Double(upstream)))
                LabeledContent("Answered from cache", value: cacheText(hits: cacheHits, of: upstream + cacheHits))
                if let failures = health.count("failures") {
                    LabeledContent("Failed", value: ServerUsageLabel.plain(Double(failures)))
                }
            } header: {
                Text("Since the server started").capsLabel()
            } footer: {
                if let started = loaded.usage?.startedAt {
                    Text("Since the server started, \(started.formatted(date: .abbreviated, time: .shortened)).")
                } else {
                    Text("Since the server last started.")
                }
            }
        }
    }

    @ViewBuilder
    private func extrasSection(_ loaded: Loaded) -> some View {
        let extras = loaded.health.extras
        if !extras.isEmpty {
            Section {
                ForEach(extras) { extra in
                    LabeledContent(extra.title, value: extra.value)
                }
            } header: {
                Text("Other numbers").capsLabel()
            }
        }
    }
}

/// The server's data as a file for the exporter, typed as JSON.
struct JSONBackup: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
