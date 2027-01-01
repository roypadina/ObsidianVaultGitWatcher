// Settings window: a sidebar of pages (General, Vaults; PadinaDesignSystem) in an AppKit window, SwiftUI inside.
// Every control edits `store.config` directly; ConfigStore saves config.json and the app
// re-applies it live (AppDelegate.applyConfig). Text that needs checking is held as a
// draft and only written once valid, with the problem shown under the field.
import OSLog
import AppKit
import PadinaDesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// Real windows from a menu-bar-only app (MBX-15): Dock icon and menu bar while one is open, back to
/// `.accessory` when the last one closes. The reminder's NSAlert can't become main, so it doesn't count.
@MainActor
final class AccessoryWindows: NSObject, NSWindowDelegate {
    static let shared = AccessoryWindows()
    static let log = Logger(subsystem: "com.roypadina.ObsidianVaultGitWatcher", category: "activation")

    func show(_ window: NSWindow, userAction: Bool = true) {
        StatusPanel.shared.close()
        SupportPrompt.interrupted()
        window.delegate = self
        NSApp.setActivationPolicy(.regular)
        // A user action forces it: on macOS 14+ the front app can refuse the activate() request (window opens behind).
        if userAction { NSApp.activate(ignoringOtherApps: true) } else { NSApp.activate() }
        window.makeKeyAndOrderFront(nil)
        if userAction { keepFront(window) }
    }

    /// shortcut: ~0.5 s after the .accessory → .regular switch macOS hands activation back to the previous app (traced:
    /// Settings behind Ghostex, no click). Take it back once, within 1.5 s of the show, and only if there was no click or key
    /// press anywhere since (asked of the window server when activation goes, so no event monitor can lose the race: a click in
    /// Edge stole focus back, traced); drop when macOS stops. nil = Sparkle's update window.
    func keepFront(_ window: NSWindow?) {
        let shown = Date()
        var done = false
        let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let elapsed = Date().timeIntervalSince(shown)
                let input = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
                    .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
                guard !done, elapsed < 1.5, input > elapsed, NSApp.activationPolicy() == .regular, window?.isVisible ?? true else { return }
                done = true
                Self.log.notice("keepFront: took activation back from \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-", privacy: .public) \(Int(elapsed * 1000)) ms after showing \(window?.title ?? "the update window", privacy: .public)")
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NotificationCenter.default.removeObserver(observer) }
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let others = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.canBecomeMain }
        if !others { NSApp.setActivationPolicy(.accessory) }
    }
}

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(vaultsTab: Bool = false, userAction: Bool = true) {
        if userAction && window?.isVisible != true { UsageData.count("settingsOpened") }  // not the first-run open, not a raise
        if vaultsTab { UserDefaults.standard.set("Vaults", forKey: SettingsRoot.pageKey) }  // an open window follows it
        let w = window ?? PDSettingsWindow.make(SettingsRoot(), width: 940, autosave: "SettingsWindow")  // 940: list beside editor
        window = w
        AccessoryWindows.shared.show(w, userAction: userAction)
    }
}

/// The pages; the open one is remembered.
struct SettingsRoot: View {
    static let pageKey = "settingsTab"
    @AppStorage(pageKey) private var page = "Vaults"

    var body: some View { SettingsPages(page: $page) }
}

struct SettingsPages: View {
    @Binding var page: String
    @StateObject private var drafts = SettingsDrafts()

    var body: some View {
        PDSettings([
            PDSettingsPage("General", symbol: "gearshape") { GeneralPane() },
            PDSettingsPage("Vaults", symbol: "folder") { VaultsPane() },
        ], selection: $page)
        .environmentObject(store)
        .environmentObject(drafts)
        .fontDesign(.rounded)
        .environment(\.pdTheme, Theme.look)
    }
}

/// What is typed but not saved (it isn't valid), and the Export / Import result. A page is built anew each time it opens,
/// so this lives with the window.
@MainActor
final class SettingsDrafts: ObservableObject {
    @Published var text: [String: String] = [:]
    @Published var ignore: [String: [String]] = [:]
    @Published var note: (text: String, isError: Bool)?
}

// MARK: - General

struct GeneralPane: View {
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var drafts: SettingsDrafts
    @SwiftUI.State private var usageData = UsageData.enabled

    var body: some View {
        PDPane {
            if let error = store.loadError {
                PDGroup { PDBlock { PDProblem(error) } }
            }
            PDGroup("Startup") { LaunchAtLoginToggle() }
            PDGroup("Menu bar") {
                PDPicker("Show the icon", selection: $store.config.menuBarIcon) {
                    Text("Always").tag(IconMode.always)
                    Text("Only when a vault needs attention").tag(IconMode.whenNeeded)
                }
                PDToggle("Show the number of uncommitted files", isOn: $store.config.showFileCount)
                if store.config.menuBarIcon == .whenNeeded {
                    LineNote("While the icon is hidden, open the app again (from Finder or Spotlight) to get back to Settings.")
                }
            }
            PDGroup("Notifications") {
                NoticeDaysSetting(days: store.config.historyDays, countOlder: {
                    store.notices.history.count(olderThanDays: $0)
                }, apply: { days in
                    if days < store.config.historyDays {
                        do { try store.notices.history.trim(days: days) }
                        catch { return "Could not trim the notification history. \(error.localizedDescription)" }
                    }
                    store.config.historyDays = days
                    return nil
                })
            }
            PDGroup("Log") {
                PDLine("Log file") { PathText(path: store.config.logFile) }
                buttonRow {
                    Button("Change…", action: chooseLog).pdButton(small: true, tip: "Write the log to another file")
                    Button("Show in Finder") { reveal(expand(store.config.logFile)) }.pdButton(small: true, tip: "Show the log file in Finder")
                    Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: expand(store.config.logFile))) }.pdButton(small: true, tip: "Open the log file")
                }
            }
            PDGroup("Configuration") {
                PDLine("Config file") { PathText(path: store.path) }
                buttonRow {
                    Button("Show in Finder") { reveal(store.path) }.pdButton(small: true, tip: "Show config.json in Finder")
                    Button("Export…", action: exportConfig).pdButton(small: true, tip: "Save a copy of your settings")
                    Button("Import…", action: importConfig).pdButton(small: true, tip: "Replace your settings with a saved copy")
                }
                if let note = drafts.note { PDBlock { if note.isError { PDProblem(note.text) } else { PDDone(note.text) } } }
            }
            if !UsageData.endpoint().isEmpty {  // builds without a relay send nothing, so no switch either
                PDGroup("Usage Data") {
                    PDToggle("Share anonymous usage data", isOn: $usageData)
                        .onChange(of: usageData) { UsageData.enabled = usageData }
                    LineNote("Once a day: app version, macOS version, how the app was installed, its update settings, which features are on, counts such as reminders shown, launches and Settings opened, and which of my other apps are installed, with a random ID that isn't tied to you or your Mac. Never vault names, paths or remote URLs. Turning this off deletes the ID.")
                }
            }
            PDGroup("About") {
                PDBlock {
                    HStack(spacing: 12) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 56, height: 56)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(appName).font(PDType.title)
                            Text("Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"))
                                .foregroundStyle(Theme.look.secondaryInk)
                        }
                        Spacer()
                    }
                }
                buttonRow {
                    Button("About \(appName)…") { AboutWindow.show() }.pdButton(small: true, tip: "Version, links and license")
                    Button("Welcome Guide…") { WelcomeWindow.show() }.pdButton(small: true, tip: "Show the first-launch window again")
                    Button("Support on Ko-fi ☕") { NSWorkspace.shared.open(koFiURL) }.pdButton(.filled, small: true, tip: "Open Ko-fi in the browser")
                }
            }
            UpdateSettingsGroup(notice: Updates.notice)
        }
        .onAppear { usageData = UsageData.enabled }
    }

    private func buttonRow(@ViewBuilder _ buttons: () -> some View) -> some View {
        let row = HStack(spacing: PDSpace.gap) { Spacer(minLength: 0); buttons() }
        return PDBlock { row }
    }

    func chooseLog() {
        let panel = NSSavePanel()
        let current = URL(fileURLWithPath: expand(store.config.logFile))
        panel.directoryURL = current.deletingLastPathComponent()
        panel.nameFieldStringValue = current.lastPathComponent
        panel.prompt = "Use"
        panel.message = "Choose where the app writes its log."
        if panel.runModal() == .OK, let url = panel.url { store.config.logFile = abbreviate(url.path) }
    }

    func exportConfig() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ObsidianVaultGitWatcher-config.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = store.exportData() else { return }
        do {
            try data.write(to: url, options: .atomic)
            drafts.note = ("Exported \(store.config.vaults.count) vault(s) to \(abbreviate(url.path)).", false)
        } catch {
            drafts.note = ("Export failed: \(error.localizedDescription)", true)
        }
    }

    func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let c = try parseConfig(try Data(contentsOf: url))
            let alert = NSAlert()
            alert.messageText = "Replace your settings with “\(url.lastPathComponent)”?"
            alert.informativeText = "Its \(c.vaults.count) vault(s) replace the \(store.config.vaults.count) you have now. "
                + "Vault folders are not touched. The current config is kept as config.json.bak."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            store.importConfig(c)
            drafts.note = ("Imported \(c.vaults.count) vault(s) from \(url.lastPathComponent).", false)
        } catch {
            drafts.note = ("Can't import \(url.lastPathComponent): \(error)", true)
        }
    }
}

/// Settings > General and the welcome window: the LaunchAgent switch (not SMAppService: KeepAlive restarts after a crash).
/// The switch and its help, for a `PDGroup`.
struct LaunchAtLoginToggle: View {
    var preview: Bool?
    @SwiftUI.State private var launchAtLogin = false

    var body: some View {
        PDToggle("Launch at login", isOn: Binding(get: { preview ?? launchAtLogin }, set: {
            LaunchAgent.setEnabled($0)
            launchAtLogin = LaunchAgent.isEnabled
        }))
        // Process.waitUntilExit spins the run loop: never call it while SwiftUI is updating
        .task {
            guard preview == nil else { return }
            launchAtLogin = await Task.detached { LaunchAgent.isEnabled }.value
        }
        LineNote("Starts the app when you log in and restarts it if it crashes. Quit stops it until the next login.")
    }
}

/// Start at login = a LaunchAgent plist in ~/Library/LaunchAgents (install.sh writes the
/// same one). launchd loads it at the next login: turning it on never starts a second copy
/// now, turning it off never stops this one. KeepAlive only after a crash, so Quit quits.
enum LaunchAgent {
    static let label = "com.roypadina.obsidian-vault-git-watcher"
    static var plistPath: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistPath) }
    static var isEnabled: Bool {
        guard isInstalled else { return false }
        let out = launchctl(["print-disabled", "gui/\(getuid())"])
        return !out.contains("\"\(label)\" => disabled") && !out.contains("\"\(label)\" => true")
    }

    static func setEnabled(_ on: Bool) {
        guard on else {
            try? FileManager.default.removeItem(atPath: plistPath)
            logLine("Launch at login off")
            return
        }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [Bundle.main.executablePath ?? "/Applications/ObsidianVaultGitWatcher.app/Contents/MacOS/ObsidianVaultGitWatcher"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
        ]
        do {
            try FileManager.default.createDirectory(atPath: (plistPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: plistPath), options: .atomic)
            _ = launchctl(["enable", "gui/\(getuid())/\(label)"]) // clears an old "disabled" override
            logLine("Launch at login on")
        } catch {
            logLine("Can't write \(plistPath): \(error)")
        }
    }

    private static func launchctl(_ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// MARK: - Vaults

struct VaultsPane: View {
    @EnvironmentObject var store: ConfigStore
    @SwiftUI.State private var removing: VaultConfig?
    @SwiftUI.State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            if let error = store.loadError {
                PDProblem(error).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 8)
            }
            panes
        }
        .font(PDType.font(13)).foregroundStyle(Theme.look.ink).tint(Theme.look.accent)
        .onAppear { if selected == nil { store.selection = store.config.vaults.first?.id } }
        .alert("Remove “\(removing?.displayName ?? "")”?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { v in
            Button("Remove", role: .destructive) { store.remove(v.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The app stops watching this folder and forgets its reminder state. The folder and its git history are not touched.")
        }
        .alert("Can't use this folder", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    /// The list of vaults, and the settings of the chosen one.
    var panes: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $store.selection) {
                    ForEach(store.config.vaults) { v in
                        VaultRow(vault: v, status: store.statuses[v.id], enabled: binding(v.id).enabled)
                            .pdItem(selected: v.id == store.selection, rowHeight: 50).tag(v.id)
                    }
                    .onMove { store.config.vaults.move(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).padding(.top, 5)
                .onDeleteCommand { removing = selected }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first, let v = store.vaultConfig(id) { contextMenu(v) }
                }
                PDAddRemove(addTip: "Add a vault", removeTip: "Remove the selected vault", add: add,
                            remove: selected == nil ? nil : { removing = selected })
            }
            .background(Theme.look.soft).clipShape(RoundedRectangle(cornerRadius: PDRadius.inner, style: .continuous))
            .frame(width: 220).padding(.leading, 20).padding(.top, 4).padding(.bottom, 18)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var selected: VaultConfig? { store.selection.flatMap(store.vaultConfig) }

    @ViewBuilder var detail: some View {
        if let v = selected {
            VaultDetail(vault: binding(v.id), status: store.statuses[v.id], changeFolder: { changeFolder(v.id) })
                .id("\(v.id)-\(store.generation)") // fresh drafts per vault and after an outside reload
        } else {
            PDPane {
                PDGroup {
                    PDNothing((store.config.vaults.isEmpty ? "No vaults yet" : "No vault selected")
                              + "\nAdd an Obsidian vault, or any git repository with a remote, to get a reminder when it has changes that aren't committed and pushed.",
                              symbol: "folder.badge.plus") {
                        Button("Add Vault…", action: add).pdButton(.filled, tip: "Choose a vault folder")
                    }
                }
            }
        }
    }

    @ViewBuilder func contextMenu(_ v: VaultConfig) -> some View {
        let i = store.config.vaults.firstIndex { $0.id == v.id } ?? 0
        Button("Show in Finder") { reveal(expand(v.path)) }
        Button("Move Up") { store.config.vaults.swapAt(i, i - 1) }.disabled(i == 0)
        Button("Move Down") { store.config.vaults.swapAt(i, i + 1) }.disabled(i == store.config.vaults.count - 1)
        Divider()
        Button("Remove…") { removing = v }
    }

    /// Edits the vault with this id, wherever it is in the list (safe if it's removed meanwhile).
    func binding(_ id: UUID) -> Binding<VaultConfig> {
        Binding(get: { store.vaultConfig(id) ?? VaultConfig(path: "") },
                set: { v in if let i = store.config.vaults.firstIndex(where: { $0.id == id }) { store.config.vaults[i] = v } })
    }

    func add() {
        guard let p = pickFolder(prompt: "Add Vault") else { return }
        switch store.addVault(p) {
        case .success(let id): store.selection = id
        case .failure(let e): problem = e.description
        }
    }

    func changeFolder(_ id: UUID) {
        guard let p = pickFolder(prompt: "Use Folder") else { return }
        if let e = store.changeFolder(id, to: p) { problem = e.description }
    }

    func pickFolder(prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = "Choose a vault folder. It must be a git repository with a remote."
        let obsidian = NSHomeDirectory() + "/Obsidian"
        if FileManager.default.fileExists(atPath: obsidian) { panel.directoryURL = URL(fileURLWithPath: obsidian) }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

struct VaultRow: View {
    let vault: VaultConfig
    let status: Status?
    @Binding var enabled: Bool

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Watch \(vault.displayName)", isOn: $enabled)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .tint(Theme.controls)
            VStack(alignment: .leading, spacing: 2) {
                Text(vault.displayName)
                    .foregroundStyle(enabled ? Theme.look.ink : Theme.look.secondaryInk)
                Text(status.map(statusText) ?? "Checking…")
                    .font(PDType.font(11))
                    .foregroundStyle(status?.state == "error" ? Theme.look.tone(.fix).ink : Theme.look.secondaryInk)
                    .lineLimit(2)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            StatusIcon(state: status?.state)
        }
    }
}

struct StatusIcon: View {
    @Environment(\.backgroundProminence) private var prominence
    let state: String?
    var body: some View {
        let color: Color = switch state {
        case "clean": .green
        case "pending": .orange
        case "snoozed": .blue
        case "error": .red
        default: .secondary
        }
        Image(systemName: symbolName(for: state ?? "clean"))
            .foregroundStyle(prominence == .increased ? .primary : color)
            .opacity(state == nil ? 0 : 1)
            .accessibilityHidden(true) // the status text next to it says the same
    }
}

struct VaultDetail: View {
    @EnvironmentObject var store: ConfigStore
    @Binding var vault: VaultConfig
    let status: Status?
    let changeFolder: () -> Void
    @SwiftUI.State private var remotes: [String]?

    var folderName: String { (expand(vault.path) as NSString).lastPathComponent }

    var body: some View {
        let owner = "\(vault.id)-\(store.generation)"
        PDPane {
            PDGroup {
                PDBlock {
                    HStack(spacing: 10) {
                        StatusIcon(state: status?.state).font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vault.displayName).font(PDType.title)
                            Text(status.map(statusText) ?? "Checking…")
                                .foregroundStyle(status?.state == "error" ? Theme.look.tone(.fix).ink : Theme.look.secondaryInk)
                        }
                        Spacer()
                        Toggle("Watch this vault", isOn: $vault.enabled)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .help(vault.enabled ? "Watching this vault" : "Not watching this vault")
                    }
                }
            }
            PDGroup("Vault") {
                PDField("Name", text: $vault.name, prompt: folderName)
                PDLine("Folder") {
                    HStack(spacing: PDSpace.gap) {
                        PathText(path: vault.path)
                        Button("Show in Finder") { reveal(expand(vault.path)) }.pdButton(small: true, tip: "Show the vault folder in Finder")
                        Button("Change…", action: changeFolder).pdButton(small: true, tip: "Watch another folder instead")
                    }
                }
                PDField("Obsidian vault name", text: $vault.obsidianVault, prompt: folderName)
                LineNote("Used by Open in Obsidian. Leave it empty to open the folder with the Obsidian app.")
            }
            PDGroup("Reminders") {
                PDLine("Remind after") {
                    HStack(spacing: 6) {
                        TextField("Quiet minutes", value: quietMinutes, format: .number)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .pdField(width: 52)
                        Stepper("Quiet minutes", value: quietMinutes, in: 1...1440, step: 5).labelsHidden()
                        Text("minutes without changes")
                    }
                }
                PDLine("Daily reminder at") {
                    DatePicker("Daily reminder at", selection: reminderTime, displayedComponents: .hourAndMinute).labelsHidden()
                }
                PDLine("On") { DayPicker(days: $vault.reminderDays) }
                LineNote("A dismissed reminder comes back at this time. On other days, reminders wait for the next reminder day.")
                PDPicker("Remind with", selection: $vault.notify) {
                    Text("A dialog").tag(NotifyStyle.dialog)
                    Text("A notification banner").tag(NotifyStyle.banner)
                }
                CheckedField(title: "Snooze options (hours)", prompt: "1, 3", owner: owner, value: snoozeText) {
                    parseHours($0) == nil ? "Enter hours separated by commas, for example 1, 3 or 0.5" : nil
                }
                LineNote("Offered in the reminder dialog and the menu, followed by “\(untilLabel(vault))”.")
            }
            PDGroup("Commit") {
                CheckedField(title: "Message", prompt: "Vault update {date}", owner: owner, value: $vault.commitMessage) {
                    $0.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter a message" : nil
                }
                LineNote("Used when you leave the commit message empty. Tokens: {date} {time} {files} {vault}. "
                    + "Right now: “\(expandTemplate(vault.commitMessage, Vault(path: expand(vault.path), statePath: "", cfg: vault), files: status?.files ?? 0))”")
                PDLine("Stage") {
                    Picker("Stage", selection: $vault.stage) {
                        Text("All changes, including new files (git add -A)").tag(StageMode.all)
                        Text("Only files git already tracks (git add -u)").tag(StageMode.tracked)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .tint(Theme.controls)
                }
                IgnoreEditor(entries: $vault.ignore, owner: owner)
            }
            PDGroup("Push") {
                PDToggle("Push after committing", isOn: $vault.push)
                CheckedField(title: "Remote", prompt: "upstream", owner: owner, value: $vault.remote, check: remoteProblem)
                    .disabled(!vault.push)
                CheckedField(title: "Branch", prompt: "upstream", owner: owner, value: $vault.branch, check: refNameProblem)
                    .disabled(!vault.push)
                LineNote("Leave both empty to push to the current branch's upstream.")
            }
        }
        .task { // off the main thread: Process.waitUntilExit spins the run loop
            let path = expand(vault.path)
            remotes = await Task.detached { (try? git(Vault(path: path, statePath: ""), ["remote"]))?.split(separator: "\n").map(String.init) }.value
        }
    }

    var quietMinutes: Binding<Int> {
        Binding(get: { vault.quietMinutes }, set: { vault.quietMinutes = min(max($0, 1), 1440) })
    }

    var reminderTime: Binding<Date> {
        Binding(get: {
            let (h, m) = parseTime(vault.reminderTime) ?? (10, 0)
            return Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            vault.reminderTime = String(format: "%02d:%02d", c.hour ?? 10, c.minute ?? 0)
        })
    }

    var snoozeText: Binding<String> {
        Binding(get: { vault.snoozeHours.map(formatHours).joined(separator: ", ") },
                set: { vault.snoozeHours = parseHours($0) ?? vault.snoozeHours })
    }

    func remoteProblem(_ s: String) -> String? {
        if let e = refNameProblem(s) { return e }
        guard !s.isEmpty, let remotes, !remotes.contains(s) else { return nil }
        return "This repository has no remote named “\(s)”" + (remotes.isEmpty ? "" : " (it has \(remotes.joined(separator: ", ")))")
    }
}

/// Seven day buttons in the user's week order; filled = reminders on that day.
struct DayPicker: View {
    @Binding var days: [Int]

    var body: some View {
        let cal = Calendar.current
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { k in
                let day = (cal.firstWeekday - 1 + k) % 7 + 1
                let on = days.contains(day)
                let button = Button(cal.shortStandaloneWeekdaySymbols[day - 1]) {
                    let new = on ? days.filter { $0 != day } : (days + [day]).sorted()
                    if !new.isEmpty { days = new } // at least one day stays on
                }
                .help(cal.standaloneWeekdaySymbols[day - 1])
                .accessibilityLabel(cal.standaloneWeekdaySymbols[day - 1])
                .accessibilityValue(on ? "on" : "off")
                .accessibilityAddTraits(on ? .isSelected : [])
                if on { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
            }
        }
        .controlSize(.small)
        .tint(Theme.controls) // the system's filled button keeps white words in dark mode
    }
}

/// A text field whose value is only saved while `check` finds nothing wrong. `owner`: whose draft it is.
struct CheckedField: View {
    let title: String
    let prompt: String
    let owner: String
    @Binding var value: String
    let check: (String) -> String?
    @EnvironmentObject private var drafts: SettingsDrafts

    var body: some View {
        let key = "\(owner)/\(title)"
        PDField(title, text: Binding(get: { drafts.text[key] ?? value }, set: { new in
            drafts.text[key] = new
            if check(new) == nil { value = new }
        }), prompt: prompt, problem: check(drafts.text[key] ?? value) ?? "")
        .onDisappear { if let d = drafts.text[key], check(d) == nil { drafts.text[key] = nil } } // saved: show the saved form next time
    }
}

struct IgnoreEditor: View {
    @Binding var entries: [String]
    let owner: String
    @EnvironmentObject private var drafts: SettingsDrafts

    var body: some View {
        let rows = drafts.ignore[owner] ?? entries
        PDLine("Ignored paths") {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(rows.indices, id: \.self) { i in
                    HStack {
                        TextField("Ignored path \(i + 1)", text: Binding(get: { current.indices.contains(i) ? current[i] : "" },
                                                                        set: { update(i, $0) }),
                                  prompt: Theme.look.example("folder or *.glob"))
                        .labelsHidden()
                        .pdField(width: 240)
                        Button { remove(i) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove this path")
                            .accessibilityLabel("Remove ignored path \(rows[i])")
                    }
                    if let e = ignoreProblem(rows[i]) { PDProblem(e) }
                }
                Button { drafts.ignore[owner] = rows + [""] } label: { Label("Add Path", systemImage: "plus") }
                    .pdButton(small: true, tip: "One more folder or pattern to ignore")
            }
        }
        .onDisappear { // nothing unsaved (no empty or wrong row): show the saved list next time
            if let d = drafts.ignore[owner], d.allSatisfy({ !$0.isEmpty && ignoreProblem($0) == nil }) { drafts.ignore[owner] = nil }
        }
        LineNote("Relative to the vault folder; * and ** wildcards work. Changes under these paths never trigger a reminder and are never committed.")
    }

    private var current: [String] { drafts.ignore[owner] ?? entries }

    func update(_ i: Int, _ s: String) {
        var d = current
        guard d.indices.contains(i) else { return }
        d[i] = s
        commit(d)
    }

    func remove(_ i: Int) {
        var d = current
        guard d.indices.contains(i) else { return }
        d.remove(at: i)
        commit(d)
    }

    func commit(_ d: [String]) {
        drafts.ignore[owner] = d
        if d.allSatisfy({ ignoreProblem($0) == nil }) { entries = d.filter { !$0.isEmpty } }
    }
}

// MARK: - small pieces

/// A few words under the setting above, all of them (a group's own caption folds after two lines).
struct LineNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).font(PDType.font(11.5)).foregroundStyle(Theme.look.secondaryInk).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 8)
    }
}

struct PathText: View {
    let path: String
    var body: some View {
        Text(abbreviate(expand(path)))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .help(expand(path))
    }
}

func reveal(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}

/// Debug (--snapshots DIR): README/wiki images, light and dark, rendered in windows that
/// are never put on screen: the panel in its states, the notices, the dialogs (for the first
/// vault), both Settings panes, About, Welcome and the menu bar icon states.
func snapshotSettings(to dir: String) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    if let icon = Bundle.main.image(forResource: "AppIcon") { app.applicationIconImage = icon } // not loaded without a Dock presence
    store.statuses = Dictionary(store.vaults.map { ($0.cfg.id, currentStatus($0)) }, uniquingKeysWith: { a, _ in a })
    store.selection = store.config.vaults.first?.id
    let window = CGSize(width: 940, height: 660)
    var shots: [(name: String, view: AnyView, size: CGSize?)] = [
        ("general", AnyView(SettingsPages(page: .constant("General"))), window), ("vaults", AnyView(SettingsPages(page: .constant("Vaults"))), window),
        ("about", AnyView(AboutView()), nil), ("welcome", AnyView(WelcomeView(onOpenSettings: {}, onDone: {})), nil),
    ]
    shots += MainActor.assumeIsolated { lookShots() + vaultHistoryShots() }
    if ProcessInfo.processInfo.environment["RENDER_FEEDBACK"] == "1" {  // dev: the card + form renders, and Settings with its Usage Data section (needs a FEEDBACK_ENDPOINT build)
        MainActor.assumeIsolated { FeedbackPrompt.configure() }
        shots += MainActor.assumeIsolated { feedbackShots() }
    }
    var jobs: [(String, AnyView, CGSize?, NSAppearance.Name)] = []
    for shot in shots { jobs += [("\(shot.name)-light", shot.view, shot.size, .aqua), ("\(shot.name)-dark", shot.view, shot.size, .darkAqua)] }
    shots.removeAll()
    var windows: [NSWindow] = []

    func write(_ view: NSView, _ name: String) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
              let out = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // flatten onto the window background: a window's own background isn't part of its views
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        (view.window?.appearance ?? view.effectiveAppearance).performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: rep.size).fill()
        }
        rep.draw(in: NSRect(origin: .zero, size: rep.size))
        NSGraphicsContext.restoreGraphicsState()
        try? out.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func extras() {
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                // menu bar states: template glyphs tinted like the menu bar draws them
                let states = ["clean", "pending", "error", "snoozed", "skipped"]
                let strip = NSImage(size: NSSize(width: 18 * states.count + 14 * (states.count + 1), height: 30), flipped: false) { rect in
                    (mode == "light" ? NSColor(white: 0.93, alpha: 1) : NSColor(white: 0.17, alpha: 1)).setFill()
                    rect.fill()
                    for (k, st) in states.enumerated() {
                        let r = NSRect(x: 14 + k * 32, y: 6, width: 18, height: 18)
                        let tinted = NSImage(size: r.size, flipped: false) { b in
                            menuBarImage(for: st).draw(in: b)
                            (mode == "light" ? NSColor.black : NSColor.white).setFill()
                            b.fill(using: .sourceAtop)
                            return true
                        }
                        tinted.draw(in: r)
                    }
                    return true
                }
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(strip.size.width) * 4, pixelsHigh: Int(strip.size.height) * 4,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = strip.size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                strip.draw(in: NSRect(origin: .zero, size: strip.size))
                NSGraphicsContext.restoreGraphicsState()
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/menubar-\(mode).png"))
            }
        }
    }

    /// Sharp pictures, whatever screen is attached.
    final class ShotWindow: NSWindow { override var backingScaleFactor: CGFloat { 2 } }

    for (_, view, size, appearance) in jobs {
        let host = NSHostingView(rootView: view.environmentObject(store))
        let w = ShotWindow(contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: appearance)
        w.contentView = host
        windows.append(w)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { // let SwiftUI lay out and run onAppear/task
        for (job, w) in zip(jobs, windows) { write(w.contentView!, job.0) }
        extras()
        print("wrote PNGs to \(dir)")
        exit(0)
    }
    app.run()
}

/// The panel, the notices and the dialogs with made-up vaults (and the first configured one).
@MainActor func lookShots() -> [(name: String, view: AnyView, size: CGSize?)] {
    /// A panel over its own config, in a temporary file.
    func panel(_ vaults: [(String, Status?)], room: CGFloat = 800, cursor: Int? = nil, change: (ConfigStore, [UUID]) -> Void = { _, _ in }) -> AnyView {
        let demo = ConfigStore(path: NSTemporaryDirectory() + "ovgw-shots-\(UUID().uuidString)/config.json")
        demo.config.vaults = vaults.map { VaultConfig(path: "~/Vaults/\($0.0)") }
        let ids = demo.config.vaults.map(\.id)
        demo.statuses = Dictionary(uniqueKeysWithValues: zip(ids, vaults.map(\.1)).compactMap { id, s in s.map { (id, $0) } })
        demo.checkedAt = Date()
        change(demo, ids)
        return AnyView(PanelView(app: nil, room: room, cursor: cursor.map { ids[$0] }).environmentObject(demo))
    }
    func ago(_ hours: Double) -> Date { Date(timeIntervalSinceNow: -hours * 3600) }
    let clean = Status(lastCommit: ago(3), lastPush: ago(3)), changed = Status(state: "pending", files: 3, lastCommit: ago(26), lastPush: ago(26))
    let ahead = Status(state: "error", unpushed: 2, error: "2 commits not pushed", lastCommit: ago(5), lastPush: ago(72))
    let snoozed = Status(state: "snoozed", files: 1, due: isoString(nextDaily(Date())), lastCommit: ago(49), lastPush: ago(49))
    let failure = VaultFailure(ofCommit: false, plain: plainGitError("could not resolve host"), details: "fatal: unable to access 'https://git.example.com/me/recipes.git/': Could not resolve host: git.example.com")
    let v = store.active.first ?? Vault(path: NSHomeDirectory() + "/Vaults/Notes", statePath: ""), other = Vault(path: "/x/Recipes", statePath: "b"), third = Vault(path: "/x/Garden", statePath: "c")
    let many = (1...9).map { ("Vault \($0)", $0 % 3 == 0 ? changed : clean) as (String, Status?) }
    func notice(_ items: [Notices.Item], open: Bool = false) -> AnyView {
        let block = PDNoticeBlock(compact: true)
        return AnyView(Notices.view(items, block: block, open: open))
    }
    let committed = Notices.Item(.committed("Weekly review", pushed: true), v), failed = Notices.Item(.pushFailed(failure, justCommitted: true), other)
    let input = DialogInput(), message = DialogInput()
    message.text = "Weekly review"
    let changes = "Modified: Welcome.md\nModified: Meeting notes.md\nNew: Daily/"
    func dialog(_ view: some View) -> AnyView { AnyView(view.sharedLook().environment(\.pdFloats, .system)) }
    return [
        ("panel", panel([("Notes", changed), ("Recipes", ahead), ("Garden", snoozed), ("Journal", clean)]), nil),
        ("panel-clear", panel([("Notes", clean), ("Journal", clean)]), nil),
        ("panel-trouble", panel([("Recipes", ahead), ("A vault with quite a long name that never fits on one line", changed), ("Old notes", Status(state: "error", error: "Folder not found")),
                                 ("Sketches", Status(noRemoteBranch: true, lastCommit: ago(400))), ("יומן", Status(state: "skipped", files: 2, lastCommit: ago(30), lastPush: ago(30)))], room: 1100, cursor: 1) {
            $0.failures[$1[0]] = failure
            $0.busy[$1[1]] = "Committing and pushing…"
        }, nil),
        ("panel-both", panel([("Notes", Status(state: "pending", files: 12, unpushed: 3, lastCommit: ago(0), lastPush: ago(200)))]), nil),
        ("panel-many", panel(many, room: 640), CGSize(width: PanelView.width, height: 640)),
        ("panel-empty", panel([]), nil),
        ("panel-first", panel([("Notes", nil), ("Journal", nil)]) { s, _ in s.checkedAt = nil }, nil),
        ("notice-done", notice([committed]), nil), ("notice-done-open", notice([committed], open: true), nil), ("notice-failed", notice([failed]), nil),
        ("notice-reminder", notice([Notices.Item(.reminder(files: 3), v)]), nil), ("notice-group", notice([failed, committed, Notices.Item(.reminder(files: 1), third)]), nil),
        ("dialog", dialog(ReminderView(vault: v, changes: changes, choices: snoozeChoices(v).map(\.title), files: 3, input: input)), nil),
        ("dialog-long", dialog(ReminderView(vault: v, changes: (1...15).map { "Modified: Projects/2026/A rather long folder name/Note number \($0).md" }.joined(separator: "\n") + "\n… and 7 more", choices: ["1 hour"], files: 22, input: message)), nil),
        ("prompt", dialog(PromptView(title: "Commit \(v.name) changes", message: "Commit message (empty: \"\(v.cfg.commitMessage)\"):", confirm: "Commit", fieldLabel: "Commit message", icon: "checkmark", input: message)), nil),
    ]
}
