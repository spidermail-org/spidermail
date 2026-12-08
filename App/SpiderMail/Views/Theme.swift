import AppKit
import SwiftUI

/// Design tokens for the app. Every colour adapts to dark mode; views use these, never raw values.
enum Theme {
    static let windowGradient = LinearGradient(
        colors: [Color(light: 0xF3EEF7, dark: 0x0C0C0C), Color(light: 0xE7EEFB, dark: 0x101010)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let card = Color(light: 0xFFFFFF, dark: 0x191919)
    static let sidebarCard = Color(light: 0xF6F6F8, dark: 0x141414)
    static let cardBorder = Color(light: 0xE4E4EA, dark: 0x2B2B2B)
    static let selection = Color(light: 0xE6E0FB, dark: 0x2D2544)
    static let hover = Color(light: 0xEEEEF3, dark: 0x242424)
    static let field = Color(light: 0xF4F4F6, dark: 0x202020)
    /// The icon's violet (design/icon/make-icon.py). Change both together, and web/app/globals.css.
    static let accent = Color(light: 0x6B4EE6, dark: 0x9C82F0)
    static let flag = Color(light: 0xF2A000, dark: 0xFFB524)
    static let secondaryText = Color(nsColor: .secondaryLabelColor)

    static let cardRadius: CGFloat = 18
    static let rowRadius: CGFloat = 12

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

/// A floating rounded pane.
struct CardStyle: ViewModifier {
    var fill: Color = Theme.card
    func body(content: Content) -> some View {
        content
            .background(fill, in: .rect(cornerRadius: Theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.cardBorder, lineWidth: 0.5))
            .clipShape(.rect(cornerRadius: Theme.cardRadius))
            .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
    }
}

extension View {
    func card(_ fill: Color = Theme.card) -> some View { modifier(CardStyle(fill: fill)) }
}

/// Initials in a soft circle, optionally ringed in the account's colour.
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
            Circle().fill(Theme.avatarColor(for: address))
            Text(initials)
                .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.75))
        }
        .frame(width: size, height: size)
        .padding(ring == nil ? 0 : 2.5)
        .overlay { if let ring { Circle().strokeBorder(ring, lineWidth: 2) } }
        .accessibilityHidden(true)
    }
}

/// A round icon button, as in the reader's header.
struct RoundIconButton: View {
    let systemImage: String
    let help: String
    var active = false
    var tipAbove = false
    var tipAnchor: HorizontalAlignment = .center
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(active ? Theme.accent : Color.primary.opacity(0.75))
                .background(active ? Theme.selection : Theme.card, in: .circle)
                .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .tip(help, above: tipAbove, anchor: tipAnchor)
    }
}

/// Our own tooltip. The system one (`.help`) does not appear reliably in this window: the title
/// bar is hidden and the content runs under it. A small label shows after the pointer rests on
/// the control, below it by default. VoiceOver reads the same text as the control's hint.
struct Tip: ViewModifier {
    let text: String
    var above = false
    var anchor: HorizontalAlignment = .center
    @State private var shown = false
    @State private var pending: Task<Void, Never>?
    private static let height: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                pending?.cancel()
                if inside {
                    pending = Task {
                        try? await Task.sleep(for: .milliseconds(550))
                        if !Task.isCancelled { shown = true }
                    }
                } else {
                    shown = false
                }
            }
            .overlay(alignment: Alignment(horizontal: anchor, vertical: above ? .top : .bottom)) {
                if shown {
                    Text(text)
                        .font(.system(size: 11.5)).foregroundStyle(.primary)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: Self.height)
                        .background(Theme.card, in: .rect(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.cardBorder, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        // Pinned to the control's edge by the overlay, then moved its own height
                        // plus a gap, so it sits clear of the control and never over it.
                        .offset(y: (Self.height + 6) * (above ? -1 : 1))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .zIndex(shown ? 10 : 0)
            .animation(.easeOut(duration: 0.12), value: shown)
            .accessibilityHint(text)
    }
}

extension View {
    /// A tooltip that works in this window. `above` for controls at the bottom of a pane, `anchor`
    /// `.leading` / `.trailing` for controls near a pane's edge so the label stays inside it.
    func tip(_ text: String, above: Bool = false, anchor: HorizontalAlignment = .center) -> some View {
        modifier(Tip(text: text, above: above, anchor: anchor))
    }
}

/// One icon inside the reader's tool strip: no circle of its own, a soft highlight on hover or
/// when active. Buttons and menus in the strip both use it as their face.
struct ToolIcon: View {
    let systemImage: String
    var active = false
    @State private var hovering = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 32, height: 28)
            .foregroundStyle(active ? Theme.accent : Color.primary.opacity(0.78))
            .background(active ? Theme.selection : (hovering ? Theme.hover : .clear), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}

/// A button in the tool strip.
struct ToolButton: View {
    let systemImage: String
    let help: String
    var active = false
    var tipAbove = false
    var tipAnchor: HorizontalAlignment = .center
    let action: () -> Void

    var body: some View {
        Button(action: action) { ToolIcon(systemImage: systemImage, active: active) }
            .buttonStyle(.plain).accessibilityLabel(help)
            .tip(help, above: tipAbove, anchor: tipAnchor)
    }
}

/// Small capsule tag ("proofs-v3.pdf", "Copied", account names).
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
        .background(Theme.field, in: .capsule)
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

/// Light, dark, or whatever the Mac is set to. Stored in UserDefaults and applied to the whole app.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "appearance"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    @MainActor static func applyStored() {
        (UserDefaults.standard.string(forKey: key).flatMap(AppAppearance.init) ?? .system).apply()
    }
}
