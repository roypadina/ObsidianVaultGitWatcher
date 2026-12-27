// G-06: the ignore list as pathspecs: the same files as ever, also when .gitignore names them too (docs/qa/test-plan.md).
import XCTest
@testable import OVGWCore

@MainActor final class IgnoreQATests: AppCase {
    private static let tracked = ["a/f", "a/deep/f", "b.md", "gone.md", ".stversions/kept.md", ".obsidian/app.json", "ex/t.md"]
    private static let untracked = ["a/new", "a/b/f", "a/bc", "a/b/x/c", "a/bX/c", "ab/f", "a[1]/f", "a1/f", "[ab].md", "a.md", "x y/f", "é/f", "né/é/f",
                                    ".obsidian/workspace.json", ".obsidian/workspace-mobile.json", ".stversions/old", ".stfolder/marker",
                                    "d/x/f", "t", "trail/f", "tmp/f", "d/tmp/f", "ex/new.md", "keep.txt"]

    private func repository(_ at: URL) {
        XCTAssertNoThrow(try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true))
        sh(at, "init", "-q", "-b", "main")
        identify(at)
    }
    private func put(_ root: URL, _ file: String, _ text: String = "QA\n") {
        let folder = root.appendingPathComponent(file).deletingLastPathComponent()
        XCTAssertNoThrow(try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true))
        write(root, file, text)
    }
    private func nested(_ root: URL, _ path: String, _ file: String = "in.md") {
        let sub = root.appendingPathComponent(path)
        if !FileManager.default.fileExists(atPath: sub.appendingPathComponent(".git").path) { repository(sub) }
        put(sub, file)
        sh(sub, "add", "-A"); sh(sub, "commit", "-q", "-m", file)
    }
    /// Changed, deleted and new files; submodules that moved on (`link`, `deep/link`), one removed from disk (`oldsub`); repositories nobody added.
    private func template() -> URL {
        let root = box("template")
        repository(root)
        Self.tracked.forEach { put(root, $0) }
        ["link", "deep/link", "oldsub"].forEach { nested(root, $0) }
        sh(root, "add", "-A"); sh(root, "commit", "-q", "-m", "start")
        ["link", "deep/link"].forEach { nested(root, $0, "in2.md") }
        XCTAssertNoThrow(try FileManager.default.removeItem(at: root.appendingPathComponent("oldsub")))
        for file in Self.tracked where file != "gone.md" { put(root, file, "changed\n") }
        XCTAssertNoThrow(try FileManager.default.removeItem(at: root.appendingPathComponent("gone.md")))
        Self.untracked.forEach { put(root, $0) }
        ["nest", "only/repo"].forEach { nested(root, $0) }
        return root
    }
    private func copy(_ from: URL, _ name: String) -> URL {
        let to = box(name)
        try? FileManager.default.removeItem(at: to)
        XCTAssertNoThrow(try FileManager.default.copyItem(at: from, to: to))
        return to
    }

    private enum Args { case old, new }
    /// What `git add` stages (all, then tracked only) and what status lists (the same two), by the old or today's arguments.
    private func lists(_ root: URL, _ entries: [String], _ args: Args) -> [[String]] {
        var cfg = VaultConfig(path: root.path)
        cfg.ignore = entries
        let before = ["--", "."] + entries.map { ":(exclude,glob)\($0)" }
        var staged: [[String]] = [], status: [[String]] = []
        let index = root.appendingPathComponent(".git/index"), saved = FileManager.default.contents(atPath: index.path) ?? Data()
        for (stage, flag, untracked) in [(StageMode.all, "-A", [String]()), (.tracked, "-u", ["-uno"])] {
            cfg.stage = stage
            let v = Vault(cfg, dir: store.dir)
            let add = run(root, args == .old ? ["add", flag] + before : addArgs(v))
            staged.append(add.status == 0 ? sh(root, "-c", "core.quotePath=false", "diff", "--cached", "--name-only", "--no-renames").split(separator: "\n").map(String.init)
                          : ["add failed: \(add.out.split(separator: "\n").first ?? "")"])
            XCTAssertNoThrow(try saved.write(to: index))
            status.append(args == .old ? run(root, ["-c", "core.quotePath=false", "--no-optional-locks", "status", "--short"] + untracked + before).out.split(separator: "\n").map(String.init)
                          : statusLines(v))
        }
        return staged + status
    }

    // Three methods for one scenario, so that the workers share the git runs.
    func test_G06_anIgnoreEntryInGitignoreTooExcludesExactlyTheSame() {
        let defaults = VaultConfig(path: "").ignore
        compare("defaults", [
            (defaults, [".stfolder", ".stversions"]), (defaults, [".obsidian/"]), (defaults, []), (defaults, [".obsidian/workspace.json"]),
            ([".obsidian/workspace*.json"], [".obsidian"]), ([".obsidian/"], [".obsidian/workspace.json"]), (["missing", "gone/"], ["missing", "gone"]), (["a/missing/"], ["a"]),
        ])
        // A Syncthing vault, whole: the change is seen and saved, what is ignored stays out.
        let v = makeVault("Alpha")
        put(dir(v), ".gitignore", ".stfolder\n.stversions\n"); put(dir(v), ".stfolder/marker"); put(dir(v), "note.md")
        XCTAssertEqual(currentStatus(v).state, "pending")
        app.commit(v, "QA syncthing"); settle()
        XCTAssertEqual(remoteSubject(v), "QA syncthing")
        XCTAssertEqual(sh(dir(v), "ls-files").split(separator: "\n").map(String.init), [".gitignore", "Welcome.md", "note.md"])
        XCTAssertEqual(currentStatus(v).state, "clean")
    }

    func test_G06_wildcardsAndOddNamesExcludeExactlyTheSame() {
        compare("wildcards", [
            (["*.md"], ["a.md"]), (["**"], ["a"]), (["**/tmp"], ["tmp"]), (["a/**"], ["a/b"]), (["a**"], []), (["a/b**"], []), (["a/b**/c"], []),
            (["a[1]", "[ab].md"], ["a\\[1\\]", "\\[ab\\].md"]), (["x y", "é", "né/é"], ["x y", "é", "né/"]),
        ])
    }

    func test_G06_foldersAndRepositoriesExcludeExactlyTheSame() {
        compare("folders", [
            (["trail/", "t/"], ["trail", "t"]), (["d/x", "./a//b/"], ["d/x", "a/b"]), ([".obsidian"], [".obsidian/"]), (["ex"], ["ex/new.md"]),
            (["nest", "only"], ["nest", "only"]), (["nest/"], ["nest/"]), (["link/", "deep/link/"], []), (["oldsub/"], []), ([".st*", "li*/"], [".stfolder"]),
        ])
        // The one accepted difference. A folder entry with a parent, naming a submodule whose folder was deleted: the old literal
        // entry left its removal out, today's arguments stage it. git matches "x/" to a submodule only literally, and that literal
        // start is what breaks `git add` when a parent is in .gitignore; the disk can't tell a removed submodule from a removed file.
        let root = box("removed-submodule")
        repository(root)
        nested(root, "deep/sub")
        sh(root, "add", "-A"); sh(root, "commit", "-q", "-m", "start")
        XCTAssertNoThrow(try FileManager.default.removeItem(at: root.appendingPathComponent("deep/sub")))
        let old = lists(root, ["deep/sub/"], .old), new = lists(root, ["deep/sub/"], .new)
        XCTAssertEqual(old, [[], [], [], []], "old: the removal is left out")
        XCTAssertEqual(new, [["deep/sub"], ["deep/sub"], ["D deep/sub"], ["D deep/sub"]], "new: the removal is staged")
        evidence("then-accepted-difference.txt", "deep/sub/ after the submodule folder was deleted: old \(old), new \(new)")
    }

    private func compare(_ group: String, _ cases: [(entries: [String], gitignore: [String])]) {
        let template = template(), plain = copy(template, "plain")
        var table = ["| ignore list | .gitignore | old, add -A | new, add -A | old, add -u | new, add -u |", "|---|---|---|---|---|---|"]
        for (entries, gitignore) in cases {
            let name = "\(entries) with \(gitignore)"
            var old = lists(plain, entries, .old)
            XCTAssertEqual(lists(plain, entries, .new), old, "\(name), no .gitignore line")
            var new = old
            if !gitignore.isEmpty {
                let with = copy(template, "with"), reference = copy(template, "reference")
                put(with, ".gitignore", gitignore.map { $0 + "\n" }.joined())
                // the reference never had what .gitignore hides
                put(reference, ".gitignore", gitignore.map { $0 + "\n" }.joined())
                let hidden = sh(reference, "-c", "core.quotePath=false", "ls-files", "-o", "-i", "--exclude-standard", "--directory")
                for path in hidden.split(separator: "\n") { try? FileManager.default.removeItem(at: reference.appendingPathComponent(String(path))) }
                XCTAssertNoThrow(try FileManager.default.removeItem(at: reference.appendingPathComponent(".gitignore")))
                old = lists(reference, entries, .old)
                new = lists(with, entries, .new).map { $0.filter { $0 != ".gitignore" && $0 != "?? .gitignore" } }
                XCTAssertEqual(new, old, name)
            }
            func cell(_ list: [String]) -> String { list.joined(separator: ", ").replacingOccurrences(of: "|", with: "\\|") }
            table.append("| \(entries.joined(separator: " ")) | \(gitignore.joined(separator: " ")) | \(cell(old[0])) | \(cell(new[0])) | \(cell(old[1])) | \(cell(new[1])) |")
        }
        evidence("then-cases-\(group).md", table.joined(separator: "\n") + "\n")
    }
}
