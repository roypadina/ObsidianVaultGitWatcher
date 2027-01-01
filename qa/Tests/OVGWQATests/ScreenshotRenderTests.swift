import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import OVGWCore

@MainActor
final class ScreenshotRenderTests: XCTestCase {
    // Give native switches their active appearance in the offscreen Welcome render.
    private final class FrontWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
        @objc func _hasActiveAppearance() -> Bool { true }
        @objc func _hasKeyAppearance() -> Bool { true }
        @objc func _hasMainAppearance() -> Bool { true }
        @objc func hasKeyAppearance() -> Bool { true }
        @objc func hasMainAppearance() -> Bool { true }
    }

    func test_renderWelcome() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_WELCOME"] else {
            throw XCTSkip("set RENDER_WELCOME=<dir> to render")
        }
        _ = NSApplication.shared
        let endpoint = UsageData.endpoint
        UsageData.endpoint = { "http://127.0.0.1:8787" }
        defer { UsageData.endpoint = endpoint }
        for dark in [false, true] {
            let view = WelcomeView(onOpenSettings: {}, onDone: {}, loginStatus: false)
                .environment(\.controlActiveState, .key)
            let host = NSHostingView(rootView: view)
            host.frame.size = host.fittingSize
            let window = FrontWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let file = dark ? "welcome-dark.png" : "welcome.png"
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
        }
    }

    func test_renderCopyForAgent() throws {
        guard let dir = ProcessInfo.processInfo.environment["QA_AGENT_COPY_RENDER"] else {
            throw XCTSkip("set QA_AGENT_COPY_RENDER to render")
        }
        _ = NSApplication.shared
        let (oldName, oldIcon) = (PDApp.name, PDApp.icon)
        defer { (PDApp.name, PDApp.icon) = (oldName, oldIcon) }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        PDApp.name = appName
        PDApp.icon = NSImage(contentsOf: repo.appendingPathComponent("Assets/icons/AppIcon.icns"))
        let vault = Vault(path: "/example/Notes", statePath: "notes")
        let other = Vault(path: "/example/Journal", statePath: "journal")
        let failure = VaultFailure(ofCommit: true, plain: "The pre-commit hook stopped the commit.",
                                   details: "error: The pre-commit hook declined the change.")
        let failed = Notices.Item(.commitFailed(failure, message: "Weekly review"), vault)
        let reminder = Notices.Item(.reminder(files: 3), other)

        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for copied in [false, true] {
                let suffix = copied ? "-copied" : ""
                func notice(_ items: [Notices.Item]) -> AnyView {
                    AnyView(Notices.view(items, block: PDNoticeBlock(compact: true),
                                        agentCopy: AgentCopyFeedback(copied: copied ? items.first?.id : nil)))
                }
                let input = DialogInput()
                input.choice = 2
                let dialog = ReminderView(vault: vault, changes: "Modified: Reading list.md\nNew: Daily/\nNew: Projects/",
                    choices: ["1 hour", "3 hours", "Until Wednesday 10:00"], files: 3,
                    agentCopy: AgentCopyFeedback(copied: copied ? vault.cfg.id : nil), input: input)
                let views = [
                    ("failure", notice([failed]), 200.0), ("reminder-banner", notice([reminder]), 130.0),
                    ("group", notice([failed, reminder]), 310.0), ("reminder-dialog", AnyView(dialog.sharedLook()), nil),
                ]
                for (name, view, height) in views {
                    let host = NSHostingView(rootView: view)
                    host.safeAreaRegions = []
                    let fitting = host.fittingSize
                    let size = CGSize(width: fitting.width, height: height ?? fitting.height)
                    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                          styleMask: [.borderless], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.12))
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(suffix)-\(mode).png"))
                }
            }
        }
    }
}
