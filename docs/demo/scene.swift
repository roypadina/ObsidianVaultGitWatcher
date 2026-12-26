// Obsidian Vault Git Watcher demo. The panel and the reminder are the app's own views, drawn beforehand by shots.swift (folder: env
// OVGW_SHOTS). The menu bar glyph is the app's real menuBarImage(for:) over its real menubar@2x.png (asset dir: env OVGW_ASSETS,
// default Assets/icons).
import AppKit
import SwiftUI

private let assets = ProcessInfo.processInfo.environment["OVGW_ASSETS"] ?? "Assets/icons"

/// About.swift:100 menuBarImage(for:), verbatim except the base image: the app loads "menubar" from its bundle, here the same PNG from the repo.
func menuBarImage(for state: String) -> NSImage {
    let base = NSImage(contentsOfFile: "\(assets)/menubar@2x.png")!
    base.size = NSSize(width: 18, height: 18)
    let badges = ["pending": "circle.fill", "error": "exclamationmark.circle.fill",
                  "snoozed": "clock.fill", "skipped": "eye.slash.circle.fill"]
    let symbol = badges[state].flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
        .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
        base.draw(in: rect)
        if let symbol {
            let badge = NSRect(x: 10, y: 0, width: 8, height: 8)
            NSGraphicsContext.current?.compositingOperation = .destinationOut // a gap around the badge
            NSBezierPath(ovalIn: badge.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            symbol.draw(in: badge)
        }
        return true
    }
    image.isTemplate = true
    return image
}

/// The template glyph tinted like the menu bar draws it (white on the dark bar), 18 pt at the demo's pixel density.
@MainActor private func glyph(_ state: String) -> CGImage {
    let px = Int((18 * Demo.scale).rounded())
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let r = NSRect(x: 0, y: 0, width: px, height: px)
    menuBarImage(for: state).draw(in: r)
    NSColor(white: 1, alpha: 0.95).setFill()
    r.fill(using: .sourceAtop)
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

@MainActor private func shot(_ name: String) -> CGImage {
    NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: "\(ProcessInfo.processInfo.environment["OVGW_SHOTS"]!)/\(name).png")))!.cgImage!
}

private let W = Demo.size.width, H = Demo.size.height
private let dialogOrigin = CGPoint(x: (W - 340) / 2, y: 90)   // 340 pt wide (Dialogs.swift ReminderView), a little above the middle
private let commitButton = CGPoint(x: dialogOrigin.x + 340 - 20 - 34, y: dialogOrigin.y + 242 - 13)   // "Commit", bottom right
private let message = "Weekly review"
// Clocks of equal width, so the status item stays put between scenes. An hour of quiet separates the two (Config.swift:26 quietMinutes = 60).
private let clockEditing = "Thu Oct 30 10:41 AM", clockReminder = "Thu Oct 30 11:42 AM"

@MainActor func vaultWatcherScenes() -> [Scene] {
    let dialogs = (0...message.count).map { shot("dialog-\($0)") }, panel = shot("panel"), panelClean = shot("panel-clean")
    let calm = glyph("clean"), pending = glyph("pending")

    // The kit's menu bar takes one SF-Symbol/text item: reserve an 18 pt blank slot for the app's real glyph and draw it on top.
    // (showFileCount is off by default, Config.swift:93, so the status item is the glyph alone.)
    let space = NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width
    let slot = StatusItem(text: String(repeating: " ", count: Int((18 / space).rounded(.up))))
    let item = Canvas(background: nil).menuBar(app: slot, clock: clockEditing)
    let glyphRect = CGRect(x: item.midX - 9, y: Demo.barHeight / 2 - 9, width: 18, height: 18)

    func bar(_ c: Canvas, dot: Bool, clock: String, pressed: Bool = false) {
        c.menuBar(app: slot, appActive: pressed, clock: clock)
        c.draw(dot ? pending : calm, in: glyphRect)   // AppDelegate.swift:127,134: one icon for all vaults, the most urgent state wins
    }

    // the panel hangs under the icon, kept 8 pt inside the screen
    let panelOrigin = CGPoint(x: min(item.midX - 200, W - 408), y: Demo.barHeight + 6)

    // 1. the badge: a vault gets uncommitted changes (AppDelegate.show() swaps the glyph at once)
    let s1 = Scene(name: "icon", duration: 2.0, caption: "A dot appears when a vault has uncommitted changes") { t in
        let c = Canvas()
        bar(c, dot: t >= 0.6, clock: clockEditing)
        return c.image
    }

    // 2. the panel: a click opens it at once; the pointer rests on Notes; a click on the desktop closes it
    let path2 = CursorPath(start: CGPoint(x: W * 0.78, y: H * 0.42),
                           moves: [.init(t0: 0.10, t1: 0.60, to: CGPoint(x: item.midX, y: Demo.barHeight / 2)),
                                   .init(t0: 0.95, t1: 1.35, to: CGPoint(x: panelOrigin.x + 235, y: panelOrigin.y + 165)),
                                   .init(t0: 2.55, t1: 2.95, to: CGPoint(x: panelOrigin.x - 90, y: H * 0.62))],
                           clicks: [0.70, 3.00])
    let s2 = Scene(name: "panel", duration: 3.4, caption: "One click shows what isn't backed up yet") { t in
        let c = Canvas()
        let open = t >= 0.70 && t < 3.00
        bar(c, dot: true, clock: clockEditing, pressed: open)
        if open { c.panel(panel, at: panelOrigin, radius: 14, alpha: CGFloat(ramp(t, 0.70, 0.82))) }
        let click = path2.click(t)
        c.cursor(at: path2.position(t), alpha: CGFloat(ramp(t, 0.0, 0.25) * (1 - ramp(t, 3.10, 3.30))), press: click.press, pulse: click.pulse)
        return c.image
    }

    // 3. an hour later the scheduled check shows the reminder (Scheduler.swift runScheduledCheck -> askMain): it appears at once
    let s3 = Scene(name: "reminder", duration: 2.2, caption: "After you stop editing, a reminder lists the changes") { t in
        let c = Canvas()
        bar(c, dot: true, clock: clockReminder)
        c.panel(dialogs[0], at: dialogOrigin, radius: 26, alpha: CGFloat(ramp(t, 0.10, 0.28)))
        return c.image
    }

    // 4. type a message, click Commit: the dialog closes at once, git commit + push run, the next refresh clears the badge (~0.4 s)
    let path4 = CursorPath(start: CGPoint(x: W * 0.74, y: H * 0.78),
                           moves: [.init(t0: 1.35, t1: 1.90, to: commitButton)],
                           clicks: [2.00])
    let s4 = Scene(name: "commit", duration: 3.0, caption: "Type a message, click Commit, and it's pushed") { t in
        let c = Canvas()
        let typedCount = max(0, min(message.count, Int((t - 0.30) * 11)))
        let gone = ramp(t, 2.00, 2.10)
        bar(c, dot: t < 2.40, clock: clockReminder)
        if gone < 1 {
            c.panel(dialogs[typedCount], at: dialogOrigin, radius: 26, alpha: CGFloat(1 - gone))
        }
        let click = path4.click(t)
        c.cursor(at: path4.position(t), alpha: CGFloat(ramp(t, 1.20, 1.40) * (1 - ramp(t, 2.15, 2.40))), press: click.press, pulse: click.pulse)
        return c.image
    }

    // 5. the payoff: no badge, and the panel says everything is backed up
    let path5 = CursorPath(start: CGPoint(x: W * 0.78, y: H * 0.42),
                           moves: [.init(t0: 0.10, t1: 0.55, to: CGPoint(x: item.midX, y: Demo.barHeight / 2))],
                           clicks: [0.65])
    let s5 = Scene(name: "clean", duration: 2.2, caption: "Everything is backed up, until you edit again") { t in
        let c = Canvas()
        let open = t >= 0.65
        bar(c, dot: false, clock: clockReminder, pressed: open)
        if open { c.panel(panelClean, at: panelOrigin, radius: 14, alpha: CGFloat(ramp(t, 0.65, 0.77))) }
        let click = path5.click(t)
        c.cursor(at: path5.position(t), alpha: CGFloat(ramp(t, 0.0, 0.25) * (1 - ramp(t, 1.90, 2.10))), press: click.press, pulse: click.pulse)
        return c.image
    }
    return [s1, s2, s3, s4, s5]
}

@main struct VaultWatcherDemo {
    @MainActor static func main() { Demo.run(scenes: vaultWatcherScenes()) }
}
