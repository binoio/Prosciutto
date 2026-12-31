import ProsciuttoCore
import SwiftUI

@main
struct ProsciuttoApp: App {
    @NSApplicationDelegateAdaptor(SparkleAppDelegate.self) private var appDelegate
    @State private var viewModel = MailViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Prosciutto", id: "main") {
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
            CommandGroup(replacing: .appInfo) {
                Button("About Prosciutto") {
                    openWindow(id: "about")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Divider()
                CheckForUpdatesView(viewModel: appDelegate.updaterViewModel)
            }

            CommandGroup(after: .sidebar) {
                Button(viewModel.settings.showStatusBar ? "Hide Status Bar" : "Show Status Bar") {
                    Task { await viewModel.toggleStatusBar() }
                }
                .keyboardShortcut("/", modifiers: .command)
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
                    openWindow(id: "compose-window", value: viewModel.makeNewComposeRequest())
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(viewModel.accounts.isEmpty)

                Button("New Prosciutto Window") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Empty Trash…") {
                    viewModel.requestEmptyTrashForCurrentScope()
                }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!viewModel.canEmptyTrashForCurrentScope)
            }

            CommandMenu("Mailbox") {
                Button("Check Messages") {
                    Task { await viewModel.loadMessages(refresh: true) }
                }
                .keyboardShortcut("n", modifiers: [.command, .shift, .option])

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
                Button("Open in New Window") {
                    if let msg = viewModel.primarySelectedMessage {
                        openWindow(id: "message-window", value: MessageWindowRequest(summary: msg))
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(viewModel.primarySelectedMessage == nil)

                Divider()

                Button("Reply") {
                    if let detail = viewModel.activeMessageDetail {
                        openWindow(id: "compose-window", value: viewModel.makeReplyComposeRequest(for: detail, replyAll: false))
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.activeMessageDetail == nil)

                Button("Reply All") {
                    if let detail = viewModel.activeMessageDetail {
                        openWindow(id: "compose-window", value: viewModel.makeReplyComposeRequest(for: detail, replyAll: true))
                    }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(viewModel.activeMessageDetail == nil)

                Button("Forward") {
                    if let detail = viewModel.activeMessageDetail {
                        openWindow(id: "compose-window", value: viewModel.makeForwardComposeRequest(for: detail))
                    }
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

                Button(viewModel.shouldMarkSelectionAsRead ? "Mark as Read" : "Mark as Unread") {
                    Task { await viewModel.toggleReadStateForSelection() }
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(viewModel.selectedMessageIDs.isEmpty)

                Divider()

                Button("Next Message") {
                    Task { await viewModel.selectRelativeMessage(offset: 1) }
                }
                .keyboardShortcut(.downArrow, modifiers: .command)

                Button("Previous Message") {
                    Task { await viewModel.selectRelativeMessage(offset: -1) }
                }
                .keyboardShortcut(.upArrow, modifiers: .command)
            }
        }

        WindowGroup("Message", id: "message-window", for: MessageWindowRequest.self) { $request in
            if let request {
                MessageWindowView(viewModel: viewModel, request: request)
            }
        }
        .defaultSize(width: 780, height: 640)

        WindowGroup("New Message", id: "compose-window", for: ComposeWindowRequest.self) { $request in
            if let request {
                ComposeView(viewModel: viewModel, request: request)
            }
        }
        .defaultSize(width: 660, height: 560)

        Window("About Prosciutto", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView(
                viewModel: viewModel,
                updaterViewModel: appDelegate.updaterViewModel
            )
        }

        MenuBarExtra {
            MenuBarExtraView(viewModel: viewModel)
        } label: {
            Image(systemName: "envelope.fill")
        }
        .menuBarExtraStyle(.window)
    }
}
