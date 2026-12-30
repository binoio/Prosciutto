import ProsciuttoCore
import SwiftUI

@main
struct ProsciuttoApp: App {
    @NSApplicationDelegateAdaptor(SparkleAppDelegate.self) private var appDelegate
    @State private var viewModel = MailViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Prosciutto", id: "main") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 620)
                .task {
                    appDelegate.onReopenMainWindow = {
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    await viewModel.bootstrap()
                }
        }
        .defaultSize(width: 1220, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    appDelegate.updaterViewModel.checkForUpdates()
                }
                .disabled(!appDelegate.updaterViewModel.canCheckForUpdates)
            }

            CommandGroup(before: .windowList) {
                Button("Show Prosciutto Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("0", modifiers: .command)
                Divider()
            }

            CommandGroup(replacing: .newItem) {
                Button("New Message") {
                    viewModel.beginNewMessage()
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(viewModel.accounts.isEmpty)
            }

            CommandMenu("Mailbox") {
                Button("Refresh") {
                    Task { await viewModel.loadMessages(refresh: true) }
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("Unified Inbox") {
                    Task { await viewModel.selectMailbox(.unified(.inbox)) }
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Unified Sent") {
                    Task { await viewModel.selectMailbox(.unified(.sent)) }
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Unified Drafts") {
                    Task { await viewModel.selectMailbox(.unified(.drafts)) }
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("Unified Trash") {
                    Task { await viewModel.selectMailbox(.unified(.trash)) }
                }
                .keyboardShortcut("4", modifiers: .command)

                Button("Unified All Mail") {
                    Task { await viewModel.selectMailbox(.unified(.allMail)) }
                }
                .keyboardShortcut("5", modifiers: .command)
            }

            CommandMenu("Message") {
                Button("Reply") {
                    viewModel.beginReply(replyAll: false)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(viewModel.activeMessageDetail == nil)

                Button("Reply All") {
                    viewModel.beginReply(replyAll: true)
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(viewModel.activeMessageDetail == nil)

                Button("Forward") {
                    viewModel.beginForward()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(viewModel.activeMessageDetail == nil)

                Divider()

                Button("Archive") {
                    let targets = viewModel.selectedSummaries()
                    Task { await viewModel.archiveMessages(targets) }
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(viewModel.selectedMessageIDs.isEmpty)

                Button("Move to Trash") {
                    let targets = viewModel.selectedSummaries()
                    Task { await viewModel.trashMessages(targets) }
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(viewModel.selectedMessageIDs.isEmpty)

                Button("Mark as Read") {
                    let targets = viewModel.selectedSummaries()
                    Task { await viewModel.markMessages(targets, read: true) }
                }
                .disabled(viewModel.selectedMessageIDs.isEmpty)

                Button("Mark as Unread") {
                    let targets = viewModel.selectedSummaries()
                    Task { await viewModel.markMessages(targets, read: false) }
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(viewModel.selectedMessageIDs.isEmpty)

                Divider()

                Button("Next Message") {
                    Task { await viewModel.selectRelativeMessage(offset: 1) }
                }
                .keyboardShortcut(.downArrow, modifiers: .option)

                Button("Previous Message") {
                    Task { await viewModel.selectRelativeMessage(offset: -1) }
                }
                .keyboardShortcut(.upArrow, modifiers: .option)
            }
        }

        Settings {
            SettingsView(
                viewModel: viewModel,
                updaterViewModel: appDelegate.updaterViewModel
            )
        }

        MenuBarExtra {
            MenuBarExtraView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: viewModel.unreadCount > 0 ? "envelope.badge.fill" : "envelope.fill")
                if viewModel.unreadCount > 0 {
                    Text("\(viewModel.unreadCount)")
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
