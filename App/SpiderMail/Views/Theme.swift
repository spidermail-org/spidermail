import AppKit
import SwiftUI

/// Design tokens for the app. Every colour adapts to dark mode; views use these, never raw values.
enum Theme {
    /// Fallback colour under the translucent window backdrop (`WindowBackdrop`).
    static let window = Color(light: 0xF1EEF8, dark: 0x1B1A22)
    /// A message block in a conversation: neutral for others, a violet tint for yours.
    static let block = Color(light: 0xF5F5F8, dark: 0x2A2B32)
    static let blockMine = Color(light: 0xEFEAFD, dark: 0x2E2850)
    static let sheetRadius: CGFloat = 12
    static let card = Color(light: 0xFFFFFF, dark: 0x23242A)
    static let sidebarCard = Color(light: 0xF6F6F8, dark: 0x1F2025)
    static let cardBorder = Color(light: 0xE4E4EA, dark: 0x34353D)
    static let selection = Color(light: 0xE6E0FB, dark: 0x322A5C)
    static let hover = Color(light: 0xEEEEF3, dark: 0x2C2D34)
    static let field = Color(light: 0xF4F4F6, dark: 0x2A2B31)
    /// The icon's violet (design/icon/make-icon.py). Change both together, and web/app/globals.css.
    static let accent = Color(light: 0x6B4EE6, dark: 0x9C82F0)
    static let flag = Color(light: 0xF2A000, dark: 0xFFB524)
    static let secondaryText = Color(nsColor: .secondaryLabelColor)

    /// One radius for rows, fields and buttons. Nothing in the app is a pill.
    static let rowRadius: CGFloat = 8

    /// One colour per account, in account order.
    static let accountColors: [Color] = [
        Color(light: 0x7B5CD6, dark: 0x9C82F0), Color(light: 0x1F7AEC, dark: 0x4A9BFF), Color(light: 0xE8893B, dark: 0xF5A05A),
        Color(light: 0x2BA36B, dark: 0x45C487), Color(light: 0xD8487A, dark: 0xEE6B97), Color(light: 0x1C9AA6, dark: 0x3CC0CB),
    ]
    static func accountColor(_ index: Int) -> Color { accountColors[index % accountColors.count] }

    /// Soft, stable avatar background for a sender (same address, same colour).
    static func avatarColor(for key: String) -> Color {
        let palette: [Color] = [
            Color(light: 0xF6D7C3, dark: 0x6B4A36), Color(light: 0xCFE3F7, dark: 0x2F4A66), Color(light: 0xD9F0DD, dark: 0x2E5238),
            Color(light: 0xEAD9F5, dark: 0x4B3560), Color(light: 0xF8E5B5, dark: 0x5E4C20), Color(light: 0xF6D2DC, dark: 0x5F3040),
        ]
        let hash = key.lowercased().unicodeScalars.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1.value) }
        return palette[abs(hash) % palette.count]
    }
}

extension Color {
    /// A colour that follows the system appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension View {
    /// A flat pane: a fill and nothing else. Panes inside the sheet are separated by `Hairline`.
    func pane(_ fill: Color = Theme.card) -> some View { background(fill) }

    /// The one raised surface of a window: the working area (list and reader, or a whole compose
    /// window) sits on it, above the translucent backdrop.
    func sheetSurface() -> some View {
        background(Theme.card)
            .clipShape(.rect(cornerRadius: Theme.sheetRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.sheetRadius).strokeBorder(Theme.cardBorder, lineWidth: 0.5))
            .compositingGroup()  // one shadow for the sheet, not one per control inside it
            .shadow(color: .black.opacity(0.10), radius: 12, y: 2)
    }
}

/// The window's own background: the Mac's translucent sidebar material with a breath of the
/// accent, so the sidebar sits directly on the window and the desktop shows through softly.
struct WindowBackdrop: View {
    var body: some View {
        ZStack {
            Theme.window
            VisualEffect()
            Theme.accent.opacity(0.05)
        }
        .ignoresSafeArea()
    }

    private struct VisualEffect: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .sidebar
            view.blendingMode = .behindWindow
            view.state = .followsWindowActiveState
            return view
        }
        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}

/// The one-point rule between panes and bars.
struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Theme.cardBorder)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// Initials on a soft rounded square, optionally ringed in the account's colour.
struct Avatar: View {
    let name: String
    let address: String
    var size: CGFloat = 40
    var ring: Color?

    var initials: String {
        let source = name.isEmpty ? address : name
        let words = source.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "@" || $0 == "_" }).prefix(2)
        let letters = words.compactMap { $0.first.map { String($0).uppercased() } }.joined()
        return letters.isEmpty ? "?" : letters
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26).fill(Theme.avatarColor(for: address))
            Text(initials)
                .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.75))
        }
        .frame(width: size, height: size)
        .padding(ring == nil ? 0 : 2.5)
        .overlay { if let ring { RoundedRectangle(cornerRadius: size * 0.26 + 2.5).strokeBorder(ring, lineWidth: 2) } }
        .accessibilityHidden(true)
    }
}

/// The face of a toolbar icon: borderless, with a square highlight on hover or when active.
/// Menus use it as their label so they match `IconButton`.
struct IconFace: View {
    let systemImage: String
    var active = false
    @State private var hovering = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .regular))
            .frame(width: 30, height: 28)
            .foregroundStyle(active ? Theme.accent : Color.primary.opacity(0.75))
            .background(active ? Theme.selection : (hovering ? Theme.hover : .clear), in: .rect(cornerRadius: Theme.rowRadius))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// A borderless toolbar icon button, as in the reader's header.
struct IconButton: View {
    let systemImage: String
    let help: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { IconFace(systemImage: systemImage, active: active) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// Small tag ("proofs-v3.pdf", "Copied", account names).
struct Chip: View {
    let text: String
    var systemImage: String?
    var tint: Color = .primary.opacity(0.7)

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text).lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(tint)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Theme.field, in: .rect(cornerRadius: 5))
    }
}

enum MailDate {
    /// "9:41", "Yesterday", "Tue", "12 Nov", "12/11/2024".
    static func short(_ date: Date?) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: date, to: .now).day, days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        if cal.isDate(date, equalTo: .now, toGranularity: .year) { return date.formatted(.dateTime.day().month(.abbreviated)) }
        return date.formatted(date: .numeric, time: .omitted)
    }
}
