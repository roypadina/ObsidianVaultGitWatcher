// What came of a commit or a push, and the banner reminder: the shared look's small notices, top right. They never take the
// keyboard; everything they offer is also on the vault's card in the panel and in the menu.
import AppKit
import PadinaDesignSystem
import SwiftUI

/// Shared labels and ordering for the popup and its history entry.
enum VaultNoticeAction: String {
    case commit, commitAgain, push, details, settings, snooze, agent

    var title: String {
        switch self {
        case .commit: "Commit…"
        case .commitAgain: "Commit Again"
        case .push: "Push Again"
        case .details: "Copy Details"
        case .settings: "Vault Settings…"
        case .snooze: "Snooze"
        case .agent: AgentCopyFeedback.title
        }
    }

    var symbol: String? {
        switch self {
        case .commit: "checkmark"
        case .commitAgain, .push: "arrow.clockwise"
        case .agent: "doc.on.doc"
        default: nil
        }
    }

    var tip: String {
        switch self {
        case .commit: "Write a message and commit"
        case .commitAgain: "Try the commit again, with the same message"
        case .push: "Try the push again"
        case .details: "Copy what git said"
        case .settings: "Open this vault's settings"
        case .snooze: "Show this pop-up again later"
        case .agent: AgentCopyFeedback.tip
        }
    }

    var prominent: Bool { self == .commit || self == .commitAgain || self == .push }

    static func popup(for kind: String) -> [Self] {
        switch kind {
        case "push": [.push, .details, .settings, .snooze, .agent]
        case "commit": [.commitAgain, .details, .settings, .snooze, .agent]
        case "reminder": [.commit, .snooze, .agent]
        default: []
        }
    }
}

enum VaultNews {
    case committed(String, pushed: Bool), pushed
    case pushFailed(VaultFailure, justCommitted: Bool), commitFailed(VaultFailure, message: String)
    case reminder(files: Int)

    var kind: String {
        switch self {
        case .committed, .pushed: "backup"
        case .pushFailed: "push"
        case .commitFailed: "commit"
        case .reminder: "reminder"
        }
    }

    func agentEvent(at: Date) -> VaultAgentEvent? {
        switch self {
        case .pushFailed(let failure, _), .commitFailed(let failure, _): return .failure(failure)
        case .reminder(let files) where files > 0: return .reminder(files: files, at: at)
        default: return nil
        }
    }

    var isFailure: Bool { switch self { case .pushFailed, .commitFailed: true; default: false } }
    var canSnooze: Bool { switch self { case .reminder: true; default: isFailure } }

    func afterSnooze(status: Status, failure: VaultFailure?) -> VaultNews? {
        guard !status.unusable, status.state != "disabled" else { return nil }
        switch self {
        case .reminder:
            return status.files > 0 && status.state != "skipped" ? .reminder(files: status.files) : nil
        case .pushFailed(let original, _), .commitFailed(let original, _):
            return failure?.at == original.at && !original.isOver(status) ? self : nil
        default:
            return nil
        }
    }

    /// For the command-line flags, which show no windows.
    var line: String {
        switch self {
        case .committed(let message, let pushed): "\(pushed ? "Committed and pushed" : "Committed"): \(message)"
        case .pushed: "Pushed"
        case .pushFailed(let f, let justCommitted): "\(justCommitted ? "Committed, but the push failed" : "Push failed"): \(f.details)"
        case .commitFailed(let f, _): "Commit failed: \(f.details)"
        case .reminder(let files): "\(files) file\(files == 1 ? "" : "s") uncommitted"
        }
    }
}

/// From any thread.
func notify(_ news: VaultNews, _ v: Vault, id: UUID = UUID(), changes: String? = nil, resumesDialog: Bool = false) {
    guard AppDelegate.isRunning else { return print("\(v.name): \(news.line)") }
    DispatchQueue.main.async { Notices.shared.show(.init(news, v, id: id, changes: changes), resumesDialog: resumesDialog) }
}

/// One small card, or one block when several vaults have news. The newest news of a vault takes the place of its older.
@MainActor
final class Notices: ObservableObject {
    static let shared = Notices()

    struct Item {
        let vault: Vault, news: VaultNews
        let id: UUID, at = Date()
        let entry: NoticeEntry
        /// Seconds left on screen, counted only while someone is at the Mac and the pointer is elsewhere. nil: until it is closed.
        var left: Int?

        init(_ news: VaultNews, _ vault: Vault, id: UUID = UUID(), changes: String? = nil, entry: NoticeEntry? = nil) {
            (self.news, self.vault, self.id) = (news, vault, id)
            self.entry = entry ?? VaultNotices.entry(news, vault: vault, id: id, changes: changes)
            left = news.isFailure ? nil : { if case .reminder = news { 15 } else { 6 } }()
        }
    }

    @Published private(set) var items: [Item] = []
    @Published var dialog: Item?
    private var history: VaultNotices? { AppDelegate.isRunning ? store.notices : nil }
    struct Snooze {
        let item: Item
        let until: Date

        func suppresses(_ news: VaultNews, failure: VaultFailure?) -> Bool {
            guard case .reminder = news else { return false }
            switch item.news {
            case .reminder: return true
            case .pushFailed(let original, _), .commitFailed(let original, _): return failure?.at == original.at
            default: return false
            }
        }

        /// The same entry while it is about the same changes; else a new one, and `show` is told that it replaces the old.
        func waking(with news: VaultNews, vault: Vault, changes: String?) -> Item {
            if case .reminder = news, changes != item.entry.refs["changes"] { return Item(news, vault, changes: changes) }
            return Item(news, vault, id: item.id, entry: item.entry)
        }

        func news(at now: Date, status: Status, failure: VaultFailure?) -> VaultNews? {
            guard now >= until else { return nil }
            return item.news.afterSnooze(status: status, failure: failure)
        }
    }

    private var snoozed: [UUID: Snooze] = [:]
    private var panel: PopupMovePanel?
    private var move = PopupMove()
    private var timer: Timer?
    private let floats = PDFloatPanels(theme: Theme.look)
    private let block = PDNoticeBlock(compact: true)
    private let agentCopy = AgentCopyFeedback()
    private var pinned = false, overCard = false, overMenu = false

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
    }

    var isEmpty: Bool { items.isEmpty }

    func show(_ item: Item, resumesDialog: Bool = false) {
        let v = item.vault, id = v.cfg.id
        guard store.activeVault(matching: v) != nil else { return }
        if snoozed[id]?.suppresses(item.news, failure: store.failures[id]) == true {
            // A held-back notification is a separate attempt, even after a dialog snooze.
            let held = resumesDialog ? Item(item.news, v, changes: item.entry.refs["changes"]) : item
            history?.suppressed(held.entry)
            if resumesDialog { history?.record(item.id, .replaced) }
            return
        }
        let former = snoozed.removeValue(forKey: id)?.item
        let replaced = items.filter { $0.vault.cfg.id == id }
        items.removeAll { $0.vault.cfg.id == id }
        if let former { history?.record(former.id, .replaced) }
        for row in replaced { history?.record(row.id, .replaced) }

        // The open panel says it on the vault's card.
        if StatusPanel.shared.isShown {
            draw()
            history?.shown(item.entry, code: "panel")
            return
        }
        SupportPrompt.interrupted()
        items.insert(item, at: 0)
        pinned = false
        AccessibilityNotification.Announcement(Self.notice(items[0], close: {}).spoken).post() // VoiceOver doesn't notice a window that is never key
        draw()
        history?.shown(item.entry)
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard items.contains(where: { $0.id == id }) else { return false }
        items.removeAll { $0.id == id }
        draw()
        return true
    }

    func invalidate(_ vault: Vault) {
        let id = vault.cfg.id
        if let snooze = snoozed.removeValue(forKey: id) { history?.record(snooze.item.id, .gone) }
        for item in items where item.vault.cfg.id == id { history?.record(item.id, .gone) }
        if items.contains(where: { $0.vault.cfg.id == id }) {
            items.removeAll { $0.vault.cfg.id == id }
            draw()
        }
        if let pending = VaultNotices.DialogSnooze(loadState(vault))?.id { history?.record(pending, .gone) }
    }

    static let snoozeOptions: [(label: String, seconds: TimeInterval)] = [
        ("15 minutes", 900), ("1 hour", 3_600), ("4 hours", 14_400),
    ]

    func canSnooze(_ id: UUID) -> Bool { items.contains { $0.vault.cfg.id == id && $0.news.canSnooze } }

    // shortcut: Snoozing the pop-up leaves the vault’s own reminder and failure state alone.
    func snooze(_ id: UUID, for seconds: TimeInterval) {
        guard let item = items.first(where: { $0.vault.cfg.id == id && $0.news.canSnooze }) else { return }
        let until = Date().addingTimeInterval(seconds)
        snoozed[id] = Snooze(item: item, until: until)
        remove(item.id)
        history?.record(item.id, .snoozed(until))
        scheduleWake(id, until: until, at: until)
    }

    private func scheduleWake(_ id: UUID, until: Date, at date: Date) {
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake(id, until: until) }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func wake(_ id: UUID, until: Date) {
        guard let snooze = snoozed[id], snooze.until == until else { return }
        let original = snooze.item.vault
        guard let vault = store.activeVault(matching: original),
              let app = NSApp.delegate as? AppDelegate else {
            snoozed[id] = nil
            history?.record(snooze.item.id, .gone)
            return
        }
        if StatusPanel.shared.isShown || store.busy[id] != nil {
            scheduleWake(id, until: until, at: Date().addingTimeInterval(2))
            return
        }
        app.statusQueue.async { [weak self] in
            let status = currentStatus(vault)
            DispatchQueue.main.async {
                guard let self, let entry = self.snoozed[id], entry.until == until else { return }
                guard let active = store.activeVault(matching: original) else {
                    self.snoozed[id] = nil
                    self.history?.record(entry.item.id, .gone)
                    return
                }
                guard let news = entry.news(at: Date(), status: status, failure: store.failures[id]) else {
                    self.snoozed[id] = nil
                    self.history?.record(entry.item.id, status.state == "skipped" ? .skipped : .clean)
                    return
                }
                if case .reminder = news, active.cfg.notify != .banner {
                    self.snoozed[id] = nil
                    self.history?.record(entry.item.id, .off)
                    return
                }
                if StatusPanel.shared.isShown || store.busy[id] != nil {
                    self.scheduleWake(id, until: until, at: Date().addingTimeInterval(2))
                    return
                }
                self.snoozed[id] = nil
                let item = entry.waking(with: news, vault: active, changes: status.changeRef)
                if item.id != entry.item.id { self.history?.record(entry.item.id, .replaced) }
                self.show(item)
            }
        }
    }

    static let card = PopupMove.Card(width: PDNoticeStyle.width, leftInset: PDNoticeStyle.group.inset)

    static func layout(in screen: NSRect, move: PopupMove) -> (frame: NSRect, room: CGFloat) {
        let size = PDNoticeStyle.group.windowSize
        let fallback = max(0, screen.height - 24)
        let inset = PDNoticeStyle.group.inset
        let room = move.roomBelow(fallback, card: card, bottomMargin: 12)
        let height = min(size.height, max(56 + inset, room))
        let frame = NSRect(x: screen.maxX - size.width + 12, y: screen.maxY - height - 12, width: size.width, height: height)
        return (move.placed(frame, card: card), height - inset)
    }

    private func draw() {
        guard !items.isEmpty else { return hide() }
        let screen = panel?.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen = screen?.visibleFrame else { return }
        let layout = Self.layout(in: screen, move: move)
        block.room = layout.room
        let host: PDFirstMouseHostingView<AnyView>
        let isNew = panel == nil
        if let panel {
            host = panel.contentView as! PDFirstMouseHostingView<AnyView>
            if panel.frame != layout.frame { move.setFrame(layout.frame, on: panel) }
        } else {
            let p = PopupMovePanel(contentRect: layout.frame,
                                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.level = .statusBar
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false // the card draws its own
            host = PDFirstMouseHostingView(rootView: AnyView(EmptyView()))
            host.sizingOptions = [] // the window keeps its size, the card opens inside it
            p.contentView = host
            p.popupMove = move
            move.attach(to: p, card: { _ in Self.card }, onDragChange: { [weak self] dragging in
                if !dragging { self?.draw() }
            })
            panel = p
            floats.attach(p) { [weak self] in self?.overMenu = $0 }
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        }
        host.rootView = AnyView(Self.view(items, block: block, pinned: pinned, agentCopy: agentCopy,
                                          remove: { [weak self] in self?.remove($0.id) },
                                          closed: { [weak self] item in
                                              if self?.remove(item.id) == true { self?.history?.record(item.id, .closed) }
                                          },
                                          acted: { [weak self] in self?.history?.record($0.id, .acted($1)) },
                                          pin: { [weak self] in self?.pinned.toggle(); self?.draw() },
                                          hover: { [weak self] in self?.overCard = $0 },
                                          snooze: { [weak self] in self?.snooze($0.vault.cfg.id, for: $1) }).environment(\.pdFloats, floats.floats))
        if isNew { panel?.orderFrontRegardless() }
    }

    private func tick() {
        guard !overCard, !overMenu, !pinned, !move.isDragging, SupportPrompt.idleSeconds() < 60 else { return }
        for i in items.indices { items[i].left? -= 1 }
        let expired = items.filter { $0.left ?? 1 <= 0 }
        guard !expired.isEmpty else { return }
        items.removeAll { $0.left ?? 1 <= 0 }
        draw()
        for item in expired { history?.record(item.id, .timedOut) }
    }

    private func hide() {
        timer?.invalidate()
        timer = nil
        (pinned, overCard, overMenu) = (false, false, false)
        guard let p = panel else { return }
        panel = nil
        move.detach()
        move = PopupMove()
        floats.detach(p)
        p.contentView = nil // a hidden panel keeps rendering otherwise
        p.close()
    }

    // MARK: what they say

    static func view(_ items: [Item], block: PDNoticeBlock, pinned: Bool = false, open: Bool = false,
                     agentCopy: AgentCopyFeedback = AgentCopyFeedback(), remove: @escaping (Item) -> Void = { _ in },
                     closed: @escaping (Item) -> Void = { _ in }, acted: ((Item, VaultNoticeAction) -> Void)? = nil,
                     pin: @escaping () -> Void = {},
                     hover: @escaping (Bool) -> Void = { _ in }, snooze: @escaping (Item, TimeInterval) -> Void = { _, _ in }) -> some View {
        VaultNoticeContent(agentCopy: agentCopy) {
            cards(items, block: block, pinned: pinned, open: open, agentCopy: agentCopy,
                  remove: remove, closed: closed, acted: acted, pin: pin, hover: hover, snooze: snooze)
        }
    }

    private static func cards(_ items: [Item], block: PDNoticeBlock, pinned: Bool, open: Bool, agentCopy: AgentCopyFeedback,
                              remove: @escaping (Item) -> Void, closed: @escaping (Item) -> Void,
                              acted: ((Item, VaultNoticeAction) -> Void)?, pin: @escaping () -> Void, hover: @escaping (Bool) -> Void,
                              snooze: @escaping (Item, TimeInterval) -> Void) -> some View {
        var rows = items.map { item in
            notice(item, snooze: { snooze(item, $0) }, agentCopy: agentCopy, dismiss: { closed(item) },
                   acted: acted.map { action in { action(item, $0) } }, close: { remove(item) })
        }
        let view: PDNoticeView
        if items.count == 1 {
            if rows[0].title == rows[0].headline { rows[0].title = nil } // the card's headline has said it
            view = PDNoticeView(rows[0], style: items[0].news.isFailure ? .island : .capsule, compact: true, pinned: pinned, forceExpanded: open,
                                onDismiss: { closed(items[0]) }, onPin: pin, onHover: hover)
        } else {
            let failed = items.contains { $0.news.isFailure }
            var all = PDNotice("\(items.count) vaults", role: failed ? .fix : .news, symbol: failed ? "exclamationmark.triangle.fill" : "folder")
            all.rows = rows
            view = PDNoticeView(all, style: .group, compact: true, block: block, onDismiss: {}, onHover: hover)
        }
        return view.environment(\.pdTheme, Theme.look)
    }

    static func notice(_ item: Item, snooze: ((TimeInterval) -> Void)? = nil,
                       agentCopy: AgentCopyFeedback = AgentCopyFeedback(), dismiss: (() -> Void)? = nil,
                       acted: ((VaultNoticeAction) -> Void)? = nil, close: @escaping () -> Void) -> PDNotice {
        let v = item.vault
        func addActions(_ notice: inout PDNotice, failure: VaultFailure? = nil, message: String? = nil) {
            for action in VaultNoticeAction.popup(for: item.news.kind) {
                switch action {
                case .snooze:
                    guard let snooze else { continue }
                    notice.actions.append(PDNoticeAction(action.title, display: .title, tip: action.tip, menu: snoozeOptions.map { option in
                        PDMenuItem(option.label) { snooze(option.seconds) }
                    }))
                case .agent:
                    guard let event = item.news.agentEvent(at: item.at) else { continue }
                    let copied = agentCopy.copied == item.id
                    notice.actions.append(PDNoticeAction(copied ? "Copied" : action.title,
                        symbol: copied ? "checkmark" : action.symbol, display: .icon, tip: copied ? "Copied" : action.tip) {
                        if agentCopy.copy(event, for: v, id: item.id) { acted?(.agent) }
                    })
                case .details:
                    guard let failure else { continue }
                    notice.actions.append(PDNoticeAction(action.title, tip: action.tip) {
                        if copyText(failure.details) { acted?(.details) }
                    })
                case .settings:
                    notice.actions.append(PDNoticeAction(action.title, tip: action.tip) {
                        close()
                        (NSApp.delegate as? AppDelegate)?.vaultSettings(v)
                        acted?(.settings)
                    })
                case .commit, .commitAgain, .push:
                    notice.primary = PDNoticeAction(action.title, symbol: action.symbol, prominent: action.prominent, tip: action.tip,
                                                    short: action == .commit ? "Commit…" : nil) {
                        close()
                        guard let app = NSApp.delegate as? AppDelegate else { return }
                        switch action {
                        case .commit:
                            if let acted { app.promptCommit(v, onShow: { acted(.commit) }) }
                            else { app.commit(v) }
                        case .commitAgain:
                            app.commit(v, message ?? "")
                            acted?(.commitAgain)
                        case .push:
                            app.push(v)
                            acted?(.push)
                        default: break
                        }
                    }
                }
            }
        }
        func made(_ state: String, _ role: PDRole, _ symbol: String, _ headline: String) -> PDNotice {
            var n = PDNotice(state, role: role, symbol: symbol)
            (n.headline, n.title, n.id) = (headline, headline, v.statePath)
            n.close = PDNoticeAction("Close", tip: "Close this; nothing else changes", run: dismiss ?? close)
            return n
        }
        func failed(_ headline: String, _ f: VaultFailure, message: String? = nil) -> PDNotice {
            var n = made(f.ofCommit ? "Commit failed" : "Push failed", .fix, "exclamationmark.triangle.fill", headline)
            (n.title, n.quote, n.quoteLines) = (f.plain, f.details, 4)
            n.context = headline
            n.urgent = true // open in the block: it needs reading
            n.copy = { if copyText($0) { acted?(.details) } }
            addActions(&n, failure: f, message: message)
            return n
        }
        switch item.news {
        case .committed(let message, let pushed):
            var n = made(pushed ? "Backed up" : "Committed", .done, "checkmark", "\(v.name): \(pushed ? "committed and pushed" : "committed")")
            n.quote = message
            return n
        case .pushed:
            var n = made("Backed up", .done, "checkmark", "\(v.name): pushed")
            n.behavior = .neverOpens
            return n
        case .pushFailed(let f, let justCommitted):
            return failed(justCommitted ? "\(v.name) is committed, but the push failed" : "Couldn't push \(v.name)", f)
        case .commitFailed(let f, let message):
            return failed("Couldn't commit \(v.name)", f, message: message)
        case .reminder(let files):
            var n = made("Reminder", .turn, "tray.full.fill", "\(v.name): \(files) file\(files == 1 ? "" : "s") uncommitted")
            n.behavior = .alwaysOpen
            addActions(&n)
            return n
        }
    }
}

private struct VaultNoticeContent<Content: View>: View {
    @ObservedObject var agentCopy: AgentCopyFeedback
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

final class AgentCopyFeedback: ObservableObject {
    static let title = "Copy for Agent"
    static let tip = "Copy a prompt for an agent session that is already running"
    static let receipt = "Copied. Paste it into an agent's session."

    @Published private(set) var copied: UUID?
    private var clear: Task<Void, Never>?

    init(copied: UUID? = nil) { self.copied = copied }

    @MainActor @discardableResult func copy(_ event: VaultAgentEvent, for vault: Vault, id: UUID) -> Bool {
        guard copyText(event.prompt(for: vault)) else { return false }
        copied = id
        AccessibilityNotification.Announcement("Copied").post()
        clear?.cancel()
        clear = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.copied = nil }
        }
        return true
    }
}

/// Where "Copy Details" and "Copy for Agent" write; a test points it at its own pasteboard.
var copyPasteboard = NSPasteboard.general

@discardableResult func copyText(_ text: String) -> Bool {
    copyPasteboard.clearContents()
    return copyPasteboard.setString(text, forType: .string)
}
