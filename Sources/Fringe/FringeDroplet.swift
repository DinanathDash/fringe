//
//  FringeDroplet.swift
//  Fringe
//

import AppKit
import Combine
@_weakLinked import DroppyKit
import Foundation
import SwiftUI

@objc(FringePrincipal)
public final class FringePrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { FringeDroplet() }
}

@MainActor
public final class FringeDroplet: NSObject, ObservableObject, Droplet {
    public nonisolated static let id: DropletID = "fringe"
    public static let widgetID: ShelfWidgetID = "fringe.main"
    public static let toggleShortcutID = "fringe.toggle"
    public static let visualizerSurfaceID: ExpandedSurfaceID = "fringe.visualizer"
    private var visualizerPresentation: ExpandedSurfacePresentation? 

    public let engine = FringeEngine()
    public private(set) var host: DropletHost?

    public override init() {
        super.init()
    }

    public func activate(host: DropletHost) throws {
        self.host = host
        FringeRotatingFileLogSink.setup()
        FringeLog.info("Fringe activated")
        host.log.info("Fringe activated")

        host.shortcuts.register(
            id: Self.toggleShortcutID,
            title: String(dropletLocalized: "Pause or resume Fringe gestures"),
            defaultShortcut: nil
        ) { [weak self] in
            self?.toggleEnabled()
        }

        engine.start(with: host)
    }

    public func deactivate() {
        FringeLog.info("Fringe deactivating")
        dismissVisualizer()
        host?.shortcuts.unregister(id: Self.toggleShortcutID)
        engine.stop()
        FringeRotatingFileLogSink.shared.close()
        host = nil
    }

    // MARK: - Actions

    public func presentVisualizer() {
        guard let host else { return }
        let request = ExpandedSurfacePresentationRequest(surfaceID: Self.visualizerSurfaceID, opensShelf: true)
        guard let presentation = host.notchSurface.presentExpandedSurface(request) else { return }
        visualizerPresentation = presentation
        engine.setVisualizerOpen(true)
    }

    public func dismissVisualizer() {
        engine.setVisualizerOpen(false)
        host?.notchSurface.dismissExpandedSurface(Self.visualizerSurfaceID)
        visualizerPresentation = nil
    }

    public func toggleEnabled(showHUD: Bool = true) {
        engine.settings.isEnabled.toggle()
        FringeLog.info("Fringe gestures \(engine.settings.isEnabled ? "on" : "paused")")
        host?.log.info("Fringe gestures \(engine.settings.isEnabled ? "on" : "paused")")
        if showHUD && engine.settings.hudFeedbackEnabled {
            FringeHUD.presentToggle(isEnabled: engine.settings.isEnabled, host: host)
        }
    }
}

// MARK: - Shelf widget

extension FringeDroplet: ShelfWidgetProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: Self.widgetID,
                title: String(dropletLocalized: "Fringe"),
                systemImage: "slider.vertical.3",
                layoutTraits: ShelfWidgetLayoutTraits(
                    preferredSoloWidth: 415,
                    preferredPairedWidth: 200,
                    contentHeight: .fixed(FringeWidgetView.contentHeight),
                    notchWrap: ShelfWidgetNotchWrapTraits(headerHeight: 34, besideExtent: 78)
                )
            )
        ]
    }

    public func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView {
        AnyView(FringeWidgetView(engine: engine, context: context, toggle: { [weak self] in
            self?.toggleEnabled()
        }, onOpenVisualizer: { [weak self] in
            self?.presentVisualizer()
        }))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

// MARK: - Settings pane

extension FringeDroplet: SettingsPaneProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(FringeSettingsPane(engine: engine))
    }

    public var settingsSearchEntries: [SettingsSearchEntry] {
        [
            SettingsSearchEntry(title: String(dropletLocalized: "Edge gestures"), keywords: ["enable", "pause", "trackpad"], anchorID: "fringe.edgeGestures"),
            SettingsSearchEntry(title: String(dropletLocalized: "Put the pointer back after a slide"), keywords: ["cursor", "pointer", "restore"], anchorID: "fringe.restorePointer"),
            SettingsSearchEntry(title: String(dropletLocalized: "Haptic feedback"), keywords: ["click", "force touch", "vibration"], anchorID: "fringe.haptics"),
            SettingsSearchEntry(title: String(dropletLocalized: "HUD feedback"), keywords: ["screenshot", "pill", "notification"], anchorID: "fringe.hudFeedback"),
            SettingsSearchEntry(title: String(dropletLocalized: "Pause shortcut"), keywords: ["keyboard", "shortcut", "toggle"], anchorID: "fringe.pauseShortcut"),
            SettingsSearchEntry(title: String(dropletLocalized: "Corners"), keywords: ["double tap", "mute", "screenshot", "play", "pause"], anchorID: "fringe.corners"),
            SettingsSearchEntry(title: String(dropletLocalized: "Edges"), keywords: ["volume", "brightness", "backlight", "skip", "track", "slide"], anchorID: "fringe.edges"),
            SettingsSearchEntry(title: String(dropletLocalized: "Hold a key to drag"), keywords: ["modifier", "fn", "option", "control", "command"], anchorID: "fringe.modifierGuard"),
            SettingsSearchEntry(title: String(dropletLocalized: "Require Force Click to drag"), keywords: ["palm", "pressure", "force click"], anchorID: "fringe.forceClick"),
            SettingsSearchEntry(title: String(dropletLocalized: "Only when hovering the notch"), keywords: ["notch", "hover", "pointer", "cursor", "accidental", "taps"], anchorID: "fringe.notchHover"),
            SettingsSearchEntry(title: String(dropletLocalized: "Edge width"), keywords: ["margin", "width", "zone"], anchorID: "fringe.edgeWidth"),
            SettingsSearchEntry(title: String(dropletLocalized: "Start zone"), keywords: ["corner", "start", "threshold"], anchorID: "fringe.startZone"),
            SettingsSearchEntry(title: String(dropletLocalized: "Travel per step"), keywords: ["sensitivity", "distance", "step"], anchorID: "fringe.stepDistance"),
            SettingsSearchEntry(title: String(dropletLocalized: "Logs"), keywords: ["diagnostics", "export", "finder"], anchorID: "fringe.logs"),
            SettingsSearchEntry(title: String(dropletLocalized: "Reset to defaults"), keywords: ["restore", "reset", "defaults"], anchorID: "fringe.reset")
        ]
    }
}

// MARK: - HUD

extension FringeDroplet: HUDPresenting {}

// MARK: - Expanded Surface (Trackpad Visualizer)

extension FringeDroplet: ExpandedSurfaceHosting, ExpandedSurfaceProviding {
    public var expandedSurfaceProvider: (any ExpandedSurfaceProviding)? { self }

    public var expandedSurfaces: [ExpandedSurfaceDescriptor] {
        [
            ExpandedSurfaceDescriptor(
                id: Self.visualizerSurfaceID,
                title: String(dropletLocalized: "Trackpad visualizer"),
                systemImage: "macbook.and.ipad",
                suppresses: [.shelfWidgets, .autoCollapse],
                header: ShelfWidgetHeaderTraits(height: 34, besideExtent: 170)
            )
        ]
    }

    public func makeExpandedSurfaceView(_ id: ExpandedSurfaceID, context: ExpandedSurfaceContext) -> AnyView {
        guard id == Self.visualizerSurfaceID else { return AnyView(EmptyView()) }
        return AnyView(
            FringeVisualizerView(engine: engine, context: context) { [weak self] in
                self?.dismissVisualizer()
            }
        )
    }

    public func expandedSurfaceSize(_ id: ExpandedSurfaceID, fitting proposal: ExpandedSurfaceSizeProposal) -> CGSize? {
        CGSize(width: max(480, proposal.standardSize.width), height: 320)
    }

    public func expandedSurfaceDidDismiss(
        _ id: ExpandedSurfaceID,
        presentation: ExpandedSurfacePresentation,
        reason: ExpandedSurfaceDismissalReason
    ) {
        if id == Self.visualizerSurfaceID || visualizerPresentation == presentation {
            engine.setVisualizerOpen(false)
            visualizerPresentation = nil
        }
    }
}
