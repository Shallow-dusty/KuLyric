import AppKit
import XCTest
import KuLyricCore
@testable import KuLyricApp

final class OverlayClickTests: XCTestCase {
    /// Exercise the SwiftUI preference tree and NSPanel event routing together. Events stay
    /// in this test process, with no system input injection or MediaRemote commands.
    @MainActor func testToolbarReceivesClicksAfterReentryAndRotation() async throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Requires a window server") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let coordinator = LyricCoordinator(configStore: ConfigStore(baseDirectory: dir),
            lyricClient: KugouLyricClient(cacheDirectory: dir.appendingPathComponent("lyrics")),
            statsStore: ListeningStatsStore(databaseURL: dir.appendingPathComponent("test.sqlite")))
        let pointer = Pointer()
        let controller = LyricOverlayWindowController(coordinator: coordinator, mouseLocation: { pointer.point })
        let panel = try XCTUnwrap(controller.panel)
        panel.alphaValue = 0.01
        defer {
            controller.cleanup()
            coordinator.shutdown()
            try? FileManager.default.removeItem(at: dir)
        }
        coordinator.togglePreviewDemo()
        for orientation in [LyricOrientation.horizontal, .horizontal, .vertical, .vertical] {
            pointer.point = CGPoint(x: -100_000, y: -100_000)
            controller.updateHover()
            coordinator.setOrientation(orientation)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertFalse(panel.isControlBarVisible)
            pointer.point = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
            controller.updateHover()
            try await Task.sleep(for: .milliseconds(350))
            let bar = panel.controlBarRectInWindow.insetBy(dx: 4, dy: 4)
            guard panel.isControlBarVisible, bar.width > 100, bar.height > 20 else {
                XCTFail("Toolbar has no usable hit region: \(bar)")
                return
            }
            // A+ precedes a divider and the lock/close buttons horizontally, or just lock/close vertically.
            let point = orientation == .horizontal
                ? CGPoint(x: bar.maxX - 98, y: bar.midY)
                : CGPoint(x: bar.maxX - 85, y: bar.minY + 16)
            let before = coordinator.config.fontSize
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
            panel.sendEvent(try mouse(.leftMouseDown))
            if let up = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
                panel.sendEvent(up)
            }
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(coordinator.config.fontSize, before + 2, "Missing click in \(orientation)")
        }
    }

    private final class Pointer {
        var point = CGPoint(x: -100_000, y: -100_000)
    }
}
