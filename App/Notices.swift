// What came of a commit or a push, and the banner reminder: the shared look's small notices, top right. They never take the
// keyboard; everything they offer is also on the vault's card in the panel and in the menu.
import AppKit
import PadinaDesignSystem
import SwiftUI

enum VaultNews {
    case committed(String, pushed: Bool), pushed
    case pushFailed(VaultFailure, justCommitted: Bool), commitFailed(VaultFailure, message: String)
    case reminder(files: Int)

    var isFailure: Bool { switch self { case .pushFailed, .commitFailed: true; default: false } }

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
func notify(_ news: VaultNews, _ v: Vault) {
    guard AppDelegate.isRunning else { return print("\(v.name): \(news.line)") }
    DispatchQueue.main.async { Notices.shared.show(news, v) }
}

/// One small card, or one block when several vaults have news. The newest news of a vault takes the place of its older.
@MainActor
final class Notices {
    static let shared = Notices()

    struct Item {
        let vault: Vault, news: VaultNews
        /// Seconds left on screen, counted only while someone is at the Mac and the pointer is elsewhere. nil: until it is closed.
        var left: Int?

        init(_ news: VaultNews, _ vault: Vault) {
            (self.news, self.vault) = (news, vault)
            left = news.isFailure ? nil : { if case .reminder = news { 15 } else { 6 } }()
        }
    }

    private(set) var items: [Item] = []
    private var panel: NSPanel?
    private var timer: Timer?
    private let floats = PDFloatPanels(theme: Theme.look)
    private let block = PDNoticeBlock(compact: true)
    private var pinned = false, overCard = false, overMenu = false

    var isEmpty: Bool { items.isEmpty }

    func show(_ news: VaultNews, _ v: Vault) {
        // The open panel says it on the vault's card.
        if StatusPanel.shared.isShown { return remove(v) }
        SupportPrompt.interrupted()
        items.removeAll { $0.vault.statePath == v.statePath }
        items.insert(Item(news, v), at: 0)
        pinned = false
        AccessibilityNotification.Announcement(Self.notice(items[0], close: {}).spoken).post() // VoiceOver doesn't notice a window that is never key
        draw()
    }

    func remove(_ v: Vault) {
        items.removeAll { $0.vault.statePath == v.statePath }
        draw()
    }

    private func draw() {
        guard !items.isEmpty else { return hide() }
        let host: PDFirstMouseHostingView<AnyView>
        if let panel { host = panel.contentView as! PDFirstMouseHostingView<AnyView> } else {
            let mouse = NSEvent.mouseLocation
            guard let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
            let most = PDNoticeStyle.group.windowSize, size = CGSize(width: most.width, height: min(most.height, screen.height - 24))
            let p = NSPanel(contentRect: NSRect(x: screen.maxX - size.width + 12, y: screen.maxY - size.height - 12, width: size.width, height: size.height),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.level = .statusBar
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false // the card draws its own
            p.isMovableByWindowBackground = true
            host = PDFirstMouseHostingView(rootView: AnyView(EmptyView()))
            host.sizingOptions = [] // the window keeps its size, the card opens inside it
            p.contentView = host
            block.room = size.height - PDNoticeStyle.group.inset
            panel = p
            p.orderFrontRegardless()
            floats.attach(p) { [weak self] in self?.overMenu = $0 }
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        }
        host.rootView = AnyView(Self.view(items, block: block, pinned: pinned, close: { [weak self] in self?.remove($0) }, pin: { [weak self] in self?.pinned.toggle(); self?.draw() },
                                          hover: { [weak self] in self?.overCard = $0 }).environment(\.pdFloats, floats.floats))
    }

    private func tick() {
        guard !overCard, !overMenu, !pinned, SupportPrompt.idleSeconds() < 60 else { return }
        for i in items.indices { items[i].left? -= 1 }
        guard items.contains(where: { $0.left ?? 1 <= 0 }) else { return }
        items.removeAll { $0.left ?? 1 <= 0 }
        draw()
    }

    private func hide() {
        timer?.invalidate()
        timer = nil
        (pinned, overCard, overMenu) = (false, false, false)
        guard let p = panel else { return }
        panel = nil
        floats.detach(p)
        p.contentView = nil // a hidden panel keeps rendering otherwise
        p.close()
    }

    // MARK: what they say

    static func view(_ items: [Item], block: PDNoticeBlock, pinned: Bool = false, open: Bool = false, close: @escaping (Vault) -> Void = { _ in }, pin: @escaping () -> Void = {},
                     hover: @escaping (Bool) -> Void = { _ in }) -> some View {
        var rows = items.map { item in notice(item) { close(item.vault) } }
        let view: PDNoticeView
        if items.count == 1 {
            if rows[0].title == rows[0].headline { rows[0].title = nil } // the card's headline has said it
            view = PDNoticeView(rows[0], style: items[0].news.isFailure ? .island : .capsule, compact: true, pinned: pinned, forceExpanded: open,
                                onDismiss: { close(items[0].vault) }, onPin: pin, onHover: hover)
        } else {
            let failed = items.contains { $0.news.isFailure }
            var all = PDNotice("\(items.count) vaults", role: failed ? .fix : .news, symbol: failed ? "exclamationmark.triangle.fill" : "folder")
            all.rows = rows
            view = PDNoticeView(all, style: .group, compact: true, block: block, onDismiss: {}, onHover: hover)
        }
        return view.environment(\.pdTheme, Theme.look)
    }

    static func notice(_ item: Item, close: @escaping () -> Void) -> PDNotice {
        let v = item.vault
        func made(_ state: String, _ role: PDRole, _ symbol: String, _ headline: String) -> PDNotice {
            var n = PDNotice(state, role: role, symbol: symbol)
            (n.headline, n.title, n.id) = (headline, headline, v.statePath)
            n.close = PDNoticeAction("Close", tip: "Close this; nothing else changes", run: close)
            return n
        }
        func failed(_ headline: String, _ f: VaultFailure, again: String, tip: String, _ run: @escaping (AppDelegate) -> Void) -> PDNotice {
            var n = made(f.ofCommit ? "Commit failed" : "Push failed", .fix, "exclamationmark.triangle.fill", headline)
            (n.title, n.quote, n.quoteLines) = (f.plain, f.details, 4)
            n.context = headline
            n.urgent = true // open in the block: it needs reading
            n.copy = copyText
            n.primary = PDNoticeAction(again, symbol: "arrow.clockwise", prominent: true, tip: tip) { close(); (NSApp.delegate as? AppDelegate).map(run) }
            n.actions = [PDNoticeAction("Copy Details", tip: "Copy what git said") { copyText(f.details) },
                         PDNoticeAction("Vault Settings…", tip: "Open this vault's settings") { close(); (NSApp.delegate as? AppDelegate)?.vaultSettings(v) }]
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
            return failed(justCommitted ? "\(v.name) is committed, but the push failed" : "Couldn't push \(v.name)", f, again: "Push Again", tip: "Try the push again") { $0.push(v) }
        case .commitFailed(let f, let message):
            return failed("Couldn't commit \(v.name)", f, again: "Commit Again", tip: "Try the commit again, with the same message") { $0.commit(v, message) }
        case .reminder(let files):
            var n = made("Reminder", .turn, "tray.full.fill", "\(v.name): \(files) file\(files == 1 ? "" : "s") uncommitted")
            n.behavior = .neverOpens
            n.primary = PDNoticeAction("Commit…", symbol: "checkmark", prominent: true, tip: "Write a message and commit", short: "Commit…") { close(); (NSApp.delegate as? AppDelegate)?.commit(v) }
            return n
        }
    }
}

/// Where "Copy Details" writes; a test points it at its own pasteboard.
var copyPasteboard = NSPasteboard.general

func copyText(_ text: String) {
    copyPasteboard.clearContents()
    copyPasteboard.setString(text, forType: .string)
}
