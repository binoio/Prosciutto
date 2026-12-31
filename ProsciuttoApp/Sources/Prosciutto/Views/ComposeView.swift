import ProsciuttoCore
import SwiftUI

/// Standalone macOS window for composing, replying, or forwarding an email.
struct ComposeView: View {
    @Bindable var viewModel: MailViewModel
    let request: ComposeWindowRequest

    @Environment(\.dismiss) private var dismiss

    @State private var accountID: UUID?
    @State private var payload: ComposePayload
    @State private var autocompleteSuggestions: [ContactEntry] = []
    @State private var showCcBcc: Bool = false
    @State private var isSending: Bool = false
    @State private var isSavingDraft: Bool = false
    @State private var localError: String?
    @State private var localStatus: String?
    @State private var activeRecipientField: RecipientField? = nil

    enum RecipientField {
        case to, cc, bcc
    }

    init(viewModel: MailViewModel, request: ComposeWindowRequest) {
        self.viewModel = viewModel
        self.request = request
        _accountID = State(initialValue: request.accountID ?? viewModel.accounts.first?.id)
        _payload = State(initialValue: request.payload)
        _showCcBcc = State(initialValue: !request.payload.cc.isEmpty || !request.payload.bcc.isEmpty)
    }

    private var windowTitle: String {
        let trimmed = payload.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? request.title : trimmed
    }

    private var canSend: Bool {
        !isSending && !payload.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if let localError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(localError)
                        .font(.caption)
                    Spacer()
                    Button {
                        self.localError = nil
                    } label: {
                        Image(systemName: "xmark").font(.caption)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
            }

            // Address fields
            VStack(spacing: 8) {
                HStack {
                    Text("From:")
                        .frame(width: 58, alignment: .trailing)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $accountID) {
                        ForEach(viewModel.accounts) { account in
                            Text(accountPickerLabel(account)).tag(Optional(account.id))
                        }
                    }
                    .labelsHidden()
                    Spacer()
                    if let localStatus {
                        Text(localStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Toggle("HTML", isOn: $payload.isHTML)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Button(showCcBcc ? "Hide Cc/Bcc" : "Cc/Bcc") {
                        showCcBcc.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                recipientRow(label: "To:", text: $payload.to, field: .to)

                if showCcBcc {
                    recipientRow(label: "Cc:", text: $payload.cc, field: .cc)
                    recipientRow(label: "Bcc:", text: $payload.bcc, field: .bcc)
                }

                if !autocompleteSuggestions.isEmpty, let field = activeRecipientField {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(autocompleteSuggestions) { contact in
                            Button {
                                applySuggestion(contact, to: field)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        if let name = contact.name, !name.isEmpty {
                                            Text(name).font(.callout.weight(.medium))
                                        }
                                        Text(contact.email)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(contactSourceLabel(contact.source))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.leading, 64)
                }

                HStack {
                    Text("Subject:")
                        .frame(width: 58, alignment: .trailing)
                        .foregroundStyle(.secondary)
                    TextField("Subject", text: $payload.subject)
                        .textFieldStyle(.plain)
                }
            }
            .padding(14)

            Divider()

            TextEditor(text: $payload.body)
                .font(.body)
                .padding(10)
                .frame(minHeight: 300)
        }
        .navigationTitle(windowTitle)
        .frame(minWidth: 560, minHeight: 460)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    sendNow()
                } label: {
                    if isSending {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Send", systemImage: "paperplane.fill")
                    }
                }
                .help("Send Message (⌘↩)")
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)

                Button {
                    saveDraftNow()
                } label: {
                    if isSavingDraft {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Save Draft", systemImage: "square.and.arrow.down")
                    }
                }
                .help("Save Draft (⌘S)")
                .disabled(isSavingDraft || accountID == nil)
                .keyboardShortcut("s", modifiers: .command)
            }
        }
    }

    private func sendNow() {
        isSending = true
        localError = nil
        Task {
            do {
                try await viewModel.sendMessage(accountID: accountID, payload: payload)
                dismiss()
            } catch {
                localError = error.localizedDescription
            }
            isSending = false
        }
    }

    private func saveDraftNow() {
        guard let accountID else { return }
        isSavingDraft = true
        localError = nil
        Task {
            do {
                payload.draftID = try await viewModel.saveDraft(accountID: accountID, payload: payload)
                localStatus = "Draft saved"
            } catch {
                localError = error.localizedDescription
            }
            isSavingDraft = false
        }
    }

    private func accountPickerLabel(_ account: MailAccount) -> String {
        if account.effectiveDisplayName != account.email {
            return "\(account.effectiveDisplayName) <\(account.email)>"
        }
        return account.email
    }

    private func contactSourceLabel(_ source: ContactSource) -> String {
        switch source {
        case .recent: return "Recent"
        case .google: return "Google"
        case .macOS: return "Mac Contact"
        }
    }

    private func recipientRow(label: String, text: Binding<String>, field: RecipientField) -> some View {
        HStack {
            Text(label)
                .frame(width: 58, alignment: .trailing)
                .foregroundStyle(.secondary)
            TextField("recipient@example.com", text: text)
                .textFieldStyle(.plain)
                .onChange(of: text.wrappedValue) { _, newValue in
                    activeRecipientField = field
                    Task {
                        autocompleteSuggestions = await viewModel.autocompleteContacts(for: newValue)
                    }
                }
        }
    }

    private func applySuggestion(_ contact: ContactEntry, to field: RecipientField) {
        func replaceLastToken(in existing: String) -> String {
            var parts = existing.split(separator: ",", omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: .whitespaces)
            }
            if parts.isEmpty {
                return contact.formattedAddress + ", "
            }
            parts[parts.count - 1] = contact.formattedAddress
            return parts.joined(separator: ", ") + ", "
        }

        switch field {
        case .to:
            payload.to = replaceLastToken(in: payload.to)
        case .cc:
            payload.cc = replaceLastToken(in: payload.cc)
        case .bcc:
            payload.bcc = replaceLastToken(in: payload.bcc)
        }
        autocompleteSuggestions = []
    }
}
