// G: the git work itself: nothing lost, nothing forced, true reasons (docs/qa/test-plan.md).
import XCTest
@testable import OVGWCore

@MainActor final class GitQATests: AppCase {
    /// Commit & Push with a message, to the end.
    private func commit(_ v: Vault, _ message: String) { app.commit(v, message); settle() }
    private func failure(_ v: Vault) -> VaultFailure? { store.failures[v.cfg.id] }
    private func read(_ v: Vault, _ file: String) -> String { (try? String(contentsOf: dir(v).appendingPathComponent(file), encoding: .utf8)) ?? "" }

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

        let shown = [alpha, beta, gamma].map { v -> String in
            guard let plain = failure(v)?.plain else { XCTFail("HARNESS: \(v.name): nothing failed"); return "" }
            return plain
        }
        evidence("then-reasons.txt", zip(["nothing to commit", "a hook refused", "the server refused"], zip(shown, [alpha, beta, gamma]))
            .map { "\($0): shown \($1.0)\n  git: \(failure($1.1)?.details ?? "")" }.joined(separator: "\n"))

        knownBug("G-02", "git says it on stdout, only the command line is shown") {
            XCTAssertEqual(shown[0], "There is nothing to commit.")
        }
        knownBug("G-02", "words of the commit message are read as the error") {
            XCTAssertTrue(shown[1].contains("QA-HOOK-REASON"), shown[1])
            XCTAssertFalse(shown[1].contains("can't be reached"), shown[1])
        }
        knownBug("G-02", "a refused push shows only git's last line") {
            XCTAssertTrue(shown[2].contains("QA-SERVER-REASON") || shown[2].contains("declined"), shown[2])
        }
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
        knownBug("G-03", "stdout is read to the end before stderr, a full pipe blocks the hook") {
            XCTAssertLessThan(seconds, 5)
            XCTAssertEqual(subject(v), "QA loud")
            XCTAssertEqual(remoteSubject(v), "QA loud")
        }
    }

    func test_G04_conflictMarkersAreNeverCommittedOrPushed() {
        let results = [("Alpha", false), ("Beta", true)].map { name, rebase -> (tip: String, after: String, marked: Int32, status: String) in
            let v = makeVault(name)
            conflict(v, rebase: rebase)
            let tip = remoteTip(v)
            commit(v, "QA resolve")
            let commits = sh(dir(v), "rev-list", "--all").split(separator: "\n").map(String.init)
            let marked = run(dir(v), ["grep", "-l", "<<<<<<<"] + commits).status // 0: found, 1: none
            if marked > 1 { XCTFail("HARNESS: git grep failed") }
            return (tip, remoteTip(v), marked, porcelain(v))
        }
        evidence("then-git.txt", zip(["merge", "rebase"], results).map {
            "\($0): remote \($1.tip) -> \($1.after); markers in a commit: \($1.marked == 0); status \($1.status.isEmpty ? "clean" : $1.status)"
        }.joined(separator: "\n"))

        for (what, r) in zip(["merge", "rebase"], results) {
            knownBug("G-04", "\(what): add -A stages the conflict markers and commits them (PD-1)") {
                XCTAssertEqual(r.after, r.tip, "\(what): the remote moved")
                XCTAssertEqual(r.marked, 1, "\(what): a commit holds conflict markers")
                XCTAssertTrue(r.status.contains("UU Welcome.md"), "\(what): the conflict is gone: \(r.status)")
            }
        }
    }

    func test_G05_aMessageOfSpacesUsesTheTemplate() {
        let v = makeVault("Alpha")
        write(v, "a.md")
        let start = head(v)
        commit(v, "   ")
        let landed = head(v) != start
        evidence("then-commit.txt", "committed \(landed); last commit \(subject(v)); failure \(failure(v)?.details ?? "none")")
        knownBug("G-05", "a message of spaces is passed to git, which aborts") {
            XCTAssertTrue(landed)
            XCTAssertTrue(subject(v).hasPrefix("Vault update "), subject(v))
        }
    }
}
