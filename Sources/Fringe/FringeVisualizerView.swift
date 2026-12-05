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
    @ObservedObject private var touchStream: FringeTouchStream
    let context: ExpandedSurfaceContext
    let onClose: () -> Void

    public init(engine: FringeEngine, context: ExpandedSurfaceContext, onClose: @escaping () -> Void) {
        self.engine = engine
        self._touchStream = ObservedObject(wrappedValue: engine.touchStream)
        self.context = context
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: DroppySpacing.md) {
            headerRow

            trackpadCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            footerLegend
        }
        .padding(DroppySpacing.lg)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .onAppear {
            engine.setVisualizerOpen(true)
        }
        .onDisappear {
            engine.setVisualizerOpen(false)
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center) {
            HStack(spacing: DroppySpacing.xsm) {
                Image(systemName: "macbook.and.ipad")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.blue)
                Text("Trackpad Visualizer")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
            }

            Spacer()

            if engine.state.isEngaged, let edge = engine.state.activeEdge {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text("Sliding \(edge.label)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.green)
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
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(
                DroppyWashCircleButtonStyle(
                    diameter: 26,
                    tone: .neutral,
                    usesAdaptiveForegrounds: true
                )
            )
            .help("Close Visualizer")
        }
    }

    // MARK: - Canvas

    private var trackpadCanvas: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let marginFrac = CGFloat(engine.settings.edgeMarginFraction)
            let startFrac = CGFloat(engine.settings.startZoneFraction)

            ZStack {
                // Trackpad Base
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AdaptiveColors.notchSurfacePrimaryText.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(AdaptiveColors.notchSurfacePrimaryText.opacity(0.12), lineWidth: 1)
                    )

                // Corner Start Zones (Subtle fill)
                // Top-Left
                cornerZone(rect: CGRect(x: 0, y: 0, width: w * startFrac, height: h * marginFrac * 2.5))
                cornerZone(rect: CGRect(x: 0, y: 0, width: w * marginFrac * 2.5, height: h * startFrac))

                // Top-Right
                cornerZone(rect: CGRect(x: w * (1 - startFrac), y: 0, width: w * startFrac, height: h * marginFrac * 2.5))
                cornerZone(rect: CGRect(x: w * (1 - marginFrac * 2.5), y: 0, width: w * marginFrac * 2.5, height: h * startFrac))

                // Bottom-Left
                cornerZone(rect: CGRect(x: 0, y: h * (1 - marginFrac * 2.5), width: w * startFrac, height: h * marginFrac * 2.5))
                cornerZone(rect: CGRect(x: 0, y: h * (1 - startFrac), width: w * marginFrac * 2.5, height: h * startFrac))

                // Bottom-Right
                cornerZone(rect: CGRect(x: w * (1 - startFrac), y: h * (1 - marginFrac * 2.5), width: w * startFrac, height: h * marginFrac * 2.5))
                cornerZone(rect: CGRect(x: w * (1 - marginFrac * 2.5), y: h * (1 - startFrac), width: w * marginFrac * 2.5, height: h * startFrac))

                // Edge Margin Threshold Lines
                // Top
                edgeBoundary(
                    rect: CGRect(x: 0, y: 0, width: w, height: h * marginFrac),
                    isActive: engine.state.activeEdge == .top,
                    label: engine.settings.topAction.label
                )
                // Bottom
                edgeBoundary(
                    rect: CGRect(x: 0, y: h * (1 - marginFrac), width: w, height: h * marginFrac),
                    isActive: engine.state.activeEdge == .bottom,
                    label: engine.settings.bottomAction.label
                )
                // Left
                edgeBoundary(
                    rect: CGRect(x: 0, y: 0, width: w * marginFrac, height: h),
                    isActive: engine.state.activeEdge == .left,
                    label: engine.settings.leftAction.label
                )
                // Right
                edgeBoundary(
                    rect: CGRect(x: w * (1 - marginFrac), y: 0, width: w * marginFrac, height: h),
                    isActive: engine.state.activeEdge == .right,
                    label: engine.settings.rightAction.label
                )

                // Live Touches
                ForEach(touchStream.touches) { touch in
                    touchPointView(touch: touch, canvasSize: geo.size)
                }

                if touchStream.touches.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "hand.point.up.left.and.text")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(AdaptiveColors.notchSurfaceTertiaryText)
                        Text("Touch the trackpad to preview edges & zones")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func cornerZone(rect: CGRect) -> some View {
        Rectangle()
            .fill(Color.orange.opacity(0.08))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func edgeBoundary(rect: CGRect, isActive: Bool, label: String) -> some View {
        Rectangle()
            .fill(isActive ? Color.green.opacity(0.35) : Color.blue.opacity(0.12))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private func touchPointView(touch: FringeTouchPoint, canvasSize: CGSize) -> some View {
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

    // MARK: - Footer Legend

    private var footerLegend: some View {
        HStack(spacing: DroppySpacing.lg) {
            legendItem(color: .blue.opacity(0.35), title: "Edge Sliders (\(Int(engine.settings.edgeMarginFraction * 100))%)")
            legendItem(color: .orange.opacity(0.35), title: "Start Zone (\(Int(engine.settings.startZoneFraction * 100))%)")
            legendItem(color: .red.opacity(0.5), title: "Resting Palm")
            legendItem(color: .green, title: "Active Gesture")
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(title)
        }
    }
}
