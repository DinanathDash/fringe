# Changelog

## [1.1.0] - 2026-12-21

- Added Command Center quick tiles (an Edge gestures toggle tile with compact notch support and detail popover, plus a Trackpad visualizer action tile).
- Added Thunderstorm launcher commands, `/fringe` slash scope, edge/corner search with live inspector preview, and Cmd+K actions.
- Replaced Settings menu pickers with Droppy's native Liquid Menu picker rows, removed bordered button overrides and deprecated row icons, switched Reset confirmation to non-modal async confirmation, and added Settings Search anchors.
- Wrapped the Trackpad visualizer expanded surface with `ExpandedSurfaceBox` and notch/camera-island cutout wrapping, aligned start-zone overlays with live gesture tracking, added Accessibility/paused canvas states, and prevented stale visualizer/export state during deactivation or concurrent log exports.
- Updated shelf widget header control sizing to `context.headerWashControlSize`, added a right-click context menu for pause/resume, visualizer, and settings, and aligned UI copy to sentence case.
- Added `Only when hovering the notch` under Accuracy in Settings (off by default) to start edge drags and corner double-taps only when the pointer is over the notch.
- Added full localization (`Localizable.xcstrings`) across all 28 languages supported by Droppy.

## [1.0.14] - 2026-11-29

- Paused gesture listening when a Mac user account is switched to the background or when displays sleep, preventing inactive user sessions from receiving trackpad input.
- Added a Require Force Click option under Accuracy in Settings to only recognize edge drags while pressing down on the trackpad, stopping accidental palm brushes during typing.
- Added comprehensive slide-level diagnostic logging for edge engagements, step counts, total travel, media key triggers, and gesture endings.

## [1.0.13] - 2026-11-24

- Hid the legacy Permissions section on Droppy hosts with DroppyKit 1.29 and later, where Droppy shows permissions under "What it can do", and added manifest capability reasons for Accessibility and Screen Recording.
- Replaced static "Fringe" text in the shelf widget header with live gesture status (Active, Paused, or Needs access).
- Unified shelf widget header button sizing to 28 pt (24 pt in tight rows) across solo, wrapped, and paired mounts.
- Placed Open (secondary) on the left and Show in Finder (primary) on the right in the Screenshot saved HUD card.

## [1.0.11] - 2026-11-15

- Added an interactive trackpad visualizer in the expanded notch area to preview edge sliders, start zones, palm rejection, and live touches.
- Added native HUD card previews with screenshot thumbnails when saving captures to the Desktop.
- Added HUD feedback pills and alerts when pausing gestures or when Accessibility permission is missing.
- Added Model Context Protocol tools for AI assistants to inspect status, toggle gestures, and adjust edge or corner assignments.
- Added a reset button in Settings to restore standard edge sliders, corners, and sensitivity thresholds to their defaults.

## [1.0.10] - 2026-11-14

- Fixed the shelf widget beside another widget cutting its words short: each edge or corner that does something now gets its own row, where on the trackpad beside what it does, and the zones that are off share one last row.

## [1.0.9] - 2026-11-14

- Added Put the pointer back after a slide, on by default: when you lift your finger after an edge slide, the pointer returns to where it started.

## [1.0.8] - 2026-11-13

- Redesigned shelf widget into a calm, borderless 3x3 trackpad map matching native Droppy design (415 x 143 pt):
  - Physical 3x3 layout with corners in corners and edges on sides, wrapping the camera notch via `ShelfWidgetNotchWrapRow`.
  - Replaced glass active pill with standard `DroppyWashCircleButtonStyle` pause/resume wash control.
  - Automatically switches to compact glyph-only layout in paired shelf widgets.
- Added Corner double-tap gestures with configurable actions for all four corners (defaulting to Off):
  - Corner mute: double-tap an assigned corner to mute/unmute your Mac.
  - Screenshots: double-tap an assigned corner to capture a screenshot saved directly to Desktop.
  - Play or pause: double-tap an assigned corner to toggle media playback.
- Added "Skip tracks" sliding action on trackpad edges (`forward.end.fill`) to skip one track per swipe.
- Added bottom edge configuration with bi-directional adjustment (slide right from left third to increase, slide left from right third to decrease).
- Added configurable "Start zone" slider in Settings (15% to 50%, default 33%) to customize how far from corners a drag can begin.
- Added explanatory captions to "Accuracy", "Corners", and "Edges" section headers in Settings.
- Improved edge drag palm rejection so active gestures are not cancelled prematurely by trackpad perimeter resting flags.
- Fixed bottom edge swipe decrement start margin tolerance and horizontal motion disambiguation.
- Added Accessibility permission status row in Settings with an "Open Settings" button and automatic retry on grant.
- Added "Needs permission" warning indicator in the shelf widget when Accessibility is missing.

## [1.0.7] - 2026-11-13

- Fixed Droppy crashing during an edge slide when Fringe's gestures were switched off, or Fringe was turned off, while the trackpad was still sending events.

## [1.0.6] - 2026-11-09

- Fixed Export Logs blocking capture shortcuts while its save dialog was open.

## [1.0.4] - 2026-11-05

- Fixed sliding down the left edge from the top left corner, which always went to the top edge: in a corner two edges share, the way you slide now picks the edge.

## [1.0.3] - 2026-11-05

- Fixed a crash in Droppy while you touched the trackpad: Fringe now reads trackpad gestures on the main thread again, as AppKit requires.

## [1.0.2] - 2026-11-04

- First release in the Droplet Store: slide along your trackpad's edges to change the volume, display brightness and keyboard backlight.
- Runs on Droppy 15.3 and later, where it needed a Droppy that had not shipped yet.
- Fringe listens to the trackpad on a thread of its own, only while gestures are on.
- Settings are kept with Fringe's own preferences in Droppy.
- The settings page uses Droppy's native pop-ups and sliders, and the edge width slider covers exactly the range Fringe uses.
- The shelf widget sits on Droppy's padding, and its Active switch and the settings page always agree.
- Logs are exported without starting a process inside Droppy.

## [1.0.1] - 2026-11-04

- Initial release of Fringe.
- Control system volume, display brightness, and keyboard backlight by dragging along trackpad edges.
- Single-finger extreme edge dragging with direct drag and optional modifier key guards (Fn, Option, Control, Command).
- Prevent background page scrolling by using single-finger edge tracking instead of two-finger gestures.
- Full compliance with listen-only input tap guidelines (no swallowed or intercepted events).
