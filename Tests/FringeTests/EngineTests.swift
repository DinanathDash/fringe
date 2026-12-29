import CoreGraphics
import DroppyKit
import DroppyKitHarness
import Foundation
import Testing
@testable import Fringe

/// Accessibility and the listener are faked, so no real event tap is created.
@MainActor
@Suite("Engine")
struct EngineTests {
    final class FakeListener: FringeListening {
        let world: World
        private(set) var isRunning = false
        private(set) var visualizerOpen = false
        private(set) var notchHoverProvider: (() -> Bool)?
        init(world: World) { self.world = world }
        func start() { isRunning = world.listenerCanStart; world.starts += 1 }
        func stop() { isRunning = false }
        func update(_ config: FringeGestureConfig) {}
        func setVisualizerOpen(_ isOpen: Bool) { visualizerOpen = isOpen }
        func setNotchHoverProvider(_ provider: @escaping () -> Bool) { notchHoverProvider = provider }
    }

    final class World {
        var trusted = false
        var listenerCanStart = true
        var starts = 0
        weak var lastListener: FakeListener?
    }

    let world = World()
    let host = makeHarnessHost()

    func makeEngine() -> FringeEngine {
        let world = world
        return FringeEngine(
            isAccessibilityTrusted: { world.trusted },
            makeListener: { _, _ in
                let listener = FakeListener(world: world)
                world.lastListener = listener
                return listener
            }
        )
    }

    @Test("Without Accessibility the engine doesn't listen and says so")
    func withoutAccessibility() {
        let engine = makeEngine()
        engine.start(with: host)

        #expect(engine.isAccessibilityGranted == false)
        #expect(engine.isListening == false)
        engine.stop()
    }

    @Test("Granting Accessibility later starts the listener")
    func grantingLaterStarts() {
        let engine = makeEngine()
        engine.start(with: host)
        world.trusted = true
        engine.refreshAccessibilityStatus()

        #expect(engine.isAccessibilityGranted)
        #expect(engine.isListening)
        engine.stop()
    }

    @Test("A listener that failed to start is tried again, not kept")
    func failedListenerIsRetried() {
        world.trusted = true
        world.listenerCanStart = false
        let engine = makeEngine()
        engine.start(with: host)
        #expect(engine.isListening == false)

        world.listenerCanStart = true
        engine.refreshAccessibilityStatus()

        #expect(engine.isListening)
        engine.stop()
    }

    @Test("Pausing Fringe stops the listener; resuming starts it again")
    func pauseAndResume() {
        world.trusted = true
        let engine = makeEngine()
        engine.start(with: host)
        #expect(engine.isListening)

        engine.settings.isEnabled = false
        #expect(engine.isListening == false)

        engine.settings.isEnabled = true
        #expect(engine.isListening)
        engine.stop()
    }

    @Test("Stopping the engine stops the listener")
    func stopStops() {
        world.trusted = true
        let engine = makeEngine()
        engine.start(with: host)
        engine.stop()

        #expect(engine.isListening == false)
    }

    @Test("Settings are saved in Droppy's preferences and loaded on the next start")
    func settingsPersist() {
        world.trusted = true
        let first = makeEngine()
        first.start(with: host)
        first.settings.startZoneFraction = 0.45
        first.stop()

        let second = makeEngine()
        second.start(with: host)
        #expect(second.settings.startZoneFraction == 0.45)
        second.stop()
    }

    @Test("Visualizer open state propagates to listener and clears touch stream on close")
    func visualizerOpenPropagatesAndClearsTouches() {
        world.trusted = true
        let engine = makeEngine()
        engine.start(with: host)

        engine.touchStream.update(touches: [FringeTouchPoint(id: 1, position: CGPoint(x: 0.1, y: 0.2), isResting: false)])
        engine.setVisualizerOpen(true)
        #expect(engine.isVisualizerOpen)
        #expect(world.lastListener?.visualizerOpen == true)
        #expect(engine.touchStream.touches.count == 1)

        engine.setVisualizerOpen(false)
        #expect(engine.isVisualizerOpen == false)
        #expect(world.lastListener?.visualizerOpen == false)
        #expect(engine.touchStream.touches.isEmpty)
        engine.stop()
    }

    @Test("Notch hit rect respects cutout top inset, compact fallback height, and inclusive bounds")
    func notchHitRectGeometry() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let cameraIsland = HarnessEnvironmentService.cameraIslandDisplay
        let rect = FringeEngine.notchHitRect(for: cameraIsland, in: screen)
        #expect(rect != nil)
        if let rect {
            #expect(rect.width == cameraIsland.closedWidth)
            #expect(rect.height == cameraIsland.closedHeight)
            #expect(rect.maxY == screen.maxY - cameraIsland.cutoutTopInset)
            #expect(FringeEngine.isPoint(CGPoint(x: rect.minX, y: rect.minY), inInclusiveRect: rect))
            #expect(FringeEngine.isPoint(CGPoint(x: rect.maxX, y: rect.maxY), inInclusiveRect: rect))
            #expect(!FringeEngine.isPoint(CGPoint(x: rect.maxX + 1, y: rect.midY), inInclusiveRect: rect))
        }

        let island = HarnessEnvironmentService.islandDisplay
        let islandRect = FringeEngine.notchHitRect(for: island, in: screen)
        #expect(islandRect?.height == island.compactRowHeight)
    }

    @Test("Engine log export stays idle without host and resets on cancel")
    func logExportLifecycle() {
        let engine = makeEngine()
        #expect(engine.isExportingLogs == false)

        engine.exportLogs()
        #expect(engine.isExportingLogs == false)

        engine.start(with: host)
        engine.cancelLogExport()
        #expect(engine.isExportingLogs == false)
        engine.stop()
    }

    @Test("FringeHUD loads CGImage thumbnail off main thread for valid images and returns nil when missing")
    func loadThumbnailCGImage() throws {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("missing-\(UUID().uuidString).png")
        #expect(FringeHUD.loadThumbnailCGImage(from: missing) == nil)

        let pngURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("thumb-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: pngURL) }
        // 1x1 transparent PNG
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
        try Data(base64Encoded: pngBase64)!.write(to: pngURL)

        let cgImage = FringeHUD.loadThumbnailCGImage(from: pngURL)
        #expect(cgImage != nil)
        #expect(cgImage?.width == 1)
    }
}

/// Built by hand because DropletHarness has no public initializer.
@MainActor
func makeHarnessHost() -> DropletHost {
    let recorder = HarnessRecorder()
    let id = FringeDroplet.id
    return DropletHost(
        grantedCapabilities: [
            .accessibility,
            .commandCenter,
            .expandedSurface,
            .globalShortcuts,
            .hud,
            .screenCapture,
            .thunderstorm
        ],
        preferences: HarnessPreferencesService(dropletID: id, recorder: recorder),
        environment: HarnessEnvironmentService(appVersion: "17.0.0", dropletID: id),
        log: HarnessLogService(recorder: recorder),
        installState: HarnessInstallStateService(),
        hud: HarnessHUDService(recorder: recorder),
        shelf: HarnessShelfService(recorder: recorder),
        liveActivity: HarnessLiveActivityService(recorder: recorder),
        notchSurface: HarnessNotchSurfaceService(recorder: recorder, dropletID: id),
        shortcuts: HarnessShortcutsService(recorder: recorder),
        workspace: HarnessWorkspaceService(recorder: recorder),
        feedback: HarnessFeedbackService(recorder: recorder),
        permissions: HarnessPermissionsService(recorder: recorder)
    )
}
