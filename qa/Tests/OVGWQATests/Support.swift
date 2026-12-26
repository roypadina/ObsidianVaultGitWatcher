// The harness of the panel scenarios: throwaway vaults with local bare remotes, an app object that records what was asked
// of it, and the panel read and pressed off screen through the accessibility tree. Nothing is shown, sent or opened.
import AppKit
import SwiftUI
import XCTest
@testable import OVGWCore

/// What a button or menu item asked for. Commit, push and skip are also really done; the rest would open something.
final class Recorder: AppDelegate {
    var calls: [String] = []
    private func note(_ what: String, _ v: Vault) { calls.append("\(what) \(v.name)") }

    override func refreshDisplay() {} // the real one ends in a status item
    @MainActor override func commit(_ v: Vault) { note("commit…", v) } // the real one opens a modal dialog
    override func commit(_ v: Vault, _ msg: String) { note("commit(\(msg))", v); super.commit(v, msg) }
    override func push(_ v: Vault) { note("push", v); super.push(v) }
    override func skip(_ v: Vault) { note("skip", v); super.skip(v) }
    override func showInObsidian(_ v: Vault) { note("obsidian", v) }
    override func showFolder(_ v: Vault) { note("folder", v) }
    @MainActor override func openSettings(_ sender: Any? = nil) {
        if (sender as? NSMenuItem)?.representedObject is Vault { return super.openSettings(sender) } // goes on to vaultSettings
        calls.append("settings")
    }
    @MainActor override func vaultSettings(_ v: Vault) { note("vaultSettings", v) }
}

/// One card of a rendered panel: every text on it and its buttons.
@MainActor struct Card {
    let elements: [NSObject]
    var texts: [String] { elements.compactMap { AX.role($0) == "AXStaticText" ? AX.text($0) : nil } }
    var joined: String { texts.joined(separator: " | ") }
    /// Buttons by name, without the two round ones every card has (Open in Obsidian, the ⋯ menu).
    var buttons: [String] { allButtons.map(AX.text).filter { !$0.hasPrefix("Open ") && !$0.hasPrefix("More for ") } }
    private var allButtons: [NSObject] { elements.filter { ["AXButton", "AXMenuButton", "AXPopUpButton"].contains(AX.role($0)) } }

    func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let button = allButtons.first(where: { AX.text($0) == name }) else {
            return XCTFail("HARNESS: no button \(name), only \(allButtons.map(AX.text))", file: file, line: line)
        }
        _ = button.perform(NSSelectorFromString("accessibilityPerformPress"))
    }
}

@MainActor enum AX {
    static func string(_ o: NSObject, _ key: String) -> String {
        o.responds(to: NSSelectorFromString(key)) ? (o.value(forKey: key) as? String ?? "") : ""
    }
    static func role(_ o: NSObject) -> String { string(o, "accessibilityRole") }
    static func text(_ o: NSObject) -> String {
        for key in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] where !string(o, key).isEmpty { return string(o, key) }
        return ""
    }
    static func all(_ o: NSObject) -> [NSObject] {
        let children = o.responds(to: NSSelectorFromString("accessibilityChildren")) ? (o.value(forKey: "accessibilityChildren") as? [NSObject] ?? []) : []
        return [o] + children.flatMap(all)
    }
}

/// Run through Scripts/qa.sh only: the app's global `store` must read a config in the sandbox, git no config of this Mac.
class AppCase: QACase {
    var app: Recorder!
    var pasteboard: NSPasteboard!
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        let env = ProcessInfo.processInfo.environment
        func path(_ p: String?) -> String { (p as NSString?)?.standardizingPath ?? "" } // $TMPDIR ends in a slash
        let root = path(env["QA_SANDBOX"]) + "/"
        precondition(root != "/" && path(configPath).hasPrefix(root) && path(env["HOME"]).hasPrefix(root) && env["GIT_CONFIG_GLOBAL"] == "/dev/null", "run through Scripts/qa.sh")
        MainActor.assumeIsolated {
            store.config = AppConfig()
            (store.statuses, store.failures, store.busy, store.checkedAt) = ([:], [:], [:], nil)
            pasteboard = NSPasteboard.withUniqueName()
            copyPasteboard = pasteboard
            app = Recorder()
            NSApplication.shared.delegate = app
            NSApplication.shared.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            settle()
            windows.forEach { $0.contentView = nil }
            windows = []
            pasteboard.releaseGlobally()
        }
        super.tearDown()
    }

    // MARK: time

    @MainActor func pump(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    /// Until git is done with every vault and what it posted to the main queue has run.
    @MainActor func settle(file: StaticString = #filePath, line: UInt = #line) {
        let end = Date(timeIntervalSinceNow: 30)
        repeat { pump() } while !store.busy.isEmpty && Date() < end
        if !store.busy.isEmpty { XCTFail("HARNESS: git still busy after 30 s", file: file, line: line) }
    }

    // MARK: git

    /// git for the setup and the checks (not the app's own `git`): status and everything it printed.
    @discardableResult
    func run(_ dir: URL, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: (try? gitExecutable()) ?? "/usr/bin/git")
        p.arguments = ["-C", dir.path] + args
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// As `run`, for a setup step that must work.
    @discardableResult
    func sh(_ dir: URL, _ args: String..., file: StaticString = #filePath, line: UInt = #line) -> String {
        let r = run(dir, args)
        if r.status != 0 { XCTFail("HARNESS: git \(args.joined(separator: " ")): \(r.out)", file: file, line: line) }
        return r.out
    }

    func box(_ name: String) -> URL { sandbox.appendingPathComponent(name) }
    func dir(_ v: Vault) -> URL { URL(fileURLWithPath: v.path) }
    func remoteDir(_ v: Vault) -> URL { dir(v).deletingLastPathComponent().appendingPathComponent("remote.git") }
    func head(_ v: Vault) -> String { sh(dir(v), "rev-parse", "HEAD") }
    func subject(_ v: Vault) -> String { sh(dir(v), "log", "-1", "--format=%s") }
    func remoteSubject(_ v: Vault, _ branch: String = "main") -> String { sh(remoteDir(v), "log", "-1", "--format=%s", branch) }
    func remoteTip(_ v: Vault, _ branch: String = "main") -> String { sh(remoteDir(v), "rev-parse", branch) }
    func porcelain(_ v: Vault) -> String { sh(dir(v), "status", "--porcelain") }

    func identify(_ repo: URL) {
        for (key, value) in [("user.name", "QA"), ("user.email", "qa@example.invalid"), ("commit.gpgsign", "false")] { sh(repo, "config", key, value) }
    }

    func write(_ repo: URL, _ file: String, _ text: String = "QA\n") {
        do { try text.write(to: repo.appendingPathComponent(file), atomically: true, encoding: .utf8) } catch { XCTFail("HARNESS: write \(file): \(error)") }
    }
    func write(_ v: Vault, _ file: String, _ text: String = "QA\n") { write(dir(v), file, text) }

    /// A commit in a terminal: everything, not pushed.
    func commitByHand(_ v: Vault, _ file: String, _ text: String = "QA\n", _ message: String = "by hand") {
        write(v, file, text)
        sh(dir(v), "add", "-A")
        sh(dir(v), "commit", "-q", "-m", message)
    }

    /// An executable hook in `.git/hooks` of a vault, or `hooks` of a bare remote.
    func hook(_ hooks: URL, _ name: String, _ body: String) {
        let url = hooks.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch { XCTFail("HARNESS: hook \(name): \(error)") }
    }
    func clientHook(_ v: Vault, _ name: String, _ body: String) { hook(dir(v).appendingPathComponent(".git/hooks"), name, body) }
    func serverHook(_ v: Vault, _ name: String, _ body: String) { hook(remoteDir(v).appendingPathComponent("hooks"), name, body) }

    /// A watched vault named `name`: repository, bare remote, one commit (pushed, unless `upstream` is false), in `store`.
    @MainActor func makeVault(_ name: String, upstream: Bool = true, commit: Bool = true) -> Vault {
        let folder = box(name).appendingPathComponent(name), remote = box(name).appendingPathComponent("remote.git")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { XCTFail("HARNESS: \(error)") }
        sh(folder, "init", "-q", "-b", "main")
        sh(folder, "init", "-q", "--bare", "-b", "main", remote.path)
        identify(folder)
        sh(folder, "remote", "add", "origin", remote.path)
        if commit {
            write(folder, "Welcome.md", "welcome\n")
            sh(folder, "add", "-A")
            sh(folder, "commit", "-q", "-m", "start")
            if upstream { sh(folder, "push", "-q", "-u", "origin", "main") }
        }
        var cfg = VaultConfig(path: folder.path)
        cfg.state = box(name).appendingPathComponent("state.json").path
        store.config.vaults.append(cfg)
        return Vault(cfg, dir: store.dir)
    }

    /// Another Mac: clones the remote, commits `file` and pushes.
    func otherClonePushes(_ v: Vault, _ file: String = "Other.md") {
        let other = dir(v).deletingLastPathComponent().appendingPathComponent("other")
        sh(dir(v), "clone", "-q", remoteDir(v).path, other.path)
        identify(other)
        write(other, file, "from the other Mac\n")
        sh(other, "add", "-A")
        sh(other, "commit", "-q", "-m", "from the other Mac")
        sh(other, "push", "-q")
    }

    /// The vault with its config changed, in `store` too.
    @MainActor func configure(_ v: Vault, _ change: (inout VaultConfig) -> Void) -> Vault {
        guard let i = store.config.vaults.firstIndex(where: { $0.id == v.cfg.id }) else { XCTFail("HARNESS: not in the store"); return v }
        change(&store.config.vaults[i])
        return Vault(store.config.vaults[i], dir: store.dir)
    }

    /// A merge or a rebase of `side` stopped on a conflict in Welcome.md; main is pushed first.
    func conflict(_ v: Vault, rebase: Bool) {
        sh(dir(v), "checkout", "-q", "-b", "side")
        commitByHand(v, "Welcome.md", "side\n", "on side")
        sh(dir(v), "checkout", "-q", "main")
        commitByHand(v, "Welcome.md", "main\n", "on main")
        sh(dir(v), "push", "-q")
        if rebase { sh(dir(v), "checkout", "-q", "side") }
        let stopped = run(dir(v), rebase ? ["rebase", "main"] : ["merge", "side"])
        if stopped.status == 0 || !porcelain(v).contains("UU Welcome.md") { XCTFail("HARNESS: no conflict: \(stopped.out)") }
    }

    // MARK: the app

    /// What `show` does with a fresh read, without its status item.
    @MainActor func refresh() {
        store.statuses = Dictionary(store.vaults.map { ($0.cfg.id, currentStatus($0)) }, uniquingKeysWith: { a, _ in a })
        store.checkedAt = Date()
        store.failures = store.failures.filter { id, failure in store.statuses[id].map { !failure.isOver($0) } ?? false }
    }

    /// The panel in a window that is never shown: the header's texts and one card per watched vault.
    @MainActor func renderPanel() -> (header: [String], cards: [String: Card]) {
        let host = NSHostingView(rootView: PanelView(app: app, room: 4000).environmentObject(store))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 4000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        windows.append(window)
        host.layoutSubtreeIfNeeded()
        pump(0.2)
        let all = AX.all(host)
        var cards: [String: Card] = [:]
        for v in store.active {
            guard let group = all.first(where: { AX.role($0) == "AXGroup" && AX.string($0, "accessibilityLabel") == v.name }) else {
                XCTFail("HARNESS: no card for \(v.name)"); continue
            }
            cards[v.name] = Card(elements: AX.all(group))
        }
        let inCards = Set(cards.values.flatMap(\.elements).map(ObjectIdentifier.init))
        let header = all.filter { !inCards.contains(ObjectIdentifier($0)) && !["", "AXGroup"].contains(AX.role($0)) }.map(AX.text).filter { !$0.isEmpty }
        return (header, cards)
    }

    /// The card of one vault after a fresh read.
    @MainActor func card(_ v: Vault) -> Card {
        refresh()
        return renderPanel().cards[v.name] ?? Card(elements: [])
    }

    @MainActor func menuTitle(_ v: Vault) -> String {
        app.buildMenu(store.active.map { ($0, store.statuses[$0.cfg.id]) }, supportShowing: false, feedbackShowing: false)
            .items.map(\.title).first { $0.hasPrefix(v.name + " — ") } ?? ""
    }

    /// Picks a menu item the way the menu does: its action on its target.
    @MainActor func choose(_ menu: NSMenu, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let item = menu.items.first(where: { $0.title == title }), let action = item.action, let target = item.target as? NSObject else {
            return XCTFail("HARNESS: no menu item \(title), only \(menu.items.map(\.title))", file: file, line: line)
        }
        _ = target.perform(action, with: item)
    }
}
