// G: the git work itself: nothing lost, nothing forced, true reasons (docs/qa/test-plan.md).
import XCTest
@testable import OVGWCore

@MainActor final class GitQATests: AppCase {
    /// Commit & Push with a message, to the end.
    private func commit(_ v: Vault, _ message: String) { app.commit(v, message); settle() }
    private func failure(_ v: Vault) -> VaultFailure? { store.failures[v.cfg.id] }
    private func read(_ v: Vault, _ file: String) -> String { (try? String(contentsOf: dir(v).appendingPathComponent(file), encoding: .utf8)) ?? "" }
    private let rebaseRefused = "A rebase is in progress, so nothing was committed. Finish or abort it in a terminal (git rebase --continue or --abort), then commit again."
    private func conflictRefused(_ file: String, _ open: String = "it") -> String {
        "Merge conflict in \(file). Open \(open), keep the text you want, remove the <<<<<<< and >>>>>>> lines, then commit again."
    }
    /// Everything a refused commit must leave alone: index, HEAD, remote tip and the files' bytes.
    private func untouched(_ v: Vault, _ files: [String], branch: String = "main") -> [String] {
        [sh(dir(v), "ls-files", "-s"), head(v), remoteTip(v, branch)]
            + files.map { FileManager.default.contents(atPath: dir(v).appendingPathComponent($0).path)?.base64EncodedString() ?? "no file" }
    }
    private func bytes(_ v: Vault, _ file: String, _ data: Data) { XCTAssertNoThrow(try data.write(to: dir(v).appendingPathComponent(file))) }
    /// `side` and main each change the vault, main is pushed, then `git merge side` stops on a conflict.
    private func mergeSides(_ v: Vault, side: () -> Void, main: () -> Void) {
        sh(dir(v), "checkout", "-q", "-b", "side")
        side(); sh(dir(v), "add", "-A"); sh(dir(v), "commit", "-q", "-m", "on side")
        sh(dir(v), "checkout", "-q", "main")
        main(); sh(dir(v), "add", "-A"); sh(dir(v), "commit", "-q", "-m", "on main")
        sh(dir(v), "push", "-q")
        if run(dir(v), ["merge", "side"]).status == 0 { XCTFail("HARNESS: no conflict") }
    }
    /// The commit landed as the merge commit and reached the remote.
    private func assertMergeFinished(_ v: Vault, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(failure(v)?.details, file: file, line: line)
        XCTAssertEqual(sh(dir(v), "rev-list", "--parents", "-n", "1", "HEAD").split(separator: " ").count, 3, "a merge commit", file: file, line: line)
        XCTAssertNotEqual(run(dir(v), ["rev-parse", "-q", "--verify", "MERGE_HEAD"]).status, 0, "the merge is over", file: file, line: line)
        XCTAssertEqual(remoteTip(v), head(v), file: file, line: line)
    }

    func test_G04b_aResolvedMergeCommitsAndFinishes() {
        let v = makeVault("Alpha")
        conflict(v, rebase: false)
        write(v, "Welcome.md", "both\n") // resolved in the editor, not `git add`ed
        commit(v, "QA resolved")
        assertMergeFinished(v)
        XCTAssertEqual(sh(dir(v), "show", "HEAD:Welcome.md"), "both")
        evidence("then-git.txt", sh(dir(v), "log", "--oneline", "--graph", "-5"))
    }

    func test_G04c_aBinaryConflictCommitsAsBefore() {
        let v = makeVault("Alpha")
        bytes(v, "pic.bin", Data([0, 1, 2])); sh(dir(v), "add", "-A"); sh(dir(v), "commit", "-q", "-m", "a picture")
        mergeSides(v, side: { bytes(v, "pic.bin", Data([0, 3, 4])) }, main: { bytes(v, "pic.bin", Data([0, 5, 6])) })
        XCTAssertTrue(porcelain(v).contains("UU pic.bin"), porcelain(v))
        commit(v, "QA binary")
        assertMergeFinished(v)
        XCTAssertEqual(FileManager.default.contents(atPath: dir(v).appendingPathComponent("pic.bin").path), Data([0, 5, 6]), "this Mac's version")
        evidence("then-git.txt", sh(dir(v), "log", "--oneline", "--graph", "-5"))
    }

    func test_G04d_aChangedAndDeletedConflictKeepsTheFile() {
        let v = makeVault("Alpha")
        mergeSides(v, side: { sh(dir(v), "rm", "-q", "Welcome.md") }, main: { write(v, "Welcome.md", "changed here\n") })
        XCTAssertTrue(porcelain(v).contains("UD Welcome.md"), porcelain(v))
        commit(v, "QA keep")
        assertMergeFinished(v)
        XCTAssertEqual(sh(dir(v), "show", "HEAD:Welcome.md"), "changed here")
        evidence("then-git.txt", sh(dir(v), "log", "--oneline", "--graph", "-5"))
    }

    func test_G04e_cherryPickAndRevertConflictsAreRefused() {
        let file = "timed out.md" // a name that reads like a network error
        var said: [String] = []
        for (name, state) in [("Alpha", RepoState.cherryPick), ("Beta", RepoState.revert)] {
            let v = makeVault(name)
            commitByHand(v, file, "one\n")
            if state == .cherryPick {
                sh(dir(v), "checkout", "-q", "-b", "side")
                commitByHand(v, file, "side\n")
                sh(dir(v), "checkout", "-q", "main")
                commitByHand(v, file, "main\n")
            } else {
                commitByHand(v, file, "two\n")
                commitByHand(v, file, "three\n")
            }
            sh(dir(v), "push", "-q")
            if run(dir(v), state == .cherryPick ? ["cherry-pick", "side"] : ["revert", "--no-edit", "HEAD~1"]).status == 0 { XCTFail("HARNESS: \(name): no conflict") }
            XCTAssertEqual(currentStatus(v).operation, state)
            let before = untouched(v, [file])
            commit(v, "QA \(name)")
            XCTAssertEqual(failure(v)?.plain, conflictRefused(file), name)
            XCTAssertEqual(untouched(v, [file]), before, name)
            said.append("\(name): \(failure(v)?.plain ?? "committed")")
        }
        evidence("then-refused.txt", said.joined(separator: "\n"))
    }

    func test_G04f_aLinkedWorktreeVaultIsGuardedToo() {
        let main = makeVault("Alpha")
        let folder = box("Alpha").appendingPathComponent("linked")
        sh(dir(main), "worktree", "add", "-q", "-b", "wt", folder.path)
        sh(folder, "push", "-q", "-u", "origin", "wt")
        var cfg = VaultConfig(path: folder.path)
        cfg.state = box("Alpha").appendingPathComponent("linked-state.json").path
        store.config.vaults = [cfg]
        let v = Vault(cfg, dir: store.dir)
        sh(folder, "checkout", "-q", "-b", "side")
        commitByHand(v, "Welcome.md", "side\n")
        sh(folder, "checkout", "-q", "wt")
        commitByHand(v, "Welcome.md", "wt\n")
        sh(folder, "push", "-q")
        var said: [String] = []
        for (args, state, refused) in [(["merge", "side"], RepoState.merge, conflictRefused("Welcome.md")), (["rebase", "side"], .rebase, rebaseRefused)] {
            if run(folder, args).status == 0 { XCTFail("HARNESS: \(args): no conflict") }
            XCTAssertEqual(currentStatus(v).operation, state)
            let before = untouched(v, ["Welcome.md"], branch: "wt")
            commit(v, "QA refused")
            XCTAssertEqual(failure(v)?.plain, refused)
            XCTAssertEqual(untouched(v, ["Welcome.md"], branch: "wt"), before)
            said.append("\(args): \(failure(v)?.plain ?? "committed")")
            sh(folder, args[0], "--abort")
        }
        write(v, "note.md")
        commit(v, "QA in the worktree")
        XCTAssertEqual(subject(v), "QA in the worktree")
        XCTAssertEqual(remoteSubject(v, "wt"), "QA in the worktree")
        XCTAssertNil(currentStatus(v).operation)
        evidence("then-refused.txt", said.joined(separator: "\n"))
    }

    func test_G04g_aFailingCheckRefusesAndSaysWhy() {
        let v = makeVault("Alpha")
        write(v, "a.md")
        let real = (try? gitExecutable()) ?? "/usr/bin/git"
        let fake = box("failing-git")
        defer { foundGit = real }
        var said: [String] = []
        for check in ["ls-files -u", "rev-parse --git-path"] {
            write(sandbox, "failing-git", "#!/bin/sh\ncase \"$*\" in *\"\(check)\"*) echo 'fatal: QA-CHECK-FAILED' >&2; exit 128;; esac\nexec '\(real)' \"$@\"\n")
            XCTAssertNoThrow(try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path))
            foundGit = fake.path
            let before = untouched(v, ["a.md"])
            commit(v, "QA unchecked")
            XCTAssertTrue(failure(v)?.plain.contains("QA-CHECK-FAILED") == true, "\(check): \(failure(v)?.plain ?? "committed")")
            XCTAssertEqual(untouched(v, ["a.md"]), before, check)
            said.append("\(check): \(failure(v)?.plain ?? "committed")")
        }
        evidence("then-refused.txt", said.joined(separator: "\n"))
    }

    func test_G04h_onlyUnresolvedMarkersBlockACommit() {
        let v = makeVault("Alpha")
        let howto = "How a conflict looks:\n<<<<<<< HEAD\nmine\n>>>>>>> side\n"
        write(v, "howto.md", howto)
        commit(v, "QA howto")
        XCTAssertEqual(remoteSubject(v), "QA howto", "a note about conflicts is just a note")

        write(v, "second.md", "start\n"); sh(dir(v), "add", "-A"); sh(dir(v), "commit", "-q", "-m", "second")
        mergeSides(v, side: { write(v, "Welcome.md", "side\n"); write(v, "second.md", "side\n") },
                   main: { write(v, "Welcome.md", "main\n"); write(v, "second.md", "main\n") })
        write(v, "howto.md", howto + "more\n")
        let before = untouched(v, ["Welcome.md", "second.md", "howto.md"])
        commit(v, "QA both")
        XCTAssertEqual(failure(v)?.plain, conflictRefused("Welcome.md and 1 more", "each one"))
        XCTAssertEqual(untouched(v, ["Welcome.md", "second.md", "howto.md"]), before)

        // A detached HEAD is named, not blocked.
        let loose = makeVault("Beta")
        sh(dir(loose), "checkout", "-q", "--detach")
        write(loose, "a.md")
        commit(loose, "QA detached")
        XCTAssertEqual(subject(loose), "QA detached")
        evidence("then-git.txt", "refused: \(failure(v)?.plain ?? "committed")\ndetached: \(subject(loose))")
    }

    func test_G01_commitAndPushLoseNothingAndNeverForce() {
        var v = makeVault("Alpha")
        let refuse = box("Alpha").appendingPathComponent("refuse")
        write(box("Alpha"), "refuse")
        clientHook(v, "pre-commit", "if [ -f '\(refuse.path)' ]; then rm '\(refuse.path)'; echo QA-REFUSED >&2; exit 1; fi")
        write(v, "note.md", "mine\n")
        let start = head(v)
        commit(v, "QA first")
        XCTAssertEqual(head(v), start, "a refused commit commits nothing")
        XCTAssertEqual(read(v, "note.md"), "mine\n")
        XCTAssertTrue(porcelain(v).contains("note.md"), porcelain(v))
        XCTAssertEqual(failure(v)?.ofCommit, true)
        let refused = "refused: status \(porcelain(v)); \(failure(v)?.details ?? "no failure")"

        commit(v, "QA first")
        XCTAssertEqual(subject(v), "QA first")
        XCTAssertEqual(remoteSubject(v), "QA first")

        otherClonePushes(v)
        let theirs = remoteTip(v)
        write(v, "second.md", "also mine\n")
        commit(v, "QA third")
        XCTAssertTrue(failure(v)?.plain.contains("Pull them first") == true, failure(v)?.plain ?? "no failure")
        XCTAssertEqual(remoteTip(v), theirs, "the other Mac's commit stays")
        XCTAssertEqual(subject(v), "QA third", "the local commit is kept")
        XCTAssertEqual(read(v, "second.md"), "also mine\n")

        var pushed = [pushArgs(v)]
        v = configure(v) { ($0.remote, $0.branch) = ("origin", "main") }
        pushed.append(pushArgs(v))
        app.push(v); settle()
        XCTAssertEqual(remoteTip(v), theirs, "nor with the vault's own remote and branch")
        for args in pushed {
            XCTAssertFalse(args.contains { $0 == "-f" || $0.hasPrefix("--force") || $0.hasPrefix("+") }, "\(args)")
        }
        evidence("then-git.txt", "\(refused)\nremote tip \(remoteTip(v)) (other Mac \(theirs)); local \(subject(v))\npush args \(pushed)\n\(failure(v)?.details ?? "")")
    }

    func test_G02_theReasonShownIsGitsReason() {
        let alpha = makeVault("Alpha")
        commit(alpha, "QA nothing")

        let beta = makeVault("Beta")
        clientHook(beta, "pre-commit", "echo QA-HOOK-REASON >&2\nexit 1")
        write(beta, "a.md")
        commit(beta, "notes: timed out")

        let gamma = makeVault("Gamma")
        serverHook(gamma, "pre-receive", "echo QA-SERVER-REASON >&2\nexit 1")
        commitByHand(gamma, "a.md")
        app.push(gamma); settle()

        let delta = makeVault("Delta")
        clientHook(delta, "pre-push", "echo 'QA-PUSH-HOOK connection timed out' >&2\nexit 1")
        commitByHand(delta, "a.md")
        app.push(delta); settle()

        let epsilon = makeVault("Epsilon")
        write(epsilon, "locked.md")
        let locked = dir(epsilon).appendingPathComponent("locked.md").path
        XCTAssertNoThrow(try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked) }
        commit(epsilon, "QA locked")

        let zeta = makeVault("Zeta")
        clientHook(zeta, "pre-commit", "echo 'QA-SLOW the check timed out' >&2\nexit 1")
        write(zeta, "a.md")
        commit(zeta, "QA slow")

        let all = [alpha, beta, gamma, delta, epsilon, zeta]
        let shown = all.map { v -> String in
            guard let plain = failure(v)?.plain else { XCTFail("HARNESS: \(v.name): nothing failed"); return "" }
            return plain
        }
        evidence("then-reasons.txt", zip(["nothing to commit", "a hook refused", "the server refused", "a pre-push hook refused", "a locked file", "a hook that timed out"], zip(shown, all))
            .map { "\($0): shown \($1.0)\n  git: \(failure($1.1)?.details ?? "")" }.joined(separator: "\n"))

        XCTAssertEqual(shown[0], "There is nothing to commit.")
        XCTAssertTrue(shown[1].contains("QA-HOOK-REASON"), shown[1])
        XCTAssertFalse(shown[1].contains("can't be reached"), shown[1])
        XCTAssertEqual(shown[2], "The remote refused the push: QA-SERVER-REASON.")
        XCTAssertEqual(shown[3], "QA-PUSH-HOOK connection timed out")
        XCTAssertTrue(shown[4].contains("locked.md") && shown[4].lowercased().contains("permission denied"), shown[4])
        XCTAssertFalse(shown[4].contains("sign-in"), shown[4])
        XCTAssertTrue(shown[5].contains("QA-SLOW"), shown[5])
    }

    func test_G03_aLoudHookDoesNotHangTheCommit() {
        let v = makeVault("Alpha")
        // 200,000 bytes on stderr, given up after 10 s if nobody reads them. It gives up with exit 0: after a killed hook git writes
        // its own error into the same full pipe and hangs for ever. git is spawned from a GCD thread, so SIGALRM arrives blocked.
        clientHook(v, "pre-commit", "exec perl -MPOSIX -e 'sigaction(SIGALRM, POSIX::SigAction->new(sub { POSIX::_exit(0) })); sigprocmask(SIG_UNBLOCK, POSIX::SigSet->new(SIGALRM)); alarm 10; print STDERR \"x\"x200000'")
        write(v, "a.md")
        let start = Date()
        commit(v, "QA loud")
        let seconds = Date().timeIntervalSince(start)
        evidence("then-commit.txt", String(format: "%.1f s; last commit %@; remote %@; failure %@", seconds, subject(v), remoteSubject(v), String((failure(v)?.plain ?? "none").prefix(200))))
        XCTAssertLessThan(seconds, 5)
        XCTAssertEqual(subject(v), "QA loud")
        XCTAssertEqual(remoteSubject(v), "QA loud")

        // A job the hook leaves running keeps git's stderr open: nothing may wait for it.
        let background = makeVault("Beta")
        clientHook(background, "pre-commit", "sleep 8 &")
        write(background, "a.md")
        let again = Date()
        commit(background, "QA background")
        XCTAssertLessThan(Date().timeIntervalSince(again), 5, "waited for the hook's background job")
        XCTAssertEqual(remoteSubject(background), "QA background")
    }

    func test_G04_conflictMarkersAreNeverCommittedOrPushed() {
        let results = [("Alpha", false), ("Beta", true)].map { name, rebase -> (tip: String, after: String, marked: Int32, status: String) in
            let v = makeVault(name)
            conflict(v, rebase: rebase)
            let tip = remoteTip(v)
            let before = untouched(v, ["Welcome.md"])
            commit(v, "QA resolve")
            XCTAssertEqual(untouched(v, ["Welcome.md"]), before, name)
            XCTAssertEqual(failure(v)?.plain, rebase ? rebaseRefused : conflictRefused("Welcome.md"), name)
            XCTAssertFalse(commitAndPush(v, ""), "\(name): the reminder's Commit refuses too")
            XCTAssertEqual(untouched(v, ["Welcome.md"]), before, name)
            let commits = sh(dir(v), "rev-list", "--all").split(separator: "\n").map(String.init)
            let marked = run(dir(v), ["grep", "-l", "<<<<<<<"] + commits).status // 0: found, 1: none
            if marked > 1 { XCTFail("HARNESS: git grep failed") }
            return (tip, remoteTip(v), marked, porcelain(v))
        }
        evidence("then-git.txt", zip(["merge", "rebase"], results).map {
            "\($0): remote \($1.tip) -> \($1.after); markers in a commit: \($1.marked == 0); status \($1.status.isEmpty ? "clean" : $1.status)"
        }.joined(separator: "\n"))

        for (what, r) in zip(["merge", "rebase"], results) {
            XCTAssertEqual(r.after, r.tip, "\(what): the remote moved")
            XCTAssertEqual(r.marked, 1, "\(what): a commit holds conflict markers")
            XCTAssertTrue(r.status.contains("UU Welcome.md"), "\(what): the conflict is gone: \(r.status)")
        }
    }

    func test_G05_aMessageOfSpacesUsesTheTemplate() {
        let v = makeVault("Alpha")
        write(v, "a.md")
        let start = head(v)
        commit(v, "   ")
        let landed = head(v) != start
        evidence("then-commit.txt", "committed \(landed); last commit \(subject(v)); failure \(failure(v)?.details ?? "none")")
        XCTAssertTrue(landed)
        XCTAssertTrue(subject(v).hasPrefix("Vault update "), subject(v))
    }
}
