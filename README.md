# MangoFrame

A native, local macOS lecture framing and video recording prototype. Built with Swift, AppKit, Metal, ScreenCaptureKit and AVFoundation. It goes to the network only to load a PDF from an address you give it. Requires macOS 14+, Metal and Apple command line tools to rebuild. The packaged app is for Apple silicon.

## Install

For Macs with Apple silicon (M1 or newer) and macOS 14.4 or newer.

1. Download `MangoFrame.dmg` from the [latest release](https://github.com/ArekGoetz/MangoFrame/releases/latest), open it, and drag MangoFrame to Applications.
2. Open MangoFrame. macOS says it cannot check the app, because it is not notarized by Apple. Click Done.
3. In System Settings → Privacy & Security, scroll down and click Open Anyway. This is needed once.
4. Press the record button, or switch the external screen on, and allow Screen & System Audio Recording when asked. If the capture is refused although the switch is on, remove MangoFrame from that list, then add it again.

If macOS calls the app damaged, or there is no Open Anyway, run this once in Terminal: `xattr -dr com.apple.quarantine /Applications/MangoFrame.app`

To make a release: "Update MangoFrame.command" builds, checks and installs the app and puts the same app into `release/MangoFrame.dmg`, with the notes and a checksum beside it. On GitHub: Releases, Draft a new release, tag `v` and the version, and drop the disk image there.

## Present

1. Quit previous lecture-framing apps. Double-click MangoFrame.app. The amber frame appears; nothing is captured yet. Click ☰ at the frame's top left for the controls, or ✕ beside it to quit. More → Source chooses the screen. The external screen is off at every start, so connecting a projector shows nothing by itself.
2. Set 30 (default) or 60 fps first. Switch the external screen on to show the frame there. Everything on the selected display, including your notifications, is eligible, and while recording so is the sound of the Mac. The app excludes its own windows and its own sound, or refuses to start. Try on nonsensitive material first.
3. For caret tracking, enable Typing → Follow while Live and grant optional Accessibility access. In unsupported editors, use the pointer. The app uses caret position and insertion-index changes, not typed characters. It ignores secure fields. Navigation may occasionally resemble typing.
4. The round button in the lower right corner records, with or without an external screen. Shape and resolution are locked while recording. Frame rates are targets; on overload, frames can drop while timing follows the clock.
5. Control–Option–Command–B immediately blanks the output and recording; blanking does not stop capture or the recording clock. Switch back with the same keys. A restores Auto; Z toggles auto-zoom; P toggles preview; 0 resets wide; arrows and ± steer manually. More → Shortcuts lists other commands. Use More → 1:1 for one source pixel per projected pixel, not a full desktop.

## Guide and steering

The preview is 240 or 480 points wide, reduced for very small displays. Six keys span the bottom. A second group sits inside the lower edge of the live crop. The guide uses four narrow gradient strips with contrasting hairlines. Everything except the separate control strip is click-through.

Taps pan a third of available travel. The last step clips to the edge. Zoom has five stages in source pixels: 960, 1440, 1920, one step between, and the widest crop (Fit). The app starts at 1920. A source 2304 pixels wide or less has fewer stages above 1920; one narrower than 1920 starts at its full width. A 450 ms press released inside an arrow cuts to that edge. A long ± release eases directly to Fit or the closest stage. Dragging out cancels. Manual steering enters Hold until Auto is re-enabled.

Auto evaluates at most once per second, separate from gesture tracking, optional caret polling and display refresh. Rules nominate a legal pan/zoom target from 12 move classes. A small local linear classifier compares the proposed class against Hold; repeated contrary adjustments within four seconds weaken that move for similar cues. Only bounded weights are saved. More → Forget manual corrections resets them. No screenshots, document names, keystrokes or text are saved by this feedback mechanism. A coarse brightness grid is compared in memory only. A sustained typing burst can reach 3×; circles or a stationary point take priority over incidental transit. A dialog and its same-app owner are framed together if they fit; broad changes and idle time can restore context. Window matching is a geometry heuristic, not semantic recognition.

## Build and verify

Run ./build.sh, ./test.sh, and ./check-panel.sh (panel check requires macOS 14.4+). The tests run in isolated off-display windows through Launch Services without starting desktop capture. They cover geometry, navigation, timing, local controls, scale, synthetic adaptation and H.264 encode/decode. The build creates build/MangoFrame.app. Keep the separate older copies as rollback candidates.

Bundle ID local.arekgoetz.MangoFrame stays constant from this version. Defaults to ad hoc signing; set SIGN_IDENTITY to an installed Apple Development identity for subsequent builds. Keep the same identity, bundle ID and application location. macOS may ask again; a stable ID alone does not guarantee permission persistence. This local build is not notarized. No certificate, privacy grant or Git remote is configured by the build.

Project map: main.swift coordinates the display and frame loop, Dashboard.swift owns the control panel, Output.swift and LecturePad.swift the presenter controls, Sharing.swift/Input.swift the source and permissions, Framing.swift and Director.swift the crop and policy, Renderer.swift and ClipWriter.swift the output paths. Camera.swift the camera view. Verification, PanelCheck, FrameCheck, InterfaceCheck, SafetyCheck and MovieCheck are the tests. Assets are generated from icon.swift.in.

## 0.8
- On launch the desktop crop guide is visible and the small preview is hidden. Open **MangoFrame ▾** at the top of the guide; while the frame is hidden, for example when the output is blanked, the menu-bar item also offers Show controls.
- Drag the rounded lower-right grip along the actual crop diagonal to zoom between Fit and 3×. Near-horizontal or near-vertical drags pan on one axis. A drag locks to one mode until you release. Keyboard shortcuts remain available. A manual move switches to Hold, as before.
- HD 16:9 and Cinema 2.2:1 remain available. Match uses the aspect of a connected extended display; projection can be disabled independently. Recorded dimensions are fixed when a clip starts. Disconnecting the source stops capture rather than switching desktops.
- The record button records, pauses and goes on. While paused, Stop comes out of it. A pause leaves projection running and contributes no time or frames to the clip. Blank output, separately, records black while recording is active.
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

## 0.14
- The 3 or 6 Steps option is gone. + and − move through five zoom stages around a 1920-pixel-wide start: two down to 960 and two up to the full width. Widths count the pixels of the active macOS display mode, so a built-in display in a mode narrower than 1920 starts at full width and has three stages. Every move keeps the S-shaped acceleration and deceleration.
- Resizing by hand settles on exactly 1920 when released within 96 pixels of it, otherwise on a multiple of 48. On a narrower source it settles on the full width instead.
- The camera is always a vertical strip inside the frame's right edge. On this screen it is half transparent; the preview, projector output and recordings show it solid, in the same place. Blanking hides it there too.
- The camera runs at the largest picture it offers. The button at the bottom left of the strip mirrors it, on this screen and in the output alike. With more than one camera connected, a second button there and More → Camera choose between them. Both choices are remembered.
- The controls open as one panel with the MangoFrame bar. The two heading lines are gone.

## 0.15
- Quitting during a recording, running or paused, asks first and says where the video will be saved. Keep Recording is the default. The video keeps running while the question is open.
- Laser pen: the pen button in the bottom bar, or Control–Option–Command–L, turns on an amber pen with a thin dark outline. While it is on, the mouse or a tablet draws inside the frame instead of clicking; Esc or the button turns it off. Strokes appear in the output and in recordings. The line is 1/400 of the height of the window under it, at least 2 points.
- A stroke moves with the window it was drawn on, and hides while that window is closed, minimized or on another desktop. Scrolling inside the window does not move it. Strokes drawn on the desktop stay there. They fade 30 seconds after release; hover over one and click × to erase it early.
- On release, a stroke becomes a line, circle, rectangle, polygon or closed path only when that is clearly meant and no point moves by more than 4% of the drawing's size. Everything else stays freehand.
- The logo is a mango with a square root sign, 16:9, as vectors in logo/ and in Logo.swift. Its contours draw themselves once at launch. A small copy marks the lower right corner of recordings, but not the projector output.

## 0.16
- The logo is 4:3. The app icon has the dark tile and white corner marks of the earlier icon, with the logo inside.
- The menu button at the top left is three lines (☰). The move and resize corners are 25% smaller (36 points) and more transparent.
- Dragging or resizing the frame by hand now changes the preview, the projector and the recording while you drag. The picture follows your hand through a light average of its speed, so a jerky mouse still gives smooth video. On release it settles on the snapped size.
- Laser pen: an ember-orange line with a darker outline. Strokes fade 15 seconds after release. Hold still for a moment at the end of a stroke before letting go and it stays for a minute. Scribbling back and forth quickly (at least six passes) over strokes erases them along with the scribble; over nothing it stays as drawing. The × to erase a stroke is smaller and fainter, and appears only when the mouse comes back to a stroke. Strokes now glide with a moving window instead of stepping.
- Camera: 25% transparent on your screen, solid in the preview, projector and recording. Its buttons are now at the end of the frame's bottom bar, after the pen and recording buttons: mirror, four layouts, + / − for a 2× zoom into the middle of the picture, and the camera choice when more than one is connected. Layouts: the whole picture centred at full height (the default), a portrait strip at the right edge, a tilted 2.22:1 panel whose right side is the frame's full height, and the same panel at half size, centred on the right. All of them cut the camera picture symmetrically from its middle. Layout and zoom are remembered.
- Update MangoFrame quits a running MangoFrame without asking in Terminal; MangoFrame itself asks first if it is recording.

## 0.17
- The preview window is gone. Its six navigation pads (pan left, up, down, right, zoom out, zoom in; tap to step, hold to jump) are now in the frame's bottom bar, and their moves are a little slower (0.45 s, zoom out 0.8 s). Control–Option–Command–P no longer does anything.
- Dragging and resizing the frame by hand trail the hand a little more, for smoother video.
- The ☰ ✕ bar sits exactly at the frame's top edge and keeps its size; the controls fade in below it.
- Camera: uses the camera's widest picture, so a landscape camera gives its full wide view in the centred layout. 10% transparent on your screen. Its window is always below MangoFrame's other windows. Only the current position shows in the bar; pointing at it raises a column with the camera choice on top and the other positions below. R|L (default R) glues the side layouts to the right or the left edge, as a mirror image. + / − glides between 1× and 1.5×.
- Laser: the pen button turns amber while the pen is on. Five quick back-and-forth passes erase.
- The opening animation takes 2.4 s instead of 1.6 s.
- Update MangoFrame tells macOS to refresh the app's icon.

## 0.18
- Bottom bar: laser, pen, ● record, ■ stop, HD|UHD, time and size, move, camera position, R|L, camera zoom.
- Pen: azure, half the laser's width, and its writing stays. Point at the pen for ballpoint, fountain pen (width follows speed and direction) or chalk. The laser is 50% thicker and 25% transparent. Both turn themselves off after 45 s without writing; the tip of each button is coloured while it is on.
- Recording: ● shows 3, 2, 1 across the frame, then REC, and starts. While recording ● becomes ❚❚ (pause); paused it is ● again (resume). ■ stops and saves; it also cancels a countdown. Beside them: time in seconds, then minutes, and the file size in tenths of a GB. The frame breathes amber while recording. Files: Movies / MangoFrame / year / MM-dd_HH-mm-ss_00m00s.mp4.
- HD|UHD sits beside the record buttons, only when a screen has at least 2048 pixels across. No Resolution row and no Blank output button or menu item any more (⌃⌥⌘B still blanks).
- Move: one button; pointing at it raises the arrows and − + in a column. Columns now grow and shrink.
- Camera: solid on this screen by default; the column's top button makes it 25% see-through. Then the camera choice, mirror, and the other positions. The camera window is above other apps' windows and below MangoFrame's own.
- Hand resizing stops at the same width while dragging and after release; the last pixels of a hand move or resize settle briskly. + and − zooms start and end more gently.

## 0.19
- Record works before sharing: it starts sharing, then counts 3, 2, 1. After a recording, a folder button beside record shows where the movie is (Show in Finder, Copy path).
- UHD control always shows what is recorded: "UHD" with the U dim in HD, amber when chosen, red while recording. UHD can be chosen only when a monitor's macOS display mode is at least 3840 pixels across.
- Camera on/off button beside it. The move button is last, at the right end of the bar.
- Recording: the red dot is 25% bigger and pulses once a second for 30 s, then slowly; the frame pulses between two ambers for the first 30 s, then holds still.
- Tips appear over every frame button and handle after a short rest ("Click: …", "Drag: …").
- Laser and pen show a pen cursor. Strokes predict the next two samples and correct with each real one. Lines and figure sides within 6° of level or plumb are set straight; curly handwriting is left as written. Chalk is as thick as the laser.
- With the pen on, faint blue dashed writing lines every 32 points (28 on, 4 off, gaps centred on multiples of 32) fade in.
- Columns grow at half the speed and stand directly on the bar. Corner handles are 30% smaller with smaller triangles.
- Camera: drag the picture sideways to walk through the positions (small, slanted, portrait on one side; full; and on to the other side). The position button swaps between the last two positions.

## 0.20
- Bar: erase-all (lit only when there is writing; asks to confirm the first three times), laser, pen, record ring (filled only while recording), stop, folder, UHD (white; the recorded letters red while recording), time and size, camera position, R|L, zoom, move, camera. All buttons and corners 25% larger.
- Laser: point at it for three inks. Pen: click for its column — smoothing (none, small, bigger) on top, then chalk, fountain pen, ballpoint; point at a style for its three inks. The last used ink comes first. Columns join their base with square edges.
- Writing: light 1€ smoothing, Catmull-Rom interpolation, round joins and gently tapered ends. Fountain pen reacts more to speed. After a 10-second rest, the next pen stroke shrinks the previous group to half, toward the upper-left corner of its box.
- Writing lines: darker blue dashes with darker ends over a faint white line, so the gaps show on dark backgrounds.
- Camera: transparency makes only white 75% see-through on this screen; the camera button's column shows the native resolution and the camera choice; positions glide instead of jumping; columns stay closed while the picture is dragged. The capture keeps the camera's chosen full-resolution format.
- Tips without "Click"; corners say "Drag frame" and "Resize frame".

## 0.21
- Writing feels as in 0.19 again: no smoothing, no tapering; the smoothing option is gone. Every stroke is 25% thicker.
- The writing cursor is 25% smaller (18 points) and its nib shows the ink in use. The laser and pen buttons have nibs about three times larger, in the ink colour while on.
- One click on an active laser or pen turns it off (the pen's styles column closes with it).
- Camera: moves take 0.44 s, and the camera window no longer resizes while moving (it covers the frame and takes the mouse only over the picture), which removes the flashing. In a frame wider than the camera (cinema), the whole picture can sit at the left edge, centred or at the right edge, from the column or by dragging. Zoom is 1× or 1.25×; in cinema zooming widens the picture to fill the whole frame.
- Shrinking pen writing: after 5 s of rest the previous group shrinks to 62.5% (37.5% smaller, a quarter less than before).

## 0.22
- Writing stays in its window's place among the windows: a window in front hides it, and it reappears when that window moves away. Writing on the desktop or other windows stays behind the camera picture; writing on the camera picture shows over it, moves and scales with it, and has a faint glass sheen.
- Inks adapt to what is behind them, every half second: darker over light backgrounds, brighter over dark ones. Two inks per tool. Stroke edges are gray.
- The pen pointer: while the laser or pen is on, the bar's pen icon follows the mouse, its nib at the pointer and in the ink.
- 8 s after the last pen stroke the group shrinks to 62.5%, by itself, around its left edge a quarter of the way down.
- Writing lines are fully opaque. Camera moves take 0.55 s.
- Bar: L R (no bar), greyed out while the camera is centred; camera button amber while it shows, red while recording, white outline when off; UHD letters bold only while recording or when an external screen shows the frame, red while recording; the U greyed out without a 3840-pixel monitor. Tips without "frame" or "camera".
- The ☰ tab starts exactly at the frame's left edge, square there, in the controls' colour; the controls open flush below it. No status line at the bottom of the controls (errors only).

## 0.23
- Pen and laser icons, and the pen pointer, have gray trunks; the system pointer is hidden while the laser or pen is on and the mouse is over the screen.
- Any other MangoFrame control (camera, resize, drag, record…) turns the laser or pen off.
- Writing lines: dark amber, every 48 points, 44 on and 4 off, gaps centred on multiples of 48.
- Chalk is purple (second chalk: yellow). Inks nudged toward the usual choices: amber and red laser; blue and red ballpoint; blue and black fountain pen.
- Writing on the camera keeps its spot and size on the picture when the camera is moved, cropped or zoomed, and is cut to the picture.
- Faster drawing: windows are checked a few times a second and never while a stroke is drawn; the background lightness once a second, not while drawing.
- Camera moves are back to 0.44 s. UHD cannot be chosen without a 3840-pixel monitor.

## 0.24 (includes 0.23)
- Classroom mode (controls: Classroom On/Off). With an external screen showing the frame: after 7 s, large fading notes with small animations, 20 s each — phones on Do Not Disturb, vibrate only, screen down; interruptions and questions welcome. At a recording's countdown: your voice might be picked up by the microphones. At the first writing: write it by hand. Only on the external screen, never recorded.
- Eraser: with writing in more than one place (the camera, windows, the desktop) it offers the video, the last window, or all. Erased writing fades out in 0.8 s. Clicking again right after brings it back; the tip says what the next click does.
- Recording: pause in place of the red disc with stop right beside it; an auto-stop slider (1–99 min, marks 10/50/70/90, default 70, counted from the start, pauses included). Files go to Movies / MangoFrame, named month-day, weekday letter (M T W R F S U), time: 12-24R_14-05-33_00m03s.mp4.
- Shapes: slow starts and ends make a straight line a little more likely; lines within 4° of a clock direction (every 30°) snap to it by moving the end point. A loop begun slowly becomes a circle more readily; circles pass through the stroke's start and end and get a centre dot.
- UHD is available only when a monitor's effective macOS resolution (points) is at least 3840 wide.
- Camera options in two columns. Writing lines: 42 on, 6 off, starting with half a gap.

## 0.25
- Columns open on a click and close a moment after a click inside them (or at once on a click elsewhere in MangoFrame). Arrows and zoom in two columns: left/right, up/down, plus/minus.
- Writing on the camera sits on the picture itself, so it follows the slanted (trapezoid) view; it is hidden while the camera moves and comes back where it belongs.
- Holding the pen still at the end: from 3 s the likeliest figure with a wider tolerance (polygons are set level only then); from 5 s the obvious one: a straight segment, a level rectangle through the held point, or a circle through start and end.
- Slight smoothing; strokes start and end exactly at the pointer. All strokes 20% wider. Fading laser lines disappear from their start, like a tail.
- Shrinking after 4 s (options: 2, 4, 8 s or never); each window, the camera and the desktop shrink their own writing; a stroke crossing places is split into parts.
- Camera transparency: the button shows Off, green, blue, white and black; green is the default. Green and blue use a narrow bell around the key colour (nearby shades are a little less see-through), and edges lose the backdrop's tint so a person's outline does not look green.
- UHD is offered when a screen is at least 3456 wide (90% of UHD; a MacBook Pro at its full resolution), in points or pixels, and the bar checks again when the resolution changes. Quick rectangles keep their slant; only a hold sets them level.
- Recordings: HEVC at a higher rate for crisp text; sound from the chosen microphone while the camera is on (USB first, then the camera's, asking when there is a choice); saved in "videos" beside MangoFrame.app as 12_24R_14_05_47m.mp4. At start, videos older than a week and over 100 MB can be moved to the Trash.
- On the external screen the opening animation plays first. The watermark is the line drawing, semi-transparent: the first 30 s, then about every 5 minutes for 5 s.

## 0.26
- Trackpad feel (experimental): while the laser or a pen is on, the pen moves by the hand's own movement at one constant rate, without macOS's acceleration. Light 75%, Medium 55% (the default) or Strong 38% of the usual travel, or Off: the hand button on top of the pen's column, or More… → Trackpad while writing. No system setting changes; the usual feel returns when writing is off or the pointer leaves the frame. The usual travel is learned during the first moments of use; choosing Off forgets it. Drawing tablets are not affected.
- Writing on the camera stays visible and moves with the picture; it is drawn sharply again when the camera lands. Camera moves take 0.58 s.
- Pen inks are dark over light backgrounds and bright over dark ones, also before sharing starts: while a pen is on, a small picture of the screen is then taken every 2 s to see how light it is (kept in memory only, and only with Screen Recording already allowed). The laser and writing on the camera keep one colour. Laser colours are more intense (12% transparent instead of 25%).
- Controls grow with the screen's width: the same size up to 1920 points, 50% larger at 3840. Both bars are level with the frame's edges.
- Columns stay above their button when the bar changes width.

## 0.27
- Trackpad: the strong feel (38% travel, no acceleration) is the only one, and only while a stroke is being written. The moment the pen is lifted, the pointer feels as set in System Settings. The trackpad options are gone.
- Record: without the Screen Recording permission its tip reads "Allow screen recording for MangoFrame in System Settings", and a click opens that page instead of starting. The frame no longer disappears while sharing starts.
- Camera: no flash when it is switched off and on. It fades out, and fades in once its picture is steady (the first 0.3 s is left out, in the output too).
- Bar: UHD, record or pause, stop and the camera button side by side at the right end. Stop keeps its place and is dim when nothing is recording. The position button's tip is "Position".
- The laser is 30% transparent (was 12%).
- The separate OBS window is gone from the menus.

## 0.28
- Writing: 45% travel (was 38%), no acceleration. After the pen is lifted, the usual feel comes back little by little over 3 s. Writing shrinks 2.5 s after the last stroke (was 4 s).
- Objects: pen strokes that are close in place and time form one object (after Peterson et al., AAAI 2010; a pairwise test when the pen is lifted, nothing while drawing). Point at one: × erases it, the arrows drag it, C makes a copy to drag. A line that merely crosses an old drawing minutes later stays separate.
- Circles are fitted to the drawn line (least squares) and meet its start and end; when the ends do not match, the circle passes half way between them instead of landing elsewhere.
- Writing on the camera picture gets thinner and thicker with the picture when the frame is resized.
- Camera and microphone are separate buttons with separate permissions, each crossed out in red while it gives no signal. During a recording with sound the microphone button mutes. Sound no longer needs the camera.
- Recording counts 5, 4, 3, 2, 1 and says when the camera or microphone is off. ■ shows only while there is something to stop. Two limits on the auto-stop slider: upper triangle, time since the start; lower triangle, length of the video.
- Files: 12_23_14_05_47W.mp4, the weekday letter last. Beside each video, NAME.scenes.json lists long pauses in the sound, abrupt screen changes, and the likely cuts and removable stretches that follow from them.
- Controls → Last video plays recordings inside the frame, on this screen only, with simple controls.
- Transparency is off at each start; when on, it also applies to the external screen and to recordings. Light gray is a new key colour. Nearness is measured in all three dimensions of colour with a slightly wider bell, and for gray, white and black the backdrop's share is taken out of edge pixels (hair).
- Tips: at most three words on a line, a little more transparent, on a diagonal from the button. Holding an arrow or zoom button works again. Left-right arrows over the camera picture. Bigger ink tips in the laser and pen icons. The watermark is pale amber and nearly white.

## 0.29
- Bar: near black and less see-through, the same shade as the columns above it. Arrows and zoom are at its far left. Columns stay open 4 s after each click, so a choice can be undone. Tips sit right beside the button, on a diagonal.
- Inks follow the background again. The small picture of the screen used for this is now read in any pixel format, once a second, for the laser too: the laser keeps its hue and changes only in intensity. Without the Screen Recording permission the pen's tip says so, and the inks stay in between.
- Ballpoint: blue, red, bright cyan, purple and creamy white. Chalk: creamy white (a touch grayer on white, so it still shows) and violet.
- After the pen is lifted it feels like writing for 3 s more; then the usual pointer feel comes back over 5 s.
- Writing shrinks to 67.5% (was 62.5%). What is added to an object that is already small keeps its size.
- An object's ×, drag and C handles stay with it when it moves, shrinks or is carried by a window or the camera.
- No second pen at the corners: only the filled half of a corner handle counts as the handle, and the hidden system pointer is empty.
- Writing on the camera, while the frame or the camera moves, is one image that moves with the picture in the same step. It is drawn sharply again only after a quarter second of rest, a few strokes at a time. Other writing is no longer redrawn when the camera covers it, and the camera on this screen is drawn only when it has a new picture; both held up the pen.
- Camera moves take 0.725 s. In cinema, dragging through the middle fills the frame, so there are no bars at the sides. Mirror is on the left and transparency on the right, beside its colours; A makes every colour half see-through.
- Scene files also list when the camera picture was moved, and where to. The video player marks screen changes and long pauses on its bar, and its skip buttons go to the next or previous one, however far; without a scene file they skip 10 s.

## 0.30
- Writing: the pen moves at half the pointer's speed with a third of its acceleration. 2.5 s after it is lifted the system's own feel is back, at once.
- Writing shrinks to half (was 67.5%), toward the upper-left corner of the rectangle around it.
- Retina, beside UHD, captures every pixel macOS draws (4096 across on a 2048-point Retina screen), so text stays sharp when zoomed and in UHD. On by default; it can be changed while sharing. UHD is offered on every screen and is off at each start. Both are locked while recording. The tip on UHD is only the size.
- One bar shows the recording and its limits: the red part is the video so far, with time and size written on it, growing toward the lower triangle. A thin amber line shows the time since the start after a pause. It takes 140 points instead of 272.
- The camera starts in the middle. In the position column the pictures "in the middle" and "at the edge" no longer look the same.
- Screen recording: a short guide opens beside System Settings, with MangoFrame's icon to drag into the list and a Reopen button. It shows once at the start when the permission is missing, and whenever it is needed.
- The update script signs every build with MangoFrame's own key, made once on this Mac in ~/Library/Application Support/MangoFrame/signing, unless there is an Apple Development certificate. macOS then keeps the permissions between updates. When the signature changes, the script clears the old entry so macOS asks afresh.

## 0.31
- Sound: every recording has a sound track, and the microphone comes on by itself with the countdown unless it was switched off by hand. It can be switched on, off or changed while recording. A microphone that gives only silence is replaced by the next one after 2 seconds; the pretend microphones of Zoom, Teams and the like come last. No buffer is dropped any more, and holes are filled with silence, so voice and picture stay together. The microphone button brightens with the voice. The countdown says when the microphone is silent or off. A video without sound is reported after it is saved, and its scene file names the microphone and its loudest moment.
- The pen pointer is part of the projection and of the recording, with its point on the ink.
- Every pixel of the screen is always captured; the Retina button is gone.
- Shapes: 16:9, 20:9 (the cinema shape, until now called 2.22:1) and 9:20, portrait, 864 × 1920 in HD. In a narrow frame the bottom bar keeps its size and reaches out past the left edge. The shape is remembered.
- A camera narrower than the frame (16:9 in 20:9) starts filling it. "−" shows the whole picture.
- Tips appear straight above or below their button, and beside a column only when one is open.
- Pen: writing takes 0.42 of the pointer's travel with at most 8% acceleration, measured from the device itself; the change back to the system's feel is gradual, so nothing jumps.

## 0.32
- Small files: with More, Advanced, "Compress recordings" (off at first) the ffmpeg inside the app (x265, HEVC, constant quality 22) makes a file of about a tenth of the size after each recording, in the same resolution and frame rate and with the same sound; checked, it takes the recording's name, and the large file goes to the Trash. The folder button's menu makes a single copy, NAME_small.mp4, beside the recording. It waits while a recording runs, and continues after the next launch if it was cut short.
- Auto stop has one limit: minutes of video. The limit counted from the start is gone.
- Pen and laser: while either is on, the pointer has half the speed and half the acceleration set in System Settings, all the time. Turned off, the system pointer is back at once. No timer any more.
- Writing shrinks toward the middle of the left edge of the rectangle around it.
- The camera's place and size change in one motion, so from an edge to filling the frame no gap opens.

## 0.33
- The pen and the laser move evenly. The display itself asks for the pen's place before each picture, up to 120 a second, and the pen glides on the curve between the reports of the trackpad instead of stepping from one to the next. It can stand between whole points, so slow writing no longer trembles. What is being written ends exactly at the nib.
- While the pen or the laser is on, the pointer has half the speed and a quarter of the acceleration set in System Settings. Up to the speed of writing (700 points a second) there is no acceleration at all, as in the Strong feel of 0.26: every letter is written at one constant rate.

## 0.34
- Pen and laser: the pen takes half of each movement macOS gives the pointer, at that moment, so there is nothing to learn or to get wrong. Faster than 700 points a second, a quarter of the acceleration. The hidden pointer runs ahead and is put back to the pen now and then instead of after every event. `build/pen-feel.txt` notes for each use how far the pointer and the pen went.
- The bottom bar has two rows and four groups: the frame, writing, the camera's place, and recording. Below are the buttons that open something, above them those that act at once.
- While recording, a thin red line climbs the frame's right edge; at the top the longest video is reached. The time and size are in the stop button's tip. The longest video is chosen under ☰, More…, and kept.
- What is switched on is amber with some green in it.
- Behind the microphone an upright bar rises and falls with the voice.
- Camera in a portrait frame: full, the lower half over the full width, or a lower corner at half size, nothing slanted. Dragging goes down, up, sideways and diagonally, from full straight to a corner.
- The small copy has no edit list, as YouTube asks.

## 0.35
- The pen and the laser are the system pointer itself, so they can always leave the frame and reach every button. Before, the hidden pointer ran ahead and was pulled back to the pen at the frame's edge and at the bars, and the pen could be caught there.
- Only while a line is being drawn is the acceleration taken out: the speed is that of macOS at a writing pace, also in a fast sweep. When the button comes up the pointer is put at the line's end, once. ☰, More…, "Pen acceleration while drawing" gives macOS's acceleration back.
- Keys: ⌃⌥P pen, ⌃⌥L laser, ⌃⌥M mouse. While a tool is on, P, L, M alone, and Esc for the mouse. While somebody types in another app the letters go there.
- Outside the frame the pointer is an ordinary arrow also while a tool is on.

## 0.36
- Shape 9:16 beside 9:20; both are written as fractions in the controls and behave alike.
- Upright frames are sized by their height: multiples of 120 pixels, starting at 1080 where the screen is high enough.
- Camera in an upright frame: also the upper half and the two upper corners. A corner dragged up or down goes to the other corner on its side; dragged toward the middle it becomes the whole frame.
- Between two places the camera picture keeps its proportions and is only cut differently.
- Controls, "Camera edges": the picture stands 2 pixels off the frame, with round corners and a fine line. A picture that shares three or four edges with the frame stays flush.
- The bars and corner handles stand 2 points off the amber line.
- Pen and laser are in the upper row. Dragging the arrows button moves the frame.
- Laser strokes have no × any more, and fade while they disappear from their start.
- Camera pictures are shown as they come. `build/camera-pace.txt` notes how evenly they come and appear.

## 0.37
- Keys: P pen, L laser, M mouse, without command keys. The letter of the tool in use changes to its other color. With the mouse, P and L are MangoFrame's while the pointer is in the frame and nobody types; after typing or a click in another app they come back once the mouse moves.
- Two inks per tool, none twice: laser gold and crimson, ballpoint blue and green, fountain pen violet and turquoise, chalk cream and rose.
- Gold laser lines vanish within 3 seconds, in the order and rhythm in which they were drawn. Crimson ones fade as a whole within 30.
- The frame moves and zooms as through a thick liquid.
- Camera in an upright frame: also the whole picture, not cut, at the bottom or the top; one step beyond the halves.
- Over the corner handles the pointer turns into move or resize arrows.
- Menus, handles and the camera picture stand 4 pixels off the frame's line.
- The update window closes by itself when everything went well.

## 0.38
- Arrows and zoom move the frame as softly as dragging it does; a held arrow glides to the edge.
- While a corner, the arrows button or the camera picture is dragged, the pointer keeps its shape wherever it is.
- The projector and the movie show an ordinary arrow or the pen, never the pointers for moving and resizing. The capture leaves the system's pointer out, and MangoFrame draws the arrow into the output.
- A quiet × in the camera picture's upper right corner, while the mouse is over the picture, switches the camera off.
- The camera picture stands 8 pixels off the frame, twice as far as the menus.
- Camera corners in an upright frame are 9:16 and as high as 9/16 of the frame's width.

## 0.39
- The microphone itself gets brighter with the voice, dim in silence and nearly white when loud, with light around it; the bar behind it stays.
- A figure appears while the button is still held, after the pen has rested 0.7 s at the end of the stroke. The longer the rest, the more readily, up to twice the tolerance after 3 s; lines turn onto a clock direction from 4° away, 8° after 3 s, 12° after 5 s. From 5 s it is the simplest figure. Moving on goes back to the drawn line.
- The × on the camera picture has a rounded square behind it.
- A new shape of the frame lands in the middle of the screen.
- Writing that lies under the camera picture, or under a window in front, shows no ×, drag or copy handles there.
- While recording, Space asks "Pause recording?" and Return does it; the same again goes on. The question is only on this screen and goes away after 4 s, with Esc, or with Space again. Space is MangoFrame's only during a recording and while nobody types.
- Laser: bright yellow, half as wide again and 40% transparent, vanishes within 3 s; bright cyan fades as a whole within 30 s. The fountain pen has violet and bordeaux, so no ink is there twice.

## 0.40
- The bottom bar has two groups. Lower row: arrows, eraser; folder, camera place, camera, UHD and, in the corner, REC. Upper row: pen, laser; camera side and zoom, stop, microphone.
- REC is larger and says so: a ring before, a full disc during a recording, and two bars in a slowly breathing red ring while paused. Its tip names the keys, Space and then Return.
- While recording a red bar two points high grows along the frame's lower edge, from the left corner to the right one, which it reaches at the longest video (70 minutes, chosen under More). What is left flashes green, and stands still while paused. The frame itself no longer pulses, and the red line at the right edge is gone.
- The microphone's colour follows the voice: dim in silence, green at a speaking voice, orange and red when very loud. A thin frame around it is red while the voice is recorded and white while the microphone only listens; without a signal there is none.
- Controls, "Sound timing": moves the sound of new recordings up to 200 ms later or earlier than the picture, in steps of 10.
- A group of strokes has a fourth handle, resize, between drag and copy. The corner farthest from the hand stays; lines keep their width.
- Moves of the camera picture take 0.85 s, are drawn by the display's own clock, up to 120 pictures a second, and keep their speed when a new move begins on the way. In the movie each picture shows the place for exactly its own time.

## 0.54

- **Line width follows the frame.** Chalk, pens and the laser are as wide against the frame as they were when written, whatever size the frame gets later, and new lines in a small frame are as much thinner. In a recording they are always the same.
- **Advanced…** (More, just above Quit) opens a panel with 53 sliders and 19 colours: pens, figures, laser, chalkboards, movement, icons and menus, recording and editing. Everything works at once and is kept; an arrow beside what was changed brings its usual value back, *Everything as usual* all of them. *Compress recordings* is there too. The panel stays above the frame, so one can write and tune by turns.
- **Board number**: a faint outline of the number of the board one sees. The mouse on it, with nothing being drawn, turns it into the nine small numbers and the button for all boards.
- **☰ panel**: More… and Quit are the last two.
- **Icon bar**: the icons keep a margin to every edge; at rest it is at 48% instead of 32%. The menus are at 82% instead of 70%.
- The **arrows** over the edge of a picture are a quarter smaller.
- **Disk image**: every update also makes `release/MangoFrame.dmg`.

## 0.53

- **Chalkboard**: what is begun on a board never shows beside it; a line that runs off ends at the board's metal frame. Nine boards in three columns. ⌥V pastes a picture from the clipboard (⌃⇧⌘4 takes a screenshot there): it can be moved, resized, copied and removed like a group of lines, and written over.
- **Line width** is the same everywhere: on a board, page or camera picture of any size, on any window. Only in the view of all boards, and on the small page in the PDF's corner, writing is thinner.
- **Curtain**: its grip no longer shows on the board or the camera picture.
- **Sound**: chalk is quieter, and rises and gets denser with speed; the eraser rustles softly.
- **No conversion after a recording.** More, Advanced, *Compress recordings* (off at first) makes a file of about a tenth of the size, checks it, gives it the recording's name and moves the large file to the Trash.
- **Editor**: *Auto cut* shortens every silence of more than 10 seconds in which nothing changes and nobody writes to 2 seconds; *Bring back* returns them all.
- **Quit** is the last choice in the ☰ panel and under More.

## 0.52

- **All six boards**: stepping back no longer stands still. Finished chalk lines are drawn on other threads, those of the boards out of sight ahead of time.
- **Writing**: every place the trackpad, mouse or pen reports is used, also when they lie close together. Where the hand is fast the line goes through the places themselves instead of cutting the bends. `build/pen-feel.txt` notes how many places a second came.
- **Editor**: signs on all buttons. After a cut a label says for some seconds how much is gone and how long the video is now. *Bring back* stays on for the last cut until the next one, and says how much it brings back. The new file has its new length in its name: `NAME_edited_3m04s.mp4`.
- **YouTube…** makes the frame as small as it can be; the green light brings its size back.
- **Top left**: the three lights show for 30 seconds, then slide into ☰ and come out while the mouse is there. The menu has the icon bar's background, and begins with *Open: Video | PDF* and *More…* below it.
- **−** sends the frame into the Dock as macOS does with any window; a click there brings it back.
- **Icon bar**: thin light lines between the groups; two columns beside an upright frame.
- The × is the same size everywhere and stands farther from the corners.

## 0.51
- **Cutting a recording**: after a recording MangoFrame offers to watch it. In the player the scissors open the cutting desk: long silences, stretches where nothing moves and bursts of quick changes are proposed one by one, each played with 5 seconds before and after, to keep or to cut. Any other piece is marked by dragging over the close view, or with "From here" and "To here". What is cut is left out while playing. "Save as…" writes a new video (NAME_edited.mp4); the recording is never changed. "YouTube…" opens YouTube's upload page in the browser and selects the file in Finder, to be dragged there.
- **Chalkboard** is the new name of the greenboard. Its numbers lie on it and under the camera picture. Beside them a button shows all six boards at once, with what is on them; a click goes to one.
- **Lasso** on the ledge, beside the rose chalk: draw around some writing and it is one group, to be moved, resized, copied or erased.
- **Eraser**: the whole board is wiped only when it is held down for a second. A click brings back what was wiped.
- **Icon bar** in two rows, in groups, closer to the edge. The one row of before: More, Icon bar in one row. PDF has left the bar; Open PDF and Open video are the first two buttons of the pull-down panel.
- **Quit, minimize and largest size** as three lights beside the menu's button, as on a Mac's window. The icon in the menu bar brings a minimized frame back.
- **Panels** are lighter and a little more see-through.
- **Glass**: it opens more slowly, out of its button, and stops close to it.
- **Pointer**: one place decides what it looks like, so it no longer flickers where two things meet.
- **PDF**: at least 1% of the page stays as a margin, as far as the page goes.

## 0.50
- **The PDF beside the camera**: while the camera picture has three edges in common with the frame (portrait, slanted, the halves of an upright frame, whole at an edge), the PDF fills exactly the rest, on either side, and moves there together with it. With a small camera picture, or none, it is back in its own place. Dragged towards the camera it takes the whole frame and the camera is small; dragged further the two change sides.
- **Pages** are laid out for the shape the pane has at the moment; when another arrangement suits it better they glide into it. In a high pane two lying pages are as large as each other, one above the other.
- **The camera picture** can also be taken in its middle: it then goes only where it stays as large as it is.
- **Arrows**: one with two points where a picture can go back and forth. None where nothing would move, over a button or number, or after a tool has been taken.
- **Chalk and pens** write thinner on a small board or page, so that the line is an ordinary one once that is large. The white chalk on the ledge is shorter and lies further right, clear of the middle of the board's lower edge.
- **Shrinking** of writing is off at first (More, Shrink writing after), and goes to 70% instead of 60%.
- **Glass**: 60 pictures of the screen a second while it moves, else as many as always. The writing lines are grayer. A pen is held 0.65 s for its other colour.

## 0.49
- **Clearer handwriting** (Tidy.swift; More, Clearer handwriting): when the pen is lifted, a stroke's jitter is smoothed out and, if it looks like one of about forty letters, digits and signs, it is drawn some of the way towards it, bent first to the size, slant and width it was written in. What the hand writes again and again counts more than the known shape. Unlike everything known, or like two things, it is only smoothed. It takes about a tenth of a millisecond; nothing leaves the Mac.
- **PDF**: a page dragged onto the large one first lies beside it, both about half as large, the one last in the hand in front; dragged once more, or clicked, it stays alone. The next page peeps out of the upper right corner when the mouse comes near (Peel.swift). Going back, the page that leaves by the upper right shrinks to the size of the small one. In cinema the small page is 20% larger. The row of small pages is a little shorter than the frame, its pages have numbers, the ones shown a frame, and at its ends arrows with the number of pages beyond.
- **Moving pictures**: the arrow stays on the edge by which a picture is held, during the move and until it has arrived. No hand any more.
- **Boards**: green or black slate; writing shrinks there too; the numbers hang lower. The chalk line is softer, less see-through and never quite equally wide; the stick in the hand is slimmer towards the eye; its sound goes on under the bars.
- **Glass**: drawn in one still window with its shade, so it moves smoothly; 60 pictures a second while it is on; a broader shade; it goes by itself after 30 s without use.
- **Menus**: a click leaves them open and moves the marks (StayMenu.swift). The panel has Open PDF and Open video, with the last recorded ones. "Fit" is gone. Preferable directions: 3 to 10, 12, 15, 16, 20.
- **Button bar**: after a minute it becomes see-through instead of going away; it lies at the lower edge again, above the ledge only where it would cover it. The camera's place and the arrows have changed places.

## 0.48
- **Six greenboards**: 1 to 3 on the left from below, 4 to 6 on the right. A board that is not down hangs at home; only the lowest one gives its place away.
- **The board's chalk is for the board.** A pen taken from the ledge, or that has last written on a board, turns into a hand over the camera picture and moves it. A pen chosen in the menu writes on the picture.
- **Moving pictures**: each edge moves a picture only its own way, two opposite corners diagonally, and the edge or corner across from it does the same. Corners have an arc wherever the picture really goes diagonally. The edges are a little broader, the arrows at the pointer 60% as large and more transparent.
- **Directions**: how likely a preferred direction was meant is weighed. The more a stroke slows down towards its end, the less it is turned.
- The yellow laser is half as wide again as it was.
- **Chalk** is a little see-through, thicker in places and thinner in others, with a breath of dust around it. In the hand the stick stands out from the board: shorter, wider towards the eye, with its round end in sight, and its shade leaves it.

## 0.47
- **The greenboard's ledge** is only in the middle, as long as 9:20 of the board's height, and takes no room from the board: beside it the board goes down to the thin frame. Its ends rise out of the frame in a slanting curve.
- Of the four numbers only the one of the board in sight shows, a little lower; the others come when the mouse is near.
- **The strip with the buttons** (Strip.swift) fades out after a minute without the mouse. The narrow edge of the frame where it was brings it back: for a moment if it is only looked at, for a minute if it is used.
- The arrows at the pointer are smaller and a little transparent, come and go slowly, once around, and leave a hand.
- The four handles of a written object stand two and two.
- **Arrows**: a pen that goes on resting on a segment it has made puts a small head at the end where it rests.
- **Directions** (More → Directions, 3 to 20, each with a picture): straight lines easily take the directions of the roots of unity, and always level and plumb. Between them any direction is possible.
- **Turning pages** of a PDF is all movement: the next page comes in from the upper right corner, growing, while the one before shrinks into the lower left corner and its predecessor leaves there; back the other way round. Every page has a thin gray edge.
- Where two things to take hold of meet, a narrow seam between them does nothing.

## 0.46
- The numbers of the four greenboards lie in two rows, as the boards hang in the room, and pass each other when the boards do. Going to the other pair is a walk along the wall: the ledge, the chalk and the eraser go by too.
- The chalk is shorter. Its sound is made of many tiny knocks that follow from the speed, much quieter than before; a quick line now and then squeaks for a moment, every time a little differently. The tap is as it was.
- Over an edge the pointer is one broad arrow that slowly turns into the next way the picture can go; while it is dragged only the arrow of its way shows. No arrows in the middle of the picture.
- In a lying frame two upright pages of a PDF are as large as each other, like an open book.

## 0.45
- **Four greenboards** (Wall.swift): two pairs side by side, each pair on one track. Four small numbers in the middle of the board's upper edge, only on this screen, ask for one: it comes down in front while the other of its pair goes up; to the other pair the view goes sideways. Each keeps its own writing.
- **Chalk and eraser in the hand** (Shelf.swift, `stick` in BoardPicture.swift): the pointer is the stick of chalk, slanted, lagging behind the hand a little; it is lifted from the ledge and flies back. The eraser moves with every picture of the display and cuts the writing in its own time; let go, it stays for 0.8 s and glides back. **Chalk sounds** on the board (ChalkVoice.swift computes it, ChalkSound.swift plays it; More → Chalk sound).
- In a 16:9 frame a drag up takes the 20:9 board from the lower to the upper edge, two steps up cover the frame.
- The camera picture, the board and the PDF are moved by their edges only, as broad as the button bar. While the mouse is there, arrows show every way they can go, joined in one sign.
- **Magnifying glass**: the screen's Retina pixels are enlarged along their edges (`crisp` in the renderer, after AMD's EASU), PDF pages are drawn twice as fine while it is open. It goes when a tool is taken. Starting and ending the capture no longer hides the frame for a moment.
- The miniatures are larger, grow more, and follow the mouse smoothly.
- The button bar of a lying frame stands above the greenboard's ledge. The eraser button looks like the board's eraser.
- Quitting asks first, and while a recording runs offers to save it. Not when the Mac shuts down or an update replaces the app.
- More → Shortcuts lists only what works at that moment. While the frame is on the projector, the pointer does not go to the projector's screen.

## 0.44
- **Pages of a PDF beside each other** (Deck.swift lays them out and moves them, Tilt.swift is the plane they lie in): the first page is alone; from the second on, the one before it lies small in the lower left corner, in the free room beside the page where there is some, otherwise over its emptiest part. In cinema a 16:9 page stands at the right. Where a page before the last is pinned and there is room, a third one stands above the small one. Every page keeps its proportions; of the margins all pages have, a third is left.
- The small page can be dragged to the middle: it grows on the way and the large one goes to the upper right corner until the next page is turned. A click does the same. Under the mouse it has a pin, with which it stays while one goes on, and a ×. The two buttons at the right of the strip change the width and bring the second page back.
- The paper's colour is see-through on a small page as long as nothing lies under it. Writing belongs to its page and gets as small as it.
- **Miniatures** (Thumbs.swift): all pages in a row under the frame, or inside it at its lower edge when there is no room, and down the left side of an upright frame. They grow under the mouse. A click shows a page, dragging one into the frame too, dragging it to the lower left corner pins it there. A thin bar shows where one is. They are windows of MangoFrame, so neither the recording nor the audience gets them.
- The wheel, Page Up, Page Down and a presentation remote turn the pages.
- **The greenboard is 20:9** in every frame, with a thin aluminium frame. It opens whole at the lower edge of the frame, one drag up makes it fill the frame, one more puts it at the top. Its enamel, frame and ledge have one scale in every size and shape (`boardMain` in the renderer).
- Two sticks of chalk and an eraser lie on the ledge (Shelf.swift). A click takes the chalk, another puts it back. The eraser wipes where it is dragged; a click on it wipes the board, the next one brings it back.
- Holding a tool down for half a second without moving changes it to its other colour, also over writing.
- The bar of an upright frame is as narrow as the row is high.

## 0.43
- The greenboard and the PDF are both panes (Pane.swift): the same places, drags, bars and × as the camera picture. In frames wider than 16:9 they also have the 16:9 places at the edges. The pages are no longer a window of their own: MangoFrame draws them itself (Reader.swift, `pagesMain` in the renderer), as sharp as anybody sees them, so they stay in the frame, move and tilt with it. The strip hangs in the middle of the pane's upper edge.
- Order from below: screen, PDF, curtain, greenboard, camera picture. The windows' real order is checked again a few times a second, because a click could lift one.
- Two pictures never take the same place. The one that was larger gets the smallest place above the other's; of two whole ones the smaller gets the next place below. Something that opens over another sends it to the side, and back when it closes.
- With a pen in hand the bars light up as it comes near, the pen becomes a hand, and the picture can be dragged.
- The board is darker, with wiped enamel and an aluminium ledge (BoardPicture.swift, worked out point by point). It can be half see-through (button above the board's button). It and its writing come and go softly together. Chalk catches on a grain that is fixed to the board.
- The curtain has the background's colour, moves like the frame, and has a weight for every natural height: the height of the gap and the share of plain background in it. A quick hand is drawn to them, a slow one leaves the edge anywhere. ⌥↑ and ⌥↓ move it while it hangs.
- **Magnifying glass** (Lens.swift): a rectangle that shows its middle up to twice as large, drawn anew at that size, here and for the audience. It is off its middle only near the frame's edges. The wheel changes it from 1.2 to 2. It needs the capture and starts it by itself. One can write in it.
- Writing shrinks after 2 seconds instead of 2.5, to 60% instead of 50%. The eraser is a sponge.

## 0.42
- The bar is one row. Beside an upright frame it is a column at the right edge, with the record button at its lower end; its columns open to the left.
- Three new buttons. **Curtain** covers the lower part of the frame: see-through here, solid for the audience, with the camera picture in front of it. Drag its edge or its grip; it is drawn to at most five natural heights: gaps between paragraphs, then between lines, and edges of pictures and boxes (Stops.swift). A click on the grip goes to the next one. **Greenboard** lies under the camera picture, has the same places and drags, and keeps what is written on it, also while it is switched off. **PDF** opens a dropped file, a chosen one or a pasted address; an address is the only thing MangoFrame ever loads from the network. The pages are the one MangoFrame window that is captured; writing sticks to its page while it scrolls or grows. The strip with the page buttons shows at the pages' upper edge, only here.
- Thin gray bars inside the camera picture and the greenboard show where a drag can take them, with an arc for a diagonal.
- Movies: while something moves, 60 pictures a second are written, also at 30 fps. The app no longer waits for the graphics chip on its main thread, which had held up the camera picture on this screen while recording. build/camera-pace.txt also notes the slowest steps.
- The yellow laser stays whole for 3 seconds and then vanishes within 3. A quick tap away from any writing changes to the tool's other ink; beside writing it is a dot.
- A smaller record button with one short tip; the system's own tips are off. The sound slider's knob keeps its colour while held.

## 0.41
- The record button is two white circles; the inner one turns red while recording, and two red bars stand there while paused. A click records, pauses and goes on. Stop comes out above it only while paused, and its tip says how much has been recorded.
- Option and P pauses and goes on (instead of Space and Return). Option with an arrow moves the frame, with + or − resizes it; held, all the way. Only while nobody types; for moving and resizing the pointer has to be in the frame.
- What the Mac plays goes into the recording directly, not through the air, and is mixed with the microphone. An echo canceller (Echo.swift) takes the loudspeakers out of the microphone: a long adaptive filter, then a gentle lowering of what is left. While somebody speaks the media steps back by about 4 dB. MangoFrame's own sound is left out. A switch under More turns it off. The movie's sound runs about 1.4 s behind while recording and is complete at the end.
- No Start sharing: the external screen's switch does it, off at each start and after the projector is unplugged. A recording starts and ends the capture by itself. The controls have no Record, Camera edges or Display aspect either.
- The microphone is white, red while recorded, with no frame; only the bar behind it has the voice's colour.
- Two more camera places in a wide frame, the lower corners: the small slanted picture moved down. Drag it down or up.
- The camera picture's distance to the edges is 12 pixels in an output 1920 long, and in proportion otherwise.
- Pen and laser stay on after the frame is moved or resized with the mouse. While dragging, the pointer stays on the frame's screen. Over MangoFrame's menus no pointer shows in the output or the movie.
