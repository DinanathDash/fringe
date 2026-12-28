//
//  FringeMCP.swift
//  Fringe
//

@_weakLinked import DroppyKit
import Foundation

enum FringeMCPError: LocalizedError {
    case unknownTool(String)
    case invalidArgument(String)

    var errorDescription: String? {
        switch self {
        case .unknownTool(let name):
            return "Unknown Fringe MCP tool: '\(name)'."
        case .invalidArgument(let message):
            return "Invalid argument: \(message)"
        }
    }
}

extension FringeDroplet: MCPToolProviding {
    public var mcpTools: [DropletMCPTool] {
        [
            DropletMCPTool(
                name: "get_fringe_status",
                title: "Get Fringe status",
                summary: "Returns Fringe's current configuration, including active state, Accessibility permission, edge assignments, corner double-tap actions, and sensitivity tuning."
            ),
            DropletMCPTool(
                name: "set_fringe_enabled",
                title: "Enable or pause Fringe",
                summary: "Enables or pauses Fringe trackpad gestures. Takes {\"enabled\": true|false}.",
                inputSchemaJSON: #"{"type":"object","properties":{"enabled":{"type":"boolean","description":"True to enable edge gestures, false to pause them"}},"required":["enabled"]}"#
            ),
            DropletMCPTool(
                name: "configure_edge_action",
                title: "Configure edge action",
                summary: "Sets the action for a trackpad edge (top, bottom, left, right). Valid actions: volume, brightness, keyboardBrightness, media, none.",
                inputSchemaJSON: #"{"type":"object","properties":{"edge":{"type":"string","enum":["top","bottom","left","right"],"description":"The trackpad edge to configure"},"action":{"type":"string","enum":["volume","brightness","keyboardBrightness","media","none"],"description":"The action to trigger when sliding along this edge"}},"required":["edge","action"]}"#
            ),
            DropletMCPTool(
                name: "configure_corner_action",
                title: "Configure corner action",
                summary: "Sets the double-tap action for a trackpad corner (topLeft, topRight, bottomLeft, bottomRight). Valid actions: none, mute, screenshot, playPause.",
                inputSchemaJSON: #"{"type":"object","properties":{"corner":{"type":"string","enum":["topLeft","topRight","bottomLeft","bottomRight"],"description":"The trackpad corner to configure"},"action":{"type":"string","enum":["none","mute","screenshot","playPause"],"description":"The action to trigger on double-tap"}},"required":["corner","action"]}"#
            ),
            DropletMCPTool(
                name: "configure_tuning",
                title: "Configure sensitivity tuning",
                summary: "Tunes gesture sensitivity thresholds. Takes optional startZonePercent (15 to 50), edgeMarginPercent (2 to 8), stepDistancePercent (2 to 8), modifierGuard ('none', 'fn', 'option', 'control', 'command'), requireForceClick (boolean), and requireNotchHover (boolean).",
                inputSchemaJSON: #"{"type":"object","properties":{"startZonePercent":{"type":"number","description":"Corner start zone size (15 to 50)"},"edgeMarginPercent":{"type":"number","description":"Border edge margin width (2 to 8)"},"stepDistancePercent":{"type":"number","description":"Travel per step (2 to 8)"},"modifierGuard":{"type":"string","enum":["none","fn","option","control","command"],"description":"Key that must be held for gestures to count"},"requireForceClick":{"type":"boolean","description":"True to require pressing down on trackpad while sliding"},"requireNotchHover":{"type":"boolean","description":"True to only start gestures when the pointer is hovering over the notch"}}}"#
            ),
            DropletMCPTool(
                name: "reset_to_defaults",
                title: "Reset Fringe settings to defaults",
                summary: "Resets all edge actions, corner actions, and sensitivity tuning back to default factory settings.",
                isDestructive: true
            )
        ]
    }

    public func performMCPTool(named name: String, argumentsJSON: String) async throws -> String {
        switch name {
        case "get_fringe_status":
            return try encodeStatus()

        case "set_fringe_enabled":
            let data = Data(argumentsJSON.utf8)
            struct Args: Decodable { let enabled: Bool }
            let args = try JSONDecoder().decode(Args.self, from: data)
            if engine.settings.isEnabled != args.enabled {
                toggleEnabled(showHUD: true)
            }
            return try encodeStatus()

        case "configure_edge_action":
            let data = Data(argumentsJSON.utf8)
            struct Args: Decodable {
                let edge: String
                let action: String
            }
            let args = try JSONDecoder().decode(Args.self, from: data)
            guard let edge = parseEdge(args.edge) else {
                throw FringeMCPError.invalidArgument("Unknown edge '\(args.edge)'. Must be 'top', 'bottom', 'left', or 'right'.")
            }
            guard let action = parseAction(args.action) else {
                throw FringeMCPError.invalidArgument("Unknown action '\(args.action)'. Must be 'volume', 'brightness', 'keyboardBrightness', 'media', or 'none'.")
            }
            engine.settings.setAction(action, for: edge)
            return try encodeStatus()

        case "configure_corner_action":
            let data = Data(argumentsJSON.utf8)
            struct Args: Decodable {
                let corner: String
                let action: String
            }
            let args = try JSONDecoder().decode(Args.self, from: data)
            guard let corner = parseCorner(args.corner) else {
                throw FringeMCPError.invalidArgument("Unknown corner '\(args.corner)'. Must be 'topLeft', 'topRight', 'bottomLeft', or 'bottomRight'.")
            }
            guard let action = parseCornerAction(args.action) else {
                throw FringeMCPError.invalidArgument("Unknown action '\(args.action)'. Must be 'none', 'mute', 'screenshot', or 'playPause'.")
            }
            engine.settings.setAction(action, for: corner)
            return try encodeStatus()

        case "configure_tuning":
            let data = Data(argumentsJSON.utf8)
            struct Args: Decodable {
                let startZonePercent: Double?
                let edgeMarginPercent: Double?
                let stepDistancePercent: Double?
                let modifierGuard: String?
                let requireForceClick: Bool?
                let requireNotchHover: Bool?
            }
            let args = try JSONDecoder().decode(Args.self, from: data)
            if let start = args.startZonePercent {
                let fraction = start / 100.0
                guard FringeSettings.startZoneRange.contains(fraction) else {
                    throw FringeMCPError.invalidArgument("startZonePercent must be between 15 and 50.")
                }
                engine.settings.startZoneFraction = fraction
            }
            if let margin = args.edgeMarginPercent {
                let fraction = margin / 100.0
                guard FringeSettings.edgeMarginRange.contains(fraction) else {
                    throw FringeMCPError.invalidArgument("edgeMarginPercent must be between 2 and 8.")
                }
                engine.settings.edgeMarginFraction = fraction
            }
            if let step = args.stepDistancePercent {
                let fraction = step / 100.0
                guard FringeSettings.stepDistanceRange.contains(fraction) else {
                    throw FringeMCPError.invalidArgument("stepDistancePercent must be between 2 and 8.")
                }
                engine.settings.stepDistance = fraction
            }
            if let guardKey = args.modifierGuard {
                guard let modifier = parseModifierGuard(guardKey) else {
                    throw FringeMCPError.invalidArgument("Unknown modifierGuard '\(guardKey)'. Must be 'none', 'fn', 'option', 'control', or 'command'.")
                }
                engine.settings.modifierGuard = modifier
            }
            if let forceClick = args.requireForceClick {
                engine.settings.requireForceClick = forceClick
            }
            if let notchHover = args.requireNotchHover {
                engine.settings.requireNotchHover = notchHover
            }
            return try encodeStatus()

        case "reset_to_defaults":
            let wasEnabled = engine.settings.isEnabled
            var defaults = FringeSettings()
            defaults.isEnabled = wasEnabled
            engine.settings = defaults
            return try encodeStatus()

        default:
            throw FringeMCPError.unknownTool(name)
        }
    }

    // MARK: - Helpers

    private func encodeStatus() throws -> String {
        let status: [String: Any] = [
            "isEnabled": engine.settings.isEnabled,
            "isAccessibilityGranted": engine.isAccessibilityGranted,
            "isListening": engine.isListening,
            "edges": [
                "top": engine.settings.topAction.rawValue,
                "bottom": engine.settings.bottomAction.rawValue,
                "left": engine.settings.leftAction.rawValue,
                "right": engine.settings.rightAction.rawValue
            ],
            "corners": [
                "topLeft": engine.settings.topLeftCornerAction.rawValue,
                "topRight": engine.settings.topRightCornerAction.rawValue,
                "bottomLeft": engine.settings.bottomLeftCornerAction.rawValue,
                "bottomRight": engine.settings.bottomRightCornerAction.rawValue
            ],
            "tuning": [
                "startZonePercent": Int((engine.settings.startZoneFraction * 100).rounded()),
                "edgeMarginPercent": Int((engine.settings.edgeMarginFraction * 100).rounded()),
                "stepDistancePercent": Int((engine.settings.stepDistance * 100).rounded()),
                "modifierGuard": engine.settings.modifierGuard.rawValue,
                "requireForceClick": engine.settings.requireForceClick,
                "requireNotchHover": engine.settings.requireNotchHover
            ],
            "feedback": [
                "hapticFeedbackEnabled": engine.settings.hapticFeedbackEnabled,
                "hudFeedbackEnabled": engine.settings.hudFeedbackEnabled
            ]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: status, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: jsonData, as: UTF8.self)
    }

    private func parseEdge(_ raw: String) -> FringeEdge? {
        switch raw.lowercased() {
        case "top": return .top
        case "bottom": return .bottom
        case "left": return .left
        case "right": return .right
        default: return nil
        }
    }

    private func parseAction(_ raw: String) -> FringeAction? {
        switch raw.lowercased() {
        case "volume": return .volume
        case "brightness", "displaybrightness", "display brightness": return .brightness
        case "keyboardbrightness", "keyboard backlight", "keyboard": return .keyboardBrightness
        case "media", "skiptracks", "skip tracks", "skip": return .media
        case "none", "disabled", "off": return FringeAction.none
        default: return nil
        }
    }

    private func parseCorner(_ raw: String) -> FringeCorner? {
        switch raw.lowercased() {
        case "topleft", "top-left", "top_left": return .topLeft
        case "topright", "top-right", "top_right": return .topRight
        case "bottomleft", "bottom-left", "bottom_left": return .bottomLeft
        case "bottomright", "bottom-right", "bottom_right": return .bottomRight
        default: return nil
        }
    }

    private func parseCornerAction(_ raw: String) -> FringeCornerAction? {
        switch raw.lowercased() {
        case "none", "disabled", "off": return FringeCornerAction.none
        case "mute", "mute volume": return .mute
        case "screenshot", "screenshots": return .screenshot
        case "playpause", "play / pause", "play_pause", "media": return .playPause
        default: return nil
        }
    }

    private func parseModifierGuard(_ raw: String) -> ModifierGuard? {
        switch raw.lowercased() {
        case "none", "no key", "direct": return ModifierGuard.none
        case "fn", "globe", "fn (globe)": return .fn
        case "option", "opt", "⌥": return .option
        case "control", "ctrl", "⌃": return .control
        case "command", "cmd", "⌘": return .command
        default: return nil
        }
    }
}
