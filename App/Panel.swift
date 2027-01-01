// The panel under the menu bar icon: one line that says whether everything is backed up, a card per watched vault with its
// state and buttons, and the app's other commands at the bottom.
import AppKit
import PadinaDesignSystem
import SwiftUI

/// Shows the panel in a popover. A click anywhere else, Escape, another app or any window or dialog of this one closes it.
@MainActor
final class StatusPanel: NSObject, NSPopoverDelegate {
    static let shared = StatusPanel()
    private let popover = NSPopover()
    private let floats = PDFloatPanels(theme: Theme.look)
    /// `.transient` alone misses clicks in other apps, and Escape without a focused view.
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var closedAt = Date.distantPast

    var isShown: Bool { popover.isShown }
    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    func toggle(from button: NSStatusBarButton) {
        if popover.isShown { return close() }
        // The press on the icon can close it already (`.transient`); the release must not open it again.
        if Date().timeIntervalSince(closedAt) < 0.3 { return }
        SupportPrompt.interrupted()
        app?.refreshDisplay()
        let room = (button.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        let host = NSHostingController(rootView: PanelView(app: app, room: room - 40).environmentObject(store).environment(\.pdFloats, floats.floats))
        host.sizingOptions = .preferredContentSize
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = host
        // A click only: the arrows and Return need a key window. Forceful: on macOS 14+ the front app can refuse `activate()`, and then
        // the first menu opened in the panel forces the activation, which closes that menu.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        makeKey()
        watch()
    }

    func close() {
        floats.hideAll()
        if popover.isShown { popover.performClose(nil) }
    }

    private func watch() {
        guard monitors.isEmpty else { return }
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                        Task { @MainActor in self?.close() }
                    },
                    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                        guard let self, self.isShown else { return event }
                        if event.keyCode == 53 { self.close(); return nil } // Escape
                        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
                           event.charactersIgnoringModifiers?.lowercased() == "y", let app = self.app {
                            app.openHistory()
                            return nil
                        }
                        return event
                    }].compactMap { $0 }
        let center = NotificationCenter.default
        observers = [center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                         Task { @MainActor in self?.close() }
                     },
                     // Activation lands after show(): key the panel then, or the first click only makes it key.
                     center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                         Task { @MainActor in self?.makeKey() }
                     }]
    }

    private func makeKey() {
        guard popover.isShown, let window = popover.contentViewController?.view.window, !window.isKeyWindow else { return }
        window.makeKey()
    }

    func popoverDidShow(_ notification: Notification) {
        makeKey()
        if let window = popover.contentViewController?.view.window { floats.attach(window) }
    }

    func popoverWillClose(_ notification: Notification) {
        closedAt = Date()
        if let window = popover.contentViewController?.view.window { floats.detach(window) }
    }

    /// A closed popover drops its view, so it stops drawing. The icon may hide now (Settings › Show the icon).
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        app?.refreshDisplay()
    }
}

/// How a vault stands, in the shared look's roles, and in words.
struct VaultLook {
    var role: PDRole, symbol: String, pills: [PDPill] = [], problem: String?
    /// Nothing on this Mac is missing from the last commit and, when it pushes, from the remote.
    var isSafe: Bool { role == .done }

    init(_ s: Status?, _ failure: VaultFailure? = nil) {
        guard let s else { (role, symbol) = (.news, "clock"); pills = [PDPill("Checking…", symbol: "clock", role: .news)]; return }
        let files = PDPill("\(s.files) uncommitted file\(s.files == 1 ? "" : "s")", symbol: "doc", role: .turn, filled: s.state == "pending")
        let commits = PDPill("\(s.unpushed) commit\(s.unpushed == 1 ? "" : "s") to push", symbol: "arrow.up", role: .ready, filled: s.files == 0)
        switch s.state {
        case "pending": (role, symbol, pills) = (.turn, "tray.full.fill", [files])
        case "snoozed":
            (role, symbol) = (.waiting, "clock.fill")
            pills = [PDPill("\(s.files) file\(s.files == 1 ? "" : "s")", symbol: "doc", role: .waiting), PDPill("Snoozed until \(dueLabel(s.due ?? ""))", symbol: "clock", role: .waiting)]
        case "skipped":
            (role, symbol) = (.quiet, "eye.slash.fill")
            pills = [PDPill("\(s.files) file\(s.files == 1 ? "" : "s") skipped until something changes", symbol: "eye.slash", role: .quiet)]
        case "error" where s.unpushed > 0: (role, symbol) = (.ready, "arrow.up")
        case "error": (role, symbol, problem) = (.fix, "exclamationmark.triangle.fill", s.error ?? "Error")
        case "disabled": (role, symbol) = (.quiet, "pause.fill")
        default: (role, symbol) = (.done, "checkmark")
        }
        if s.unpushed > 0 { pills.append(commits) }
        if s.noRemoteBranch {
            problem = "This branch has no remote branch, so nothing is pushed. Set the remote and branch in Vault Settings."
            if s.files == 0 { (role, symbol) = (.fix, "exclamationmark.triangle.fill") }
        }
        if let op = s.operation { (role, symbol, problem) = (.fix, "exclamationmark.triangle.fill", "\(op.rawValue). \(op.todo)") }
        if let failure { (role, symbol, problem) = (.fix, "exclamationmark.triangle.fill", failure.plain) }
        if pills.isEmpty, role == .done { pills = [PDPill("Clean", symbol: "checkmark", role: .done)] }
    }

    /// "Everything is backed up", "2 of 4 not backed up": one line, or the header has no room.
    static func sentence(_ looks: [VaultLook], pushes: Bool, checked: Bool) -> String {
        guard checked else { return "Checking your vaults" }
        let open = looks.filter { !$0.isSafe }.count, done = pushes ? "backed up" : "committed"
        if open == 0 { return "Everything is \(done)" }
        return looks.count == 1 ? "Not \(done) yet" : "\(open) of \(looks.count) not \(done)"
    }

    /// The ring: what to do first, then the rest.
    static func counts(_ looks: [VaultLook], pushes: Bool) -> [PDCount] {
        [(PDRole.fix, "to fix"), (.turn, "to commit"), (.ready, "to push"), (.waiting, "snoozed"), (.quiet, "skipped"), (.done, pushes ? "backed up" : "committed")]
            .map { role, words in PDCount(role, looks.filter { $0.role == role }.count, words: words) }.filter { $0.count > 0 }
    }
}

struct PanelView: View {
    static let width: CGFloat = 400
    @EnvironmentObject var store: ConfigStore
    let app: AppDelegate?
    /// The screen's room under the menu bar.
    var room: CGFloat = 800
    /// Where the arrows are.
    @SwiftUI.State var cursor: UUID?
    @SwiftUI.State private var frames = Frames()
    @FocusState private var focused: Bool
    private let theme = Theme.look

    private final class Frames { var of: [UUID: CGRect] = [:] }

    var body: some View {
        let vaults = store.active, looks = vaults.map { VaultLook(store.statuses[$0.cfg.id], store.failures[$0.cfg.id]) }
        VStack(spacing: 0) {
            header(vaults, looks)
            if let error = store.loadError {
                PDBanner(error, lines: 4) { Button("Settings") { app?.openSettings() }.pdButton(tip: "Open Settings (⌘,)") }.padding([.horizontal, .top], PDSpace.edge)
            }
            ViewThatFits(in: .vertical) {
                list(vaults, looks)
                // One width with or without a scroll bar beside it.
                ScrollView { list(vaults, looks).frame(width: Self.width).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .focusable(interactions: .edit).focusEffectDisabled().focused($focused)
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in move(press.key == .upArrow ? -1 : 1, vaults) }
            .onKeyPress(.return, phases: .down) { _ in act(vaults) }
            .onKeyPress(.space, phases: .down) { _ in openMenu(vaults) }
            if let app { AgentCopyReceipt(feedback: app.agentCopy) }
            footer
        }
        .frame(width: Self.width).frame(maxHeight: room)
        .background(theme.window)
        .background { // ⌘R from anywhere in it
            Button("Check Now") { app?.refreshDisplay() }.keyboardShortcut("r").opacity(0).accessibilityHidden(true)
        }
        .sharedLook()
        .onAppear { focused = true }
    }

    // MARK: header

    private func header(_ vaults: [Vault], _ looks: [VaultLook]) -> some View {
        let pushes = vaults.allSatisfy(\.cfg.push), counts = store.checkedAt == nil ? [] : VaultLook.counts(looks, pushes: pushes)
        let sentence = store.config.vaults.isEmpty ? "No vaults yet" : vaults.isEmpty ? "No vault is watched" : VaultLook.sentence(looks, pushes: pushes, checked: store.checkedAt != nil)
        return PDHeader(sentence, counts: counts, tip: counts.map { "\($0.count) \($0.words)" }.joined(separator: " · "),
                        status: store.checkedAt.map { PDStatus("Checked at \($0.formatted(date: .omitted, time: .shortened))", tip: "Check again now (⌘R)") },
                        refresh: { app?.refreshDisplay() }) {
            Text(verbatim: appName).font(PDType.heading).foregroundStyle(theme.accent).fixedSize()
        } more: { EmptyView() }
    }

    // MARK: cards

    private func list(_ vaults: [Vault], _ looks: [VaultLook]) -> some View {
        let first = zip(vaults, looks).first { [.fix, .turn, .ready].contains($1.role) }?.0.cfg.id
        return VStack(spacing: PDSpace.gap) {
            if vaults.isEmpty { empty }
            ForEach(Array(zip(vaults, looks)), id: \.0.cfg.id) { v, look in
                VaultCard(vault: v, status: store.statuses[v.cfg.id], failure: store.failures[v.cfg.id], busy: store.busy[v.cfg.id], look: look, isFirst: v.cfg.id == first, app: app)
                    .pdSelected(focused && cursor == v.cfg.id)
                    .background(GeometryReader { g in Color.clear.onAppear { frames.of[v.cfg.id] = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { frames.of[v.cfg.id] = $1 } })
            }
        }
        .padding(.horizontal, PDSpace.card).padding(.vertical, PDSpace.inner)
    }

    private var empty: some View {
        let none = store.config.vaults.isEmpty
        return PDEmpty(none ? "Add your first vault" : "Every vault is switched off",
                       text: none ? "Choose a vault that is a git repository with a remote. You get a reminder when its changes aren't committed and pushed." : "Turn a vault on in Settings to watch it again.",
                       icon: "folder.badge.plus", role: .news) {
            Button("Open Settings") { SettingsWindow.show(vaultsTab: true) }.pdButton(.filled, tip: "Settings › Vaults")
        }
    }

    // MARK: keyboard

    private func move(_ step: Int, _ vaults: [Vault]) -> KeyPress.Result {
        guard !vaults.isEmpty else { return .ignored }
        let at = vaults.firstIndex { $0.cfg.id == cursor }
        cursor = vaults[at.map { min(max($0 + step, 0), vaults.count - 1) } ?? 0].cfg.id
        return .handled
    }

    /// Return: the card's main button.
    private func act(_ vaults: [Vault]) -> KeyPress.Result {
        guard let app, let v = vaults.first(where: { $0.cfg.id == cursor }), store.busy[v.cfg.id] == nil else { return .ignored }
        VaultStep.of(v, store.statuses[v.cfg.id], store.failures[v.cfg.id]).run(v, app)
        return .handled
    }

    /// Space: every command of the card, in a menu the arrows work in.
    private func openMenu(_ vaults: [Vault]) -> KeyPress.Result {
        guard let app, let v = vaults.first(where: { $0.cfg.id == cursor }), let frame = frames.of[v.cfg.id], let window = NSApp.keyWindow else { return .ignored }
        let at = NSPoint(x: window.frame.minX + frame.minX + 46, y: window.frame.maxY - frame.minY - 34)
        app.vaultMenu(v, store.statuses[v.cfg.id] ?? Status()).popUp(positioning: nil, at: at, in: nil)
        return .handled
    }

    // MARK: footer

    private var footer: some View {
        HStack(spacing: PDSpace.gap) {
            Button("Settings") { app?.openSettings() }.pdButton(tip: "Open Settings (⌘,)")
            Button("Report a Bug") { app?.reportBug() }.pdButton(tip: "Write what went wrong; no account needed")
            PDMenuButton(menu: { app?.moreMenu() ?? NSMenu() }) { MenuLabel("More") }.pdTip("Updates, feature requests, About")
            Spacer(minLength: 4)
            Button("Quit") { app?.quit() }.pdButton(tip: "Quit \(appName) (⌘Q)")
        }
        .padding(.horizontal, PDSpace.edge).padding(.vertical, 9)
        .overlay(alignment: .top) { Rectangle().fill(theme.stroke).frame(height: 1) }
    }
}

private struct AgentCopyReceipt: View {
    @ObservedObject var feedback: AgentCopyFeedback

    var body: some View {
        if feedback.copied != nil {
            PDDone(AgentCopyFeedback.receipt)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PDSpace.edge).padding(.bottom, PDSpace.inner)
        }
    }
}

/// A quiet button's look for a label that opens a menu (`PDMenuButton` draws none).
private struct MenuLabel: View {
    let title: String
    @Environment(\.pdTheme) private var theme
    init(_ title: String) { self.title = title }

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: title).font(PDType.buttonQuiet)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
        }
        .foregroundStyle(theme.ink).padding(.horizontal, PDSpace.inner).frame(height: 26)
        .background { ZStack { Capsule().fill(theme.stroke); Capsule().inset(by: 1).fill(theme.soft) } }
        .contentShape(Capsule())
    }
}

/// The one thing to do about a vault: its card's first button, and what Return does.
enum VaultStep {
    case commit, push, settings, obsidian

    static func of(_ v: Vault, _ s: Status?, _ failure: VaultFailure?) -> VaultStep {
        guard let s else { return .obsidian }
        if ["pending", "snoozed", "skipped"].contains(s.state) { return .commit }
        if s.unpushed > 0 || failure?.ofCommit == false { return .push }
        return s.state == "error" || s.noRemoteBranch ? .settings : .obsidian
    }

    @MainActor func run(_ v: Vault, _ app: AppDelegate) {
        switch self {
        case .commit: app.commit(v)
        case .push: app.push(v)
        case .settings: app.vaultSettings(v)
        case .obsidian: app.showInObsidian(v)
        }
    }
}

struct VaultCard: View {
    let vault: Vault, status: Status?, failure: VaultFailure?, busy: String?, look: VaultLook, isFirst: Bool
    let app: AppDelegate?
    @Environment(\.pdTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: PDSpace.inner) {
            PDCircle(look.role, icon: PDIcon(look.symbol))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: PDSpace.gap) {
                    Text(verbatim: vault.name).font(PDType.font(14, look.isSafe ? .medium : .bold)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
                        .pdTip(abbreviate(vault.path)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Button { app?.showInObsidian(vault) } label: { round("arrow.up.right") }.buttonStyle(.plain).pdTip("Open in Obsidian").accessibilityLabel("Open \(vault.name) in Obsidian")
                    PDMenuButton(menu: { app?.vaultMenu(vault, status ?? Status()) ?? NSMenu() }) { round("ellipsis") }.pdTip("Folder, Vault Settings and more").accessibilityLabel("More for \(vault.name)")
                }
                PDFlow { ForEach(Array(look.pills.enumerated()), id: \.offset) { $0.element } }
                if let problem = look.problem { trouble(problem) }
                if let dates { Text(verbatim: dates).font(PDType.meta).foregroundStyle(theme.secondaryInk).pdTip(exactDates) }
                if let busy {
                    HStack(spacing: 7) { ProgressView().controlSize(.small); Text(verbatim: busy).font(PDType.rowTitle).foregroundStyle(theme.ink) }.frame(height: 26)
                        .accessibilityElement(children: .combine)
                } else { buttons }
            }
        }
        .padding(.horizontal, PDSpace.inner).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pdCard()
        .accessibilityElement(children: .contain).accessibilityLabel(vault.name)
    }

    private func round(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(theme.ink)
            .frame(width: 22, height: 22).background { ZStack { Circle().fill(theme.stroke); Circle().inset(by: 1).fill(theme.soft) } }.contentShape(Circle())
    }

    private func trouble(_ problem: String) -> some View {
        Text(verbatim: problem).font(PDType.font(12, .semibold)).foregroundStyle(theme.tone(.fix).ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private var dates: String? {
        guard let commit = status?.lastCommit else { return nil }
        func ago(_ d: Date) -> String {
            let f = RelativeDateTimeFormatter()
            (f.locale, f.dateTimeStyle) = (Locale(identifier: "en_US"), .named) // the words around it are English
            return Date().timeIntervalSince(d) < 60 ? "just now" : f.localizedString(for: d, relativeTo: Date())
        }
        return "Committed \(ago(commit))" + (status?.lastPush.map { " · Pushed \(ago($0))" } ?? "")
    }

    private var exactDates: String? {
        guard let s = status, let commit = s.lastCommit else { return nil }
        func at(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }
        return "Last commit: \(at(commit))" + (s.lastPush.map { ". Last push from this Mac: \(at($0))" } ?? "")
    }

    @ViewBuilder private var buttons: some View {
        let s = status ?? Status(), step = VaultStep.of(vault, status, failure), kind: PDButtonStyle.Kind = isFirst ? .filled : .tinted
        if step != .obsidian {
            PDFlow(spacing: PDSpace.gap) {
                if step == .commit {
                    Button(vault.cfg.push ? "Commit & Push…" : "Commit…") { app?.commit(vault) }.pdButton(kind, tip: "Write a message, then commit" + (vault.cfg.push ? " and push" : "") + " (↩)")
                    if s.state != "skipped" {
                        PDMenuButton(menu: { app?.snoozeMenu(vault) ?? NSMenu() }) { MenuLabel("Snooze") }.pdTip("Remind me later").accessibilityLabel("Snooze \(vault.name)")
                        Button("Skip") { app?.skip(vault) }.pdButton(tip: "Skip these changes: no reminder until something changes again")
                    }
                }
                if s.unpushed > 0 || step == .push {
                    Button(s.unpushed > 0 ? "Push \(s.unpushed) Commit\(s.unpushed == 1 ? "" : "s")" : "Push Again") { app?.push(vault) }
                        .pdButton(step == .push ? kind : .quiet, tip: "Send the commits to the remote")
                }
                if let failure { Button("Copy Details") { copyText(failure.details) }.pdButton(tip: "Copy what git said") }
                if step == .settings || s.noRemoteBranch {
                    Button("Vault Settings…") { app?.vaultSettings(vault) }.pdButton(step == .settings ? kind : .quiet, tip: "Folder, remote and branch of this vault")
                }
            }
        }
    }
}

/// Run by --selftest: the clicks, the sentence, the menus and git's errors in words.
@MainActor func panelSelftest() {
    precondition(!AppDelegate.isSecondary(.leftMouseUp, []) && AppDelegate.isSecondary(.rightMouseUp, []) && AppDelegate.isSecondary(.leftMouseUp, .control)
        && !AppDelegate.isSecondary(.leftMouseUp, [.option, .command]) && !AppDelegate.isSecondary(nil, []), "right click and Control-click open the menu; VoiceOver's press opens the panel")
    precondition(Theme.look.contrastProblems().isEmpty, "the accent is readable: \(Theme.look.contrastProblems())")

    let clean = VaultLook(Status()), dirty = VaultLook(Status(state: "pending", files: 2)), ahead = VaultLook(Status(state: "error", unpushed: 1, error: "1 commit not pushed"))
    let gone = VaultLook(Status(state: "error", error: "Folder not found")), lone = VaultLook(Status(noRemoteBranch: true)), skipped = VaultLook(Status(state: "skipped", files: 1))
    precondition([clean, dirty, ahead, gone, lone, skipped].map(\.role) == [.done, .turn, .ready, .fix, .fix, .quiet], "roles")
    func says(_ looks: [VaultLook], pushes: Bool = true, checked: Bool = true) -> String { VaultLook.sentence(looks, pushes: pushes, checked: checked) }
    precondition(says([clean, clean]) == "Everything is backed up" && says([clean], pushes: false) == "Everything is committed" && says([clean], checked: false) == "Checking your vaults"
        && says([clean, skipped]) == "1 of 2 not backed up" && says([dirty, ahead, clean]) == "2 of 3 not backed up" && says([lone]) == "Not backed up yet", "the sentence never says backed up when it isn't")

    // The dialog is as big as its content: nothing is pushed down by the hidden title bar, and it can be dragged and typed in.
    _ = NSApplication.shared
    let dialog = dialogPanel("Notes", ReminderView(vault: Vault(path: "/example/Notes", statePath: ""), changes: "New: a.md", choices: ["1 hour"], files: 1, input: DialogInput()))
    let host = dialog.contentView!
    host.layoutSubtreeIfNeeded()
    precondition(host.frame.height == host.fittingSize.height.rounded(.up) && host.frame.height == dialog.frame.height && dialog.canBecomeKey && !dialog.canBecomeMain && dialog.isMovableByWindowBackground,
                 "dialog \(dialog.frame.size), content \(host.fittingSize)")

    let failure = VaultFailure(ofCommit: false, plain: "p", details: "d", at: Date(timeIntervalSince1970: 100))
    func status(_ at: TimeInterval, unpushed: Int) -> Status { Status(unpushed: unpushed, checked: Date(timeIntervalSince1970: at)) }
    precondition(!failure.isOver(status(99, unpushed: 0)) && !failure.isOver(status(101, unpushed: 1)) && failure.isOver(status(101, unpushed: 0)), "a failed push is over once git says nothing is left to push")
    for (raw, words) in ["fatal: unable to access 'https://example.com/x.git/': Could not resolve host: example.com": "can't be reached", " ! [rejected] main -> main (fetch first)": "Pull them first",
                         "git@example.com: Permission denied (publickey).": "refused the sign-in", "fatal: The current branch x has no upstream branch.": "no remote branch",
                         "fatal: Unable to create '/x/.git/index.lock': File exists.": "Another git command", "*** Please tell me who you are.": "name and email", "one\nsomething else": "something else"] {
        precondition(plainGitError(raw).contains(words), "\(raw) -> \(plainGitError(raw))")
    }

    // Every command of the old menu, in its order.
    let app = AppDelegate(), v = Vault(path: "/x/Notes", statePath: "")
    func titles(_ m: NSMenu) -> [String] { m.items.map { $0.isSeparatorItem ? "-" : ($0.isAlternate ? "⌥" : "") + $0.title } }
    let menu = app.buildMenu([(v, Status(state: "pending", files: 1, unpushed: 2))], supportShowing: false, feedbackShowing: false)
    precondition(titles(menu) == ["Notes — 1 file uncommitted, 2 commits to push", "-", "Check for Updates…", "Settings…", "-", "Report a Bug…", "⌥Show Feedback Prompt Now", "Request a Feature…", "-",
                                  "About \(appName)", "Support on Ko-fi ☕", "⌥Show Support Prompt Now", "Quit \(appName)"], "menu: \(titles(menu))")
    precondition(titles(menu.items[0].submenu!) == ["Commit & push…", "Snooze…", "Skip these changes", "-", "Push 2 commits", "-", "Copy for Agent", "-", "Open vault folder", "Open in Obsidian", "Vault Settings…"], "vault menu")
    precondition(titles(app.snoozeMenu(v)) == ["1 hour", "3 hours", "Custom…", untilLabel(v.cfg)], "snooze menu")
    let cards = titles(app.buildMenu([], supportShowing: true, feedbackShowing: true))
    precondition(cards.prefix(10) == ["Feedback for \(appName)", "Report a Bug…", "Request a Feature…", "Not Now", "Don't Ask Again", "-", "Support \(appName)", "Tip a Coffee on Ko-fi ☕", "Ask Me in 2 Weeks", "Don't Ask Again"], "cards' answers")
}
