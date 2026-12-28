//
//  FringeCommandCenter.swift
//  Fringe
//

@_weakLinked import DroppyKit
import SwiftUI

extension FringeDroplet: CommandCenterTileProviding {
    public static let gesturesTileID: DropletCommandCenterTileID = "fringe.gestures"
    public static let visualizerTileID: DropletCommandCenterTileID = "fringe.visualizer"

    public var commandCenterTiles: [DropletCommandCenterTileDescriptor] {
        [
            DropletCommandCenterTileDescriptor(
                id: Self.gesturesTileID,
                title: String(dropletLocalized: "Edge gestures"),
                subtitle: String(dropletLocalized: "Pause or resume trackpad edge sliders"),
                systemImage: "slider.vertical.3",
                supportedSizes: [.small, .wide, .large],
                defaultSize: .wide,
                supportsIslandCompact: true,
                supportsDetailPopover: true
            ),
            DropletCommandCenterTileDescriptor(
                id: Self.visualizerTileID,
                title: String(dropletLocalized: "Trackpad visualizer"),
                subtitle: String(dropletLocalized: "Preview active zones and live touches"),
                systemImage: "macbook.and.ipad",
                supportedSizes: [.small, .wide],
                defaultSize: .wide,
                supportsIslandCompact: false,
                supportsDetailPopover: false
            )
        ]
    }

    public func makeCommandCenterTileView(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterTileContext
    ) -> AnyView {
        switch tileID {
        case Self.visualizerTileID:
            return AnyView(
                FringeVisualizerCommandTile(engine: engine, context: context) { [weak self] in
                    self?.presentVisualizer()
                }
            )
        default:
            return AnyView(
                FringeGesturesCommandTile(engine: engine, context: context) { [weak self] in
                    self?.toggleEnabled(showHUD: false)
                }
            )
        }
    }

    public func makeCommandCenterDetailPopover(
        _ tileID: DropletCommandCenterTileID,
        context: DropletCommandCenterDetailContext
    ) -> AnyView? {
        guard tileID == Self.gesturesTileID else { return nil }
        return AnyView(
            FringeCommandCenterDetailView(
                engine: engine,
                context: context,
                onToggle: { [weak self] in
                    self?.toggleEnabled(showHUD: false)
                },
                onOpenVisualizer: { [weak self] in
                    self?.presentVisualizer()
                }
            )
        )
    }
}

private struct FringeGesturesCommandTile: View {
    @ObservedObject var engine: FringeEngine
    let context: DropletCommandCenterTileContext
    let onToggle: @MainActor @Sendable () -> Void

    private var isEnabled: Bool { engine.settings.isEnabled }
    private var isPermissionNeeded: Bool { isEnabled && !engine.isAccessibilityGranted }

    private var subtitle: String {
        if isPermissionNeeded {
            return String(dropletLocalized: "Needs Accessibility")
        }
        return isEnabled
            ? String(dropletLocalized: "Active")
            : String(dropletLocalized: "Paused")
    }

    var body: some View {
        DropletCommandCenterToggleTile(
            title: String(dropletLocalized: "Edge gestures"),
            subtitle: subtitle,
            systemImage: isPermissionNeeded ? "exclamationmark.triangle.fill" : "slider.vertical.3",
            isOn: isEnabled,
            accentColor: isPermissionNeeded ? .orange : AdaptiveColors.selectionBlueAuto,
            target: context.target,
            isEditing: context.isEditing
        ) {
            guard context.isLive, !context.isPreview, !context.isEditing else { return }
            onToggle()
        }
    }
}

private struct FringeVisualizerCommandTile: View {
    @ObservedObject var engine: FringeEngine
    let context: DropletCommandCenterTileContext
    let onOpenVisualizer: @MainActor @Sendable () -> Void

    private var activeEdgeCount: Int {
        FringeEdge.allCases.filter { engine.settings.action(for: $0) != .none }.count
    }

    private var subtitle: String {
        if engine.settings.isEnabled && !engine.isAccessibilityGranted {
            return String(dropletLocalized: "Needs Accessibility")
        }
        if activeEdgeCount == 1 {
            return String(dropletLocalized: "1 active edge")
        }
        return String(format: String(dropletLocalized: "%d active edges"), activeEdgeCount)
    }

    var body: some View {
        DropletCommandCenterActionTile(
            title: String(dropletLocalized: "Trackpad visualizer"),
            subtitle: subtitle,
            systemImage: "macbook.and.ipad",
            accentColor: .blue,
            showsDisclosure: false,
            target: context.target,
            isEditing: context.isEditing
        ) {
            guard context.isLive, !context.isPreview, !context.isEditing else { return }
            context.dismissPanel()
            onOpenVisualizer()
        }
    }
}

private struct FringeCommandCenterDetailView: View {
    @ObservedObject var engine: FringeEngine
    let context: DropletCommandCenterDetailContext
    let onToggle: @MainActor @Sendable () -> Void
    let onOpenVisualizer: @MainActor @Sendable () -> Void

    private var isEnabled: Bool { engine.settings.isEnabled }
    private var isPermissionNeeded: Bool { isEnabled && !engine.isAccessibilityGranted }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.md) {
            HStack(spacing: DroppySpacing.sm) {
                Button {
                    context.dismissDetail()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(DroppyWashCircleButtonStyle(diameter: 26, tone: .neutral, usesAdaptiveForegrounds: true))
                .accessibilityLabel(Text(verbatim: String(dropletLocalized: "Back")))

                VStack(alignment: .leading, spacing: 1) {
                    DropletText("Fringe")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    Text(verbatim: statusText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isPermissionNeeded ? .orange : .secondary)
                }

                Spacer(minLength: 0)

                Button {
                    onToggle()
                } label: {
                    Image(systemName: isEnabled ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(DroppyWashCircleButtonStyle(diameter: 26, tone: .neutral, usesAdaptiveForegrounds: true))
                .accessibilityLabel(
                    Text(verbatim: isEnabled
                        ? String(dropletLocalized: "Pause edge gestures")
                        : String(dropletLocalized: "Resume edge gestures"))
                )
            }

            if isPermissionNeeded {
                HStack(spacing: DroppySpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    DropletText("Accessibility access is off.")
                        .font(.system(size: 12))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button {
                        context.dismissPanel()
                        engine.openAccessibilitySettings()
                    } label: {
                        DropletText("Open Settings")
                    }
                    .controlSize(.small)
                }
                .padding(DroppySpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
            }

            VStack(alignment: .leading, spacing: DroppySpacing.xs) {
                ForEach(FringeEdge.allCases) { edge in
                    let action = engine.settings.action(for: edge)
                    HStack(spacing: DroppySpacing.xsm) {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(action == .none ? .secondary : Color.blue)
                            .frame(width: 16, alignment: .center)
                        Text(verbatim: edge.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        Spacer(minLength: 4)
                        Text(verbatim: action.label)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            HStack(spacing: DroppySpacing.sm) {
                Button {
                    context.dismissPanel()
                    onOpenVisualizer()
                } label: {
                    Label {
                        DropletText("Trackpad visualizer")
                    } icon: {
                        Image(systemName: "macbook.and.ipad")
                    }
                }
                .controlSize(.small)

                Spacer(minLength: 0)

                Button {
                    context.dismissPanel()
                    _ = engine.host?.workspace.openSettings()
                } label: {
                    DropletText("Settings…")
                }
                .controlSize(.small)
            }
        }
        .padding(DroppySpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusText: String {
        if isPermissionNeeded {
            return String(dropletLocalized: "Needs Accessibility access")
        }
        return isEnabled
            ? String(dropletLocalized: "Active")
            : String(dropletLocalized: "Paused")
    }
}
