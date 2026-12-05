//
//  FringeShelfWidget.swift
//  Fringe
//

import AppKit
@_weakLinked import DroppyKit
import SwiftUI

/// Laid out like the trackpad in a 3x3 map: corners in the corners,
/// edges on the sides, with the header wrapped around the notch.
public struct FringeWidgetView: View {
    @ObservedObject var engine: FringeEngine
    let context: ShelfWidgetContext
    let toggle: () -> Void
    let onOpenVisualizer: () -> Void

    /// 143pt on a notched Mac, wrapping the header beside the camera.
    nonisolated static let contentHeight: CGFloat = 143

    public init(engine: FringeEngine, context: ShelfWidgetContext, toggle: @escaping () -> Void, onOpenVisualizer: @escaping () -> Void = {}) {
        self.engine = engine
        self.context = context
        self.toggle = toggle
        self.onOpenVisualizer = onOpenVisualizer
    }

    private var isEnabled: Bool { engine.settings.isEnabled }
    private var isPermissionNeeded: Bool { isEnabled && !engine.isAccessibilityGranted }
    private var isTight: Bool { context.layout.density == .tight }
    private var headerControlSize: CGFloat { isTight ? DroppyWashSize.row : DroppyWashSize.wrapped }

    public var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            if let wrap = context.notchWrap {
                ShelfWidgetNotchWrapRow(wrap) {
                    statusHeader
                } trailing: {
                    HStack(spacing: DroppySpacing.xsm) {
                        visualizerButton
                        pauseButton
                    }
                }
            } else {
                HStack(alignment: .center) {
                    statusHeader
                    Spacer(minLength: 0)
                    HStack(spacing: DroppySpacing.xsm) {
                        visualizerButton
                        pauseButton
                    }
                }
                .frame(height: headerControlSize)
            }

            if context.isPaired {
                pairedList
                    .opacity(isEnabled ? 1 : 0.45)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .center)
            } else {
                Spacer(minLength: 0)

                ViewThatFits(in: .horizontal) {
                    wordsMap
                    glyphMap
                }
                .opacity(isEnabled ? 1 : 0.45)
            }
        }
        .padding(context.contentInsets)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(!context.isShelfTransitioning)
    }

    // MARK: - Header

    private var statusHeader: some View {
        let symbol: String
        let label: String
        let ink: Color
        if isPermissionNeeded {
            symbol = "exclamationmark.triangle.fill"
            label = "Needs access"
            ink = .orange
        } else if isEnabled {
            symbol = "slider.vertical.3"
            label = "Active"
            ink = AdaptiveColors.notchSurfaceSecondaryText
        } else {
            symbol = "pause.circle.fill"
            label = "Paused"
            ink = AdaptiveColors.notchSurfaceTertiaryText
        }
        return HStack(spacing: DroppySpacing.xsm) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .accessibilityHidden(true)
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(ink)
    }

    private var visualizerButton: some View {
        Button(action: {
            onOpenVisualizer()
        }) {
            Image(systemName: "macbook.and.ipad")
        }
        .buttonStyle(
            DroppyWashCircleButtonStyle(
                diameter: headerControlSize,
                tone: .neutral,
                usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
            )
        )
        .help("Open Live Trackpad Visualizer")
        .accessibilityLabel("Open Live Trackpad Visualizer")
    }

    private var pauseButton: some View {
        Button(action: {
            if isPermissionNeeded {
                engine.openAccessibilitySettings()
            } else {
                toggle()
            }
        }) {
            Image(systemName: isPermissionNeeded ? "exclamationmark.triangle.fill" : (isEnabled ? "pause.fill" : "play.fill"))
        }
        .buttonStyle(
            DroppyWashCircleButtonStyle(
                diameter: headerControlSize,
                tone: isPermissionNeeded ? .accent(.orange) : (isEnabled ? .accent(.green) : .neutral),
                usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
            )
        )
        .help(isPermissionNeeded ? "Open Accessibility Settings" : (isEnabled ? "Pause Fringe gestures" : "Resume Fringe gestures"))
        .accessibilityLabel(isPermissionNeeded ? "Fringe needs Accessibility permission" : (isEnabled ? "Pause Fringe gestures" : "Resume Fringe gestures"))
    }

    // MARK: - 3x3 Words Map (Solo / Wide)

    private var wordsMap: some View {
        VStack(spacing: DroppySpacing.md) {
            // Row 1 (Top)
            HStack(alignment: .center) {
                cornerSpot(.topLeft)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                edgeSpot(.top)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                cornerSpot(.topRight)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }

            // Row 2 (Sides + Center)
            HStack(alignment: .center) {
                edgeSpot(.left)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                centerStatus
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                edgeSpot(.right)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }

            // Row 3 (Bottom)
            HStack(alignment: .center) {
                cornerSpot(.bottomLeft)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                edgeSpot(.bottom)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                cornerSpot(.bottomRight)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    // MARK: - 3x3 Glyph Map (Paired / Narrow)

    private var glyphMap: some View {
        VStack(spacing: DroppySpacing.md) {
            // Row 1 (Top)
            HStack(alignment: .center) {
                cornerGlyphSpot(.topLeft)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                edgeGlyphSpot(.top)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                cornerGlyphSpot(.topRight)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }

            // Row 2 (Sides + Center)
            HStack(alignment: .center) {
                edgeGlyphSpot(.left)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                centerStatus
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                edgeGlyphSpot(.right)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }

            // Row 3 (Bottom)
            HStack(alignment: .center) {
                cornerGlyphSpot(.bottomLeft)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                edgeGlyphSpot(.bottom)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .center)
                cornerGlyphSpot(.bottomRight)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    // MARK: - Paired List (beside another widget)

    /// One trackpad zone, so edges and corners share the paired rows.
    private enum PairedZone: Hashable {
        case edge(FringeEdge)
        case corner(FringeCorner)
    }

    private var allZones: [PairedZone] {
        FringeEdge.allCases.map { PairedZone.edge($0) } + FringeCorner.allCases.map { PairedZone.corner($0) }
    }

    private func isOff(_ zone: PairedZone) -> Bool {
        switch zone {
        case .edge(let edge): return engine.settings.action(for: edge) == .none
        case .corner(let corner): return engine.settings.action(for: corner) == .none
        }
    }

    /// Beside another widget the 3x3 map has no room for a whole word per
    /// zone, so each zone that does something gets its own row: where on the
    /// trackpad on the left, what it does on the right. The zones that are
    /// off share one last row. Every line is whole: the composition steps
    /// down until it fits rather than cutting a word.
    private var pairedList: some View {
        let assigned = allZones.filter { !isOff($0) }
        let off = allZones.filter { isOff($0) }
        return ViewThatFits(in: .vertical) {
            pairedRows(assigned, off: off)
            pairedRows(assigned, off: [])
            pairedGlyphGrid(assigned)
        }
    }

    private func pairedRows(_ assigned: [PairedZone], off: [PairedZone]) -> some View {
        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            if isPermissionNeeded || !isEnabled {
                pairedStatusLine
            }
            ForEach(assigned, id: \.self) { zone in
                pairedRow(zone)
            }
            if !off.isEmpty {
                pairedOffRow(off, allOff: assigned.isEmpty)
            }
        }
    }

    private var pairedStatusLine: some View {
        Group {
            if isPermissionNeeded {
                Text("Needs permission")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.orange)
            } else {
                Text("Paused")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// The richest wording of one zone that fits the row: "Left edge",
    /// then "Left", then the zone's symbol, then both symbols alone.
    private func pairedRow(_ zone: PairedZone) -> some View {
        ViewThatFits(in: .horizontal) {
            pairedRowLayout(zone, showsActionLabel: true) { Text(zoneLabel(zone)) }
            pairedRowLayout(zone, showsActionLabel: true) { Text(zoneShortLabel(zone)) }
            pairedRowLayout(zone, showsActionLabel: true) { Image(systemName: zoneSymbol(zone)) }
            pairedRowLayout(zone, showsActionLabel: false) { Image(systemName: zoneSymbol(zone)) }
        }
        .help(zoneHelp(zone))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(zoneLabel(zone)): \(actionLabel(zone))")
    }

    private func pairedRowLayout<Label: View>(
        _ zone: PairedZone,
        showsActionLabel: Bool,
        @ViewBuilder label: () -> Label
    ) -> some View {
        HStack(spacing: DroppySpacing.sm) {
            label()
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: DroppySpacing.sm)
            HStack(spacing: DroppySpacing.xsm) {
                Image(systemName: actionSymbol(zone))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isActive(zone) ? Color.accentColor : AdaptiveColors.notchSurfaceSecondaryText)
                if showsActionLabel {
                    Text(actionShortLabel(zone))
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    /// The zones that do nothing, named together with one "Off".
    private func pairedOffRow(_ off: [PairedZone], allOff: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            pairedOffLayout(Text(offZonesLabel(off)))
            pairedOffLayout(Text(allOff ? "All zones" : "Others"))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(offZonesLabel(off)): Off")
    }

    private func pairedOffLayout(_ label: Text) -> some View {
        HStack(spacing: DroppySpacing.sm) {
            label
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: DroppySpacing.sm)
            Text("Off")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// When more zones do something than rows fit, a two-column grid of
    /// zone symbol beside action symbol, still one pair per cell.
    private func pairedGlyphGrid(_ zones: [PairedZone]) -> some View {
        let rows = stride(from: 0, to: zones.count, by: 2).map { Array(zones[$0 ..< min($0 + 2, zones.count)]) }
        return VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            if isPermissionNeeded || !isEnabled {
                pairedStatusLine
            }
            Grid(alignment: .leading, horizontalSpacing: DroppySpacing.lg, verticalSpacing: DroppySpacing.xsm) {
                ForEach(rows.indices, id: \.self) { index in
                    GridRow {
                        ForEach(rows[index], id: \.self) { zone in
                            HStack(spacing: DroppySpacing.xsm) {
                                Image(systemName: zoneSymbol(zone))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                                Image(systemName: actionSymbol(zone))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(isActive(zone) ? Color.accentColor : AdaptiveColors.notchSurfaceSecondaryText)
                            }
                            .help(zoneHelp(zone))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(zoneLabel(zone)): \(actionLabel(zone))")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Paired Zone Words

    private func zoneLabel(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return edge.label
        case .corner(let corner): return corner.label
        }
    }

    private func zoneShortLabel(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return edge.rawValue
        case .corner(let corner): return corner.shortLabel
        }
    }

    private func zoneSymbol(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return edge.systemImage
        case .corner(let corner): return corner.systemImage
        }
    }

    private func actionSymbol(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return engine.settings.action(for: edge).systemImage
        case .corner(let corner): return engine.settings.action(for: corner).systemImage
        }
    }

    private func actionShortLabel(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return engine.settings.action(for: edge).shortLabel
        case .corner(let corner): return engine.settings.action(for: corner).shortLabel
        }
    }

    private func actionLabel(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return engine.settings.action(for: edge).label
        case .corner(let corner): return engine.settings.action(for: corner).label
        }
    }

    private func isActive(_ zone: PairedZone) -> Bool {
        if case .edge(let edge) = zone { return engine.state.activeEdge == edge }
        return false
    }

    private func zoneHelp(_ zone: PairedZone) -> String {
        switch zone {
        case .edge(let edge): return edgeHelp(edge)
        case .corner(let corner): return cornerHelp(corner)
        }
    }

    /// "Bottom, corners", "Edges and corners", "Top, top-left".
    private func offZonesLabel(_ off: [PairedZone]) -> String {
        let offEdges = FringeEdge.allCases.filter { off.contains(.edge($0)) }
        let offCorners = FringeCorner.allCases.filter { off.contains(.corner($0)) }
        let allEdges = offEdges.count == FringeEdge.allCases.count
        let allCorners = offCorners.count == FringeCorner.allCases.count
        if allEdges && allCorners { return "Edges and corners" }
        var names: [String] = []
        if allEdges {
            names.append("edges")
        } else {
            names += offEdges.map { $0.rawValue.lowercased() }
        }
        if allCorners {
            names.append("corners")
        } else {
            names += offCorners.map { $0.shortLabel.lowercased() }
        }
        guard let first = names.first else { return "" }
        names[0] = first.prefix(1).uppercased() + first.dropFirst()
        return names.joined(separator: ", ")
    }

    // MARK: - Center Status

    private var centerStatus: some View {
        Group {
            if isPermissionNeeded {
                Text("Needs permission")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
            } else if !isEnabled {
                Text("Paused")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                    .lineLimit(1)
            } else {
                Color.clear.frame(height: 1)
            }
        }
    }

    // MARK: - Spots (Words)

    private func cornerSpot(_ corner: FringeCorner) -> some View {
        let action = engine.settings.action(for: corner)
        return Group {
            if action == .none {
                Text("Off")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
            } else {
                HStack(spacing: DroppySpacing.xsm) {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                        .accessibilityHidden(true)
                    Text(action.shortLabel)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                        .lineLimit(1)
                }
            }
        }
        .help(cornerHelp(corner))
    }

    private func edgeSpot(_ edge: FringeEdge) -> some View {
        let action = engine.settings.action(for: edge)
        let isActive = engine.state.activeEdge == edge
        return Group {
            if action == .none {
                Text("Off")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
            } else {
                HStack(spacing: DroppySpacing.xsm) {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isActive ? Color.accentColor : AdaptiveColors.notchSurfaceSecondaryText)
                        .accessibilityHidden(true)
                    Text(action.shortLabel)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                        .lineLimit(1)
                }
            }
        }
        .help(edgeHelp(edge))
    }

    // MARK: - Spots (Glyphs)

    private func cornerGlyphSpot(_ corner: FringeCorner) -> some View {
        let action = engine.settings.action(for: corner)
        return Group {
            if action == .none {
                Text("Off")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
            } else {
                Image(systemName: action.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    .accessibilityHidden(true)
            }
        }
        .help(cornerHelp(corner))
    }

    private func edgeGlyphSpot(_ edge: FringeEdge) -> some View {
        let action = engine.settings.action(for: edge)
        let isActive = engine.state.activeEdge == edge
        return Group {
            if action == .none {
                Text("Off")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
            } else {
                Image(systemName: action.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isActive ? Color.accentColor : AdaptiveColors.notchSurfaceSecondaryText)
                    .accessibilityHidden(true)
            }
        }
        .help(edgeHelp(edge))
    }

    // MARK: - Tooltips

    private func cornerHelp(_ corner: FringeCorner) -> String {
        let action = engine.settings.action(for: corner)
        switch action {
        case .none:
            return "\(corner.label): Off"
        case .mute:
            return "\(corner.label): double-tap to mute"
        case .screenshot:
            return "\(corner.label): double-tap for screenshots"
        case .playPause:
            return "\(corner.label): double-tap for play/pause"
        }
    }

    private func edgeHelp(_ edge: FringeEdge) -> String {
        let action = engine.settings.action(for: edge)
        switch action {
        case .none:
            return "\(edge.label): Off"
        case .volume:
            return "\(edge.label): slide \(edge.directionLabel.lowercased()) for volume"
        case .brightness:
            return "\(edge.label): slide \(edge.directionLabel.lowercased()) for display brightness"
        case .keyboardBrightness:
            return "\(edge.label): slide \(edge.directionLabel.lowercased()) for keyboard backlight"
        case .media:
            return "\(edge.label): slide \(edge.directionLabel.lowercased()) to skip tracks"
        }
    }
}
