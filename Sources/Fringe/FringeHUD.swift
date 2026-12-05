//
//  FringeHUD.swift
//  Fringe
//

import AppKit
@_weakLinked import DroppyKit
import ImageIO
import SwiftUI

@MainActor
enum FringeHUD {
    static let screenshotHUDID = "fringe.screenshot"
    static let toggleHUDID = "fringe.toggle"
    static let accessibilityHUDID = "fringe.accessibility"

    // MARK: - Screenshot HUD Card with Image Preview

    /// Presents a native Droppy HUD card for a captured screenshot with thumbnail preview and Finder/Open actions.
    static func presentScreenshot(url: URL, host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let filename = url.lastPathComponent
        let label = "Screenshot saved to Desktop"
        let thumbnail = loadThumbnail(from: url)

        let actions = [
            DropletHUDAction(title: "Open") {
                NSWorkspace.shared.open(url)
            },
            DropletHUDAction(title: "Show in Finder", isPrimary: true) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        ]

        let card: DropletHUDCard
        if #_hasSymbol(DropletHUDArt.self) {
            card = DropletHUDCard(
                title: "Screenshot saved",
                message: filename,
                art: DropletHUDArt {
                    ScreenshotCardArt(image: thumbnail)
                },
                systemImage: "camera.viewfinder",
                tint: .blue,
                progress: nil,
                trailingText: nil,
                actions: actions
            )
        } else {
            card = DropletHUDCard(
                title: "Screenshot saved",
                message: filename,
                systemImage: "camera.viewfinder",
                tint: .blue,
                progress: nil,
                actions: actions
            )
        }

        let request = DropletHUDRequest(
            id: screenshotHUDID,
            duration: 5.0,
            priority: .normal,
            accessibilityLabel: label,
            card: card,
            isExpanded: true
        ) {
            ScreenshotThumbnailView(image: thumbnail, size: 24)
        } trailing: {
            Text("Saved")
                .font(.system(size: 12, weight: .medium))
        }

        _ = host.hud.present(request)
    }

    // MARK: - Accessibility Revoked / Missing HUD Card

    /// Presents a native Droppy HUD card when Accessibility permission is missing or revoked,
    /// with an action button to open System Settings.
    static func presentAccessibilityAlert(host: DropletHost?, onOpenSettings: @escaping @MainActor @Sendable () -> Void) {
        guard let host, host.isGranted(.hud) else { return }

        let card = DropletHUDCard(
            title: "Fringe paused",
            message: "Accessibility permission is required to listen for trackpad edge gestures.",
            systemImage: "hand.raised.slash.fill",
            tint: .orange,
            progress: nil,
            actions: [
                DropletHUDAction(id: "open_settings", title: "Open Settings", isPrimary: true, perform: onOpenSettings)
            ]
        )

        let request = DropletHUDRequest(
            id: accessibilityHUDID,
            duration: 6.0,
            priority: .normal,
            accessibilityLabel: "Fringe paused: Accessibility permission is required",
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "hand.raised.slash.fill")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(Color.orange)
        } trailing: {
            Text("Permission needed")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.orange)
        }

        _ = host.hud.present(request)
    }

    static func dismissAccessibilityAlert(host: DropletHost?) {
        host?.hud.dismiss(id: accessibilityHUDID)
    }

    // MARK: - Island Notification Pill for Toggle (Pause / Resume)

    /// Presents Droppy's native Island Notification Pill when Fringe gestures are paused or resumed.
    static func presentToggle(isEnabled: Bool, host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let title = isEnabled ? "Fringe active" : "Fringe paused"
        let message = isEnabled ? "Trackpad edge sliders enabled" : "Trackpad edge sliders paused"
        let systemImage = isEnabled ? "play.fill" : "pause.fill"
        let tint: Color = isEnabled ? .green : .orange
        let trailingText = isEnabled ? "Active" : "Paused"
        let label = isEnabled ? "Fringe gestures active" : "Fringe gestures paused"

        let card: DropletHUDCard
        if #_hasSymbol(DropletHUDArt.self) {
            card = DropletHUDCard(
                title: title,
                message: message,
                art: DropletHUDArt {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                },
                systemImage: systemImage,
                tint: tint,
                progress: nil,
                trailingText: trailingText,
                actions: []
            )
        } else {
            card = DropletHUDCard(
                title: title,
                message: message,
                systemImage: systemImage,
                tint: tint,
                progress: nil,
                actions: []
            )
        }

        let request = DropletHUDRequest(
            id: toggleHUDID,
            duration: 2.0,
            priority: .normal,
            accessibilityLabel: label,
            card: card,
            isExpanded: true
        ) {
            Image(systemName: systemImage)
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(tint)
        } trailing: {
            Text(trailingText)
                .font(.system(size: 12, weight: .medium))
        }

        _ = host.hud.present(request)
    }

    // MARK: - Thumbnail Loading

    private static func loadThumbnail(from url: URL, maxPixelSize: Int = 300) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOf: url)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

// MARK: - Screenshot Previews

struct ScreenshotCardArt: View {
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: "photo")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.blue)
        }
    }
}

struct ScreenshotThumbnailView: View {
    let image: NSImage?
    var size: CGFloat = 24

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5)
                )
        } else {
            Image(systemName: "photo")
                .font(.system(size: size * 0.7, weight: .medium))
                .foregroundStyle(.blue)
        }
    }
}
