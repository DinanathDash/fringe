//
//  FringeVisualizerView.swift
//  Fringe
//

import AppKit
@_weakLinked import DroppyKit
import SwiftUI

/// Expanded takeover surface displaying an interactive trackpad visualization
/// with real-time feedback on edge regions, start zones, palm rejection bounds,
/// and live touch positions.
public struct FringeVisualizerView: View {
    @ObservedObject var engine: FringeEngine
    let context: ExpandedSurfaceContext
    let onClose: () -> Void

    public init(engine: FringeEngine, context: ExpandedSurfaceContext, onClose: @escaping () -> Void) {
        self.engine = engine
        self.context = context
        self.onClose = onClose
    }

    public var body: some View {
        ExpandedSurfaceBox(context: context) {
            VStack(spacing: DroppySpacing.md) {
                headerRow

                trackpadCanvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                footerLegend
            }
            .padding(context.isWrapped ? EdgeInsets() : EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .allowsHitTesting(!context.isHostShelfTransitioning)
        .onAppear {
            engine.setVisualizerOpen(true)
        }
        .onDisappear {
            engine.setVisualizerOpen(false)
        }
    }

    // MARK: - Header

    @ViewBuilder
    private var headerRow: some View {
        if let wrap = context.notchWrap {
            ShelfWidgetNotchWrapRow(wrap) {
                leadingHeader
            } trailing: {
                trailingHeader
            }
        } else {
            HStack(alignment: .center) {
                leadingHeader
                Spacer(minLength: 0)
                trailingHeader
            }
            .frame(height: DroppyWashSize.header)
        }
    }

    private var leadingHeader: some View {
        HStack(spacing: DroppySpacing.xsm) {
            Image(systemName: "macbook.and.ipad")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            DropletText("Trackpad visualizer")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var trailingHeader: some View {
        HStack(spacing: DroppySpacing.xsm) {
            if engine.state.isEngaged, let edge = engine.state.activeEdge {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text(verbatim: slidingLabel(for: edge))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.green)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.12))
                .clipShape(Capsule())
            }

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(
                DroppyWashCircleButtonStyle(
                    diameter: DroppyWashSize.header,
                    tone: .neutral
                )
            )
            .help(String(dropletLocalized: "Close visualizer"))
            .accessibilityLabel(String(dropletLocalized: "Close visualizer"))
        }
    }

    // MARK: - Canvas

    private var trackpadCanvas: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let marginFrac = CGFloat(engine.settings.edgeMarginFraction)
            let bottomMarginFrac = max(marginFrac, 0.055)
            let startFrac = CGFloat(engine.settings.startZoneFraction)
            let topRightStartX = max(0.50, 1.0 - startFrac - 0.15)

            ZStack {
                // Trackpad Base
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AdaptiveColors.notchSurfacePrimaryText.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(AdaptiveColors.notchSurfacePrimaryText.opacity(0.12), lineWidth: 1)
                    )

                // Enabled Edge Margins + Start Zones (matches FringeGestureTracker.startEdges)
                if engine.settings.topAction != .none {
                    edgeBoundary(
                        rect: CGRect(x: 0, y: 0, width: w, height: h * marginFrac),
                        isActive: engine.state.activeEdge == .top
                    )
                    cornerZone(rect: CGRect(x: 0, y: 0, width: w * startFrac, height: h * marginFrac))
                    if 0.85 > topRightStartX {
                        cornerZone(rect: CGRect(x: w * topRightStartX, y: 0, width: w * (0.85 - topRightStartX), height: h * marginFrac))
                    }
                }

                if engine.settings.bottomAction != .none {
                    edgeBoundary(
                        rect: CGRect(x: 0, y: h * (1 - bottomMarginFrac), width: w, height: h * bottomMarginFrac),
                        isActive: engine.state.activeEdge == .bottom
                    )
                    cornerZone(rect: CGRect(x: 0, y: h * (1 - bottomMarginFrac), width: w * startFrac, height: h * bottomMarginFrac))
                    cornerZone(rect: CGRect(x: w * (1 - startFrac), y: h * (1 - bottomMarginFrac), width: w * startFrac, height: h * bottomMarginFrac))
                }

                if engine.settings.leftAction != .none {
                    edgeBoundary(
                        rect: CGRect(x: 0, y: 0, width: w * marginFrac, height: h),
                        isActive: engine.state.activeEdge == .left
                    )
                    cornerZone(rect: CGRect(x: 0, y: 0, width: w * marginFrac, height: h * startFrac))
                    cornerZone(rect: CGRect(x: 0, y: h * (1 - startFrac), width: w * marginFrac, height: h * startFrac))
                }

                if engine.settings.rightAction != .none {
                    edgeBoundary(
                        rect: CGRect(x: w * (1 - marginFrac), y: 0, width: w * marginFrac, height: h),
                        isActive: engine.state.activeEdge == .right
                    )
                    cornerZone(rect: CGRect(x: w * (1 - marginFrac), y: 0, width: w * marginFrac, height: h * startFrac))
                    cornerZone(rect: CGRect(x: w * (1 - marginFrac), y: h * (1 - startFrac), width: w * marginFrac, height: h * startFrac))
                }

                FringeVisualizerTouchLayer(
                    touchStream: engine.touchStream,
                    isEnabled: engine.settings.isEnabled,
                    isAccessibilityGranted: engine.isAccessibilityGranted,
                    canvasSize: geo.size,
                    onOpenSettings: { engine.openAccessibilitySettings() }
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func cornerZone(rect: CGRect) -> some View {
        Rectangle()
            .fill(Color.orange.opacity(0.24))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func edgeBoundary(rect: CGRect, isActive: Bool) -> some View {
        Rectangle()
            .fill(isActive ? Color.green.opacity(0.35) : Color.blue.opacity(0.14))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func slidingLabel(for edge: FringeEdge) -> String {
        switch edge {
        case .left: return String(dropletLocalized: "Sliding left edge")
        case .right: return String(dropletLocalized: "Sliding right edge")
        case .top: return String(dropletLocalized: "Sliding top edge")
        case .bottom: return String(dropletLocalized: "Sliding bottom edge")
        }
    }

    // MARK: - Footer Legend

    private var footerLegend: some View {
        let edgePct = Int((engine.settings.edgeMarginFraction * 100).rounded())
        let startPct = Int((engine.settings.startZoneFraction * 100).rounded())
        return HStack(spacing: DroppySpacing.lg) {
            legendItem(color: .blue.opacity(0.35), title: String(format: String(dropletLocalized: "Edge sliders (%d%%)"), edgePct))
            legendItem(color: .orange.opacity(0.45), title: String(format: String(dropletLocalized: "Start zone (%d%%)"), startPct))
            legendItem(color: .red.opacity(0.5), title: String(dropletLocalized: "Resting palm"))
            legendItem(color: .green, title: String(dropletLocalized: "Active gesture"))
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(verbatim: title)
        }
    }
}

private struct FringeVisualizerTouchLayer: View {
    @ObservedObject var touchStream: FringeTouchStream
    let isEnabled: Bool
    let isAccessibilityGranted: Bool
    let canvasSize: CGSize
    let onOpenSettings: () -> Void

    var body: some View {
        ZStack {
            ForEach(touchStream.touches) { touch in
                touchPointView(touch: touch)
            }

            if touchStream.touches.isEmpty {
                canvasEmptyOverlay
            }
        }
    }

    @ViewBuilder
    private var canvasEmptyOverlay: some View {
        if isEnabled && !isAccessibilityGranted {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.orange)
                DropletText("Grant Accessibility permission to track gestures")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                Button(String(dropletLocalized: "Open Settings"), action: onOpenSettings)
                    .buttonStyle(DroppyWashPillButtonStyle(height: DroppyWashSize.row, tone: .accent(.orange)))
            }
        } else if !isEnabled {
            VStack(spacing: 6) {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                DropletText("Edge gestures are paused")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "hand.point.up.left.and.text")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                DropletText("Touch the trackpad to preview edges and zones")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
            }
        }
    }

    private func touchPointView(touch: FringeTouchPoint) -> some View {
        // macOS indirect trackpad y goes from bottom (0.0) to top (1.0). In SwiftUI y goes top (0) to bottom (height).
        let screenX = touch.position.x * canvasSize.width
        let screenY = (1.0 - touch.position.y) * canvasSize.height

        return ZStack {
            Circle()
                .stroke(touch.isResting ? Color.red : Color.blue, lineWidth: 2)
                .frame(width: 32, height: 32)
                .background(
                    Circle()
                        .fill((touch.isResting ? Color.red : Color.blue).opacity(0.3))
                )

            Circle()
                .fill(AdaptiveColors.notchSurfacePrimaryText)
                .frame(width: 6, height: 6)
        }
        .position(x: screenX, y: screenY)
    }
}
