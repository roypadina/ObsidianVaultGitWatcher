// Menu bar UI: status icon + menu (the panel is in Panel.swift), on top of the scheduler in
// Scheduler.swift. The menu bar glyph is a template image with a per-state badge
// (menuBarImage in About.swift); vault submenu items use SF Symbols.
// Config changes (Settings window, import, hand edits of config.json) land in
// applyConfig(), which re-applies everything live.
import Cocoa
import PadinaDesignSystem

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    /// The app is up: news becomes a notice. False in the command-line flags.
    static var isRunning = false
    lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    // ponytail: a serial queue instead of a lock — overlapping scheduleCheck() calls
    // (an FSEvent landing during an already-open hour-long dialog) just queue up harmlessly.
    let checkQueue = DispatchQueue(label: "com.roypadina.obsidian-vault-git-watcher.check")
    // statuses run git too; off the main thread, and never stuck behind an open dialog
    let statusQueue = DispatchQueue(label: "com.roypadina.obsidian-vault-git-watcher.status")
    var checkPending = false
    var refreshPending = false
    var refreshAgain = false
    var deadlineTimer: Timer?
    var safetyNetTimer: Timer?
    private var historyTimer: Timer?
    let watcher = VaultWatcher()
    let agentCopy = AgentCopyFeedback()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.isRunning = true
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = mainMenu()
        startHistory()
        MainActor.assumeIsolated {
            let notices = store.notices
            Updates.notice.observer = { version, event in notices.recordUpdateNotice(version, event: event) }
        }
        // Sparkle asks on the second launch before any check; never for a bare binary without a bundle.
        if Bundle.main.bundleIdentifier != nil { _ = Updates.controller }
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(iconClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        store.onApply = { [weak self] in self?.applyConfig() }
        store.onVaultInvalidated = { vault in MainActor.assumeIsolated { Notices.shared.invalidate(vault) } }
        watcher.onEvents = { [weak self] in self?.handleEvents($0) }

        // ponytail: FSEvents can coalesce or drop events under load; a cheap 30-min
        // full rescan is a safety net so a dropped event can't wedge the reminder
        // forever. Drop this if it's never observed to matter in practice.
        safetyNetTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            self?.scheduleCheck()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        MainActor.assumeIsolated { FeedbackPrompt.configure(); SupportPrompt.start() }
        applyConfig() // also the catch-up check: covers login and "was quit for a while"
        logLine("Started, watching \(store.active.count) of \(store.vaults.count) vaults")
        // first run of an installed copy: start at login by default (a reminder app has to run)
        if store.isFirstRun, Bundle.main.bundlePath.hasPrefix("/Applications/"), !LaunchAgent.isInstalled {
            LaunchAgent.setEnabled(true)
        }
        if !UserDefaults.standard.bool(forKey: "didShowWelcome") {
            UserDefaults.standard.set(true, forKey: "didShowWelcome")
            WelcomeWindow.show() // its Open Settings button leads to the Vaults pane
        } else if store.config.vaults.isEmpty { SettingsWindow.show(userAction: false) } // unreadable config, or every vault removed: nothing to watch yet (may be a login launch: no focus steal)
    }

    private func startHistory() {
        let started = Date(), notices = store.notices, vaults = store.active, days = store.config.historyDays
        DispatchQueue.global(qos: .utility).async {
            let persistent = Set(vaults.compactMap { VaultNotices.DialogSnooze(loadState($0))?.id })
            notices.maintain(days: days, started: started, persistent: persistent)
        }
        historyTimer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { _ in
            let days = store.config.historyDays
            DispatchQueue.global(qos: .utility).async { notices.maintain(days: days) }
        }
    }

    /// Opening the app again (Finder, Spotlight) while it runs shows Settings: the way
    /// back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    /// Launch, and every config change: log file, watched paths, menu, timers, a check.
    func applyConfig() {
        redirectLog(store.config.logFile)
        watcher.stop()
        watcher.start(paths: Array(Set(store.active.map(\.path) + [store.dir])))
        refreshDisplay()
        scheduleCheck()
    }

    /// FSEvents: config.json changed -> reload it; a vault changed outside its ignored paths -> check.
    func handleEvents(_ paths: [String]) {
        // async: a reload restarts the FSEvents stream, which mustn't happen inside its own callback
        if paths.contains(resolved(store.path)) { DispatchQueue.main.async { store.reloadFromDisk() } }
        let active = store.active.map { ($0, resolved($0.path)) }
        if paths.contains(where: { p in active.contains { $0.0.isRelevant(p, realPath: $0.1) } }) { scheduleCheck() }
    }

    // Timer deadlines drift across sleep, and the vault may have changed while asleep
    // (FSEvents delivered late or missed): re-check now, which re-arms via refreshDisplay().
    @objc func didWake() { scheduleCheck() }

    func scheduleCheck() {
        guard !checkPending else { return }
        checkPending = true
        // snapshot: Settings may change the config while a dialog is open. A vault git is busy with is checked when that is done.
        let vs = store.active.filter { store.busy[$0.cfg.id] == nil }
        checkQueue.async { [weak self] in
            // one vault after another, so two reminders never stack up as nested modals;
            // the next vault is checked as soon as the previous dialog closes.
            vs.forEach(runScheduledCheck)
            DispatchQueue.main.async {
                self?.checkPending = false
                self?.refreshDisplay()
            }
        }
    }

    // MARK: - Status -> icon + panel

    func refreshDisplay() {
        guard !refreshPending else { refreshAgain = true; return }
        refreshPending = true
        let vs = store.vaults
        statusQueue.async { [weak self] in
            let statuses = vs.map { ($0, currentStatus($0)) }
            DispatchQueue.main.async { self?.show(statuses) }
        }
    }

    func show(_ statuses: [(Vault, Status)]) {
        refreshPending = false
        let keepIcon = MainActor.assumeIsolated {
            SupportPrompt.update(statuses)
            FeedbackPrompt.sendIfDue()
            // a card's answers are mirrored in the menu, and the panel hangs from the icon
            return SupportPrompt.showing || FeedbackPrompt.showing || StatusPanel.shared.isShown
        }
        store.statuses = Dictionary(statuses.map { ($0.0.cfg.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        store.checkedAt = Date()
        store.failures = store.failures.filter { id, failure in store.statuses[id].map { !failure.isOver($0) } ?? false }
        let active = statuses.filter { $0.0.cfg.enabled }
        let state = Self.iconState(active)
        let files = active.filter { ["pending", "snoozed"].contains($0.1.state) }.reduce(0) { $0 + $1.1.files }
        if let button = statusItem.button {
            button.image = menuBarImage(for: state)
            let urgent = active.first { state != "clean" && Self.iconState([$0]) == state }
            let label = urgent.map { "\(appName): \($0.0.name), \(statusText($0.1))" } ?? "\(appName): all vaults clean"
            button.setAccessibilityLabel(label + ". Right-click or Control-click for the menu")
            // No toolTip: on macOS 27 a status-item tooltip can stick on screen and follow the pointer (stray banner).
            button.title = store.config.showFileCount && files > 0 ? "\(files)" : ""
        }
        statusItem.isVisible = store.config.menuBarIcon == .always || ["pending", "error"].contains(state) || keepIcon
        rearmTimer()
        if refreshAgain { refreshAgain = false; refreshDisplay() }
    }

    /// One icon for all vaults: the most urgent state wins.
    static func iconState(_ active: [(Vault, Status)]) -> String {
        // a clean vault whose commits go nowhere, or in the middle of a git operation, has a card to fix
        let states = active.map { $0.1.state == "clean" && ($0.1.noRemoteBranch || $0.1.operation != nil) ? "error" : $0.1.state }
        return ["pending", "error", "snoozed", "skipped"].first(where: states.contains) ?? "clean"
    }

    /// Arms exactly one Timer for the earliest vault's next deadline (see
    /// nextDeadline). Called after every state change: the scheduled check, wake,
    /// and every menu action all end in refreshDisplay(), so this is the one place
    /// that keeps the timer in sync with reality.
    func rearmTimer() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        // Not for a vault git is busy with: its check waits, and a time already past would fire over and over.
        guard let next = store.active.filter({ store.busy[$0.cfg.id] == nil }).compactMap({ nextDeadline(loadState($0), Date(), $0.cfg) }).min() else { return }
        let t = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.scheduleCheck() }
        RunLoop.main.add(t, forMode: .common)
        deadlineTimer = t
    }

    // MARK: - Clicks

    /// A right click, or a Control-click.
    static func isSecondary(_ type: NSEvent.EventType?, _ flags: NSEvent.ModifierFlags) -> Bool { type == .rightMouseUp || flags.contains(.control) }

    /// A click opens the panel, a right click or Control-click the menu.
    @MainActor @objc func iconClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if Self.isSecondary(event?.type, event?.modifierFlags ?? []) { return showMenu() }
        // A dialog waits for an answer, and nothing else can be clicked until then: bring it forward.
        if let dialog = NSApp.modalWindow {
            NSApp.activate(ignoringOtherApps: true)
            return dialog.makeKeyAndOrderFront(nil)
        }
        StatusPanel.shared.toggle(from: sender)
    }

    @MainActor private func showMenu() {
        StatusPanel.shared.close()
        // shortcut: set-then-clear `menu` is the community way to open a status menu (popUpStatusItemMenu is deprecated); re-test on each macOS.
        statusItem.menu = buildMenu(store.active.map { ($0, store.statuses[$0.cfg.id]) }, supportShowing: SupportPrompt.showing, feedbackShowing: FeedbackPrompt.showing, notificationHistory: true)
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// One submenu per watched vault, titled with the vault name and its status (nil: not read yet). Built per click.
    @MainActor func buildMenu(_ statuses: [(Vault, Status?)], supportShowing: Bool, feedbackShowing: Bool, notificationHistory: Bool = false) -> NSMenu {
        let menu = NSMenu()
        addCardAnswers(menu, supportShowing: supportShowing, feedbackShowing: feedbackShowing)
        if statuses.isEmpty {
            menu.addItem(withTitle: store.config.vaults.isEmpty ? "No vaults yet" : "No vault is watched", action: nil, keyEquivalent: "")
        }
        for (v, s) in statuses {
            let vaultItem = NSMenuItem(title: "\(v.name) — \(s.map(statusText) ?? "Checking…")", action: nil, keyEquivalent: "")
            let shown = s.map { Self.iconState([(v, $0)]) }
            vaultItem.image = NSImage(systemSymbolName: symbolName(for: shown ?? "clean"), accessibilityDescription: shown)
            vaultItem.submenu = vaultMenu(v, s ?? Status())
            menu.addItem(vaultItem)
        }

        menu.addItem(.separator())
        menu.addItem(withTitle: Updates.menuTitle, action: #selector(checkForUpdates), keyEquivalent: "").target = self
        if notificationHistory { addHistory(menu) }
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        addFeedback(menu)
        menu.addItem(.separator())
        addAbout(menu)
        menu.addItem(withTitle: "Quit \(appName)", action: #selector(quit), keyEquivalent: "q").target = self
        return menu
    }

    /// What the panel's footer has no button for.
    @MainActor func moreMenu() -> NSMenu {
        let menu = NSMenu()
        addCardAnswers(menu, supportShowing: SupportPrompt.showing, feedbackShowing: FeedbackPrompt.showing)
        menu.addItem(withTitle: Updates.menuTitle, action: #selector(checkForUpdates), keyEquivalent: "").target = self
        addHistory(menu)
        menu.addItem(.separator())
        addFeedback(menu)
        menu.addItem(.separator())
        addAbout(menu)
        return menu
    }

    private func addHistory(_ menu: NSMenu) {
        menu.addItem(withTitle: "Notification History", action: #selector(openHistory), keyEquivalent: "y").target = self
    }

    @MainActor @objc func openHistory() { VaultHistoryWindow.show(app: self) }

    private func addCardAnswers(_ menu: NSMenu, supportShowing: Bool, feedbackShowing: Bool) {
        if feedbackShowing { // the feedback card is mouse-only; same four answers here
            menu.addItem(.sectionHeader(title: "Feedback for \(appName)"))
            for (tag, title) in ["Report a Bug…", "Request a Feature…", "Not Now", "Don't Ask Again"].enumerated() {
                let item = menu.addItem(withTitle: title, action: #selector(answerFeedback), keyEquivalent: "")
                item.target = self
                item.tag = tag
            }
            menu.addItem(.separator())
        }
        if supportShowing { // the receipt card is mouse-only; same three answers here
            menu.addItem(.sectionHeader(title: "Support \(appName)"))
            for (tag, title) in ["Tip a Coffee on Ko-fi ☕", "Ask Me in 2 Weeks", "Don't Ask Again"].enumerated() {
                let item = menu.addItem(withTitle: title, action: #selector(answerSupport), keyEquivalent: "")
                item.target = self
                item.tag = tag
            }
            menu.addItem(.separator())
        }
    }

    /// A vault's commands: its submenu, and the ⋯ of its card.
    func vaultMenu(_ v: Vault, _ s: Status) -> NSMenu {
        let sub = NSMenu()
        let busy = store.busy[v.cfg.id]
        if let busy { // git is at work: like the card, which shows these words and no buttons
            sub.addItem(withTitle: busy, action: nil, keyEquivalent: "").isEnabled = false
            sub.addItem(.separator())
        }
        if busy == nil, ["pending", "snoozed", "skipped"].contains(s.state) {
            addItem(sub, "Commit & push…", #selector(commitAction), v)
            if s.state != "skipped" {
                let snoozeItem = NSMenuItem(title: "Snooze…", action: nil, keyEquivalent: "")
                snoozeItem.submenu = snoozeMenu(v)
                sub.addItem(snoozeItem)
                addItem(sub, "Skip these changes", #selector(skipAction), v)
            }
            sub.addItem(.separator())
        }
        if busy == nil, s.unpushed > 0 {
            addItem(sub, "Push \(s.unpushed) commit\(s.unpushed == 1 ? "" : "s")", #selector(pushAction), v)
            sub.addItem(.separator())
        }
        MainActor.assumeIsolated {
            if Notices.shared.canSnooze(v.cfg.id) {
                let item = NSMenuItem(title: "Snooze pop-up", action: nil, keyEquivalent: "")
                let choices = NSMenu()
                for option in Notices.snoozeOptions {
                    addItem(choices, option.label, #selector(snoozeNotice), v).tag = Int(option.seconds)
                }
                item.submenu = choices
                sub.addItem(item)
                sub.addItem(.separator())
            }
        }
        if VaultAgentEvent.current(v, s, failure: store.failures[v.cfg.id], busy: busy != nil) != nil {
            let copied = agentCopy.copied == v.cfg.id
            let item = addItem(sub, copied ? "Copied" : AgentCopyFeedback.title, #selector(copyForAgent), v)
            item.image = NSImage(systemSymbolName: copied ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)
            item.toolTip = copied ? "Copied" : AgentCopyFeedback.tip
            sub.addItem(.separator())
        }
        addItem(sub, "Open vault folder", #selector(openFolder), v)
        addItem(sub, "Open in Obsidian", #selector(openObsidian), v)
        addItem(sub, "Vault Settings…", #selector(openSettings), v)
        return sub
    }

    @objc func copyForAgent(_ sender: NSMenuItem) {
        let old = vault(sender)
        guard let v = store.activeVault(matching: old), let status = store.statuses[v.cfg.id],
              let event = VaultAgentEvent.current(v, status, failure: store.failures[v.cfg.id], busy: store.busy[v.cfg.id] != nil)
        else { return }
        _ = MainActor.assumeIsolated { agentCopy.copy(event, for: v, id: v.cfg.id) }
        sender.title = "Copied"
        sender.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        sender.toolTip = "Copied"
    }

    func snoozeMenu(_ v: Vault) -> NSMenu {
        let menu = NSMenu()
        for h in v.cfg.snoozeHours {
            addItem(menu, hoursLabel(h), #selector(snoozeFor), v).tag = Int((h * 60).rounded())
        }
        addItem(menu, "Custom…", #selector(snoozeCustom), v)
        addItem(menu, untilLabel(v.cfg), #selector(snoozeTomorrow), v)
        return menu
    }

    private func addFeedback(_ menu: NSMenu) {
        menu.addItem(withTitle: "Report a Bug…", action: #selector(reportBug), keyEquivalent: "").target = self
        let previewFeedback = menu.addItem(withTitle: "Show Feedback Prompt Now", action: #selector(previewFeedbackCard), keyEquivalent: "")
        previewFeedback.target = self
        previewFeedback.keyEquivalentModifierMask = .option // hold ⌥: preview the feedback card without recording an ask
        previewFeedback.isAlternate = true
        menu.addItem(withTitle: "Request a Feature…", action: #selector(requestFeature), keyEquivalent: "").target = self
    }

    private func addAbout(_ menu: NSMenu) {
        menu.addItem(withTitle: "About \(appName)", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Support on Ko-fi ☕", action: #selector(koFi), keyEquivalent: "").target = self
        let preview = menu.addItem(withTitle: "Show Support Prompt Now", action: #selector(previewSupport), keyEquivalent: "")
        preview.target = self
        preview.keyEquivalentModifierMask = .option // hold ⌥: preview the support card without recording an ask
        preview.isAlternate = true
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates) { return MainActor.assumeIsolated { Updates.canCheck } }
        return true
    }

    @objc func checkForUpdates() { MainActor.assumeIsolated { Updates.check() } }  // menu actions run on main

    /// Menu item whose action gets its vault back via representedObject.
    @discardableResult
    func addItem(_ menu: NSMenu, _ title: String, _ action: Selector, _ v: Vault) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = v
        return item
    }

    /// The menu bar while a window is open and AccessoryWindows has made us a regular app (MBX-15);
    /// its key equivalents also work while the app is an accessory: ⌘, ⌘W ⌘Q and the text-editing keys.
    func mainMenu() -> NSMenu {
        let main = NSMenu(), app = NSMenu(), services = NSMenu(title: "Services")
        let window = NSMenu(title: "Window"), help = NSMenu(title: "Help")
        func add(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ mask: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let item = m.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mask
            item.target = target
        }
        add(app, "About \(appName)", #selector(about), target: self)
        app.addItem(.separator())
        add(app, "Settings…", #selector(openSettings), ",", target: self)
        app.addItem(.separator())
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        app.addItem(.separator())
        add(app, "Hide \(appName)", #selector(NSApplication.hide(_:)), "h")
        add(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        add(app, "Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")
        add(window, "Close", #selector(NSWindow.performClose(_:)), "w")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        add(window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        addHistory(window)
        add(help, "\(appName) Help", #selector(openHelp), "?", target: self)

        let edit = NSMenu(title: "Edit")
        for (t, action, key) in [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
                                 ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                                 ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: t, action: action, keyEquivalent: key)
        }
        for (title, sub) in [(appName, app), ("Edit", edit), ("Window", window), ("Help", help)] {
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
        }
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        return main
    }

    @MainActor @objc func openSettings(_ sender: Any? = nil) {
        if let v = (sender as? NSMenuItem)?.representedObject as? Vault { return vaultSettings(v) }
        SettingsWindow.show()
        refreshDisplay()
    }

    @MainActor func vaultSettings(_ v: Vault) {
        store.selection = v.cfg.id
        SettingsWindow.show(vaultsTab: true)
        refreshDisplay()
    }

    private func closePanel() { MainActor.assumeIsolated { StatusPanel.shared.close() } }
    private func vault(_ sender: NSMenuItem) -> Vault { sender.representedObject as! Vault }

    // MARK: - What a vault's buttons and menu items do

    /// Commit or push off the main thread; the vault's card says so meanwhile. One at a time for a vault. A notice or an open menu
    /// can hold the vault as it was: use today's settings only if it still points at the same folder and state file.
    private func run(_ old: Vault, _ doing: (Vault) -> String, _ work: @escaping (Vault) -> Void) {
        guard let v = store.activeVault(matching: old), store.busy[v.cfg.id] == nil else { return }
        store.busy[v.cfg.id] = doing(v)
        DispatchQueue.global(qos: .userInitiated).async {
            work(v)
            DispatchQueue.main.async { store.busy[v.cfg.id] = nil; self.refreshDisplay() }
        }
    }

    /// Asks for the message first.
    @MainActor func commit(_ v: Vault) { promptCommit(v) }

    @MainActor func promptCommit(_ v: Vault, onShow: () -> Void = {}, stillCurrent: ((Vault) -> Bool)? = nil) {
        guard let msg = promptText(title: "Commit \(v.name) changes", message: "Commit message (empty: \"\(v.cfg.commitMessage)\"):", defaultValue: "", confirm: "Commit", fieldLabel: "Commit message", icon: "checkmark", onShow: onShow) else { return }
        if let stillCurrent {
            run(v, commitWords) { if stillCurrent($0) { cliCommit($0, msg) } }
        } else {
            commit(v, msg)
        }
    }

    func retryPushFromHistory(_ v: Vault, head: String) {
        run(v, { _ in "Pushing…" }) {
            guard let current = try? git($0, ["rev-parse", "--verify", "HEAD"]), VaultNotices.headRef(current) == head else { return }
            pushNow($0)
        }
    }

    func commit(_ v: Vault, _ msg: String) {
        run(v, commitWords) { cliCommit($0, msg) }
    }

    func push(_ v: Vault) { run(v, { _ in "Pushing…" }) { pushNow($0) } }

    // Snooze and skip write the state that a commit in progress writes too: ignored meanwhile.
    func skip(_ v: Vault) {
        guard store.busy[v.cfg.id] == nil else { return }
        cliSkip(v); refreshDisplay()
    }

    func showFolder(_ v: Vault) { NSWorkspace.shared.open(URL(fileURLWithPath: v.path)) }

    func showInObsidian(_ v: Vault) {
        if !v.cfg.obsidianVault.isEmpty,
           let name = v.cfg.obsidianVault.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
           let url = URL(string: "obsidian://open?vault=\(name)") {
            NSWorkspace.shared.open(url)
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Obsidian", v.path]
        try? p.run()
    }

    @MainActor @objc func commitAction(_ sender: NSMenuItem) { commit(vault(sender)) }

    @MainActor @objc func snoozeNotice(_ sender: NSMenuItem) {
        Notices.shared.snooze(vault(sender).cfg.id, for: TimeInterval(sender.tag))
    }

    @objc func snoozeFor(_ sender: NSMenuItem) {
        guard store.busy[vault(sender).cfg.id] == nil else { return }
        cliSnoozeHours(vault(sender), String(Double(sender.tag) / 60))
        refreshDisplay()
    }

    @MainActor @objc func snoozeCustom(_ sender: NSMenuItem) {
        let v = vault(sender)
        var message = "Snooze for how many hours?"
        var input = "3"
        // ask again until it is one positive number: cliSnoozeHours would turn "abc" into 1 hour and "0" into now
        while let text = promptText(title: "Snooze \(v.name)", message: message, defaultValue: input, confirm: "Snooze", fieldLabel: "Hours", icon: "clock") {
            if let hours = parseHours(text), hours.count == 1 {
                guard store.busy[v.cfg.id] == nil else { return }
                cliSnoozeHours(v, String(hours[0]))
                refreshDisplay()
                return
            }
            input = text
            message = "Enter hours, for example 0.5 or 3."
        }
    }

    @objc func snoozeTomorrow(_ sender: NSMenuItem) {
        guard store.busy[vault(sender).cfg.id] == nil else { return }
        cliSnoozeTomorrow(vault(sender)); refreshDisplay()
    }

    @objc func skipAction(_ sender: NSMenuItem) { skip(vault(sender)) }

    @objc func pushAction(_ sender: NSMenuItem) { push(vault(sender)) }

    @objc func openFolder(_ sender: NSMenuItem) { showFolder(vault(sender)) }

    @objc func openObsidian(_ sender: NSMenuItem) { showInObsidian(vault(sender)) }

    @MainActor @objc func about() { AboutWindow.show() }

    @objc func openHelp() { NSWorkspace.shared.open(repoURL.appendingPathComponent("wiki")) }

    @objc func koFi() { closePanel(); NSWorkspace.shared.open(koFiURL) }

    @objc func answerSupport(_ sender: NSMenuItem) {
        let answer: [SupportPromptState.Answer] = [.support, .snooze, .never]
        MainActor.assumeIsolated { SupportPanel.respond(answer[sender.tag]); SupportPanel.close() }
    }

    @MainActor @objc func reportBug() { FeedbackWindow.show(.bug) }

    @MainActor @objc func requestFeature() { FeedbackWindow.show(.feature) }

    @MainActor @objc func previewFeedbackCard() { closePanel(); FeedbackPrompt.present(record: false) }

    @objc func answerFeedback(_ sender: NSMenuItem) {
        let answer: [FeedbackPromptState.Answer] = [.report(.bug), .report(.feature), .notNow, .never]
        MainActor.assumeIsolated { FeedbackCardPanel.answer(answer[sender.tag]) }
    }

    @objc func previewSupport() { closePanel(); MainActor.assumeIsolated { SupportPrompt.present(record: false) } }

    @objc func quit() { NSApp.terminate(nil) }
}
