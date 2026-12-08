import AppKit
import SpiderSync
import SwiftUI
import UniformTypeIdentifiers

/// The attachments of one message: a chip per file. Clicking a chip shows it in Quick Look; its
/// menu opens it in another app or saves it. Nothing is written to disk until one of those.
struct AttachmentStrip: View {
    @Environment(AppModel.self) private var model
    let files: [MailAttachment]
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 6) {
            FlowRow(spacing: 6) {
                ForEach(files) { file in chip(file) }
            }
            if files.count > 1 {
                Button("Save All \(files.count)…") { model.saveAllAttachments(files) }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }

    func chip(_ file: MailAttachment) -> some View {
        Menu {
            Button("Quick Look") { model.quickLook(file) }
            Button("Open") { model.openAttachment(file) }
            Divider()
            Button("Save As…") { model.saveAttachment(file) }
        } label: {
            HStack(spacing: 6) {
                Image(nsImage: Self.icon(for: file)).resizable().frame(width: 18, height: 18)
                Text(file.filename).lineLimit(1).truncationMode(.middle)
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        } primaryAction: {
            model.quickLook(file)
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.field, in: .rect(cornerRadius: Theme.rowRadius))
        .help("Click to preview \(file.filename); more in the menu")
    }

    static func icon(for file: MailAttachment) -> NSImage {
        // By name, as Finder will see it once saved: the sender's Content-Type could say "PDF" for a script.
        let type = UTType(filenameExtension: (file.filename as NSString).pathExtension) ?? UTType(mimeType: file.mimeType) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let w = min(size.width, width)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + w > width { rows.append(Row()) }
            let gap = rows[rows.count - 1].items.isEmpty ? 0 : spacing
            rows[rows.count - 1].items.append(index)
            rows[rows.count - 1].width += gap + w
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
