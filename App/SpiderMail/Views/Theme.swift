import AppKit
import SwiftUI

/// Design tokens for the app. Every colour adapts to dark mode; views use these, never raw values.
enum Theme {
    static let windowGradient = LinearGradient(
        colors: [Color(light: 0xF3EEF7, dark: 0x0C0C0C), Color(light: 0xE7EEFB, dark: 0x101010)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Panes are see-through on a glass window, so the blurred desktop shows in them too.
    static var card: Color { ThemeSettings.shared.background == .glass ? solidCard.opacity(0.72) : solidCard }
    static var sidebarCard: Color { ThemeSettings.shared.background == .glass ? solidSidebarCard.opacity(0.6) : solidSidebarCard }
    /// The card colour without the glass setting's see-through: for panels that float over content.
    static let solidCard = Color(light: 0xFFFFFF, dark: 0x191919)
    private static let solidSidebarCard = Color(light: 0xF6F6F8, dark: 0x141414)
    static let cardBorder = Color(light: 0xE4E4EA, dark: 0x2B2B2B)
    /// Background of selected rows and active buttons: a soft wash of the accent.
    static var selection: Color { ThemeSettings.shared.accent.selection }
    static let hover = Color(light: 0xEEEEF3, dark: 0x242424)
    static let field = Color(light: 0xF4F4F6, dark: 0x202020)
    /// Buttons, selection and unread marks. The user's choice (Settings > General); the default
    /// is the icon's violet (`AccentChoice.violet`).
    static var accent: Color { ThemeSettings.shared.accent.color }
    static let flag = Color(light: 0xF2A000, dark: 0xFFB524)
    static let secondaryText = Color(nsColor: .secondaryLabelColor)

    static let cardRadius: CGFloat = 18
    static let rowRadius: CGFloat = 12

    /// Colours an account can wear. By default accounts take them in order; Settings >
    /// Appearance lets each account pick one. New colours go at the end: choices are stored by position.
    static let accountColors: [Color] = [
        Color(light: 0x7B5CD6, dark: 0x9C82F0), Color(light: 0x1F7AEC, dark: 0x4A9BFF), Color(light: 0xE8893B, dark: 0xF5A05A),
        Color(light: 0x2BA36B, dark: 0x45C487), Color(light: 0xD8487A, dark: 0xEE6B97), Color(light: 0x1C9AA6, dark: 0x3CC0CB),
        Color(light: 0xD93F3F, dark: 0xF06A6A), Color(light: 0x6B6B73, dark: 0x9A9AA3),
    ]
    static let accountColorNames = ["Violet", "Blue", "Orange", "Green", "Pink", "Teal", "Red", "Graphite"]
    static func accountColor(_ index: Int) -> Color { accountColors[index % accountColors.count] }
    /// The colour the user chose for this account, else the one for its position.
    static func accountColor(for accountID: String, position: Int) -> Color {
        accountColor(ThemeSettings.shared.accountColors[accountID] ?? position)
    }

    /// Multipliers for the text of the message list and of messages in the reader.
    static var listScale: CGFloat { ThemeSettings.shared.listTextSize.scale }
    static var messageScale: CGFloat { ThemeSettings.shared.messageTextSize.scale }
    static var compactList: Bool { ThemeSettings.shared.density == .compact }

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
    /// The sender's verified brand logo, when the setting is on and one is known.
    var logo: NSImage?

    var initials: String {
        let source = name.isEmpty ? address : name
        let words = source.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "@" || $0 == "_" }).prefix(2)
        let letters = words.compactMap { $0.first.map { String($0).uppercased() } }.joined()
        return letters.isEmpty ? "?" : letters
    }

    var body: some View {
        ZStack {
            if let logo {
                // White behind it: many marks are dark shapes on a transparent ground.
                Circle().fill(.white)
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFill()
            } else {
                Circle().fill(Theme.avatarColor(for: address))
                Text(initials)
                    .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.75))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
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

/// Accent colours offered in Settings > General. Each has a light and a dark value chosen so
/// white text on it (Send, selected tab counts) stays readable; that is why there is no yellow.
enum AccentChoice: String, CaseIterable, Identifiable {
    case violet, system, blue, pink, red, orange, green, teal, graphite
    static let key = "accentColor"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .violet: "Violet (Spider Mail)"
        case .system: "macOS accent colour"
        default: rawValue.capitalized
        }
    }

    var color: Color {
        switch self {
        // The icon's violet (design/icon/make-icon.py). Change both together, and web/app/globals.css.
        case .violet: Color(light: 0x6B4EE6, dark: 0x9C82F0)
        case .system: Color(nsColor: .controlAccentColor)
        case .blue: Color(light: 0x1F6FEB, dark: 0x4A9BFF)
        case .pink: Color(light: 0xD8487A, dark: 0xEE6B97)
        case .red: Color(light: 0xD93F3F, dark: 0xF06A6A)
        case .orange: Color(light: 0xD9731A, dark: 0xF5A05A)
        case .green: Color(light: 0x1F9D5B, dark: 0x45C487)
        case .teal: Color(light: 0x1C8F9A, dark: 0x3CC0CB)
        case .graphite: Color(light: 0x6B6B73, dark: 0x9A9AA3)
        }
    }

    var selection: Color {
        self == .violet ? Color(light: 0xE6E0FB, dark: 0x2D2544) : color.opacity(0.2)
    }
}

/// What is behind the panes: the soft gradient, one flat colour, or the blurred desktop.
enum WindowBackgroundStyle: String, CaseIterable, Identifiable {
    case gradient, solid, glass
    static let key = "windowBackground"
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// How much room a conversation takes in the list. Compact drops the preview line and the
/// chips and shrinks the picture, so about twice as many fit.
enum ListDensity: String, CaseIterable, Identifiable {
    case comfortable, compact
    static let key = "listDensity"
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Text size steps, used separately for the message list and for messages in the reader.
enum TextSize: String, CaseIterable, Identifiable {
    case small, standard, large, larger
    static let listKey = "listTextSize"
    static let messageKey = "messageTextSize"
    var id: String { rawValue }
    var label: String { self == .standard ? "Default" : rawValue.capitalized }
    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .standard: 1
        case .large: 1.15
        case .larger: 1.3
        }
    }
}

/// The look the user chose, shared by every window. Views read it through `Theme` (accent,
/// selection, card) and `WindowBackground`; because it is observable, they redraw when it changes.
/// Changed only on the main thread, from Settings.
@Observable final class ThemeSettings: @unchecked Sendable {
    static let shared = ThemeSettings()

    var accent: AccentChoice { didSet { UserDefaults.standard.set(accent.rawValue, forKey: AccentChoice.key) } }
    var background: WindowBackgroundStyle { didSet { UserDefaults.standard.set(background.rawValue, forKey: WindowBackgroundStyle.key) } }
    var density: ListDensity { didSet { UserDefaults.standard.set(density.rawValue, forKey: ListDensity.key) } }
    var listTextSize: TextSize { didSet { UserDefaults.standard.set(listTextSize.rawValue, forKey: TextSize.listKey) } }
    var messageTextSize: TextSize { didSet { UserDefaults.standard.set(messageTextSize.rawValue, forKey: TextSize.messageKey) } }
    /// Account ID -> position in `Theme.accountColors`, for accounts whose colour was chosen.
    var accountColors: [String: Int] { didSet { UserDefaults.standard.set(accountColors, forKey: Self.accountColorsKey) } }
    static let accountColorsKey = "accountColors"

    private init() {
        let defaults = UserDefaults.standard
        accent = defaults.string(forKey: AccentChoice.key).flatMap(AccentChoice.init) ?? .violet
        background = defaults.string(forKey: WindowBackgroundStyle.key).flatMap(WindowBackgroundStyle.init) ?? .gradient
        density = defaults.string(forKey: ListDensity.key).flatMap(ListDensity.init) ?? .comfortable
        listTextSize = defaults.string(forKey: TextSize.listKey).flatMap(TextSize.init) ?? .standard
        messageTextSize = defaults.string(forKey: TextSize.messageKey).flatMap(TextSize.init) ?? .standard
        accountColors = (defaults.dictionary(forKey: Self.accountColorsKey) as? [String: Int]) ?? [:]
    }
}

/// The window's background, as chosen in Settings. Put it behind a window's content.
struct WindowBackground: View {
    var body: some View {
        switch ThemeSettings.shared.background {
        case .gradient: Theme.windowGradient
        case .solid: Color(light: 0xECECF1, dark: 0x0E0E0E)
        case .glass:
            // The desktop, blurred by macOS, with a little of the window colour over it so text
            // on the panes keeps its contrast on a bright wallpaper.
            ZStack {
                BehindWindowBlur()
                Color(light: 0xF1F1F5, dark: 0x0E0E0E).opacity(0.35)
            }
        }
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A row of colour dots; the chosen one is ringed.
struct AccentPicker: View {
    @Binding var selection: AccentChoice

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AccentChoice.allCases) { choice in
                Button { selection = choice } label: {
                    ZStack {
                        if choice == .system {
                            // "Whatever macOS is set to": a colour wheel, as in System Settings.
                            Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
                        } else {
                            Circle().fill(choice.color)
                        }
                    }
                    .frame(width: 18, height: 18)
                    .padding(3)
                    .overlay(Circle().strokeBorder(selection == choice ? Color.primary.opacity(0.7) : .clear, lineWidth: 2))
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.label)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
                .help(choice.label)
            }
        }
    }
}

/// A row of account colour dots; the chosen one is ringed.
struct AccountColorPicker: View {
    let selected: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 7) {
            ForEach(Theme.accountColors.indices, id: \.self) { index in
                Button { choose(index) } label: {
                    Circle().fill(Theme.accountColors[index])
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .overlay(Circle().strokeBorder(selected == index ? Color.primary.opacity(0.7) : .clear, lineWidth: 2))
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Theme.accountColorNames[index])
                .accessibilityAddTraits(selected == index ? .isSelected : [])
                .help(Theme.accountColorNames[index])
            }
        }
    }
}

extension AppModel {
    /// The account's colour: the one chosen in Settings > Appearance, else by position.
    func accountColor(_ accountID: String) -> Color { Theme.accountColor(for: accountID, position: accountIndex(accountID)) }
}
