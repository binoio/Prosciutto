import ProsciuttoCore
import SwiftUI

struct ContentView: View {
    @Bindable var viewModel: MailViewModel
    @Environment(\.openWindow) private var openWindow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showEmptyConfirm: Bool = false

    var body: some View {
        Group {
            if viewModel.accounts.isEmpty {
                OnboardingView(viewModel: viewModel)
            } else {
                VStack(spacing: 0) {
                    NavigationSplitView(columnVisibility: $columnVisibility) {
                        sidebarView
                            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
                    } content: {
                        messageListView
                            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 480)
                    } detail: {
                        messageDetailView
                    }

                    if viewModel.settings.showStatusBar {
                        Divider()
                        statusBarView
                    }
                }
            }
        }
        .sheet(isPresented: $viewModel.isPresentingNewLabel) {
            newLabelSheet
        }
        .confirmationDialog(
            "Permanently empty \(viewModel.pendingEmptyTrashTarget?.displayTitle ?? viewModel.selectedMailbox.title)?",
            isPresented: Binding(
                get: { showEmptyConfirm || viewModel.pendingEmptyTrashTarget != nil },
                set: { isPresented in
                    if !isPresented {
                        showEmptyConfirm = false
                        viewModel.pendingEmptyTrashTarget = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button(
                "Empty \(viewModel.pendingEmptyTrashTarget?.displayTitle ?? viewModel.selectedMailbox.title)",
                role: .destructive
            ) {
                if let target = viewModel.pendingEmptyTrashTarget {
                    Task { await viewModel.performEmptyTrash(target) }
                } else {
                    Task { await viewModel.emptyCurrentTrashOrSpam() }
                }
            }
            Button("Cancel", role: .cancel) {
                showEmptyConfirm = false
                viewModel.pendingEmptyTrashTarget = nil
            }
        } message: {
            Text("All messages in \(viewModel.pendingEmptyTrashTarget?.displayTitle ?? viewModel.selectedMailbox.title) will be permanently deleted and cannot be recovered.")
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        List(selection: Binding(
            get: { viewModel.selectedMailbox },
            set: { newValue in
                Task { await viewModel.selectMailbox(newValue) }
            }
        )) {
            Section("Unified Mailboxes") {
                ForEach(SystemMailbox.allCases) { mb in
                    Label(mb.title, systemImage: mb.systemImage)
                        .tag(MailboxSelection.unified(mb))
                        .contextMenu {
                            if mb == .trash {
                                Button("Empty Trash…", role: .destructive) {
                                    viewModel.requestEmptyTrash(target: .unified)
                                }
                                .disabled(!viewModel.canEmptyTrash(for: .unified))
                            }
                        }
                }
            }

            ForEach(viewModel.accounts) { account in
                Section {
                    ForEach([SystemMailbox.inbox, .starred, .sent, .drafts, .spam, .trash, .allMail]) { mb in
                        Label(mb.title, systemImage: mb.systemImage)
                            .tag(MailboxSelection.accountSystem(accountID: account.id, mailbox: mb))
                            .contextMenu {
                                if mb == .trash {
                                    let target = MailViewModel.EmptyTrashTarget.account(account.id, account.effectiveDisplayName)
                                    Button("Empty Trash…", role: .destructive) {
                                        viewModel.requestEmptyTrash(target: target)
                                    }
                                    .disabled(!viewModel.canEmptyTrash(for: target))
                                }
                            }
                    }

                    let labels = viewModel.userLabelsByAccount[account.id] ?? []
                    if !labels.isEmpty {
                        ForEach(labels) { label in
                            Label(label.name, systemImage: "tag")
                                .tag(MailboxSelection.accountLabel(accountID: account.id, label: label))
                        }
                    }

                    Button {
                        viewModel.newLabelAccountID = account.id
                        viewModel.newLabelName = ""
                        viewModel.isPresentingNewLabel = true
                    } label: {
                        Label("New Label…", systemImage: "plus")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } header: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: account.accentHex))
                            .frame(width: 8, height: 8)
                        Text(account.effectiveDisplayName)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openWindow(id: "compose-window", value: viewModel.makeNewComposeRequest())
                } label: {
                    Label("Compose", systemImage: "square.and.pencil")
                }
                .help("New Message (⌘N)")
            }
        }
    }

    // MARK: - Message List

    private var messageListView: some View {
        VStack(spacing: 0) {
            if let error = viewModel.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(error)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        viewModel.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
            }

            if viewModel.selectedMailbox.isTrashOrSpam && !viewModel.messages.isEmpty {
                HStack {
                    Text("Messages in \(viewModel.selectedMailbox.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Empty \(viewModel.selectedMailbox.title)") {
                        if viewModel.selectedMailbox.gmailLabelID == "TRASH" {
                            viewModel.requestEmptyTrashForCurrentScope()
                        } else {
                            showEmptyConfirm = true
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.selectedMailbox.gmailLabelID == "TRASH" && !viewModel.canEmptyTrashForCurrentScope)
                    .help(
                        viewModel.selectedMailbox.gmailLabelID == "TRASH" && !viewModel.canEmptyTrashForCurrentScope
                            ? "Enable Permanently Emptying Trash in Settings → Advanced and re-sign in to enable this action."
                            : "Permanently delete all messages in \(viewModel.selectedMailbox.title)"
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.bar)
                Divider()
            }

            if viewModel.showSlowLoadingIndicator && viewModel.messages.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading \(viewModel.selectedMailbox.title)…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.messages.isEmpty && !viewModel.isLoadingList {
                ContentUnavailableView(
                    viewModel.isSearching ? "No Search Results" : "No Messages",
                    systemImage: viewModel.isSearching ? "magnifyingglass" : "tray",
                    description: Text(
                        viewModel.isSearching
                            ? "Try a different Gmail search query."
                            : "This mailbox is empty."
                    )
                )
            } else {
                List(selection: $viewModel.selectedMessageIDs) {
                    ForEach(viewModel.messages, id: \.compositeID) { msg in
                        messageRow(msg)
                            .tag(msg.compositeID)
                    }

                    if viewModel.hasMoreMessages {
                        HStack {
                            Spacer()
                            Button {
                                Task { await viewModel.loadMoreMessages() }
                            } label: {
                                if viewModel.isLoadingMore {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Load More")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { selectedIDs in
                    let targets = viewModel.messages.filter { selectedIDs.contains($0.compositeID) }
                    if let first = targets.first {
                        messageContextMenu(for: first, targets: targets)
                    }
                } primaryAction: { selectedIDs in
                    for id in selectedIDs {
                        if let msg = viewModel.messages.first(where: { $0.compositeID == id }) {
                            openWindow(id: "message-window", value: MessageWindowRequest(summary: msg))
                        }
                    }
                }
                .onChange(of: viewModel.selectedMessageIDs) { _, _ in
                    Task { await viewModel.openSelectedMessage() }
                }
            }
        }
        .navigationTitle(viewModel.selectedMailbox.title)
        .navigationSubtitle(subtitleText)
        .searchable(text: $viewModel.searchQuery, placement: .toolbar, prompt: "Search Gmail")
        .onSubmit(of: .search) {
            Task { await viewModel.loadMessages(refresh: true) }
        }
        .onChange(of: viewModel.searchQuery) { _, newValue in
            if newValue.isEmpty && viewModel.isSearching {
                Task { await viewModel.loadMessages(refresh: true) }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await viewModel.loadMessages(refresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(viewModel.isLoadingList ? 360 : 0))
                        .animation(
                            viewModel.isLoadingList
                                ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                : .default,
                            value: viewModel.isLoadingList
                        )
                }
                .disabled(viewModel.isLoadingList)
                .help("Check Messages (⇧⌥⌘N)")

                if !viewModel.selectedMessageIDs.isEmpty {
                    let targets = viewModel.selectedSummaries()
                    Button {
                        Task { await viewModel.archiveMessages(targets) }
                    } label: {
                        Label("Archive", systemImage: "archivebox")
                    }
                    .help("Archive (⌘E)")

                    Button {
                        Task {
                            if viewModel.selectedMailbox.isTrashOrSpam {
                                await viewModel.permanentDeleteMessages(targets)
                            } else {
                                await viewModel.trashMessages(targets)
                            }
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .help(viewModel.selectedMailbox.isTrashOrSpam ? "Permanently Delete" : "Move to Trash (⌘⌫)")
                }
            }
        }
    }

    private var subtitleText: String {
        if viewModel.isSearching {
            return "\(viewModel.messages.count) results"
        }
        let unread = viewModel.unreadCount
        return unread > 0 ? "\(viewModel.messages.count) messages, \(unread) unread" : "\(viewModel.messages.count) messages"
    }

    private func messageRow(_ msg: MailMessageSummary) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 6) {
                Circle()
                    .fill(msg.isUnread ? Color.prosciuttoAccent : Color.clear)
                    .frame(width: 8, height: 8)
                    .padding(.top, 5)

                Button {
                    Task { await viewModel.toggleStar(for: msg) }
                } label: {
                    Image(systemName: msg.isStarred ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(msg.isStarred ? .yellow : .secondary.opacity(0.5))
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(viewModel.resolvedSenderName(for: msg))
                        .font(.callout)
                        .fontWeight(msg.isUnread ? .bold : .medium)
                        .lineLimit(1)

                    Spacer()

                    Text(formattedRelativeDate(msg.internalDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Text(msg.displaySubject)
                    .font(.callout)
                    .fontWeight(msg.isUnread ? .semibold : .regular)
                    .lineLimit(1)

                Text(msg.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                if case .unified = viewModel.selectedMailbox, viewModel.accounts.count > 1 {
                    let acct = viewModel.account(for: msg.accountID)
                    let accent = acct?.accentHex ?? "#D93025"
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color(hex: accent))
                            .frame(width: 6, height: 6)
                        Text(acct?.effectiveDisplayName ?? msg.accountEmail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func messageContextMenu(for msg: MailMessageSummary, targets: [MailMessageSummary]) -> some View {
        Button("Open in New Window") {
            openWindow(id: "message-window", value: MessageWindowRequest(summary: msg))
        }
        Divider()
        let anyUnread = targets.contains(where: \.isUnread)
        Button(anyUnread ? "Mark as Read" : "Mark as Unread") {
            Task { await viewModel.markMessages(targets, read: anyUnread) }
        }
        Button(msg.isStarred ? "Remove Star" : "Add Star") {
            Task { await viewModel.toggleStar(for: msg) }
        }
        Divider()
        Button("Archive") {
            Task { await viewModel.archiveMessages(targets) }
        }
        if msg.isInTrash {
            Button("Move out of Trash") {
                Task { await viewModel.untrashMessages(targets) }
            }
            Button("Permanently Delete", role: .destructive) {
                Task { await viewModel.permanentDeleteMessages(targets) }
            }
        } else {
            Button("Move to Trash", role: .destructive) {
                Task { await viewModel.trashMessages(targets) }
            }
        }
    }

    // MARK: - Message Detail

    private var messageDetailView: some View {
        Group {
            if viewModel.selectedMessageIDs.count > 1 {
                ContentUnavailableView(
                    "\(viewModel.selectedMessageIDs.count) Messages Selected",
                    systemImage: "envelope.stack",
                    description: Text("Use the toolbar or Message menu to archive, mark read/unread, or delete selected messages.")
                )
            } else if viewModel.isLoadingDetail {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading message…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let detail = viewModel.activeMessageDetail {
                VStack(spacing: 0) {
                    detailHeader(detail)
                    Divider()
                    if detail.hasHTML {
                        HTMLMessageView(
                            html: detail.htmlBody,
                            blockRemoteImages: viewModel.settings.blockRemoteImages
                        )
                    } else {
                        ScrollView {
                            Text(detail.textBody)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(20)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "No Message Selected",
                    systemImage: "envelope.open",
                    description: Text("Select a message from the list to read it.")
                )
            }
        }
    }

    private func detailHeader(_ detail: MailMessageDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(detail.subject.isEmpty ? "(No Subject)" : detail.subject)
                    .font(.title2.bold())
                    .textSelection(.enabled)

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        openWindow(id: "compose-window", value: viewModel.makeReplyComposeRequest(for: detail, replyAll: false))
                    } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }
                    .help("Reply (⌘R)")

                    Button {
                        openWindow(id: "compose-window", value: viewModel.makeReplyComposeRequest(for: detail, replyAll: true))
                    } label: {
                        Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                    }
                    .help("Reply All (⇧⌘R)")

                    Button {
                        openWindow(id: "compose-window", value: viewModel.makeForwardComposeRequest(for: detail))
                    } label: {
                        Label("Forward", systemImage: "arrowshape.turn.up.right")
                    }
                    .help("Forward (⇧⌘F)")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("From:")
                        .foregroundStyle(.secondary)
                    Text(viewModel.resolvedFromDisplay(for: detail.from))
                        .fontWeight(.medium)
                        .textSelection(.enabled)
                    Spacer()
                    Text(detail.dateHeader)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .font(.callout)

                if !detail.to.isEmpty {
                    HStack(alignment: .top) {
                        Text("To:")
                            .foregroundStyle(.secondary)
                        Text(detail.to)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }
                    .font(.caption)
                }

                if !detail.cc.isEmpty {
                    HStack(alignment: .top) {
                        Text("Cc:")
                            .foregroundStyle(.secondary)
                        Text(detail.cc)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(16)
        .background(.background)
    }

    // MARK: - Status Bar

    private var statusBarView: some View {
        HStack(spacing: 8) {
            if viewModel.isLoadingList || viewModel.isSyncingContacts {
                ProgressView()
                    .controlSize(.mini)
            }
            Text(viewModel.statusMessage ?? "\(viewModel.selectedMailbox.title) · \(subtitleText)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Text("\(viewModel.accounts.count) account\(viewModel.accounts.count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    // MARK: - New Label Sheet

    private var newLabelSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create Gmail Label")
                .font(.headline)

            TextField("Label name", text: $viewModel.newLabelName)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    Task { await viewModel.createNewLabel() }
                }

            HStack {
                Spacer()
                Button("Cancel") {
                    viewModel.isPresentingNewLabel = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Create") {
                    Task { await viewModel.createNewLabel() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.prosciuttoAccent)
                .disabled(viewModel.newLabelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func formattedRelativeDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        } else if cal.isDateInYesterday(date) {
            return "Yesterday"
        } else {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}
