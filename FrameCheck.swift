import AppKit

extension App {
    func runFrameCheck() {
        var bad = 0
        func expect(_ ok:Bool,_ label:String) {
            if !ok { bad += 1 }
            print((ok ? "PASS " : "FAIL ")+label)
        }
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
        expect(guide.movePanel?.frame.width == 48 && guide.gripPanel?.frame.width == 48,"48-point grips inside roomy crop")
        expect(guide.topPanel?.parent === guide.window && guide.movePanel?.parent === guide.window &&
            guide.recordPanel?.parent === guide.window && guide.gripPanel?.parent === guide.window,"outline and controls move as one window group")
        let oldMenu = guide.topPanel?.frame
        let oldGuide = guide.screenCrop
        let output = gpu.probe(framing,w:192,h:108)
        guide.moveGrip?.onDrag?(.zero)
        guide.moveGrip?.onDrag?(CGPoint(x:95,y:65))
        expect(framing.crop == base && gpu.probe(framing,w:192,h:108) == output,"move holds the rendered crop until release")
        expect(guide.screenCrop != oldGuide && guide.topPanel?.frame != oldMenu,"outline and menu visibly track the move draft")
        guide.moveGrip?.onFinish?(true)
        let moved = framing.crop
        expect(moved.origin == CGPoint(x:275,y:215) && manualDraft == nil,"move commits on release")
        let shifted = gpu.probe(framing,w:192,h:108)
        guide.grip?.onMove?(CGPoint(x:120,y:60),true)
        expect(framing.crop == moved && manualDraft?.width ?? 0 > moved.width &&
            gpu.probe(framing,w:192,h:108) == shifted,"manual resize shows a draft but holds the rendered crop")
        let next = manualDraft
        guide.grip?.onEnd?(true)
        let snapped = next.flatMap { draft in source.map { framing.snappedCorner(draft,base:moved,pixels:$0.pixels) } } ?? next
        expect(framing.crop == snapped && manualDraft == nil && framing.lastCue == "Resize grip","resize snaps and commits exactly once on release")
        let committed = framing.crop
        guide.grip?.onMove?(CGPoint(x:-80,y:-30),true)
        guide.grip?.onEnd?(false)
        expect(framing.crop == committed && manualDraft == nil,"cancelled resize doesn't alter output")
        Task { @MainActor in
            self.checkInterface(expect)
            do { try await self.checkRecordingSafety(expect) }
            catch { expect(false,"recording safety: "+error.localizedDescription) }
            await self.printPictures()
            print("FRAME RESULT \(bad) failures")
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
}
