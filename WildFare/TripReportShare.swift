import SwiftUI
import UIKit

/// A report's public web page: where it is and how long it stays up.
struct TripReportShare: Decodable, Equatable {
    /// "/r/…" on the flight server.
    let path: String
    let expiresAt: String

    var url: URL? { URL(string: path, relativeTo: AppConfig.baseURL)?.absoluteURL }
    var expires: Date? { TripReportDate.parse(expiresAt) }
}

extension APIClient {
    private struct ShareEnvelope: Decodable { let share: TripReportShare? }

    private struct ShareBody: Encodable {
        let deviceId: String
        let id: String
        let discountDen: Bool
    }

    private func shareQuery(_ deviceId: String, _ id: String) -> [URLQueryItem] {
        [URLQueryItem(name: "deviceId", value: deviceId), URLQueryItem(name: "id", value: id)]
    }

    func tripReportShare(deviceId: String, id: String) async throws -> TripReportShare? {
        let answer: ShareEnvelope = try await send("GET", "v1/report/share", query: shareQuery(deviceId, id))
        return answer.share
    }

    func shareTripReport(deviceId: String, id: String, discountDen: Bool) async throws -> TripReportShare? {
        let body = try JSONEncoder().encode(ShareBody(deviceId: deviceId, id: id, discountDen: discountDen))
        let answer: ShareEnvelope = try await send("POST", "v1/report/share", body: body)
        return answer.share
    }

    func stopSharingTripReport(deviceId: String, id: String) async throws {
        let _: ShareEnvelope = try await send("DELETE", "v1/report/share", query: shareQuery(deviceId, id))
    }
}

/// Makes a report into a web page anyone can open, and takes it down again.
struct TripReportShareSheet: View {
    let report: TripReport

    @Environment(AlertsStore.self) private var alerts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var share: TripReportShare?
    @State private var checked = false
    @State private var working = false
    @State private var failure: String?
    @State private var copied = false

    /// A page on this computer's own address opens nowhere else.
    private var isLocal: Bool {
        ["127.0.0.1", "localhost", "::1"].contains(AppConfig.baseURL.host() ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(share == nil ? "A page of its own" : "Anyone with the link can read it")
                        .font(.serif(.title))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(explanation)
                        .aside()
                        .fixedSize(horizontal: false, vertical: true)

                    if !checked && failure == nil {
                        SkyLoader()
                    } else if let share, let url = share.url {
                        shared(url)
                    } else {
                        Button {
                            perform { self.share = try await $0.shareTripReport(deviceId: alerts.deviceId, id: report.id, discountDen: DiscountDen.shared.isMember) }
                        } label: {
                            Text(working ? "Making the page…" : "Create the link")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(working)
                    }

                    if isLocal {
                        Label("This link opens only on this computer.", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.warning)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .skyBackground()
            .navigationTitle("Web page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            guard !checked else { return }
            do {
                share = try await APIClient(baseURL: AppConfig.baseURL).tripReportShare(deviceId: alerts.deviceId, id: report.id)
                checked = true
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                failure = APIError.describe(error)
            }
        }
    }

    private var explanation: String {
        guard let share else {
            return "Makes a public page of this whole report, including any plans or preferences in it. Up for 30 days, or until you stop."
        }
        let until = share.expires.map { " until \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return "Public\(until), with the fares as they were."
    }

    private func shared(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(url.absoluteString)
                .font(.footnote.monospaced())
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .reportCard()
            ShareLink(item: url, subject: Text(report.headline)) {
                Text("Share the link")
            }
            .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 10) {
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.url = url
                    copied = true
                }
                .buttonStyle(OutlineButtonStyle())
                Button("Open") { openURL(url) }
                    .buttonStyle(OutlineButtonStyle())
            }
            Button {
                perform {
                    try await $0.stopSharingTripReport(deviceId: alerts.deviceId, id: report.id)
                    share = nil
                    copied = false
                }
            } label: {
                Text(working ? "Taking it down…" : "Stop sharing")
                    .aside(.subheadline, color: Theme.warning)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .disabled(working)
        }
    }

    private func perform(_ action: @escaping @MainActor (APIClient) async throws -> Void) {
        guard !working else { return }
        working = true
        failure = nil
        Task {
            do {
                try await action(APIClient(baseURL: AppConfig.baseURL))
                checked = true
            } catch {
                failure = APIError.describe(error)
            }
            working = false
        }
    }
}
