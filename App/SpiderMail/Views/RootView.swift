import QuickLook
import SpiderStore
import SpiderSync
import SwiftUI

/// Three floating panes on a soft gradient: sidebar, message list, reader. The title bar is
/// hidden; the traffic lights sit inside the sidebar pane.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            WindowBackground().ignoresSafeArea()
            Group {
                if model.hasNoAccounts {
                    NoAccountView().frame(maxWidth: .infinity, maxHeight: .infinity).card()
                } else {
                HStack(spacing: 10) {
                    if !sidebarCollapsed {
                        SidebarView(collapse: { withAnimation(.snappy) { sidebarCollapsed = true } })
                            .frame(width: 250)
                            .card(Theme.sidebarCard)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    MessageListView(sidebarCollapsed: sidebarCollapsed,
                                    expandSidebar: { withAnimation(.snappy) { sidebarCollapsed = false } })
                        .frame(minWidth: 320, idealWidth: 390, maxWidth: 440)
                        .card()
                    ReaderView()
                        .frame(minWidth: 420, maxWidth: .infinity)
                }
                }
            }
            .padding(10)
            if model.showSearch, !model.hasNoAccounts {
                SearchModal().transition(.opacity)
            }
            if model.showOnboarding {
                OnboardingView().transition(.opacity)
            }
            if model.license == .expired {
                PaywallView().transition(.opacity)
            }
        }
        .tint(Theme.accent)
        .animation(.easeOut(duration: 0.25), value: model.showOnboarding)
        .animation(.easeOut(duration: 0.12), value: model.showSearch)
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: model.draftToOpen) { _, _ in
            // Read and clear it first: with two main windows open, only one of them may answer.
            guard let id = model.draftToOpen else { return }
            model.draftToOpen = nil
            openWindow(id: "compose", value: id)
        }
        .confirmationDialog(
            // A selected row can be a whole conversation: count the messages that will go.
            model.actionTargets.count == 1 ? "Delete this message permanently?" : "Delete \(model.actionTargets.count) messages permanently?",
            isPresented: $model.confirmPermanentDelete
        ) {
            Button("Delete Permanently", role: .destructive) { model.deletePermanentlyConfirmed() }
        } message: {
            Text("They are removed from the server and cannot be recovered.")
        }
        .confirmationDialog(
            "Remove \(model.accountToRemove?.email ?? "this account") from this Mac?",
            isPresented: Binding(get: { model.accountToRemove != nil }, set: { if !$0 { model.accountToRemove = nil } })
        ) {
            Button("Remove Account", role: .destructive) {
                if let account = model.accountToRemove { Task { await model.removeAccount(account) } }
                model.accountToRemove = nil
            }
        } message: {
            Text("Its mail, drafts and unsent changes are deleted from this Mac, with its saved password or sign-in. Nothing on the mail server is changed.")
        }
        .quickLookPreview($model.previewURL)
        .confirmationDialog("Delete everything in \(model.selectedFolder?.name ?? "this folder") permanently?", isPresented: $model.confirmEmptyFolder) {
            Button("Delete \(model.emptyFolderCount) Message\(model.emptyFolderCount == 1 ? "" : "s")", role: .destructive) { model.emptyFolderConfirmed() }
        } message: {
            Text("They are removed from the server and cannot be recovered.")
        }
        .sheet(isPresented: $model.showAddAccount, onDismiss: { model.addAccountProvider = nil }) {
            AddAccountView().environment(model)
        }
        .alert(model.updateNotice?.title ?? "", isPresented: Binding(get: { model.updateNotice != nil }, set: { if !$0 { model.updateNotice = nil } })) {
            if model.updateNotice?.downloadPage != nil {
                Button("Open Download Page") { model.openDownloadPage() }
                Button("Later", role: .cancel) { model.updateNotice = nil }
            } else {
                Button("OK") { model.updateNotice = nil }
            }
        } message: {
            Text(model.updateNotice?.message ?? "")
        }
        .alert("Something went wrong", isPresented: .constant(model.lastError != nil)) {
            Button("OK") { model.dismissError() }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}

/// The whole window while no account is on this Mac (the last one was removed, or the sign-in
/// sheet was closed): nothing here can work without one, so nothing else is offered.
struct NoAccountView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "envelope.badge.person.crop")
                .font(.system(size: 34, weight: .light)).foregroundStyle(Theme.accent)
            Text("No account on this Mac").font(.system(size: 20, weight: .semibold))
            Text(model.status.hasPrefix("Removed") ? model.status + ". Nothing on the mail server was changed."
                                                   : "Add a mail account to read and send mail here.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { model.showAddAccount = true } label: {
                Text("Add Account")
                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 22).frame(height: 36)
                    .background(Theme.accent, in: .capsule)
            }
            .buttonStyle(.plain).keyboardShortcut(.defaultAction).padding(.top, 4)
            SettingsLink { Text("Settings").font(.system(size: 12.5)).foregroundStyle(.secondary) }
                .buttonStyle(.plain)
        }
        .padding(40)
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var expanded: Set<String> = []
    let collapse: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 34)  // room for the traffic lights
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sectionLabel("Mailboxes")
                    SidebarRow(icon: .symbol("tray.2.fill", Theme.accent), title: "All inboxes",
                               count: model.unread[.allInboxes] ?? 0, countIsUnread: true,
                               selected: model.selectedFolder == .allInboxes, prominent: true) {
                        model.selectedFolder = .allInboxes
                    }
                    SidebarRow(icon: .symbol("flag.fill", Theme.flag), title: "Flagged",
                               count: model.unread[.flagged] ?? 0, selected: model.selectedFolder == .flagged) {
                        model.selectedFolder = .flagged
                    }
                    SidebarRow(icon: .symbol("arrowshape.turn.up.left.fill", Theme.accent), title: "To Reply",
                               count: model.unread[.toReply] ?? 0, selected: model.selectedFolder == .toReply) {
                        model.selectedFolder = .toReply
                    }
                    .help("Conversations where someone asked you something and you have not answered (last 14 days)")
                    if (model.unread[.waiting] ?? 0) > 0 || model.selectedFolder == .waiting {
                        SidebarRow(icon: .symbol("hourglass", Theme.accent), title: "Waiting",
                                   count: model.unread[.waiting] ?? 0, selected: model.selectedFolder == .waiting) {
                            model.selectedFolder = .waiting
                        }
                        .help("You wrote last and nobody has answered for \(model.followUpDays) days or more (change the days in Settings)")
                    }
                    sectionLabel("Accounts")
                    ForEach(model.accounts) { account in accountBlock(account) }
                    SidebarRow(icon: .addAccount, title: "Add account", titleColor: Theme.accent, selected: false) {
                        model.showAddAccount = true
                    }
                    if !model.scheduled.isEmpty { scheduledBlock }
                    if !model.drafts.isEmpty { draftsBlock }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            // New Message opens the bottom group, above the trial line and the two round buttons.
            Button { compose() } label: {
                Label("New Message", systemImage: "square.and.pencil")
                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .background(Theme.accent, in: .rect(cornerRadius: 10))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(model.accounts.isEmpty).tip("New message (⌘N)", above: true)
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 8)
            if case .trial(let days) = model.license {
                TrialChip(daysLeft: days).padding(.horizontal, 10).padding(.bottom, 8)
            }
            Divider()
            HStack(spacing: 8) {
                SettingsLink {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                        .frame(width: 34, height: 34)
                        .foregroundStyle(Color.primary.opacity(0.75))
                        .background(Theme.card, in: .circle)
                        .overlay(Circle().strokeBorder(Theme.cardBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain).accessibilityLabel("Settings").tip("Settings (⌘,)", above: true, anchor: .leading)
                Spacer()
                RoundIconButton(systemImage: "sidebar.left", help: "Hide sidebar", tipAbove: true, tipAnchor: .trailing, action: collapse)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    /// A small heading over a group of rows, aligned with the rows' icons.
    func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold)).kerning(0.6)
            .foregroundStyle(.secondary)
            .padding(.leading, 10).padding(.top, 14).padding(.bottom, 4)
    }

    func compose() {
        Task { if let id = await model.startCompose(nil) { openWindow(id: "compose", value: id) } }
    }

    @ViewBuilder
    func accountBlock(_ account: AccountConfig) -> some View {
        let isOpen = expanded.contains(account.id)
        let inbox = model.inboxRef(account.id)
        SidebarRow(icon: .account(account, model.accountColor(account.id)),
                   title: model.accountLabel(account.id),
                   subtitle: model.isConnected(account.id) ? account.email : "\(account.email) · not connected",
                   count: model.inboxUnread(account.id), countIsUnread: true,
                   selected: inbox != nil && model.selectedFolder == inbox,
                   disclosure: isOpen ? .open : .closed,
                   toggle: { withAnimation(.snappy) { if isOpen { expanded.remove(account.id) } else { expanded.insert(account.id) } } }) {
            if let inbox { model.selectedFolder = inbox }
        }
        .contextMenu {
            Button("Remove Account…", role: .destructive) { model.accountToRemove = account }
        }
        if isOpen {
            ForEach(model.folders(of: account.id).filter { $0.role != "inbox" }, id: \.name) { folder in
                let ref = FolderRef.folder(account: account.id, name: folder.name)
                SidebarRow(icon: .symbol(folder.name == AccountSyncer.snoozedFolderName ? "clock" : Self.icon(for: folder.role), .secondary),
                           title: folder.name,
                           count: model.unread[ref] ?? 0, countIsUnread: true, selected: model.selectedFolder == ref, compact: true) {
                    model.selectedFolder = ref
                }
                .padding(.leading, 22)
            }
        }
    }

    var scheduledBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel(model.scheduled.contains { $0.retryReason == nil } ? "Scheduled" : "Waiting to send")
            ForEach(model.scheduled) { item in
                SidebarRow(icon: .symbol(item.retryReason == nil ? "clock.arrow.circlepath" : "exclamationmark.arrow.circlepath", .secondary),
                           title: item.subject,
                           subtitle: item.retryReason == nil ? item.at.formatted(date: .abbreviated, time: .shortened)
                                                             : "Not sent yet · next try \(item.at.formatted(date: .omitted, time: .shortened))",
                           selected: false, compact: true) {
                    model.cancelScheduled(item)
                }
                .help(item.retryReason.map { "To \(item.to). \($0) Click to stop trying and edit it as a draft." }
                      ?? "To \(item.to). Click to cancel and edit it as a draft. Sent only while Spider Mail is open.")
            }
        }
    }

    var draftsBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionLabel("Drafts on this Mac")
            ForEach(model.drafts) { draft in
                SidebarRow(icon: .symbol(draft.note == nil ? "doc.text" : "exclamationmark.triangle", .secondary),
                           title: draft.subject, selected: false, compact: true) {
                    openWindow(id: "compose", value: draft.id)
                }
                .help((model.accounts.count > 1 ? "\(draft.accountEmail): " : "") + (draft.note ?? "Open draft"))
            }
        }
    }

    static func icon(for role: String?) -> String {
        switch role {
        case "inbox": "tray"
        case "sent": "paperplane"
        case "drafts": "doc"
        case "trash": "trash"
        case "junk": "xmark.bin"
        case "archive": "archivebox"
        case "flagged": "flag"
        case "all": "tray.2"
        default: "folder"
        }
    }
}

struct SidebarRow: View {
    enum Icon {
        case symbol(String, Color)
        case account(AccountConfig, Color)
        case addAccount
    }
    enum Disclosure { case open, closed }

    let icon: Icon
    let title: String
    var titleColor: Color = .primary
    var subtitle: String?
    var count = 0
    var countIsUnread = false
    let selected: Bool
    var prominent = false
    var compact = false
    var disclosure: Disclosure?
    var toggle: (() -> Void)?
    let action: () -> Void
    @State private var hovering = false

    init(icon: Icon, title: String, titleColor: Color = .primary, subtitle: String? = nil, count: Int = 0,
         countIsUnread: Bool = false, selected: Bool, prominent: Bool = false, compact: Bool = false,
         disclosure: Disclosure? = nil, toggle: (() -> Void)? = nil, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.titleColor = titleColor; self.subtitle = subtitle; self.count = count
        self.countIsUnread = countIsUnread; self.selected = selected; self.prominent = prominent; self.compact = compact
        self.disclosure = disclosure; self.toggle = toggle; self.action = action
    }

    var body: some View {
        HStack(spacing: 10) {
            iconView.frame(width: compact ? 20 : 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: compact ? 13 : 13.5, weight: prominent ? .semibold : .medium))
                    .foregroundStyle(titleColor).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)").font(.system(size: 12.5, weight: countIsUnread ? .semibold : .regular))
                    .foregroundStyle(countIsUnread ? Theme.accent : .secondary)
                    .monospacedDigit()
            }
            if let disclosure {
                Button { toggle?() } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(disclosure == .open ? 90 : 0))
                        .frame(width: 18, height: 18).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(disclosure == .open ? "Hide folders" : "Show folders")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 5 : (subtitle == nil ? 7 : 6))
        .background(selected ? Theme.selection : (hovering ? Theme.hover : .clear), in: .rect(cornerRadius: 9))
        .contentShape(.rect)
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    var iconView: some View {
        switch icon {
        case .symbol(let name, let color):
            Image(systemName: name).font(.system(size: compact ? 13 : 14.5)).foregroundStyle(color)
        case .account(let account, let color):
            ZStack {
                Circle().fill(color)
                Text(String((account.displayName == account.email ? account.email : account.displayName).prefix(1)).uppercased())
                    .font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            .frame(width: 26, height: 26)
        case .addAccount:
            Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.secondary))
        }
    }
}
