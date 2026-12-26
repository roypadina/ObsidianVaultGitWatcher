// A: what a press does, when it is offered, and what is said after it (docs/qa/test-plan.md).
import PadinaDesignSystem
import XCTest
@testable import OVGWCore

@MainActor final class ActionQATests: AppCase {
    func test_A01_everyButtonDoesItsOneActionOnItsOwnVault() {
        let alpha = makeVault("Alpha"), beta = makeVault("Beta")
        let pushes = box("Beta").appendingPathComponent("pushes.log")
        for v in [alpha, beta] {
            commitByHand(v, "a.md")
            write(v, "new.md")
        }
        // One line per `git push` run, and slow enough for a second press to overlap it.
        clientHook(beta, "pre-push", "echo run >> '\(pushes.path)'\nsleep 1")
        func pushRuns() -> Int { ((try? String(contentsOf: pushes, encoding: .utf8)) ?? "").split(separator: "\n").count }
        func alphaNow() -> String {
            [head(alpha), remoteTip(alpha), porcelain(alpha), FileManager.default.contents(atPath: alpha.statePath).map { String(decoding: $0, as: UTF8.self) } ?? "no state file"].joined(separator: " / ")
        }
        let untouched = alphaNow()
        evidence("given-vaults.txt", "Alpha and Beta: 1 unpushed commit and 1 new file each\nAlpha: \(untouched)")

        var log: [String] = []
        /// Runs one press; the app was asked for exactly `calls`.
        func press(_ what: String, _ calls: [String], _ action: () -> Void) {
            app.calls = []
            action()
            settle()
            log.append("\(what) -> \(app.calls)")
            XCTAssertEqual(app.calls, calls, what)
        }

        // The card.
        var card = card(beta)
        press("card: Commit & Push…", ["commit… Beta"]) { card.press("Commit & Push…") }
        press("card: Open in Obsidian", ["obsidian Beta"]) { card.press("Open Beta in Obsidian") }
        press("card: Skip", ["skip Beta"]) { card.press("Skip") }
        XCTAssertEqual(loadState(beta)["skipped"], fingerprint(beta))
        card = self.card(beta)
        press("card: Push 1 Commit, twice", ["push Beta", "push Beta"]) { card.press("Push 1 Commit"); card.press("Push 1 Commit") }
        XCTAssertEqual(pushRuns(), 1, "two quick presses, one git push")
        XCTAssertEqual(remoteTip(beta), head(beta))

        // The card after a failure, on a branch with no remote branch.
        commitByHand(beta, "more.md")
        sh(dir(beta), "checkout", "-q", "-b", "topic")
        refresh()
        store.failures[beta.cfg.id] = VaultFailure(ofCommit: false, plain: "QA plain", details: "QA details of Beta")
        card = renderPanel().cards["Beta"] ?? Card(elements: [])
        press("card: Copy Details", []) { card.press("Copy Details") }
        XCTAssertEqual(pasteboard.string(forType: .string), "QA details of Beta")
        press("card: Vault Settings…", ["vaultSettings Beta"]) { card.press("Vault Settings…") }
        press("card: Push Again", ["push Beta"]) { card.press("Push Again") }

        // The ⋯ menu and the snooze menu.
        sh(dir(beta), "checkout", "-q", "main")
        commitByHand(beta, "m1.md")
        write(beta, "m2.md")
        refresh()
        let menu = app.vaultMenu(beta, store.statuses[beta.cfg.id] ?? Status())
        press("menu: Commit & push…", ["commit… Beta"]) { choose(menu, "Commit & push…") }
        press("menu: Open vault folder", ["folder Beta"]) { choose(menu, "Open vault folder") }
        press("menu: Open in Obsidian", ["obsidian Beta"]) { choose(menu, "Open in Obsidian") }
        press("menu: Vault Settings…", ["vaultSettings Beta"]) { choose(menu, "Vault Settings…") }
        press("menu: Push 2 commits", ["push Beta"]) { choose(menu, "Push 2 commits") }
        XCTAssertEqual(remoteTip(beta), head(beta))
        press("menu: Skip these changes", ["skip Beta"]) { choose(menu, "Skip these changes") }
        XCTAssertEqual(loadState(beta)["skipped"], fingerprint(beta))

        let snooze = menu.items.first { $0.title == "Snooze…" }?.submenu ?? NSMenu()
        XCTAssertEqual(snooze.items.map(\.title), ["1 hour", "3 hours", "Custom…", untilLabel(beta.cfg)])
        for (title, due) in [("1 hour", { Date().addingTimeInterval(3600) }), ("3 hours", { Date().addingTimeInterval(3 * 3600) }),
                             (untilLabel(beta.cfg), { nextDaily(Date(), beta.cfg) })] {
            saveState(beta, [:])
            press("snooze: \(title)", []) { choose(snooze, title) }
            let got = loadState(beta)["due"].flatMap(isoDate) ?? .distantPast
            XCTAssertEqual(got.timeIntervalSince1970, due().timeIntervalSince1970, accuracy: 60, title)
        }

        // The notice's buttons.
        var closed = 0
        func notice(_ news: VaultNews) -> PDNotice { Notices.notice(Notices.Item(news, beta)) { closed += 1 } }
        commitByHand(beta, "n1.md")
        let pushFailed = notice(.pushFailed(VaultFailure(ofCommit: false, plain: "QA plain", details: "QA push details"), justCommitted: false))
        XCTAssertEqual([pushFailed.primary?.title ?? ""] + pushFailed.actions.map(\.title), ["Push Again", "Copy Details", "Vault Settings…"])
        press("notice: Push Again", ["push Beta"]) { pushFailed.primary?.run?() }
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(remoteTip(beta), head(beta))
        press("notice: Copy Details", []) { pushFailed.actions.first?.run?() }
        XCTAssertEqual(pasteboard.string(forType: .string), "QA push details")
        press("notice: Vault Settings…", ["vaultSettings Beta"]) { pushFailed.actions.last?.run?() }

        write(beta, "n2.md")
        let commitFailed = notice(.commitFailed(VaultFailure(ofCommit: true, plain: "QA plain", details: "QA commit details"), message: "QA same message"))
        XCTAssertEqual(commitFailed.primary?.title, "Commit Again")
        press("notice: Commit Again", ["commit(QA same message) Beta"]) { commitFailed.primary?.run?() }
        XCTAssertEqual(subject(beta), "QA same message")
        XCTAssertEqual(remoteSubject(beta), "QA same message")
        press("notice: Copy Details", []) { commitFailed.actions.first?.run?() }
        XCTAssertEqual(pasteboard.string(forType: .string), "QA commit details")
        press("notice: Vault Settings…", ["vaultSettings Beta"]) { commitFailed.actions.last?.run?() }

        XCTAssertEqual(alphaNow(), untouched, "Alpha was never asked for anything")
        evidence("then-presses.txt", log.joined(separator: "\n") + "\ngit push runs after two presses: 1 expected\nAlpha after: \(alphaNow())")
    }

    func test_A02_menuOffersOnlyWhatTheCardOffers() {
        let busy = makeVault("Alpha"), skipped = makeVault("Beta")
        commitByHand(busy, "a.md")
        write(busy, "b.md")
        write(skipped, "a.md"); cliSkip(skipped)
        refresh()
        store.busy[busy.cfg.id] = "Pushing…"
        defer { store.busy = [:] }
        let cards = renderPanel().cards
        XCTAssertEqual(cards["Alpha"]?.buttons, [])
        let shown = cards["Alpha"]?.elements.map(AX.text) ?? []
        XCTAssertTrue(shown.contains("Pushing…"), "\(shown)")
        XCTAssertEqual(cards["Beta"]?.buttons, ["Commit & Push…"])
        func offered(_ v: Vault) -> [String] {
            app.vaultMenu(v, store.statuses[v.cfg.id] ?? Status()).items.filter { $0.isEnabled && !$0.isSeparatorItem }.map(\.title)
        }
        let whileBusy = offered(busy), afterSkip = offered(skipped)
        for menu in [whileBusy, afterSkip] {
            XCTAssertTrue(["Open vault folder", "Open in Obsidian", "Vault Settings…"].allSatisfy(menu.contains), "\(menu)")
        }
        evidence("then-offered.txt", "while pushing: card \(cards["Alpha"]?.buttons ?? []); menu \(whileBusy)\nskipped: card \(cards["Beta"]?.buttons ?? []); menu \(afterSkip)")

        knownBug("A-02", "the menu offers commit, push, snooze and skip while git is busy") {
            XCTAssertEqual(whileBusy.filter { title in ["Commit", "Push", "Snooze", "Skip"].contains { title.hasPrefix($0) } }, [])
        }
        knownBug("A-02", "the menu offers snooze and skip on a skipped vault") {
            XCTAssertEqual(afterSkip.filter { $0.hasPrefix("Snooze") || $0.hasPrefix("Skip") }, [])
        }
    }

    func test_A03_failureStaysExactlyAsLongAsItsProblem() {
        var log: [String] = []
        /// The failure just noted, and the card after a fresh read.
        func after(_ what: String, _ v: Vault, _ change: () -> Void) -> (plain: String, card: Card, kept: Bool) {
            let plain = store.failures[v.cfg.id]?.plain ?? ""
            if plain.isEmpty { XCTFail("HARNESS: \(what): nothing failed") }
            change()
            let card = card(v)
            let kept = store.failures[v.cfg.id] != nil
            log.append("\(what): failure \(plain)\n  kept \(kept); card \(card.texts) buttons \(card.buttons)")
            return (plain, card, kept)
        }

        // (a) a push to a remote branch that does not exist yet, refused.
        let alpha = configure(makeVault("Alpha")) { ($0.remote, $0.branch) = ("origin", "topic") }
        serverHook(alpha, "pre-receive", "exit 1")
        commitByHand(alpha, "a.md")
        app.push(alpha); settle()
        let a = after("refused push to a new branch", alpha) {}

        // (b) a refused commit, then the files committed in a terminal.
        let beta = makeVault("Beta")
        clientHook(beta, "pre-commit", "exit 1")
        write(beta, "a.md")
        app.commit(beta, "QA refused"); settle()
        let b = after("committed in a terminal", beta) {
            clientHook(beta, "pre-commit", "exit 0")
            commitByHand(beta, "a.md")
        }

        // (c) a refused commit, a retry that works, then a new edit.
        let gamma = makeVault("Gamma")
        let refuse = box("Gamma").appendingPathComponent("refuse")
        write(box("Gamma"), "refuse")
        clientHook(gamma, "pre-commit", "if [ -f '\(refuse.path)' ]; then rm '\(refuse.path)'; exit 1; fi")
        write(gamma, "a.md")
        app.commit(gamma, "QA retried"); settle()
        let c = after("retried, then a new edit", gamma) {
            app.commit(gamma, "QA retried"); settle()
            XCTAssertEqual(remoteSubject(gamma), "QA retried")
            write(gamma, "b.md")
        }

        // (d) a failed push, then the folder is gone.
        let delta = makeVault("Delta")
        serverHook(delta, "pre-receive", "exit 1")
        commitByHand(delta, "a.md")
        app.push(delta); settle()
        let d = after("folder removed", delta) {
            do { try FileManager.default.removeItem(at: dir(delta)) } catch { XCTFail("HARNESS: \(error)") }
        }
        evidence("then-cards.txt", log.joined(separator: "\n"))

        knownBug("A-03", "an unknown unpushed count drops the push failure") {
            XCTAssertTrue(a.kept && a.card.texts.contains(a.plain), "\(a.card.texts)")
        }
        knownBug("A-03", "a commit failure stays while commits are unpushed") {
            XCTAssertFalse(b.kept || b.card.texts.contains(b.plain), "\(b.card.texts)")
        }
        knownBug("A-03", "a commit failure stays after a commit that worked") {
            XCTAssertFalse(c.kept || c.card.texts.contains(c.plain), "\(c.card.texts)")
        }
        knownBug("A-03", "the old push failure hides that the folder is gone") {
            XCTAssertTrue(d.card.texts.contains("Folder not found"), "\(d.card.texts)")
            XCTAssertTrue(d.card.buttons.contains("Vault Settings…") && !d.card.buttons.contains("Push Again"), "\(d.card.buttons)")
        }
    }
}
