import ProsciuttoCore
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: MailViewModel
    @ObservedObject var updaterViewModel: UpdaterViewModel

    @State private var draftSettings: AppSettings = AppSettings()

    var body: some View {
        TabView {
            accountsTab
                .tabItem { Label("Accounts", systemImage: "person.2") }

            if !viewModel.hasBundledOAuth {
                oauthTab
                    .tabItem { Label("Google OAuth", systemImage: "key.fill") }
            }

            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            advancedTab
                .tabItem { Label("Advanced", systemImage: "chart.bar") }

            aboutTab
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 560, height: 420)
        .onAppear {
            draftSettings = viewModel.settings
        }
    }

    // MARK: - Accounts Tab

    private var accountsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Connected Gmail Accounts")
                    .font(.headline)
                Spacer()
                if viewModel.isSigningIn {
                    Button("Cancel") {
                        viewModel.cancelSignIn()
                    }
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await viewModel.startGoogleSignIn() }
                    } label: {
                        Label("Add Account", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.prosciuttoAccent)
                    .disabled(!viewModel.isOAuthReady)
                }
            }

            if viewModel.accounts.isEmpty {
                ContentUnavailableView(
                    "No Accounts Connected",
                    systemImage: "person.crop.circle.badge.plus",
                    description: Text(
                        viewModel.isOAuthReady
                            ? "Click Add Account to sign in with Google."
                            : "Configure your Google OAuth Client ID in the Google OAuth tab first."
                    )
                )
            } else {
                List {
                    ForEach(viewModel.accounts) { account in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color(hex: account.accentHex))
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.email)
                                    .font(.body.weight(.medium))
                                if let synced = account.lastContactSync {
                                    Text("Contacts synced \(synced.formatted(.relative(presentation: .named)))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Toggle("Notify", isOn: Binding(
                                get: { account.notificationsEnabled },
                                set: { enabled in
                                    Task { await viewModel.toggleAccountNotifications(account, enabled: enabled) }
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Button(role: .destructive) {
                                Task { await viewModel.removeAccount(account) }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Disconnect account")
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.bordered)
            }
        }
        .padding(20)
    }

    // MARK: - OAuth Tab

    private var oauthTab: some View {
        Form {
            Section("Google Cloud OAuth 2.0 Credentials") {
                Picker("OAuth Mode", selection: $draftSettings.oauth.appType) {
                    ForEach(OAuthAppType.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                TextField("Google Client ID", text: $draftSettings.oauth.clientID)
                    .textFieldStyle(.roundedBorder)

                SecureField(
                    draftSettings.oauth.appType == .desktop ? "Client Secret (optional for Desktop)" : "Google Client Secret",
                    text: $draftSettings.oauth.clientSecret
                )
                .textFieldStyle(.roundedBorder)

                Toggle("Enable Permanent Deletion Scope (mail.google.com)", isOn: $draftSettings.oauth.enableDeletionScope)
            }

            Section {
                Text("Create a Desktop App OAuth 2.0 Client ID in Google Cloud Console with the Gmail API and People API enabled. Prosciutto uses loopback PKCE (127.0.0.1) and stores tokens in your macOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("Save OAuth Settings") {
                        Task { await viewModel.saveSettings(draftSettings) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.prosciuttoAccent)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("Mail Behavior") {
                Toggle("Mark messages as read when opened", isOn: $draftSettings.markAsReadOnOpen)
                Toggle("Block remote images in HTML emails", isOn: $draftSettings.blockRemoteImages)
                Stepper(
                    "Check for new mail every \(draftSettings.pollIntervalSeconds) seconds",
                    value: $draftSettings.pollIntervalSeconds,
                    in: 30...600,
                    step: 30
                )
            }

            Section("Software Updates") {
                HStack {
                    Text("Sparkle automatic updates")
                    Spacer()
                    Button("Check for Updates…") {
                        updaterViewModel.checkForUpdates()
                    }
                    .disabled(!updaterViewModel.canCheckForUpdates)
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Save General Settings") {
                        Task { await viewModel.saveSettings(draftSettings) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.prosciuttoAccent)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Advanced & Stats Tab

    private var advancedTab: some View {
        Form {
            Section("System Statistics") {
                LabeledContent("Connected Accounts", value: "\(viewModel.stats.accountCount)")
                LabeledContent("Synced Google Contacts", value: "\(viewModel.stats.googleContactCount)")
                LabeledContent("Recent Recipients", value: "\(viewModel.stats.recentContactCount)")
                LabeledContent("Cached Messages", value: "\(viewModel.stats.cachedMessageCount)")
                LabeledContent(
                    "Local Storage",
                    value: ByteCountFormatter.string(fromByteCount: viewModel.stats.storeSizeBytes, countStyle: .file)
                )
            }

            if viewModel.hasBundledOAuth {
                Section("Permissions") {
                    Toggle("Enable Permanent Deletion Scope (requires re-signing in)", isOn: Binding(
                        get: { draftSettings.oauth.enableDeletionScope },
                        set: { enabled in
                            draftSettings.oauth.enableDeletionScope = enabled
                            Task { await viewModel.saveSettings(draftSettings) }
                        }
                    ))
                }
            }

            Section("Maintenance") {
                HStack(spacing: 12) {
                    Button {
                        Task { await viewModel.syncAllContacts() }
                    } label: {
                        if viewModel.isSyncingContacts {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Sync Contacts Now")
                        }
                    }
                    .disabled(viewModel.accounts.isEmpty || viewModel.isSyncingContacts)

                    Button("Clear Contacts Cache") {
                        Task { await viewModel.clearContactsCache() }
                    }

                    Button("Clear Message Cache") {
                        Task { await viewModel.clearMessageCache() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - About Tab

    private var aboutTab: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        return VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#E53935"), Color(hex: "#B71C1C")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 72, height: 72)
                Image(systemName: "envelope.open.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("Prosciutto")
                .font(.title.bold())
            Text("Version \(version)")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Native macOS unified Gmail client by Bino.io.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Link("bino.io/Prosciutto", destination: URL(string: "https://bino.io/Prosciutto")!)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
