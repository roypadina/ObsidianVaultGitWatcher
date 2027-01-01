// The reminder and the small text prompts (the shared look's sheet in a modal panel: a notice never takes the keyboard, and
// these have a field to type in), and commit and push. What came of them is a notice (Notices.swift).
import Cocoa
import PadinaDesignSystem
import SwiftUI

func hoursLabel(_ h: Double) -> String {
    h < 1 ? "\(Int((h * 60).rounded())) minutes" : "\(formatHours(h)) hour\(h == 1 ? "" : "s")"
}

/// "Until tomorrow 10:00" / "Until Monday 10:00": the snooze that waits for the next reminder time.
func untilLabel(_ cfg: VaultConfig) -> String {
    let d = nextDaily(Date(), cfg)
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    let cal = Calendar.current
    let day = cal.isDateInToday(d) ? "today" : cal.isDateInTomorrow(d) ? "tomorrow" : d.formatted(.dateTime.weekday(.wide))
    return "Until \(day) \(f.string(from: d))"
}

typealias SnoozeChoice = (title: String, until: (Date) -> Date)

/// A small window with fields that runs modally. It can become key but not main, so AccessoryWindows and the Ko-fi card don't count it.
private final class DialogPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// `view` in a panel with no title bar to see: drag it anywhere.
@MainActor
func dialogPanel(_ title: String, _ view: some View) -> NSPanel {
    let host = NSHostingView(rootView: view.sharedLook().environment(\.pdFloats, .system))
    host.safeAreaRegions = [] // the hidden title bar takes no room
    let p = DialogPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    p.title = title // VoiceOver
    p.titleVisibility = .hidden
    p.titlebarAppearsTransparent = true
    p.isMovableByWindowBackground = true
    p.isReleasedWhenClosed = false
    p.hidesOnDeactivate = false
    p.contentView = host
    let size = host.fittingSize
    p.setContentSize(NSSize(width: size.width, height: size.height.rounded(.up))) // a fraction less, and the title is cut
    return p
}

/// Runs `view` as a dialog until one of its buttons calls `NSApp.stopModal`.
@MainActor
func runDialog(_ title: String, _ view: some View, onShow: () -> Void = {}) -> NSApplication.ModalResponse {
    StatusPanel.shared.close()
    SupportPrompt.interrupted()
    let p = dialogPanel(title, view)
    p.center()
    defer { p.orderOut(nil); p.contentView = nil }
    onShow()
    return NSApp.runModal(for: p)
}

/// What the user typed or picked in a dialog.
final class DialogInput: ObservableObject {
    @Published var text = ""
    @Published var choice = 0
}

/// The scheduled reminder: the changed files, a commit message, how long to snooze, and Commit / Snooze / Skip (also rendered by --snapshots).
struct ReminderView: View {
    let vault: Vault, changes: String, choices: [String], files: Int
    var at = Date()
    @ObservedObject var agentCopy = AgentCopyFeedback()
    @ObservedObject var input: DialogInput
    var onCopy: () -> Void = {}
    @FocusState private var typing: Bool
    @Environment(\.pdTheme) private var theme

    var body: some View {
        PDSheet("\(vault.name) has uncommitted changes", icon: "tray.full.fill", role: .turn) {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: changes).font(PDType.meta).foregroundStyle(theme.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: PDRadius.quote, style: .continuous).fill(theme.soft))
                TextField("Commit message", text: $input.text, prompt: Text("Commit message (optional)")).textFieldStyle(.roundedBorder).labelsHidden().focused($typing)
                HStack(spacing: PDSpace.gap) {
                    Picker("Snooze for:", selection: $input.choice) {
                        ForEach(choices.indices, id: \.self) { Text(verbatim: choices[$0]).tag($0) }
                    }
                    if files > 0 {
                        let copied = agentCopy.copied == vault.cfg.id
                        let label = copied ? "Copied" : AgentCopyFeedback.title
                        Button {
                            if agentCopy.copy(.reminder(files: files, at: at), for: vault, id: vault.cfg.id) { onCopy() }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc").fixedSize()
                        }
                        .pdButton(tip: copied ? "Copied" : AgentCopyFeedback.tip)
                        .accessibilityLabel(label)
                    }
                }
            }
        } buttons: {
            Button("Skip these changes") { NSApp.stopModal(withCode: .alertThirdButtonReturn) }.pdButton(tip: "No reminder until something changes again")
            Button("Snooze") { NSApp.stopModal(withCode: .alertSecondButtonReturn) }.pdButton(tip: "Remind me again after the time above")
            Button("Commit") { NSApp.stopModal(withCode: .alertFirstButtonReturn) }.keyboardShortcut(.defaultAction)
                .pdButton(.filled, tip: "Commit these changes (↩)")
        }
        .frame(width: 340)
        .onAppear { typing = true }
    }
}

/// One line to type: a commit message, or hours to snooze.
struct PromptView: View {
    let title: String, message: String, confirm: String, fieldLabel: String, icon: PDIcon
    @ObservedObject var input: DialogInput
    @FocusState private var typing: Bool

    var body: some View {
        PDSheet(title, text: message, icon: icon) {
            TextField(fieldLabel, text: $input.text).textFieldStyle(.roundedBorder).labelsHidden().focused($typing)
        } buttons: {
            Button("Cancel") { NSApp.stopModal(withCode: .cancel) }.keyboardShortcut(.cancelAction).pdButton(tip: "Change nothing (Esc)")
            Button(confirm) { NSApp.stopModal(withCode: .OK) }.keyboardShortcut(.defaultAction).pdButton(.filled, tip: "\(confirm) (↩)")
        }
        .frame(width: 340)
        .onAppear { typing = true }
    }
}

/// nil: cancelled.
@MainActor
func promptText(title: String, message: String, defaultValue: String, confirm: String, fieldLabel: String, icon: PDIcon, onShow: () -> Void = {}) -> String? {
    let input = DialogInput()
    input.text = defaultValue
    // Forceful: only a click or a menu item (Commit…, Snooze…) asks, and on macOS 14+ the front app can refuse activate() (dialog behind).
    NSApp.activate(ignoringOtherApps: true)
    return runDialog(title, PromptView(title: title, message: message, confirm: confirm, fieldLabel: fieldLabel, icon: icon, input: input), onShow: onShow) == .OK ? input.text : nil
}

/// The durations the vault offers, then its next reminder time.
func snoozeChoices(_ v: Vault) -> [SnoozeChoice] {
    v.cfg.snoozeHours.map { h in (hoursLabel(h), { $0.addingTimeInterval(h * 3600) }) } + [(untilLabel(v.cfg), { nextDaily($0, v.cfg) })]
}

/// The scheduled reminder: shows ReminderView; auto-dismisses after an hour.
func askMain(_ v: Vault, _ changes: String, files: Int, item: Notices.Item? = nil,
             history: VaultNotices? = nil) -> (button: String, message: String, snoozeUntil: Date) {
    // AppKit must run on main; the scheduled check calls this from AppDelegate.checkQueue.
    if !Thread.isMainThread { return DispatchQueue.main.sync { askMain(v, changes, files: files, item: item, history: history) } }
    return MainActor.assumeIsolated {
        let choices = snoozeChoices(v), input = DialogInput()
        // abortModal() is the documented way to end runModal() from a timer -> returns .abort
        let timeout = Timer(timeInterval: 3600, repeats: false) { _ in MainActor.assumeIsolated { NSApplication.shared.abortModal() } }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        NSApplication.shared.activate()
        let view = ReminderView(vault: v, changes: changes, choices: choices.map(\.title), files: files, input: input, onCopy: {
            if let item { history?.record(item.id, .acted(.agent)) }
        })
        let response = runDialog("\(v.name) has uncommitted changes", view) {
            guard let item, store.activeVault(matching: v) != nil else { return }
            Notices.shared.dialog = item
            history?.shown(item.entry, code: "dialog")
        }
        timeout.invalidate()
        if item != nil { Notices.shared.dialog = nil }

        let msg = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let until = choices[input.choice].until(Date())
        switch response {
        case .alertFirstButtonReturn: return ("Commit", msg, until)
        case .alertSecondButtonReturn: return ("Snooze", msg, until)
        case .alertThirdButtonReturn: return ("Skip these changes", msg, until)
        default: return ("dismiss", msg, until) // timed out
        }
    }
}

enum CommitError: Error, CustomStringConvertible {
    case commit(String) // nothing landed
    case push(String) // committed locally, push failed
    var description: String { switch self { case .commit(let m), .push(let m): return m } }
}

let conflictRefusal = "Merge conflict in "
let rebaseRefusal = "A rebase is in progress, so nothing was committed."

/// Refuses to commit a half-finished state: `git add` would stage conflict markers as content. Reads only, run before anything is staged.
func refuseUnfinished(_ v: Vault) throws {
    if try unfinishedOperation(v) == .rebase {
        throw GitError.failed("\(rebaseRefusal) Finish or abort it in a terminal (git rebase --continue or --abort), then commit again.")
    }
    // "<mode> <hash> <stage>\t<path>", one entry per stage of each unmerged file
    let unmerged = try git(v, ["ls-files", "-u", "-z"]).split(separator: "\0").compactMap { $0.split(separator: "\t", maxSplits: 1).last.map(String.init) }
    let marked = Set(unmerged).sorted().filter { hasConflictMarkers(v.path + "/" + $0) }
    guard let first = marked.first else { return } // resolved by hand, binary or modify/delete: commit as usual
    let more = marked.count > 1 ? " and \(marked.count - 1) more" : ""
    throw GitError.failed("\(conflictRefusal)\(first)\(more). Open \(marked.count > 1 ? "each one" : "it"), keep the text you want, remove the <<<<<<< and >>>>>>> lines, then commit again.")
}

private func hasConflictMarkers(_ path: String) -> Bool {
    guard let data = FileManager.default.contents(atPath: path) else { return false } // deleted on one side
    return ["<<<<<<< ", ">>>>>>> "].contains { data.starts(with: Data($0.utf8)) || data.range(of: Data("\n\($0)".utf8)) != nil }
}

/// Stage (the vault's stage mode and ignore list), commit, push if the vault pushes.
/// An empty `msg` uses the vault's message template. Returns the commit message.
func commitVault(_ v: Vault, _ msg: String, now: Date = Date()) throws -> String {
    let message = msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? expandTemplate(v.cfg.commitMessage, v, files: statusLines(v).count, now: now) : msg
    do {
        try refuseUnfinished(v)
        try git(v, addArgs(v))
        try git(v, ["commit", "-q", "-m", message])
    } catch {
        throw CommitError.commit("\(error)")
    }
    if v.cfg.push {
        do { try pushVault(v) } catch { throw CommitError.push("\(error)") }
    }
    return message
}

/// {date} {time} {files} {vault} in the commit message template.
func expandTemplate(_ template: String, _ v: Vault, files: Int, now: Date = Date()) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    let date = f.string(from: now)
    f.dateFormat = "HH:mm"
    let out = template
        .replacingOccurrences(of: "{date}", with: date)
        .replacingOccurrences(of: "{time}", with: f.string(from: now))
        .replacingOccurrences(of: "{files}", with: String(files))
        .replacingOccurrences(of: "{vault}", with: v.name)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return out.isEmpty ? "Vault update \(date)" : out
}

/// How long a push may go without a sign of progress before it is stopped (a test shortens it).
var pushStallLimit: TimeInterval = 300

/// `git push`, or to the vault's own remote/branch when set.
func pushArgs(_ v: Vault) -> [String] {
    if v.cfg.remote.isEmpty && v.cfg.branch.isEmpty { return ["push", "--progress"] }
    let remote = v.cfg.remote.isEmpty ? upstreamRemote(v) : v.cfg.remote
    return ["push", "--progress", remote, v.cfg.branch.isEmpty ? "HEAD" : "HEAD:refs/heads/\(v.cfg.branch)"]
}

/// Every push goes through here: refused in the middle of a git operation, stopped when it no longer moves.
func pushVault(_ v: Vault) throws {
    if let refusal = try unfinishedOperation(v)?.pushRefusal { throw GitError.failed(refusal) }
    // git-lfs draws no progress into a file unless told to
    try git(v, pushArgs(v), extraEnv: ["GIT_LFS_FORCE_PROGRESS": "1"], stallLimit: pushStallLimit)
}

/// "Push": for commits a failed push (or a terminal commit) left behind.
func pushNow(_ v: Vault) {
    do {
        try pushVault(v)
        usageCount("pushes")
        noteGitSuccess(v)
        notify(.pushed, v)
    } catch {
        logLine("\(v.name): push failed: \(error)")
        notify(.pushFailed(noteGitFailure(v, commit: false, "\(error)"), justCommitted: false), v)
    }
}

@discardableResult
func commitAndPush(_ v: Vault, _ msg: String) -> Bool {
    do {
        let message = try commitVault(v, msg)
        usageCount("commits")
        if v.cfg.push { usageCount("pushes") }
        noteGitSuccess(v)
        notify(.committed(message, pushed: v.cfg.push), v)
        return true
    } catch CommitError.push(let error) {
        usageCount("commits")
        logLine("\(v.name): push failed: \(error)")
        notify(.pushFailed(noteGitFailure(v, commit: false, error), justCommitted: true), v)
        return true
    } catch {
        logLine("\(v.name): commit failed: \(error)")
        notify(.commitFailed(noteGitFailure(v, commit: true, "\(error)"), message: msg), v)
        return false
    }
}

func commitWords(_ v: Vault) -> String { v.cfg.push ? "Committing and pushing…" : "Committing…" }

/// What git is doing for `v` now, shown on its card (nil: nothing). Any thread.
func setBusy(_ v: Vault, _ words: String?) { DispatchQueue.main.async { store.busy[v.cfg.id] = words } }
