import AppKit
import XCTest
@testable import OVGWCore

@MainActor
final class NoticeTests: XCTestCase {
    private let vault = Vault(path: "/example/Notes", statePath: "/example/state")
    private let now = Date(timeIntervalSince1970: 10_000)

    func testOrdinaryReminderCannotReplaceACurrentSnoozedFailure() {
        let failure = VaultFailure(ofCommit: true, plain: "Commit failed", details: "Hook failed", at: now)
        let news = VaultNews.commitFailed(failure, message: "Keep this message")
        let snooze = Notices.Snooze(item: .init(news, vault), until: now.addingTimeInterval(14_400))
        XCTAssertTrue(snooze.suppresses(.reminder(files: 3), failure: failure))
        XCTAssertFalse(snooze.suppresses(.reminder(files: 3), failure: nil))
        XCTAssertFalse(snooze.suppresses(news, failure: failure))
        guard case .commitFailed(_, let message) = snooze.news(at: snooze.until,
            status: Status(state: "pending", files: 3, checked: snooze.until), failure: failure) else {
            return XCTFail("The original failure should return")
        }
        XCTAssertEqual(message, "Keep this message")
    }

    func testSnoozedReminderReturnsOnlyAtExpiryAndWhileDirty() {
        let until = now.addingTimeInterval(900)
        let snooze = Notices.Snooze(item: .init(.reminder(files: 3), vault), until: until)
        let dirty = Status(state: "snoozed", files: 2)

        XCTAssertNil(snooze.news(at: until.addingTimeInterval(-1), status: dirty, failure: nil))
        XCTAssertEqual(snooze.news(at: until, status: dirty, failure: nil)?.line, "2 files uncommitted")
        XCTAssertNil(snooze.news(at: until, status: Status(), failure: nil))
        XCTAssertNil(snooze.news(at: until, status: Status(state: "skipped", files: 2), failure: nil))
    }

    func testSnoozedFailureKeepsItsRetryOnlyWhileCurrent() {
        let failure = VaultFailure(ofCommit: false, plain: "Push failed", details: "Remote unavailable", at: now)
        let until = now.addingTimeInterval(3_600)
        let snooze = Notices.Snooze(item: .init(.pushFailed(failure, justCommitted: true), vault), until: until)
        let pending = Status(state: "error", unpushed: 1, checked: until)

        XCTAssertEqual(snooze.news(at: until, status: pending, failure: failure)?.line,
                       "Committed, but the push failed: Remote unavailable")
        XCTAssertNil(snooze.news(at: until, status: pending, failure: nil))
        XCTAssertNil(snooze.news(at: until, status: Status(checked: until), failure: failure))
    }

    func testDraggedTopEdgeSurvivesLayoutAndUsesRoomOnItsDisplay() throws {
        _ = NSApplication.shared
        let screen = NSRect(x: -20_000, y: -20_000, width: 1000, height: 900)
        let move = PopupMove(displays: { [.init(id: 1, frame: screen, visibleFrame: screen)] })
        let initial = Notices.layout(in: screen, move: move)
        let panel = PopupMovePanel(contentRect: initial.frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSView(frame: NSRect(origin: .zero, size: initial.frame.size))
        panel.popupMove = move
        move.attach(to: panel) { _ in Notices.card }
        defer { move.detach(); panel.close() }

        let start = NSPoint(x: initial.frame.midX, y: initial.frame.maxY - 30)
        let end = NSPoint(x: start.x - 200, y: start.y - 180)
        for (index, pair) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)].enumerated() {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: pair.0, location: panel.convertPoint(fromScreen: pair.1),
                modifierFlags: [], timestamp: Double(index), windowNumber: panel.windowNumber, context: nil,
                eventNumber: index, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
        }

        let layout = Notices.layout(in: screen, move: move)
        XCTAssertTrue(move.hasPlacement)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertEqual(layout.frame.minX, initial.frame.minX - 200, accuracy: 1)
        XCTAssertEqual(layout.frame.maxY, initial.frame.maxY - 180, accuracy: 1)
        XCTAssertEqual(layout.frame.height, initial.frame.height - 180, accuracy: 1)
        XCTAssertEqual(layout.room, initial.room - 180, accuracy: 1)
    }
}
