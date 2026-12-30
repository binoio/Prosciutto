import ProsciuttoCore
import SwiftUI

struct ComposeView: View {
    @Bindable var viewModel: MailViewModel
    @State private var showCcBcc: Bool = false
    @State private var isSending: Bool = false
    @State private var activeRecipientField: RecipientField? = nil

    enum RecipientField {
        case to, cc, bcc
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header bar
            HStack {
                Text(viewModel.composeTitle)
                    .font(.headline)
                Spacer()
                Toggle("HTML", isOn: $viewModel.composePayload.isHTML)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.bar)

            Divider()

            // Address fields
            VStack(spacing: 8) {
                HStack {
                    Text("From:")
                        .frame(width: 58, alignment: .trailing)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $viewModel.composeAccountID) {
                        ForEach(viewModel.accounts) { account in
                            Text(account.email).tag(Optional(account.id))
                        }
                    }
                    .labelsHidden()
                    Spacer()
                    Button(showCcBcc ? "Hide Cc/Bcc" : "Cc/Bcc") {
                        showCcBcc.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                recipientRow(label: "To:", text: $viewModel.composePayload.to, field: .to)

                if showCcBcc || !viewModel.composePayload.cc.isEmpty || !viewModel.composePayload.bcc.isEmpty {
                    recipientRow(label: "Cc:", text: $viewModel.composePayload.cc, field: .cc)
                    recipientRow(label: "Bcc:", text: $viewModel.composePayload.bcc, field: .bcc)
                }

                if !viewModel.autocompleteSuggestions.isEmpty, let field = activeRecipientField {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(viewModel.autocompleteSuggestions) { contact in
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
                                    Text(contact.source == .recent ? "Recent" : "Contact")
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
                    TextField("Subject", text: $viewModel.composePayload.subject)
                        .textFieldStyle(.plain)
                }
            }
            .padding(14)

            Divider()

            TextEditor(text: $viewModel.composePayload.body)
                .font(.body)
                .padding(10)
                .frame(minHeight: 260)

            Divider()

            // Footer actions
            HStack {
                Button("Discard") {
                    viewModel.isPresentingCompose = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Save Draft") {
                    Task { await viewModel.saveComposedDraft() }
                }

                Spacer()

                Button {
                    isSending = true
                    Task {
                        _ = await viewModel.sendComposedMessage()
                        isSending = false
                    }
                } label: {
                    if isSending {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Send", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.prosciuttoAccent)
                .disabled(isSending || viewModel.composePayload.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(14)
        }
        .frame(width: 640, height: 540)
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
                    Task { await viewModel.updateAutocomplete(for: newValue) }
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
            viewModel.composePayload.to = replaceLastToken(in: viewModel.composePayload.to)
        case .cc:
            viewModel.composePayload.cc = replaceLastToken(in: viewModel.composePayload.cc)
        case .bcc:
            viewModel.composePayload.bcc = replaceLastToken(in: viewModel.composePayload.bcc)
        }
        viewModel.autocompleteSuggestions = []
    }
}
