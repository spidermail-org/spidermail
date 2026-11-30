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
                if let from = model.sendingAccountEmail(draftID: draftID) {
                    LabeledContent("From:", value: from)
                }
                TextField("To:", text: $to)
                TextField("Cc:", text: $cc)
                if showBcc { TextField("Bcc:", text: $bcc) }
                TextField("Subject:", text: $subject)
            }
            .formStyle(.columns)
            .padding()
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
                Toggle(isOn: $showBcc) { Label("Bcc", systemImage: "eye.slash") }
                    .help("Show Bcc")
                Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard", systemImage: "trash") }
                    .help("Discard draft")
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
        [to, cc, bcc, subject, RichTextConversion.richText(content).html, attachments.map(\.filename).joined()]
    }

    private func load() async {
        guard message == nil, let loaded = await model.loadDraft(draftID) else { return }
        message = loaded.message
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
        guard !closed, let m = current(), m != message else { return }
        await model.saveDraft(draftID, m)
        message = m
    }

    private func send() async {
        guard let m = current() else { return }
        sending = true
        defer { sending = false }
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
