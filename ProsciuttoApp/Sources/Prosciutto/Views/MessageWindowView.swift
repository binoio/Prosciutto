import ProsciuttoCore
import SwiftUI

/// Standalone window for reading a double-clicked message.
struct MessageWindowView: View {
    @Bindable var viewModel: MailViewModel
    let request: MessageWindowRequest

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    @State private var detail: MailMessageDetail?
    @State private var errorMessage: String?
    @State private var isLoading: Bool = true

    var body: some View {
        Group {
            if let errorMessage {
                ContentUnavailableView(
                    "Unable to Load Message",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
            } else if let detail {
                VStack(spacing: 0) {
                    headerView(detail)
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
            } else if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(detail?.subject.isEmpty == false ? (detail?.subject ?? request.subject) : request.subject)
        .frame(minWidth: 640, minHeight: 480)
        .toolbar {
            ToolbarItemGroup {
                if let detail {
                    Button {
                        openWindow(id: "compose-window", value: viewModel.makeReplyComposeRequest(for: detail, replyAll: false))
                    } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }
                    .help("Reply")

                    Button {
                        openWindow(id: "compose-window", value: viewModel.makeReplyComposeRequest(for: detail, replyAll: true))
                    } label: {
                        Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                    }
                    .help("Reply All")

                    Button {
                        openWindow(id: "compose-window", value: viewModel.makeForwardComposeRequest(for: detail))
                    } label: {
                        Label("Forward", systemImage: "arrowshape.turn.up.right")
                    }
                    .help("Forward")

                    Divider()

                    Button {
                        Task {
                            await viewModel.archiveMessage(accountID: detail.accountID, messageID: detail.id)
                            dismiss()
                        }
                    } label: {
                        Label("Archive", systemImage: "archivebox")
                    }
                    .help("Archive")

                    Button {
                        Task {
                            await viewModel.trashMessage(accountID: detail.accountID, messageID: detail.id)
                            dismiss()
                        }
                    } label: {
                        Label("Move to Trash", systemImage: "trash")
                    }
                    .help("Move to Trash")
                }
            }
        }
        .task(id: request) {
            isLoading = true
            errorMessage = nil
            do {
                detail = try await viewModel.fetchMessageDetail(
                    accountID: request.accountID,
                    messageID: request.messageID
                )
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func headerView(_ detail: MailMessageDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(detail.subject.isEmpty ? "(No Subject)" : detail.subject)
                .font(.title2.bold())
                .textSelection(.enabled)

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
}
