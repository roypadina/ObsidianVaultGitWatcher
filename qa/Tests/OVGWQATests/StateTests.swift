// S: what the card, the menu and the icon say about a vault (docs/qa/test-plan.md).
import XCTest
@testable import OVGWCore

@MainActor final class StateQATests: AppCase {
    func test_S01_eachStateReadsTrueOnCardAndHeader() {
        let clean = makeVault("Clean")
        let dirty = makeVault("Dirty")
        write(dirty, "a.md"); write(dirty, "b.md")
        let ahead = makeVault("Ahead")
        commitByHand(ahead, "a.md")
        let snoozed = makeVault("Snoozed")
        write(snoozed, "a.md"); cliSnoozeHours(snoozed, "1")
        let skipped = makeVault("Skipped")
        write(skipped, "a.md"); cliSkip(skipped)
        let gone = makeVault("Gone")
        do { try FileManager.default.removeItem(at: dir(gone)) } catch { XCTFail("HARNESS: \(error)") }
        let empty = makeVault("Empty", commit: false)
        write(empty, "a.md")
        let behind = makeVault("Behind")
        otherClonePushes(behind); sh(dir(behind), "fetch", "-q")
        let diverged = makeVault("Diverged")
        otherClonePushes(diverged); sh(dir(diverged), "fetch", "-q"); commitByHand(diverged, "mine.md")
        evidence("given-vaults.txt", "clean; 2 new files; 1 unpushed commit; snoozed; skipped; folder removed; no commit; behind the remote; behind with 1 local commit")

        let commitButtons = ["Commit & Push…"]
        let expected: [(Vault, pills: [String], buttons: [String], header: String)] = [
            (clean, ["Clean"], [], "Everything is backed up"),
            (dirty, ["2 uncommitted files"], commitButtons + ["Snooze Dirty", "Skip"], "Not backed up yet"),
            (ahead, ["1 commit to push"], ["Push 1 Commit"], "Not backed up yet"),
            (snoozed, ["1 file", "Snoozed until"], commitButtons + ["Snooze Snoozed", "Skip"], "Not backed up yet"),
            (skipped, ["1 file skipped until something changes"], commitButtons, "Not backed up yet"),
            (gone, ["Folder not found"], ["Vault Settings…"], "Not backed up yet"),
            (empty, ["No commits yet"], ["Vault Settings…"], "Not backed up yet"),
            (behind, ["Clean"], [], "Everything is backed up"),
            (diverged, ["1 commit to push"], ["Push 1 Commit"], "Not backed up yet"),
        ]
        var seen: [String] = []
        for (v, pills, buttons, sentence) in expected {
            store.config.vaults = [v.cfg]
            refresh()
            let panel = renderPanel()
            guard let card = panel.cards[v.name] else { continue }
            seen.append("\(v.name): header \(panel.header) card \(card.texts) buttons \(card.buttons)")
            for pill in pills { XCTAssertTrue(card.texts.contains { $0.hasPrefix(pill) }, "\(v.name): no \(pill) in \(card.texts)") }
            XCTAssertEqual(card.texts.contains("Clean"), pills == ["Clean"], "\(v.name): \(card.texts)")
            XCTAssertEqual(card.buttons, buttons, "\(v.name)")
            XCTAssertTrue(panel.header.contains(sentence), "\(v.name): \(panel.header)")
        }
        for (pair, sentence) in [([clean, dirty], "1 of 2 not backed up"), ([clean, behind], "Everything is backed up")] {
            store.config.vaults = pair.map(\.cfg)
            refresh()
            let header = renderPanel().header
            seen.append("\(pair.map(\.name)): header \(header)")
            XCTAssertTrue(header.contains(sentence), "\(pair.map(\.name)): \(header)")
        }
        evidence("then-panel.txt", seen.joined(separator: "\n"))
    }

    func test_S02_unreadableVaultIsNotClean() {
        let v = makeVault("Alpha")
        write(v, "locked.md")
        let file = dir(v).appendingPathComponent("locked.md").path
        do { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file) } catch { XCTFail("HARNESS: \(error)") }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file) }
        let add = run(dir(v), ["add", "-A"])
        if add.status == 0 { XCTFail("HARNESS: git add read a mode 000 file") }
        evidence("given-git-add.txt", add.out)

        let card = card(v)
        let header = renderPanel().header
        let state = store.statuses[v.cfg.id]?.state ?? "?"
        evidence("then-panel.txt", "state \(state)\nheader \(header)\ncard \(card.texts)")
        XCTAssertEqual(state, "error")
        XCTAssertFalse(card.texts.contains("Clean"), "\(card.texts)")
        XCTAssertTrue(card.texts.contains { $0.contains("locked.md") }, "git's reason: \(card.texts)")
        XCTAssertFalse(header.contains("Everything is backed up"), "\(header)")

        // git also refuses an ignore list entry that names a file .gitignore already covers: an error, in words.
        var beta = makeVault("Beta")
        write(beta, ".gitignore", "local.txt\n"); write(beta, "local.txt")
        beta = configure(beta) { $0.ignore = ["local.txt"] }
        let other = currentStatus(beta)
        XCTAssertEqual(other.state, "error")
        XCTAssertTrue(other.error?.contains("ignore list") == true, other.error ?? "no error")
    }

    func test_S03_menuAndIconAgreeWithCard() {
        let alpha = makeVault("Alpha", upstream: false)
        let card = card(alpha)
        XCTAssertTrue(card.texts.contains { $0.contains("nothing is pushed") }, "\(card.texts)")
        let title = menuTitle(alpha)
        let icon = AppDelegate.iconState(store.active.map { ($0, store.statuses[$0.cfg.id] ?? Status()) })

        let beta = makeVault("Beta")
        commitByHand(beta, "a.md")
        write(beta, "b.md"); write(beta, "c.md")
        let both = self.card(beta)
        let betaTitle = menuTitle(beta)
        XCTAssertTrue(both.texts.contains("2 uncommitted files") && both.texts.contains("1 commit to push"), "\(both.texts)")
        evidence("then-says.txt", "no remote branch: card \(card.texts); menu \(title); icon \(icon)\nfiles and a commit: card \(both.texts); menu \(betaTitle)")

        XCTAssertNotEqual(title, "Alpha — Clean")
        XCTAssertNotEqual(icon, "clean")
        XCTAssertTrue(betaTitle.contains("2 files") && betaTitle.contains("1 commit"), betaTitle)

        // Snoozed and skipped still name the commit; an otherwise clean vault on a detached HEAD is not "all clean".
        cliSnoozeHours(beta, "1"); refresh()
        XCTAssertTrue(menuTitle(beta).contains("snoozed") && menuTitle(beta).contains("1 commit to push"), menuTitle(beta))
        cliSkip(beta); saveState(beta, ["skipped": loadState(beta)["skipped"] ?? ""]); refresh()
        XCTAssertTrue(menuTitle(beta).contains("Skipped") && menuTitle(beta).contains("1 commit to push"), menuTitle(beta))
        let gamma = makeVault("Gamma")
        sh(dir(gamma), "checkout", "-q", "--detach")
        refresh()
        XCTAssertEqual(menuTitle(gamma), "Gamma — Detached HEAD")
        XCTAssertEqual(AppDelegate.iconState([(gamma, store.statuses[gamma.cfg.id] ?? Status())]), "error")
    }

    func test_S04_mergeRebaseAndDetachedHeadAreNamed() {
        let merge = makeVault("Alpha"), rebase = makeVault("Beta"), detached = makeVault("Gamma")
        conflict(merge, rebase: false)
        conflict(rebase, rebase: true)
        sh(dir(detached), "checkout", "-q", "--detach")
        var said: [String: String] = [:]
        for v in [merge, rebase, detached] { said[v.name] = card(v).joined + " | menu: " + menuTitle(v) }
        evidence("then-says.txt", said.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))

        XCTAssertTrue(said["Alpha"]!.lowercased().contains("merge"), said["Alpha"]!)
        XCTAssertTrue(said["Beta"]!.lowercased().contains("rebase"), said["Beta"]!)
        XCTAssertTrue(said["Gamma"]!.lowercased().contains("detached"), said["Gamma"]!)
        XCTAssertFalse(said["Gamma"]!.contains("This branch has no remote branch"), said["Gamma"]!)
    }

    func test_G07_aFailedStateCheckNeverReadsClean() {
        let real = (try? gitExecutable()) ?? "/usr/bin/git"
        defer { foundGit = real }
        var v = makeVault("Alpha")
        /// A git that fails, with a reason, every command holding `check`.
        func fail(_ check: String) {
            write(sandbox, "failing-git", "#!/bin/sh\ncase \"$*\" in *\"\(check)\"*) echo 'fatal: QA-CHECK-FAILED' >&2; exit 128;; esac\nexec '\(real)' \"$@\"\n")
            XCTAssertNoThrow(try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: box("failing-git").path))
            foundGit = box("failing-git").path
        }
        var said: [String] = []
        func assertCheckFailed(_ check: String, file: StaticString = #filePath, line: UInt = #line) {
            fail(check)
            defer { foundGit = real }
            let card = card(v), header = renderPanel().header, title = menuTitle(v), status = store.statuses[v.cfg.id] ?? Status()
            let shown = card.texts.first { $0.hasPrefix("Couldn't check this vault. ") } ?? ""
            XCTAssertTrue(shown.contains("QA-CHECK-FAILED"), "\(check): card \(card.texts)", file: file, line: line)
            XCTAssertFalse(card.texts.contains("Clean"), "\(check): \(card.texts)", file: file, line: line)
            XCTAssertTrue(header.contains("Not backed up yet"), "\(check): \(header)", file: file, line: line)
            XCTAssertTrue(title.contains("Couldn't check this vault.") && title.contains("QA-CHECK-FAILED"), "\(check): \(title)", file: file, line: line)
            XCTAssertEqual(AppDelegate.iconState([(v, status)]), "error", check, file: file, line: line)
            said.append("\(check): \(title)")
        }
        XCTAssertEqual(currentStatus(v).state, "clean")
        ["rev-parse --show-toplevel", "rev-parse -q --verify HEAD", "read-tree", " add -A", "write-tree", "rev-parse HEAD^{tree}",
         "rev-parse -q --verify @{u}", "rev-list", "rev-parse --git-path", "symbolic-ref"].forEach { assertCheckFailed($0) }

        // A check that failed for now is not a vault that is gone: what failed before stays.
        store.failures[v.cfg.id] = VaultFailure(ofCommit: false, plain: "QA earlier push", details: "d", at: .distantPast)
        fail("rev-list")
        refresh()
        XCTAssertNotNil(store.failures[v.cfg.id])
        foundGit = real
        store.failures = [:]

        // The vault's own remote and branch are asked about their own way.
        v = configure(v) { $0.branch = "main" }
        XCTAssertEqual(currentStatus(v).state, "clean")
        ["rev-parse --abbrev-ref @{u}", "rev-parse -q --verify origin/main"].forEach { assertCheckFailed($0) }
        v = configure(v) { ($0.remote, $0.branch) = ("origin", "") }
        XCTAssertEqual(currentStatus(v).state, "clean")
        assertCheckFailed("branch --show-current")

        // With changes: a status list git can't give is not "0 files".
        write(v, "a.md")
        assertCheckFailed("status --short")

        // Git's own "no" stays an answer: no upstream to ask about, and a folder that is no repository.
        v = configure(v) { ($0.remote, $0.branch) = ("", "topic") }
        sh(dir(v), "checkout", "-q", "--detach")
        XCTAssertNotEqual(currentStatus(v).state, "error")
        XCTAssertTrue(currentStatus(v).noRemoteBranch)
        sh(dir(v), "checkout", "-q", "main")
        sh(dir(v), "config", "branch.main.merge", "refs/heads/gone")
        XCTAssertNotEqual(currentStatus(v).state, "error", "an upstream that is gone")
        XCTAssertNoThrow(try FileManager.default.removeItem(at: dir(v).appendingPathComponent(".git")))
        XCTAssertEqual(currentStatus(v).error, "Not a git repository")
        evidence("then-says.txt", said.joined(separator: "\n"))
    }
}
