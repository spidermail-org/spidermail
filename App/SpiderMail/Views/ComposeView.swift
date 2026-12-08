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

    init(draftID: Int64) { self.draftID = draftID }

    #if DEBUG
    /// For design snapshots: starts filled in, without loading a draft.
    init(draftID: Int64, preview: OutgoingMessage, showBcc: Bool = false) {
        self.draftID = draftID
        _message = State(initialValue: preview)
        _to = State(initialValue: MailAddress.formatList(preview.to))
        _cc = State(initialValue: MailAddress.formatList(preview.cc))
        _subject = State(initialValue: preview.subject)
        _attachments = State(initialValue: preview.attachments)
        _showBcc = State(initialValue: showBcc)
    }
    #endif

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

    var canSendNow: Bool {
        !sending && model.canSend(draftID: draftID) && !MailAddress.parseList(to + "," + cc + "," + bcc).isEmpty
    }

    /// Same look as the main window: floating cards on the gradient, hidden title bar, borderless
    /// fields with hairlines, round theme buttons, and the accent Send button.
    var body: some View {
        ZStack {
            Theme.windowGradient.ignoresSafeArea()
            VStack(spacing: 10) {
                VStack(spacing: 0) {
                    header
                    if let note {
                        Label(note, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Theme.flag.opacity(0.15))
                    }
                    fields
                    if !suggestions.isEmpty { suggestionStrip }
                    FormatBar(controller: format)
                    Divider()
                    RichTextEditor(text: $content, controller: format)
                    if !attachments.isEmpty { attachmentStrip }
                }
                .card()
                actionBar.card()
            }
            .padding(10)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 560, minHeight: 460)
        .navigationTitle(subject.isEmpty ? "New Message" : subject)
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
            // A change cancels this task and starts a new one: return then, or every keystroke saves.
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await save()
        }
        .onDisappear {
            guard !closed else { return }
            // Opened and closed with nothing written: no empty draft is left behind.
            if let m = current(), model.isBlankDraft(draftID, m) {
                closed = true
                model.deleteDraft(draftID)
                return
            }
            Task {
                await save()
                model.mirrorDraft(draftID)  // window closed with the draft kept: copy it to the server
            }
        }
    }


    // MARK: Layout pieces

    private var header: some View {
        HStack(spacing: 8) {
            Text(subject.trimmingCharacters(in: .whitespaces).isEmpty ? "New Message" : subject)
                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            RoundIconButton(systemImage: "eye.slash", help: showBcc ? "Hide Bcc" : "Show Bcc", active: showBcc, tipAnchor: .trailing) { showBcc.toggle() }
            RoundIconButton(systemImage: "trash", help: "Discard draft", tipAnchor: .trailing) { confirmDiscard = true }
        }
        // The traffic lights get their own strip above the title, as in the main window's sidebar.
        .padding(.leading, 18).padding(.trailing, 12).padding(.top, 30).padding(.bottom, 8)
    }

    private var fields: some View {
        VStack(spacing: 0) {
            Divider()
            fieldRow("From") {
                let senders = model.senders
                if senders.count > 1, let current = message {
                    // Any account that can send, and its aliases. Another account takes the draft over.
                    Menu {
                        ForEach(senders) { sender in
                            Button {
                                Task { await changeSender(to: sender) }
                            } label: {
                                if sender.address.address.caseInsensitiveCompare(current.from.address) == .orderedSame { Label(sender.address.display, systemImage: "checkmark") }
                                else { Text(sender.address.display) }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(current.from.address)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Choose the account or address to send from")
                } else {
                    Text(message?.from.address ?? model.sendingAccountEmail(draftID: draftID) ?? "").foregroundStyle(.secondary)
                }
                Spacer()
            }
            fieldRow("To") { recipientField(text: $to, field: .to) }
            fieldRow("Cc") { recipientField(text: $cc, field: .cc) }
            if showBcc { fieldRow("Bcc") { recipientField(text: $bcc, field: .bcc) } }
            fieldRow("Subject") { TextField("", text: $subject).textFieldStyle(.plain).font(.system(size: 14, weight: .medium)) }
        }
    }

    private func fieldRow(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(label).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                content()
            }
            .font(.system(size: 14))
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider().padding(.leading, 16)
        }
    }

    private var suggestionStrip: some View {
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
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .accessibilityLabel("Suggested recipients")
    }

    private var attachmentStrip: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(attachments.enumerated()), id: \.offset) { index, file in
                        HStack(spacing: 5) {
                            Image(systemName: "paperclip").foregroundStyle(.secondary)
                            Text(file.filename).lineLimit(1)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)).foregroundStyle(.secondary)
                            Button { attachments.remove(at: index) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).help("Remove attachment")
                        }
                        .font(.caption)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Theme.field, in: .capsule)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }

    private func roundMenuIcon(_ systemImage: String) -> some View {
        Image(systemName: systemImage).font(.system(size: 13, weight: .medium))
            .frame(width: 34, height: 34)
            .foregroundStyle(Color.primary.opacity(0.75))
            .background(Theme.card, in: .circle)
            .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            RoundIconButton(systemImage: "paperclip", help: "Attach files", tipAbove: true, tipAnchor: .leading) { importing = true }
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
            } label: { roundMenuIcon("doc.on.doc") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Templates: insert a saved text. {first_name}, {name} and {date} are filled in.")
            Spacer()
            if !model.canSend(draftID: draftID) {
                Text("Add an outgoing (SMTP) server to send").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("⌘↩").font(.caption).foregroundStyle(.tertiary)
            }
            Menu {
                ForEach([SnoozePreset.laterToday, .tomorrow, .nextWeek], id: \.self) { preset in
                    let date = preset.date()
                    Button("\(preset.title) · \(date.formatted(date: .abbreviated, time: .shortened))") { Task { await send(at: date) } }
                }
            } label: { roundMenuIcon("clock") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Send later (while Spider Mail is open)")
            .disabled(!canSendNow)
            Button { Task { await send() } } label: {
                HStack(spacing: 6) {
                    Text("Send").font(.system(size: 13.5, weight: .semibold))
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).frame(height: 34)
                .background(canSendNow ? Theme.accent : Theme.accent.opacity(0.35), in: .capsule)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Send (⌘↩)")
            .disabled(!canSendNow)
        }
        .padding(10)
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
        // Only a draft that was really written counts as saved; otherwise the next change retries.
        guard await model.saveDraft(draftID, m) else { return }
        message = m
        lastSaved = m
    }

    /// Switches the sender. The editor's text is written to the draft first, then reloaded,
    /// because the signature may change with the account.
    private func changeSender(to sender: AppModel.Sender) async {
        guard let m = current() else { return }
        guard let updated = await model.changeSender(draftID: draftID, m, to: sender) else { return }
        message = updated
        lastSaved = updated
        if updated.text != m.text || updated.rich != m.rich {
            content = RichTextConversion.attributed(updated.rich ?? RichText.fromPlain(updated.text))
        }
        fromChanged += 1
    }

    /// Puts a template's text at the cursor (and its subject, if the subject is still empty).
    private func insert(_ template: MailTemplate) {
        let first = MailAddress.parseList(to).first
        let filled = template.filled(recipientName: first?.name, recipientAddress: first?.address)
        if subject.trimmingCharacters(in: .whitespaces).isEmpty { subject = filled.subject }
        format.insertPlain(filled.body)
    }

    // MARK: Recipient suggestions (from mail on this Mac)

    private func recipientField(text: Binding<String>, field: Field) -> some View {
        TextField("", text: text)
            .textFieldStyle(.plain)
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
