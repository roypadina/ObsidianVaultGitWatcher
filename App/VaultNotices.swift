import AppKit
import PadinaDesignSystem
import SwiftUI

enum VaultNoticeEvent {
    case shown(panel: Bool), suppressed, replaced, closed, timedOut
    case acted(VaultNoticeAction), committed, skipped, snoozed(Date)
    case clean, gone, off

    func step(at: Date = Date()) -> NoticeStep {
        switch self {
        case .shown(let panel): NoticeStep(at: at, what: .shown, who: .app, code: panel ? "panel" : nil)
        case .suppressed: NoticeStep(at: at, what: .notShown, who: .app, code: "snoozed")
        case .replaced: NoticeStep(at: at, what: .replaced, who: .app, code: "newer")
        case .closed: NoticeStep(at: at, what: .closed, who: .you)
        case .timedOut: NoticeStep(at: at, what: .timedOut, who: .app)
        case .acted(let action): NoticeStep(at: at, what: .acted, who: .you, code: action.rawValue)
        case .committed: NoticeStep(at: at, what: .acted, who: .you, code: "committed")
        case .skipped: NoticeStep(at: at, what: .acted, who: .you, code: "skipped")
        case .snoozed(let until): NoticeStep(at: at, what: .snoozed, who: .you, until: until)
        case .clean: NoticeStep(at: at, what: .resolved, who: .app, code: "clean")
        case .gone: NoticeStep(at: at, what: .resolved, who: .app, code: "gone")
        case .off: NoticeStep(at: at, what: .notShown, who: .app, code: "off")
        }
    }

    static func dialogAnswer(_ button: String, until: Date) -> Self {
        switch button {
        case "Commit": .committed
        case "Skip these changes": .skipped
        case "Snooze": .snoozed(until)
        default: .timedOut
        }
    }
}

final class VaultNotices: Sendable {
    let history: NoticeHistory

    init(url: URL?) { history = NoticeHistory(url: url) }

    /// nil: kept in memory only. Another file of the app has that name, or the folder is part of a watched vault, where the next commit would take it along.
    static func file(in dir: String, avoiding paths: [String], vaults: [String] = []) -> URL? {
        let folder = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path.lowercased() + "/"
        guard !vaults.contains(where: { folder.hasPrefix(URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.lowercased() + "/") }) else { return nil }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("notices.jsonl").standardizedFileURL
        let reserved = [url.path, url.path + ".lock", url.deletingLastPathComponent().appendingPathComponent("notices.broken.jsonl").path]
        let locations = Set(reserved.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.lowercased() })
        guard paths.allSatisfy({ !locations.contains(URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.lowercased()) }) else { return nil }
        return url
    }

    static func vaultRef(_ vault: Vault) -> String { NoticeHistory.id(from: vault.statePath).uuidString }
    private static func folderRef(_ vault: Vault) -> String { NoticeHistory.id(from: vault.path).uuidString }
    static func milliseconds(_ at: Date) -> Int64 { Int64((at.timeIntervalSince1970 * 1_000).rounded(.down)) }

    /// These opaque refs keep older entries from acting on later changes, another folder behind the same path, or another place to push to.
    static func changeRef(base: String, tree: String, _ vault: Vault) -> String { ref([base, tree], vault) }
    static func headRef(_ head: String, _ vault: Vault) -> String { ref([head, vault.cfg.remote, vault.cfg.branch], vault) }
    private static func ref(_ parts: [String], _ vault: Vault) -> String {
        NoticeHistory.id(from: (parts + [URL(fileURLWithPath: vault.path).resolvingSymlinksInPath().path]).joined(separator: "\n")).uuidString
    }

    struct DialogSnooze {
        let id: UUID
        let changes: String?

        init(id: UUID, changes: String?) { (self.id, self.changes) = (id, changes) }

        init?(_ state: State) {
            guard let id = state["notice"].flatMap(UUID.init(uuidString:)) else { return nil }
            self.init(id: id, changes: state["noticeChanges"])
        }

        func matches(_ changes: String?) -> Bool { changes != nil && self.changes == changes }

        func save(in state: inout State) {
            state["notice"] = id.uuidString
            state["noticeChanges"] = changes
        }

        static func clear(in state: inout State) {
            state["notice"] = nil
            state["noticeChanges"] = nil
        }
    }

    static func entry(_ news: VaultNews, vault: Vault, id: UUID, changes: String? = nil) -> NoticeEntry {
        var refs = ["vault": vaultRef(vault), "folder": folderRef(vault)]
        let title: String
        switch news {
        case .committed(_, let pushed): title = pushed ? "Committed and pushed" : "Committed"
        case .pushed: title = "Pushed"
        case .pushFailed(let failure, let justCommitted):
            title = justCommitted ? "Committed, but the push failed" : "Couldn't push"
            refs["failure"] = String(milliseconds(failure.at))
        case .commitFailed(let failure, _):
            title = "Couldn't commit"
            refs["failure"] = String(milliseconds(failure.at))
        case .reminder:
            title = news.line
            refs["changes"] = changes
        }
        return NoticeEntry(id: id, kind: news.kind, title: title, place: vault.name, refs: refs)
    }

    func record(_ id: UUID, _ event: VaultNoticeEvent, at: Date = Date()) {
        history.step(id, event.step(at: at))
    }

    func shown(_ entry: NoticeEntry, code: String? = nil, at: Date = Date()) {
        history.present(entry, code: code, at: at)
    }

    func suppressed(_ entry: NoticeEntry, at: Date = Date()) {
        var entry = entry
        entry.steps = [VaultNoticeEvent.suppressed.step(at: at)]
        history.begin(entry)
    }

    func recordUpdateNotice(_ version: String, event: UpdateNotice.Event, at date: Date = Date()) {
        let entry = NoticeEntry(id: NoticeHistory.id(from: "update@\(version)"), kind: "update",
                                title: "Version \(version) is ready", refs: ["version": version])
        switch event {
        case .shown: shown(entry, code: "updateShown", at: date)
        case .later(let until):
            history.step(entry.id, NoticeStep(at: date, what: .snoozed, who: .you, code: "updateLater", until: until))
        case .closed: history.step(entry.id, NoticeStep(at: date, what: .closed, who: .you, code: "updateClosed"))
        case .openedWhatsNew: history.step(entry.id, NoticeStep(at: date, what: .acted, who: .you, code: "updateOpened"))
        }
    }

    /// Called on a utility queue. The cutoff also excludes an entry redisplayed during launch.
    func maintain(days: Int, started: Date? = nil, persistent: Set<UUID> = [], now: Date = Date()) {
        _ = try? history.trim(days: days, now: now)
        guard let started else { return }
        let cutoff = Self.milliseconds(started)
        history.interruptOpen(where: { entry in
            guard let last = entry.steps.last, Self.milliseconds(last.at) < cutoff,
                  let presentation = entry.steps.last(where: { $0.what == .shown || $0.what == .shownAgain }) else { return false }
            if last.what == .snoozed {
                return !persistent.contains(entry.id) && !(last.code == "updateLater" && last.until != nil)
            }
            // The open panel and the short-lived reminder banner disappear on their own.
            return presentation.code != "panel" && (entry.kind != "reminder" || presentation.code == "dialog")
        }, now: started)
    }

    static func words(_ step: NoticeStep) -> String? {
        switch step.code {
        case "panel": "Shown in the open panel"
        case "dialog": "Shown as a window"
        case "commit": "You opened the commit window"
        case "commitAgain": "You tried the commit again"
        case "push": "You tried the push again"
        case "committed": "You chose Commit"
        case "skipped": "You skipped these changes"
        case "settings": "You opened the vault's settings"
        case "details": "You copied the details"
        case "agent": "You copied it for an agent"
        case "clean": "It no longer needed you"
        case "gone": "The vault is no longer watched"
        case "updateShown": "Shown: the update was ready"
        case "updateOpened": "You opened What’s New"
        case "updateClosed": "You closed the update notice"
        case "updateLater": step.until.map { "You chose Later, until \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "You chose Later"
        default: nil
        }
    }

    @MainActor
    static func updateLive(_ entry: NoticeEntry, offered: String?, canOpen: Bool,
                           open: @escaping @MainActor () -> Void) -> NoticeLive {
        guard let version = entry.refs["version"], version == offered else { return NoticeLive() }
        return NoticeLive(buttons: [
            NoticeButton(id: "whatsNew", title: "What's New…", symbol: "sparkles", tip: "See what changed in version \(version)",
                         disabled: !canOpen, run: open)
        ])
    }

    static func icon(_ kind: String) -> PDIcon {
        switch kind {
        case "backup": "checkmark.circle"
        case "push", "commit": "exclamationmark.triangle"
        case "reminder": "tray.full.fill"
        case "update": "arrow.down.circle"
        default: "bell"
        }
    }

    struct Live {
        var vault: Vault? = nil
        var actions: [VaultNoticeAction] = []
        var why: String? = nil
        var showing = false
        var currentFailure = false
    }

    /// Rendering or asking again at the click must never start Git or move a popup.
    static func live(_ entry: NoticeEntry, vaults: [Vault], statuses: [UUID: Status], failures: [UUID: VaultFailure],
                     busy: [UUID: String], items: [Notices.Item]) -> Live {
        guard let vault = vaults.first(where: {
            $0.cfg.enabled && vaultRef($0) == entry.refs["vault"] && folderRef($0) == entry.refs["folder"]
        }) else { return Live(why: "\(entry.place.isEmpty ? "This vault" : entry.place) is no longer watched.") }
        let id = vault.cfg.id
        let showing = items.contains { $0.id == entry.id }
        guard busy[id] == nil else { return Live(why: "Git is busy with \(vault.name).", showing: showing) }
        if entry.kind == "backup" { return Live(vault: vault, actions: [.settings], showing: showing) }
        guard let status = statuses[id] else { return Live(why: "Checking \(vault.name).", showing: showing) }
        if entry.kind == "push" || entry.kind == "commit" {
            guard let failure = failures[id], String(milliseconds(failure.at)) == entry.refs["failure"],
                  failure.ofCommit == (entry.kind == "commit"), !status.unusable, !failure.isOver(status) else {
                // Failures live in memory: after a restart, or beside a newer one, the problem can still be there.
                let open = entry.kind == "push" ? status.unpushed > 0 : status.files > 0
                return Live(why: open ? "An older problem. The vault's card shows how it is now." : "This was fixed since.", showing: showing)
            }
            if failure.ofCommit, status.state == "skipped" { return Live(why: "You skipped these changes.", showing: showing) }
            let current = failure.ofCommit ? status.changeRef : status.headRef
            if let original = failure.retryRef, let current, original != current {
                return Live(why: "The changes have moved on.", showing: showing)
            }
            let canRetry = current != nil && failure.retryRef == current && (failure.ofCommit || vault.cfg.push)
            let actions = VaultNoticeAction.popup(for: entry.kind).compactMap { action -> VaultNoticeAction? in
                if action == .snooze || (action.prominent && !canRetry) { return nil }
                return action == .commitAgain ? .commit : action
            }
            return Live(vault: vault, actions: actions, showing: showing, currentFailure: true)
        }
        guard entry.kind == "reminder", status.files > 0, !status.unusable, status.state != "skipped" else {
            return Live(why: "Nothing is left to commit.", showing: showing)
        }
        guard status.changeRef != nil, status.changeRef == entry.refs["changes"] else {
            return Live(why: "The changes have moved on.", showing: showing)
        }
        let actions = VaultNoticeAction.popup(for: entry.kind).filter { $0 != .snooze }
        return Live(vault: vault, actions: actions + [.settings], showing: showing)
    }
}

@MainActor
enum VaultHistoryWindow {
    private static var window: NoticeHistoryWindow?

    static func show(app: AppDelegate) {
        let w = window ?? NoticeHistoryWindow(VaultHistoryPage(store: store, app: app).sharedLook())
        window = w
        AccessoryWindows.shared.show(w)
        app.refreshDisplay()
    }
}

@MainActor
private struct VaultHistoryPage: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject private var notices = Notices.shared
    @ObservedObject private var updates = Updates.notice
    @SwiftUI.State private var feed: NoticeFeed
    weak var app: AppDelegate?

    init(store: ConfigStore, app: AppDelegate) {
        self.store = store
        self.app = app
        _feed = SwiftUI.State(initialValue: NoticeFeed(history: store.notices.history))
    }

    var body: some View {
        NoticeHistoryPage(feed: feed, app: NoticeHistoryApp(live: live, words: VaultNotices.words,
                                                           icon: VaultNotices.icon, reload: { app?.refreshDisplay() }),
                          days: store.config.historyDays)
    }

    private var busy: [UUID: String] {
        var busy = store.busy
        if let dialog = notices.dialog { busy[dialog.vault.cfg.id] = "Reminder open" }
        return busy
    }

    private func live(_ entry: NoticeEntry) -> NoticeLive {
        if entry.kind == "update" {
            return VaultNotices.updateLive(entry, offered: updates.offeredVersion, canOpen: updates.canCheck) { updates.showWhatsNew() }
        }
        let state = VaultNotices.live(entry, vaults: store.vaults, statuses: store.statuses,
                                      failures: store.failures, busy: busy, items: notices.items)
        return display(state, dialogID: notices.dialog?.id, entry: entry) { action in
            guard let vault = state.vault else { return }
            invoke(action, entry: entry, vault: vault)
        }
    }

    private func invoke(_ action: VaultNoticeAction, entry: NoticeEntry, vault: Vault) {
        guard let app else { return }
        let history = store.notices
        switch action {
        case .settings:
            notices.remove(entry.id)
            app.vaultSettings(vault)
            history.record(entry.id, .acted(.settings))
        case .details:
            if let failure = store.failures[vault.cfg.id], copyText(failure.details) { history.record(entry.id, .acted(.details)) }
        case .agent:
            let event = entry.kind == "reminder"
                ? store.statuses[vault.cfg.id].map { VaultAgentEvent.reminder(files: $0.files, at: entry.lastShown ?? entry.steps.first?.at ?? Date()) }
                : store.failures[vault.cfg.id].map(VaultAgentEvent.failure)
            if let event, app.agentCopy.copy(event, for: vault, id: entry.id) { history.record(entry.id, .acted(.agent)) }
        case .commit, .push:
            // The vault can have changed since its last check: ask git once more, then do what the menu does.
            DispatchQueue.global(qos: .userInitiated).async {
                let fresh = currentStatus(vault)
                DispatchQueue.main.async {
                    guard let target = store.activeVault(matching: vault) else { return }
                    let state = VaultNotices.live(entry, vaults: [target], statuses: [target.cfg.id: fresh],
                                                  failures: store.failures, busy: busy, items: notices.items)
                    guard state.actions.contains(action) else { app.refreshDisplay(); return }
                    notices.remove(entry.id)
                    if action == .commit {
                        app.promptCommit(target) { history.record(entry.id, .acted(.commit)) }
                    } else {
                        app.push(target)
                        history.record(entry.id, .acted(.push))
                    }
                }
            }
        case .commitAgain, .snooze: break
        }
    }
}

@MainActor
private func display(_ state: VaultNotices.Live, dialogID: UUID? = nil, entry: NoticeEntry,
                     run: @escaping @MainActor (VaultNoticeAction) -> Void) -> NoticeLive {
    NoticeLive(buttons: state.actions.map { action in
        NoticeButton(id: action.rawValue, title: action.title, symbol: action.symbol, tip: action.tip,
                     prominent: action.prominent) { run(action) }
    }, why: state.why, showing: state.showing || dialogID == entry.id, currentFailure: state.currentFailure)
}

@MainActor
func vaultHistoryShots() -> [(name: String, view: AnyView, size: CGSize?)] {
    let now = Date()
    let notes = Vault(path: "/Example/Notes", statePath: "/Example/state-notes.json")
    let recipes = Vault(path: "/Example/Recipes", statePath: "/Example/state-recipes.json")
    let journal = Vault(path: "/Example/Journal", statePath: "/Example/state-journal.json")
    let failedAt = now.addingTimeInterval(-650)
    let failure = VaultFailure(ofCommit: false, plain: "The remote isn't reachable.", details: "Example failure", at: failedAt, retryRef: "recipes")
    let reminder = VaultNotices.entry(.reminder(files: 3), vault: notes, id: UUID(), changes: "notes")
    let failed = VaultNotices.entry(.pushFailed(failure, justCommitted: true), vault: recipes, id: UUID())
    let backup = VaultNotices.entry(.committed("", pushed: true), vault: journal, id: UUID())
    let history = VaultNotices(url: nil)
    history.shown(backup, at: now.addingTimeInterval(-4_000))
    history.record(backup.id, .closed, at: now.addingTimeInterval(-3_995))
    history.shown(failed, at: failedAt)
    history.record(failed.id, .acted(.details), at: now.addingTimeInterval(-590))
    history.shown(reminder, code: "dialog", at: now.addingTimeInterval(-180))
    history.record(reminder.id, .snoozed(now.addingTimeInterval(3_420)), at: now.addingTimeInterval(-175))

    let statuses = [notes.cfg.id: Status(state: "snoozed", files: 3, changeRef: "notes"),
                    recipes.cfg.id: Status(state: "error", unpushed: 1, headRef: "recipes")]
    let actions = NoticeHistoryApp(live: { entry in
        let state = VaultNotices.live(entry, vaults: [notes, recipes, journal], statuses: statuses,
                                     failures: [recipes.cfg.id: failure], busy: [:], items: [])
        return display(state, entry: entry) { _ in }
    }, words: VaultNotices.words, icon: VaultNotices.icon)

    func shot(_ name: String, feed: NoticeFeed, open: UUID? = nil) -> (String, AnyView, CGSize?) {
        feed.openID = open
        return (name, AnyView(NoticeHistoryPage(feed: feed, app: actions).sharedLook()), CGSize(width: 510, height: 680))
    }
    return [
        shot("history", feed: NoticeFeed(history: history.history)),
        shot("history-open", feed: NoticeFeed(history: history.history), open: failed.id),
        shot("history-empty", feed: NoticeFeed(history: NoticeHistory(url: nil))),
    ]
}
