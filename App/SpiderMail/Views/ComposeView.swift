import SpiderStore
import SpiderSync
import SwiftUI
import UniformTypeIdentifiers

/// One compose window per draft. The draft is the source of truth: it is loaded from the
/// encrypted store, saved as you type (debounced) and on close, and handed to the outgoing
/// queue on Send.
struct ComposeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    let draftID: Int64

    @State private var message: OutgoingMessage?
    @State private var lastSaved: OutgoingMessage?
    @State private var note: String?
    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var showBcc = false
    @State private var subject = ""
    /// The body as edited; converted to `RichText` (and its plain text) on save.
    @State private var content = NSAttributedString()
    @StateObject private var format = RichTextController()
    @State private var attachments: [OutgoingAttachment] = []
    @State private var importing = false
    @State private var confirmDiscard = false
    @State private var sending = false
    @State private var closed = false
    enum Field: Hashable { case to, cc, bcc }
    @FocusState private var focusedField: Field?
    /// Bumped when From changes, so autosave notices.
    @State private var fromChanged = 0
    @State private var namingTemplate = false
    @State private var templateName = ""

    var body: some View {
        VStack(spacing: 0) {
            if let note {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.yellow.opacity(0.15))
            }
            Form {
                let identities = model.identities(forDraft: draftID)
                if identities.count > 1, message != nil {
                    Picker("From:", selection: Binding(get: { message?.from ?? identities[0] }, set: { message?.from = $0; fromChanged += 1 })) {
                        ForEach(identities, id: \.self) { Text($0.display).tag($0) }
                    }
                } else if let from = model.sendingAccountEmail(draftID: draftID) {
                    LabeledContent("From:", value: from)
                }
                recipientField("To:", text: $to, field: .to)
                recipientField("Cc:", text: $cc, field: .cc)
                if showBcc { recipientField("Bcc:", text: $bcc, field: .bcc) }
                TextField("Subject:", text: $subject)
            }
            .formStyle(.columns)
            .padding()
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(suggestions.enumerated()), id: \.element.address) { index, s in
                            Button { accept(s) } label: {
                                HStack(spacing: 4) {
                                    if let name = s.name { Text(name).fontWeight(.medium) }
                                    Text(s.address).foregroundStyle(.secondary)
                                    if index == 0 { Text("⇥").foregroundStyle(.tertiary) }
                                }
                                .font(.caption).padding(.horizontal, 9).padding(.vertical, 4)
                                .background(index == 0 ? Theme.selection : Theme.field, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal).padding(.bottom, 8)
                }
                .accessibilityLabel("Suggested recipients")
            }
            Divider()
            FormatBar(controller: format)
            Divider()
            RichTextEditor(text: $content, controller: format)
            if !attachments.isEmpty {
                Divider()
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(attachments.enumerated()), id: \.offset) { index, file in
                            HStack(spacing: 4) {
                                Image(systemName: "paperclip")
                                Text(file.filename).lineLimit(1)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))
                                    .foregroundStyle(.secondary)
                                Button { attachments.remove(at: index) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain)
                                    .help("Remove attachment")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.quaternary, in: .capsule)
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .navigationTitle(subject.isEmpty ? "New Message" : subject)
        .toolbar {
            ToolbarItemGroup {
                Button { importing = true } label: { Label("Attach", systemImage: "paperclip") }
                    .help("Attach files")
                Menu {
                    ForEach(model.templates) { template in
                        Button(template.name) { insert(template) }
                    }
                    if !model.templates.isEmpty { Divider() }
                    Button("Save This Message as a Template…") { templateName = subject; namingTemplate = true }
                    if !model.templates.isEmpty {
                        Menu("Delete Template") {
                            ForEach(model.templates) { template in Button(template.name, role: .destructive) { model.deleteTemplate(template) } }
                        }
                    }
                } label: { Label("Templates", systemImage: "doc.on.doc") }
                    .help("Insert a saved text. {first_name}, {name} and {date} are filled in.")
                Toggle(isOn: $showBcc) { Label("Bcc", systemImage: "eye.slash") }
                    .help("Show Bcc")
                Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard", systemImage: "trash") }
                    .help("Discard draft")
                Menu {
                    ForEach([SnoozePreset.laterToday, .tomorrow, .nextWeek], id: \.self) { preset in
                        let date = preset.date()
                        Button("\(preset.title) · \(date.formatted(date: .abbreviated, time: .shortened))") { Task { await send(at: date) } }
                    }
                } label: { Label("Send Later", systemImage: "clock") }
                    .help("Send at a later time (while Spider Mail is open)")
                    .disabled(sending || !model.canSend(draftID: draftID) || MailAddress.parseList(to + "," + cc + "," + bcc).isEmpty)
                Button { Task { await send() } } label: { Label("Send", systemImage: "paperplane.fill") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(model.canSend(draftID: draftID) ? "Send (⌘↩)" : "Add an outgoing (SMTP) server to send")
                    .disabled(sending || !model.canSend(draftID: draftID) || MailAddress.parseList(to + "," + cc + "," + bcc).isEmpty)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls { attach(url) }
        }
        .alert("Save as Template", isPresented: $namingTemplate) {
            TextField("Name", text: $templateName)
            Button("Save") { model.saveTemplate(name: templateName, subject: subject, body: RichTextConversion.richText(content).plainText) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The subject and text are saved. Write {first_name}, {name} or {date} where they should be filled in.")
        }
        .confirmationDialog("Discard this draft?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) {
                closed = true
                model.deleteDraft(draftID)
                dismissWindow()
            }
        } message: {
            Text("The draft is deleted from this Mac. This cannot be undone.")
        }
        .task { await load() }
        .task(id: snapshot) {
            // Autosave a second after the last change.
            try? await Task.sleep(for: .seconds(1))
            await save()
        }
        .onDisappear {
            guard !closed else { return }
            Task {
                await save()
                model.mirrorDraft(draftID)  // window closed with the draft kept: copy it to the server
            }
        }
    }

    /// Everything editable, so a change restarts the autosave timer.
    private var snapshot: [String] {
        [to, cc, bcc, subject, RichTextConversion.richText(content).html, attachments.map(\.filename).joined(), "\(fromChanged)"]
    }

    private func load() async {
        guard message == nil, let loaded = await model.loadDraft(draftID) else { return }
        message = loaded.message
        lastSaved = loaded.message
        note = loaded.note
        to = MailAddress.formatList(loaded.message.to)
        cc = MailAddress.formatList(loaded.message.cc)
        bcc = MailAddress.formatList(loaded.message.bcc)
        showBcc = !loaded.message.bcc.isEmpty
        subject = loaded.message.subject
        content = RichTextConversion.attributed(loaded.message.rich ?? RichText.fromPlain(loaded.message.text))
        attachments = loaded.message.attachments
    }

    private func current() -> OutgoingMessage? {
        guard var m = message else { return nil }
        m.to = MailAddress.parseList(to)
        m.cc = MailAddress.parseList(cc)
        m.bcc = MailAddress.parseList(bcc)
        m.subject = subject
        let rich = RichTextConversion.richText(content)
        m.text = rich.plainText
        m.rich = rich.isPlain ? nil : rich  // unformatted mail stays plain text only
        m.attachments = attachments
        return m
    }

    private func save() async {
        guard !closed, let m = current(), m != lastSaved else { return }
        await model.saveDraft(draftID, m)
        message = m
        lastSaved = m
    }

    /// Puts a template's text at the cursor (and its subject, if the subject is still empty).
    private func insert(_ template: MailTemplate) {
        let first = MailAddress.parseList(to).first
        let filled = template.filled(recipientName: first?.name, recipientAddress: first?.address)
        if subject.trimmingCharacters(in: .whitespaces).isEmpty { subject = filled.subject }
        format.insertPlain(filled.body)
    }

    // MARK: Recipient suggestions (from mail on this Mac)

    private func recipientField(_ label: String, text: Binding<String>, field: Field) -> some View {
        TextField(label, text: text)
            .focused($focusedField, equals: field)
            .onKeyPress(.tab) {
                guard focusedField == field, let first = suggestions.first else { return .ignored }
                accept(first)
                return .handled
            }
    }

    private func binding(_ field: Field) -> Binding<String> {
        switch field { case .to: $to; case .cc: $cc; case .bcc: $bcc }
    }

    /// What is being typed after the last comma of the focused field.
    private var typedToken: String {
        guard let field = focusedField else { return "" }
        return (binding(field).wrappedValue.components(separatedBy: ",").last ?? "").trimmingCharacters(in: .whitespaces)
    }

    private var suggestions: [AddressSuggestion] {
        let token = typedToken
        guard token.count >= 2, !token.contains(">") else { return [] }
        let taken = MailAddress.parseList(to + "," + cc + "," + bcc).map(\.address) + model.accounts.map(\.email)
        return model.addressSuggestions(for: token, excluding: taken)
    }

    private func accept(_ s: AddressSuggestion) {
        guard let field = focusedField else { return }
        var parts = binding(field).wrappedValue.components(separatedBy: ",")
        if !parts.isEmpty { parts.removeLast() }
        let entry = s.name.map { "\($0) <\(s.address)>" } ?? s.address
        binding(field).wrappedValue = (parts.map { $0.trimmingCharacters(in: .whitespaces) } + [entry]).joined(separator: ", ") + ", "
    }

    private func send(at date: Date? = nil) async {
        guard let m = current() else { return }
        sending = true
        defer { sending = false }
        if let date {
            if await model.sendLater(draftID: draftID, m, at: date) {
                closed = true
                dismissWindow()
            }
            return
        }
        if await model.send(draftID: draftID, m) {
            closed = true
            dismissWindow()
        }
    }

    private func attach(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        attachments.append(OutgoingAttachment(filename: url.lastPathComponent, mimeType: type, data: data))
    }
}
