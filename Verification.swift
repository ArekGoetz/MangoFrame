import AppKit
import MetalKit

final class Verification {
    private var lines: [String] = []
    private var failures = 0
    private var checks = 0
    private var beginTime = 0.0
    private var timings: [(Double,Double)] = []
    private var finished = false
    private var written = 0
    private func save() {
        for line in lines.dropFirst(written) { print(line) }
        written = lines.count
        fflush(stdout)
    }
    private func check(_ ok: Bool,_ name: String) {
        checks += 1
        if !ok { failures += 1; lines.append("FAIL "+name) }
    }
    private func group(_ name: String,_ work: ()->Void) {
        let previous = failures, start = checks
        work()
        lines.append((failures == previous ? "PASS " : "FAIL ")+name+" (\(checks-start) checks)")
        save()
    }
    func begin(_ a: App) {
        lines = ["Live Lecture Framing — synthetic verification • \(Date())",
                 "\(ProcessInfo.processInfo.operatingSystemVersionString) • \(a.gpu.device.name) • \(NSScreen.screens.count) screen(s)",
                 "App launch, test pattern only. No live stream or AX editor access.",
                 "Permission preflight (no prompt) • Screen Recording: \(CGPreflightScreenCaptureAccess()) • Accessibility: \(AXIsProcessTrusted())"]
        save()
        group("Dashboard, adaptive framing, dialog and navigation audit") {
            a.dashboard.refresh()
            let more = NSMenu(title:"More")
            a.menuNeedsUpdate(more)
            check(more.items.count <= 22 && more.items.contains(where:{$0.title.hasPrefix("Source")}) && more.items.contains(where:{$0.title.hasPrefix("Output")}),"compact advanced controls")
            let pairs = a.dashboard.panel.view.subviews.compactMap { $0 as? NSSegmentedControl }.filter { $0.tag < 13 }
            check(pairs.count == 11 && pairs.filter { !$0.isHidden }.count == 10 && pairs.allSatisfy { $0.segmentCount == ($0.tag == 2 ? 4 : 2) && $0.frame.height >= 27 } && pairs.first(where:{$0.tag == 7})?.isEnabled == false,"large binary controls; resolution moved to the bar")
            check(a.fps == 30 && !a.recorder.recording,"quiet defaults")
            check(!a.dashboard.panel.view.subviews.compactMap{$0 as? NSButton}.contains{$0.title.contains("Record") || $0.title.contains("sharing")},"no recording or sharing from the controls")
            let d = Director()
            var f = Framing(CGSize(width:1920,height:1080))
            f.director = d
            f.move(.plus,at:1); f.advance(1.99)
            check(abs(f.crop.width-1440)<1e-6,"first stage below HD")
            f.move(.plus,at:2); f.advance(2.99)
            check(abs(f.crop.width-960)<1e-6 && !f.canMove(.plus),"half HD is the closest stage")
            f.move(.left,at:7,held:true)
            for i in 1...3 {
                let t = 7+Double(i)
                f.move(.right,at:t); f.advance(t+0.99)
                check(abs(f.crop.minX-(1920-f.crop.width)*Double(i)/3)<1e-6,"three pan steps")
            }
            f.setAuto(true)
            let sc = Director.Scene(id:2,box:CGRect(x:40,y:30,width:1200,height:720),popup:CGRect(x:10,y:30,width:300,height:200))
            let old = f.crop
            for i in 0..<60 { f.decide(20+Double(i)/60,scene:sc,changed:false) }
            check(d.samples==1 && old == f.target,"switch alone holds for one second")
            f.decide(79,scene:sc,changed:false); f.advance(79.5)
            check(f.crop == old,"no idle zoom before one minute")
            f.decide(80,scene:sc,changed:false); f.advance(80.99)
            check(f.crop != f.target,"automatic zoom is still gliding after a second")
            f.advance(82)
            check(f.crop.contains(sc.box) && f.zoomFactor>1.1 && f.lastCue == "Idle","idle fits only the active window")
            var fresh = Framing(CGSize(width:1920,height:1080))
            fresh.sourceScale = 2
            fresh.startAtHD()
            check(fresh.crop == CGRect(x:480,y:270,width:960,height:540),"starts centered on 1920 source pixels")
            check(fresh.stages == [480,720,960,1320,1920],"stages count source pixels, not points")
            check(Dashboard.columnCount(960)==2 && Dashboard.columnCount(400)==1,"two-column menu uses the space available")
            let r = Framing(CGSize(width:2500,height:1500))
            let base = CGRect(x:200,y:200,width:950,height:950*9/16)
            let resized = r.cornerCrop(from:base,delta:CGPoint(x:80,y:-11))
            check(abs(resized.midX-base.midX)<1e-9 && abs(resized.midY-base.midY)<1e-9 && resized.width>base.width,"resize works without an exact diagonal and keeps the centre")
            check(ClipWriter.sizeLabel(bytes:99_999_999)=="0.0 GB" && ClipWriter.sizeLabel(bytes:100_000_000)=="0.1 GB" && ClipWriter.sizeLabel(bytes:1_250_000_000)=="1.2 GB" &&
                  App.recordingTime(59)=="59 s" && App.recordingTime(61)=="1 min" && App.recordingTime(185)=="3 min","visible file size in tenths of a GB, time in seconds, then minutes")
            check(Framing.automaticZoomDuration == 1.8 && Framing.automaticZoomDuration > 1.5*Framing.duration,"AI zoom takes 1.8 s, much longer than a step")
            for format in Format.allCases {
                let a = Resolution.hd.dimensions(format), b = Resolution.uhd.dimensions(format)
                check(b.width==2*a.width && b.height==2*a.height,"UHD doubles both raster axes")
            }
            let menuRect = Dashboard.containedFrame(CGRect(x:55,y:-60,width:300,height:210))
            check(CGRect(x:55,y:-60,width:300,height:210).contains(menuRect),"menu viewport stays inside crop")
            let move = f.translated(f.crop,delta:CGPoint(x:100,y:60))
            let oldLiveCrop = f.crop
            check(move != oldLiveCrop && f.crop == oldLiveCrop,"pending guide does not change the live crop")
            var manual = f
            manual.finishMove(move,at:81)
            check(manual.crop == move && !manual.auto,"move commits once on release")
            let prior = f.crop
            d.writing(CGRect(x:900,y:505,width:1,height:17),at:81)
            f.decide(81,scene:sc,changed:false); f.advance(81.5)
            d.writing(CGRect(x:905,y:505,width:1,height:17),at:82)
            f.decide(82,scene:sc,changed:false); f.advance(82.5)
            check(f.crop == prior,"two typing checks do not reframe")
            d.writing(CGRect(x:910,y:505,width:1,height:17),at:83)
            f.decide(83,scene:sc,changed:false); f.advance(83.5)
            check(f.lastCue == "Typing","three consecutive typing checks reframe")
            f.move(.minus,at:83.7)
            check(!f.auto && d.weights.contains(where:{$0<0}),"manual override learned")
            let budget = Director()
            for i in 0..<3 { _ = budget.choose(.right,cue:"Dwell",at:Double(i),magnitude:0.6) }
            check(budget.choose(.right,cue:"Dwell",at:3,magnitude:0.08) == .hold,"recent moves suppress minor adjustment")
            check(budget.choose(.right,cue:"Dwell",at:3,magnitude:0.7) == .right,"meaningful move can still pass")
            let confirm = Director()
            let checkBox = CGRect(x:0,y:0,width:600,height:400)
            check(!confirm.confirms("Dwell",checkBox,scene:2,at:1) &&
                  !confirm.confirms("Dwell",checkBox,scene:2,at:2) &&
                  !confirm.confirms("Dwell",checkBox,scene:3,at:3) &&
                  !confirm.confirms("Dwell",checkBox,scene:3,at:4) &&
                  confirm.confirms("Dwell",checkBox,scene:3,at:5),"scene change resets the three-check confirmation")
            let profile = "MangoFrame.synthetic."+UUID().uuidString
            if let defaults = UserDefaults(suiteName:profile) {
                defer { defaults.removePersistentDomain(forName:profile) }
                let first = Director(defaults)
                _ = first.choose(.inward,cue:"Typing",at:1)
                first.correct(.minus,held:false,at:2)
                check(first.weights.contains(where:{$0<0}) && first.weights == Director(defaults).weights,"local weights persist independently of app bundle")
            }
            let l = Director()
            for i in 0...4 { _ = l.choose(.inward,cue:"Gesture",at:Double(i)); l.correct(.minus,held:false,at:Double(i)+0.1) }
            check(l.choose(.inward,cue:"Gesture",at:6) == .hold && l.choose(.inward,cue:"Typing",at:6) == .inward,"selective suppression")
            l.resetModel()
            check(l.weights.allSatisfy { $0 == 0 },"reset")
            let swing = Director()
            var p = Framing(CGSize(width:3840,height:2160)); p.director = swing
            p.setCrop(CGRect(x:1000,y:500,width:1200,height:675))
            let oldCrop = p.crop
            let focus = CGPoint(x:2070,y:600)
            p.pointer(CGPoint(x:1900,y:600),at:0)
            p.pointer(focus,at:0.1)
            for i in 1...4 { p.decide(Double(i),scene:nil,changed:false) }
            check(p.target == oldCrop,"empty pointer target cannot reframe")
            p.pointer(CGPoint(x:1900,y:600),at:4.5)
            p.pointer(focus,at:4.8)
            for i in 5...7 { p.decide(Double(i),scene:nil,changed:false,pointedWindow:5) }
            check(p.target == oldCrop,"pointer needs three elapsed seconds on the same window")
            p.decide(8,scene:nil,changed:false,pointedWindow:5)
            check(p.target.minX == 1070 && p.target.size == oldCrop.size,"stable meaningful target pans the minimum without zooming")
            check(p.pointerPan(CGPoint(x:10,y:600)).minX == 0,"pointer cannot move crop off-screen")
            check(p.pointerPan(CGPoint(x:1700,y:800)) == oldCrop,"pointer in center band leaves crop alone")
            let pixelSource = CGSize(width:3840,height:2160)
            func snap(_ w:CGFloat) -> CGFloat { p.snappedCorner(CGRect(x:0,y:0,width:w,height:w*9/16),
                base:CGRect(x:0,y:0,width:1900,height:1900*9/16),pixels:pixelSource).width }
            check(snap(1700)==1680 && snap(1823)==1824 && snap(1824)==1920 && snap(1911)==1920 && snap(2016)==1920 && snap(2017)==2016,"manual width settles on HD when near it, else on a multiple of 48")
            var aCrop = Framing(pixelSource)
            aCrop.setCrop(CGRect(x:600,y:300,width:1600,height:900))
            let center = CGPoint(x:pixelSource.width/2,y:pixelSource.height/2), oldZoom = aCrop.zoomFactor
            aCrop.change(.cinema)
            check(abs(aCrop.zoomFactor-oldZoom)<1e-8 && abs(aCrop.crop.midX-center.x)<1e-6 && abs(aCrop.crop.midY-center.y)<1e-6,"a new shape lands in the middle of the screen and keeps the zoom")
            let priorRaster = a.resolution
            let priorCrop = a.framing.crop
            let select = NSMenuItem(); select.tag = 119; select.representedObject = Resolution.uhd.rawValue
            a.command(select)
            check(a.resolution == .uhd && a.framing.crop == priorCrop,"output raster changes without crop reset")
            a.resolution = priorRaster
        }
        group("Small / Large • visible frame, aspect and inset") {
            for w:CGFloat in [1440,1920,2560,3840] {
                let visible = CGRect(x:-w+56,y:44,width:w,height:900)
                for format in Format.allCases {
                    for mode in PreviewSize.allCases {
                        let box = mode.frame(in:visible,ratio:format.ratio)
                        check(box.width == (mode == .small ? 240 : 480)*(format.upright ? 2.0/3 : 1) && box.height <= visible.height,"fixed HD preview width")
                        check(abs(box.width/box.height-format.ratio) < 1e-8,"preview ratio")
                        check(box.maxX == visible.maxX-16 && box.minY == visible.minY+16,"preview inset")
                    }
                }
            }
        }
        group("External display startup, hot-plug, mirror, preference and loss") {
            var r = Route(source:"work",projector:nil)
            var plan = OutputPlan()
            check(r.reconcile(["work","room"]) && r.projector == "room","launch with one extended output")
            check(plan.mode(projector:r.projector != nil) == .projector,"fullscreen route")
            check(r.reconcile(["work"]) && r.projector == nil && plan.mode(projector:false) == .previewOnly,"disconnect to preview")
            check(r.reconcile(["room","work"]) && r.projector == "room" && r.source == "work","hot-plug reversed order")
            check(r.reconcile(["room","work"],mirrored:["room","work"]) && r.projector == nil,"mirror not eligible")
            check(r.reconcile(["room","work"]) && r.projector == "room","extended restored")
            check(r.reconcile(["room","work","third"]) && r.projector == "room","preserve selection")
            check(r.reconcile(["third","work"]) && r.projector == nil,"no retarget on selected projector loss")
            check(r.reconcile(["third","work"]) && r.projector == nil,"stay preview-only on repeated change notifications")
            var many = Route(source:"work",projector:nil)
            check(many.reconcile(["work","third","room"]) && many.projector == nil,"require choice with several outputs")
            var known = Route(source:"work",projector:nil,preferred:"room")
            check(known.reconcile(["third","work","room"]) && known.projector == "room","remembered choice")
            plan.wantsOBS = true
            check(plan.mode(projector:false) == .obs && plan.mode(projector:true) == .projector,"OBS preference separate from projection")
            for size in [CGSize(width:1920,height:1080),CGSize(width:1280,height:720),CGSize(width:1024,height:768),CGSize(width:3440,height:1440),CGSize(width:4096,height:2160)] {
                for f in Format.allCases {
                    let fitted = fit(size,f.ratio)
                    check(abs(fitted.width/fitted.height-f.ratio)<1e-7 && fitted.width<=size.width+1e-7 && fitted.height<=size.height+1e-7 && (abs(fitted.width-size.width)<1e-7 || abs(fitted.height-size.height)<1e-7),"aspect-fit target")
                }
            }
        }
        group("Guide eligibility and pixel-aligned edges during pan and zoom") {
            for mask in 0..<16 {
                let show = CropGuide.eligible(blank:mask&1>0,mirror:mask&2>0,active:mask&4>0,excluded:mask&8>0)
                check(show == (mask == 12),"outline gate")
            }
            for format in Format.allCases {
                for scale:CGFloat in [1,2] {
                    let size = CGSize(width:1440,height:900)
                    let pixels = CGSize(width:size.width*scale,height:size.height*scale)
                    var f = Framing(size,format)
                    for (index,step) in [Step.plus,.right,.down,.plus,.left,.up,.minus].enumerated() {
                        _ = f.move(step,at:Double(index))
                        for k in 0...18 {
                            f.advance(Double(index)+Double(k)*Framing.duration/18)
                            let rect = CropGuide.localRect(f.crop,screen:size,pixels:pixels)
                            let points = [rect.minX,rect.maxX,rect.minY,rect.maxY]
                            let wanted = [f.crop.minX,f.crop.maxX,size.height-f.crop.maxY,size.height-f.crop.minY]
                            let ok = zip(points,wanted).allSatisfy { a,b in
                                abs(a*scale-(a*scale).rounded()) < 1e-7 && abs((a-b)*scale) <= 0.5000001
                            }
                            check(ok,"pixel edge within half a backing pixel of renderer")
                        }
                    }
                }
            }
        }
        group("Display routing and source safety") {
            var r = Route(source:"desk",projector:"projector")
            check(r.reconcile(["desk","projector"]) && r.projector == "projector","dual")
            check(r.reconcile(["desk"]) && r.projector == nil,"projector removal")
            check(r.reconcile(["desk","second"]) && r.projector == "second","new extended display")
            r.projector = nil
            r.preferWindow = true
            check(r.reconcile(["desk","second"]) && r.projector == nil,"explicit window choice")
            check(!r.reconcile(["projector"]) && r.source == "desk","source removal")
            r.projector = "desk"
            check(r.reconcile(["desk"]) && r.projector == nil,"same display forbidden")
            let q = sourcePoint(.init(x:-1234,y:500),screen:CGRect(x:-1440,y:100,width:1440,height:900))
            check(q == CGPoint(x:206,y:500),"offset display coordinates")
        }
        group("9:20 • portrait shape: stages, movement, bounds and the way back") { self.portrait() }
        for format in [Format.wide,.cinema] {
            group("\(format.title) • zoom stages, smart zoom, holds and edge cuts") { self.presets(format) }
            group("\(format.title) • easing, limits, retargeting, availability") { self.motion(format) }
            for s in [CGSize(width:1440,height:900),CGSize(width:1920,height:1080),CGSize(width:3840,height:2160)] {
                group("\(format.title) • \(Int(s.width)) pt • intent, typing, manual hold, bounds") {
                    self.intent(s,format)
                }
            }
        }
        group("External output switch and session intent") {
            var r = Route(source:"desk",projector:nil)
            let plan = OutputPlan()
            check(r.externalEnabled && r.reconcile(["desk","room"]) && r.activeProjector == "room","starts enabled")
            r.enableExternal(false,connected:["desk","room"])
            check(r.activeProjector == nil && r.source == "desk" && plan.mode(projector:r.activeProjector != nil) == .previewOnly,"off keeps source")
            for devices in [["desk"],["room","desk"],["desk","room","third"],["desk"],["desk","new"]] {
                check(r.reconcile(devices) && !r.externalEnabled && r.activeProjector == nil && r.source == "desk","Off survives hot-plug")
            }
            r.enableExternal(true,connected:["desk","new"])
            check(r.activeProjector == "new" && r.source == "desk","restore latest device")
            check(r.reconcile(["desk"]) && r.activeProjector == nil,"disconnect")
            r.enableExternal(false,connected:["desk"])
            r.enableExternal(true,connected:["desk"])
            check(r.activeProjector == nil && r.reconcile(["desk","room"]) && r.activeProjector == "room","armed on next plug")
            r.enableExternal(false,connected:["desk","room"])
            _ = r.reconcile(["desk","room"],mirrored:["room","desk"])
            r.enableExternal(true,connected:["desk","room"],mirrored:["room","desk"])
            check(r.activeProjector == nil,"mirror refused after toggle")
            var delayed = Route(source:"desk",projector:"room")
            delayed.enableExternal(false,connected:["desk","room"])
            delayed.enableExternal(true,connected:["desk","room"],mirrored:["desk","room"])
            check(delayed.activeProjector == nil,"recheck mirror on enable before notification")
            let menu = a.status.menu!
            a.menuNeedsUpdate(menu)
            let source = a.route.source, preview = a.preview.frame, crop = a.framing.crop
            check(a.route.externalEnabled && menu.item(withTag:117) == nil,"armed by default, hidden absent an eligible external display")
            let external = NSMenuItem()
            external.tag = 117
            for _ in 0..<2 {
                a.command(external)
                a.menuNeedsUpdate(menu)
                check(menu.item(withTag:117) == nil && a.route.externalEnabled &&
                      a.route.source == source && a.preview.frame == preview &&
                      a.framing.crop == crop && a.stream == nil && a.preview.isVisible,"disabled external command retains preference, preview and crop")
            }
        }
        group("Release-only AppKit actions • 449/450 ms, long hold, disabled, cancellation and keyboard tap") { self.presses(a) }
        group("App controls, clean output and window fallback") {
            check(a.stream == nil && a.destination == nil && a.output == nil && a.audience == nil && !a.guide.visible,"preview-only launch")
            a.draw(CACurrentMediaTime())
            let obs = NSMenuItem()
            obs.tag = 115
            a.command(obs)
            check(a.obsVisible && a.output.styleMask.contains(.resizable),"OBS opt-in")
            check(a.audience.subviews.isEmpty && a.monitor.subviews.contains(a.controls),"controls isolated")
            check(a.preview.isVisible && abs(a.preview.frame.width-240)<1,"preview scale")
            lines.append("No global key registration during synthetic tests. Exercising the actual shortcut callback.")
            let initialDecisions = a.framing.decisions
            a.keys.callback?(.minus)
            check(a.framing.auto && a.framing.decisions == initialDecisions,"blocked shortcut preserves Auto")
            a.performAction(.preview)
            check(!a.preview.isVisible && a.output.isVisible,"preview hidden independently")
            a.performAction(.preview)
            (a.controls.arrangedSubviews.last as? NSButton)?.performClick(nil)
            a.framing.advance(CACurrentMediaTime()+1)
            check(!a.framing.auto && a.framing.zoomFactor>1,"actual preview + action")
            let original = a.framing.crop
            a.route.projector = "simulated-disconnected"
            a.screensChanged()
            check(a.destination == nil && a.output.isVisible && a.framing.crop == original,"simulated unplug through screen handler")
            a.performAction(.blank)
            check(a.framing.blank,"blank shortcut action")
            a.performAction(.blank)
            a.performAction(.reset)
            a.performAction(.auto)
            check(a.framing.auto && a.framing.zoomFactor == 1,"reset and resume")
            let initial = a.output.frame
            a.output.setFrame(CGRect(x:initial.minX,y:initial.minY,width:640,height:444),display:true)
            a.draw(CACurrentMediaTime())
            check(a.output.frame.width == 640 && a.audience.drawableSize.width == 640*a.output.backingScaleFactor,"actual backing resize")
            let viewer = NSMenuItem()
            viewer.tag = 114
            a.framing.usePixels(true)
            a.draw(CACurrentMediaTime())
            let native = a.framing.crop, raster = a.plan.viewport
            a.command(viewer)
            a.draw(CACurrentMediaTime())
            check(a.audience == nil && a.output == nil && a.plan.viewport == raster && a.framing.crop == native,"hidden 1:1 retains OBS backing geometry")
            a.screensChanged()
            check(a.output == nil && a.framing.crop == native,"no accidental duplicate on no-projector refresh")
            a.framing.reset()
            a.framing.setAuto(true)
            a.command(obs)
            a.output.setFrame(initial,display:true)
            a.menuNeedsUpdate(a.status.menu!)
            check(a.status.menu!.items.count > 15,"working menu")
        }
        group("Metal readback • 2880×1800 one-pixel grille and small math/code") { self.pixels(a.gpu) }
        a.gpu.accept(a.patternFrame)
        a.gpu.completed = { [weak self] sent,shown in
            if shown > sent, let self, sent > self.beginTime+0.6 {
                self.timings.append((sent,shown))
            }
        }
        beginTime = CACurrentMediaTime()
        lines.append("Running Metal completion benchmark…")
        save()
    }
    func step(_ a: App,_ now: Double) {
        guard !finished,now-beginTime > 5.7 else { return }
        finished = true
        let elapsed = timings.count > 1 ? timings.last!.1-timings.first!.1 : 0
        lines.append("Synthetic source \(a.source!.pixels) • audience drawable \(a.audience.drawableSize) • preview \(a.monitor.drawableSize)")
        check(timings.count > 10 && elapsed > 0,"Metal completion timestamps")
        if elapsed > 0 {
            let ms = timings.map { ($0.1-$0.0)*1000 }.sorted()
            lines.append(String(format:"%d GPU completions over %.3f s, %.2f fps • synthetic draw-start to command completion median %.2f ms, p95 %.2f ms",ms.count,elapsed,Double(ms.count-1)/elapsed,ms[ms.count/2],ms[Int(Double(ms.count)*0.95)]))
        }
        lines.append("RESULT \(checks-failures)/\(checks) passed, \(failures) failures")
        save()
        NSApp.terminate(nil)
    }
    private func presets(_ format:Format) {
        let size = CGSize(width:1440,height:900), wide = fit(size,format.ratio)
        let near3 = 3.0, close = 1.5, mid = 1.2, d = Framing.duration
        func near(_ x:CGFloat,_ y:CGFloat) -> Bool { abs(x-y)<1e-8 }
        var f = Framing(size,format)
        check(f.stages == [960,1200,1440],"stages of a source narrower than HD")
        for (start,up,down) in [(1.0,mid,0.0),(1.15,mid,1.0),(mid-0.00001,mid,1.0),(mid,close,1.0),
                                (mid+0.00001,close,mid),(1.35,close,mid),(close,0.0,mid),(near3,0.0,close)] {
            for (step,expected) in [(Step.plus,up),(.minus,down)] {
                f.reset()
                f.move(zoom:start,at:0)
                f.advance(1)
                let original = f.crop
                let accepted = f.move(step,at:2)
                f.advance(3.5)
                check(expected == 0 ? !accepted && f.crop == original : accepted && near(f.zoomFactor,expected),"nearest strictly farther stage")
            }
        }
        for step in [Step.plus,.minus] {
            f.reset()
            if step == .minus { f.move(zoom:3,at:0); f.advance(1) }
            let old = f.zoomFactor, end:Double = step == .plus ? close : 1, n = f.decisions
            check(f.move(step,at:2,held:true) && f.decisions == n+1 && near(wide.width/f.target.width,end),"hold chooses a single endpoint")
            for i in 0...48 {
                let u = Double(i)/48
                f.advance(2+u*Framing.duration(step))
                let progress = Framing.ease(u)
                check(near(f.zoomFactor,old*pow(end/old,progress)) && f.decisions == n+1,"one continuous held zoom")
            }
            check(!f.canMove(step) && f.crop == f.target && near(f.zoomFactor,end),"held zoom ends at limit")
        }
        for step in [Step.left,.up,.down,.right] {
            f.reset()
            f.move(.plus,at:1)
            f.advance(1+d*0.48)
            let before = f.crop
            check(f.move(step,at:1+d*0.48,held:true),"to the edge while zooming")
            check(f.crop == before,"it starts from where the frame is")
            let a = f.target
            let expected = step == .left ? a.minX : step == .right ? size.width-a.maxX :
                           step == .up ? a.minY : size.height-a.maxY
            check(near(expected,0) && a.size == before.size,"exact edge and zoom on interrupted cut")
            check(step.pan.x == 0 ? a.midX == before.midX : a.midY == before.midY,"perpendicular center")
            f.advance(4)
            check(a == f.crop && !f.move(step,at:5,held:true),"no stale glide after cut")
        }
        for step in [Step.plus,.minus,.up] {
            f.reset()
            f.sourceScale = 2
            f.usePixels(true)
            let src = CGSize(width:2880,height:1800), dst = CGSize(width:1920,height:1080)
            f.align(sourcePixels:src,destination:dst)
            check(f.oneToOne && near(f.zoomFactor,close),"1:1 at HD width")
            let before = f.crop
            f.move(step,at:1,held:step == .up)
            f.advance(2.5)
            f.align(sourcePixels:src,destination:dst)
            if step == .up {
                check(f.oneToOne && f.crop.size == before.size && f.crop.minY == 0,"held native pan keeps exact 1:1")
            } else {
                check(!f.oneToOne && near(f.zoomFactor,step == .plus ? 2 : mid),"native zoom exits to the next stage")
            }
        }
        f = Framing(size,format)
        for i in 0...2 { f.caret(Caret(box:CGRect(x:670+i,y:570,width:1,height:19),index:i,pid:3),at:Double(i)/10) }
        f.advance(2)
        check(f.lastCue == "Typing" && !f.stages.contains(where:{near(f.crop.width,$0)}),"auto zoom remains continuous")
        check(f.zoomFactor > close,"typing goes closer than the stages")
        f.move(.minus,at:3)
        f.advance(4.5)
        check(near(f.zoomFactor,close),"tap after automatic zoom")
    }

    // Synthetic events go directly to the test controls. Nothing is posted to
    // the system or to a real user's input queue.
    private func presses(_ app:App) {
        let real = app.framing!
        defer { app.framing = real; app.refreshControls(); app.draw(CACurrentMediaTime()) }
        let t = CACurrentMediaTime()
        func prepare(_ zoom:Double = 1) {
            app.framing = Framing(app.source!.frame.size)
            if zoom>1 { app.framing.move(zoom:zoom,at:0); app.framing.advance(1) }
            app.draw(CACurrentMediaTime())
            app.monitor.layoutSubtreeIfNeeded()
        }
        func event(_ b:LecturePad,_ type:NSEvent.EventType,_ dt:Double,inside:Bool = true) -> NSEvent {
            let pos = b.convert(CGPoint(x:inside ? b.bounds.midX : -3,y:b.bounds.midY),to:nil)
            return NSEvent.mouseEvent(with:type,location:pos,modifierFlags:[],timestamp:t+dt,
                                      windowNumber:app.preview.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        func settle() {
            app.framing.advance(CACurrentMediaTime()+2)
            app.draw(CACurrentMediaTime())
        }
        check(app.pads.count == 6,"six real pads")
        for b in app.pads {
            let step = Action(rawValue:b.tag)!.step!
            let initial = step == .plus ? 1.0 : step == .minus ? 3.0 : sqrt(3.0)
            prepare(initial)
            let hit = b.convert(CGPoint(x:b.bounds.midX,y:b.bounds.midY),to:nil)
            check(app.monitor.hitTest(hit) === b && !b.mouseDownCanMoveWindow,"press targets the pad, never a window drag")
            for duration in [0.1,0.449,0.450,1.6] {
                prepare(initial)
                let old = app.framing.crop, count = app.framing.decisions
                b.mouseDown(with:event(b,.leftMouseDown,0))
                b.mouseDragged(with:event(b,.leftMouseDragged,duration*0.95))
                check(b.isTrackingPress && app.framing.crop == old && app.framing.target == old && count == app.framing.decisions,"no effect before release")
                b.mouseUp(with:event(b,.leftMouseUp,duration))
                b.mouseUp(with:event(b,.leftMouseUp,duration+0.1))
                check(!b.isTrackingPress && app.framing.decisions == count+1,"exactly one release action")
                let held = duration >= 0.450
                if held && !step.isZoom {
                    let r = app.framing.target
                    let gap = step == .left ? r.minX : step == .right ? app.framing.size.width-r.maxX :
                              step == .up ? r.minY : app.framing.size.height-r.maxY
                    check(abs(gap)<1e-7 && !b.isEnabled && app.framing.crop == old && r.size == old.size,"a held arrow glides to the edge after release")
                    check(step.pan.x == 0 ? r.midX == old.midX : r.midY == old.midY,"edge perpendicular center unchanged")
                } else {
                    check(app.framing.crop == old && app.framing.target != old,"tap or held zoom starts eased")
                }
                settle()
                if step.isZoom {
                    let s = app.framing.stages
                    let target = step == .plus ? (held ? s[0] : s[s.count-2]) :
                        (held ? s[s.count-1] : s.first { $0 > old.width+1e-7 } ?? 0)
                    check(abs(app.framing.crop.width-target)<1e-7,"tap vs hold zoom threshold")
                } else if !held {
                    check(abs(app.framing.crop.midX-old.midX-step.pan.x*(app.framing.size.width-old.width)/3)<1e-7 &&
                          abs(app.framing.crop.midY-old.midY-step.pan.y*(app.framing.size.height-old.height)/3)<1e-7,"third of travel")
                }
                if held {
                    let final = app.framing.crop
                    b.mouseDown(with:event(b,.leftMouseDown,2))
                    b.mouseUp(with:event(b,.leftMouseUp,3))
                    check(!b.isEnabled && app.framing.target == final && app.framing.decisions == count+1,"disabled hold rejected")
                }
            }
            for cancel in 0...4 {
                prepare(initial)
                let before = app.framing.crop, n = app.framing.decisions
                b.mouseDown(with:event(b,.leftMouseDown,0))
                if cancel == 1 { b.mouseDragged(with:event(b,.leftMouseDragged,0.50,inside:false)) }
                if cancel == 2 { b.cancelOperation(nil) }
                if cancel == 3 { app.performAction(.preview); app.performAction(.preview) }
                if cancel == 4 { app.performAction(.blank); app.performAction(.blank) }
                b.mouseUp(with:event(b,.leftMouseUp,0.9,inside:cancel != 0))
                check(app.framing.decisions == n && app.framing.target == before && !b.isTrackingPress,"cancel, drag-out, hide or release outside")
            }
        }
        prepare()
        let s = app.framing.stages
        let taps: [(Action,CGFloat)] = s.dropLast().reversed().map { (Action.plus,$0) }+s.dropFirst().map { (Action.minus,$0) }
        for (step,width) in taps {
            app.keys.callback?(step)
            settle()
            check(abs(app.framing.crop.width-width)<1e-7,"keyboard tap stage")
        }
    }

    private func portrait() {
        check(Format.allCases.map(\.title) == ["16:9","20:9","9:20","9:16"] && Format.allCases.allSatisfy { Format(rawValue:$0.rawValue) == $0 } && Format.portrait.rawValue != Format.matchDisplayTag,"four shapes, each found again by its number")
        check(Resolution.hd.dimensions(.portrait) == (864,1920) && Resolution.uhd.dimensions(.portrait) == (1728,3840) && Resolution.hd.dimensions(.tall) == (1080,1920) && Resolution.uhd.dimensions(.tall) == (2160,3840),"the cinema and the 16:9 picture on their side")
        for shape in [Format.portrait,.tall] {
        for size in [CGSize(width:1440,height:900),CGSize(width:1920,height:1080),CGSize(width:3840,height:2160)] {
            var f = Framing(size)
            f.change(shape)
            let first = f.crop, start = min(1080,(size.height/120).rounded(.down)*120)
            func inside(_ r:CGRect) -> Bool {
                r.minX >= -1e-7 && r.minY >= -1e-7 && r.maxX <= size.width+1e-7 && r.maxY <= size.height+1e-7 && abs(r.width/r.height-shape.ratio) < 1e-9
            }
            check(abs(first.midX-size.width/2) < 1e-6 && abs(first.midY-size.height/2) < 1e-6,"in the middle of the screen")
            check(inside(first) && abs(first.height-start) < 1e-7,"1080 high at the start, or the largest multiple of 120")
            let heights = f.stages.map { $0/shape.ratio }
            func even(_ h:CGFloat) -> Bool { let n: CGFloat = h/120; return abs(n-n.rounded()) < 1e-7 }
            var ordered = abs(heights[heights.count-1]-size.height) < 1e-7
            for k in 1..<heights.count { ordered = ordered && heights[k-1] < heights[k] && even(heights[k-1]) }
            check(ordered && abs(heights[2]-start) < 1e-7,"the stages are multiples of 120 high, and the whole screen: \(heights)")
            for d in stride(from:CGFloat(-300),through:260,by:13) {
                let r = f.snappedCorner(f.cornerCrop(from:first,delta:CGPoint(x:0,y:d)),base:first,pixels:size)
                check(inside(r) && (even(r.height) || abs(r.height-size.height) < 1e-7),"the corner handle lands on multiples of 120")
            }
            check(f.canMove(.left) && f.canMove(.right) && f.canMove(.plus) && f.canMove(.minus) == (start < size.height),"it moves sideways and closer")
            var t = 1.0
            for step in [Step.left,.left,.left,.plus,.up,.right,.right,.right,.plus,.down,.minus,.minus] {
                _ = f.move(step,at:t)
                for k in 1...10 { f.advance(t+Double(k)/10); check(inside(f.crop),"always whole and on the screen") }
                t += 1
            }
            let wide = f.cornerCrop(from:f.crop,delta:CGPoint(x:-20,y:-44))
            check(inside(wide),"the corner handle keeps the shape")
            f.change(.wide)
            check(abs(f.crop.width/f.crop.height-16.0/9) < 1e-9 && f.crop.maxX <= size.width+1e-7 && f.crop.maxY <= size.height+1e-7,"and back to 16:9")
            f.change(.portrait); let high = f.crop.height; f.change(.tall)
            check(abs(f.crop.height-high) < 1e-7,"from one upright shape to the other the height stays")
        }
        }
        let slide = CGRect(x:0,y:0,width:864,height:1920), logo = Renderer.logoBox(in:slide)
        check(slide.contains(logo) && logo.width == Renderer.logoBox(in:CGRect(x:0,y:0,width:1920,height:864)).width,"the watermark is as large as in the other shapes")
    }
    private func motion(_ format: Format) {
        let size = CGSize(width:1440,height:900)
        let wide = fit(size,format.ratio), d = Framing.duration
        func close(_ a: Double,_ b: Double) -> Bool { abs(a-b)<1e-7 }
        func inside(_ r: CGRect) -> Bool {
            r.minX >= -1e-7 && r.minY >= -1e-7 && r.maxX<=size.width+1e-7 &&
            r.maxY<=size.height+1e-7 && close(r.width/r.height,format.ratio)
        }
        var f = Framing(size,format)
        check(!f.canMove(.left) && !f.canMove(.right) && f.canMove(.up) && f.canMove(.down),"wide residual vertical travel")
        check(!f.move(.minus,at:0) && f.auto && f.decisions==0,"disabled zoom leaves Auto armed")
        check(f.move(.plus,at:1),"start zoom")
        for fraction in [0.0001,0.1,0.25,0.5,0.75,0.9,0.9999,1] {
            f.advance(1+fraction*d)
            let expected = pow(1.2,Framing.ease(fraction))
            check(close(f.zoomFactor,expected) && close(f.crop.midX,wide.midX) && close(f.crop.midY,wide.midY),"smooth S log zoom and center")
        }
        check(f.crop == f.target,"zoom terminal exactly equals target")
        for (step,opposite) in [(Step.left,Step.right),(.right,.left),(.up,.down),(.down,.up)] {
            f.reset()
            f.move(zoom:2.31,at:0)
            f.advance(1)
            var time = 2.0, count = 0, lastDistance = 0.0
            let axis = step == .left || step == .right
            let requested = axis ? f.travel.width : f.travel.height
            while f.canMove(step) && count < 20 {
                let old = f.crop
                check(f.move(step,at:time),"pan accepted")
                let end = f.target
                lastDistance = hypot(end.minX-old.minX,end.minY-old.minY)
                check(lastDistance>0 && lastDistance <= requested+1e-7,"no overshoot")
                for frac in [0.1,0.25,0.5,0.75,0.9,1] {
                    f.advance(time+frac*d)
                    let p = Framing.ease(frac)
                    check(inside(f.crop) && close(f.crop.minX,old.minX+(end.minX-old.minX)*p) &&
                          close(f.crop.minY,old.minY+(end.minY-old.minY)*p),"pan as through a thick liquid")
                }
                check(f.crop == end,"pan terminal")
                count += 1
                time += 1
            }
            let limit = f.crop, n = f.decisions
            let edge = step == .left ? limit.minX : step == .right ? size.width-limit.maxX :
                       step == .up ? limit.minY : size.height-limit.maxY
            check(close(edge,0) && lastDistance < requested-0.0001 && count>1,"partial step to \(step) edge")
            for _ in 0..<8 { _ = f.move(step,at:time) }
            check(!f.canMove(step) && f.canMove(opposite) && f.crop == limit && f.target == limit && f.decisions == n,"edge repeats ignored")
            check(f.move(opposite,at:time) && f.canMove(step),"opposite re-enables")
        }
        f.reset()
        var time = 1.0
        for step in [Step.plus,.minus] {
            var count = 0
            while f.canMove(step) && count < 12 {
                let old = f.zoomFactor
                f.move(step,at:time)
                let end = wide.width/f.target.width
                let d = Framing.duration(step)
                f.advance(time+d/2)
                check(close(f.zoomFactor,old*pow(end/old,Framing.ease(0.5))) && inside(f.crop),"even on a logarithmic scale")
                f.advance(time+d)
                check(f.crop == f.target && inside(f.crop) && close(f.zoomFactor,end),"zoom ends without drift")
                time += 1
                count += 1
            }
            let end = f.crop, n = f.decisions
            for _ in 0..<8 { _ = f.move(step,at:time) }
            check(count == 2 && close(f.zoomFactor,step == .plus ? 1.5 : 1) && f.crop == end && n == f.decisions,"exact zoom bound, repeats ignored")
            check(!f.canMove(step) && f.canMove(step == .plus ? .minus : .plus),"zoom availability")
        }
        // Sub-point remainders used to be swallowed by a one-point threshold.
        f.reset()
        f.move(zoom:3,at:0)
        f.advance(1)
        f.move(x:1-0.125/f.crop.width,at:2)
        f.advance(3)
        check(close(size.width-f.crop.maxX,0.125) && f.canMove(.right),"fractional remainder")
        f.move(.right,at:4)
        f.advance(5)
        check(close(f.crop.maxX,size.width) && !f.canMove(.right),"final eighth point")
        for step in [Step.right,.plus] {
            f.reset()
            f.move(zoom:step == .plus ? 1.15 : 2,at:0)
            f.advance(1)
            f.move(step,at:2)
            let t = 2+d*0.39, eps = 0.000001
            func coord(_ s:Framing) -> Double { step == .right ? s.crop.midX : log(s.zoomFactor) }
            f.advance(t-eps)
            let left = coord(f)
            f.advance(t)
            let middle = coord(f), pivot = f.crop
            check(f.move(step,at:t) && f.crop == pivot,"continuous retarget")
            f.advance(t+eps)
            let right = coord(f)
            check(abs((right-middle)/(middle-left)-1)<0.001,"retarget velocity preserved")
            var prev = coord(f)
            for i in 1...50 {
                f.advance(t+d*Double(i)/50)
                check(inside(f.crop) && coord(f)>=prev-1e-9,"monotone retarget")
                prev = coord(f)
            }
            check(f.crop == f.target,"exact retarget end")
        }
        f.reset()
        f.move(zoom:2,at:0)
        f.advance(1)
        f.move(.left,at:2)
        f.advance(2.1)
        let turn = f.crop
        f.move(.right,at:2.1)
        check(f.crop == turn && f.target.midX > turn.midX,"reversal from visible position")
        f.advance(2.2)
        check(f.crop.midX > turn.midX && f.crop.midX < f.target.midX,"reversal no bounce")
        f.setBlank(true)
        check(Step.allCases.allSatisfy { !f.canMove($0) },"blank disables movement")
        f.setBlank(false)
        f.reset()
        f.usePixels(true)
        let backing = CGSize(width:2880,height:1800), small = CGSize(width:700,height:400)
        f.align(sourcePixels:backing,destination:small)
        check(f.zoomFactor>3 && !f.canMove(.plus) && f.canMove(.minus) && f.oneToOne,"1:1 beyond Fit cap")
        let width = f.crop.width
        f.move(.left,at:1)
        f.advance(2)
        f.align(sourcePixels:backing,destination:small)
        check(f.oneToOne && f.crop.width == width && f.crop.minX*2 == (f.crop.minX*2).rounded(),"1:1 snapped pan")
        f.move(.minus,at:3)
        f.advance(4.5)
        check(!f.oneToOne && close(f.zoomFactor,1.5),"leave native mode toward Fit")
        f.reset()
        f.setAuto(true)
        for i in 0...2 {
            f.caret(Caret(box:CGRect(x:700+i,y:530,width:1,height:18),index:i,pid:1),at:Double(i)/10)
        }
        let automatic = f.target
        f.advance(0.2+Framing.automaticZoomDuration/2)
        check(f.lastCue == "Typing" && close(f.crop.width,wide.width*pow(automatic.width/wide.width,Framing.ease(0.5))),"automatic mid-zoom")
        f.advance(0.2+Framing.automaticZoomDuration)
        check(f.crop == automatic && inside(f.crop),"automatic exact end")
    }


    private func intent(_ size: CGSize,_ format: Format) {
        var f = Framing(size,format)
        let w = size.width,h = size.height, wide = f.crop
        let ts = { (i: Int) in Double(i)/60 }
        func loop(_ start: Double,_ center: CGPoint,_ radius: Double = 27) {
            for i in 0...108 {
                let angle = ts(i)*2*Double.pi/0.72
                f.pointer(CGPoint(x:center.x+radius*cos(angle),y:center.y+radius*sin(angle)),at:start+ts(i))
                f.advance(start+ts(i))
            }
        }
        let spot = CGPoint(x:w*0.78,y:h*0.55)
        for i in 0...45 { f.pointer(.init(x:w*0.45,y:h/2),at:ts(i)) }
        for i in 0...24 { f.pointer(.init(x:w*Double(i)/24,y:h/2),at:1+ts(i)) }
        check(f.target == wide && f.decisions == 0,"fast crossing")
        loop(2,spot)
        check(f.zoomFactor>1.1 && f.crop.contains(spot) && f.crop.midX>wide.midX,"circle zoom and pan")
        let once = f.decisions
        for i in 0...24 { f.pointer(.init(x:w*Double(i)/24,y:h*0.9),at:4+ts(i)); f.advance(4+ts(i)) }
        check(f.decisions == once,"fast crossing when already zoomed")
        loop(5,spot)
        check(once == f.decisions,"no repeated zoom")
        f.move(x:-0.18,zoom:1.2,at:7)
        f.advance(8)
        let held = f.crop
        loop(9,.init(x:120,y:120))
        for i in 0...10 { f.caret(Caret(box:CGRect(x:20+i,y:60,width:1,height:20),index:i,pid:1),at:11+ts(i)) }
        check(!f.auto && f.target == held && f.crop == held,"manual remains fixed")
        f.setAuto(true)
        f.autoZoom = false
        loop(12,.init(x:40,y:40))
        check(abs(f.crop.width-held.width)<0.01 && f.crop.minX<1,"pan only")
        f.reset()
        f.setAuto(true)
        f.autoZoom = true
        f.pointer(.init(x:100,y:100),at:15)
        for i in 1...150 { f.pointer(spot,at:15+ts(i)); f.advance(15+ts(i)) }
        check(f.zoomFactor > 1,"sustained point")
        f.reset()
        f.setAuto(true)
        let line = h*0.62
        func edit(_ i: Int,_ y: CGFloat,_ t: Double) {
            f.caret(Caret(box:CGRect(x:w*0.50+CGFloat(i%14)*5,y:y-9,width:1,height:18),index:i,pid:1),at:t)
            f.advance(t)
        }
        let before = f.decisions
        for i in 0...13 { edit(i,line,19+0.1*Double(i)) }
        f.advance(21.01)
        check(f.lastCue == "Typing" && f.zoomFactor > 1 && abs((line-f.crop.minY)/f.crop.height-0.775)<0.001,"typing anchor")
        check(f.decisions == before+1,"burst stability")
        edit(14,line+18,21.05)
        check(f.decisions == before+1,"single wrap hysteresis")
        let typing = f.crop
        loop(21.1,.init(x:95,y:95))
        f.advance(23)
        check(f.crop != typing && f.lastCue == "Gesture","pointer after typing")
        f.setBlank(true)
        let freeze = f.crop
        for i in 0...13 { edit(i,line,24+0.1*Double(i)) }
        loop(26,spot)
        check(f.crop == freeze && f.target == freeze,"blank overrides both")
        f.setBlank(false)
        let denied = CaretReader.read(pid:1,display:wide,size:size,trusted:false)
        f.caret(denied,at:28)
        f.caret(nil,at:29)
        check(denied == nil && f.target == freeze && f.auto,"AX denied / unavailable")
        loop(30,spot)
        check(f.crop.contains(spot),"pointer fallback")
        f.move(x:10,y:10,zoom:20,at:33)
        for i in 0...60 {
            f.advance(33+ts(i))
            check(f.crop.minX >= -0.001 && f.crop.minY >= -0.001 && f.crop.maxX<=w+0.001 && f.crop.maxY<=h+0.001 &&
                  abs(f.crop.width/f.crop.height-format.ratio)<0.0001 && f.zoomFactor<=3.0001,"clamped glide")
        }
        check(abs(f.zoomFactor-3)<0.001,"cap")
        f.reset()
        f.setAuto(true)
        for i in 0...3 { edit(i,h-12,35+Double(i)/10) }
        f.advance(37.01)
        check(abs(f.crop.maxY-h)<0.001,"typing near bottom clamps")
        f.reset()
        f.setAuto(true)
        for i in 0...3 { edit(i,12,37.05+Double(i)/10) }
        f.advance(39.08)
        check(f.crop.minY == 0,"typing near top clamps")
        f.reset()
        f.setAuto(true)
        let base = f.decisions
        for i in 0...35 { edit(i,line-Double(i)*0.008*h,39.1+Double(i)/10) }
        f.advance(44)
        check(f.decisions>base+1 && f.decisions<=base+4 && f.crop.contains(CGPoint(x:w/2,y:line-0.28*h)),"scroll hysteresis")
        f.reset()
        f.setAuto(true)
        f.align(sourcePixels:CGSize(width:w*2,height:h*2),destination:CGSize(width:1920,height:1080))
        f.usePixels(true)
        f.align(sourcePixels:CGSize(width:w*2,height:h*2),destination:CGSize(width:1920,height:1080))
        let starting = f.crop
        f.move(x:0.2,at:46)
        f.advance(47)
        f.align(sourcePixels:CGSize(width:w*2,height:h*2),destination:CGSize(width:1920,height:1080))
        check(f.crop.minX>starting.minX && f.crop.size == starting.size,"locked 1:1 pan")
    }

    private func pixels(_ gpu: Renderer) {
        let source = CGSize(width:2880,height:1800), points = CGSize(width:1440,height:900)
        let b = pattern(source).buffer
        CVPixelBufferLockBaseAddress(b,[])
        let stride = CVPixelBufferGetBytesPerRow(b)
        let ptr = CVPixelBufferGetBaseAddress(b)!
        memset(ptr,255,stride*1800)
        let g = CGContext(data:ptr,width:2880,height:1800,bitsPerComponent:8,bytesPerRow:stride,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:g,flipped:false)
        ("f′(x) = x² + 1   let n = 2" as NSString).draw(at:CGPoint(x:1310,y:820),withAttributes:[
            .font:NSFont.monospacedSystemFont(ofSize:14,weight:.regular),.foregroundColor:NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        for y in 0..<900 {
            let p = ptr.advanced(by:stride*y).assumingMemoryBound(to:UInt32.self)
            for x in 0..<2880 { p[x] = (x+y)%2 == 0 ? 0xff000000 : 0xffffffff }
        }
        let original = Array(UnsafeBufferPointer(start:ptr.assumingMemoryBound(to:UInt8.self),count:stride*1800))
        CVPixelBufferUnlockBaseAddress(b,[])
        gpu.accept(Frame(buffer:b,time:0,pattern:false))
        for format in [Format.wide,.cinema] {
            for w in [1920,1280] {
                let h = w*9/16, dest = CGSize(width:w,height:h)
                var f = Framing(points,format)
                f.align(sourcePixels:source,destination:dest)
                let full = f.crop
                check(format != .wide || full.size == CGSize(width:1440,height:810),"wide backing")
                f.pointer(CGPoint(x:80,y:80),at:0)
                for i in 1...150 { f.pointer(CGPoint(x:700,y:410),at:Double(i)/60); f.advance(Double(i)/60) }
                check(!f.enlarging && f.zoomFactor > 1,"ordinary cue stays within pixel parity")
                f.reset()
                let small = gpu.probe(f,w:w,h:h)
                var sum = 0, count = 0, ink = 0
                for y in (h/2-100)..<(h/2-20) {
                    for x in w/2-100..<w/2+100 {
                        sum += Int(small[4*(w*y+x)])
                        count += 1
                    }
                }
                for y in h/2+8..<h/2+100 {
                    for x in w/2-160..<w/2+160 where small[4*(w*y+x)] < 220 { ink += 1 }
                }
                check(abs(Double(sum)/Double(count)-127.5)<2 && ink>40,"area filter and fine text \(format) \(w)")
                check((small[0] == 0 && small[4] == 0) == (format == .cinema),"Fit letterbox")
                f.usePixels(true)
                f.align(sourcePixels:source,destination:dest)
                for pass in 0...1 {
                    if pass == 1 {
                        f.move(x:0.021,at:1); f.advance(2)
                        f.align(sourcePixels:source,destination:dest)
                    }
                    let crop = pixelCrop(f.crop,source:points,pixels:source)
                    let width = Int(crop.width.rounded()),height = Int(crop.height.rounded())
                    let x = Int(crop.minX.rounded()),y = Int(crop.minY.rounded())
                    check(width<=w && height<=h && abs(Double(width)/Double(height)-format.ratio)<0.00001,"parity ratio")
                    let result = gpu.probe(f,w:w,h:h)
                    let equal = result.withUnsafeBytes { dst in original.withUnsafeBytes { src in
                        for row in 0..<height {
                            let di = ((row+(h-height)/2)*w+(w-width)/2)*4
                            if memcmp(dst.baseAddress!+di,src.baseAddress!+(row+y)*stride+x*4,width*4) != 0 { return false }
                        }
                        return true
                    }}
                    check(equal,"byte exact 1:1 \(format) \(w) pass \(pass)")
                    if format == .wide { check(abs(f.zoomFactor-2880/Double(w))<0.0001,"native parity") }
                }
                f.reset()
                if w == 1920 && format == .wide {
                    f.usePixels(true)
                    f.align(sourcePixels:source,destination:CGSize(width:3200,height:2000))
                    let largeWindow = gpu.probe(f,w:3200,h:2000)
                    check(largeWindow[0] == 0 && largeWindow[4*(190*3200+161)] == 255 && largeWindow[4*(190*3200+162)] == 0,"1:1 matte when destination is larger")
                    f.reset()
                    f.align(sourcePixels:source,destination:dest)
                }
                f.move(zoom:4,at:2)
                f.advance(2.215)
                check(f.zoomFactor>1.1 && f.zoomFactor<2.99,"mid-glide")
                f.advance(3)
                let large = gpu.probe(f,w:w,h:h)
                let row = (h/2-35)*w
                let samples = (0..<100).map { large[4*(row+$0)] }
                check(f.enlarging && samples.min()! < 100 && samples.max()! > 155,"bicubic magnification")
                f.setBlank(true)
                let black = gpu.probe(f,w:320,h:180)
                check(black.enumerated().allSatisfy { $0.offset%4 == 3 || $0.element == 0 },"black readback")
                lines.append("  \(format.title) \(w)×\(h) • 1:1 checked before/after pan, Fit checker mean \(String(format:"%.2f",Double(sum)/Double(count))), \(ink) dark text pixels")
            }
        }
    }
}
