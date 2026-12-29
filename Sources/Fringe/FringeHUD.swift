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
    static func presentScreenshot(url: URL, thumbnail: NSImage?, host: DropletHost?) {
        guard let host, host.isGranted(.hud) else { return }

        let filename = url.lastPathComponent
        let label = String(dropletLocalized: "Screenshot saved to Desktop")

        let actions = [
            DropletHUDAction(title: String(dropletLocalized: "Open")) {
                NSWorkspace.shared.open(url)
            },
            DropletHUDAction(title: String(dropletLocalized: "Show in Finder"), isPrimary: true) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        ]

        let card = DropletHUDCard(
            title: String(dropletLocalized: "Screenshot saved"),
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
            DropletText("Saved")
                .font(.system(size: 12, weight: .medium))
        }

        _ = host.hud.present(request)
    }

    static func presentScreenshot(url: URL, thumbnailCGImage: CGImage?, host: DropletHost?) {
        let thumbnail = thumbnailCGImage.map {
            NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
        }
        presentScreenshot(url: url, thumbnail: thumbnail, host: host)
    }

    // MARK: - Accessibility Revoked / Missing HUD Card

    /// Presents a native Droppy HUD card when Accessibility permission is missing or revoked,
    /// with an action button to open System Settings.
    static func presentAccessibilityAlert(host: DropletHost?, onOpenSettings: @escaping @MainActor @Sendable () -> Void) {
        guard let host, host.isGranted(.hud) else { return }

        let card = DropletHUDCard(
            title: String(dropletLocalized: "Fringe paused"),
            message: String(dropletLocalized: "Accessibility permission is required to listen for trackpad edge gestures."),
            systemImage: "hand.raised.slash.fill",
            tint: .orange,
            progress: nil,
            actions: [
                DropletHUDAction(id: "open_settings", title: String(dropletLocalized: "Open Settings"), isPrimary: true, perform: onOpenSettings)
            ]
        )

        let request = DropletHUDRequest(
            id: accessibilityHUDID,
            duration: 6.0,
            priority: .normal,
            accessibilityLabel: String(dropletLocalized: "Fringe paused: Accessibility permission is required"),
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "hand.raised.slash.fill")
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(Color.orange)
        } trailing: {
            DropletText("Permission needed")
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

        let title = isEnabled ? String(dropletLocalized: "Fringe active") : String(dropletLocalized: "Fringe paused")
        let message = isEnabled
            ? String(dropletLocalized: "Trackpad edge sliders enabled")
            : String(dropletLocalized: "Trackpad edge sliders paused")
        let systemImage = isEnabled ? "play.fill" : "pause.fill"
        let tint: Color = isEnabled ? .green : .orange
        let trailingText = isEnabled ? String(dropletLocalized: "Active") : String(dropletLocalized: "Paused")
        let label = isEnabled ? String(dropletLocalized: "Fringe gestures active") : String(dropletLocalized: "Fringe gestures paused")

        let card = DropletHUDCard(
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
            Text(verbatim: trailingText)
                .font(.system(size: 12, weight: .medium))
        }

        _ = host.hud.present(request)
    }

    // MARK: - Thumbnail Loading

    nonisolated static func loadThumbnailCGImage(from url: URL, maxPixelSize: Int = 240) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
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
