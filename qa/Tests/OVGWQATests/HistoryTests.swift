import AppKit
import XCTest
@testable import OVGWCore

final class HistoryTests: AppCase {
    private var example: Vault { Vault(path: "/Example/Notes", statePath: "/Example/state-notes.json") }
    private let date = Date(timeIntervalSince1970: 2_000_000_000)
    private var historyURL: URL { box("notices.jsonl") }

    @MainActor
    func test_H01_popupAndDialogEnds() throws {
        let vault = example
        let history = VaultNotices(url: historyURL)
        let until = date.addingTimeInterval(3_600)
        let table: [(VaultNoticeEvent, NoticeStep.What, NoticeStep.Who, String?, Date?)] = [
            (.shown(panel: false), .shown, .app, nil, nil),
            (.shown(panel: true), .shown, .app, "panel", nil),
            (.suppressed, .notShown, .app, "snoozed", nil),
            (.replaced, .replaced, .app, "newer", nil),
            (.closed, .closed, .you, nil, nil),
            (.timedOut, .timedOut, .app, nil, nil),
            (.gone, .resolved, .app, "gone", nil),
            (.clean, .resolved, .app, "clean", nil),
            (.off, .notShown, .app, "off", nil),
            (.snoozed(until), .snoozed, .you, nil, until),
            (.acted(.commit), .acted, .you, "commit", nil),
            (.acted(.commitAgain), .acted, .you, "commitAgain", nil),
            (.acted(.push), .acted, .you, "push", nil),
            (.acted(.settings), .acted, .you, "settings", nil),
            (.acted(.details), .acted, .you, "details", nil),
            (.acted(.agent), .acted, .you, "agent", nil),
            (.dialogAnswer("Commit", until: until), .acted, .you, "committed", nil),
            (.dialogAnswer("Skip these changes", until: until), .acted, .you, "skipped", nil),
            (.dialogAnswer("Snooze", until: until), .snoozed, .you, nil, until),
            (.dialogAnswer("dismiss", until: until), .timedOut, .app, nil, nil),
        ]
        for (event, what, who, code, expectedUntil) in table {
            let entry = Notices.Item(.reminder(files: 3), vault).entry
            if what == .notShown && code == "snoozed" {
                history.suppressed(entry, at: date)
            } else if what == .shown {
                history.shown(entry, code: event.step().code, at: date)
            } else {
                history.shown(entry, at: date.addingTimeInterval(-1))
                history.record(entry.id, event, at: date)
            }
            let recorded = try XCTUnwrap(history.history.loadNow().entries.first { $0.id == entry.id }?.steps.last)
            XCTAssertEqual(recorded, NoticeStep(at: date, what: what, who: who, code: code, until: expectedUntil))
        }
        let old = Notices.Item(.pushed, vault).entry
        let new = Notices.Item(.reminder(files: 3), vault).entry
        history.shown(old, at: date)
        history.record(old.id, .replaced, at: date.addingTimeInterval(1))
        history.shown(new, at: date.addingTimeInterval(1))
        let entries = history.history.loadNow().entries
        XCTAssertEqual(entries.first { $0.id == old.id }?.steps.map(\.what), [.shown, .replaced])
        XCTAssertEqual(entries.first { $0.id == new.id }?.steps.map(\.what), [.shown])
    }

    @MainActor
    func test_H02_snoozedPopupRetainsIDAndReturnsAfterClear() throws {
        let history = VaultNotices(url: historyURL)
        let original = Notices.Item(.reminder(files: 3), example, changes: "tree")
        let until = date.addingTimeInterval(900)
        let snooze = Notices.Snooze(item: original, until: until)
        let news = try XCTUnwrap(snooze.news(at: until, status: Status(state: "pending", files: 3), failure: nil))
        let returning = snooze.waking(with: news, vault: example, changes: "tree")
        history.shown(original.entry, at: date)
        history.record(original.id, .snoozed(until), at: date)
        history.shown(returning.entry, at: until)
        var entry = try XCTUnwrap(history.history.loadNow().entries.only)
        XCTAssertEqual(entry.id, original.id)
        XCTAssertEqual(entry.steps.map(\.what), [.shown, .snoozed, .shownAgain])

        try history.history.clear()
        history.record(original.id, .acted(.details), at: until)
        XCTAssertTrue(history.history.loadNow().entries.isEmpty)
        history.shown(returning.entry, at: until)
        entry = try XCTUnwrap(history.history.loadNow().entries.only)
        XCTAssertEqual(entry.id, original.id)
        XCTAssertEqual(entry.steps.map(\.what), [.shown])

        // Back with other changes than it was put off with: another entry, whose Commit… is about what it shows.
        let changed = snooze.waking(with: .reminder(files: 4), vault: example, changes: "other tree")
        XCTAssertNotEqual(changed.id, original.id)
        XCTAssertEqual(changed.entry.refs["changes"], "other tree")
    }

    func test_H10_refsAndFileLocation() {
        var vault = example
        let head = VaultNotices.headRef("abc", vault), changes = VaultNotices.changeRef(base: "a", tree: "b", vault)
        vault.cfg.remote = "elsewhere"
        XCTAssertNotEqual(VaultNotices.headRef("abc", vault), head, "another place to push to")
        XCTAssertEqual(VaultNotices.changeRef(base: "a", tree: "b", vault), changes)
        let moved = Vault(path: "/Example/Other", statePath: vault.statePath)
        XCTAssertNotEqual(VaultNotices.changeRef(base: "a", tree: "b", moved), changes, "another folder")

        XCTAssertEqual(VaultNotices.file(in: "/Example/config", avoiding: [], vaults: ["/Example/Notes"])?.path, "/Example/config/notices.jsonl")
        XCTAssertNil(VaultNotices.file(in: "/Example/Notes/config", avoiding: [], vaults: ["/Example/Notes"]), "it would be committed")
        XCTAssertNil(VaultNotices.file(in: "/Example/Notes", avoiding: [], vaults: ["/Example/Notes"]))
        XCTAssertNotNil(VaultNotices.file(in: "/Example/Notes2", avoiding: [], vaults: ["/Example/Notes"]))
        XCTAssertNil(VaultNotices.file(in: "/Example/config", avoiding: ["/Example/config/notices.jsonl"]), "the log file")
    }

    @MainActor
    func test_H03_liveButtonsMatchTheCurrentWork() throws {
        let vault = example, id = vault.cfg.id
        let failure = VaultFailure(ofCommit: false, plain: "Failed", details: "Git output",
                                   at: date.addingTimeInterval(0.123), retryRef: "head")
        let commitFailure = VaultFailure(ofCommit: true, plain: "Failed", details: "Git output",
                                         at: failure.at, retryRef: "tree")
        let dirty = Status(state: "pending", files: 3, unpushed: 1, headRef: "head", changeRef: "tree")
        let push = Notices.Item(.pushFailed(failure, justCommitted: false), vault)
        let commit = Notices.Item(.commitFailed(commitFailure, message: "Example"), vault)
        let reminder = Notices.Item(.reminder(files: 3), vault, changes: "tree")
        let backup = Notices.Item(.pushed, vault)
        func live(_ item: Notices.Item, _ status: Status?, failure: VaultFailure? = nil,
                  busy: Bool = false, vaults: [Vault]? = nil) -> VaultNotices.Live {
            VaultNotices.live(item.entry, vaults: vaults ?? [vault], statuses: status.map { [id: $0] } ?? [:],
                             failures: failure.map { [id: $0] } ?? [:], busy: busy ? [id: "Busy"] : [:], items: [item])
        }
        XCTAssertEqual(live(push, dirty, failure: failure).actions, [.push, .details, .settings, .agent])
        XCTAssertTrue(live(push, dirty, failure: failure).currentFailure)
        XCTAssertTrue(live(push, dirty, failure: failure).showing)
        XCTAssertEqual(live(commit, dirty, failure: commitFailure).actions, [.commit, .details, .settings, .agent])
        XCTAssertEqual(live(reminder, dirty).actions, [.commit, .agent, .settings])
        XCTAssertEqual(live(backup, nil).actions, [.settings])
        var snoozed = dirty; snoozed.state = "snoozed"
        XCTAssertEqual(live(reminder, snoozed).actions, [.commit, .agent, .settings])
        var newer = failure; newer.at = failure.at.addingTimeInterval(0.001)
        var moved = dirty; (moved.changeRef, moved.headRef) = ("other tree", "other head")
        var skipped = dirty; skipped.state = "skipped"
        var disabled = vault; disabled.cfg.enabled = false
        XCTAssertEqual(live(commit, skipped, failure: commitFailure).why, "You skipped these changes.")
        let otherFolder = Vault(path: "/Example/Other", statePath: vault.statePath)
        let results = [
            (live(push, dirty, failure: newer), "An older problem. The vault's card shows how it is now."),
            (live(push, dirty), "An older problem. The vault's card shows how it is now."),
            (live(push, Status()), "This was fixed since."),
            (live(push, Status(checked: date.addingTimeInterval(1)), failure: failure), "This was fixed since."),
            (live(push, moved, failure: failure), "The changes have moved on."),
            (live(commit, moved, failure: commitFailure), "The changes have moved on."),
            (live(reminder, moved), "The changes have moved on."),
            (live(reminder, Status()), "Nothing is left to commit."),
            (live(reminder, skipped), "Nothing is left to commit."),
            (live(reminder, nil), "Checking Notes."),
            (live(backup, dirty, busy: true), "Git is busy with Notes."),
            (live(push, dirty, failure: failure, busy: true), "Git is busy with Notes."),
            (live(reminder, dirty, busy: true), "Git is busy with Notes."),
            (live(reminder, dirty, vaults: []), "Notes is no longer watched."),
            (live(backup, dirty, vaults: [disabled]), "Notes is no longer watched."),
            (live(backup, dirty, vaults: [otherFolder]), "Notes is no longer watched."),
        ]
        for (state, reason) in results {
            XCTAssertTrue(state.actions.isEmpty, reason)
            XCTAssertEqual(state.why, reason)
        }

        let ids = ([VaultNoticeAction.commit, .commitAgain, .push, .details, .settings, .snooze, .agent].map(\.rawValue) + ["whatsNew"])
        XCTAssertEqual(ids.count, Set(ids).count)
        var allowed = true, presses = 0
        let kit = NoticeHistoryApp(live: { _ in
            NoticeLive(buttons: allowed ? [NoticeButton(id: VaultNoticeAction.push.rawValue, title: "Push Again") { presses += 1 }] : [])
        })
        XCTAssertTrue(kit.invoke("push", for: push.entry))
        allowed = false
        XCTAssertFalse(kit.invoke("push", for: push.entry))
        XCTAssertEqual(presses, 1)
    }

    @MainActor
    func test_H04_dialogSnoozeSurvivesRestartAndCleanVaultResolvesIt() throws {
        let vault = makeVault("Notes")
        write(vault, "Changes.md")
        let changes = try XCTUnwrap(currentStatus(vault).changeRef)
        let fp = try XCTUnwrap(fingerprint(vault))
        let item = Notices.Item(.reminder(files: 1), vault, changes: changes)
        let until = date.addingTimeInterval(3_600)
        let history = VaultNotices(url: historyURL)
        history.shown(item.entry, code: "dialog", at: date)
        history.record(item.id, .snoozed(until), at: date)
        history.history.flush()

        var state = ["fp": fp, "since": isoString(date.addingTimeInterval(-7_200)), "due": isoString(until)]
        VaultNotices.DialogSnooze(id: item.id, changes: changes).save(in: &state)
        saveState(vault, state)
        let snooze = try XCTUnwrap(VaultNotices.DialogSnooze(loadState(vault)))
        XCTAssertEqual(snooze.id, item.id)
        XCTAssertFalse(snooze.matches("new changes"))
        XCTAssertEqual(try XCTUnwrap(isoDate(state["due"]!)), until)
        let restarted = VaultNotices(url: historyURL)
        restarted.maintain(days: 7, started: date.addingTimeInterval(5), persistent: [snooze.id], now: date)
        XCTAssertEqual(restarted.history.loadNow().entries.only?.steps.map(\.what), [.shown, .snoozed])
        XCTAssertFalse(step(&state, fp, date, vault.cfg))
        XCTAssertTrue(step(&state, fp, until.addingTimeInterval(86_400), vault.cfg))
        XCTAssertTrue(snooze.matches(changes))
        let banner = Notices.Item(.reminder(files: 1), vault, id: snooze.id, changes: changes)
        restarted.shown(banner.entry, at: until)
        XCTAssertEqual(restarted.history.loadNow().entries.only?.steps.map(\.what), [.shown, .snoozed, .shownAgain])
        XCTAssertEqual(restarted.history.loadNow().entries.only?.id, snooze.id)

        commitByHand(vault, "Changes.md")
        let old = store.notices
        store.notices = restarted
        AppDelegate.isRunning = true
        defer { AppDelegate.isRunning = false; store.notices = old }
        runScheduledCheck(vault)
        XCTAssertEqual(restarted.history.loadNow().entries.only?.steps.last?.code, "clean")
        XCTAssertTrue(loadState(vault).isEmpty)

        // Skipped from the menu or the command line: that is how it ended.
        write(vault, "More.md")
        let skipped = Notices.Item(.reminder(files: 1), vault, changes: currentStatus(vault).changeRef)
        restarted.shown(skipped.entry, code: "dialog", at: date)
        var later = ["skipped": try XCTUnwrap(fingerprint(vault))]
        VaultNotices.DialogSnooze(id: skipped.id, changes: nil).save(in: &later)
        saveState(vault, later)
        runScheduledCheck(vault)
        XCTAssertEqual(restarted.history.loadNow().entries.first { $0.id == skipped.id }?.steps.last?.code, "skipped")
        XCTAssertNil(loadState(vault)["notice"])
    }

    @MainActor
    func test_H05_cliKeepsCompatibleStateAndWritesNoHistory() throws {
        let vault = makeVault("CLI")
        write(vault, "Changed.md")
        let marker = VaultNotices.DialogSnooze(id: UUID(), changes: "opaque")
        var state: State = [:]
        marker.save(in: &state)
        saveState(vault, state)
        let file = URL(fileURLWithPath: store.dir).appendingPathComponent("notices.jsonl")

        cliStatus([vault])
        cliSnoozeHours(vault, "1")
        XCTAssertEqual(currentStatus(vault).state, "snoozed")
        cliSnoozeTomorrow(vault)
        XCTAssertEqual(VaultNotices.DialogSnooze(loadState(vault))?.id, marker.id)
        cliSkip(vault)
        XCTAssertEqual(currentStatus(vault).state, "skipped")
        XCTAssertEqual(VaultNotices.DialogSnooze(loadState(vault))?.id, marker.id)
        cliCommit(vault, "CLI message")
        XCTAssertEqual(currentStatus(vault).state, "clean")
        XCTAssertEqual(loadState(vault), state)
        XCTAssertNil(nextDeadline(state, date, vault.cfg))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".lock"))
    }

    @MainActor
    func test_H06_daysAndLaunchMaintenance() throws {
        for invalid in ["0", "366", "-2", "true", "null", "3.5", "\"14\"", "[]"] {
            let config = try parseConfig(Data("{\"historyDays\":\(invalid),\"vaults\":[]}".utf8))
            XCTAssertEqual(config.historyDays, 7, invalid)
        }
        XCTAssertEqual(try parseConfig(Data("{\"vaults\":[]}".utf8)).historyDays, 7)
        let configStore = ConfigStore(path: box("test-config.json").path)
        for days in [1, 42, 365] {
            configStore.config.historyDays = days
            configStore.save()
            XCTAssertEqual(ConfigStore(path: configStore.path).config.historyDays, days)
        }

        let history = VaultNotices(url: historyURL)
        let stale = Notices.Item(.pushed, example).entry
        let open = Notices.Item(.pushed, example).entry
        let panel = Notices.Item(.pushed, example).entry
        let banner = Notices.Item(.reminder(files: 1), example).entry
        let snoozed = Notices.Item(.reminder(files: 1), example).entry
        let new = Notices.Item(.pushed, example).entry
        let oldDate = date.addingTimeInterval(-3_600)
        history.shown(stale, at: date.addingTimeInterval(-8 * 86_400))
        history.shown(open, at: oldDate)
        history.shown(panel, code: "panel", at: oldDate)
        history.shown(banner, at: oldDate)
        history.shown(snoozed, at: oldDate)
        history.record(snoozed.id, .snoozed(date.addingTimeInterval(10)), at: oldDate)
        history.recordUpdateNotice("99", event: .shown, at: oldDate)
        history.recordUpdateNotice("99", event: .later(until: date.addingTimeInterval(900)), at: oldDate)
        history.shown(new, at: date.addingTimeInterval(1))
        history.maintain(days: 7, started: date, now: date)
        let entries = Dictionary(uniqueKeysWithValues: history.history.loadNow().entries.map { ($0.id, $0) })
        XCTAssertNil(entries[stale.id])
        XCTAssertEqual(entries[open.id]?.steps.last?.what, .interrupted)
        XCTAssertEqual(entries[snoozed.id]?.steps.last?.what, .interrupted)
        XCTAssertEqual(entries[panel.id]?.steps.last?.what, .shown)
        XCTAssertEqual(entries[banner.id]?.steps.last?.what, .shown)
        XCTAssertEqual(entries[new.id]?.steps.last?.what, .shown)
        XCTAssertEqual(entries[NoticeHistory.id(from: "update@99")]?.steps.last?.code, "updateLater")
    }

    @MainActor
    func test_H07_fileExcludesPrivateInputs() throws {
        let marker = "OVGW_PRIVATE_MARKER"
        var vault = makeVault(marker)
        vault = configure(vault) { $0.name = "Notes"; $0.remote = marker; $0.branch = marker; $0.commitMessage = marker }
        write(vault, "\(marker).md")
        clientHook(vault, "pre-commit", "echo \(marker) >&2; exit 1")
        var error = ""
        do { _ = try commitVault(vault, marker); XCTFail("The hook must fail the commit") }
        catch let failure { error = String(describing: failure) }
        XCTAssertTrue(error.contains(marker))
        let failure = VaultFailure(ofCommit: true, plain: error, details: error, at: date)
        let history = VaultNotices(url: historyURL)
        for news in [VaultNews.commitFailed(failure, message: marker), .committed(marker, pushed: false), .reminder(files: 1)] {
            let item = Notices.Item(news, vault, changes: currentStatus(vault).changeRef)
            history.shown(item.entry, at: date)
        }
        history.history.flush()
        let jsonl = try String(contentsOf: historyURL, encoding: .utf8)
        XCTAssertFalse(jsonl.contains(marker))
        XCTAssertTrue(jsonl.contains("Notes"))
        XCTAssertEqual(history.history.loadNow().entries.count, 3)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: historyURL.path)[.posixPermissions] as? Int, 0o600)
    }

    @MainActor
    func test_H09_updateStepsAndTheOfferedVersion() throws {
        let history = VaultNotices(url: historyURL)
        history.recordUpdateNotice("99", event: .openedWhatsNew, at: date)
        XCTAssertTrue(history.history.loadNow().entries.isEmpty)
        let until = date.addingTimeInterval(3_600)
        let events: [UpdateNotice.Event] = [.shown, .later(until: until), .shown, .closed, .openedWhatsNew]
        for (offset, event) in events.enumerated() {
            history.recordUpdateNotice("99", event: event, at: date.addingTimeInterval(Double(offset)))
        }
        let entry = try XCTUnwrap(history.history.loadNow().entries.only)
        XCTAssertEqual(entry.title, "Version 99 is ready")
        XCTAssertEqual(entry.steps.map(\.what), [.shown, .snoozed, .shownAgain, .closed, .acted])
        XCTAssertEqual(entry.steps.map(\.code), ["updateShown", "updateLater", "updateShown", "updateClosed", "updateOpened"])
        XCTAssertEqual(entry.steps[1].until, until)
        XCTAssertEqual(VaultNotices.updateLive(entry, offered: "99", canOpen: true, open: {}).buttons.only?.id, "whatsNew")
        XCTAssertEqual(VaultNotices.updateLive(entry, offered: "99", canOpen: false, open: {}).buttons.only?.disabled, true)
        XCTAssertTrue(VaultNotices.updateLive(entry, offered: "100", canOpen: true, open: {}).buttons.isEmpty)
        XCTAssertTrue(VaultNotices.updateLive(entry, offered: nil, canOpen: true, open: {}).buttons.isEmpty)
    }

    @MainActor
    func test_H08_vaultRemovalKeepsHistoryAndClearHasGlobalScope() throws {
        let vault = makeVault("Notes"), other = makeVault("Journal")
        let history = VaultNotices(url: historyURL)
        let entries = [vault, other].map { Notices.Item(.pushed, $0).entry }
        for entry in entries { history.shown(entry, at: date) }
        store.selection = vault.cfg.id
        store.remove(vault.cfg.id)
        XCTAssertEqual(store.selection, other.cfg.id)
        XCTAssertEqual(Set(history.history.loadNow().entries.map(\.id)), Set(entries.map(\.id)))
        XCTAssertTrue(VaultNotices.live(entries[0], vaults: store.active, statuses: [:], failures: [:], busy: [:], items: []).actions.isEmpty)
        try history.history.clear()
        XCTAssertTrue(history.history.loadNow().entries.isEmpty)

        let menu = app.buildMenu([], supportShowing: false, feedbackShowing: false, notificationHistory: true)
        let items = [menu.item(withTitle: "Notification History"), app.moreMenu().item(withTitle: "Notification History"),
                     app.mainMenu().item(withTitle: "Window")?.submenu?.item(withTitle: "Notification History")]
        for item in items { XCTAssertEqual(item?.keyEquivalent, "y") }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
