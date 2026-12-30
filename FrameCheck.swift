import AppKit

extension App {
    func runFrameCheck() {
        // Every line reaches the report at once, so a check that gets stuck can be found.
        setvbuf(stdout,nil,_IOLBF,0)
        // Where points are compared the line has to stay as it was drawn.
        laser.tidies = false
        var bad = 0
        func expect(_ ok:Bool,_ label:String) {
            if !ok { bad += 1 }
            print((ok ? "PASS " : "FAIL ")+label)
        }
        if let s = source { print("INFO  source \(s.frame) · in a mirror set: \(CGDisplayIsInMirrorSet(s.displayID) != 0) · asleep: \(CGDisplayIsAsleep(s.displayID) != 0) · frame allowed: \(guideAllowed)") }
        else { print("INFO  no source screen among \(NSScreen.screens.count)") }
        let ratio = CGFloat(16)/9
        expect(!showPreview && !preview.isVisible,"small preview off on fresh launch")
        draw(CACurrentMediaTime())
        expect(guide.topPanel?.isVisible == true && guide.gripPanel?.isVisible == true,"TEST frame controls visible without a screen stream")
        if let top = guide.topPanel?.frame, let corner = guide.gripPanel?.frame {
            expect(top.minY > corner.minY && frameMenu.window === guide.topPanel,"menu anchored to top above corner grip")
        } else { expect(false,"frame top and corner panels") }
        expect(guide.padWindow == nil && guide.window?.ignoresMouseEvents == true,"no old guide row; outline click-through")
        expect(GripMotion.classify(CGPoint(x:1,y:1),ratio:ratio) == nil,"jitter does not latch")
        expect(GripMotion.classify(CGPoint(x:64,y:2),ratio:ratio) == .horizontal,"near-horizontal drag")
        expect(GripMotion.classify(CGPoint(x:1,y:40),ratio:ratio) == .vertical,"near-vertical drag")
        for sign in [CGFloat(-1),1] {
            expect(GripMotion.classify(CGPoint(x:64*sign,y:36*sign),ratio:ratio) == .zoom,"aspect-specific diagonal")
        }
        expect(GripMotion.classify(CGPoint(x:40,y:40),ratio:ratio) == nil,"45-degree drag is not the 16:9 diagonal")
        var f = Framing(CGSize(width:1920,height:1200))
        let maxW = f.crop.width
        f.grip(.zoom,from:f.crop,delta:CGPoint(x:-4000,y:-2250),at:0)
        expect(abs(f.zoomFactor-3) < 1e-9,"zoom cap exactly 3x")
        f.grip(.horizontal,from:f.crop,delta:CGPoint(x:4000,y:2000),at:0)
        expect(abs(f.crop.maxX-1920) < 1e-9,"horizontal pan clamps to right edge")
        f.grip(.vertical,from:f.crop,delta:CGPoint(x:4000,y:-2000),at:0)
        expect(f.crop.minY == 0,"vertical pan clamps to top edge")
        f.grip(.zoom,from:f.crop,delta:CGPoint(x:4000,y:2250),at:0)
        expect(f.crop.width == maxW,"zoom-out clamps to largest fitting crop")
        if let n = Format.native(pixels:CGSize(width:1920,height:1200)) {
            f.change(n)
            expect(abs(f.format.ratio-1.6) < 1e-9,"native display ratio from pixels")
            f.usePixels(true)
            f.align(sourcePixels:CGSize(width:1920,height:1200),destination:CGSize(width:1728,height:1080))
            expect(abs(f.crop.width/f.crop.height-1.6) < 1e-9,"matched 1:1 uses native ratio units")
            expect(Format.native(pixels:CGSize(width:1200,height:1920)) != n,"native formats do not compare equal by tag")
        } else { expect(false,"valid native format") }
        expect(Format.native(pixels:nil) == nil && !Format.allCases.contains(where:{ $0.isNative }),"native option not built in without a display")
        expect(!frameRecord.isEnabled && !frameStop.isEnabled,"recording unavailable until a live stream")
        if let s = source, let mode = CGDisplayCopyDisplayMode(s.displayID) {
            expect(s.pixels == CGSize(width:mode.width,height:mode.height),"uses active display mode, not backing-store size")
            print("Display mode \(s.rasterLabel) • backing \(Int(s.frame.width*s.backingScaleFactor)) × \(Int(s.frame.height*s.backingScaleFactor))")
        }
        let base = CGRect(x:180,y:150,width:600,height:600/ratio)
        framing.setCrop(base)
        draw(CACurrentMediaTime())
        expect(guide.movePanel?.frame.width == CropGuide.gripMax && guide.gripPanel?.frame.width == CropGuide.gripMax && CropGuide.gripMax == 31,"31-point grips inside a roomy crop")
        expect(guide.topPanel?.parent === guide.window && guide.movePanel?.parent === guide.window &&
            guide.recordPanel?.parent === guide.window && guide.gripPanel?.parent === guide.window,"outline and controls move as one window group")
        let oldMenu = guide.topPanel?.frame
        let oldGuide = guide.screenCrop
        let output = gpu.probe(framing,w:192,h:108)
        // Synthetic time, at 120 frames a second, from the moment of the last drag event.
        var clock = CACurrentMediaTime()
        func run(_ seconds:Double) { for _ in 0..<Int(seconds*120) { clock += 1.0/120; framing.advance(clock) }; draw(clock) }
        guide.moveGrip?.onDrag?(.zero)
        guide.moveGrip?.onDrag?(CGPoint(x:95,y:65))
        clock = CACurrentMediaTime()
        run(1.0/30)
        expect(framing.crop.minX > base.minX && framing.crop.minX < base.minX+95 && framing.following,"the output starts to follow the move at once, smoothly")
        run(1.2)
        expect(framing.crop.origin == CGPoint(x:275,y:215) && gpu.probe(framing,w:192,h:108) != output,"and catches up with the hand while it still holds")
        expect(guide.screenCrop != oldGuide && guide.topPanel?.frame != oldMenu,"outline and menu move with it")
        guide.moveGrip?.onFinish?(true)
        run(1.2)
        let moved = framing.crop
        expect(moved.origin == CGPoint(x:275,y:215) && !framing.following && framing.lastCue == "Move grip","move settles exactly on release")
        // A jerky hand: jumps of 30 points every 1/30 s. The crop's speed changes gently.
        var speeds = [CGFloat](), last = framing.crop.minX
        guide.moveGrip?.onDrag?(.zero)
        clock = CACurrentMediaTime()
        for k in 1...12 {
            guide.moveGrip?.onDrag?(CGPoint(x:CGFloat(k)*30,y:0))
            for _ in 0..<4 { clock += 1.0/120; framing.advance(clock); speeds.append((framing.crop.minX-last)*120); last = framing.crop.minX }
        }
        let jolt = zip(speeds,speeds.dropFirst()).map { abs($1-$0) }.max() ?? 0
        expect(jolt < 0.35*900,"jerky dragging still moves the picture smoothly")
        guide.moveGrip?.onFinish?(false)
        run(1.5)
        expect(framing.crop == moved,"a cancelled move returns to where it was")
        guide.grip?.onMove?(CGPoint(x:120,y:60),true)
        clock = CACurrentMediaTime()
        run(1.2)
        expect(framing.crop.width > moved.width,"resizing changes the output while dragging")
        let next = framing.cornerCrop(from:moved,delta:CGPoint(x:120,y:60))
        guide.grip?.onEnd?(true)
        run(1.2)
        let snapped = source.map { framing.snappedCorner(next,base:moved,pixels:$0.pixels) } ?? next
        expect(framing.crop == snapped && !framing.following && framing.lastCue == "Resize grip","resize settles on the snapped size on release")
        let committed = framing.crop
        guide.grip?.onMove?(CGPoint(x:-80,y:-30),true)
        clock = CACurrentMediaTime()
        run(0.2)
        guide.grip?.onEnd?(false)
        run(1.5)
        expect(framing.crop == committed,"a cancelled resize returns to where it was")
        Task { @MainActor in
            self.checkInterface(expect)
            do { try await self.checkRecordingSafety(expect) }
            catch { expect(false,"recording safety: "+error.localizedDescription) }
            await self.checkRecordingFlow(expect)
            self.checkInk(expect)
            self.checkGlass(expect)
            do { try await self.checkMotionInMovie(expect) } catch { expect(false,"movie while something moves: "+error.localizedDescription) }
            await self.printPictures()
            print("FRAME RESULT \(bad) failures")
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
}
