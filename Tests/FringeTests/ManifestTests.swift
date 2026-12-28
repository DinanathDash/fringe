import Foundation
import Testing
import DroppyKit
@testable import Fringe

@Suite("Manifest")
struct ManifestTests {
    private func manifestJSON() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("droplet.json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    }

    private func capabilities() throws -> [String] {
        try manifestJSON()["capabilities"] as? [String] ?? []
    }

    @Test("droplet.json asks for screen-capture, which the screenshot corner needs")
    func screenshotNeedsScreenCapture() throws {
        #expect(FringeCornerAction.allCases.contains(.screenshot))
        #expect(try capabilities().contains("screen-capture"))
    }

    @Test("droplet.json still asks for what the edges, Command Center, Thunderstorm, and pause shortcut need")
    func keepsExistingCapabilities() throws {
        let caps = try capabilities()
        #expect(caps.contains("accessibility"))
        #expect(caps.contains("command-center"))
        #expect(caps.contains("expanded-surface"))
        #expect(caps.contains("global-shortcuts"))
        #expect(caps.contains("hud"))
        #expect(caps.contains("thunderstorm"))
    }

    @Test("droplet.json specifies minAPI 1.36.0 and minAppVersion 17.0.0 for 1.1.0")
    func requiresMinAPI136() throws {
        let manifest = try manifestJSON()
        let kit = manifest["kit"] as? [String: Any]
        #expect(manifest["version"] as? String == "1.1.0")
        #expect(manifest["minAppVersion"] as? String == "17.0.0")
        #expect(kit?["minAPI"] as? String == "1.36.0")
    }

    @MainActor
    @Test("FringeDroplet advertises widget with notch-wrap traits, Command Center tiles, Thunderstorm, and search anchors")
    func dropletDescriptors() {
        let droplet = FringeDroplet()
        let descriptors = droplet.widgetDescriptors
        #expect(descriptors.count == 1)
        #expect(descriptors.first?.id == FringeDroplet.widgetID)
        #expect(descriptors.first?.layoutTraits.preferredSoloWidth == 415)
        #expect(descriptors.first?.layoutTraits.notchWrap?.headerHeight == 34)

        let tileIDs = droplet.commandCenterTiles.map(\.id)
        #expect(tileIDs == [FringeDroplet.gesturesTileID, FringeDroplet.visualizerTileID])
        #expect(droplet.expandedSurfaces.map(\.id) == [FringeDroplet.visualizerSurfaceID])
        #expect(droplet.thunderstormSlashCommands.map(\.command) == ["fringe"])
        #expect(droplet.settingsSearchEntries.contains { $0.anchorID == "fringe.notchHover" })
    }
}
