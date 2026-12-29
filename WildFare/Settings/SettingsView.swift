import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AlertsStore.self) private var alerts
    @AppStorage(AppConfig.serverURLKey) private var serverURL = AppConfig.defaultServerURL
    @AppStorage(AppConfig.homeAirportKey) private var homeAirport = AppConfig.defaultHomeAirport
    @AppStorage(HomeFaresStore.enabledKey) private var showsLiveFares = true

    @AppStorage(SkyWeather.enabledKey) private var skyFollowsWeather = true
    @State private var den = DiscountDen.shared
    @State private var status: Status = .unknown
    @State private var pickingHome = false
    @State private var token = AccessToken.current ?? ""

    private enum Status: Equatable {
        case unknown
        case checking
        case reachable
        case needsToken
        case tokenRejected
        case unreachable(String)
    }

    var body: some View {
        NavigationStack {
            SkyForm {
                Section {
                    Button {
                        pickingHome = true
                    } label: {
                        LabeledContent("Home airport", value: "\(Airports.city(homeAirport)) (\(homeAirport))")
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    Toggle("Live fares on the home map", isOn: $showsLiveFares)
                } header: {
                    Text("Home").capsLabel()
                } footer: {
                    Text("The home map searches by itself, at most every half hour.")
                }

                Section {
                    Toggle("I have Discount Den", isOn: $den.isMember)
                } header: {
                    Text("Fares").capsLabel()
                } footer: {
                    Text(den.isMember
                         ? "Savings are against the lowest regular fare."
                         : "Savings are against the regular fare.")
                }

                Section {
                    LabeledContent("Push notifications", value: pushSummary)
                } header: {
                    Text("Alerts").capsLabel()
                } footer: {
                    Text(pushDetail)
                }

                Section {
                    AccentPicker()
                    Toggle("Match the sky to the weather", isOn: $skyFollowsWeather)
                } header: {
                    Text("Appearance").capsLabel()
                } footer: {
                    Text("\(skyFollowsWeather ? SkyWeather.shared.summary.map { "Now: \($0). " } ?? "" : "")Weather by [Open-Meteo.com](https://open-meteo.com/)")
                }

                Section {
                    NavigationLink {
                        ResultDetailSettingsView()
                    } label: {
                        Label("Result details", systemImage: "list.bullet.rectangle")
                    }
                }

                Section {
                    NavigationLink {
                        TripReportSettingsView()
                    } label: {
                        Label("Report schedule", systemImage: "newspaper")
                    }
                    NavigationLink {
                        AIPreferencesView()
                    } label: {
                        Label("AI preferences", systemImage: "text.quote")
                    }
                } header: {
                    Text("Reports and AI").capsLabel()
                }

                Section {
                    TextField(AppConfig.defaultServerURL, text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: serverURL) { _, _ in status = .unknown }

                    SecureField("Access token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: token) { _, new in
                            AccessToken.save(new)
                            status = .unknown
                        }

                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            statusView
                        }
                        // Keeps the row divider full width instead of starting at the status label.
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    .disabled(status == .checking)

                    if serverURL != AppConfig.defaultServerURL {
                        Button("Reset to default") { serverURL = AppConfig.defaultServerURL }
                    }
                } header: {
                    Text("Flight server").capsLabel()
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if case .unreachable(let message) = status {
                            Text(message).foregroundStyle(Theme.warning)
                        }
                        if status == .needsToken {
                            Text(tokenProblem).foregroundStyle(Theme.warning)
                        }
                        if status == .tokenRejected {
                            Text("The server didn't accept this token.")
                                .foregroundStyle(Theme.warning)
                        }
                        Text("The token is kept in this device's Keychain.")
                    }
                }

                ProfileSyncSection()

                Section {
                    NavigationLink {
                        ServerUsageView()
                    } label: {
                        Label("Server usage", systemImage: "chart.bar")
                    }
                }

                SkySection("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Text("Not affiliated with Frontier Airlines. Confirm fares and seats with them before you travel.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .themedList()
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
            }
            .sheet(isPresented: $pickingHome) {
                AirportPicker(title: "Home airport", selection: [homeAirport], allowAnywhere: false, limit: 1) { codes in
                    if let code = codes.first { homeAirport = code }
                }
            }
            .task {
                await check()
            }
        }
    }

    private var pushSummary: String {
        switch alerts.pushStatus {
        case .on: return "On"
        case .serverNotConfigured: return "Server not set up"
        case .notAllowed: return "Off"
        case .unavailable: return "Unavailable"
        case .unknown: return "Not registered"
        }
    }

    private var pushDetail: String {
        switch alerts.pushStatus {
        case .on:
            return "Alerts arrive even when WildFare is closed."
        case .serverNotConfigured:
            return "The server has no push key, so alerts can be late while WildFare is closed."
        case .notAllowed:
            return "Allow notifications in the Settings app."
        case .unavailable(let message):
            return "iOS didn't issue a push token: \(message) Alerts still arrive while WildFare is open."
        case .unknown:
            return "Save an alert to turn notifications on."
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .unknown:
            EmptyView()
        case .checking:
            SkyLoader()
        case .reachable:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.ember)
        case .needsToken:
            Label("Token needed", systemImage: "key.fill")
                .foregroundStyle(Theme.warning)
        case .tokenRejected:
            Label("Token rejected", systemImage: "key.slash.fill")
                .foregroundStyle(Theme.warning)
        case .unreachable:
            Label("Unreachable", systemImage: "xmark.circle.fill")
                .foregroundStyle(Theme.warning)
        }
    }

    private var tokenProblem: String {
        let url = AppConfig.baseURL
        if !token.isEmpty, url.scheme != "https", !AppConfig.isLocal(url) {
            return "The token is only sent over HTTPS. Use an https:// address for this server."
        }
        return "This server needs its access token. Paste it above."
    }

    private func check() async {
        status = .checking
        do {
            let health = try await APIClient(baseURL: AppConfig.baseURL).health()
            if !health.ok {
                status = .unreachable("The server answered but reported a problem.")
            } else {
                status = health.needsToken ? .needsToken : .reachable
            }
        } catch APIError.unauthorized {
            status = .tokenRejected
        } catch {
            status = .unreachable(APIError.describe(error))
        }
    }
}
