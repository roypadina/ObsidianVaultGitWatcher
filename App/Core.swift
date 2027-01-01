// Core scheduling/git logic, originally ported 1:1 from an earlier Python prototype.
// Rules (defaults; each vault can change them in Settings): remind only after the vault
// has been quiet (unchanged) for 1 hour; after a reminder, remind again at the next
// 10:00 (missed while asleep -> on wake); Snooze: 1 hour / custom hours / until the
// next 10:00; Skip: ignore exactly this set of changes until something changes again.
import Foundation

// MARK: - watched vaults (config entries resolved to absolute paths, see Config.swift)

struct Vault {
    let path: String // absolute
    let statePath: String // absolute
    var cfg: VaultConfig
    var name: String { cfg.displayName }
    var title: String { "Obsidian Vault Git Watcher - \(name)" }

    init(_ cfg: VaultConfig, dir: String) {
        self.cfg = cfg
        path = expand(cfg.path)
        let state = expand(cfg.state.isEmpty ? defaultStateName(cfg.path, taken: []) : cfg.state)
        statePath = state.hasPrefix("/") ? state : dir + "/" + state
    }

    init(path: String, statePath: String, cfg: VaultConfig? = nil) {
        self.path = path
        self.statePath = statePath
        self.cfg = cfg ?? VaultConfig(path: path)
    }

    /// An FSEvents path inside this vault and not under one of its ignored paths.
    func isRelevant(_ eventPath: String, realPath: String) -> Bool {
        guard eventPath.hasPrefix(realPath + "/") else { return false }
        var prefix = ""
        for part in eventPath.dropFirst(realPath.count + 1).split(separator: "/") {
            prefix += (prefix.isEmpty ? "" : "/") + part
            if cfg.ignore.contains(where: { fnmatch($0, prefix, FNM_PATHNAME) == 0 }) { return false }
        }
        return true
    }
}

/// Timestamped line to stderr, which the menu bar app points at its log file.
func logLine(_ msg: String) {
    FileHandle.standardError.write(Data("\(isoString(Date())) \(msg)\n".utf8))
}

private var currentLogPath = ""

/// Send stderr (logLine, git errors) to `file`; called on launch and when the setting changes.
func redirectLog(_ file: String) {
    let p = expand(file)
    guard p != currentLogPath else { return }
    try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let fd = open(p, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard fd >= 0 else { logLine("Can't open log file \(p)"); return }
    dup2(fd, STDERR_FILENO)
    close(fd)
    currentLogPath = p
}

enum GitError: Error, CustomStringConvertible {
    case failed(String)
    var description: String { switch self { case .failed(let m): return m } }
}

var foundGit: String? // not private: a test puts a failing git here

/// Real git: Homebrew (Apple Silicon, then Intel) before /usr/bin/git. That one is only a shim
/// until the Xcode command line tools exist (running it would pop the install prompt), so it
/// counts only if `xcode-select -p` succeeds. Not found: a clear error, never the prompt.
func gitExecutable() throws -> String {
    if let foundGit { return foundGit }
    let fm = FileManager.default
    var found = ["/opt/homebrew/bin/git", "/usr/local/bin/git"].first { fm.isExecutableFile(atPath: $0) }
    if found == nil, fm.isExecutableFile(atPath: "/usr/bin/git") {
        let x = Process()
        x.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        x.arguments = ["-p"]
        x.standardOutput = FileHandle.nullDevice; x.standardError = FileHandle.nullDevice
        if (try? x.run()) != nil { x.waitUntilExit(); if x.terminationStatus == 0 { found = "/usr/bin/git" } }
    }
    guard let found else {
        throw GitError.failed("git not found. Install it with Homebrew (brew install git) or the Xcode command line tools (xcode-select --install).")
    }
    foundGit = found
    return found
}

/// `stallLimit`: for a command that may hang on the network (with `--progress`): it is stopped once it has printed nothing for that long.
@discardableResult
func git(_ v: Vault, _ args: [String], extraEnv: [String: String]? = nil, stallLimit: TimeInterval? = nil) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: try gitExecutable())
    p.arguments = ["-C", v.path] + args
    if let extraEnv {
        var e = ProcessInfo.processInfo.environment
        for (k, v) in extraEnv { e[k] = v }
        p.environment = e
    }
    // stderr goes to a file: a pipe read only afterwards fills up and blocks a loud hook, and one that a hook's
    // background job (or ssh's connection sharing) keeps open never ends.
    let errPath = NSTemporaryDirectory() + "ovgw-stderr-" + UUID().uuidString
    FileManager.default.createFile(atPath: errPath, contents: nil, attributes: [.posixPermissions: 0o600])
    defer { try? FileManager.default.removeItem(atPath: errPath) }
    let errFile = try FileHandle(forWritingTo: URL(fileURLWithPath: errPath))
    defer { try? errFile.close() }
    let outPipe = Pipe()
    // a watched command's output all goes to the file that is watched
    p.standardError = errFile
    if stallLimit == nil { p.standardOutput = outPipe } else { p.standardOutput = errFile }
    let ended = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in ended.signal() }
    try p.run()
    var out = "", stalled = false
    if let stallLimit {
        stalled = !waitWhilePrinting(p, ended, errPath, stallLimit)
    } else {
        out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "" // before wait: a full pipe would block git
    }
    p.waitUntilExit()
    if stalled || p.terminationStatus != 0 {
        var err = String(decoding: FileManager.default.contents(atPath: errPath) ?? Data(), as: UTF8.self)
        if let stallLimit {
            err = withoutProgress(err)
            if stalled {
                let time = stallLimit >= 120 ? "\(Int(stallLimit / 60)) minutes" : "\(Int(stallLimit)) seconds"
                throw GitError.failed("\(stallWords) for \(time), so it was stopped. Your commits are safe on this Mac. Check the network, then push again.\n\(err)")
            }
        }
        var shown = args
        if let i = shown.firstIndex(of: "-m"), i + 1 < shown.count { shown[i + 1] = "…" } // the user's words must not be read as git's
        // git says some failures on stdout ("nothing to commit"); stderr last, its last line is the usual reason
        let said = [out, err].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        throw GitError.failed("git \(shown.joined(separator: " ")): \(said)")
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
}

let stallWords = "The push made no progress"

/// Waits for `p`. False: `output` did not grow for `limit` seconds (time asleep not counted), so `p` and all it started was stopped.
private func waitWhilePrinting(_ p: Process, _ ended: DispatchSemaphore, _ output: String, _ limit: TimeInterval) -> Bool {
    var size = 0, moved = ProcessInfo.processInfo.systemUptime
    while ended.wait(timeout: .now() + 0.2) == .timedOut {
        let now = (try? FileManager.default.attributesOfItem(atPath: output)[.size] as? Int) ?? size
        if now != size {
            (size, moved) = (now, ProcessInfo.processInfo.systemUptime)
        } else if ProcessInfo.processInfo.systemUptime - moved > limit {
            // Process starts git in its own process group: ssh, hooks and pack-objects go with it. Ask first: git then removes
            // its lock files and the server its half-received objects.
            let group = -p.processIdentifier
            kill(group, SIGTERM)
            for _ in 0..<50 where kill(group, 0) == 0 { usleep(100_000) }
            kill(group, SIGKILL)
            return false
        }
    }
    return true
}

/// git's output without the meters `--progress` draws: they are not its reason.
func withoutProgress(_ text: String) -> String {
    let meter = #"^(remote: )?((Enumerating|Counting|Compressing|Writing|Receiving|Unpacking|Checking) objects:|Resolving deltas:|Delta compression using|Total [0-9])"#
    return text.split(separator: "\n").compactMap { line -> String? in
        let last = line.split(separator: "\r").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return last.isEmpty || last.range(of: meter, options: .regularExpression) != nil ? nil : last
    }.joined(separator: "\n")
}

/// git's words when there is no upstream to name.
private let noUpstream = ["no upstream configured", "does not point to a branch", "no such branch", "ambiguous argument '@{u}'", "not stored as a remote-tracking branch"]

/// For a question git may answer "no": nil when it does (`-q`: without a word; or because there is no upstream to name).
/// Any other failure is thrown: a check that failed is not an answer.
func gitAsk(_ v: Vault, _ args: [String]) throws -> String? {
    do { return try git(v, args) } catch GitError.failed(let message) {
        let head = "git \(args.joined(separator: " ")): "
        let silent = message.hasPrefix(head) && message.dropFirst(head.count).split(separator: "\n").allSatisfy { $0.hasPrefix("warning:") }
        if silent || noUpstream.contains(where: message.contains) { return nil }
        throw GitError.failed(message)
    }
}

/// `-- . :(exclude)...`: the whole vault minus its ignored paths.
func pathspec(_ v: Vault) -> [String] {
    ["--", "."] + v.cfg.ignore.flatMap { excludePatterns($0, in: v.path) }.map { ":(exclude,glob)\($0)" }
}

/// One ignore entry as globs that exclude what `:(exclude,glob)entry` excludes, none starting literally. git refuses the whole
/// add ("paths are ignored") when the literal start of any pathspec, excludes too, is or holds a path that .gitignore hides.
func excludePatterns(_ entry: String, in vault: String) -> [String] {
    func text<S: Sequence<Unicode.Scalar>>(_ s: S) -> String { String(String.UnicodeScalarView(s)) }
    let parts = entry.unicodeScalars.split(separator: "/").map { text($0) }.filter { $0 != "." }
    guard !parts.isEmpty else { return [entry] }
    let name = parts.joined(separator: "/"), folder = entry.hasSuffix("/") || entry.hasSuffix("/.")
    let chars = Array(name.unicodeScalars), special: Set<Unicode.Scalar> = ["*", "?", "[", "\\"]
    var exact = text(chars.flatMap { special.contains($0) ? ["\\", $0] : [$0] })
    if !exact.hasPrefix("\\") { exact = "\\" + exact }
    var out = folder ? [exact + "/**"] : [exact, exact + "/**"] // the path itself, and everything in it
    let wild = chars.firstIndex(where: special.contains)
    if folder {
        // git matches "x/" against a submodule or nested repository "x" only through the literal string
        let files = FileManager.default
        if files.fileExists(atPath: vault + "/" + name + "/.git") {
            out.append(exact)
        } else if wild == nil, (try? files.attributesOfItem(atPath: vault + "/" + parts[0])) == nil {
            out.append(name + "/") // nothing by that name is here, so the literal form can't upset git: a removed submodule
        }
    }
    guard let wild else { return out }
    let slash = folder ? "/" : ""
    let afterStars = chars[wild...].firstIndex { $0 != "*" } ?? chars.count
    let rest = chars[afterStars...]
    if wild > 0, afterStars - wild >= 2, chars[wild - 1] != "/", rest.isEmpty || rest.first == "/" {
        // git matches what follows a literal start on its own, so this "**" crosses folders; after "\" it would not
        let start = "\\" + text(chars[..<wild])
        let tails = rest.isEmpty ? ["*", "*/**"] : ["", "*/", "*/**/"].map { $0 + text(rest.dropFirst()) }
        out += tails.map { start + $0 + slash }
    } else {
        out.append((special.contains(chars[0]) ? "" : "\\") + name + slash) // the entry as a glob
    }
    return out
}

/// How the vault's changes are staged: everything (`git add -A`) or tracked files only.
func addArgs(_ v: Vault) -> [String] {
    ["add", v.cfg.stage == .tracked ? "-u" : "-A"] + pathspec(v)
}

/// Tree hash the commit action would commit right now; nil if nothing to commit (or on
/// any git error — this is a long-running daemon now, a transient git hiccup should
/// skip a cycle, not take the whole app down).
func fingerprint(_ v: Vault) -> String? { try? pendingTree(v) }

/// The same, with git's error: a vault git can't read is not a clean one.
func pendingTree(_ v: Vault) throws -> String? { try pendingChanges(v)?.tree }

func pendingChanges(_ v: Vault) throws -> (tree: String, base: String)? {
    let tmpDir = NSTemporaryDirectory() + UUID().uuidString
    try? FileManager.default.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: tmpDir) }
    let extraEnv = ["GIT_INDEX_FILE": tmpDir + "/index"]
    try git(v, ["read-tree", "HEAD"], extraEnv: extraEnv)
    try git(v, addArgs(v), extraEnv: extraEnv)
    let tree = try git(v, ["write-tree"], extraEnv: extraEnv)
    let head = try git(v, ["rev-parse", "HEAD^{tree}"])
    return tree == head ? nil : (tree, head)
}

func statusLines(_ v: Vault) -> [String] { (try? changedLines(v)) ?? [] }

func changedLines(_ v: Vault) throws -> [String] {
    // --no-optional-locks: never hold index.lock against a commit running on another queue
    // quotePath=false: non-ASCII names (Hebrew) display as they are, not as octal escapes
    let args = ["-c", "core.quotePath=false", "--no-optional-locks", "status", "--short"] + (v.cfg.stage == .tracked ? ["-uno"] : []) + pathspec(v)
    return try git(v, args).split(separator: "\n").map(String.init)
}

/// The next reminder time (default 10:00) after `now`, on one of the vault's reminder days.
func nextDaily(_ now: Date, _ cfg: VaultConfig = VaultConfig(path: "")) -> Date {
    let cal = Calendar.current
    let (h, m) = parseTime(cfg.reminderTime) ?? (10, 0)
    let today = cal.startOfDay(for: now)
    for offset in 0...7 {
        guard let day = cal.date(byAdding: .day, value: offset, to: today),
              let t = cal.date(bySettingHour: h, minute: m, second: 0, of: day) else { continue }
        if t > now && cfg.reminderDays.contains(cal.component(.weekday, from: t)) { return t }
    }
    return now.addingTimeInterval(86400) // unreachable: config validation requires a reminder day
}

// MARK: - state.json (plain string dict, same shape the original Python prototype wrote:
// fp/since/due/skipped). Dates are naive local "yyyy-MM-ddTHH:mm:ss", matching
// Python's datetime.isoformat() closely enough that the existing state.json (with or
// without a fractional-seconds suffix, which we don't need at this granularity) still
// parses on the very first run of the merged app.
typealias State = [String: String]

private let isoFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone.current
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return f
}()

func isoString(_ d: Date) -> String { isoFormatter.string(from: d) }

func isoDate(_ s: String) -> Date? {
    isoFormatter.date(from: String(s.split(separator: ".", maxSplits: 1)[0]))
}

func loadState(_ v: Vault) -> State {
    guard let data = FileManager.default.contents(atPath: v.statePath),
          let obj = try? JSONSerialization.jsonObject(with: data) as? State else { return [:] }
    return obj
}

func saveState(_ v: Vault, _ s: State) {
    let dir = (v.statePath as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    if let data = try? JSONSerialization.data(withJSONObject: s) {
        try? data.write(to: URL(fileURLWithPath: v.statePath))
    }
}

/// Update state `s` for the current fingerprint; return true if a reminder is due.
@discardableResult
func step(_ s: inout State, _ fp: String?, _ now: Date, _ cfg: VaultConfig = VaultConfig(path: "")) -> Bool {
    guard let fp else { s.removeAll(); return false }
    if fp != s["fp"] {
        if s["fp"] == nil || s["fp"] == s["skipped"] {
            s.removeValue(forKey: "due") // fresh set of changes: first reminder after the quiet hour
        }
        s["fp"] = fp
        s["since"] = isoString(now)
    }
    if fp == s["skipped"] { return false }
    guard let since = s["since"].flatMap(isoDate) else { return false }
    if now.timeIntervalSince(since) < cfg.quietSeconds { return false }
    if let due = s["due"].flatMap(isoDate), now < due { return false }
    // not one of the vault's reminder days: wait for the next reminder time instead
    guard cfg.reminderDays.contains(Calendar.current.component(.weekday, from: now)) else {
        s["due"] = isoString(nextDaily(now, cfg))
        return false
    }
    return true
}

/// Make sure `s` has fp/since for the current fingerprint (menu actions can fire
/// before the timer's next step() tick has ever recorded one).
func ensureTracking(_ s: inout State, _ fp: String?, _ now: Date) {
    guard let fp else { return }
    if fp != s["fp"] {
        s["fp"] = fp
        s["since"] = isoString(now)
    }
}

/// When step() will next fire for the current fingerprint: the quiet hour has elapsed
/// AND (if set) "due" has passed -- the LATER of the two. step() stays the single source
/// of truth; the timer only re-runs it. (The earlier of the two was already in the past
/// once a reminder had been dismissed or snoozed, so the timer re-armed in the past and
/// re-checked in a tight loop until "due".)
func nextDeadline(_ s: State, _ now: Date, _ cfg: VaultConfig = VaultConfig(path: "")) -> Date? {
    guard let fp = s["fp"], fp != s["skipped"] else { return nil }
    guard let since = s["since"].flatMap(isoDate) else { return nil }
    let quietEnds = since.addingTimeInterval(cfg.quietSeconds)
    guard let due = s["due"].flatMap(isoDate) else { return quietEnds }
    return max(quietEnds, due)
}

// MARK: - unfinished git operations

/// A repository state the user has to sort out: shown on the card and in the menu.
enum RepoState: String {
    case merge = "Merge in progress", rebase = "Rebase in progress", cherryPick = "Cherry-pick in progress", revert = "Revert in progress", detached = "Detached HEAD"

    var todo: String {
        switch self {
        case .merge, .cherryPick, .revert: return "Resolve any conflicts and commit, or abort it in a terminal."
        case .rebase: return "Finish or abort it in a terminal (git rebase --continue or --abort)."
        case .detached: return "Commits made now are on no branch. Switch back to your branch in a terminal (git switch <branch>)."
        }
    }

    /// Why nothing is pushed in the middle of it; nil: it does not stop a push.
    var pushRefusal: String? {
        let what: String, command: String
        switch self {
        case .merge: (what, command) = ("A merge", "merge --abort")
        case .rebase: (what, command) = ("A rebase", "rebase --continue or --abort")
        case .cherryPick: (what, command) = ("A cherry-pick", "cherry-pick --abort")
        case .revert: (what, command) = ("A revert", "revert --abort")
        case .detached: return nil
        }
        return "\(what) is in progress\(nothingPushed) Finish it or abort it in a terminal (git \(command)), then push again."
    }
}

let nothingPushed = ", so nothing was pushed."

/// The merge, rebase, cherry-pick or revert left unfinished, if any. A rebase first: it can leave the other marks while it runs.
func unfinishedOperation(_ v: Vault) throws -> RepoState? {
    let marks: [(file: String, state: RepoState)] = [("rebase-merge", .rebase), ("rebase-apply", .rebase), ("MERGE_HEAD", .merge), ("CHERRY_PICK_HEAD", .cherryPick), ("REVERT_HEAD", .revert), ("sequencer/todo", .cherryPick)]
    // relative to the vault, or absolute (a linked worktree, where .git is a file)
    let paths = try git(v, ["rev-parse"] + marks.flatMap { ["--git-path", $0.file] }).split(separator: "\n").map(String.init)
    for (path, mark) in zip(paths.map { $0.hasPrefix("/") ? $0 : v.path + "/" + $0 }, marks) where FileManager.default.fileExists(atPath: path) {
        // a sequence of picks or reverts between two of them: only its list says which
        if mark.file == "sequencer/todo", (try? String(contentsOfFile: path, encoding: .utf8))?.hasPrefix("revert") == true { return .revert }
        return mark.state
    }
    return nil
}

// MARK: - live status classification (menu bar + Settings)

struct Status {
    var state = "clean" // clean | pending | snoozed | skipped | disabled | error
    var files = 0
    var due: String?
    var unpushed = 0
    var error: String?
    /// It should push, but there is nothing to compare with: no upstream, or a remote branch git doesn't know yet.
    var noRemoteBranch = false
    var operation: RepoState? // unfinished merge, rebase, …, or a detached HEAD
    var unusable = false // the folder is gone or is no repository
    var lastCommit: Date?
    var lastPush: Date? // the last push from this Mac; nil when git has no record of one
    var checked = Date() // when git was asked
    var headRef: String?
    var changeRef: String?
}

/// A commit or push that failed, until it works or its problem is gone.
struct VaultFailure {
    var ofCommit: Bool // else the push
    var plain: String
    var details: String // git's own words
    var at = Date()
    var retryRef: String?

    func isOver(_ s: Status) -> Bool {
        guard s.checked > at else { return false }
        if s.unusable { return true } // that is the newer problem, and the one to show
        // refused for an operation: over with the operation
        if details.contains(nothingPushed) { return (s.operation == nil || s.operation == .detached) && (s.state != "error" || s.unpushed > 0) }
        // "error" with nothing unpushed: git can't read the vault, so its counts say nothing. No remote branch: the unpushed count is unknown.
        return ofCommit ? s.files == 0 && (s.state != "error" || s.unpushed > 0) : s.state != "error" && s.unpushed == 0 && !s.noRemoteBranch
    }
}

/// Git's error in plain words, with what to do; its own last line when it is none of these.
func plainGitError(_ raw: String) -> String {
    let t = raw.lowercased()
    func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
    // our own refusals are already plain words, and they name a file: its name must not be read as an error
    if has("git not found") || raw.hasPrefix(conflictRefusal) || raw.hasPrefix(rebaseRefusal) || raw.hasPrefix("A ") && raw.contains(nothingPushed) { return raw }
    if raw.hasPrefix(stallWords) { return String(raw.prefix { $0 != "\n" }) } // the rest is git's output, for Copy Details
    // first: git prints this with file names around it
    if has("nothing to commit", "nothing added to commit", "no changes added to commit") { return "There is nothing to commit." }
    // each line without the "git …: " that git() puts before the first one
    let lines = raw.split(separator: "\n").map { line -> String in
        let l = line.trimmingCharacters(in: .whitespaces)
        guard l.hasPrefix("git "), let colon = l.range(of: ": ") else { return l }
        return String(l[colon.upperBound...])
    }
    // only a push talks to a remote, and one stopped by a pre-push hook never got there: these words are then a file name or a hook's own
    let local = (raw.hasPrefix("git ") && !raw.hasPrefix("git push")) || (has("failed to push some refs") && !has("fatal:", "rejected]"))
    if !local {
        if let refused = lines.first(where: { $0.contains("[remote rejected]") }) {
            let theirs = lines.filter { $0.hasPrefix("remote:") }.map { $0.dropFirst(7).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            let why = theirs.isEmpty ? String(refused.drop { $0 != "(" }.dropFirst().dropLast()) : theirs
            return "The remote refused the push: \(why.count > 300 ? why.prefix(300) + "…" : why + (why.hasSuffix(".") ? "" : "."))"
        }
        if has("could not resolve host", "timed out", "network is unreachable", "couldn't connect", "failed to connect", "connection refused", "network is down", "no route to host") {
            return "The remote can't be reached. Check the network, then push again."
        }
        if has("fetch first", "non-fast-forward", "[rejected]") { return "The remote has commits this Mac doesn't have. Pull them first, then push again." }
        if has("does not appear to be a git repository", "repository not found", "no such remote") { return "The remote repository wasn't found. Check the remote in Vault Settings." }
        if has("publickey", "permission denied (", "authentication failed", "could not read from remote repository", "could not read username", "invalid username", "returned error: 403", "host key verification failed") {
            return "The remote refused the sign-in. Check your SSH key or saved password."
        }
    }
    if let denied = lines.first(where: { $0.lowercased().contains("permission denied") }) { return "Git isn't allowed to open a file it needs. \(denied)" }
    if has("no upstream branch", "no configured push destination", "does not match any", "src refspec") { return "This branch has no remote branch yet. Set the remote and branch in Vault Settings." }
    if has("index.lock", "cannot lock ref") { return "Another git command is using this vault. Try again in a moment." }
    if has("unmerged", "unresolved conflict", "merge conflict") { return "The vault has merge conflicts. Resolve them, then commit again." }
    if has("please tell me who you are", "unable to auto-detect email", "empty ident") { return "Git doesn't know your name and email yet. Set user.name and user.email, then commit again." }
    if has("gpg failed to sign", "failed to write commit object") { return "The commit couldn't be signed. Check your signing key." }
    // the last thing git or a hook said, not git's own footers
    return lines.last { !$0.hasPrefix("hint:") && !$0.hasPrefix("error: failed to push some refs") } ?? lines.last ?? "Git gave no reason."
}

/// The remote-tracking branch the vault pushes to.
func pushTarget(_ v: Vault) throws -> String {
    if v.cfg.remote.isEmpty && v.cfg.branch.isEmpty { return "@{u}" }
    let branch = v.cfg.branch.isEmpty ? try git(v, ["branch", "--show-current"]) : v.cfg.branch
    var remote = v.cfg.remote
    if remote.isEmpty { remote = try gitAsk(v, ["rev-parse", "--abbrev-ref", "@{u}"])?.split(separator: "/").first.map(String.init) ?? "origin" }
    return "\(remote)/\(branch)"
}

/// Commits on HEAD that the push target doesn't have yet; nil: there is no such remote branch.
func commitsAhead(_ v: Vault) throws -> Int? {
    let target = try pushTarget(v)
    guard try gitAsk(v, ["rev-parse", "-q", "--verify", target]) != nil else { return nil }
    let count = try git(v, ["rev-list", "--count", "\(target)..HEAD"])
    guard let n = Int(count) else { throw GitError.failed("git rev-list: not a number: \(count)") }
    return n
}

/// The same, 0 if unknown.
func unpushedCount(_ v: Vault) -> Int { (try? commitsAhead(v)) ?? 0 }

/// The last push from this Mac: git notes each one in the remote-tracking branch's reflog ("update by push"; a fetch says "fetch").
func lastPush(_ v: Vault) -> Date? {
    let log = (try? git(v, ["log", "-g", "-n", "200", "--date=unix", "--format=%gd %gs", pushTarget(v)])) ?? "" // a date to show, nothing more
    guard let line = log.split(separator: "\n").first(where: { $0.contains("update by push") }),
          let open = line.range(of: "@{", options: .backwards), let close = line[open.upperBound...].firstIndex(of: "}"),
          let seconds = TimeInterval(line[open.upperBound..<close]) else { return nil }
    return Date(timeIntervalSince1970: seconds)
}

/// The remote of the current branch's upstream; "origin" if there is none.
func upstreamRemote(_ v: Vault) -> String {
    (try? git(v, ["rev-parse", "--abbrev-ref", "@{u}"]))?.split(separator: "/").first.map(String.init) ?? "origin"
}

func currentStatus(_ v: Vault) -> Status {
    let now = Date()
    var s: Status
    do { s = try classify(v) } catch { s = Status(state: "error", error: "Couldn't check this vault. \(plainGitError("\(error)"))") }
    s.checked = now
    guard s.state != "disabled", s.state != "error" || s.unpushed > 0 else { return s }
    s.lastCommit = (try? git(v, ["log", "-1", "--format=%ct"])).flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
    if v.cfg.push { s.lastPush = lastPush(v) }
    return s
}

private func classify(_ v: Vault) throws -> Status {
    guard v.cfg.enabled else { return Status(state: "disabled") }
    if let problem = try checkedFolderProblem(v.path, requireRemote: false) {
        return Status(state: "error", error: problem.components(separatedBy: ". ")[0], unusable: true)
    }
    guard let head = try gitAsk(v, ["rev-parse", "-q", "--verify", "HEAD"]) else { return Status(state: "error", error: "No commits yet") }
    let s = loadState(v)
    let changes = try pendingChanges(v)
    let now = Date()
    let ahead = v.cfg.push ? try commitsAhead(v) : 0
    let unpushed = ahead ?? 0
    var status: Status
    if let fp = changes?.tree {
        let files = try changedLines(v).count
        if fp == s["skipped"] {
            status = Status(state: "skipped", files: files, unpushed: unpushed)
        } else if let dueStr = s["due"], fp == s["fp"], let due = isoDate(dueStr), now < due {
            status = Status(state: "snoozed", files: files, due: dueStr, unpushed: unpushed)
        } else {
            status = Status(state: "pending", files: files, unpushed: unpushed)
        }
    } else if unpushed > 0 {
        status = Status(state: "error", unpushed: unpushed, error: "\(unpushed) commit\(unpushed == 1 ? "" : "s") not pushed")
    } else {
        status = Status(state: "clean")
    }
    status.headRef = VaultNotices.headRef(head, v)
    status.changeRef = changes.map { VaultNotices.changeRef(base: $0.base, tree: $0.tree, v) }
    status.noRemoteBranch = ahead == nil
    status.operation = try unfinishedOperation(v)
    if status.operation == nil, try gitAsk(v, ["symbolic-ref", "-q", "HEAD"]) == nil { status.operation = .detached }
    return status
}

func symbolName(for state: String) -> String {
    switch state {
    case "clean": return "checkmark.circle"
    case "skipped": return "eye.slash.circle"
    case "snoozed": return "clock.badge.exclamationmark"
    case "disabled": return "pause.circle"
    case "error": return "exclamationmark.triangle"
    default: return "exclamationmark.circle" // "pending"
    }
}

func dueLabel(_ iso: String) -> String {
    guard let d = isoDate(iso) else { return iso }
    let out = DateFormatter()
    out.dateFormat = "MMM d, HH:mm"
    return out.string(from: d)
}

/// One line per vault, used by the menu and the Settings list.
func statusText(_ s: Status) -> String {
    let files = "\(s.files) file\(s.files == 1 ? "" : "s")"
    let commits = s.unpushed > 0 ? ", \(s.unpushed) commit\(s.unpushed == 1 ? "" : "s") to push" : ""
    let text: String
    switch s.state {
    case "clean": text = s.noRemoteBranch ? "No remote branch, nothing is pushed" : "Clean"
    case "skipped": text = "Skipped changes (\(files))" + commits
    case "snoozed": text = "\(files) uncommitted, snoozed until \(dueLabel(s.due ?? ""))" + commits
    case "disabled": return "Not watched"
    case "error": text = s.error ?? "Error" // unpushed commits only: the error says so already
    default: text = "\(files) uncommitted" + commits
    }
    guard let operation = s.operation else { return text }
    return s.state == "clean" ? operation.rawValue : "\(operation.rawValue), \(text)"
}
