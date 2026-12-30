import SwiftUI

struct OnboardingView: View {
    @Bindable var viewModel: MailViewModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#E53935"), Color(hex: "#B71C1C")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                    .shadow(color: Color.prosciuttoAccent.opacity(0.3), radius: 14, y: 6)

                Image(systemName: "envelope.open.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 8) {
                Text("Welcome to Prosciutto")
                    .font(.largeTitle.bold())
                Text("A fast, native macOS client for your unified Gmail mailboxes.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if !viewModel.settings.oauth.isConfigured {
                VStack(alignment: .leading, spacing: 12) {
                    stepRow(
                        number: "1",
                        title: "Configure Google OAuth Client ID",
                        subtitle: "Add your Google Desktop App Client ID in Settings (⌘,).",
                        done: false
                    )
                    stepRow(
                        number: "2",
                        title: "Connect one or more Gmail accounts",
                        subtitle: "Sign in securely via Google OAuth2 with PKCE. Tokens are stored in your macOS Keychain.",
                        done: !viewModel.accounts.isEmpty
                    )
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: 480)
            }

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.startGoogleSignIn() }
                } label: {
                    if viewModel.isSigningIn {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.horizontal, 4)
                    } else {
                        Label("Sign in with Google", systemImage: "person.badge.plus")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.prosciuttoAccent)
                .controlSize(.large)
                .disabled(!viewModel.settings.oauth.isConfigured || viewModel.isSigningIn)

                Button {
                    openSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .controlSize(.large)
            }

            if viewModel.settings.oauth.isConfigured {
                Text("Tokens are stored securely in your macOS Keychain. You can connect multiple Gmail accounts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stepRow(number: String, title: String, subtitle: String, done: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(done ? Color.green : Color.prosciuttoAccent.opacity(0.15))
                    .frame(width: 26, height: 26)
                if done {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                } else {
                    Text(number)
                        .font(.caption.bold())
                        .foregroundStyle(Color.prosciuttoAccent)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
