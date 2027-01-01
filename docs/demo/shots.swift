// The demo's stills: the app's own panel and reminder, drawn offscreen with made-up vaults. Built with the app's sources (render.sh).
import AppKit
import PadinaDesignSystem
import SwiftUI

@main struct Shots {
    private final class ShotWindow: NSWindow { override var backingScaleFactor: CGFloat { CGFloat(Double(CommandLine.arguments[2])!) } }

    @MainActor static func main() {
        let dir = CommandLine.arguments[1]
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.applicationIconImage = NSImage(contentsOfFile: CommandLine.arguments[3])
        PDApp.icon = app.applicationIconImage

        func panel(_ notes: Status) -> AnyView {
            let demo = ConfigStore(path: dir + "/config-\(UUID().uuidString)/config.json")
            demo.config.vaults = ["Notes", "Journal"].map { VaultConfig(path: "~/Vaults/\($0)") }
            demo.statuses = [demo.config.vaults[0].id: notes, demo.config.vaults[1].id: Status(lastCommit: Date(timeIntervalSinceNow: -7200), lastPush: Date(timeIntervalSinceNow: -7200))]
            demo.checkedAt = Calendar.current.date(bySettingHour: notes.files > 0 ? 10 : 11, minute: notes.files > 0 ? 41 : 42, second: 0, of: Date())
            return AnyView(PanelView(app: nil).environmentObject(demo).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        }
        let dayAgo = Date(timeIntervalSinceNow: -26 * 3600), message = "Weekly review"
        var shots = [("panel", panel(Status(state: "pending", files: 3, lastCommit: dayAgo, lastPush: dayAgo))), ("panel-clean", panel(Status(lastCommit: Date(), lastPush: Date())))]
        for n in 0...message.count {
            let input = DialogInput()
            input.text = String(message.prefix(n))
            shots.append(("dialog-\(n)", AnyView(ReminderView(vault: Vault(path: "/example/Notes", statePath: ""), changes: "Modified: Reading list.md\nNew: Daily/\nNew: Projects/", choices: ["1 hour", "3 hours"], files: 3, input: input)
                .sharedLook().clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)))))
        }
        let windows = shots.map { _, view in
            let host = NSHostingView(rootView: view)
            let w = ShotWindow(contentRect: NSRect(x: 0, y: 0, width: host.fittingSize.width, height: host.fittingSize.height + 1), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: .darkAqua)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = host
            return w
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for (shot, w) in zip(shots, windows) {
                let view = w.contentView!, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(shot.0).png"))
            }
            exit(0)
        }
        app.run()
    }
}
