import SpiderStore
import SpiderSync
import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmUnsubscribe = false

    var body: some View {
        if let message = model.selectedMessage {
            VStack(alignment: .leading, spacing: 0) {
                header(message)
                Divider()
                if let body = model.body {
                    privacyBar(body)
                    content(body)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else if model.selection.count > 1 {
            ContentUnavailableView("\(model.selection.count) Messages Selected", systemImage: "envelope.stack")
        } else {
            ContentUnavailableView("No Message Selected", systemImage: "envelope")
        }
    }

    func header(_ m: StoredMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(m.subject.isEmpty ? "(no subject)" : m.subject).font(.title2).fontWeight(.semibold).textSelection(.enabled)
            HStack {
                Text(m.fromName.isEmpty ? m.fromAddress : "\(m.fromName) <\(m.fromAddress)>").textSelection(.enabled)
                Spacer()
                if let date = m.date { Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary) }
            }
            .font(.callout)
        }
        .padding()
    }

    @ViewBuilder
    func privacyBar(_ body: StoredBody) -> some View {
        if body.trackersRemoved > 0 || body.remoteBlocked > 0 || !body.attachmentNames.isEmpty || model.unsubscribeMethod != nil {
            HStack(spacing: 12) {
                if body.trackersRemoved > 0 {
                    Label("\(body.trackersRemoved) tracker\(body.trackersRemoved == 1 ? "" : "s") removed", systemImage: "eye.slash")
                }
                if body.remoteBlocked > 0 {
                    Label("Remote images hidden", systemImage: "photo")
                    Button("Load Images") { model.loadRemoteContent() }
                        .keyboardShortcut("i", modifiers: [.command, .shift])
                }
                if !body.attachmentNames.isEmpty {
                    Label(body.attachmentNames.replacingOccurrences(of: "\n", with: ", "), systemImage: "paperclip").lineLimit(1)
                }
                Spacer()
                if let method = model.unsubscribeMethod {
                    Button("Unsubscribe") { confirmUnsubscribe = true }
                        .confirmationDialog("Unsubscribe from this list?", isPresented: $confirmUnsubscribe) {
                            Button(method.isWebPage ? "Open Unsubscribe Page" : "Unsubscribe") { model.unsubscribe() }
                        } message: {
                            Text(method.explanation)
                        }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }

    @ViewBuilder
    func content(_ body: StoredBody) -> some View {
        if let html = body.html {
            MessageWebView(html: html, allowRemote: body.remoteBlocked == 0, inlineImages: model.inlineImages)
        } else {
            ScrollView {
                Text(body.text ?? "")
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }
}

extension UnsubscribeMethod {
    var isWebPage: Bool { if case .webPage = self { true } else { false } }
}
