//
//  FringeEngine.swift
//  Fringe
//

import AppKit
import ApplicationServices
import Combine
import CoreGraphics
@_weakLinked import DroppyKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// An observable stream of active touch points, isolated from FringeEngine so high-frequency
/// trackpad events do not trigger redraws in other views (e.g. settings pane or shelf widget).
@MainActor
public final class FringeTouchStream: ObservableObject {
    @Published public private(set) var touches: [FringeTouchPoint] = []

    public init() {}

    public func update(touches newTouches: [FringeTouchPoint]) {
        guard touches != newTouches else { return }
        touches = newTouches
    }

    public func clear() {
        guard !touches.isEmpty else { return }
        touches = []
    }
}

/// Settings, live state and the edge listener's lifetime. The listener runs
/// only while gestures are on (`FringeEdgeTap`).
@MainActor
public final class FringeEngine: ObservableObject {
    private static let preferencesKey = "settings"

    @Published public var settings: FringeSettings = FringeSettings() {
        didSet {
            guard settings != oldValue else { return }
            guard !isLoadingSettings else { return }
            saveSettings()
            applySettings()
        }
    }

    @Published public private(set) var state: FringeLiveState = FringeLiveState()
    public let touchStream = FringeTouchStream()
    public private(set) var isVisualizerOpen = false
    @Published public private(set) var isAccessibilityGranted: Bool
    @Published public private(set) var isListening: Bool = false
    @Published public private(set) var isExportingLogs: Bool = false

    public private(set) var host: DropletHost?
    private var tap: (any FringeListening)?
    private var isLoadingSettings = false
    private var retryTimer: Timer?
    private var retryAttempts = 0
    private var screenshotProcess: Process?
    private var screenshotDeadlineWorkItem: DispatchWorkItem?
    private var screenshotLaunchTask: Task<Void, Never>?
    private var screenshotThumbnailTask: Task<Void, Never>?
    private var screenshotGeneration: UInt64 = 0
    private var logExportGeneration: UInt64 = 0
    private var logExportTask: Task<Void, Never>?
    private var logExportCopyTask: Task<Void, Never>?
    private weak var logExportSavePanel: NSSavePanel?
    private var lastStepHapticTime: TimeInterval = 0
    /// True while Fringe has the pointer detached for the current slide.
    private var isHoldingPointer = false
    /// True once the current slide has stepped and committed a hold, even if
    /// a stall has since let the pointer go; a clean lift then still puts it
    /// back.
    private var slideDidHold = false
    /// Where the pointer was when the current slide engaged, in global
    /// display coordinates (top-left origin); nil when this slide may not
    /// hold the pointer.
    private var slideStartPointer: CGPoint?
    private static let screenshotDeadlineSeconds: TimeInterval = 10.0
    private static let screenshotDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' h.mm.ss\u{202F}a"
        return formatter
    }()
    private var lifecycleCancellable: AnyCancellable?
    private var accessibilityObserver: NSObjectProtocol?
    private var accessibilityRefreshTask: Task<Void, Never>?
    private var sessionObservers: [NSObjectProtocol] = []
    private var isSessionActive = true

    /// Injected so tests can fake Accessibility and the event tap.
    private let isAccessibilityTrusted: () -> Bool
    private let makeListener: (FringeGestureConfig, @escaping (FringeGestureEffect) -> Void) -> any FringeListening

    public var shortcutLabel: String {
        if let shortcut = host?.shortcuts.currentShortcut(id: FringeDroplet.toggleShortcutID) {
            return shortcut.displayString
        }
        return String(dropletLocalized: "Set up")
    }

    public convenience init() {
        self.init(isAccessibilityTrusted: { AXIsProcessTrusted() },
                  makeListener: { FringeEdgeTap(config: $0, onEffect: $1) })
    }

    init(
        isAccessibilityTrusted: @escaping () -> Bool,
        makeListener: @escaping (FringeGestureConfig, @escaping (FringeGestureEffect) -> Void) -> any FringeListening
    ) {
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.makeListener = makeListener
        self.isAccessibilityGranted = isAccessibilityTrusted()
    }

    public func start(with host: DropletHost?) {
        self.host = host
        isSessionActive = isCurrentSessionOnConsole
        FringeLog.info("FringeEngine starting (sessionActive: \(isSessionActive))")
        host?.log.info("FringeEngine starting")
        loadSettings()
        setupAppLifecycleObservers()
        refreshAccessibilityStatus()
        applySettings()
    }

    public func setVisualizerOpen(_ isOpen: Bool) {
        guard isVisualizerOpen != isOpen else { return }
        isVisualizerOpen = isOpen
        tap?.setVisualizerOpen(isOpen)
        if !isOpen {
            touchStream.clear()
        }
    }

    public func stop() {
        FringeLog.info("FringeEngine stopping")
        host?.log.info("FringeEngine stopping")
        isVisualizerOpen = false
        lifecycleCancellable?.cancel()
        lifecycleCancellable = nil
        accessibilityRefreshTask?.cancel()
        accessibilityRefreshTask = nil
        if let accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
            self.accessibilityObserver = nil
        }
        for observer in sessionObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        sessionObservers.removeAll()
        dismissAccessibilityAlert()
        stopRetryTimer()
        stopListening()
        stopScreenshotProcess()
        cancelLogExport()
        // Defensive: whatever the flag says, never leave the pointer held.
        releasePointer(restore: false, force: true)
        host = nil
    }

    // MARK: - Log Export

    public func exportLogs() {
        guard !isExportingLogs, host != nil else { return }
        isExportingLogs = true
        logExportGeneration &+= 1
        let generation = logExportGeneration

        logExportTask = Task { @MainActor [weak self] in
            do {
                let archiveURL = try await FringeLogExporter.exportLogs()
                guard let self,
                      !Task.isCancelled,
                      self.logExportGeneration == generation,
                      self.host != nil else {
                    FringeLogExporter.removeExportArtifactOffMain(at: archiveURL)
                    if let self, self.logExportGeneration == generation {
                        self.isExportingLogs = false
                        self.logExportTask = nil
                    }
                    return
                }

                let panel = NSSavePanel()
                panel.title = String(dropletLocalized: "Export logs")
                panel.nameFieldStringValue = archiveURL.lastPathComponent
                panel.allowedContentTypes = [.zip]
                panel.canCreateDirectories = true
                self.logExportSavePanel = panel

                NSApp.activate(ignoringOtherApps: true)

                panel.begin { [weak self] response in
                    MainActor.assumeIsolated {
                        guard let self else {
                            FringeLogExporter.removeExportArtifactOffMain(at: archiveURL)
                            return
                        }
                        if self.logExportSavePanel === panel {
                            self.logExportSavePanel = nil
                        }
                        guard self.logExportGeneration == generation, self.host != nil else {
                            FringeLogExporter.removeExportArtifactOffMain(at: archiveURL)
                            return
                        }

                        let destinationURL = response == .OK ? panel.url : nil
                        guard let destinationURL else {
                            FringeLogExporter.removeExportArtifactOffMain(at: archiveURL)
                            self.isExportingLogs = false
                            self.logExportTask = nil
                            return
                        }

                        self.logExportCopyTask = Task.detached(priority: .utility) { [weak self] in
                            defer { FringeLogExporter.removeExportArtifact(at: archiveURL) }
                            do {
                                try Task.checkCancellation()
                                try FringeLogExporter.copyArchiveAtomically(from: archiveURL, to: destinationURL)
                            } catch is CancellationError {
                                // Cancelled when Fringe stopped.
                            } catch {
                                FringeLog.error("Export logs failed: \(error.localizedDescription)")
                            }
                            await MainActor.run { [weak self] in
                                guard let self, self.logExportGeneration == generation else { return }
                                self.isExportingLogs = false
                                self.logExportTask = nil
                                self.logExportCopyTask = nil
                            }
                        }
                    }
                }
            } catch {
                guard let self, self.logExportGeneration == generation else { return }
                self.isExportingLogs = false
                self.logExportTask = nil
                if !(error is CancellationError) {
                    FringeLog.error("Export logs failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func cancelLogExport() {
        logExportGeneration &+= 1
        logExportTask?.cancel()
        logExportTask = nil
        logExportCopyTask?.cancel()
        logExportCopyTask = nil
        if let panel = logExportSavePanel {
            logExportSavePanel = nil
            panel.cancel(nil)
        }
        isExportingLogs = false
    }

    func cancelPendingLogExportUI() {
        guard logExportCopyTask == nil else { return }
        cancelLogExport()
    }

    // MARK: - Persistence

    /// Fringe's own keys in Droppy's preferences (`host.preferences`), never
    /// `UserDefaults.standard`, which inside Droppy is Droppy's own settings.
    private func loadSettings() {
        guard let preferences = host?.preferences,
              let stored = preferences.value(forKey: Self.preferencesKey, as: FringeSettings.self) else { return }
        isLoadingSettings = true
        settings = stored
        isLoadingSettings = false
        FringeLog.info("Settings loaded: modifierGuard=\(settings.modifierGuard.rawValue) (\(settings.modifierGuard.label)), edges=[L:\(settings.leftAction.label), R:\(settings.rightAction.label), T:\(settings.topAction.label), B:\(settings.bottomAction.label)], restoresPointer=\(settings.restoresPointerAfterSlide), requireForceClick=\(settings.requireForceClick), requireNotchHover=\(settings.requireNotchHover), haptics=\(settings.hapticFeedbackEnabled)")
    }

    private func saveSettings() {
        guard !isLoadingSettings, let preferences = host?.preferences else { return }
        preferences.setValue(settings, forKey: Self.preferencesKey)
        FringeLog.debug("Settings saved: modifierGuard=\(settings.modifierGuard.rawValue) (\(settings.modifierGuard.label))")
    }

    // MARK: - Listener

    private func applySettings() {
        if !settings.restoresPointerAfterSlide {
            releasePointer(restore: false)
        }
        guard host != nil else { return }
        guard isSessionActive else {
            FringeLog.info("FringeEngine skipping listener start: user session is inactive")
            stopListening()
            stopRetryTimer()
            stopScreenshotProcess()
            return
        }
        guard settings.isEnabled else {
            stopListening()
            stopRetryTimer()
            stopScreenshotProcess()
            return
        }

        let granted = isAccessibilityTrusted()
        isAccessibilityGranted = granted
        if !granted {
            stopListening()
            startRetryTimer()
            return
        }

        stopRetryTimer()

        let config = FringeGestureConfig(settings: settings)
        FringeLog.info("Applying settings: enabled=\(settings.isEnabled), modifierGuard=\(settings.modifierGuard.rawValue) (\(settings.modifierGuard.label)), forceClick=\(settings.requireForceClick), notchHover=\(settings.requireNotchHover), margin=\(Int((settings.edgeMarginFraction * 100).rounded()))%, startZone=\(Int((settings.startZoneFraction * 100).rounded()))%, stepDist=\(Int((settings.stepDistance * 100).rounded()))%")
        if let tap, tap.isRunning {
            tap.update(config)
            tap.setVisualizerOpen(isVisualizerOpen)
            isListening = true
            return
        }
        // A listener that never started is replaced, not updated.
        stopListening()

        let tap = makeListener(config) { [weak self] effect in
            self?.apply(effect)
        }
        tap.setNotchHoverProvider { [weak self] in
            self?.isPointerOverNotch ?? false
        }
        self.tap = tap
        tap.setVisualizerOpen(isVisualizerOpen)
        tap.start()
        isListening = tap.isRunning

        if !isListening {
            startRetryTimer()
        }
    }

    var isPointerOverNotch: Bool {
        guard let geometry = host?.environment.notchGeometry,
              let screen = Self.targetScreen(for: geometry),
              let notchRect = Self.notchHitRect(for: geometry, in: screen.frame) else {
            return false
        }
        return Self.isPoint(NSEvent.mouseLocation, inInclusiveRect: notchRect)
    }

    static func targetScreen(for geometry: DropletNotchGeometry) -> NSScreen? {
        if geometry.displayID != 0,
           let matched = NSScreen.screens.first(where: {
               ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == geometry.displayID
           }) {
            return matched
        }
        if geometry.displayID == 0 || NSScreen.screens.count == 1 {
            return NSScreen.main ?? NSScreen.screens.first
        }
        return nil
    }

    static func notchHitRect(for geometry: DropletNotchGeometry, in screenFrame: CGRect) -> CGRect? {
        let width = geometry.closedWidth
        let height = geometry.closedHeight > 0 ? geometry.closedHeight : geometry.compactRowHeight
        guard width > 0, height > 0 else { return nil }
        let topInset = max(0, geometry.cutoutTopInset)
        let maxY = screenFrame.maxY - topInset
        let minY = maxY - height
        let minX = screenFrame.midX - (width * 0.5)
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    static func isPoint(_ point: CGPoint, inInclusiveRect rect: CGRect) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    private func stopListening() {
        tap?.stop()
        tap = nil
        // The stopped listener forgets its slide without a disengaged effect.
        releasePointer(restore: false)
        isListening = false
        if state != FringeLiveState() {
            state = FringeLiveState()
        }
        touchStream.clear()
    }

    // MARK: - Accessibility Retry

    private func startRetryTimer() {
        guard retryTimer == nil else { return }
        scheduleRetryTimer(interval: retryAttempts < 15 ? 1.0 : 5.0)
    }

    private func scheduleRetryTimer(interval: TimeInterval) {
        retryTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.retryAttempts += 1
                self.checkAccessibilityAndRetry()
                if self.retryAttempts == 15, self.retryTimer === timer {
                    self.scheduleRetryTimer(interval: 5.0)
                }
            }
        }
        timer.tolerance = interval * 0.25
        retryTimer = timer
    }

    private func stopRetryTimer() {
        retryTimer?.invalidate()
        retryTimer = nil
        retryAttempts = 0
    }

    private func checkAccessibilityAndRetry() {
        guard settings.isEnabled else {
            stopRetryTimer()
            dismissAccessibilityAlert()
            return
        }
        let granted = isAccessibilityTrusted()
        if granted != isAccessibilityGranted {
            isAccessibilityGranted = granted
            if granted {
                FringeLog.info("Fringe: Accessibility granted, starting listener")
                host?.log.info("Fringe: Accessibility granted, starting listener")
                dismissAccessibilityAlert()
                applySettings()
            } else {
                FringeLog.warning("Fringe: Accessibility revoked while enabled")
                host?.log.error("Fringe: Accessibility revoked while enabled")
                postAccessibilityAlert()
                stopListening()
            }
        } else if granted && !isListening {
            dismissAccessibilityAlert()
            applySettings()
        } else if !granted && isListening {
            postAccessibilityAlert()
            stopListening()
        }
    }

    public func refreshAccessibilityStatus() {
        let wasGranted = isAccessibilityGranted
        isAccessibilityGranted = isAccessibilityTrusted()
        if isAccessibilityGranted {
            dismissAccessibilityAlert()
            if settings.isEnabled && !isListening {
                applySettings()
            }
        } else if wasGranted && settings.isEnabled {
            postAccessibilityAlert()
            stopListening()
            startRetryTimer()
        }
    }

    public func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        let script = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: script) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Lifecycle & App Focus Observers

    private func setupAppLifecycleObservers() {
        lifecycleCancellable = NotificationCenter.default
            .publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshAccessibilityStatus()
                }
            }

        if let accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
            self.accessibilityObserver = nil
        }
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.accessibilityRefreshTask?.cancel()
                self.accessibilityRefreshTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard let self, !Task.isCancelled else { return }
                    self.accessibilityRefreshTask = nil
                    self.refreshAccessibilityStatus()
                }
            }
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in sessionObservers {
            workspaceCenter.removeObserver(observer)
        }
        let resignObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSessionActiveChanged(isActive: false, reason: "session resigned active")
            }
        }

        let becomeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSessionActiveChanged(isActive: true, reason: "session became active")
            }
        }

        let sleepObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSessionActiveChanged(isActive: false, reason: "screens did sleep")
            }
        }

        let wakeObserver = workspaceCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleSessionActiveChanged(isActive: true, reason: "screens did wake")
            }
        }

        sessionObservers = [resignObserver, becomeObserver, sleepObserver, wakeObserver]
    }

    private func handleSessionActiveChanged(isActive: Bool, reason: String) {
        let currentlyOnConsole = isCurrentSessionOnConsole
        let shouldBeActive = isActive && currentlyOnConsole
        guard isSessionActive != shouldBeActive else { return }
        isSessionActive = shouldBeActive

        if shouldBeActive {
            FringeLog.info("FringeEngine resumed (\(reason))")
            refreshAccessibilityStatus()
            if settings.isEnabled && !isListening {
                applySettings()
            }
        } else {
            FringeLog.info("FringeEngine paused (\(reason))")
            stopListening()
            stopRetryTimer()
            releasePointer(restore: false, force: true)
        }
    }

    private var isCurrentSessionOnConsole: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool else { return true }
        return onConsole
    }

    // MARK: - Accessibility HUD Alerts

    private func postAccessibilityAlert() {
        FringeHUD.presentAccessibilityAlert(host: host) { [weak self] in
            self?.openAccessibilitySettings()
        }
    }

    private func dismissAccessibilityAlert() {
        FringeHUD.dismissAccessibilityAlert(host: host)
    }

    // MARK: - Gestures

    private func apply(_ effect: FringeGestureEffect) {
        switch effect {
        case let .engaged(edge, action):
            state.isEngaged = true
            state.activeEdge = edge
            state.activeAction = action
            beginPointerSlide()
        case let .disengaged(liftedAll):
            // Only a slide that ended with every finger lifted puts the
            // pointer back; any other end just lets it go where it is.
            releasePointer(restore: liftedAll)
            state.isEngaged = false
            state.activeEdge = nil
            state.activeAction = .none
        case let .cornerTriggered(corner, action):
            FringeLog.info("Corner double-tap triggered: \(corner.label) for \(action.label)")
            if action == .screenshot {
                takeScreenshot()
            }
            guard settings.hapticFeedbackEnabled else { return }
            // .levelChange is the firm click macOS uses between pressure levels.
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        case .stepped:
            holdPointerIfWanted()
            guard settings.hapticFeedbackEnabled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastStepHapticTime >= 0.005 else { return }
            lastStepHapticTime = now
            // .levelChange is the firm click macOS uses between pressure levels.
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        case let .touchesUpdated(touches):
            touchStream.update(touches: touches)
        case .slideStalled:
            // No gesture event for a while: a lift may have been missed, or
            // the finger is resting. Let the pointer go but keep the start,
            // so the next step re-holds and a clean lift still puts it back.
            suspendPointerHold()
        }
    }

    // MARK: - Pointer hold

    /// A slide engaged: remember where the pointer is, if this slide may
    /// hold it. Nothing is held yet, so a pointer move that merely starts in
    /// an edge zone is never frozen.
    private func beginPointerSlide() {
        releasePointer(restore: false)
        guard settings.restoresPointerAfterSlide, (!Self.isAnyMouseButtonDown || settings.requireForceClick) else { return }
        slideStartPointer = CGEvent(source: nil)?.location
    }

    /// The slide's first step commits the hold: the pointer is detached from
    /// the trackpad, best effort (macOS honours it only while Droppy is the
    /// foreground app). The tap stays listen-only. Main thread only.
    private func holdPointerIfWanted() {
        guard settings.restoresPointerAfterSlide, !isHoldingPointer,
              slideStartPointer != nil, (!Self.isAnyMouseButtonDown || settings.requireForceClick) else { return }
        isHoldingPointer = true
        slideDidHold = true
        CGAssociateMouseAndMouseCursorPosition(0)
        FringeLog.debug("Pointer hold engaged (start: \(slideStartPointer.map { "(\(Int($0.x)), \(Int($0.y)))" } ?? "nil"))")
    }

    /// A stalled slide: re-associate the pointer, keep the slide's start.
    /// A missed lift can never end in a clean lift of this touch (a new
    /// finger has a new key), so the start is only ever used by this slide.
    private func suspendPointerHold() {
        guard isHoldingPointer else { return }
        isHoldingPointer = false
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Ends the slide's hold and forgets its start. With `restore`, and only
    /// when this slide committed a hold and no mouse button is down (or when
    /// the button was held specifically for Force Click), the
    /// pointer goes back to where the slide started if it moved; then it
    /// always follows the trackpad again (which also cancels the warp's
    /// local-event suppression). `force` re-associates even when the flags
    /// say nothing is held.
    private func releasePointer(restore: Bool, force: Bool = false) {
        let wasHolding = isHoldingPointer
        let didHold = slideDidHold
        let start = slideStartPointer
        isHoldingPointer = false
        slideDidHold = false
        slideStartPointer = nil
        guard wasHolding || didHold || force else { return }
        if restore, didHold, (!Self.isAnyMouseButtonDown || settings.requireForceClick),
           let start, let current = CGEvent(source: nil)?.location,
           hypot(current.x - start.x, current.y - start.y) > 1 {
            CGWarpMouseCursorPosition(start)
            FringeLog.debug("Pointer restored to (\(Int(start.x)), \(Int(start.y))) from (\(Int(current.x)), \(Int(current.y)))")
        } else if wasHolding || didHold {
            FringeLog.debug("Pointer released without restore (restore=\(restore), didHold=\(didHold))")
        }
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// A click-drag or drag lock is in progress: never hold or move the
    /// pointer then, or the dragged item would move with it.
    private static var isAnyMouseButtonDown: Bool {
        [CGMouseButton.left, .right, .center].contains {
            CGEventSource.buttonState(.combinedSessionState, button: $0)
        }
    }

    // MARK: - Screenshot

    func takeScreenshot() {
        stopScreenshotProcess()

        screenshotGeneration &+= 1
        let generation = screenshotGeneration
        let dateStr = Self.screenshotDateFormatter.string(from: Date())

        screenshotLaunchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let fileManager = FileManager.default
            let desktopURL = fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory() + "/Desktop")
            var candidateURL = desktopURL.appendingPathComponent("Screenshot \(dateStr).png")
            var suffix = 2
            while !Task.isCancelled && fileManager.fileExists(atPath: candidateURL.path) {
                candidateURL = desktopURL.appendingPathComponent("Screenshot \(dateStr) (\(suffix)).png")
                suffix += 1
            }
            let destinationURL = candidateURL

            guard !Task.isCancelled else { return }

            // droppykit-lint: allow process: macOS /usr/sbin/screencapture for corner double-tap screenshot action; runs with terminationHandler, 10s deadline, group kill(-pid, SIGTERM), and cancellation in stop()/deactivate()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = [destinationURL.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            process.terminationHandler = { [weak self] proc in
                let status = proc.terminationStatus
                Task { @MainActor [weak self] in
                    self?.handleScreenshotTermination(
                        generation: generation,
                        process: proc,
                        status: status,
                        destinationURL: destinationURL
                    )
                }
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                await MainActor.run { [weak self] in
                    guard let self, self.screenshotGeneration == generation else { return }
                    self.screenshotLaunchTask = nil
                    FringeLog.error("Failed to run screenshot process: \(error.localizedDescription)")
                }
                return
            }

            await MainActor.run { [weak self] in
                guard let self else {
                    process.terminationHandler = nil
                    if process.isRunning {
                        Task.detached(priority: .utility) { await Self.terminateProcess(process) }
                    }
                    return
                }
                guard !Task.isCancelled, self.screenshotGeneration == generation else {
                    process.terminationHandler = nil
                    if process.isRunning {
                        Task.detached(priority: .utility) { await Self.terminateProcess(process) }
                    }
                    return
                }

                self.screenshotLaunchTask = nil
                self.screenshotProcess = process

                if !process.isRunning {
                    self.handleScreenshotTermination(
                        generation: generation,
                        process: process,
                        status: process.terminationStatus,
                        destinationURL: destinationURL
                    )
                    return
                }

                let deadlineItem = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.screenshotGeneration == generation,
                              let active = self.screenshotProcess, active === process else { return }
                        self.screenshotGeneration &+= 1
                        self.screenshotProcess = nil
                        self.screenshotDeadlineWorkItem = nil
                        active.terminationHandler = nil
                        if active.isRunning {
                            FringeLog.warning("Screenshot process exceeded deadline; terminating")
                            Task.detached(priority: .utility) { await Self.terminateProcess(active) }
                        }
                    }
                }
                self.screenshotDeadlineWorkItem = deadlineItem
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.screenshotDeadlineSeconds, execute: deadlineItem)
            }
        }
    }

    private func handleScreenshotTermination(
        generation: UInt64,
        process: Process,
        status: Int32,
        destinationURL: URL
    ) {
        guard screenshotGeneration == generation else { return }
        screenshotGeneration &+= 1
        screenshotLaunchTask = nil
        screenshotDeadlineWorkItem?.cancel()
        screenshotDeadlineWorkItem = nil
        screenshotProcess = nil
        process.terminationHandler = nil

        if status == 0 {
            guard settings.hudFeedbackEnabled, host != nil else { return }
            screenshotThumbnailTask?.cancel()
            screenshotThumbnailTask = Task.detached(priority: .userInitiated) { [weak self] in
                let cgImage = FringeHUD.loadThumbnailCGImage(from: destinationURL)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.screenshotThumbnailTask = nil
                    guard self.settings.hudFeedbackEnabled, let host = self.host else { return }
                    FringeHUD.presentScreenshot(url: destinationURL, thumbnailCGImage: cgImage, host: host)
                }
            }
        } else {
            FringeLog.error("Screenshot process failed with exit code \(status)")
        }
    }

    func stopScreenshotProcess() {
        screenshotGeneration &+= 1
        screenshotLaunchTask?.cancel()
        screenshotLaunchTask = nil
        screenshotThumbnailTask?.cancel()
        screenshotThumbnailTask = nil
        screenshotDeadlineWorkItem?.cancel()
        screenshotDeadlineWorkItem = nil
        if let process = screenshotProcess {
            screenshotProcess = nil
            process.terminationHandler = nil
            if process.isRunning {
                Task.detached(priority: .utility) {
                    await Self.terminateProcess(process)
                }
            }
        }
    }

    nonisolated private static func terminateProcess(_ process: Process) async {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        let pgid = pid > 0 ? getpgid(pid) : -1
        let ownPgid = getpgrp()

        process.terminate()
        if pgid > 0 && pgid != ownPgid {
            kill(-pgid, SIGTERM)
        }

        // Wait briefly off the main thread before escalating to SIGKILL so a
        // stalled child cannot linger without blocking unrelated work.
        for _ in 0..<10 {
            guard process.isRunning else { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        if process.isRunning {
            if pgid > 0 && pgid != ownPgid {
                kill(-pgid, SIGKILL)
            }
            if pid > 0 && pid != getpid() {
                kill(pid, SIGKILL)
            }
        }
    }
}

// MARK: - The listener

/// What the listener reads: a copy of the settings it needs.
struct FringeGestureConfig: Sendable, Equatable {
    var leftAction: FringeAction
    var rightAction: FringeAction
    var topAction: FringeAction
    var bottomAction: FringeAction
    var topLeftCornerAction: FringeCornerAction
    var topRightCornerAction: FringeCornerAction
    var bottomLeftCornerAction: FringeCornerAction
    var bottomRightCornerAction: FringeCornerAction
    var margin: CGFloat
    var startZoneFraction: CGFloat
    var stepDistance: CGFloat
    var modifierGuard: ModifierGuard
    var requireForceClick: Bool
    var requireNotchHover: Bool

    init(settings: FringeSettings) {
        leftAction = settings.leftAction
        rightAction = settings.rightAction
        topAction = settings.topAction
        bottomAction = settings.bottomAction
        topLeftCornerAction = settings.topLeftCornerAction
        topRightCornerAction = settings.topRightCornerAction
        bottomLeftCornerAction = settings.bottomLeftCornerAction
        bottomRightCornerAction = settings.bottomRightCornerAction
        margin = CGFloat(min(max(settings.edgeMarginFraction, FringeSettings.edgeMarginRange.lowerBound),
                             FringeSettings.edgeMarginRange.upperBound))
        startZoneFraction = CGFloat(min(max(settings.startZoneFraction, FringeSettings.startZoneRange.lowerBound),
                                        FringeSettings.startZoneRange.upperBound))
        stepDistance = CGFloat(min(max(settings.stepDistance, FringeSettings.stepDistanceRange.lowerBound),
                                   FringeSettings.stepDistanceRange.upperBound))
        modifierGuard = settings.modifierGuard
        requireForceClick = settings.requireForceClick
        requireNotchHover = settings.requireNotchHover
    }

    func action(for edge: FringeEdge) -> FringeAction {
        switch edge {
        case .left: return leftAction
        case .right: return rightAction
        case .top: return topAction
        case .bottom: return bottomAction
        }
    }

    func action(for corner: FringeCorner) -> FringeCornerAction {
        switch corner {
        case .topLeft: return topLeftCornerAction
        case .topRight: return topRightCornerAction
        case .bottomLeft: return bottomLeftCornerAction
        case .bottomRight: return bottomRightCornerAction
        }
    }
}

enum FringeGestureEffect: Sendable, Equatable {
    case engaged(FringeEdge, FringeAction)
    /// `liftedAll`: the slide ended because every finger left the trackpad.
    case disengaged(liftedAll: Bool)
    case stepped(FringeAction, increase: Bool)
    case cornerTriggered(FringeCorner, FringeCornerAction)
    case touchesUpdated([FringeTouchPoint])
    /// An engaged slide has had no gesture event for `stallInterval`.
    case slideStalled
}

/// Implemented by FringeEdgeTap, and by a fake in tests.
@MainActor
protocol FringeListening: AnyObject {
    var isRunning: Bool { get }
    func start()
    func stop()
    func update(_ config: FringeGestureConfig)
    func setVisualizerOpen(_ isOpen: Bool)
    func setNotchHoverProvider(_ provider: @escaping () -> Bool)
}

extension FringeListening {
    func setNotchHoverProvider(_ provider: @escaping () -> Bool) {}
}

/// A listen-only tap on trackpad gesture events, on the main run loop, as
/// Fringe 1.0.1 had it. AppKit has to see these events on the main thread:
/// `NSEvent(cgEvent:)` asks the Text Services Manager for the input source,
/// which asserts the main queue, and on a thread of its own (1.0.2) that
/// assertion crashed Droppy. A listen-only tap never holds an event back, so
/// the main thread being busy delays only Fringe, not the user's input. The
/// callback does as little as it can: read the touches, step the tracker,
/// post a key when a step lands. Every member is used on the main thread
/// only.
///
/// The tap never holds this object directly. It holds a retained
/// `FringeEdgeTapReceiver` with a weak reference back, and that receiver is
/// let go only on a later turn of the main run loop after `stop()`: SkyLight
/// hands the callback a batch of events per message, so a callback can
/// still arrive after the listener stopped or was released mid-batch. Up to
/// 1.0.6 the tap held this object unretained, and such a late callback ran
/// on freed memory (crash reports: a jump to address 0 from `handle`, and a
/// release of freed storage in `endGesture`).
@MainActor
final class FringeEdgeTap: FringeListening {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var receiver: Unmanaged<FringeEdgeTapReceiver>?
    private var config: FringeGestureConfig
    private var tracker = FringeGestureTracker()
    private let onEffect: (FringeGestureEffect) -> Void
    private var isPointerOverNotch: () -> Bool
    private var isVisualizerOpen = false
    private var stallWorkItem: DispatchWorkItem?
    /// How long an engaged slide may go without a gesture event before a
    /// missed lift is assumed.
    static let stallInterval: TimeInterval = 0.5

    var isRunning: Bool { tap != nil }

    init(
        config: FringeGestureConfig,
        onEffect: @escaping (FringeGestureEffect) -> Void,
        isPointerOverNotch: @escaping () -> Bool = { true }
    ) {
        self.config = config
        self.onEffect = onEffect
        self.isPointerOverNotch = isPointerOverNotch
    }

    func update(_ config: FringeGestureConfig) {
        self.config = config
        FringeLog.info("Listener config updated: modifierGuard=\(config.modifierGuard.rawValue) (\(config.modifierGuard.label)), forceClick=\(config.requireForceClick), notchHover=\(config.requireNotchHover)")
    }

    func setVisualizerOpen(_ isOpen: Bool) {
        self.isVisualizerOpen = isOpen
    }

    func setNotchHoverProvider(_ provider: @escaping () -> Bool) {
        isPointerOverNotch = provider
    }

    func start() {
        guard tap == nil else { return }
        let receiver = Unmanaged.passRetained(FringeEdgeTapReceiver(listener: self))
        // droppykit-lint: allow event-tap: Fringe's one input, a listen-only tap on trackpad gesture events (never keys); it never alters or drops an event, and it runs only while gestures are on
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: NSEvent.EventTypeMask.gesture.rawValue,
            callback: { _, type, event, info in
                // The source is on the main run loop, so this is the main thread.
                guard let info else { return Unmanaged.passUnretained(event) }
                MainActor.assumeIsolated {
                    // The receiver is retained by the tap; its listener may be
                    // gone, and then the event is left alone.
                    _ = Unmanaged<FringeEdgeTapReceiver>.fromOpaque(info).takeUnretainedValue().listener?.handle(type, event)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: receiver.toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            receiver.release()
            FringeLog.warning("Fringe: the trackpad listener could not start; Droppy needs Accessibility")
            return
        }
        self.tap = tap
        self.source = source
        self.receiver = receiver
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        FringeLog.info("Trackpad gesture listener started (modifierGuard: \(config.modifierGuard.label), forceClick: \(config.requireForceClick), notchHover: \(config.requireNotchHover))")
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        tracker = FringeGestureTracker()
        cancelStallCheck()
        if let receiver {
            self.receiver = nil
            receiver.takeUnretainedValue().listener = nil
            // Let go on a later turn, once the batch SkyLight may be
            // delivering right now has run out.
            DispatchQueue.main.async { receiver.release() }
        }
        FringeLog.info("Trackpad gesture listener stopped")
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // Events went by unseen, perhaps the lift: end the slide, and let
            // no finger still down start another until every finger lifts.
            cancelStallCheck()
            if isVisualizerOpen {
                onEffect(.touchesUpdated([]))
            }
            for effect in tracker.abandonUntilLift() {
                onEffect(effect)
            }
            return
        }
        guard tap != nil,
              type.rawValue == NSEvent.EventType.gesture.rawValue,
              let nsEvent = NSEvent(cgEvent: event) else { return }

        let rawAllTouches = nsEvent.allTouches()
        var touches: [FringeTouch] = []
        touches.reserveCapacity(rawAllTouches.count)
        var activeTouches: [FringeTouchPoint] = []
        if isVisualizerOpen {
            activeTouches.reserveCapacity(rawAllTouches.count)
        }
        for nsTouch in rawAllTouches where nsTouch.type == .indirect {
            let touch = FringeTouch(
                key: nsTouch.identity.hash,
                phase: nsTouch.phase,
                isResting: nsTouch.isResting,
                position: nsTouch.normalizedPosition,
                deviceSize: nsTouch.deviceSize
            )
            touches.append(touch)
            if isVisualizerOpen && touch.phase != .ended && touch.phase != .cancelled {
                activeTouches.append(FringeTouchPoint(id: touch.key, position: touch.position, isResting: touch.isResting))
            }
        }
        guard !touches.isEmpty else { return }

        if isVisualizerOpen {
            onEffect(.touchesUpdated(activeTouches))
        }

        let flags: NSEvent.ModifierFlags = config.modifierGuard == .none
            ? []
            : NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))
        for effect in tracker.handle(touches, flags: flags, config: config, isPointerOverNotch: isPointerOverNotch) {
            // An effect can switch the gestures off, which stops this listener.
            guard self.tap != nil else { return }
            switch effect {
            case let .stepped(action, increase):
                FringeMediaKeys.step(action, increase: increase)
            case let .cornerTriggered(_, cornerAction):
                FringeMediaKeys.performCornerAction(cornerAction)
            default:
                break
            }
            onEffect(effect)
        }
        if tracker.isEngaged {
            rescheduleStallCheck()
        } else {
            cancelStallCheck()
        }
    }

    private func rescheduleStallCheck() {
        stallWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.slideStalled() }
        }
        stallWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stallInterval, execute: item)
    }

    private func cancelStallCheck() {
        stallWorkItem?.cancel()
        stallWorkItem = nil
    }

    private func slideStalled() {
        stallWorkItem = nil
        guard tap != nil, tracker.isEngaged else { return }
        FringeLog.info("Slide stalled: no gesture events for \(Self.stallInterval)s")
        onEffect(.slideStalled)
    }
}

/// What the event tap holds: retained by the tap, pointing back weakly, so
/// a callback that arrives after the listener is gone finds nothing to call.
@MainActor
final class FringeEdgeTapReceiver {
    weak var listener: FringeEdgeTap?

    init(listener: FringeEdgeTap) {
        self.listener = listener
    }
}

struct FringeTouch {
    let key: Int
    let phase: NSTouch.Phase
    let isResting: Bool
    let position: CGPoint
    /// The trackpad's size in points; zero when it does not say.
    let deviceSize: CGSize
}

/// One-finger drags that start on the trackpad's very edge, as well as corner
/// double-taps.
///
/// A corner that two enabled edges share (top left: the left and top edges;
/// bottom left and bottom right: a side edge and the bottom edge) is not
/// decided at touch-down. The finger's first movement decides it: mostly up
/// or down is the side edge, mostly sideways the top or bottom edge, and the
/// first step counts from where the finger landed.
struct FringeGestureTracker {
    /// How far a finger in a shared corner moves before its edge is picked,
    /// as a fraction of the trackpad's height (about 2 mm): past the jitter
    /// of a landing finger, and no more than the shortest step.
    static let cornerDecisionDistance: CGFloat = 0.02

    /// Maximum duration of a tap in seconds.
    static let maxTapDuration: TimeInterval = 0.35
    /// Maximum displacement for a tap (as fraction of trackpad).
    static let maxTapDisplacement: CGFloat = 0.035
    /// Maximum time interval between two taps to register as a double tap.
    static let doubleTapInterval: TimeInterval = 0.45
    /// Corner zone dimension from trackpad edge.
    static let cornerZoneSize: CGFloat = 0.12

    private struct TapCandidate {
        let touchKey: Int
        let startPos: CGPoint
        let startTime: TimeInterval
        let corner: FringeCorner?
        var maxDisplacement: CGFloat = 0
    }

    private struct CornerTapRecord {
        let corner: FringeCorner
        let timestamp: TimeInterval
        let pos: CGPoint
    }

    private var seenTouches: Set<Int> = []
    private var disqualifiedTouches: Set<Int> = []
    private var trackedTouchKey: Int?
    private var trackedEdge: FringeEdge?
    private var trackedAction: FringeAction = .none
    private var lastPos: CGFloat = 0
    private var accumulatedDelta: CGFloat = 0

    private var activeTapCandidate: TapCandidate?
    private var lastCornerTap: CornerTapRecord?
    private var didStepDuringGesture: Bool = false
    private var hasSkippedTrackDuringSwipe: Bool = false
    private var didLogModifierRejection: Bool = false
    private var didLogForceClickRejection: Bool = false
    private var totalStepsInSlide: Int = 0

    /// A touch that landed in a shared corner and has not moved far enough
    /// to say which edge it means, the edges it can still start and where it
    /// landed.
    private var pendingTouchKey: Int?
    private var pendingEdges: [FringeEdge] = []
    private var pendingStart: CGPoint = .zero

    var isEngaged: Bool { trackedTouchKey != nil }

    /// Set when events were missed: no touch starts a slide or a corner tap
    /// until every finger has lifted.
    private var disqualifiesUntilLift = false

    /// Events were missed (the tap was disabled): end any slide without a
    /// clean lift, and ignore every touch until the trackpad is clear.
    mutating func abandonUntilLift() -> [FringeGestureEffect] {
        var effects: [FringeGestureEffect] = []
        endGesture(&effects)
        disqualifiesUntilLift = true
        activeTapCandidate = nil
        lastCornerTap = nil
        didLogModifierRejection = false
        didLogForceClickRejection = false
        totalStepsInSlide = 0
        return effects
    }

    mutating func handle(
        _ rawTouches: [FringeTouch],
        flags: NSEvent.ModifierFlags,
        config: FringeGestureConfig,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        isPointerOverNotch: () -> Bool = { true }
    ) -> [FringeGestureEffect] {
        var effects: [FringeGestureEffect] = []

        // Touches that lifted or cancelled this event.
        for touch in rawTouches where touch.phase == .ended || touch.phase == .cancelled {
            seenTouches.remove(touch.key)
            disqualifiedTouches.remove(touch.key)

            if touch.phase == .ended, let candidate = activeTapCandidate, candidate.touchKey == touch.key {
                defer { activeTapCandidate = nil }
                guard config.modifierGuard.matches(flags: flags) else {
                    lastCornerTap = nil
                    continue
                }

                let duration = now - candidate.startTime
                let totalDisp = hypot(touch.position.x - candidate.startPos.x, touch.position.y - candidate.startPos.y)
                let maxDisp = max(candidate.maxDisplacement, totalDisp)

                if duration <= Self.maxTapDuration && maxDisp <= Self.maxTapDisplacement && !didStepDuringGesture {
                    // Valid tap in a corner
                    if let corner = candidate.corner, config.action(for: corner) != .none {
                        if let prev = lastCornerTap,
                           prev.corner == corner,
                           (now - prev.timestamp) <= Self.doubleTapInterval,
                           hypot(candidate.startPos.x - prev.pos.x, candidate.startPos.y - prev.pos.y) <= 0.08 {
                            // Double-tap in corner!
                            let action = config.action(for: corner)
                            effects.append(.cornerTriggered(corner, action))
                            lastCornerTap = nil
                        } else {
                            lastCornerTap = CornerTapRecord(corner: corner, timestamp: now, pos: candidate.startPos)
                        }
                    }
                }
            }

            if touch.key == pendingTouchKey {
                clearPending()
            }
            if touch.key == trackedTouchKey {
                // A clean lift with nothing left on the trackpad; a cancelled
                // touch or another finger still down is not.
                let liftedAll = touch.phase == .ended
                    && !rawTouches.contains { $0.phase != .ended && $0.phase != .cancelled }
                endGesture(&effects, liftedAll: liftedAll)
            }
        }

        // Touches still on the trackpad.
        let surfaceTouches = rawTouches.filter { $0.phase != .ended && $0.phase != .cancelled }

        // Every finger lifted: end cleanly and forget every touch.
        if surfaceTouches.isEmpty {
            endGesture(&effects)
            seenTouches.removeAll()
            disqualifiedTouches.removeAll()
            activeTapCandidate = nil
            disqualifiesUntilLift = false
            didLogModifierRejection = false
            didLogForceClickRejection = false
            totalStepsInSlide = 0
            return effects
        }

        // After missed events, every finger still down is ignored. A set of
        // touches that all just began means the old fingers are gone.
        if disqualifiesUntilLift {
            if surfaceTouches.allSatisfy({ $0.phase == .began }) {
                disqualifiesUntilLift = false
            } else {
                for touch in surfaceTouches {
                    seenTouches.insert(touch.key)
                    disqualifiedTouches.insert(touch.key)
                }
                activeTapCandidate = nil
                return effects
            }
        }

        // A resting palm or a second finger is never an edge drag: stop, and
        // never let any of these touches start one. If already engaged with a single
        // finger, don't prematurely kill it if macOS trackpad firmware flags perimeter
        // resting state on that moving contact.
        if surfaceTouches.count > 1 || (!isEngaged && surfaceTouches.contains(where: { $0.isResting })) {
            endGesture(&effects)
            for touch in surfaceTouches {
                disqualifiedTouches.insert(touch.key)
            }
            // One resting finger can still tap: the firmware often flags corner contacts as resting.
            if surfaceTouches.count == 1, let touch = surfaceTouches.first, config.modifierGuard.matches(flags: flags) {
                if allowTouchStart(touch, config: config, includeSlides: false, isPointerOverNotch: isPointerOverNotch) {
                    trackTap(touch, now: now)
                    seenTouches.insert(touch.key)
                }
            } else {
                activeTapCandidate = nil
                if !config.modifierGuard.matches(flags: flags) {
                    lastCornerTap = nil
                }
            }
            return effects
        }

        // The key the user asked to hold, if any.
        guard config.modifierGuard.matches(flags: flags) else {
            if isEngaged {
                FringeLog.info("Edge disengaged: modifierGuard '\(config.modifierGuard.label)' released")
            } else if config.modifierGuard != .none, !didLogModifierRejection {
                didLogModifierRejection = true
                FringeLog.debug("Touch ignored: modifierGuard '\(config.modifierGuard.label)' not held (active flags: 0x\(String(flags.rawValue, radix: 16)))")
            }
            endGesture(&effects)
            activeTapCandidate = nil
            lastCornerTap = nil
            return effects
        }
        didLogModifierRejection = false

        if config.requireForceClick {
            let isMouseButtonDown = CGEventSource.buttonState(.combinedSessionState, button: .left)
            if !isMouseButtonDown {
                if isEngaged {
                    FringeLog.info("Edge disengaged: Force click released")
                } else if !didLogForceClickRejection {
                    didLogForceClickRejection = true
                    FringeLog.debug("Touch ignored: requireForceClick enabled and trackpad not pressed")
                }
                endGesture(&effects)
                activeTapCandidate = nil
                lastCornerTap = nil
                return effects
            }
        }
        didLogForceClickRejection = false

        let margin = config.margin

        if let touch = surfaceTouches.first {
            if allowTouchStart(touch, config: config, includeSlides: true, isPointerOverNotch: isPointerOverNotch) {
                trackTap(touch, now: now)
            }
        }

        // Not dragging yet: this touch may start a drag. One picked in a
        // shared corner steps right below, counted from where the finger
        // landed, so no travel is lost to the decision; one that engaged at
        // touch-down has travelled nothing yet and steps nothing.
        if !isEngaged, let touch = surfaceTouches.first {
            beginIfAtStartZone(touch, config: config, effects: &effects)
        }

        if isEngaged {
            guard let touch = surfaceTouches.first,
                  touch.key == trackedTouchKey,
                  let edge = trackedEdge,
                  trackedAction != .none else {
                endGesture(&effects)
                return effects
            }

            let pos = touch.position

            // Wandering into the middle of the trackpad ends the drag.
            // Horizontal edges (top and bottom) allow extra displacement to
            // accommodate the hand's natural wrist arc when sliding horizontally.
            let maxInwardDisplacement = max(margin * 2.5, 0.12)
            let maxInwardHorizontalDisplacement = max(margin * 3.5, 0.18)
            let hasWanderedIntoCenter: Bool
            switch edge {
            case .left:
                hasWanderedIntoCenter = pos.x > maxInwardDisplacement
            case .right:
                hasWanderedIntoCenter = pos.x < (1.0 - maxInwardDisplacement)
            case .top:
                hasWanderedIntoCenter = pos.y < (1.0 - maxInwardHorizontalDisplacement)
            case .bottom:
                hasWanderedIntoCenter = pos.y > maxInwardHorizontalDisplacement
            }
            if hasWanderedIntoCenter {
                FringeLog.info("Edge disengaged: wandered into center from \(edge.label)")
                endGesture(&effects)
                return effects
            }

            // Up raises on the side edges, right raises on the top and bottom.
            let currentPos: CGFloat
            switch edge {
            case .left, .right: currentPos = pos.y
            case .top, .bottom: currentPos = pos.x
            }

            accumulatedDelta += currentPos - lastPos
            lastPos = currentPos

            let stepDist = config.stepDistance
            if accumulatedDelta >= stepDist {
                let steps = Int(accumulatedDelta / stepDist)
                accumulatedDelta -= CGFloat(steps) * stepDist
                if trackedAction == .media {
                    if !hasSkippedTrackDuringSwipe {
                        effects.append(.stepped(.media, increase: true))
                        hasSkippedTrackDuringSwipe = true
                        didStepDuringGesture = true
                        totalStepsInSlide += 1
                        FringeLog.info("Edge step: media skip track forward (total steps: \(totalStepsInSlide))")
                    }
                } else {
                    let count = min(4, steps)
                    for _ in 0..<count {
                        effects.append(.stepped(trackedAction, increase: true))
                    }
                    didStepDuringGesture = true
                    totalStepsInSlide += count
                    FringeLog.info("Edge step: \(trackedAction.label) +\(count) (total steps: \(totalStepsInSlide), accumulated delta: \(String(format: "%.3f", accumulatedDelta)))")
                }
            } else if accumulatedDelta <= -stepDist {
                let steps = Int((-accumulatedDelta) / stepDist)
                accumulatedDelta += CGFloat(steps) * stepDist
                if trackedAction == .media {
                    if !hasSkippedTrackDuringSwipe {
                        effects.append(.stepped(.media, increase: false))
                        hasSkippedTrackDuringSwipe = true
                        didStepDuringGesture = true
                        totalStepsInSlide += 1
                        FringeLog.info("Edge step: media skip track backward (total steps: \(totalStepsInSlide))")
                    }
                } else {
                    let count = min(4, steps)
                    for _ in 0..<count {
                        effects.append(.stepped(trackedAction, increase: false))
                    }
                    didStepDuringGesture = true
                    totalStepsInSlide += count
                    FringeLog.info("Edge step: \(trackedAction.label) -\(count) (total steps: \(totalStepsInSlide), accumulated delta: \(String(format: "%.3f", accumulatedDelta)))")
                }
            }
            return effects
        }
        return effects
    }

    /// Evaluates the notch-hover guard once when a new touch could start an edge
    /// drag or a corner tap. Returns false if the touch must be skipped until lift.
    private mutating func allowTouchStart(
        _ touch: FringeTouch,
        config: FringeGestureConfig,
        includeSlides: Bool,
        isPointerOverNotch: () -> Bool
    ) -> Bool {
        guard config.requireNotchHover,
              !seenTouches.contains(touch.key) else {
            return true
        }

        let mayStartTap = activeTapCandidate == nil
            && (Self.corner(at: touch.position).map { config.action(for: $0) != .none } ?? false)
        let mayStartSlide = includeSlides
            && !isEngaged
            && Self.isInAnyEnabledStartZone(at: touch.position, config: config)

        guard mayStartTap || mayStartSlide else {
            return true
        }

        guard isPointerOverNotch() else {
            seenTouches.insert(touch.key)
            disqualifiedTouches.insert(touch.key)
            lastCornerTap = nil
            FringeLog.debug("Touch ignored: requireNotchHover enabled and pointer not over notch")
            return false
        }
        return true
    }

    private static func isInAnyEnabledStartZone(at pos: CGPoint, config: FringeGestureConfig) -> Bool {
        let startMargin = max(config.margin, 0.055)
        let startZone = config.startZoneFraction

        if config.leftAction != .none,
           pos.x <= startMargin,
           (pos.y <= startZone) || (pos.y >= 1.0 - startZone) {
            return true
        }
        if config.rightAction != .none,
           pos.x >= 1.0 - startMargin,
           (pos.y <= startZone) || (pos.y >= 1.0 - startZone) {
            return true
        }
        if config.topAction != .none,
           pos.y >= 1.0 - startMargin,
           (pos.x <= startZone) || (pos.x >= max(0.50, 1.0 - startZone - 0.15) && pos.x <= 0.85) {
            return true
        }
        if config.bottomAction != .none,
           pos.y <= startMargin,
           (pos.x <= startZone) || (pos.x >= 1.0 - startZone) {
            return true
        }
        return false
    }

    private mutating func trackTap(_ touch: FringeTouch, now: TimeInterval) {
        if activeTapCandidate == nil && !seenTouches.contains(touch.key) {
            let corner = Self.corner(at: touch.position)
            if corner != nil {
                activeTapCandidate = TapCandidate(
                    touchKey: touch.key,
                    startPos: touch.position,
                    startTime: now,
                    corner: corner,
                    maxDisplacement: 0
                )
            }
        } else if var candidate = activeTapCandidate, candidate.touchKey == touch.key {
            let disp = hypot(touch.position.x - candidate.startPos.x, touch.position.y - candidate.startPos.y)
            candidate.maxDisplacement = max(candidate.maxDisplacement, disp)
            if candidate.maxDisplacement > Self.maxTapDisplacement * 1.5 {
                activeTapCandidate = nil
            } else {
                activeTapCandidate = candidate
            }
        }
    }

    /// Corner region check for double-tap gestures.
    static func corner(at pos: CGPoint) -> FringeCorner? {
        let size = cornerZoneSize
        let isLeft = pos.x <= size
        let isRight = pos.x >= (1.0 - size)
        let isBottom = pos.y <= size
        let isTop = pos.y >= (1.0 - size)

        if isTop && isLeft { return .topLeft }
        if isTop && isRight { return .topRight }
        if isBottom && isLeft { return .bottomLeft }
        if isBottom && isRight { return .bottomRight }
        return nil
    }

    /// A drag starts only on an enabled edge's own start zone: the outer start zones
    /// of the side and bottom edges, or the top edge's left start zone and its
    /// middle-right stretch (leaving the top right corner to Notification Center).
    /// A touch that lands anywhere else never starts one. In a corner two enabled
    /// edges share, the touch waits until its first movement says which edge
    /// it means.
    private mutating func beginIfAtStartZone(_ touch: FringeTouch, config: FringeGestureConfig, effects: inout [FringeGestureEffect]) {
        let pos = touch.position
        let touchKey = touch.key

        if !seenTouches.contains(touchKey) {
            seenTouches.insert(touchKey)
            if !Self.isInAnyEnabledStartZone(at: pos, config: config) {
                disqualifiedTouches.insert(touchKey)
            }
        }
        guard !disqualifiedTouches.contains(touchKey) else { return }

        // Waiting in a shared corner: engage once the finger has moved far
        // enough to pick an edge, counting from where it landed.
        if pendingTouchKey == touchKey {
            let edges = pendingEdges.filter { config.action(for: $0) != .none }
            guard !edges.isEmpty else {
                // Both edges were turned off under the finger: look again.
                clearPending()
                return
            }
            guard let edge = Self.cornerEdge(of: edges, from: pendingStart, to: touch) else { return }
            let start = pendingStart
            clearPending()
            engage(edge, action: config.action(for: edge), touchKey: touchKey, from: start, forceClick: config.requireForceClick, effects: &effects)
            return
        }
        clearPending()

        let edges = Self.startEdges(at: pos, config: config)
        if edges.count > 1 {
            pendingTouchKey = touchKey
            pendingEdges = edges
            pendingStart = pos
        } else if let edge = edges.first {
            engage(edge, action: config.action(for: edge), touchKey: touchKey, from: pos, forceClick: config.requireForceClick, effects: &effects)
        }
    }

    /// The enabled edges whose start zone holds this point. There are two
    /// only in a corner a side edge shares with the top or bottom edge.
    private static func startEdges(at pos: CGPoint, config: FringeGestureConfig) -> [FringeEdge] {
        let margin = config.margin
        let startZone = config.startZoneFraction
        var edges: [FringeEdge] = []

        // Top edge: from the left start zone rightward, or from the right zone
        // leftward (leaving the top right corner to Notification Center).
        if config.topAction != .none {
            let isAtTopEdge = pos.y >= (1.0 - margin)
            let isAtLeftOrigin = pos.x <= startZone
            let isAtRightOrigin = pos.x >= max(0.50, 1.0 - startZone - 0.15) && pos.x <= 0.85
            if isAtTopEdge && (isAtLeftOrigin || isAtRightOrigin) {
                edges.append(.top)
            }
        }

        // Left edge: from its bottom start zone up, or its top start zone down.
        if config.leftAction != .none {
            let isAtLeftEdge = pos.x <= margin
            let isAtOrigin = (pos.y <= startZone) || (pos.y >= 1.0 - startZone)
            if isAtLeftEdge && isAtOrigin {
                edges.append(.left)
            }
        }

        // Right edge: the same, on the right.
        if config.rightAction != .none {
            let isAtRightEdge = pos.x >= (1.0 - margin)
            let isAtOrigin = (pos.y <= startZone) || (pos.y >= 1.0 - startZone)
            if isAtRightEdge && isAtOrigin {
                edges.append(.right)
            }
        }

        // Bottom edge, when one is set: from its left start zone rightward, or its
        // right start zone leftward. We allow up to max(margin, 0.055) vertically
        // so real thumb/finger pads touching along the bottom rim start reliably.
        if config.bottomAction != .none {
            let isAtBottomEdge = pos.y <= max(margin, 0.055)
            let isAtOrigin = (pos.x <= startZone) || (pos.x >= 1.0 - startZone)
            if isAtBottomEdge && isAtOrigin {
                edges.append(.bottom)
            }
        }

        return edges
    }

    /// The edge a finger in a shared corner means, once it is
    /// `cornerDecisionDistance` from where it landed: mostly up or down is
    /// the side edge, mostly sideways the top or bottom edge. Movement is measured
    /// in the trackpad's own proportions when it reports its size, so a 45 degree
    /// drag on a wide trackpad reads as the diagonal it is. Nil while the finger is closer.
    private static func cornerEdge(of edges: [FringeEdge], from start: CGPoint, to touch: FringeTouch) -> FringeEdge? {
        let size = touch.deviceSize
        let aspect = size.width > 0 && size.height > 0 ? size.width / size.height : 1
        let dx = (touch.position.x - start.x) * aspect
        let dy = touch.position.y - start.y
        guard hypot(dx, dy) >= cornerDecisionDistance else { return nil }
        let isMostlyVertical = abs(dy) > abs(dx)
        return edges.first { $0.tracksVerticalMovement == isMostlyVertical } ?? edges.first
    }

    private mutating func engage(_ edge: FringeEdge, action: FringeAction, touchKey: Int, from start: CGPoint, forceClick: Bool = false, effects: inout [FringeGestureEffect]) {
        trackedTouchKey = touchKey
        trackedEdge = edge
        trackedAction = action
        switch edge {
        case .left, .right: lastPos = start.y
        case .top, .bottom: lastPos = start.x
        }
        accumulatedDelta = 0
        totalStepsInSlide = 0
        didStepDuringGesture = false
        hasSkippedTrackDuringSwipe = false
        effects.append(.engaged(edge, action))
        FringeLog.info("Edge engaged: \(edge.label) for \(action.label) (start: (\(String(format: "%.2f", start.x)), \(String(format: "%.2f", start.y))), forceClick: \(forceClick))")
    }

    private mutating func clearPending() {
        pendingTouchKey = nil
        pendingEdges = []
    }

    private mutating func endGesture(_ effects: inout [FringeGestureEffect], liftedAll: Bool = false) {
        if isEngaged {
            effects.append(.disengaged(liftedAll: liftedAll))
            let edgeLabel = trackedEdge?.label ?? "unknown"
            let actionLabel = trackedAction.label
            FringeLog.info("Edge disengaged: \(edgeLabel) for \(actionLabel) (steps: \(totalStepsInSlide), liftedAll: \(liftedAll), didStep: \(didStepDuringGesture))")
        }
        trackedTouchKey = nil
        trackedEdge = nil
        trackedAction = .none
        accumulatedDelta = 0
        totalStepsInSlide = 0
        didStepDuringGesture = false
        hasSkippedTrackDuringSwipe = false
        clearPending()
    }
}

private extension FringeEdge {
    /// The left and right edges follow the finger up and down.
    var tracksVerticalMovement: Bool {
        switch self {
        case .left, .right: return true
        case .top, .bottom: return false
        }
    }
}

/// The hardware media keys, posted the way a keyboard's volume, media and
/// brightness keys arrive, so macOS changes the level and Droppy shows its
/// own HUD for it.
enum FringeMediaKeys {
    // NX_KEYTYPE_SOUND_UP / _DOWN, NX_KEYTYPE_BRIGHTNESS_UP / _DOWN,
    // NX_KEYTYPE_MUTE, NX_KEYTYPE_PLAY, NX_KEYTYPE_FAST, NX_KEYTYPE_REWIND,
    // NX_KEYTYPE_ILLUMINATION_UP / _DOWN (IOKit's ev_keymap.h).
    private static let soundUp: Int32 = 0
    private static let soundDown: Int32 = 1
    private static let brightnessUp: Int32 = 2
    private static let brightnessDown: Int32 = 3
    private static let muteKey: Int32 = 7
    private static let playKey: Int32 = 16
    private static let fastKey: Int32 = 19
    private static let rewindKey: Int32 = 20
    private static let illuminationUp: Int32 = 21
    private static let illuminationDown: Int32 = 22

    static func step(_ action: FringeAction, increase: Bool) {
        FringeLog.debug("Posting media key step for \(action.label) (\(increase ? "+" : "-"))")
        switch action {
        case .volume:
            post(increase ? soundUp : soundDown)
        case .brightness:
            post(increase ? brightnessUp : brightnessDown)
        case .keyboardBrightness:
            post(increase ? illuminationUp : illuminationDown)
        case .media:
            post(increase ? fastKey : rewindKey)
        case .none:
            break
        }
    }

    static func playPause() {
        post(playKey)
    }

    static func mute() {
        post(muteKey)
    }

    static func performCornerAction(_ action: FringeCornerAction) {
        switch action {
        case .none, .screenshot:
            break
        case .mute:
            mute()
        case .playPause:
            playPause()
        }
    }

    /// One key press and its release, as system-defined events (subtype 8).
    private static func post(_ keyCode: Int32) {
        for state in [0xA, 0xB] as [Int32] {
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: Int((keyCode << 16) | (state << 8)),
                data2: -1
            )
            // droppykit-lint: allow synthetic-input: the media, volume, brightness and keyboard backlight keys only (NX_KEYTYPE system events, no character, no pointer), what Fringe is for: there is no public API that sets display brightness or the keyboard backlight
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
