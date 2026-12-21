# MangoFrame

A native, local macOS lecture framing and video recording prototype. Built with Swift, AppKit, Metal, ScreenCaptureKit and AVFoundation. No network code or third-party dependencies. Requires macOS 14+, Metal and Apple command line tools to rebuild. The packaged app is for Apple silicon.

## Install

1. Download `MangoFrame.dmg` from the [latest release](https://github.com/ArekGoetz/MangoFrame/releases/latest), open it, and drag MangoFrame to Applications.
2. Open MangoFrame. macOS says it cannot check the app, because it is not notarized by Apple. Click Done.
3. In System Settings → Privacy & Security, scroll down and click Open Anyway.
4. Start sharing, and allow Screen & System Audio Recording when asked. After an update macOS may need this again. If sharing is refused although the switch is on, remove MangoFrame from that list, then add it again.

## Present

1. Quit previous lecture-framing apps. Double-click MangoFrame.app. The amber frame appears; nothing is captured yet. Click MangoFrame ▾ at the frame's top left for the controls, or ✕ beside it to quit. The menu-bar item shows the status and offers Quit. More → Source lets you inspect the source. Verify the displayed source and destination before sharing. Projector defaults on, uses extended displays only, and remembers your switch. With one screen you get just the preview; More → Output can also enable a separate clean OBS window.
2. Set 30 (default) or 60 fps before sharing. Click Start sharing, authorize Screen & System Audio Recording if needed and reopen if macOS asks. More contains direct Settings links. LIVE means a complete frame arrived. Everything on the selected display, including your notifications, is eligible. The app excludes its own windows from the stream or refuses to start. Try on nonsensitive material first. External whole-desktop recorders have different filters; point OBS to Lecture Output instead.
3. For caret tracking, enable Typing → Follow while Live and grant optional Accessibility access. In unsupported editors, use the pointer. The app uses caret position and insertion-index changes, not typed characters. It ignores secure fields. Navigation may occasionally resemble typing.
4. Click Record video separately while Live. Silent MP4 saves in Movies (HD 1920×1080 or exact 2.20:1 at 1914×870). Shape is locked while recording. Stop recording before opening private materials. Stop sharing also finalizes the file. The recorder renders the full clean crop, fitting it to the movie dimensions even when the projector is pixel-locked. No mic, system audio, or virtual camera. Frame rates are targets; on overload, frames can drop while timing follows the clock.
5. Control–Option–Command–B immediately blanks the output and recording; blanking does not stop capture or the recording clock. Switch back with the same keys. A restores Auto; Z toggles auto-zoom; P toggles preview; 0 resets wide; arrows and ± steer manually. More → Shortcuts lists other commands. Use More → 1:1 for one source pixel per projected pixel, not a full desktop.

## Guide and steering

The preview is 240 or 480 points wide, reduced for very small displays. Six keys span the bottom. A second group sits inside the lower edge of the live crop. The guide uses four narrow gradient strips with contrasting hairlines. Everything except the separate control strip is click-through.

Taps pan a third of available travel or a sixth in Fine mode. The last step clips to the edge. There are three zoom positions (Fit, about √3, about 3×) or six geometric stops, each at the nearest multiple of 240 source pixels wide. A 450 ms press released inside an arrow cuts to that edge. A long ± release eases directly to Fit or 3×. Dragging out cancels. Manual steering enters Hold until Auto is re-enabled.

Auto evaluates at most once per second, separate from gesture tracking, optional caret polling and display refresh. Rules nominate a legal pan/zoom target from 12 move classes. A small local linear classifier compares the proposed class against Hold; repeated contrary adjustments within four seconds weaken that move for similar cues. Only bounded weights are saved. More → Forget manual corrections resets them. No screenshots, document names, keystrokes or text are saved by this feedback mechanism. A coarse brightness grid is compared in memory only. A sustained typing burst can reach 3×; circles or a stationary point take priority over incidental transit. A dialog and its same-app owner are framed together if they fit; broad changes and idle time can restore context. Window matching is a geometry heuristic, not semantic recognition.

## Build and verify

Run ./build.sh, ./test.sh, and ./check-panel.sh (panel check requires macOS 14.4+). The tests run in isolated off-display windows through Launch Services without starting desktop capture. They cover geometry, navigation, timing, local controls, scale, synthetic adaptation and H.264 encode/decode. The build creates build/MangoFrame.app. Keep the separate older copies as rollback candidates.

Bundle ID local.arekgoetz.MangoFrame stays constant from this version. Defaults to ad hoc signing; set SIGN_IDENTITY to an installed Apple Development identity for subsequent builds. Keep the same identity, bundle ID and application location. macOS may ask again; a stable ID alone does not guarantee permission persistence. This local build is not notarized. No certificate, privacy grant or Git remote is configured by the build.

Project map: main.swift coordinates the display and frame loop, Dashboard.swift owns the control panel, Output.swift and LecturePad.swift the presenter controls, Sharing.swift/Input.swift the source and permissions, Framing.swift and Director.swift the crop and policy, Renderer.swift and ClipWriter.swift the output paths. Camera.swift the camera view. Verification, PanelCheck, FrameCheck, InterfaceCheck, SafetyCheck and MovieCheck are the tests. Assets are generated from icon.swift.in.

## 0.8
- On launch the desktop crop guide is visible and the small preview is hidden. Open **MangoFrame ▾** at the top of the guide; while the frame is hidden, for example when the output is blanked, the menu-bar item also offers Show controls.
- Drag the rounded lower-right grip along the actual crop diagonal to zoom between Fit and 3×. Near-horizontal or near-vertical drags pan on one axis. A drag locks to one mode until you release. Keyboard shortcuts remain available. A manual move switches to Hold, as before.
- HD 16:9 and Cinema 2.2:1 remain available. Match uses the aspect of a connected extended display; projection can be disabled independently. Recorded dimensions are fixed when a clip starts. Disconnecting the source stops capture rather than switching desktops.
- Start sharing, then use ▶ to record, Ⅱ to pause, ▶ to resume, and ■ to stop. A pause leaves projection running and contributes no time or frames to the clip. Blank output, separately, records black while recording is active.
- Silent H.264 MP4 at 30 fps by default, or 60 fps. Find the result in Movies/MangoFrame/year, with names like 12-16_15-42-08_09m17s.mp4. No microphone or camera. The clip saves when stopped or the app quits.

## 0.9
- Resolution is independent of Shape. HD defaults to 1920×1080 at 16:9; UHD doubles each axis. 2.22:1 uses the exact 20:9 ratio (1920×864 HD). The initial crop is fitted in source pixels, not AppKit points. The menu displays the recording raster; the projector still fits its own display. A smaller source clamps the crop to available pixels.
- The upper-left control menu scrolls within the crop, with Preview, Framing, Shape, Resolution and Projector first. Advanced source and permission controls remain on the system menu bar. Amber fades outward; the bottom-left dotted grip previews translation of the outline without changing the live crop until release.
- Auto requires three consecutive one-second focus checks. After a minute idle, fit the active window if it fits the preset aspect; do not maximize it or substitute the full desktop. A rolling movement penalty makes small auto adjustments less likely. Manual corrections adjust bounded local weights, saved under the stable app identifier. No content, typing text, app names or coordinates are persisted.

## 0.10
- Two columns at normal widths; a narrow frame falls back to a scrollable single column. A softer selection highlight slides for binary switches and honors Reduce Motion.
- The red Record button, Pause/Resume and Stop, elapsed time excluding pauses, and measured file bytes (decimal GB, in tenths) are down beside the resize grip. The completed file is reported only after the writer finishes.
- Dotted move grips at both corners follow the outline during a drag. The amber resize arrow responds live and keeps the opposite corner anchored. The outer glow wraps the corners; the source-pixel readout appears on startup and for five seconds after resizing.
- AI zoom takes about 1.8 seconds; manual remains immediate or 0.36 seconds for step glides. An exact match between source and recording raster starts at half the width and height. External screen is shown only when an extended destination is available and does not start capture by itself.

## 0.13
- The lower-right grip resizes around the frame's center. When the frame meets a screen edge it keeps growing on the other side. On release the width snaps to a multiple of 48 source pixels; dragging to the limit gives Fit.
- Preview-pad and shortcut zoom ends on a multiple of 240 source pixels. Zooming out takes 0.65 s, and moves run at the display's refresh rate instead of 30 fps.
- Camera (in the controls) shows the largest picture the default camera offers, at the height of the frame and attached to its right edge. It is a view on this screen only and is not in the output or the recording.
- While recording, the border slowly pulses from yellow to darker amber. It is steady when paused or with Reduce Motion.
- The crop guide is always shown. The preview is small and starts hidden.
- An interrupted recording is recovered at the next launch; the last several seconds may be missing. The display stays awake while sharing.
