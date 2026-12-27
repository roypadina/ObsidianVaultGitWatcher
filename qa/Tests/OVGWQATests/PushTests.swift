// G-08, G-09: a push that stops moving is stopped, and nothing is pushed while git is in the middle of something (docs/qa/test-plan.md).
import XCTest
@testable import OVGWCore

@MainActor final class PushQATests: AppCase {
    private let stalled = "The push made no progress for 2 seconds, so it was stopped. Your commits are safe on this Mac. Check the network, then push again."

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated { pushStallLimit = 2 }
    }
    override func tearDown() {
        MainActor.assumeIsolated { pushStallLimit = 300 }
        super.tearDown()
    }

    private func push(_ v: Vault) { app.push(v); settle() }
    private func failure(_ v: Vault) -> VaultFailure? { store.failures[v.cfg.id] }
    private func refused(_ operation: String, _ command: String) -> String {
        "\(operation) is in progress, so nothing was pushed. Finish it or abort it in a terminal (git \(command)), then push again."
    }
    private var rebaseRefused: String { refused("A rebase", "rebase --continue or --abort") }

    private func locks(_ v: Vault) -> [String] {
        [dir(v).appendingPathComponent(".git"), remoteDir(v)].flatMap { root in
            (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".lock") } // git leaves its incoming-* quarantine after any signal; gc prunes it
        }
    }
    private func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }
    private func pid(_ file: URL) -> pid_t { pid_t((try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0 }

    /// A server that takes the objects and then never answers. It writes down its own processes and the signal that ends it.
    private func silentServer(_ v: Vault) -> (hook: URL, sleep: URL, term: URL) {
        let marks = (box("\(v.name)-hook.pid"), box("\(v.name)-sleep.pid"), box("\(v.name)-term"))
        serverHook(v, "pre-receive", "echo $$ > '\(marks.0.path)'\ntrap \"echo TERM > '\(marks.2.path)'; exit 1\" TERM\nsleep 60 &\necho $! > '\(marks.1.path)'\nwait")
        return marks
    }

    func test_G08_aStuckPushIsStoppedAndLeavesNothingBehind() {
        let v = makeVault("Alpha")
        commitByHand(v, "note.md")
        let tip = remoteTip(v), mine = head(v)
        let marks = silentServer(v)
        let start = Date()
        push(v)
        let seconds = Date().timeIntervalSince(start)
        XCTAssertLessThan(seconds, 20)
        XCTAssertEqual(failure(v)?.plain, stalled)
        XCTAssertEqual(remoteTip(v), tip)
        XCTAssertEqual(head(v), mine)
        XCTAssertEqual(currentStatus(v).unpushed, 1)
        XCTAssertEqual(locks(v), [])
        XCTAssertNotEqual(pid(marks.hook), 0, "HARNESS: the hook did not run")
        XCTAssertFalse(alive(pid(marks.hook)), "the server hook still runs")
        XCTAssertFalse(alive(pid(marks.sleep)), "a process the push started still runs")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marks.term.path), "asked to stop, not only killed")
        let card = card(v)
        XCTAssertTrue(card.buttons.contains("Push 1 Commit"), "\(card.buttons)")
        let notice = Notices.notice(Notices.Item(.pushFailed(failure(v)!, justCommitted: false), v), close: {})
        XCTAssertEqual(notice.primary?.title, "Push Again")
        evidence("then-stopped.txt", String(format: "%.1f s\n", seconds) + (failure(v)?.details ?? "no failure"))

        try? FileManager.default.removeItem(at: remoteDir(v).appendingPathComponent("hooks/pre-receive"))
        push(v)
        XCTAssertNil(failure(v)?.details)
        XCTAssertEqual(remoteTip(v), mine)
    }

    func test_G08b_commitAndPushKeepsTheCommitWhenThePushSticks() {
        let v = makeVault("Alpha")
        let tip = remoteTip(v)
        _ = silentServer(v)
        write(v, "note.md")
        app.commit(v, "QA stuck"); settle()
        XCTAssertEqual(subject(v), "QA stuck")
        XCTAssertEqual(remoteTip(v), tip)
        XCTAssertEqual(porcelain(v), "")
        XCTAssertEqual(failure(v)?.plain, stalled)
        XCTAssertEqual(failure(v)?.ofCommit, false)
        XCTAssertEqual(locks(v), [])
    }

    func test_G08c_aSlowUploadThatKeepsMovingIsNotCutOff() throws {
        let v = makeVault("Alpha")
        var random = SystemRandomNumberGenerator()
        try Data((0..<4_000_000).map { _ in UInt8.random(in: 0...255, using: &random) }).write(to: dir(v).appendingPathComponent("big.bin"))
        sh(dir(v), "add", "-A"); sh(dir(v), "commit", "-q", "-m", "big")
        // 64 KB every 0.1 s on the way to the server: about 6 s, three times the limit.
        let slow = box("slow-receive-pack")
        try "#!/bin/sh\nperl -e 'while (sysread(STDIN, $b, 65536)) { syswrite(STDOUT, $b); select(undef, undef, undef, 0.1) }' | git receive-pack \"$@\"\n".write(to: slow, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
        sh(dir(v), "config", "remote.origin.receivepack", slow.path)
        let start = Date()
        push(v)
        let seconds = Date().timeIntervalSince(start)
        XCTAssertNil(failure(v)?.details)
        XCTAssertEqual(remoteTip(v), head(v))
        XCTAssertGreaterThan(seconds, 2 * pushStallLimit, "HARNESS: the upload was not slow")
        evidence("then-slow.txt", String(format: "%.1f s with a limit of %.0f s", seconds, pushStallLimit))
    }

    func test_G08d_aServerThatKeepsTalkingIsNotCutOff() {
        let v = makeVault("Alpha")
        commitByHand(v, "note.md")
        serverHook(v, "pre-receive", "for i in 1 2 3 4; do echo checking $i >&2; sleep 1; done")
        push(v)
        XCTAssertNil(failure(v)?.details)
        XCTAssertEqual(remoteTip(v), head(v))
    }

    func test_G08e_progressLinesAreNotTheReason() {
        let v = makeVault("Alpha")
        commitByHand(v, "Welcome.md", String(repeating: "a long line of the note\n", count: 2000))
        sh(dir(v), "push", "-q")
        commitByHand(v, "Welcome.md", String(repeating: "a long line of the note\n", count: 2000) + "one more\n")
        serverHook(v, "pre-receive", "echo QA-SERVER-REASON >&2; exit 1")
        push(v)
        XCTAssertEqual(failure(v)?.plain, "The remote refused the push: QA-SERVER-REASON.")
        XCTAssertFalse(failure(v)?.details.contains("Writing objects") ?? true, failure(v)?.details ?? "")
    }

    /// An unpushed commit, then `operation` stopped half-way. The vault pushes to origin/main by name, which git accepts from
    /// the middle of a rebase too: only the app's own check can stop it.
    private func halfway(_ name: String, _ operation: [String]) -> Vault {
        let v = configure(makeVault(name)) { $0.remote = "origin"; $0.branch = "main" }
        sh(dir(v), "checkout", "-q", "-b", "side")
        commitByHand(v, "Welcome.md", "side\n", "on side")
        sh(dir(v), "checkout", "-q", "main")
        commitByHand(v, "Welcome.md", "one\n", "first")
        commitByHand(v, "Welcome.md", "two\n", "second")
        if run(dir(v), operation).status == 0 { XCTFail("HARNESS: \(operation): no conflict") }
        return v
    }

    private func kept(_ v: Vault) -> [String] { [sh(dir(v), "ls-files", "-s"), head(v), remoteTip(v), (try? String(contentsOf: dir(v).appendingPathComponent("Welcome.md"), encoding: .utf8)) ?? ""] }

    func test_G09_nothingIsPushedInTheMiddleOfAnOperation() {
        let cases: [(name: String, operation: [String], words: String, abort: String)] = [
            ("Alpha", ["merge", "side"], refused("A merge", "merge --abort"), "merge"),
            ("Beta", ["rebase", "side"], rebaseRefused, "rebase"),
            ("Gamma", ["cherry-pick", "side"], refused("A cherry-pick", "cherry-pick --abort"), "cherry-pick"),
            ("Delta", ["revert", "--no-edit", "HEAD~1"], refused("A revert", "revert --abort"), "revert"),
        ]
        var said: [String] = []
        for c in cases {
            let v = halfway(c.name, c.operation)
            let before = kept(v)
            // the card's button, the menu item, the notice's Push Again
            let card = card(v)
            if let button = card.buttons.first(where: { $0.hasPrefix("Push ") }) { card.press(button); settle() } else { XCTFail("\(c.name): no push button: \(card.buttons)") }
            XCTAssertEqual(failure(v)?.plain, c.words, "card \(c.name)")
            store.failures = [:]
            refresh()
            let menu = app.vaultMenu(v, store.statuses[v.cfg.id]!)
            choose(menu, menu.items.map(\.title).first { $0.hasPrefix("Push ") } ?? "Push"); settle()
            XCTAssertEqual(failure(v)?.plain, c.words, "menu \(c.name)")
            let notice = Notices.notice(Notices.Item(.pushFailed(VaultFailure(ofCommit: false, plain: "", details: ""), justCommitted: false), v), close: {})
            store.failures = [:]
            notice.primary?.run?(); settle()
            XCTAssertEqual(failure(v)?.plain, c.words, "notice \(c.name)")
            XCTAssertEqual(kept(v), before, c.name)
            XCTAssertEqual(locks(v), [], c.name)
            said.append(failure(v)?.plain ?? "pushed")

            sh(dir(v), c.abort, "--abort")
            refresh()
            XCTAssertNil(failure(v)?.details, "\(c.name): the refusal is over with the operation")
            push(v)
            XCTAssertNil(failure(v)?.details, c.name)
            XCTAssertEqual(remoteTip(v), head(v), "\(c.name): a plain push works as before")
        }
        evidence("then-refused.txt", said.joined(separator: "\n"))
    }

    /// Commit & Push that finishes one pick of a longer cherry-pick: the commit lands, the rest is still waiting, so no push.
    func test_G09b_aCherryPickStillRunningAfterACommitIsNotPushed() {
        let v = makeVault("Alpha")
        sh(dir(v), "checkout", "-q", "-b", "side")
        commitByHand(v, "Welcome.md", "side one\n", "side one")
        commitByHand(v, "Other.md", "side two\n", "side two")
        sh(dir(v), "checkout", "-q", "main")
        commitByHand(v, "Welcome.md", "main\n", "on main")
        sh(dir(v), "push", "-q")
        let tip = remoteTip(v)
        if run(dir(v), ["cherry-pick", "side~1", "side"]).status == 0 { XCTFail("HARNESS: no conflict") }
        write(v, "Welcome.md", "resolved\n")
        app.commit(v, "QA picked"); settle()
        XCTAssertEqual(subject(v), "QA picked")
        XCTAssertEqual(remoteTip(v), tip)
        XCTAssertEqual(failure(v)?.plain, refused("A cherry-pick", "cherry-pick --abort"))
    }

    func test_G09c_aFailingCheckRefusesThePush() {
        let v = makeVault("Alpha")
        commitByHand(v, "note.md")
        let tip = remoteTip(v), real = try? gitExecutable()
        let broken = box("broken-git")
        try? "#!/bin/sh\ncase \"$*\" in *--git-path*) echo 'fatal: QA-CHECK-BROKE' >&2; exit 128;; esac\nexec '\(real ?? "/usr/bin/git")' \"$@\"\n".write(to: broken, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: broken.path)
        foundGit = broken.path
        push(v)
        foundGit = real
        XCTAssertEqual(remoteTip(v), tip)
        XCTAssertTrue(failure(v)?.plain.contains("QA-CHECK-BROKE") ?? false, failure(v)?.plain ?? "pushed")
    }
}
