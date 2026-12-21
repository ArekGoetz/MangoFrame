import AppKit
import ScreenCaptureKit
import MetalKit

// Integration check restricted to the two synthetic windows this instance owns.
// It never requests display sharing or consults the desktop or other processes.
@available(macOS 14.4, *)
@MainActor
final class PanelCheck {
    let app: App
    init(_ app: App) { self.app = app }
    var failures = 0
    var saved = Set<Int>()
    var imageSuffix = ""
    struct Image {
        var bytes: [UInt8]
        let w, h: Int
        func luma(_ x: Double, _ y: Double) -> Int {
            let col = Int(x*Double(w)), row = Int(y*Double(h))
            let i = 4*(row*w+col)
            return (Int(bytes[i])+2*Int(bytes[i+1])+Int(bytes[i+2]))/4
        }
    }
    func read(_ window: NSWindow) async throws -> Image {
        guard app.stream == nil, !app.live, app.patternFrame != nil, window === app.preview || window === app.output else { throw Failure("Synthetic window only") }
        if app.isolated {
            let view = window === app.preview ? app.monitor! : app.audience!
            view.matchBackingSize()
            let w = Int(view.drawableSize.width), h = Int(view.drawableSize.height)
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
            desc.storageMode = .shared
            guard let copy = app.gpu.device.makeTexture(descriptor:desc),
                  app.gpu.render(view,app.framing,CACurrentMediaTime(),audience:window === app.output,syntheticCopy:copy)
            else { throw Failure("Offscreen drawable unavailable") }
            var b = [UInt8](repeating:0,count:w*h*4)
            copy.getBytes(&b,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
            return Image(bytes:b,w:w,h:h)
        }
        let own = try await SCShareableContent.currentProcess
        guard let win = own.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) && $0.owningApplication?.processID == getpid() }) else { throw Failure("Own panel unavailable") }
        let filter = SCContentFilter(desktopIndependentWindow:win)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * window.backingScaleFactor)
        config.height = Int(window.frame.height * window.backingScaleFactor)
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.includeChildWindows = false
        let cg = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        if window === app.preview && !saved.contains(cg.width) {
            saved.insert(cg.width)
            let bitmap = NSBitmapImageRep(cgImage:cg)
            if let png = bitmap.representation(using:.png,properties:[:]) {
                print("PANELPNG\(cg.width)\(imageSuffix) "+png.base64EncodedString())
            }
        }
        let w = cg.width, h = cg.height
        var b = [UInt8](repeating:0,count:w*h*4)
        b.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
        }
        return Image(bytes:b,w:w,h:h)
    }
    func inspect(_ name: String) async throws -> [Int] {
        try await Task.sleep(nanoseconds:550_000_000)
        print("Backings",app.monitor.bounds,app.monitor.drawableSize,(app.monitor.layer as? CAMetalLayer)?.drawableSize ?? .zero)
        let a = try await read(app.output)
        let p = try await read(app.preview)
        var series = [Int](), err = 0, bright = 0, dark = 0, meanA = 0
        let ar = app.framing.format.ratio
        let ra = fit(CGSize(width:a.w,height:a.h),ar), rp = fit(CGSize(width:p.w,height:p.h),ar)
        for j in 74..<126 {
            for i in 4..<396 {
                let x = (Double(i)+0.5)/400, y = (Double(j)+0.5)/200
                let u = a.luma((ra.minX+x*ra.width)/Double(a.w),(ra.minY+y*ra.height)/Double(a.h))
                let v = p.luma((rp.minX+x*rp.width)/Double(p.w),(rp.minY+y*rp.height)/Double(p.h))
                series.append(v)
                err += abs(u-v)
                meanA += u
                if v > 175 { bright += 1 }
                if v < 145 { dark += 1 }
            }
        }
        let n = Double(series.count)
        let delta = Double(err)/n
        let top = p.luma(0.4,0.03)
        print("Top sample",top)
        let good = top>100 && delta < 6 && Double(bright)/n > 0.40 && (dark > 75 || app.framing.zoomFactor > 1)
        if !good { failures += 1 }
        print(String(format:"%@ %@ • panel %d×%d • mean output %.2f, preview %.2f • mean absolute error %.2f/255 • light %d dark %d",good ? "PASS":"FAIL",name,p.w,p.h,Double(meanA)/n,Double(series.reduce(0,+))/n,delta,bright,dark))
        fflush(stdout)
        return series
    }
    func run() async {
        defer { fflush(stdout); NSApp.terminate(nil) }
        do {
            try await Task.sleep(nanoseconds:480_000_000)
            print("Preview frame",app.preview.frame,"monitor",app.monitor.frame,"drawable",app.monitor.drawableSize)
            app.menuNeedsUpdate(app.status.menu!)
            let menu = app.status.menu!
            print("TEST startup",app.stream == nil,menu.item(withTag:100)?.title ?? "Missing start")
            if app.stream != nil || app.live || menu.item(withTag:100)?.title.hasPrefix("Start sharing") != true { failures += 1 }
            let tiles = app.controls.arrangedSubviews.compactMap { $0 as? LecturePad }
            if tiles.count != 6 { failures += 1 }
            func verifyRow() {
                let w = app.monitor.bounds.width
                for (index,b) in tiles.enumerated() {
                    let rect = b.convert(b.bounds,to:app.monitor)
                    let center = CGPoint(x:rect.midX,y:rect.midY)
                    let good = app.monitor.bounds.contains(rect) && abs(rect.width-w/6)<1 &&
                        abs(rect.minX-Double(index)*w/6)<1 && abs(rect.minY)<1 && rect.height>=min(72,w*0.15)-1 &&
                        app.monitor.hitTest(center) === b
                    if !good { failures += 1 }
                    print(good ? "PASS" : "FAIL",b.toolTip ?? "",rect)
                }
            }
            verifyRow()
            func expect(_ label:String, _ ok:Bool) {
                if !ok { failures += 1 }
                print(ok ? "PASS":"FAIL",label)
            }
            func availability(_ label:String) {
                app.menuNeedsUpdate(app.status.menu!)
                let same = tiles.allSatisfy { button in
                    let step = Action(rawValue:button.tag)!.step!
                    let expected = app.framing.canMove(step)
                    let menuItem = app.status.menu!.items.first { $0.tag == button.tag }
                    return button.isEnabled == expected && menuItem?.isEnabled == expected
                }
                expect(label+" pad/menu agreement", same)
                print("Enabled L U D R - +",tiles.map { $0.isEnabled ? "1":"0" }.joined())
            }
            expect("Only six pads in preview",app.monitor.subviews.count == 1 && app.monitor.subviews.first === app.controls && tiles.count == 6 && (app.controls.layer?.zPosition ?? 0) > 0)
            expect("Only Small and Large",menu.item(withTitle:"Preview size")?.submenu?.items.map(\.title) == ["Small","Large"])
            let permission = PermissionState.current
            expect("Permission status and settings",menu.item(withTag:110)?.title.contains(permission.screenText) == true && menu.item(withTag:111)?.title.contains(permission.typingText) == true)
            print(permission.screenText,permission.typingText)
            expect("Small width",abs(app.preview.frame.width-240)<1)
            expect("Single screen starts with preview only",app.output == nil && app.audience == nil && app.preview.isVisible && !app.guide.visible)
            expect("Isolated outside visible desktop",!app.isolated || NSScreen.screens.allSatisfy { !$0.frame.intersects(app.preview.frame) })
            print("AppKit windows off desktop. Testing actual Metal drawables before composition.")
            let only = try await read(app.preview)
            expect("Preview renders without audience drawable",only.luma(0.35,0.37)>100)
            let own = try await SCShareableContent.currentProcess
            if let display = own.displays.first(where: { $0.displayID == app.source!.displayID }) {
                let filter = try Capture.filter(display,own)
                print("Filter built from process-scoped metadata only",filter.contentRect)
                if #available(macOS 15.2,*) {
                    expect("No app or window in filter inclusion lists",!filter.includedApplications.contains { $0.processID == getpid() } && !filter.includedWindows.contains { $0.owningApplication?.processID == getpid() })
                }
                app.syntheticGuideVerified = true
            } else {
                print("SKIP live exclusion wiring: process-scoped metadata omits display. No display capture attempted.")
                // Geometry and privacy-blank checks need no real screen or filter.
                // Permit only the off-desktop synthetic crop in this test instance.
                guard app.isolated, app.checking, app.stream == nil, app.patternFrame?.pattern == true
                else { throw Failure("Unsafe synthetic guide test context") }
                app.syntheticGuideVerified = true
            }
            app.draw(CACurrentMediaTime())
            let outline = app.guide
            expect("Synthetic test fixture enables the guide",app.syntheticGuideVerified && outline.visible)
            if let window = outline.window {
                expect("Transparent, noninteractive and shadowless",!window.isOpaque && window.ignoresMouseEvents && !window.hasShadow && window.backgroundColor.alphaComponent == 0 && !window.canBecomeKey)
                expect("Guide on source frame outside test desktop",window.frame == outline.screenCrop?.insetBy(dx:-CropGuide.glow,dy:-CropGuide.glow))
                let metadata = try await SCShareableContent.currentProcess
                if let display = metadata.displays.first(where: { $0.displayID == app.source!.displayID }) {
                    let filter = try Capture.filter(display,metadata)
                    if #available(macOS 15.2,*) {
                        expect("Guide excluded by ownership even after creation",!filter.includedWindows.contains { $0.windowID == CGWindowID(window.windowNumber) } && !filter.includedApplications.contains { $0.processID == getpid() })
                    }
                }
            }
            expect("Second six-button strip inside guide",outline.buttons.count == 6 &&
                   outline.padWindow?.isVisible == true && outline.buttons.map(\.tag) == tiles.map(\.tag) &&
                   outline.buttons.map(\.isEnabled) == tiles.map(\.isEnabled))
            // Along a side and out through a corner: solid line, then an even fade to nothing.
            let side = stride(from:CGFloat(25.5),to:0,by:-1).map { CropGuide.glowAlpha($0,30,line:1) }
            let diagonal = stride(from:CGFloat(25.5),to:0,by:-1).map { CropGuide.glowAlpha($0,$0,line:1) }
            expect("Continuous feathered corners and empty center",[side,diagonal].allSatisfy { zip($0,$0.dropFirst()).allSatisfy { $0 >= $1 } } &&
                   side[0] > 0.5 && diagonal.last == 0 && CropGuide.glowAlpha(26.5,30,line:1) == 1 && CropGuide.glowAlpha(30,30,line:1) == 0 &&
                   outline.glowLayer.contents != nil && outline.glowLayer.frame == outline.edge.bounds.insetBy(dx:-CropGuide.glow,dy:-CropGuide.glow))
            let fixed = 12.5
            func audienceBytes() -> [UInt8] {
                let frame = Frame(buffer:app.patternFrame!.buffer,time:fixed,pattern:false)
                app.gpu.accept(frame)
                let b = app.gpu.probe(app.framing,w:640,h:360)
                app.gpu.accept(app.patternFrame)
                return b
            }
            let clean = audienceBytes()
            outline.hide()
            expect("Guide never appears in the audience raster",!outline.visible && audienceBytes() == clean)
            app.draw(CACurrentMediaTime())
            expect("Guide has no off switch and returns, still no OBS surface",menu.item(withTag:116) == nil && outline.visible && app.audience == nil)
            let obs = NSMenuItem()
            obs.tag = 115
            app.command(obs)
            expect("Explicit OBS window",app.obsVisible && app.audience.subviews.isEmpty)
            availability("Fit")
            expect("Fit disables minus",!tiles[4].isEnabled && tiles[5].isEnabled)
            let original = app.framing.crop
            tiles[4].performClick(nil)
            app.keys.callback?(.minus)
            expect("disabled button and hotkey preserve Auto",app.framing.auto && app.framing.target == original)
            let before = try await inspect("launch")
            let button = app.controls.arrangedSubviews.last as! NSButton
            button.performClick(nil)
            try await Task.sleep(nanoseconds:120_000_000)
            let s = app.source!
            let moving = CropGuide.localRect(app.framing.crop,screen:s.frame.size,pixels:s.pixels)
            expect("Guide tracks same in-flight eased crop",app.framing.crop != app.framing.target && outline.screenCrop == moving.offsetBy(dx:app.position(s.frame).minX,dy:app.position(s.frame).minY) && outline.edge.animationKeys() == nil)
            let after = try await inspect("panel +")
            availability("zoomed")
            expect("all six available after +",tiles.allSatisfy { $0.isEnabled })
            let diff = zip(before,after).reduce(0) { $0 + abs($1.0-$1.1) } / before.count
            print("Panel change after +",diff,"zoom",app.framing.zoomFactor)
            if diff < 2 || app.framing.zoomFactor < 1.1 { failures += 1 }
            let oldX = app.framing.crop.midX
            tiles[3].performClick(nil)
            _ = try await inspect("panel right")
            if app.framing.crop.midX <= oldX { failures += 1 }
            print("Pan center",oldX,"to",app.framing.crop.midX)
            expect("first tap is one third of travel",abs(app.framing.crop.midX-oldX-(app.framing.size.width-app.framing.crop.width)/3)<0.0001)
            for _ in 0..<3 {
                if !tiles[3].isEnabled { break }
                tiles[3].performClick(nil)
                try await Task.sleep(nanoseconds:410_000_000)
            }
            availability("partial right step")
            expect("right disabled at exact edge", !tiles[3].isEnabled && tiles[0].isEnabled &&
                   abs(app.framing.crop.maxX-app.framing.size.width)<1e-7)
            let rightStop = app.framing.crop
            tiles[3].performClick(nil)
            app.keys.callback?(.right)
            expect("blocked motion stays stopped",app.framing.crop == rightStop && app.framing.target == rightStop)
            tiles[0].performClick(nil)
            try await Task.sleep(nanoseconds:400_000_000)
            expect("left re-enables right",tiles[3].isEnabled)
            for _ in 0..<8 { app.keys.callback?(.plus) }
            try await Task.sleep(nanoseconds:450_000_000)
            availability("3×")
            func multiple() -> Bool {
                let w = app.framing.crop.width*s.pixels.width/s.frame.width
                return abs(w/240-(w/240).rounded())<1e-7
            }
            expect("plus disabled at the closest zoom, a multiple of 240 pixels",multiple() && app.framing.crop == app.framing.target && !tiles[5].isEnabled && tiles[4].isEnabled)
            let cap = app.framing.crop
            tiles[5].performClick(nil)
            app.keys.callback?(.plus)
            expect("cap no-op",app.framing.target == cap && app.framing.crop == cap)
            app.lastInteraction = CACurrentMediaTime()
            try await Task.sleep(nanoseconds:180_000_000)
            saved.removeAll()
            imageSuffix = "-cap"
            _ = try await read(app.preview)
            imageSuffix = ""
            tiles[4].performClick(nil)
            try await Task.sleep(nanoseconds:800_000_000)
            expect("minus re-enables plus",tiles[5].isEnabled && multiple() && app.framing.crop.width > cap.width)
            for _ in 0..<8 { app.keys.callback?(.minus) }
            try await Task.sleep(nanoseconds:800_000_000)
            availability("wide again")
            expect("wide returns to Fit without overshoot",abs(app.framing.zoomFactor-1)<1e-8 && !tiles[4].isEnabled)
            button.performClick(nil)
            try await Task.sleep(nanoseconds:400_000_000)
            app.command(menu.item(withTitle:app.framing.blank ? "Unblank output    ⌃⌥⌘B" : "Blank output    ⌃⌥⌘B")!)
            try await Task.sleep(nanoseconds:180_000_000)
            expect("Blank hides guide",!outline.visible)
            let black = try await read(app.preview)
            let out = try await read(app.output)
            if !app.framing.blank || black.luma(0.5,0.5) > 2 || out.luma(0.5,0.5) > 2 { failures += 1 }
            print("Blank center levels",black.luma(0.5,0.5),out.luma(0.5,0.5))
            app.menuNeedsUpdate(menu)
            app.command(menu.item(withTitle:"Unblank output    ⌃⌥⌘B")!)
            let sizes = menu.item(withTitle:"Preview size")!.submenu!
            app.command(sizes.item(withTitle:"Large")!)
            _ = try await inspect("Large")
            expect("Large width",abs(app.preview.frame.width-480)<1)
            verifyRow()
            app.performAction(.preview)
            app.performAction(.preview)
            _ = try await inspect("hide/show")
            let cinema = NSMenuItem()
            cinema.tag = 103
            cinema.representedObject = Format.cinema.rawValue
            app.command(cinema)
            _ = try await inspect("Cinema")
            expect("Guide reappears after unblank and follows Cinema",outline.visible && outline.screenCrop == CropGuide.localRect(app.framing.crop,screen:s.frame.size,pixels:s.pixels).offsetBy(dx:app.position(s.frame).minX,dy:app.position(s.frame).minY))
            verifyRow()
            app.command(sizes.item(withTitle:"Small")!)
            let simulated = CGRect(x:app.source!.visibleFrame.maxX-1920,y:app.source!.visibleFrame.minY,width:1920,height:1000)
            app.placePanel(PreviewSize.small.frame(in:simulated,ratio:app.framing.format.ratio))
            _ = try await inspect("1920 pt simulation • Small • Cinema")
            expect("Compact 240 pt width",app.preview.frame.width == 240)
            verifyRow()
            app.stopSharing()
            expect("Stop hides guide",!outline.visible)
            app.report("Allow Screen Recording for MangoFrame in System Settings.")
            app.menuNeedsUpdate(menu)
            expect("Permission refusal • Test • Retry • Restart",menu.item(withTag:100)?.title.hasPrefix("Retry sharing") == true && menu.item(withTag:113) != nil && app.stream == nil && !app.live)
            for rate in [30,60] {
                try await verifyClip(app:app,rate:rate)
            }
            print("PANEL RESULT",failures,"failures")
        } catch { print("PANEL ERROR",error.localizedDescription) }
    }
}
