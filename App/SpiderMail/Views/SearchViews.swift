import SpiderStore
import SwiftUI

/// The search window: a centred panel over the main window (⌘K, "/", or a click on the list's
/// search field). Filters on top, the best matches on this Mac while typing, Return for every
/// result in the list. Typing here changes nothing behind it until a match is picked or Return
/// is pressed.
struct SearchModal: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var quick: [StoredMessage] = []
    /// The match highlighted with the arrow keys.
    @State private var index: Int?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.32).ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture { close() }
                .accessibilityHidden(true)
            panel
                .frame(width: 620)
                .padding(.top, 90)
        }
        .onAppear {
            draft = model.searchText
            quick = model.quickSearch(draft)
            fieldFocused = true
        }
        .onExitCommand { close() }
    }

    var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(.secondary)
                TextField("Search every folder of every account", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 16))
                    .focused($fieldFocused)
                    .onSubmit { if let index, quick.indices.contains(index) { open(quick[index]) } else { commit() } }
                    .onKeyPress(.downArrow) {
                        guard !quick.isEmpty else { return .ignored }
                        index = min((index ?? -1) + 1, quick.count - 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard let i = index else { return .ignored }
                        index = i > 0 ? i - 1 : nil
                        return .handled
                    }
                    .onKeyPress(.escape) { close(); return .handled }
                if !draft.isEmpty {
                    Button { draft = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear")
                }
                Text("esc").font(.caption.monospaced()).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.field, in: .rect(cornerRadius: 5))
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            line
            SearchFilterRow(text: $draft, suggestions: true, focusField: { fieldFocused = true })
                .padding(.vertical, 10)
            if !quick.isEmpty {
                line
                VStack(spacing: 1) {
                    ForEach(Array(quick.enumerated()), id: \.element.id) { i, m in
                        Button { open(m) } label: { row(m, highlighted: index == i) }.buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            line
            if SearchQuery.parse(draft).isEmpty {
                Text("Type a word, a name or an address, or pick a filter. Trash and Spam are searched too.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.vertical, 11)
            } else {
                Button { commit() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                        Text("All results for \"\(draft.trimmingCharacters(in: .whitespaces))\"").font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text("Return").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.solidCard, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.cardBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 14)
        .onChange(of: draft) { _, text in
            quick = model.quickSearch(text)
            index = nil
        }
    }

    var line: some View { Rectangle().fill(Theme.cardBorder).frame(height: 1) }

    func row(_ m: StoredMessage, highlighted: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: m.seen ? "envelope.open" : "envelope.fill")
                .font(.system(size: 12)).foregroundStyle(m.seen ? Color.secondary : Theme.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                    .font(.system(size: 13.5, weight: m.seen ? .regular : .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(m.fromName.isEmpty ? m.fromAddress : m.fromName)
                    Text("·")
                    Text(m.mailbox)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(MailDate.short(m.date)).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(highlighted ? Theme.selection : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
    }

    /// Return: the list shows every result (and the server is asked).
    func commit() {
        model.searchText = draft
        close()
    }

    func open(_ message: StoredMessage) {
        model.openSearchResult(message, query: draft)
        close()
    }

    func close() { model.showSearch = false }
}

/// Buttons for the filters that otherwise have to be typed. Each one edits the search text
/// (`SearchQuery.editing`), so the field always shows exactly what is being searched.
struct SearchFilterRow: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    /// Sender suggestions and the "From…" button: only where there is a field to type in.
    let suggestions: Bool
    var focusField: () -> Void = {}

    static let dateChoices: [(title: String, token: String, days: Int)] = [
        ("Last 7 days", "newer_than:7d", 7), ("Last 30 days", "newer_than:30d", 30),
        ("Last 3 months", "newer_than:90d", 90), ("Last year", "newer_than:1y", 365),
    ]

    func edit(removing: (String) -> Bool, adding: String? = nil) {
        text = SearchQuery.editing(text, removing: removing, adding: adding)
    }

    var body: some View {
        let query = SearchQuery.parse(text)
        let people = suggestions && query.text.count >= 2
            ? Array(model.addressSuggestions(for: query.text, excluding: query.from).prefix(3)) : []
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(query.from, id: \.self) { sender in
                        FilterChip(title: "From: \(sender)", systemImage: "person", active: true, removable: true) {
                            edit(removing: { $0 == "from:" + sender })
                        }
                    }
                    if suggestions {
                        FilterChip(title: "From…", systemImage: "person", active: false) {
                            // Typing continues in the field: "from:" then a name or address.
                            let kept = SearchQuery.editing(text, removing: { $0 == "from:" })
                            text = kept + (kept.isEmpty ? "" : " ") + "from:"
                            focusField()
                        }
                        .help("Type a name or address after from:")
                    }
                    FilterChip(title: "Unread", systemImage: "envelope.badge", active: query.unread == true) {
                        edit(removing: { $0 == "is:unread" || $0 == "is:read" }, adding: query.unread == true ? nil : "is:unread")
                    }
                    FilterChip(title: "Flagged", systemImage: "flag", active: query.flagged) {
                        edit(removing: { $0 == "is:flagged" || $0 == "is:starred" }, adding: query.flagged ? nil : "is:flagged")
                    }
                    FilterChip(title: "Attachment", systemImage: "paperclip", active: query.hasAttachment) {
                        edit(removing: { $0.hasPrefix("has:") }, adding: query.hasAttachment ? nil : "has:attachment")
                    }
                    Menu {
                        Button("Any time") { edit(removing: { $0.hasPrefix("newer_than:") }) }
                        Divider()
                        ForEach(Self.dateChoices, id: \.token) { choice in
                            Button(choice.title) { edit(removing: { $0.hasPrefix("newer_than:") }, adding: choice.token) }
                        }
                    } label: {
                        FilterChip.label(title: Self.dateChoices.first { $0.days == query.newerThanDays }?.title
                                            ?? query.newerThanDays.map { "Last \($0) days" } ?? "Any time",
                                         systemImage: "calendar", active: query.newerThanDays != nil, removable: false)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
                .padding(.horizontal, 14)
            }
            if !people.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(people, id: \.address) { person in
                        Button {
                            // The words typed so far become this sender; other filters stay.
                            edit(removing: { !$0.contains(":") }, adding: "from:" + person.address.lowercased())
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                                Text("From").foregroundStyle(.secondary)
                                Text(person.name ?? person.address).lineLimit(1)
                                if person.name != nil { Text(person.address).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }
}

/// A filter button under the search field: outlined when off, filled when its filter is in the search.
struct FilterChip: View {
    let title: String
    let systemImage: String
    let active: Bool
    var removable = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { Self.label(title: title, systemImage: systemImage, active: active, removable: removable) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    static func label(title: String, systemImage: String, active: Bool, removable: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage).font(.system(size: 10.5, weight: .medium))
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if removable { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
        }
        .foregroundStyle(active ? Theme.accent : Color.secondary)
        .padding(.horizontal, 9).frame(height: 24)
        .background(active ? Theme.selection : Theme.field, in: .capsule)
        .overlay(Capsule().strokeBorder(active ? Theme.accent.opacity(0.45) : Theme.cardBorder, lineWidth: 0.5))
        .contentShape(.capsule)
    }
}
