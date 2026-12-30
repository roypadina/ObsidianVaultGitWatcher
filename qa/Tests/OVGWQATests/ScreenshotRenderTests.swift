import AppKit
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
}
