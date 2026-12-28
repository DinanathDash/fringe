//
//  FringeSettingsPane.swift
//  Fringe
//

import AppKit
@_weakLinked import DroppyKit
import SwiftUI

public struct FringeSettingsPane: View {
    @ObservedObject var engine: FringeEngine
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?

    public init(engine: FringeEngine) {
        self.engine = engine
    }

    public var body: some View {
        DropletSettingsPane {
            gesturesAndFeedbackSection
            cornersSection
            edgesSection
            accuracySection
            diagnosticsAndResetSection
        }
        .onAppear {
            engine.refreshAccessibilityStatus()
        }
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
        }
    }

    // MARK: - 1. Gestures & Feedback

    private var gesturesAndFeedbackSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(String(dropletLocalized: "Gestures and feedback")))
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(dropletLocalized: "Edge gestures"),
                    subtitle: String(dropletLocalized: "Turn off to pause Fringe without removing it."),
                    isOn: $engine.settings.isEnabled
                )
                .dropletSettingsSearchAnchor("fringe.edgeGestures")

                DropletToggleRow(
                    title: String(dropletLocalized: "Put the pointer back after a slide"),
                    subtitle: String(dropletLocalized: "When you lift your finger after an edge slide, the pointer returns to where the slide started."),
                    isOn: $engine.settings.restoresPointerAfterSlide
                )
                .dropletSettingsSearchAnchor("fringe.restorePointer")

                DropletToggleRow(
                    title: String(dropletLocalized: "Haptic feedback"),
                    subtitle: String(dropletLocalized: "A click from the trackpad at every step."),
                    isOn: $engine.settings.hapticFeedbackEnabled
                )
                .dropletSettingsSearchAnchor("fringe.haptics")

                DropletToggleRow(
                    title: String(dropletLocalized: "HUD feedback"),
                    subtitle: String(dropletLocalized: "Show card previews for screenshots and status pills when pausing gestures."),
                    isOn: $engine.settings.hudFeedbackEnabled
                )
                .dropletSettingsSearchAnchor("fringe.hudFeedback")

                DropletControlRow(
                    title: String(dropletLocalized: "Pause shortcut"),
                    infoTip: String(dropletLocalized: "Set it on Droppy's Shortcuts page.")
                ) {
                    Button(engine.shortcutLabel) {
                        _ = engine.host?.workspace.openShortcuts()
                    }
                }
                .dropletSettingsSearchAnchor("fringe.pauseShortcut")
            }
        }
    }

    // MARK: - 2. Corners

    private var cornersSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(String(dropletLocalized: "Corners")))
                DropletText("Double-tap any corner to trigger an action (Mute, Screenshots, Play / Pause).")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                cornerRow(.topLeft, groupPosition: .top)
                cornerRow(.topRight, groupPosition: .middle)
                cornerRow(.bottomLeft, groupPosition: .middle)
                cornerRow(.bottomRight, groupPosition: .bottom)
            }
        }
        .dropletSettingsSearchAnchor("fringe.corners")
    }

    private func cornerRow(_ corner: FringeCorner, groupPosition: SettingsGroupPosition) -> some View {
        settingsUnifiedPickerRow(
            title: corner.label,
            subtitle: String(dropletLocalized: "Double-tap this corner to trigger the action."),
            options: FringeCornerAction.allCases,
            groupPosition: groupPosition,
            isSelected: { engine.settings.action(for: corner) == $0 },
            action: { engine.settings.setAction($0, for: corner) }
        ) { action, isSelected, isEnabled in
            settingsUnifiedSegmentLabel(
                icon: action.systemImage,
                title: action.label,
                isSelected: isSelected,
                isEnabled: isEnabled
            )
        }
        .dropletSettingsSearchAnchor("fringe.corner.\(corner.id)")
    }

    // MARK: - 3. Edges

    private var edgesSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(String(dropletLocalized: "Edges")))
                DropletText("Slide along an edge to adjust volume, brightness, backlight, or skip tracks.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                edgeRow(
                    .left,
                    subtitle: String(dropletLocalized: "Start in the bottom-left corner and slide up, or the top-left corner and slide down."),
                    groupPosition: .top
                )
                edgeRow(
                    .right,
                    subtitle: String(dropletLocalized: "Start in the bottom-right corner and slide up, or the top-right corner and slide down."),
                    groupPosition: .middle
                )
                edgeRow(
                    .top,
                    subtitle: String(dropletLocalized: "Start in the top-left corner and slide right, or just left of the top-right corner and slide left."),
                    groupPosition: .middle
                )
                edgeRow(
                    .bottom,
                    subtitle: String(dropletLocalized: "Start in the bottom-left corner and slide right, or the bottom-right corner and slide left."),
                    groupPosition: .bottom
                )
            }
        }
        .dropletSettingsSearchAnchor("fringe.edges")
    }

    private func edgeRow(_ edge: FringeEdge, subtitle: String, groupPosition: SettingsGroupPosition) -> some View {
        settingsUnifiedPickerRow(
            title: edge.label,
            subtitle: subtitle,
            options: FringeAction.allCases,
            groupPosition: groupPosition,
            isSelected: { engine.settings.action(for: edge) == $0 },
            action: { engine.settings.setAction($0, for: edge) }
        ) { action, isSelected, isEnabled in
            settingsUnifiedSegmentLabel(
                icon: action.systemImage,
                title: action.label,
                isSelected: isSelected,
                isEnabled: isEnabled
            )
        }
        .dropletSettingsSearchAnchor("fringe.edge.\(edge.id)")
    }

    // MARK: - 4. Accuracy & Tuning

    private var accuracySection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(String(dropletLocalized: "Accuracy")))
                DropletText("Configure edge margins, start zones, step travel distance, and key guards.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(dropletLocalized: "Hold a key to drag"),
                    subtitle: String(dropletLocalized: "Edge drags only count while this key is held."),
                    options: ModifierGuard.allCases,
                    groupPosition: .top,
                    isSelected: { engine.settings.modifierGuard == $0 },
                    action: { engine.settings.modifierGuard = $0 }
                ) { key, isSelected, isEnabled in
                    settingsUnifiedSegmentLabel(
                        icon: key.systemImage,
                        title: key.label,
                        isSelected: isSelected,
                        isEnabled: isEnabled
                    )
                }
                .dropletSettingsSearchAnchor("fringe.modifierGuard")

                DropletToggleRow(
                    title: String(dropletLocalized: "Require Force Click to drag"),
                    subtitle: String(dropletLocalized: "Only count edge drags while pressing the trackpad down. Stops typing palms from triggering sliders."),
                    isOn: $engine.settings.requireForceClick
                )
                .dropletSettingsSearchAnchor("fringe.forceClick")

                DropletToggleRow(
                    title: String(dropletLocalized: "Only when hovering the notch"),
                    subtitle: String(dropletLocalized: "Only start edge drags and corner taps when the pointer is over the notch."),
                    isOn: $engine.settings.requireNotchHover
                )
                .dropletSettingsSearchAnchor("fringe.notchHover")

                DropletSliderRow(
                    title: String(dropletLocalized: "Edge width"),
                    value: "\(Int((engine.settings.edgeMarginFraction * 100).rounded()))%",
                    binding: $engine.settings.edgeMarginFraction,
                    range: FringeSettings.edgeMarginRange,
                    step: 0.01
                )
                .dropletSettingsSearchAnchor("fringe.edgeWidth")

                DropletSliderRow(
                    title: String(dropletLocalized: "Start zone"),
                    value: "\(Int((engine.settings.startZoneFraction * 100).rounded()))%",
                    binding: $engine.settings.startZoneFraction,
                    range: FringeSettings.startZoneRange,
                    step: 0.05
                )
                .dropletSettingsSearchAnchor("fringe.startZone")

                DropletSliderRow(
                    title: String(dropletLocalized: "Travel per step"),
                    value: "\(Int((engine.settings.stepDistance * 100).rounded()))%",
                    binding: $engine.settings.stepDistance,
                    range: FringeSettings.stepDistanceRange,
                    step: 0.01
                )
                .dropletSettingsSearchAnchor("fringe.stepDistance")
            }
        }
    }

    // MARK: - 5. Diagnostics & Reset

    private var diagnosticsAndResetSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(String(dropletLocalized: "Diagnostics and reset")))
        } content: {
            DropletSettingsCard {
                DropletControlRow(
                    title: String(dropletLocalized: "Logs"),
                    infoTip: String(dropletLocalized: "Attach these when you report a problem.")
                ) {
                    HStack(spacing: DroppySpacing.sm) {
                        Button(isExporting ? String(dropletLocalized: "Exporting…") : String(dropletLocalized: "Export…")) {
                            exportLogs()
                        }
                        .disabled(isExporting)

                        Button(String(dropletLocalized: "Show in Finder")) {
                            FringeLogExporter.showLogsInFinder()
                        }
                    }
                }
                .dropletSettingsSearchAnchor("fringe.logs")

                DropletControlRow(
                    title: String(dropletLocalized: "Reset to defaults"),
                    infoTip: String(dropletLocalized: "Restores standard corner actions, edge sliders, and sensitivity thresholds.")
                ) {
                    Button(String(dropletLocalized: "Reset…"), role: .destructive) {
                        resetToDefaults()
                    }
                    .dropletSettingsButton(destructive: true)
                }
                .dropletSettingsSearchAnchor("fringe.reset")
            }
        }
    }

    private func resetToDefaults() {
        Task { @MainActor in
            guard await DropletConfirmationDialog.confirm(
                title: String(dropletLocalized: "Reset Fringe to defaults?"),
                message: String(dropletLocalized: "This will restore all corner triggers, edge gestures, modifier keys, and sensitivity thresholds to clean defaults."),
                confirmTitle: String(dropletLocalized: "Reset"),
                symbol: "arrow.counterclockwise",
                isDestructive: true
            ), engine.host != nil else {
                return
            }

            let wasEnabled = engine.settings.isEnabled
            var defaults = FringeSettings()
            defaults.isEnabled = wasEnabled
            engine.settings = defaults
        }
    }

    private func exportLogs() {
        guard !isExporting else { return }
        isExporting = true
        exportTask?.cancel()
        exportTask = Task { @MainActor in
            do {
                let archiveURL = try await FringeLogExporter.exportLogs()
                guard !Task.isCancelled, engine.host != nil else {
                    let exportDirectory = archiveURL.deletingLastPathComponent()
                    Task.detached(priority: .utility) {
                        if exportDirectory.lastPathComponent.hasPrefix("Fringe-Logs-Export-") {
                            try? FileManager.default.removeItem(at: exportDirectory)
                        } else {
                            try? FileManager.default.removeItem(at: archiveURL)
                        }
                    }
                    isExporting = false
                    exportTask = nil
                    return
                }

                let panel = NSSavePanel()
                panel.title = String(dropletLocalized: "Export logs")
                panel.nameFieldStringValue = archiveURL.lastPathComponent
                panel.allowedContentTypes = [.zip]
                panel.canCreateDirectories = true

                NSApp.activate(ignoringOtherApps: true)

                panel.begin { response in
                    let destinationURL = response == .OK ? panel.url : nil
                    let exportDirectory = archiveURL.deletingLastPathComponent()
                    Task.detached(priority: .utility) {
                        defer {
                            if exportDirectory.lastPathComponent.hasPrefix("Fringe-Logs-Export-") {
                                try? FileManager.default.removeItem(at: exportDirectory)
                            } else {
                                try? FileManager.default.removeItem(at: archiveURL)
                            }
                        }
                        if let destinationURL {
                            do {
                                try FringeLogExporter.copyArchiveAtomically(from: archiveURL, to: destinationURL)
                            } catch {
                                FringeLog.error("Export logs failed: \(error.localizedDescription)")
                            }
                        }
                        await MainActor.run {
                            self.isExporting = false
                            self.exportTask = nil
                        }
                    }
                }
            } catch {
                isExporting = false
                exportTask = nil
                if !(error is CancellationError) {
                    FringeLog.error("Export logs failed: \(error.localizedDescription)")
                }
            }
        }
    }
}
