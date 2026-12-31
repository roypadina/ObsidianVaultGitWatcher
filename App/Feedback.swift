// Report a Bug / Request a Feature and the anonymous usage data, wired to this app (the kit itself is
// FeedbackKit.swift, FeedbackCard.swift, UsageData.swift: copies of MeetAlert's, unchanged). The feedback card
// is the Ko-fi card's twin: same settled moment (SupportPrompt.maybeShow), feedback first, the two ≥ 14 days apart.
import AppKit
import SwiftUI

@MainActor
enum FeedbackPrompt {
    private static let stateKey = "feedbackPrompt"
    private(set) static var showing = false  // mirrored in the status menu: the card never takes keyboard focus
    private static var defaults: UserDefaults { .standard }
    private static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    private static var state: FeedbackPromptState {
        get { defaults.data(forKey: stateKey).flatMap { try? JSONDecoder().decode(FeedbackPromptState.self, from: $0) } ?? FeedbackPromptState() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: stateKey) }
    }

    /// Launch: tell the kit who we are. Nothing is sent without a relay compiled into the build.
    static func configure() {
        FeedbackWindow.app = FeedbackApp(
            name: appName, slug: "obsidianvaultgitwatcher", repo: "roypadina/ObsidianVaultGitWatcher",
            diagnostics: { diagnostics() },
            recentLog: { recentLog() },
            present: { AccessoryWindows.shared.show($0) },
            supporterNote: "Tipped on Ko-fi? Add your Ko-fi name and your request goes to the front of my queue.",
            onBugSent: { state.recordBugSent(now: Date(), appVersion: appVersion) })
        UsageData.slug = "obsidianvaultgitwatcher"
        UsageData.endpoint = { FeedbackWindow.app.endpoint }
        UsageData.start()
    }

    /// Facts for a bug report: counts and states only. Never a vault name, path or remote.
    static func diagnostics() -> [String] {
        let git = switch try? gitExecutable() {
        case let p? where p.hasPrefix("/opt/homebrew") || p.hasPrefix("/usr/local"): "Homebrew"
        case .some: "Xcode tools"
        case nil: "not found"
        }
        return ["Vaults: \(store.active.count) watched of \(store.vaults.count)",
                "Launch at login: \(LaunchAgent.isInstalled ? "on" : "off")",
                "git: \(git)"]
    }

    /// The last lines of the log, cut down to what is safe to publish: see `redactedLogLine`.
    static func recentLog(lines: Int = 30) -> [String] {
        guard let text = try? String(contentsOfFile: expand(store.config.logFile), encoding: .utf8) else { return [] }
        return Array(text.split(separator: "\n").suffix(300).compactMap { redactedLogLine(String($0)) }.suffix(lines))
    }

    /// A log line becomes a fixed phrase or nothing. Log lines carry vault names, and git errors carry
    /// paths and remote URLs, so no free text survives: only the timestamp and the kind of event.
    nonisolated static func redactedLogLine(_ line: String) -> String? {
        guard let stamp = line.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d "#, options: .regularExpression) else { return nil }
        let rest = String(line[stamp.upperBound...])
        func matches(_ pattern: String) -> Bool { rest.range(of: pattern, options: .regularExpression) != nil }
        let event: String
        if matches(#"^Started, watching \d+ of \d+ vaults$"#) || matches(#"^Launch at login (on|off)$"#) { event = rest }
        else if let r = rest.range(of: #": reminder (banner|dialog), \d+ files$"#, options: .regularExpression) { event = String(rest[r].dropFirst(2)) }
        else if let r = rest.range(of: #": (push|commit) failed: "#, options: .regularExpression) { event = String(rest[r].dropFirst(2).prefix { $0 != ":" }) }
        else if matches(#"^Reloaded "#) { event = "Reloaded the config file" }  // last: a vault named "Reloaded …" has its own lines above
        else { return nil }
        return String(line[stamp]) + event
    }

    /// Called from SupportPrompt.maybeShow once its shared "settled" guards passed. true = the card went up.
    static func maybeShow(now: Date, installDate: Date, uses: Int, supportShownAt: Date?) -> Bool {
        guard state.mayAsk(now: now, installDate: installDate, uses: uses, otherCardShownAt: supportShownAt) else { return false }
        state.recordShown(now)
        present()
        return true
    }

    /// Ko-fi side of the pairing: no tip card within 14 days of this one, nor while a sent bug is unfixed.
    static func mayShowSupport(now: Date, appVersion: String) -> Bool {
        if let shown = state.shownAt.max(), now < shown.addingTimeInterval(14 * FeedbackPromptState.day) { return false }
        return !state.holdsSupportAsk(now: now, appVersion: appVersion)
    }

    /// `record: false` = the ⌥ menu preview: the real card, but the ask bookkeeping stays untouched.
    static func present(record: Bool = true) {
        guard !showing, !SupportPrompt.showing else { return }
        showing = true
        FeedbackCardPanel.show(appName: appName, accent: Theme.calm, onAccent: Theme.onSignal, hasRelay: !FeedbackWindow.app.endpoint.isEmpty,
                               giveUp: { SupportPrompt.idleSeconds() > 120 || SupportPrompt.micInUse() },
                               onAnswer: { answer in answered(answer, record: record) },
                               onClosed: { showing = false; refreshMenu() })
        refreshMenu()
    }

    /// The app's own reminder, prompt or window is opening: an unanswered card counts as "Not Now".
    static func interrupted() {
        if showing { FeedbackCardPanel.answer(.notNow) }
    }

    private static func answered(_ answer: FeedbackPromptState.Answer, record: Bool) {
        // Opened after this answer is done: the window's own show() calls SupportPrompt.interrupted().
        if case .report(let kind) = answer { DispatchQueue.main.async { FeedbackWindow.show(kind) } }
        guard record else { return }
        let name = switch answer { case .report: "feedbackCard_report"; case .notNow: "feedbackCard_notNow"; case .never: "feedbackCard_never" }
        UsageData.count(name)
        state.record(answer, now: Date())
    }

    private static func refreshMenu() { (NSApp.delegate as? AppDelegate)?.refreshDisplay() }

    // MARK: usage data

    /// Settings snapshot for the daily usage report: booleans, enums and buckets only. Never a vault name,
    /// path, remote, branch, commit message or the log file's location.
    static func usageSettings(_ c: AppConfig, launchAtLogin: Bool, updateChecks: String) -> [String: String] {
        func share(_ n: Int) -> String { n == 0 ? "none" : n == c.vaults.count ? "all" : "some" }
        let vs = c.vaults
        return [
            "vaults": UsageData.bucket(vs.count),
            "watched": UsageData.bucket(vs.filter(\.enabled).count),
            "push": share(vs.filter(\.push).count),
            "banner": share(vs.filter { $0.notify == .banner }.count),
            "trackedOnly": share(vs.filter { $0.stage == .tracked }.count),
            "quietDefault": String(vs.allSatisfy { $0.quietMinutes == 60 }),
            "customRemote": String(vs.contains { !$0.remote.isEmpty || !$0.branch.isEmpty }),
            "obsidianLink": String(vs.contains { !$0.obsidianVault.isEmpty }),
            "iconWhenNeeded": String(c.menuBarIcon == .whenNeeded),
            "fileCount": String(c.showFileCount),
            "customLog": String(c.logFile != AppConfig().logFile),
            "launchAtLogin": String(launchAtLogin),
            "updateChecks": updateChecks,
            "vaultNamed": String(vs.contains { !$0.name.isEmpty }),
            "timeCustom": String(vs.contains { $0.reminderTime != "10:00" }),
            "daysCustom": String(vs.contains { Set($0.reminderDays) != Set(1...7) }),
            "snoozeCustom": String(vs.contains { $0.snoozeHours != [1, 3] }),
            "commitMsgCustom": String(vs.contains { $0.commitMessage != "Vault update {date}" }),
            "ignoreCustom": String(vs.contains { $0.ignore != VaultConfig(path: "").ignore }),
            "quietMins": { let q = vs.map(\.quietMinutes)
                return q.allSatisfy { $0 == 60 } ? "default" : q.allSatisfy { $0 < 60 } ? "short" : q.allSatisfy { $0 > 60 } ? "long" : "mixed" }(),
        ]
    }

    /// Call after every status refresh: sends at most one report per day.
    static func sendIfDue() {
        UsageData.sendIfDue(installDate: defaults.object(forKey: "supportInstallDate") as? Date,
                            settings: usageSettings(store.config, launchAtLogin: LaunchAgent.isInstalled,
                                                    updateChecks: UpdatePreferences.usageValue(info: Bundle.main.infoDictionary ?? [:], defaults: defaults)))
    }
}

/// Count one action for the daily usage report. Safe from any thread; counts nothing unless usage data is on.
func usageCount(_ name: String) {
    DispatchQueue.main.async { MainActor.assumeIsolated { UsageData.count(name) } }
}

/// Dev renders for --snapshots with RENDER_FEEDBACK=1: the card and the form in each state (fake data).
@MainActor func feedbackShots() -> [(name: String, view: AnyView, size: CGSize?)] {
    let app = FeedbackApp(name: appName, slug: "obsidianvaultgitwatcher", repo: "roypadina/ObsidianVaultGitWatcher", compiledEndpoint: "http://127.0.0.1:8787",
                          diagnostics: { ["Vaults: 2 watched of 3", "Launch at login: on", "git: Homebrew"] },
                          supporterNote: "Tipped on Ko-fi? Add your Ko-fi name and your request goes to the front of my queue.")
    func form(_ kind: FeedbackKind, _ prepare: (FeedbackFormModel) -> Void = { _ in }) -> AnyView {
        let model = FeedbackFormModel(app: app, kind: kind)
        prepare(model)
        return AnyView(FeedbackForm(model: model).background(Color(nsColor: .windowBackgroundColor)))
    }
    return [
        ("feedback-card", AnyView(FeedbackCardView(appName: appName, accent: Theme.calm, onAccent: Theme.onSignal).background(Color(nsColor: .windowBackgroundColor))), nil),
        ("feedback-bug", form(.bug) { $0.title = "Reminder shows the wrong file count"; $0.details = "After a rebase the reminder said 3 files, the vault has 1." }, nil),
        ("feedback-feature", form(.feature), nil),
        ("feedback-sent", form(.bug) { $0.phase = .sent(42, URL(string: "https://github.com/roypadina/ObsidianVaultGitWatcher/issues/42")!) }, nil),
        ("feedback-failed", form(.bug) { $0.title = "Crash on wake"; $0.details = "x"; $0.phase = .failed(.offline) }, nil),
    ]
}

/// The ask rules and the log redaction (run by --selftest).
func feedbackSelftest() {
    let day = FeedbackPromptState.day
    let install = Date(timeIntervalSince1970: 1_800_000_000)
    func may(_ s: FeedbackPromptState, days: Double, uses: Int = 20, other: Date? = nil) -> Bool {
        s.mayAsk(now: install.addingTimeInterval(days * day), installDate: install, uses: uses, otherCardShownAt: other)
    }
    var s = FeedbackPromptState()
    precondition(!may(s, days: 6.9) && !may(s, days: 8, uses: 9) && may(s, days: 7, uses: 10), "first ask: 7 days and 10 uses")
    precondition(!may(s, days: 23.9, other: install.addingTimeInterval(10 * day)) && may(s, days: 24, other: install.addingTimeInterval(10 * day)),
                 "14 days from the Ko-fi card")
    s.recordShown(install.addingTimeInterval(8 * day))
    s.record(.notNow, now: install.addingTimeInterval(8 * day))
    precondition(!may(s, days: 67) && may(s, days: 68), "not now: 60 days")
    s.record(.report(.bug), now: install.addingTimeInterval(8 * day))
    precondition(!may(s, days: 127) && may(s, days: 128), "a report: 120 days quiet")
    s = FeedbackPromptState()
    s.record(.never, now: install)
    precondition(!may(s, days: 5000), "never is for good")
    s = FeedbackPromptState()
    for i in 0..<3 { s.recordShown(install.addingTimeInterval(Double(10 + i * 100) * day)) }
    precondition(!may(s, days: 1000), "3 asks per install")
    s = FeedbackPromptState()
    s.recordBugSent(now: install, appVersion: "1.0.0")
    precondition(s.holdsSupportAsk(now: install.addingTimeInterval(29 * day), appVersion: "1.0.0")
                 && !s.holdsSupportAsk(now: install.addingTimeInterval(30 * day), appVersion: "1.0.0")
                 && !s.holdsSupportAsk(now: install.addingTimeInterval(day), appVersion: "1.0.1"), "a sent bug holds the tip card until 30 days or a new version")
    precondition((try? JSONDecoder().decode(FeedbackPromptState.self, from: Data("{}".utf8))) == FeedbackPromptState(), "empty state decodes")

    // The log: only fixed phrases, never a vault name, path or URL.
    let r = FeedbackPrompt.redactedLogLine
    let t = "2026-12-12T10:00:00 "
    precondition(r(t + "My Vault: reminder dialog, 3 files") == "2026-12-12T10:00:00 reminder dialog, 3 files", "reminder line")
    precondition(r(t + "Reloaded Notes: reminder banner, 3 files") == t + "reminder banner, 3 files", "a vault named Reloaded… is still a reminder")
    precondition(r(t + "Started, watching 2 of 3 vaults") == t + "Started, watching 2 of 3 vaults", "start line")
    precondition(r(t + "Notes: push failed: git push -q: fatal: unable to access 'https://github.com/x/secret.git/'") == t + "push failed", "push failure loses its details")
    precondition(r(t + "Notes: commit failed: git -C /Users/x/Vault add: error") == t + "commit failed", "commit failure loses its details")
    precondition(r(t + "Reloaded /Users/x/Library/Application Support/x/config.json") == t + "Reloaded the config file", "reload loses the path")
    precondition(r(t + "Can't write /Users/x/Library/LaunchAgents/x.plist: denied") == nil && r("fatal: not a git repository") == nil, "anything else is dropped")

    // The GitHub fallback (no relay): this repo's issue-form field ids, and a URL that stays short for Hebrew and emoji.
    let app = FeedbackApp(name: "App", slug: "app", repo: "roypadina/ObsidianVaultGitWatcher")
    let long = FeedbackClient.githubURL(app, kind: .bug, title: "באג", details: String(repeating: "התראה 🔔 ", count: 600), diagnostics: ["v1"])
    precondition(long.absoluteString.utf8.count <= 6000 && long.absoluteString.contains("what-happened="), "fallback URL stays short")
    let items = URLComponents(url: FeedbackClient.githubURL(app, kind: .feature, title: "A & B", details: "x", diagnostics: ["v1"]), resolvingAgainstBaseURL: false)!.queryItems!
    precondition(items.first { $0.name == "template" }?.value == "feature_request.yml" && items.first { $0.name == "title" }?.value == "A & B"
                 && items.first { $0.name == "problem" }?.value == "x\n\nv1", "fallback prefills the feature template")
    precondition(UsageData.bucket(0) == "0" && UsageData.bucket(4) == "3-5" && UsageData.bucket(50) == "11+", "buckets")

    // The usage snapshot carries enums, booleans and buckets only.
    var c = AppConfig()
    c.vaults = [VaultConfig(path: "/Users/x/Secret Vault")]
    c.vaults[0].remote = "git@example.org:me/private.git"
    c.vaults[0].name = "Diary"
    c.logFile = "/Users/x/private.log"
    let u = MainActor.assumeIsolated { FeedbackPrompt.usageSettings(c, launchAtLogin: true, updateChecks: "never") }
    precondition(Set(u.keys) == ["vaults", "watched", "push", "banner", "trackedOnly", "quietDefault", "customRemote", "obsidianLink",
                                 "iconWhenNeeded", "fileCount", "customLog", "launchAtLogin", "updateChecks", "vaultNamed", "timeCustom",
                                 "daysCustom", "snoozeCustom", "commitMsgCustom", "ignoreCustom", "quietMins"], "usage settings keys")
    // The kit's shared parts (same UsageData.swift in every app).
    precondition(UsageData.launchCounts(wasRunning: true) == ["launches", "uncleanExits"] && UsageData.launchCounts(wasRunning: false) == ["launches"]
                 && UsageData.installSource(app: URL(fileURLWithPath: "/tmp/X.app"), sandboxed: true, caskrooms: ["/nonexistent"]) == "unknown",
                 "usage kit")
    // The whole report: its keys, and no name anywhere in it. (report() makes the install ID; drop it again if this run made it.)
    let idKey = "usageDataInstallID", hadID = UserDefaults.standard.string(forKey: idKey) != nil
    let report = MainActor.assumeIsolated { UsageData.report(installDate: Date(timeIntervalSinceNow: -10 * 86400), settings: u, counts: ["reminders": 3], now: Date()) }
    if !hadID { UserDefaults.standard.removeObject(forKey: idKey) }
    precondition(Set(report.keys) == ["app", "install", "day", "version", "build", "os", "arch", "lang", "installAge", "settings", "counts", "otherApps"]
                 && report["installAge"] as? String == "8-30", "report keys")
    let text = String(data: try! JSONSerialization.data(withJSONObject: report), encoding: .utf8)!
    precondition(!text.contains("Secret") && !text.contains("Diary") && !text.contains("example.org") && !text.contains("private"), "report holds no names")
    precondition(u.values.allSatisfy { $0.count <= 8 } && u["customRemote"] == "true" && u["customLog"] == "true"
                 && !u.values.contains { $0.contains("Secret") || $0.contains("Diary") || $0.contains("example") }, "usage settings hold no names")
}
