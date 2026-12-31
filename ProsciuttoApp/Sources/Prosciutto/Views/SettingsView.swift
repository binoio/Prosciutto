import ProsciuttoCore
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: MailViewModel
    @ObservedObject var updaterViewModel: UpdaterViewModel

    @State private var draftOAuth: OAuthConfiguration = OAuthConfiguration()
    @State private var selectedAccountID: UUID?
    @State private var renamingAccount: MailAccount?
    @State private var renameText: String = ""
    @State private var showResignInPrompt: Bool = false

    private static let pollIntervals: [(label: String, seconds: Int)] = [
        ("Every 30 seconds", 30),
        ("Every minute", 60),
        ("Every 2 minutes", 120),
        ("Every 5 minutes", 300),
        ("Every 10 minutes", 600),
        ("Manually", 0)
    ]

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            accountsTab
                .tabItem { Label("Accounts", systemImage: "person.2") }

            if !viewModel.hasBundledOAuth {
                oauthTab
                    .tabItem { Label("Google OAuth", systemImage: "key.fill") }
            }

            advancedTab
                .tabItem { Label("Advanced", systemImage: "chart.bar") }
        }
        .frame(width: 540, height: 470)
        .onAppear {
            draftOAuth = viewModel.settings.oauth
        }
        .sheet(item: $renamingAccount) { account in
            VStack(alignment: .leading, spacing: 16) {
                Text("Rename Account")
                    .font(.headline)
                Text(account.email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Display Name", text: $renameText, prompt: Text(account.email))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        commitRename(account)
                    }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        renamingAccount = nil
                    }
                    .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        commitRename(account)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.prosciuttoAccent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 340)
        }
        .alert("Re-sign in to Grant Permission?", isPresented: $showResignInPrompt) {
            Button("Re-sign In Now") {
                Task { await viewModel.resignInAccountsForUpdatedScopes() }
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("Google requires re-authenticating your account(s) to grant permission to permanently empty Trash. Would you like to sign in again now?")
        }
    }

    private func commitRename(_ account: MailAccount) {
        let newName = renameText
        renamingAccount = nil
        Task { await viewModel.updateAccountDisplayName(account, displayName: newName) }
    }

    // MARK: - General Tab (auto-saving + Atmo-consistent Sparkle updates)

    private var generalTab: some View {
        Form {
            Section("Mail") {
                Toggle("Mark messages as read when opened", isOn: Binding(
                    get: { viewModel.settings.markAsReadOnOpen },
                    set: { newValue in
                        var updated = viewModel.settings
                        updated.markAsReadOnOpen = newValue
                        Task { await viewModel.saveSettings(updated) }
                    }
                ))

                Toggle("Block remote images in HTML emails", isOn: Binding(
                    get: { viewModel.settings.blockRemoteImages },
                    set: { newValue in
                        var updated = viewModel.settings
                        updated.blockRemoteImages = newValue
                        Task { await viewModel.saveSettings(updated) }
                    }
                ))

                Toggle("Confirm before emptying Trash", isOn: Binding(
                    get: { viewModel.settings.confirmBeforeEmptyTrash },
                    set: { newValue in
                        var updated = viewModel.settings
                        updated.confirmBeforeEmptyTrash = newValue
                        Task { await viewModel.saveSettings(updated) }
                    }
                ))

                Picker("Check for new mail", selection: Binding(
                    get: { normalizedPollInterval(viewModel.settings.pollIntervalSeconds) },
                    set: { newValue in
                        var updated = viewModel.settings
                        updated.pollIntervalSeconds = newValue
                        Task { await viewModel.saveSettings(updated) }
                    }
                )) {
                    ForEach(Self.pollIntervals, id: \.seconds) { option in
                        Text(option.label).tag(option.seconds)
                    }
                }
            }

            Section("Contacts") {
                Toggle("Use macOS Contacts", isOn: Binding(
                    get: { viewModel.settings.useMacOSContacts },
                    set: { enabled in
                        Task { await viewModel.setUseMacOSContacts(enabled) }
                    }
                ))

                HStack {
                    Text("Access:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(viewModel.macOSContactsCount > 0
                         ? "\(viewModel.macOSContactsAuthLabel) (\(viewModel.macOSContactsCount) addresses)"
                         : viewModel.macOSContactsAuthLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    switch viewModel.macOSContactsAuthState {
                    case .notDetermined:
                        Button("Grant Access…") {
                            Task { await viewModel.requestMacOSContactsAccess() }
                        }
                        .controlSize(.small)
                    case .authorized:
                        Button("Reload") {
                            Task { await viewModel.refreshMacOSContactsState() }
                        }
                        .controlSize(.small)
                    case .denied, .restricted:
                        Button("Open Privacy Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            UpdatesSectionView(viewModel: updaterViewModel)
        }
        .formStyle(.grouped)
    }

    private func normalizedPollInterval(_ seconds: Int) -> Int {
        if Self.pollIntervals.contains(where: { $0.seconds == seconds }) {
            return seconds
        }
        return 60
    }

    // MARK: - Accounts Tab

    private var accountsTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if viewModel.accounts.isEmpty {
                    ContentUnavailableView(
                        "No Accounts Connected",
                        systemImage: "person.crop.circle.badge.plus",
                        description: Text(
                            viewModel.isOAuthReady
                                ? "Click + below to sign in with Google."
                                : "Configure your Google OAuth Client ID in the Google OAuth tab first."
                        )
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                } else {
                    List(selection: $selectedAccountID) {
                        ForEach(viewModel.accounts) { account in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color(hex: account.accentHex))
                                    .frame(width: 10, height: 10)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.effectiveDisplayName)
                                        .font(.body.weight(.medium))
                                    if account.effectiveDisplayName != account.email {
                                        Text(account.email)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                Toggle("Notifications", isOn: Binding(
                                    get: { account.notificationsEnabled },
                                    set: { enabled in
                                        Task { await viewModel.toggleAccountNotifications(account, enabled: enabled) }
                                    }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .tag(account.id)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))

            // Classic macOS + (dropdown) / - table footer bar
            HStack(spacing: 0) {
                Menu {
                    Button("Add Account…") {
                        Task { await viewModel.startGoogleSignIn() }
                    }
                    .disabled(!viewModel.isOAuthReady || viewModel.isSigningIn)

                    Button("Rename Account…") {
                        if let id = selectedAccountID,
                           let account = viewModel.accounts.first(where: { $0.id == id }) {
                            renameText = account.displayName ?? ""
                            renamingAccount = account
                        }
                    }
                    .disabled(selectedAccountID == nil)

                    Divider()

                    Button("Remove Account", role: .destructive) {
                        if let id = selectedAccountID,
                           let account = viewModel.accounts.first(where: { $0.id == id }) {
                            selectedAccountID = nil
                            Task { await viewModel.removeAccount(account) }
                        }
                    }
                    .disabled(selectedAccountID == nil)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 26, height: 22)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Manage Accounts")

                Divider()
                    .frame(height: 16)

                Button {
                    if let id = selectedAccountID,
                       let account = viewModel.accounts.first(where: { $0.id == id }) {
                        selectedAccountID = nil
                        Task { await viewModel.removeAccount(account) }
                    }
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(selectedAccountID == nil)
                .help("Remove Selected Account")

                Spacer()

                if viewModel.isSigningIn {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Button("Cancel") {
                            viewModel.cancelSignIn()
                        }
                        .controlSize(.small)
                    }
                    .padding(.trailing, 8)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(.bar)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .padding(.top, 6)
        }
        .padding(18)
    }

    // MARK: - OAuth Tab (only shown in unconfigured open-source/dev builds)

    private var oauthTab: some View {
        Form {
            Section("Google Cloud OAuth 2.0 Credentials") {
                Picker("OAuth Mode", selection: $draftOAuth.appType) {
                    ForEach(OAuthAppType.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                TextField("Google Client ID", text: $draftOAuth.clientID)
                    .textFieldStyle(.roundedBorder)

                SecureField(
                    draftOAuth.appType == .desktop ? "Client Secret (optional for Desktop)" : "Google Client Secret",
                    text: $draftOAuth.clientSecret
                )
                .textFieldStyle(.roundedBorder)

                Toggle("Enable Permanently Emptying Trash (mail.google.com)", isOn: $draftOAuth.enableDeletionScope)
            }

            Section {
                Text("Create a Desktop App OAuth 2.0 Client ID in Google Cloud Console with the Gmail API and People API enabled. Prosciutto uses loopback PKCE (127.0.0.1) and stores tokens in your macOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("Save OAuth Settings") {
                        var updated = viewModel.settings
                        updated.oauth = draftOAuth
                        Task { await viewModel.saveSettings(updated) }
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
                    Toggle("Enable Permanently Emptying Trash", isOn: Binding(
                        get: { viewModel.settings.oauth.enableDeletionScope },
                        set: { enabled in
                            var updated = viewModel.settings
                            updated.oauth.enableDeletionScope = enabled
                            Task { await viewModel.saveSettings(updated) }
                            if enabled && !viewModel.accounts.isEmpty && !viewModel.canEmptyTrash(for: .unified) {
                                showResignInPrompt = true
                            }
                        }
                    ))

                    if viewModel.settings.oauth.enableDeletionScope && !viewModel.accounts.isEmpty && !viewModel.canEmptyTrash(for: .unified) {
                        HStack {
                            Text("Re-sign in required to grant Google Trash deletion access.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Re-sign In…") {
                                Task { await viewModel.resignInAccountsForUpdatedScopes() }
                            }
                            .controlSize(.small)
                            .disabled(viewModel.isSigningIn)
                        }
                    }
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
}
