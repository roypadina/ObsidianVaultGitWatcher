// First-launch welcome (MBX-18): why the app exists, how to use it, how to get back in without the
// icon (MBX-8) and the login switch (MBX-17). Shown once from AppDelegate, again from Settings > General.
import AppKit
import PadinaDesignSystem
import SwiftUI

@MainActor
enum WelcomeWindow {
    private static var window: NSWindow?
    static var isShowing: Bool { window?.isVisible == true }

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(
                onOpenSettings: { window?.close(); SettingsWindow.show(vaultsTab: true) },
                onDone: { window?.close() }).environment(\.pdFloats, .system)))
            w.title = "Welcome"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            // Release the window on close so the next open builds the toggle's state afresh.
            Task { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification, object: w) { break }
                window = nil
            }
        }
        if let window {
            UsageData.holdUntilClosed(window)
            AccessoryWindows.shared.show(window)
        }
    }
}

struct WelcomeView: View {
    let onOpenSettings: () -> Void
    let onDone: () -> Void
    var loginStatus: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to \(appName)").font(.title2.bold())
                    Text("Notes you edit in Obsidian can sit uncommitted and unpushed for days. This app reminds you to commit and push once you stop editing a vault.")
                        .foregroundStyle(Theme.look.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
            }
            row("menubar.rectangle", "\(appName) lives in the menu bar.",
                "Click the icon to see every vault, commit and push, or snooze a reminder. Right-click it for the menu.")
            row("bell.badge", "It reminds you when you stop editing.",
                "After an hour with no edits, a reminder lists the changed files: Commit, Snooze or Skip. You can change the wait and the reminder time for each vault.")
            row("arrow.triangle.branch", "Add vaults that use git.",
                "Add any Obsidian vault that is a git repository with a remote. Folders you don't add are never touched.")
            row("questionmark.circle", "Icon missing?",
                "Open the app again from Applications to get Settings. If Show the icon is set to Only when a vault needs attention, the icon hides while every vault is clean.")
            PDGroup { LaunchAtLoginToggle(preview: loginStatus) }
            UsageDataWelcomeToggle()
            SupportBox()
            HStack {
                Button("Open Settings", action: onOpenSettings).pdButton(tip: "Add a vault in Settings › Vaults")
                Spacer()
                Button("Done", action: onDone).keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Close this window (↩)")
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(Theme.look.window)
        .sharedLook()
    }

    private func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Theme.look.accent).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(Theme.look.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Quiet Ko-fi box (house style H1): the app's own next step stays the primary button, so this one is quiet.
struct SupportBox: View {
    var body: some View {
        Group {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Free and open source").font(.headline)
                    Text("If \(appName) saves you time, a coffee on Ko-fi keeps the next one coming.")
                        .font(.callout).foregroundStyle(Theme.look.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Link("Support on Ko-fi ☕", destination: koFiURL).pdButton(tip: "Open Ko-fi in the browser")
            }
            .padding(12).pdCard()
        }
    }
}

/// The switch with one short line, for the Welcome window.
@MainActor
struct UsageDataWelcomeToggle: View {
    @SwiftUI.State private var on = UsageData.enabled  // qualified: this app defines its own `State` (Core.swift)

    var body: some View {
        if !UsageData.endpoint().isEmpty {
            PDGroup {
                PDToggle("Share anonymous usage data",
                         caption: "Once a day, with a random ID: app and macOS versions, settings, use counts and which of my other apps are installed. Change it later in Settings › General › Usage Data.",
                         isOn: Binding(get: { on }, set: {
                             on = $0
                             UsageData.enabled = $0
                         }))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
