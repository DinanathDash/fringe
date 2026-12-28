//
//  FringeThunderstorm.swift
//  Fringe
//

@_weakLinked import DroppyKit
import Foundation
import SwiftUI

extension FringeDroplet: ThunderstormProviding {
    private static let toggleResultID = "toggle-gestures"
    private static let visualizerResultID = "open-visualizer"
    private static let settingsResultID = "open-settings"

    public var thunderstormCommands: [DropletThunderstormCommand] {
        let configuredShortcut = host?.shortcuts.currentShortcut(id: Self.toggleShortcutID)?.displayString
        return [
            DropletThunderstormCommand(
                id: Self.toggleResultID,
                title: engine.settings.isEnabled
                    ? String(dropletLocalized: "Pause edge gestures")
                    : String(dropletLocalized: "Resume edge gestures"),
                subtitle: String(dropletLocalized: "Toggle Fringe trackpad edge sliders and corner taps"),
                keywords: ["fringe", "edge", "gestures", "pause", "resume", "trackpad", "volume", "brightness"],
                alias: "fringe",
                systemImage: "slider.vertical.3",
                section: String(dropletLocalized: "Fringe"),
                shortcutHint: configuredShortcut,
                isPinnedEligible: true
            ),
            DropletThunderstormCommand(
                id: Self.visualizerResultID,
                title: String(dropletLocalized: "Open trackpad visualizer"),
                subtitle: String(dropletLocalized: "Preview active zones, start edges, and live touches"),
                keywords: ["fringe", "visualizer", "trackpad", "edges", "zones", "preview"],
                alias: "visualizer",
                systemImage: "macbook.and.ipad",
                section: String(dropletLocalized: "Fringe"),
                isPinnedEligible: true
            ),
            DropletThunderstormCommand(
                id: Self.settingsResultID,
                title: String(dropletLocalized: "Fringe settings"),
                subtitle: String(dropletLocalized: "Configure trackpad edges, corners, and accuracy"),
                keywords: ["fringe", "settings", "edges", "corners", "accuracy"],
                systemImage: "gearshape.fill",
                section: String(dropletLocalized: "Fringe")
            )
        ]
    }

    public var thunderstormSlashCommands: [DropletThunderstormSlashCommand] {
        [
            DropletThunderstormSlashCommand(
                id: "fringe",
                command: "fringe",
                title: String(dropletLocalized: "Fringe"),
                subtitle: String(dropletLocalized: "Control trackpad edge sliders and corner gestures"),
                systemImage: "slider.vertical.3",
                argumentPlaceholder: String(dropletLocalized: "Search edges, corners, or actions…"),
                availableInAI: true
            )
        ]
    }

    public func searchThunderstorm(
        query: String,
        context: DropletThunderstormSearchContext
    ) async -> [DropletThunderstormResult] {
        let isScoped = context.activeScope == "fringe"
        let trimmedQuery = context.normalizedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedQuery.isEmpty && !isScoped {
            return []
        }

        let sectionTitle = String(dropletLocalized: "Fringe")
        var results: [DropletThunderstormResult] = []

        func matches(_ haystacks: [String]) -> Bool {
            if isScoped && trimmedQuery.isEmpty { return true }
            return haystacks.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
        }

        // Status / quick toggle entry when scoped or matching status/fringe/toggle terms
        let statusTitle = engine.settings.isEnabled
            ? String(dropletLocalized: "Pause edge gestures")
            : String(dropletLocalized: "Resume edge gestures")
        let statusSubtitle: String
        if engine.settings.isEnabled && !engine.isAccessibilityGranted {
            statusSubtitle = String(dropletLocalized: "Needs Accessibility access")
        } else if engine.settings.isEnabled {
            statusSubtitle = String(dropletLocalized: "Active")
        } else {
            statusSubtitle = String(dropletLocalized: "Paused")
        }
        if isScoped || matches([statusTitle, statusSubtitle, "fringe", "toggle", "pause", "resume", "active", "paused", "status"]) {
            results.append(
                DropletThunderstormResult(
                    id: Self.toggleResultID,
                    title: statusTitle,
                    subtitle: statusSubtitle,
                    section: sectionTitle,
                    icon: .symbol(engine.settings.isEnabled ? "slider.vertical.3" : "pause.circle.fill"),
                    relevance: 0.95,
                    hasPreview: true,
                    isPinnedEligible: true
                )
            )
        }

        if isScoped || matches(["trackpad visualizer", "visualizer", "preview", "touches", "zones", String(dropletLocalized: "Open trackpad visualizer")]) {
            results.append(
                DropletThunderstormResult(
                    id: Self.visualizerResultID,
                    title: String(dropletLocalized: "Open trackpad visualizer"),
                    subtitle: String(dropletLocalized: "Preview active zones, start edges, and live touches"),
                    section: sectionTitle,
                    icon: .symbol("macbook.and.ipad"),
                    relevance: 0.9,
                    hasPreview: true,
                    isPinnedEligible: true
                )
            )
        }

        for (index, edge) in FringeEdge.allCases.enumerated() {
            let action = engine.settings.action(for: edge)
            if matches([edge.label, edge.shortLabel, edge.rawValue, action.label, action.shortLabel, action.rawValue, "edge", "slider", "fringe"]) {
                results.append(
                    DropletThunderstormResult(
                        id: "edge:\(edge.rawValue)",
                        title: edge.label,
                        subtitle: action.label,
                        section: sectionTitle,
                        icon: .symbol(action.systemImage),
                        relevance: max(0.4, 0.85 - Double(index) * 0.04),
                        badges: [edge.directionLabel],
                        hasPreview: true
                    )
                )
            }
        }

        for (index, corner) in FringeCorner.allCases.enumerated() {
            let action = engine.settings.action(for: corner)
            if matches([corner.label, corner.shortLabel, corner.rawValue, action.label, action.shortLabel, action.rawValue, "corner", "tap", "double-tap", "fringe"]) {
                results.append(
                    DropletThunderstormResult(
                        id: "corner:\(corner.rawValue)",
                        title: corner.label,
                        subtitle: action.label,
                        section: sectionTitle,
                        icon: .symbol(action.systemImage),
                        relevance: max(0.3, 0.68 - Double(index) * 0.04),
                        hasPreview: true
                    )
                )
            }
        }

        return Array(results.prefix(max(1, context.maxResults)))
    }

    public func makeThunderstormPreview(
        for resultID: String,
        context: DropletThunderstormPreviewContext
    ) -> AnyView? {
        AnyView(FringeThunderstormPreview(engine: engine, resultID: resultID))
    }

    public func thunderstormActions(for resultID: String) -> [DropletThunderstormAction] {
        if let edge = parseEdge(from: resultID) {
            let current = engine.settings.action(for: edge)
            var actions: [DropletThunderstormAction] = FringeAction.allCases.map { candidate in
                DropletThunderstormAction(
                    id: "set-edge:\(edge.rawValue):\(candidate.rawValue)",
                    title: candidate == .none ? String(dropletLocalized: "Turn off") : candidate.label,
                    systemImage: candidate.systemImage,
                    isEnabled: current != candidate
                )
            }
            actions.append(
                DropletThunderstormAction(
                    id: Self.visualizerResultID,
                    title: String(dropletLocalized: "Open trackpad visualizer"),
                    systemImage: "macbook.and.ipad",
                    group: String(dropletLocalized: "Fringe")
                )
            )
            actions.append(
                DropletThunderstormAction(
                    id: Self.settingsResultID,
                    title: String(dropletLocalized: "Settings…"),
                    systemImage: "gearshape.fill",
                    group: String(dropletLocalized: "Fringe")
                )
            )
            return actions
        }

        if let corner = parseCorner(from: resultID) {
            let current = engine.settings.action(for: corner)
            var actions: [DropletThunderstormAction] = FringeCornerAction.allCases.map { candidate in
                DropletThunderstormAction(
                    id: "set-corner:\(corner.rawValue):\(candidate.rawValue)",
                    title: candidate == .none ? String(dropletLocalized: "Turn off") : candidate.label,
                    systemImage: candidate.systemImage,
                    isEnabled: current != candidate
                )
            }
            actions.append(
                DropletThunderstormAction(
                    id: Self.visualizerResultID,
                    title: String(dropletLocalized: "Open trackpad visualizer"),
                    systemImage: "macbook.and.ipad",
                    group: String(dropletLocalized: "Fringe")
                )
            )
            actions.append(
                DropletThunderstormAction(
                    id: Self.settingsResultID,
                    title: String(dropletLocalized: "Settings…"),
                    systemImage: "gearshape.fill",
                    group: String(dropletLocalized: "Fringe")
                )
            )
            return actions
        }

        return [
            DropletThunderstormAction(
                id: Self.toggleResultID,
                title: engine.settings.isEnabled
                    ? String(dropletLocalized: "Pause edge gestures")
                    : String(dropletLocalized: "Resume edge gestures"),
                systemImage: engine.settings.isEnabled ? "pause.fill" : "play.fill"
            ),
            DropletThunderstormAction(
                id: Self.visualizerResultID,
                title: String(dropletLocalized: "Open trackpad visualizer"),
                systemImage: "macbook.and.ipad"
            ),
            DropletThunderstormAction(
                id: Self.settingsResultID,
                title: String(dropletLocalized: "Settings…"),
                systemImage: "gearshape.fill"
            )
        ]
    }

    public func performThunderstormAction(
        resultID: String,
        actionID: String?,
        context: DropletThunderstormActionContext
    ) async -> DropletThunderstormOutcome {
        let effectiveID = actionID ?? resultID

        if effectiveID == Self.toggleResultID {
            toggleEnabled(showHUD: false)
            host?.feedback.play(.tick)
            host?.thunderstorm.invalidateResults()
            return .toast(
                engine.settings.isEnabled
                    ? String(dropletLocalized: "Edge gestures on")
                    : String(dropletLocalized: "Edge gestures paused")
            )
        }

        if effectiveID == Self.visualizerResultID {
            presentVisualizer()
            return .dismiss
        }

        if effectiveID == Self.settingsResultID {
            return .openSettings(pageID: nil)
        }

        if effectiveID.hasPrefix("set-edge:") {
            let parts = effectiveID.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3,
                  let edge = FringeEdge(rawValue: parts[1]),
                  let action = FringeAction(rawValue: parts[2]) else {
                return .failed(String(dropletLocalized: "Unknown edge action."))
            }
            engine.settings.setAction(action, for: edge)
            host?.feedback.play(.tick)
            host?.thunderstorm.invalidateResults()
            return .toast(String(format: String(dropletLocalized: "%1$@: %2$@"), edge.label, action.label))
        }

        if effectiveID.hasPrefix("set-corner:") {
            let parts = effectiveID.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3,
                  let corner = FringeCorner(rawValue: parts[1]),
                  let action = FringeCornerAction(rawValue: parts[2]) else {
                return .failed(String(dropletLocalized: "Unknown corner action."))
            }
            engine.settings.setAction(action, for: corner)
            host?.feedback.play(.tick)
            host?.thunderstorm.invalidateResults()
            return .toast(String(format: String(dropletLocalized: "%1$@: %2$@"), corner.label, action.label))
        }

        if resultID.hasPrefix("edge:") || resultID.hasPrefix("corner:") {
            return .openSettings(pageID: nil)
        }

        return .openSettings(pageID: nil)
    }

    private func parseEdge(from resultID: String) -> FringeEdge? {
        guard resultID.hasPrefix("edge:") else { return nil }
        return FringeEdge(rawValue: String(resultID.dropFirst("edge:".count)))
    }

    private func parseCorner(from resultID: String) -> FringeCorner? {
        guard resultID.hasPrefix("corner:") else { return nil }
        return FringeCorner(rawValue: String(resultID.dropFirst("corner:".count)))
    }
}

private struct FringeThunderstormPreview: View {
    @ObservedObject var engine: FringeEngine
    let resultID: String

    private var statusColor: Color {
        if engine.settings.isEnabled && !engine.isAccessibilityGranted { return .orange }
        return engine.settings.isEnabled ? .green : .secondary
    }

    private var statusLabel: String {
        if engine.settings.isEnabled && !engine.isAccessibilityGranted {
            return String(dropletLocalized: "Needs Accessibility access")
        }
        return engine.settings.isEnabled
            ? String(dropletLocalized: "Active")
            : String(dropletLocalized: "Paused")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.md) {
            HStack(spacing: DroppySpacing.sm) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    DropletText("Fringe")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)
                        Text(verbatim: statusLabel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            Divider()

            VStack(alignment: .leading, spacing: DroppySpacing.xs) {
                DropletText("Edges")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(FringeEdge.allCases) { edge in
                    let action = engine.settings.action(for: edge)
                    let highlighted = resultID == "edge:\(edge.rawValue)"
                    previewRow(
                        label: edge.label,
                        value: action.label,
                        systemImage: action.systemImage,
                        isActive: action != .none,
                        isHighlighted: highlighted
                    )
                }
            }

            VStack(alignment: .leading, spacing: DroppySpacing.xs) {
                DropletText("Corners")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(FringeCorner.allCases) { corner in
                    let action = engine.settings.action(for: corner)
                    let highlighted = resultID == "corner:\(corner.rawValue)"
                    previewRow(
                        label: corner.label,
                        value: action.label,
                        systemImage: action.systemImage,
                        isActive: action != .none,
                        isHighlighted: highlighted
                    )
                }
            }

            Spacer(minLength: 0)
        }
        .padding(DroppySpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func previewRow(
        label: String,
        value: String,
        systemImage: String,
        isActive: Bool,
        isHighlighted: Bool
    ) -> some View {
        HStack(spacing: DroppySpacing.xsm) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isActive ? Color.blue : .secondary)
                .frame(width: 16, alignment: .center)
            Text(verbatim: label)
                .font(.system(size: 12, weight: isHighlighted ? .semibold : .regular))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: value)
                .font(.system(size: 12))
                .foregroundStyle(isActive ? AnyShapeStyle(AdaptiveColors.primaryTextAuto) : AnyShapeStyle(.secondary))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHighlighted ? AdaptiveColors.selectionBlueAuto.opacity(0.14) : .clear)
        )
    }
}
