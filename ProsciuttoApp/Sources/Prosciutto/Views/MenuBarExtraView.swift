import AppKit
import ProsciuttoCore
import SwiftUI

struct MenuBarExtraView: View {
    @Bindable var viewModel: MailViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Prosciutto", systemImage: "envelope.fill")
                    .font(.headline)
                    .foregroundStyle(Color.prosciuttoAccent)
                Spacer()
                if viewModel.unreadCount > 0 {
                    Text("\(viewModel.unreadCount) unread")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.prosciuttoAccent.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.prosciuttoAccent)
                }
            }

            Divider()

            if viewModel.accounts.isEmpty {
                Text("No Gmail accounts connected.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Accounts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(viewModel.accounts) { account in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hex: account.accentHex))
                                .frame(width: 8, height: 8)
                            Text(account.effectiveDisplayName)
                                .font(.callout)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }

                let recentUnread = viewModel.messages.filter(\.isUnread).prefix(4)
                if !recentUnread.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent Unread")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(Array(recentUnread), id: \.compositeID) { msg in
                            Button {
                                viewModel.selectedMessageIDs = [msg.compositeID]
                                NSApp.activate(ignoringOtherApps: true)
                                Task { await viewModel.openSelectedMessage() }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(viewModel.resolvedSenderName(for: msg))
                                        .font(.caption.bold())
                                        .lineLimit(1)
                                    Text(msg.displaySubject)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Open", systemImage: "macwindow")
                }

                Button {
                    openWindow(id: "compose-window", value: viewModel.makeNewComposeRequest())
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Compose", systemImage: "square.and.pencil")
                }
                .disabled(viewModel.accounts.isEmpty)

                Spacer()

                Button {
                    Task { await viewModel.loadMessages(refresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Check Messages")
                .disabled(viewModel.accounts.isEmpty)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .help("Quit Prosciutto")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
    }
}
