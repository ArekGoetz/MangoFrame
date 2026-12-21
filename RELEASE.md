# MangoFrame 0.12

- Changing shape preserves the crop center and relative zoom, except where screen bounds require a clamp. HD and UHD change the output raster only.
- The live output retains its old crop during manual movement or resizing. On resize release, width snaps to the nearest valid multiple of 16 source pixels, with a short guide-only animation.
- AI pointer framing waits for a sustained target over a real window and uses the shortest bounded pan into the crop's central two-thirds, without pointer-driven zoom. Empty space does not trigger a pan.
- Corner grips light up on approach. The resize arrow grows without changing its drag anchor.
- A compact External Screen switch sits at the bottom of the menu, defaults to On, and is dimmed without an eligible extended display. Display changes are event-driven.

Build: run ./build.sh on macOS 14 or newer with Xcode command-line tools. For a personal install, use the same Apple Development identity, bundle ID, and install path as the previous release. An ad hoc build should not be used to replace an already-approved personal install. No notarization or public distribution is implied.

Checks: ./test.sh, ./check-panel.sh, and the app's --isolated --frame-check mode. A real two-display hot-plug and live pointer interaction still need a hardware check.
