import AppKit
import AVFoundation
import ScreenCaptureKit

// Synthetic only. Geometry, wording, menus, camera placement and the recording border.
extension App {
    func checkInterface(_ expect:(Bool,String)->Void) {
        func near(_ a:CGFloat,_ b:CGFloat) -> Bool { abs(a-b)<1e-7 }
        let screen = CGSize(width:1920,height:1080)
        func inside(_ r:CGRect) -> Bool { r.minX >= -1e-7 && r.minY >= -1e-7 && r.maxX <= 1920+1e-7 && r.maxY <= 1080+1e-7 }

        // Corner drag: centred, then one-sided, always on screen and at the right shape.
        let f = Framing(screen)
        let free = CGRect(x:660,y:370,width:600,height:337.5)
        let grown = f.cornerCrop(from:free,delta:CGPoint(x:100,y:56.25))
        expect(near(grown.midX,free.midX) && near(grown.midY,free.midY) && near(grown.maxX,free.maxX+100),"corner resize keeps the centre and follows the pointer")
        let left = CGRect(x:60,y:370,width:600,height:337.5)
        let oneSided = f.cornerCrop(from:left,delta:CGPoint(x:300,y:168.75))
        expect(oneSided.minX == 0 && near(oneSided.maxX,left.maxX+300),"past the left screen edge, resize continues on the right only")
        var smooth = true
        for base in [free,left,CGRect(x:1300,y:20,width:600,height:337.5),CGRect(x:0,y:742.5,width:600,height:337.5)] {
            var last = f.cornerCrop(from:base,delta:CGPoint(x:-700,y:-400)).width
            for d in stride(from:CGFloat(-700),through:1900,by:1) {
                let r = f.cornerCrop(from:base,delta:CGPoint(x:d,y:d*9/16))
                if !inside(r) || abs(r.width/r.height-16.0/9)>1e-7 || r.width<last-1e-7 || r.width-last>2.0001 { smooth = false }
                last = r.width
            }
            if last != 1920 { smooth = false }
        }
        expect(smooth,"corner resize never jumps or leaves the screen, and reaches Fit from any corner")
        var snapped = true
        for d in stride(from:CGFloat(-300),through:600,by:7) {
            let draft = f.cornerCrop(from:free,delta:CGPoint(x:d,y:0)), r = f.snappedCorner(draft,base:free,pixels:screen)
            if abs(r.width/48-(r.width/48).rounded())>1e-7 || !inside(r) || abs(r.width-draft.width)>48 { snapped = false }
            if r.width<1200 && !near(r.midX,free.midX) { snapped = false }
        }
        expect(snapped,"resize snaps to multiples of 48 pixels around the same centre")

        // Preview-pad zoom lands on multiples of 240 at every common screen width.
        var multiples = true, trail = [String]()
        for (w,h) in [(1920,1080),(1440,900),(1512,982),(1728,1117),(2560,1440),(3840,2160)] {
            for fine in [false,true] {
                var g = Framing(CGSize(width:w,height:h)); g.zoomSnap = 240; g.fine = fine
                var t = 1.0, widths = [Int(g.crop.width.rounded())]
                for step in [Step.plus,.minus] {
                    var n = 0
                    while g.move(step,at:t), n<12 {
                        g.advance(t+2); t += 3; n += 1
                        let k = g.crop.width/240
                        if g.zoomFactor != 1 && abs(k-k.rounded())>1e-7 { multiples = false }
                        widths.append(Int(g.crop.width.rounded()))
                    }
                    if n >= 12 || n == 0 { multiples = false }
                }
                if g.zoomFactor != 1 { multiples = false }
                if !fine { trail.append(widths.map(String.init).joined(separator:"→")) }
            }
        }
        expect(multiples,"preview zoom lands on multiples of 240 pixels and always returns to Fit")
        print("INFO  zoom stops: "+trail.joined(separator:" · "))
        expect(framing.zoomSnap > 0 && Framing.duration(.minus) > 1.5*Framing.duration(.plus),"zoom-out is slower than zoom-in")
        expect(Self.rate(fps:30,moving:true,display:60) == 60 && Self.rate(fps:30,moving:true,display:120) == 120 &&
               Self.rate(fps:30,moving:false,display:120) == 30,"moves run at the display rate, then return to 30 fps")

        // Wording and menus.
        func words(_ r:Bool = false,_ p:Bool = false,_ s:Bool = false,_ l:Bool = false,_ st:Bool = false,_ v:Bool = false,_ b:Bool = false,_ e:Bool = false) -> String {
            Self.statusWords(recording:r,paused:p,saving:s,live:l,starting:st,previewOnly:v,blank:b,problem:e)
        }
        expect(words() == "Not sharing" && words(false,false,false,true) == "Sharing" && words(true,false,false,true) == "Recording" &&
               words(true,true,false,true) == "Recording paused" && words(false,false,false,true,false,true) == "Preview only" &&
               words(false,false,false,true,false,false,true) == "Sharing, screen blanked" && words(false,false,false,false,false,false,false,true) == "Needs attention","plain status wording")
        draw(CACurrentMediaTime())
        menuNeedsUpdate(quitMenu)
        expect(guide.visible && quitMenu.items.map(\.title) == ["Quit MangoFrame"],"menu-bar menu has only Quit")
        guide.hide(); menuNeedsUpdate(quitMenu)
        expect(quitMenu.items.first?.title == "Show controls…" && quitMenu.items.last?.title == "Quit MangoFrame","controls stay reachable while the frame is hidden")
        draw(CACurrentMediaTime())
        expect(frameQuit.window === guide.topPanel && frameQuit.action == #selector(NSApplication.terminate(_:)) &&
               frameQuit.frame.minX >= frameMenu.frame.maxX-1,"quit cross sits beside the MangoFrame label")
        dashboard.refresh()
        let labels = dashboard.panel.view.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        expect(labels.contains("Camera") && !labels.contains("Crop guide") && previewSize == .small && !showPreview,"no Crop guide option; small preview, hidden by default")
        if let dot = frameRecord.cell as? NSButtonCell {
            let r = dot.imageRect(forBounds:frameRecord.bounds)
            expect(abs(r.midX-frameRecord.bounds.midX)<=0.5 && abs(r.midY-frameRecord.bounds.midY)<=1.5,"record dot is centred in its button")
        }

        // Camera: same height as the frame, attached to its right edge.
        let area = CGRect(x:-1920,y:0,width:1920,height:1080)
        let roomy = CGRect(x:-1900,y:300,width:640,height:360), tight = CGRect(x:-1440,y:270,width:960,height:540)
        let a = CameraFeed.frame(crop:roomy,screen:area,aspect:16.0/9), b = CameraFeed.frame(crop:tight,screen:area,aspect:16.0/9)
        let c = CameraFeed.frame(crop:area,screen:area,aspect:16.0/9)
        expect(a == CGRect(x:roomy.maxX,y:300,width:640,height:360),"camera shows whole beside the frame when there is room")
        expect(b == CGRect(x:tight.maxX,y:270,width:480,height:540),"camera narrows to the space left on screen")
        expect(c.maxX == area.maxX && c.height == 1080 && c.width < 610,"camera moves inside the right edge when the frame fills the screen")
        expect(CameraFeed.best([(1920,1080,30),(3840,2160,15),(3840,2160,30),(1280,720,60)]) == 2 && CameraFeed.best([]) == nil,"camera uses its largest picture")
        let old = framing.crop
        framing.setCrop(CGRect(x:40,y:60,width:480,height:270))
        guide.setCamera(CameraStandIn(frame:.zero),aspect:16.0/9)
        draw(CACurrentMediaTime())
        if let p = guide.cameraPanel, let crop = guide.screenCrop {
            expect(p.isVisible && p.frame.minX == crop.maxX && p.frame.height == crop.height && p.ignoresMouseEvents && p.parent === guide.window,"camera panel attached to the frame")
            framing.setCrop(CGRect(x:80,y:90,width:480,height:270)); draw(CACurrentMediaTime())
            expect(p.frame.minX == guide.screenCrop?.maxX && p.frame.minY == guide.screenCrop?.minY,"camera follows the frame")
            guide.hide(); expect(!p.isVisible,"camera hides with the frame")
            draw(CACurrentMediaTime()); expect(p.isVisible,"camera returns with the frame")
        } else { expect(false,"camera panel created") }
        guide.setCamera(nil); draw(CACurrentMediaTime())
        expect(guide.cameraPanel == nil,"camera turns off")
        if AVCaptureDevice.default(for:.video) == nil {
            setCamera(true)
            expect(!cameraWanted && camera == nil && cameraNote?.hasPrefix("No camera") == true,"missing camera is explained")
            cameraNote = nil
        }

        // Recording border.
        guide.border = .recording
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        expect(still || (guide.pulseLayer.animation(forKey:"pulse") != nil && guide.glowLayer.animation(forKey:"pulse") != nil),"border pulses while recording")
        guide.border = .paused
        expect(guide.pulseLayer.animation(forKey:"pulse") == nil && guide.pulseLayer.opacity == 0,"border is steady while paused")
        guide.border = .normal
        framing.setCrop(old); draw(CACurrentMediaTime())
    }

    /// Pictures of the app's own synthetic windows, for a visual review.
    @MainActor func printPictures() async {
        guard CommandLine.arguments.contains("--pictures"), isolated, stream == nil else { return }
        func show(_ name:String,_ view:NSView) {
            view.layoutSubtreeIfNeeded()
            let s = view.bounds.size, k:CGFloat = 4
            guard s.width>0, let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(s.width*k),pixelsHigh:Int(s.height*k),bitsPerSample:8,
                samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { return }
            rep.size = s
            view.cacheDisplay(in:view.bounds,to:rep)
            if let png = rep.representation(using:.png,properties:[:]) { print("PICTURE \(name) "+png.base64EncodedString()) }
        }
        framing.setCrop(CGRect(x:60,y:60,width:560,height:315))
        guide.setCamera(CameraStandIn(frame:.zero),aspect:16.0/9)
        draw(CACurrentMediaTime())
        if let v = guide.topRow { show("top",v) }
        if let v = guide.recordRow { show("record",v) }
        if let v = guide.grip { show("grip",v) }
        if let v = guide.moveGrip { show("bottomleft",v) }
        if let v = guide.upperMoveGrip { show("upperright",v) }
        dashboard.refresh(); show("panel",dashboard.panel.view)
        if #available(macOS 14.4,*), let w = guide.window {
            do {
                try await Task.sleep(nanoseconds:500_000_000)
                let own = try await SCShareableContent.currentProcess
                guard let win = own.windows.first(where:{ $0.windowID == CGWindowID(w.windowNumber) }) else { print("PICTURE-NOTE frame window not listed"); return }
                let filter = SCContentFilter(desktopIndependentWindow:win), config = SCStreamConfiguration()
                config.includeChildWindows = true; config.showsCursor = false
                config.width = 2*Int(filter.contentRect.width); config.height = 2*Int(filter.contentRect.height)
                let cg = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                if let png = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) { print("PICTURE frame "+png.base64EncodedString()) }
            } catch { print("PICTURE-NOTE "+error.localizedDescription) }
        }
        guide.setCamera(nil)
    }
}
private final class CameraStandIn: NSView {
    override func draw(_ r:NSRect) {
        NSColor(srgbRed:0.25,green:0.36,blue:0.45,alpha:1).setFill(); bounds.fill()
        NSColor(srgbRed:0.85,green:0.72,blue:0.60,alpha:1).setFill()
        let d = bounds.height*0.42
        NSBezierPath(ovalIn:CGRect(x:bounds.midX-d/2,y:bounds.midY-d*0.2,width:d,height:d)).fill()
    }
}
