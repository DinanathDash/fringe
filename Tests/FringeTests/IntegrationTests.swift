import DroppyKit
import Foundation
import Testing
@testable import Fringe

@MainActor
@Suite("Capabilities and integrations")
struct IntegrationTests {
    @Test("Command Center exposes gestures and visualizer tiles with detail popover only on gestures")
    func commandCenterTiles() {
        let droplet = FringeDroplet()
        let tiles = droplet.commandCenterTiles
        #expect(tiles.count == 2)

        let gestures = tiles.first { $0.id == FringeDroplet.gesturesTileID }
        let visualizer = tiles.first { $0.id == FringeDroplet.visualizerTileID }
        #expect(gestures?.supportsIslandCompact == true)
        #expect(gestures?.supportsDetailPopover == true)
        #expect(visualizer?.supportsIslandCompact == false)
        #expect(visualizer?.supportsDetailPopover == false)

        let gesturesPopover = droplet.makeCommandCenterDetailPopover(
            FringeDroplet.gesturesTileID,
            context: DropletCommandCenterDetailContext(tileID: FringeDroplet.gesturesTileID)
        )
        let visualizerPopover = droplet.makeCommandCenterDetailPopover(
            FringeDroplet.visualizerTileID,
            context: DropletCommandCenterDetailContext(tileID: FringeDroplet.visualizerTileID)
        )
        #expect(gesturesPopover != nil)
        #expect(visualizerPopover == nil)
    }

    @Test("Thunderstorm scoped search returns status, visualizer, edges, and corners within maxResults")
    func thunderstormScopedSearch() async {
        let droplet = FringeDroplet()
        let context = DropletThunderstormSearchContext(rawQuery: "", activeScope: "fringe", maxResults: 20)
        let results = await droplet.searchThunderstorm(query: "", context: context)

        #expect(results.contains { $0.id == "toggle-gestures" })
        #expect(results.contains { $0.id == "open-visualizer" })
        #expect(results.contains { $0.id == "edge:Left" })
        #expect(results.contains { $0.id == "corner:Top-Left" })

        let limitedContext = DropletThunderstormSearchContext(rawQuery: "", activeScope: "fringe", maxResults: 3)
        let limited = await droplet.searchThunderstorm(query: "", context: limitedContext)
        #expect(limited.count == 3)
    }

    @Test("Thunderstorm actions toggle gestures and configure edges/corners")
    func thunderstormActions() async {
        let droplet = FringeDroplet()
        let actionContext = DropletThunderstormActionContext(query: "", activeScope: "fringe")

        #expect(droplet.engine.settings.isEnabled == true)
        let toggleOutcome = await droplet.performThunderstormAction(
            resultID: "toggle-gestures",
            actionID: nil,
            context: actionContext
        )
        if case let .toast(message) = toggleOutcome {
            #expect(message.isEmpty == false)
        } else {
            Issue.record("Expected toast outcome from toggle-gestures")
        }
        #expect(droplet.engine.settings.isEnabled == false)

        let edgeOutcome = await droplet.performThunderstormAction(
            resultID: "edge:Bottom",
            actionID: "set-edge:Bottom:Volume",
            context: actionContext
        )
        if case .toast = edgeOutcome {
            #expect(droplet.engine.settings.bottomAction == .volume)
            #expect(droplet.engine.settings.leftAction == .none)
        } else {
            Issue.record("Expected toast outcome from set-edge")
        }

        let cornerOutcome = await droplet.performThunderstormAction(
            resultID: "corner:Top-Right",
            actionID: "set-corner:Top-Right:Mute",
            context: actionContext
        )
        if case .toast = cornerOutcome {
            #expect(droplet.engine.settings.topRightCornerAction == .mute)
        } else {
            Issue.record("Expected toast outcome from set-corner")
        }

        let invalidOutcome = await droplet.performThunderstormAction(
            resultID: "edge:Bottom",
            actionID: "set-edge:Bottom:Bogus",
            context: actionContext
        )
        if case .failed = invalidOutcome {
        } else {
            Issue.record("Expected failed outcome for invalid edge action")
        }

        let edgeActions = droplet.thunderstormActions(for: "edge:Bottom")
        let volumeAction = edgeActions.first { $0.id == "set-edge:Bottom:Volume" }
        #expect(volumeAction?.isEnabled == false)
    }

    @Test("MCP tools configure and report requireNotchHover and reset defaults while preserving enabled state")
    func mcpToolsNotchHoverAndReset() async throws {
        let droplet = FringeDroplet()

        _ = try await droplet.performMCPTool(named: "set_fringe_enabled", argumentsJSON: #"{"enabled": false}"#)
        _ = try await droplet.performMCPTool(
            named: "configure_tuning",
            argumentsJSON: #"{"requireForceClick": true, "requireNotchHover": true, "startZonePercent": 45}"#
        )

        #expect(droplet.engine.settings.isEnabled == false)
        #expect(droplet.engine.settings.requireForceClick == true)
        #expect(droplet.engine.settings.requireNotchHover == true)
        #expect(droplet.engine.settings.startZoneFraction == 0.45)

        let statusJSON = try await droplet.performMCPTool(named: "get_fringe_status", argumentsJSON: "{}")
        let status = try JSONSerialization.jsonObject(with: Data(statusJSON.utf8)) as? [String: Any]
        let tuning = status?["tuning"] as? [String: Any]
        #expect(tuning?["requireNotchHover"] as? Bool == true)
        #expect(tuning?["requireForceClick"] as? Bool == true)
        #expect(tuning?["startZonePercent"] as? Int == 45)

        _ = try await droplet.performMCPTool(named: "reset_to_defaults", argumentsJSON: "{}")
        #expect(droplet.engine.settings.isEnabled == false)
        #expect(droplet.engine.settings.requireNotchHover == false)
        #expect(droplet.engine.settings.requireForceClick == false)
        #expect(droplet.engine.settings.startZoneFraction == 0.33)
    }
}
