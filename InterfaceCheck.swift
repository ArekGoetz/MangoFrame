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
            if abs(r.width/48-(r.width/48).rounded())>1e-7 || !inside(r) || abs(r.width-draft.width)>96 { snapped = false }
            if r.width<1200 && !near(r.midX,free.midX) { snapped = false }
        }
        expect(snapped,"resize snaps to multiples of 48 pixels around the same centre")

        // Zoom stages: five around HD, fewer where the source has no room above it.
        for (w,h,want) in [(3840,2160,[960,1440,1920,2640,3840]),(2560,1440,[960,1440,1920,2160,2560]),
                           (2056,1329,[960,1440,1920,2056]),(1920,1080,[960,1440,1920]),(1512,982,[960,1200,1512])] {
            var g = Framing(CGSize(width:w,height:h))
            g.startAtHD()
            var t = 1.0, seen = [Int(g.crop.width.rounded())], ok = seen[0] == min(1920,w) && near(g.crop.midX,CGFloat(w)/2)
            func press(_ step:Step) {
                var n = 0
                while g.move(step,at:t), n < 9 {
                    g.advance(t+2); t += 3; n += 1
                    seen.append(Int(g.crop.width.rounded()))
                }
            }
            press(.minus); ok = ok && g.zoomFactor == 1
            seen = [Int(g.crop.width.rounded())]
            press(.plus); ok = ok && seen == want.reversed()
            press(.minus); ok = ok && g.zoomFactor == 1
            expect(ok,"\(w) × \(h) starts at \(min(1920,w)); + and − stop at "+want.map(String.init).joined(separator:", "))
        }
        expect(framing.sourceScale > 0 && Framing.duration(.minus) > 1.3*Framing.duration(.plus),"zoom-out is slower than zoom-in")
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
               lightsBox.frame.minX >= frameMenu.frame.maxX-1 && lightsBox.share == 1 && frameSmall.frame.minX >= frameQuit.frame.maxX-1 && frameLarge.frame.minX >= frameSmall.frame.maxX-1,"quit, minimize and largest size stand beside the menu's button, as on a Mac's window")
        // They go into the menu's button after half a minute, and come out while the mouse is there.
        do {
            let t0 = CACurrentMediaTime()+100, away = CGPoint(x:-9000,y:-9000), out = guide.topPanel?.frame ?? .zero, kept = lights
            func run(_ a:Double,_ b:Double,_ m:CGPoint) { for t in stride(from:a,through:b,by:0.05) { stepLights(t0+t,mouse:m) }; guide.refreshBar(); draw(CACurrentMediaTime()) }
            lights.since = t0; run(0,29,away); let yet = lightsBox.share; run(29,30.2,away); let half = lightsBox.share; run(30.2,31.5,away)
            let small = guide.topPanel?.frame ?? .zero, hidden = lightsBox.share == 0 && lightsBox.isHidden
            run(32,33,CGPoint(x:small.midX,y:small.midY)); let back = guide.topPanel?.frame ?? .zero, there = lightsBox.share == 1 && !lightsBox.isHidden
            expect(yet == 1 && half > 0 && half < 1 && hidden && small.width < out.width*0.6 && small.minX == out.minX && there && back == out,"the three lights slide into the menu's button after 30 seconds and come back with the mouse \(yet) \(half) \(small) \(back) \(out)")
            picturesOf("top",guide.topRow)
            lights = kept; lights.want = true; lights.at = -1e9; lights.from = 1; lightsBox.share = 1; guide.refreshBar(); draw(CACurrentMediaTime())
            let bars = [guide.topRow?.layer?.backgroundColor,guide.recordRow?.layer?.backgroundColor]
            expect(bars[0] == bars[1] && bars[0] == Self.barShade.cgColor,"the menu has the same background as the icon bar")
        }
        minimizeAction(nil); let gone = !guide.visible && minimized; menuNeedsUpdate(quitMenu); draw(CACurrentMediaTime()); let here = guide.visible && !minimized
        let sizeWas = framing.target; largestAction(nil); let most = framing.target; largestAction(nil); let less = framing.target; framing.setCrop(sizeWas); draw(CACurrentMediaTime())
        expect(gone && here && abs(most.width-framing.wide.width) < 1 && abs(less.width-sizeWas.width) < 1,"minimized the frame goes and comes back; the green light makes it as large as the screen, and back \(gone) \(here) \(most) \(less) \(sizeWas)")
        dashboard.refresh()
        let labels = dashboard.panel.view.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        expect(labels.contains("Camera") && !labels.contains("Crop guide") && !labels.contains("Steps") && !labels.contains { $0.hasPrefix("MangoFrame") } && previewSize == .small && !showPreview,"no Crop guide, Steps or heading lines; small preview, hidden by default")
        if let dot = frameRecord.cell as? NSButtonCell {
            let r = dot.imageRect(forBounds:frameRecord.bounds)
            expect(abs(r.midX-frameRecord.bounds.midX)<=0.5 && abs(r.midY-frameRecord.bounds.midY)<=1.5,"record dot is centred in its button")
        }

        // The controls open right below the ☰ bar, which keeps its size and sits flush with the frame's top.
        let before = framing.crop
        framing.setCrop(CGRect(x:40,y:40,width:720,height:405)); draw(CACurrentMediaTime())
        if let bar = guide.topPanel?.frame, let crop = guide.screenCrop {
            expect(bar.maxY == crop.maxY-CropGuide.margin && bar.minX == crop.minX+CropGuide.margin,"the ☰ bar stands 4 points off the amber line at the upper left")
        }
        dashboard.toggle(anchor:frameMenu)
        if let body = dashboard.inside?.frame, let bar = guide.topPanel?.frame, let crop = guide.screenCrop {
            expect(body.minX == bar.minX && bar.width == guide.barWidth && body.maxY >= bar.minY && body.maxY <= bar.minY+1 &&
                   crop.contains(body),"controls open below the ☰ bar, which keeps its size")
            framing.setCrop(CGRect(x:70,y:60,width:720,height:405)); draw(CACurrentMediaTime())
            expect(dashboard.inside?.frame.minX == guide.topPanel?.frame.minX,"open controls follow the frame")
        } else { expect(false,"controls open below the bar") }
        dashboard.dismiss()
        expect(guide.topPanel?.frame.width == guide.barWidth && !dashboard.shown,"bar keeps its small size")
        framing.setCrop(before); draw(CACurrentMediaTime())
        let previewRows = dashboard.panel.view.subviews.compactMap { $0 as? NSTextField }.filter { ["Preview","Preview size"].contains($0.stringValue) }
        expect(previewRows.count == 2 && previewRows.allSatisfy(\.isHidden) && !showPreview && preview.isVisible == false,"no preview window or preview controls")

        // The six navigation pads rise in a column above the one move button.
        refreshControls(); draw(CACurrentMediaTime())
        let row = barButtons
        let steps: [Step] = [.left,.right,.up,.down,.plus,.minus]
        expect(barPads.count == 6 && zip(barPads,steps).allSatisfy { pad,step in pad.tag == Action.allCases.first(where:{ $0.step == step })?.rawValue && pad.isEnabled == framing.canMove(step) } &&
               barPads.allSatisfy { p in !row.contains { $0 === p } } && row.contains { $0 === frameMove } && moveColumn.views.count == 6,"six navigation pads in a column above the move button, enabled like the old ones")
        if let place = moveColumn.place {
            let t = CACurrentMediaTime()
            frameMove.performClick(nil)
            expect(moveColumn.perRow == 2 && moveColumn.open && moveColumn.targetFrame.minY == frameMove.window?.frame.maxY && abs(moveColumn.targetFrame.midX-place.midX) <= 1 &&
                   moveColumn.targetFrame.height > 3*22 && moveColumn.targetFrame.height < 5*30,"pointing at the move button raises its column \(moveColumn.open) \(moveColumn.targetFrame) \(place)")
            if barPads[4].isEnabled {
                let width = framing.target.width
                barPads[4].performClick(nil)
                expect(framing.target.width < width,"the + pad zooms in")
            }
            // Held: the column stays however long it takes, and folds away after the button is let go.
            if let w = barPads[0].window, let held = NSEvent.mouseEvent(with:.leftMouseDown,location:barPads[0].convert(CGPoint(x:5,y:5),to:nil),modifierFlags:[],
                timestamp:t,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1), w.isVisible {
                if let pad = barPads.first(where:{ $0.isEnabled }) {
                    let at = pad.convert(CGPoint(x:pad.bounds.midX,y:pad.bounds.midY),to:nil)
                    _ = held
                    if let down = NSEvent.mouseEvent(with:.leftMouseDown,location:at,modifierFlags:[],timestamp:t,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) {
                        pad.mouseDown(with:down)
                        moveColumn.closeSoon()
                        moveColumn.update(CACurrentMediaTime()+2,mouse:CGPoint(x:-9000,y:-9000),allowed:true,isolated:isolated)
                        expect(pad.isTrackingPress && moveColumn.open,"holding an arrow keeps its column open")
                        pad.cancelPress()
                    }
                }
            }
            moveColumn.closeSoon()
            moveColumn.update(t+0.05,mouse:CGPoint(x:-9000,y:-9000),allowed:true,isolated:isolated)
            expect(moveColumn.open,"a click inside leaves it open a moment")
            moveColumn.update(CACurrentMediaTime()+3.5,mouse:CGPoint(x:-9000,y:-9000),allowed:true,isolated:isolated)
            expect(moveColumn.open,"for about 4 seconds")
            moveColumn.update(CACurrentMediaTime()+5,mouse:CGPoint(x:-9000,y:-9000),allowed:true,isolated:isolated)
            expect(!moveColumn.open,"then it folds away")
            let screen = CGRect(x:0,y:0,width:1920,height:1080), button = CGRect(x:900,y:100,width:30,height:30), bar = CGRect(x:600,y:100,width:600,height:30), column = CGRect(x:880,y:130,width:70,height:200)
            let at = CGRect(origin:HoverTip.place(CGSize(width:80,height:30),beside:button,panel:bar,avoid:[column],screen:screen),size:CGSize(width:80,height:30))
            expect(![button,bar,column].contains { $0.intersects(at) } && screen.contains(at),"a tip keeps off the button, its bar and an open column")
            let alone = CGRect(origin:HoverTip.place(CGSize(width:80,height:30),beside:button,panel:bar,avoid:[],screen:screen),size:CGSize(width:80,height:30))
            let near = abs(alone.midX-button.midX) <= 1 && alone.minY-bar.maxY <= 5 && alone.minY >= bar.maxY
            expect(near,"with no column open it is straight above the button")
            // Above is taken by the column: either right below the bar, or right beside the column.
            expect(abs(at.midX-button.midX) <= 1 && bar.minY-at.maxY <= 5 || at.minX-column.maxX <= 5 && at.minY-button.maxY <= 5,"and with one right next to it")
            let corner = CGRect(x:1890,y:0,width:30,height:30), edge = CGRect(origin:HoverTip.place(CGSize(width:80,height:20),beside:corner,panel:CGRect(x:1400,y:0,width:520,height:30),avoid:[],screen:screen),size:CGSize(width:80,height:20))
            expect(screen.contains(edge) && edge.minY == 34 && edge.maxX > corner.midX,"at the screen's corner it stays on the screen, above the button")
            expect(HoverTip.lines("Allow screen recording for MangoFrame in System Settings") == "Allow screen recording\nfor MangoFrame in\nSystem Settings","at most three words on a line")
        } else { expect(false,"move button in the bar") }
        framing.setCrop(before); draw(CACurrentMediaTime())

        // No blank button or menu item; HD | UHD sits beside the record button, only where UHD means something.
        dashboard.refresh()
        let named = dashboard.panel.view.subviews.compactMap { ($0 as? NSTextField).flatMap { $0.isHidden ? nil : $0.stringValue } }
        expect([0,1].map { dashboard.opener.label(forSegment:$0) } == ["Video","PDF"] && dashboard.opener.selectedSegment == -1 && dashboard.more.label(forSegment:0) == "More…" && dashboard.more.frame.maxY <= dashboard.opener.frame.minY+1 && named.contains("External screen") && !["Resolution","Camera edges","Display aspect"].contains { named.contains($0) },"the controls have no sharing, record or stop button, and no row for the camera's edges or the display's shape \(named)")
        let contextMenu = NSMenu(); menuNeedsUpdate(contextMenu)
        expect(!contextMenu.items.contains { $0.title.contains("lank output") || $0.title.hasPrefix("Resolution") },"no blank or resolution item in the menu")
        syncFrameRecorder()
        print("INFO  screens: "+Self.displayWidthNote())
        expect(!frameResolution.isHidden && frameResolution.isEnabled && resolution == .hd,"UHD is always there, off at the start")
        let oldResolution = resolution
        frameResolution.performClick(nil)
        expect(resolution == .uhd && frameResolution.accessibilityValue() as? String == "UHD" && frameResolution.toolTip == "3840 × 2160","UHD on any screen; the tip is only the size")
        setResolution(oldResolution)
        expect(frameResolution.toolTip == "1920 × 1080","and in HD")
        if let s = source {
let mode = CGDisplayCopyDisplayMode(s.displayID)
            expect(mode.map { Int(s.retinaPixels.width) == $0.pixelWidth && Int(s.retinaPixels.height) == $0.pixelHeight } ?? true && s.retinaPixels.width >= s.pixels.width,"every pixel macOS draws is captured: \(Int(s.retinaPixels.width)) wide")
        }
        // For looking at them.
        do {
            let v = dashboard.panel.view
            v.layoutSubtreeIfNeeded()
            if let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                v.cacheDisplay(in:v.bounds,to:rep)
                if let png = rep.representation(using:.png,properties:[:]) { print("PICTURE controls "+png.base64EncodedString()) }
            }
        }
        checkFeel(expect)
        // The longest video is chosen in the pull-down menu; the red line on the right edge shows how far the recording is.
        let more = NSMenu(title:"More"); menuNeedsUpdate(more)
        expect(more.items.last?.title == "Quit MangoFrame" && dashboard.quit.frame.minY < dashboard.more.frame.minY && dashboard.panel.view.subviews.allSatisfy { $0.isHidden || $0 === dashboard.quit || $0.frame.minY >= dashboard.quit.frame.minY-1 } && dashboard.more.frame.minY >= dashboard.quit.frame.maxY-1 && dashboard.more.frame.minX == dashboard.quit.frame.minX && dashboard.panel.view.subviews.allSatisfy { $0.isHidden || $0 === dashboard.quit || $0.frame.minY >= dashboard.more.frame.minY-1 } && more.items.suffix(2).map(\.title) == ["Advanced…","Quit MangoFrame"] && more.items.suffix(2).allSatisfy { Self.closing.contains($0.tag) },"Quit is the last choice in both menus, and just above it More and Advanced \(more.items.map(\.title).suffix(4))")
        // A choice in it leaves it open and moves the marks.
        do {
        let open = moreMenu(); stay(open) { [weak self] in self?.moreMenu() ?? NSMenu() }
        let rays = open.items.first { $0.title.hasPrefix("Preferable directions") }, clear = open.items.first { $0.title == "Clearer handwriting" }, tidied = laser.tidies, wasWays = InkShape.directions
        let choices = rays?.submenu?.items.map(\.title) ?? [], sixteen = rays?.submenu?.items.first { $0.title == "16" }
        (sixteen?.view as? MenuRow)?.choose(); (clear?.view as? MenuRow)?.choose()
        let marks: Bool = sixteen?.state == .on && rays?.title.hasSuffix("16") == true && rays?.submenu?.items.filter { $0.state == .on }.count == 1 && clear?.state == (tidied ? .off : .on)
        expect(choices == ["3","4","5","6","7","8","9","10","12","15","16","20"] && marks && laser.tidies != tidied && InkShape.directions == 16,"a click in the menu leaves it open and its marks follow \(choices.count) \(marks)")
        InkShape.directions = wasWays; laser.tidies = tidied
        expect(!open.items.contains { $0.title == "Fit" } && open.items.first { $0.title == "Quit MangoFrame" }?.view == nil,"no Fit; what ends the use of the menu closes it")
        dashboard.refresh(); expect([0,1].map { dashboard.opener.label(forSegment:$0) } == ["Video","PDF"] && dashboard.opener.selectedSegment == -1 && dashboard.more.label(forSegment:0) == "More…" && dashboard.more.frame.maxY <= dashboard.opener.frame.minY+1 && videoMenu().items.last?.title == "Choose a video…","PDF and videos can be opened from the pull-down panel")
        }
        let longest = more.items.first { $0.title.hasPrefix("Longest video") }?.submenu
        let kept = autoStop.minutes
        expect(longest?.items.map(\.title) == AutoStop.choices.map { "\($0) minutes" } && longest?.items.filter { $0.state == .on }.count == (AutoStop.choices.contains(kept) ? 1 : 0),"the longest video is chosen under More")
        if let fifty = longest?.items.first(where:{ $0.title == "50 minutes" }) { longestVideo(fifty) }
        expect(autoStop.minutes == 50,"50 minutes"); autoStop.set(kept)
        let fast = more.items.first { $0.title.hasPrefix("Pen acceleration") }, keysMenu = more.items.first { $0.title == "Shortcuts" }?.submenu
        expect(fast?.state == .off && keysMenu?.items.prefix(3).map(\.title) == ["Pen    P","Laser    L","Move the frame    ⌥← ⌥→ ⌥↑ ⌥↓"] && keysMenu?.items.contains { $0.title.hasSuffix("⌥P") || $0.title.contains("busy") || $0.title.contains("Page Up") } == false && more.items.contains { $0.title == "Chalk sound" } && more.items.contains { $0.title == "Record what the Mac plays" && $0.state == .on } && !more.items.contains { $0.title.contains("sharing") },"pen acceleration and the Mac's sound are switches under More, and of the keys only those that do something now \(keysMenu?.items.map(\.title) ?? [])")
        guide.progress = 0.25; draw(CACurrentMediaTime())
        let line = guide.progressLayer.frame, rest = guide.restLayer.frame, border = guide.edge.bounds, sharp = line.minY
        expect(!guide.progressLayer.isHidden && line.height == 2 && rest.height == 2 && sharp >= 1 && sharp <= 2 && line.minX == sharp && abs(line.width-(border.width-2*sharp)/4) < 0.01 && rest.minX == line.maxX && abs(rest.maxX-(border.width-sharp)) < 0.01 && rest.minY == sharp,"the recording is a red bar two points high just above the lower line, a quarter of the way after a quarter of the time, and green from there to the right corner")
        guide.progress = nil
        expect(guide.progressLayer.isHidden,"and gone without a recording")
        // The upright bar behind the microphone.
        micBox.layoutSubtreeIfNeeded(); micBox.level = 0.2; let low = micBox.barHeight; micBox.level = 0.9; let high = micBox.barHeight; micBox.level = nil
        expect(high > low*3 && micBox.barHeight == 0 && frameMic.superview === micBox,"a bar behind the microphone rises with the voice \(low) \(high)")
        let voices: [NSColor] = [0,0.6,0.9,1].map { Self.loud($0) }
        func green(_ c:NSColor) -> CGFloat { c.greenComponent-max(c.redComponent,c.blueComponent) }
        micBox.glow(frameMic,0.9,Self.accent); let shine = frameMic.layer?.shadowOpacity ?? 0; micBox.glow(frameMic,0,Self.accent)
        let quiet = voices[0], speech = voices[1], loudest = voices[3], orange = voices[2]
        expect(green(speech) > 0.4 && green(quiet) < 0.15 && speech.greenComponent > quiet.greenComponent*2 && orange.redComponent > 0.95 && orange.greenComponent > 0.5 && loudest.redComponent > 0.95 && loudest.greenComponent < 0.3 && shine > 0.8,"the microphone is dim in silence, green at a speaking voice, orange and then red when very loud")
        // The icon itself is white here; it is red only while a recording has sound.
        expect(micImage === FrameButton.feed("mic.fill",color:MicBox.white,crossed:false) && (micBox.layer?.sublayers ?? []).allSatisfy { $0.borderWidth == 0 },"the microphone is white with no frame around it; only what is behind it has the voice's colour")
        // The sound can be moved against the picture.
        let shiftWas = soundShift
        dashboard.refresh(); dashboard.soundSlider.doubleValue = 123; dashboard.moveSound(dashboard.soundSlider)
        let later = recorder.soundShift == 0.12 && dashboard.soundValue.stringValue == "+120 ms"
        dashboard.soundSlider.doubleValue = -200; dashboard.moveSound(dashboard.soundSlider); let earlier = soundShift == -200
        dashboard.soundSlider.doubleValue = 9; dashboard.moveSound(dashboard.soundSlider)
        expect(later && earlier && soundShift == 0 && dashboard.soundSlider.doubleValue == 0 && dashboard.soundSlider.superview != nil,"the sound's slider: whole tens up to 200 ms each way, and 0 catches")
        setSoundShift(shiftWas)
        // One row: writing, moving, what can lie in the frame, the camera, and the record button in the corner.
        func inBar(_ v:NSView) -> CGRect { v.convert(v.bounds,to:guide.recordRow) }
        guide.recordRow?.layoutSubtreeIfNeeded()
        let row1: [NSView] = [framePen,frameLaser,frameClear,frameCurtain,frameBoard,frameLens,frameMove,frameCamera,frameMic,frameResolution,frameRecord]
        let order = row1.map { inBar($0) }, level = order.map(\.midY)
        expect(zip(order,order.dropFirst()).allSatisfy { $0.maxX <= $1.minX+0.5 } && (level.max() ?? 99)-(level.min() ?? 0) < 2 && barButtons.filter { !$0.isHidden }.allSatisfy { inBar($0).maxX <= inBar(frameRecord).maxX+0.5 } && !barUpright,"one row: pen, laser, eraser, curtain, chalkboard, PDF, glass, arrows, camera, microphone, UHD, and the record button at its right end \(level)")
        // The other setup: two rows, in groups, the record button in the corner.
        do {
        barTwoRows = true; arrangeBar(); guide.recordRow?.layoutSubtreeIfNeeded(); guide.refreshBar(); draw(CACurrentMediaTime())
        let two = barButtons.filter { !$0.isHidden }.map { ($0 === frameMic ? micBox : $0,$0) }.map { inBar($0.1) }, high = Set(two.map { Int($0.midY.rounded()) }).count, apart = two.indices.allSatisfy { i in two.indices.allSatisfy { i == $0 || !two[i].insetBy(dx:0.6,dy:3.5).intersects(two[$0].insetBy(dx:0.6,dy:3.5)) } }
        let corner = inBar(frameRecord), lowest = two.map(\.minY).min() ?? 0, right = two.map(\.maxX).max() ?? 0, bar2 = guide.recordPanel?.frame ?? .zero, crop2 = guide.screenCrop ?? .zero
        picturesOf("bar2",guide.recordRow)
        expect(high >= 2 && high <= 4 && apart && corner.minY <= lowest+3 && corner.maxX >= right-0.6 && bar2.minY-crop2.minY <= CropGuide.margin+CropGuide.barRise(crop2.size,bar:bar2.width),"two rows, nothing over anything, record in the lower right corner, close to the edge \(two.map { "\(Int($0.minX)) \(Int($0.minY))" }) \(bar2) \(crop2)")
        func rim() -> [CGFloat] {
            guard let bar = guide.recordRow else { return [] }
            let all = bar.arrangedSubviews.filter { !($0 is BarLine) && !$0.isHidden }.map(\.frame), b = bar.bounds
            return [all.map(\.minX).min() ?? 0,b.maxX-(all.map(\.maxX).max() ?? 0),all.map(\.minY).min() ?? 0,b.maxY-(all.map(\.maxY).max() ?? 0)]
        }
        expect(rim().allSatisfy { $0 >= 5.5*Self.uiScale && $0 <= 9*Self.uiScale },"the icons keep half an icon away from every edge of the bar \(rim())")
        let lines = guide.recordRow?.arrangedSubviews.filter { $0 is BarLine } ?? []
        expect(lines.count == 3 && lines.allSatisfy { $0.frame.width == 1 && $0.frame.height > 20 },"thin upright lines between the groups \(lines.map(\.frame))")
        // Beside an upright frame the same in two columns.
        let wasCrop = framing.crop, wasFormat = framing.format
        framing.change(.portrait); framing.setCrop(CGRect(x:700,y:60,width:432,height:960)); fitCameraPlace(); draw(CACurrentMediaTime()); guide.recordRow?.layoutSubtreeIfNeeded()
        let tall = barButtons.filter { !$0.isHidden }.map(inBar), bar3 = guide.recordPanel?.frame ?? .zero, last = inBar(frameRecord), columns = Set(tall.map { Int(($0.midX/6).rounded()) }).count
        let clear = tall.indices.allSatisfy { i in tall.indices.allSatisfy { i == $0 || !tall[i].insetBy(dx:1,dy:3.5).intersects(tall[$0].insetBy(dx:1,dy:3.5)) } }
        picturesOf("column2",guide.recordRow)
        expect(rim().allSatisfy { $0 >= 5.5*Self.uiScale && $0 <= 9*Self.uiScale },"and beside an upright frame \(rim())")
        expect(barUpright && barDouble && clear && last.minY <= (tall.map(\.minY).min() ?? 0)+1.5 && bar3.height < 480 && bar3.width > 50 && bar3.width < 100,"in an upright frame the bar has two columns \(columns) \(bar3) \(tall.map { "\(Int($0.minX)) \(Int($0.minY))" })")
        framing.change(wasFormat); framing.setCrop(wasCrop); fitCameraPlace()
        barTwoRows = false; arrangeBar(); guide.recordRow?.layoutSubtreeIfNeeded(); guide.refreshBar(); draw(CACurrentMediaTime())
        }
        // Small for the browser, and back with the green light.
        do {
            let had = framing.target; makeRoom(); let small = framing.target; largestAction(nil); let again = framing.target; framing.setCrop(had); draw(CACurrentMediaTime())
            expect(abs(small.width-framing.smallestHand) < 1 && small.width < had.width && abs(again.width-had.width) < 1,"for YouTube the frame becomes as small as it can, and the green light brings its size back \(had) \(small) \(again)")
        }
        let sizes: [CGFloat] = [FrameButton.Rec.ready,.recording,.paused].map { FrameButton.rec($0).size.width }
        let faces = Set([FrameButton.Rec.ready,.recording,.paused].compactMap { FrameButton.rec($0).tiffRepresentation })
        expect(sizes.allSatisfy { $0 > 11.25*Self.iconScale*1.5 && $0 <= 24*Self.iconScale } && faces.count == 3,"the record button is a little larger than the others, and ready, recording and paused look different")
        // Two circles: the inner one white, and red while recording; paused, two red bars.
        func middle(_ s:FrameButton.Rec,_ x:CGFloat) -> [CGFloat] {
            let i = FrameButton.rec(s)
            guard let c = CGContext(data:nil,width:60,height:60,bitsPerComponent:8,bytesPerRow:240,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return [0,0,0,0] }
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext:c,flipped:false)
            i.draw(in:CGRect(x:0,y:0,width:60,height:60)); NSGraphicsContext.restoreGraphicsState()
            guard let d = c.data?.assumingMemoryBound(to:UInt8.self) else { return [0,0,0,0] }
            let at = 30*240+Int(x*60)*4
            return (0..<4).map { CGFloat(d[at+$0])/255 }
        }
        func isWhite(_ c:[CGFloat]) -> Bool { c.allSatisfy { $0 > 0.9 } }
        func isRed(_ c:[CGFloat]) -> Bool { c[0] > 0.9 && c[1] < 0.35 && c[2] < 0.35 && c[3] > 0.9 }
        let rims = [FrameButton.Rec.ready,.recording,.paused].allSatisfy { isWhite(middle($0,0.065)) }
        let clear = middle(.ready,0.145)[3] < 0.3 && middle(.recording,0.145)[3] < 0.3 && middle(.paused,0.5)[3] < 0.3
        expect(rims && clear && isWhite(middle(.ready,0.5)) && isRed(middle(.recording,0.5)) && isRed(middle(.paused,0.38)) && isRed(middle(.paused,0.62)),"two white circles, the inner one red while recording, and two red bars while paused \(rims) \(clear) \(middle(.paused,0.38))")
        // Where the picture can be in the middle or at an edge, the two buttons must not look the same.
        func picture(_ l:CameraLayout) -> Data? { Self.layoutIcon(l,left:false,narrow:true).tiffRepresentation }
        expect(picture(.full) != nil && picture(.full) != picture(.fullEdge),"every position has its own drawing")
        expect(ScreenHelp.steps(stale:false).count == 3 && ScreenHelp.steps(stale:true)[0].contains("−") && !screenHelp.shown,"the screen recording guide has three steps, also for an entry left by an earlier copy")
        let title = resolutionTitle().string
        expect(title == "UHD","the control reads UHD, with the U dim in HD")
        setResolution(oldResolution)
        // Every visible button and handle on the frame has a short tip.
        let tipped = barButtons.filter { !$0.isHidden && $0 is NSButton }
        expect(tipped.allSatisfy { ($0.toolTip ?? "").count > 3 } && (guide.gripPanel?.contentView?.subviews ?? []).allSatisfy { ($0.toolTip ?? "").count > 3 },"every visible frame button and handle has a tip")

        // Camera layouts, in output pixels.
        let area = CGRect(x:0,y:0,width:1920,height:1080)
        let full = CameraLayout.full.quad(in:area,aspect:16.0/9), tall = CameraLayout.full.quad(in:area,aspect:9.0/16)
        func close(_ a:CGRect,_ b:CGRect,_ e:CGFloat = 0.002) -> Bool { abs(a.minX-b.minX)<=e && abs(a.minY-b.minY)<=e && abs(a.width-b.width)<=e && abs(a.height-b.height)<=e }
        expect(close(full.bounds,area) && close(full.crop,CGRect(x:0,y:0,width:1,height:1)) &&
               close(tall.bounds,CGRect(x:656,y:0,width:608,height:1080)) && close(tall.crop,CGRect(x:0,y:0,width:1,height:1)),"whole picture, centred at full height, wide or portrait")
        let portrait = CameraLayout.portrait.quad(in:area,aspect:16.0/9)
        expect(portrait.bounds == CGRect(x:1312,y:0,width:608,height:1080) && abs(portrait.crop.midX-0.5)<1e-9 && abs(portrait.crop.height-1)<1e-9,"portrait flush right, cut symmetrically")
        let slant = CameraLayout.slant.quad(in:area,aspect:16.0/9), small = CameraLayout.small.quad(in:area,aspect:16.0/9)
        let l = slant.corners
        expect(l[1].x == 1920 && l[1].y == 0 && l[2].y == 1080 && abs((l[3].y-l[0].y)/1080-0.82)<1e-9 && abs(slant.bounds.width-486)<1 && abs(l[0].y-l[1].y-(l[3].y-l[2].y)) > 0 &&
               abs(slant.crop.midX-0.5)<1e-9,"tilted panel: full height on the right, 2.22:1, shorter far side")
        expect(abs(small.bounds.height-540)<1e-9 && small.bounds.midY == 540 && small.bounds.maxX == 1920 && abs(small.bounds.width-243)<1,"small tilted panel: half size, centred on the right")
        let cornerR: CameraQuad = CameraLayout.smallBelow.quad(in:area,aspect:16.0/9), cornerL: CameraQuad = CameraLayout.smallBelow.quad(in:area,aspect:16.0/9,left:true)
        var movedOnly = cornerR.crop == small.crop
        for i in 0..<4 {
            let dx: CGFloat = cornerR.corners[i].x-small.corners[i].x, dy: CGFloat = cornerR.corners[i].y-small.corners[i].y
            if abs(dx) > 1e-9 || abs(dy-270) > 1e-9 { movedOnly = false }
        }
        let atEdges = cornerR.bounds.maxY == 1080 && cornerR.bounds.maxX == 1920 && cornerL.bounds.minX == 0 && cornerL.bounds.maxY == 1080
        expect(movedOnly && atEdges,"the lower corners: the small slanted picture only moved down \(movedOnly) \(atEdges)")
        let flipped = CameraLayout.slant.quad(in:area,aspect:16.0/9,left:true).corners
        expect(flipped[0] == CGPoint(x:0,y:0) && flipped[3] == CGPoint(x:0,y:1080) && abs(flipped[1].x-486)<1 && abs(flipped[1].y-97.2)<1e-9 &&
               CameraLayout.full.quad(in:area,aspect:16.0/9,left:true) == full,"L glues the panel to the left edge as a mirror image; centred stays centred")
        let cinema = CGRect(x:0,y:0,width:2400,height:1080)
        let centred = CameraLayout.full.quad(in:cinema,aspect:16.0/9), edgeR = CameraLayout.fullEdge.quad(in:cinema,aspect:16.0/9)
        let edgeL = CameraLayout.fullEdge.quad(in:cinema,aspect:16.0/9,left:true), filled = CameraLayout.full.quad(in:cinema,aspect:16.0/9,zoom:1.25)
        expect(abs(centred.bounds.midX-1200) < 1 && abs(edgeR.bounds.maxX-2400) < 1 && abs(edgeL.bounds.minX) < 1 && abs(edgeR.bounds.width-1920) < 1,
               "in cinema a 16:9 camera sits centred or glued to either edge")
        expect(abs(filled.bounds.width-2400) < 1 && abs(filled.crop.height-0.8) < 0.01 && abs(filled.crop.width-1) < 1e-6,"zoomed in cinema it fills the whole frame, side bars included")
        expect(CameraLayout.full.quad(in:area,aspect:16.0/9,zoom:1.25).crop.width < 0.81,"zoom is 1.25× where the camera already fills the width")
        let zoomed = CameraLayout.portrait.quad(in:area,aspect:16.0/9,zoom:2)
        expect(abs(zoomed.crop.width*2-portrait.crop.width)<1e-9 && abs(zoomed.crop.midX-0.5)<1e-9 && abs(zoomed.crop.midY-0.5)<1e-9,"camera zoom halves the shown part around its middle")
        checkCameraOutput(expect)
        var pace = CameraPace()
        for t in [0,0.033,0.067,0.1,0.166,0.2,5,5.033] { pace.add(t) }
        expect(pace.gaps.count == 6 && pace.result.late == 1 && abs(pace.result.longest-0.066) < 1e-9 && abs(pace.result.usual-0.034) < 0.002,"the notes on the camera's pace count a missed picture: "+pace.words)
        expect(CameraFeed.best([(1920,1080,30),(3840,2160,15),(3840,2160,30),(1280,720,60)]) == 2 && CameraFeed.best([]) == nil &&
               CameraFeed.best([(1552,1552,30),(1920,1080,30),(1760,1328,30)]) == 1,"camera uses its widest, largest picture, not a square one")
        let old = framing.crop
        framing.setCrop(CGRect(x:40,y:60,width:640,height:360))
        guide.setCamera(CameraStandIn(frame:.zero),aspect:16.0/9)
        cameraWanted = true; setCameraLayout(.full)
        draw(CACurrentMediaTime())
        if let p = guide.cameraPanel, let crop = guide.screenCrop {
            let lowest = [guide.window,guide.topPanel,guide.recordPanel,guide.gripPanel].compactMap { $0?.level.rawValue }.min() ?? 0
            expect(p.isVisible && p.frame.height == crop.height && crop.contains(p.frame) && abs(p.frame.midX-crop.midX) <= 1 &&
                   p.alphaValue == 1 && p.ignoresMouseEvents && p.parent == nil && p.level.rawValue < lowest && p.level.rawValue > NSWindow.Level.normal.rawValue,
                   "camera solid by default, centred, above other apps' windows and below every MangoFrame window")
            setCameraSeeThrough(true)
            expect(p.alphaValue == 1 && gpu.cameraKeyStrength == 0.75 && gpu.cameraKeyColor == .green && cameraSeeThroughButton.toolTip == "Transparency","transparency makes green 75% see-through by default; the panel stays solid")
            setCameraSeeThrough(false)
            expect(p.alphaValue == 1 && gpu.cameraKeyStrength == 0,"and solid again")
            expect(keyColorButtons.map(\.tag) == [-1,1,2,4,3,0,5] && keyColorButtons.last?.title == "A","the transparency choices: off, green first, then blue, light gray, white, black and all")
            if let blue = keyColorButtons.first(where:{ $0.tag == CameraKeyColor.blue.rawValue }) { blue.performClick(nil) }
            expect(cameraSeeThrough && gpu.cameraKeyColor == .blue && gpu.cameraKeyStrength == 0.75,"picking blue makes blue see-through")
            if let white = keyColorButtons.first(where:{ $0.tag == CameraKeyColor.white.rawValue }) { white.performClick(nil) }
            expect(gpu.cameraKeyColor == .white,"and white can be picked too")
            keyColorButtons.first?.performClick(nil)
            expect(!cameraSeeThrough && gpu.cameraKeyStrength == 0,"Off makes the camera solid")
            gpu.cameraKeyColor = .green
            setCameraLayout(.small); if let g = cameraGlide { stepCameraGlide(g+1) }; draw(CACurrentMediaTime())
            let shown = cameraScreenRect() ?? .zero
            expect(p.frame == crop && abs(shown.maxX-crop.maxX) <= 1 && abs(shown.height-crop.height/2) <= 1 && abs(shown.midY-crop.midY) <= 1 && p.level.rawValue < lowest,"the panel follows the layout and stays lowest")
            setCameraSide(left:true); if let g = cameraGlide { stepCameraGlide(g+1) }; draw(CACurrentMediaTime())
            expect(abs((cameraScreenRect()?.minX ?? -99)-crop.minX) <= 1 && gpu.cameraOnLeft && cameraSide.accessibilityValue() as? String == "Left","L glues the camera to the left edge")
            setCameraSide(left:false); if let g = cameraGlide { stepCameraGlide(g+1) }; draw(CACurrentMediaTime())
            framing.setCrop(CGRect(x:80,y:90,width:640,height:360)); draw(CACurrentMediaTime())
            expect(abs((cameraScreenRect()?.maxX ?? 0)-(guide.screenCrop?.maxX ?? 0)) <= 1 && p.frame == guide.screenCrop,"camera follows the frame")
            if let row = guide.recordRow {
                // For looking at it: the bar as it is with the camera on, somebody speaking, and a recording running.
                let hidden = frameFolder.isHidden, was = (frameMic.image,frameCamera.image)
                frameFolder.isHidden = false
                let recWas = frameRecord.image
                let faces = NSImage(size:NSSize(width:90*Self.uiScale,height:30*Self.uiScale),flipped:false) { r in
                    for (i,s) in [FrameButton.Rec.ready,.recording,.paused].enumerated() { let p = FrameButton.rec(s); p.draw(at:CGPoint(x:2+CGFloat(i)*30*Self.uiScale,y:2),from:.zero,operation:.sourceOver,fraction:1) }
                    return true
                }
                if let big = CGContext(data:nil,width:540,height:180,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) {
                    big.setFillColor(CGColor(gray:0.1,alpha:1)); big.fill(CGRect(x:0,y:0,width:540,height:180))
                    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext:big,flipped:false)
                    faces.draw(in:CGRect(x:0,y:0,width:540,height:180)); NSGraphicsContext.restoreGraphicsState()
                    if let i = big.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE rec "+png.base64EncodedString()) }
                }
                frameRecord.image = FrameButton.rec(.recording)
                frameMic.image = FrameButton.feed("mic.fill",color:MicBox.red,crossed:false); frameCamera.image = FrameButton.feed("video.fill",color:Self.accent,crossed:false)
                micBox.level = 0.6; row.layoutSubtreeIfNeeded(); draw(CACurrentMediaTime()); guide.refreshBar(); draw(CACurrentMediaTime())
                let s = row.fittingSize, k: CGFloat = 3
                row.window?.displayIfNeeded(); CATransaction.flush()
                if let c = CGContext(data:nil,width:Int(s.width*k),height:Int(s.height*k),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) {
                    c.setFillColor(CGColor(gray:0.55,alpha:1)); c.fill(CGRect(x:0,y:0,width:s.width*k,height:s.height*k)); c.scaleBy(x:k,y:k)
                    row.layer?.render(in:c)
                    if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE bar "+png.base64EncodedString()) }
                }
                frameRecord.image = recWas
                micBox.level = nil; frameFolder.isHidden = hidden; (frameMic.image,frameCamera.image) = was
                guide.refreshBar(); draw(CACurrentMediaTime())
            }
            let bar = recordRow()
            expect([cameraPlace,cameraSide,cameraZoom].allSatisfy { bar.contains($0) } && !cameraGroup.isHidden &&
                   cameraLayoutButtons.allSatisfy { !bar.contains($0) } && !bar.contains(cameraPicker) && !bar.contains(cameraMirror),"position, L R and zoom join the bar with the camera; the rest is hidden in the column")
            expect(cameraPlace.toolTip == "Position","the position button has a one-word tip")
            if let panel = guide.recordPanel, let crop = guide.screenCrop {
                expect(crop.contains(panel.frame) && guide.gripPanel?.frame.intersects(panel.frame) == false,"the bar fits inside the frame beside the grip")
            }
            // The bars are exactly as large as their contents and level with the frame; at Ultra HD they are 50% larger.
            if let bottom = guide.recordPanel, let top = guide.topPanel, let crop = guide.screenCrop {
                let m = CropGuide.margin
                let bars = m == 5 && bottom.frame.minY == crop.minY+m+CropGuide.barRise(crop.size,bar:bottom.frame.width) && top.frame.maxY == crop.maxY-m && top.frame.minX == crop.minX+m
                let grips = guide.gripPanel?.frame.minY == crop.minY+4 && guide.gripPanel?.frame.maxX == crop.maxX-4 && guide.upperMovePanel?.frame.maxY == crop.maxY-4
                expect(bars && grips && bottom.frame.height == guide.recordRow!.fittingSize.height.rounded(.up),"the upper bar and the corner handles stand 4 points off the amber line, the lower bar above where the chalkboard has its ledge \(bottom.frame) \(crop)")
                let small = (bottom.frame.size,top.frame.size)
                applyControlScale(1.5); framing.setCrop(CGRect(x:80,y:90,width:1200,height:675)); draw(CACurrentMediaTime())
                let edge = guide.screenCrop ?? .zero
                expect(abs(bottom.frame.height/small.0.height-1.5) < 0.06 && abs(top.frame.height/small.1.height-1.5) < 0.08 && guide.gripPanel?.frame.width == 47 &&
                       bottom.frame.minY == edge.minY+m+CropGuide.barRise(edge.size,bar:bottom.frame.width) && top.frame.maxY == edge.maxY-m && top.frame.minX == edge.minX+m && edge.contains(bottom.frame),"1.5 times larger at Ultra HD, still level with the frame \(bottom.frame.height/small.0.height) \(top.frame.height/small.1.height)")
                dashboard.toggle(anchor:frameMenu)
                expect(dashboard.inside.map { $0.frame.width > 390 && edge.contains($0.frame) } == true,"the controls grow too")
                dashboard.dismiss()
                applyControlScale(1); framing.setCrop(CGRect(x:80,y:90,width:640,height:360)); draw(CACurrentMediaTime())
                expect(bottom.frame.size == small.0 && top.frame.size == small.1,"and return to their size on an HD screen")
            }
            expect(Self.controlScale(width:1470) == 1 && Self.controlScale(width:1920) == 1 && Self.controlScale(width:2880) == 1.25 && Self.controlScale(width:3840) == 1.5 && Self.controlScale(width:5120) == 1.5,"controls grow in proportion from HD to Ultra HD")
            // Pointing at the current position raises the column: mirror, see-through, then the other positions.
            if let place = cameraColumn.place {
                let t = CACurrentMediaTime()
                _ = t
                cameraPlace.performClick(nil)
                let column = cameraColumn.views
                expect(cameraColumn.open && column.prefix(2).elementsEqual([cameraMirror,cameraSeeThroughButton] as [NSView],by:{ $0 === $1 }) &&
                       column.count == (cameraNarrower ? 7 : 6) && !column.contains(cameraPicker) && cameraChoiceColumn.views.first === cameraInfo && !column.contains(cameraLayoutButtons[CameraLayout.small.rawValue]) &&
                       cameraColumn.targetFrame.minY == cameraPlace.window?.frame.maxY && abs(cameraColumn.targetFrame.midX-place.midX) <= 1,"a column rises above the current position")
                expect(cameraColumn.panel.map { $0.frame.height < cameraColumn.targetFrame.height || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion } == true,"it grows taller instead of appearing at once")
                cameraLayoutButtons[CameraLayout.slant.rawValue].performClick(nil)
                expect(cameraLayout == .slant && gpu.cameraLayout == .slant && cameraColumn.views.contains(cameraLayoutButtons[CameraLayout.small.rawValue]),"choosing one from the column moves the camera")
                expect(cameraColumn.targetFrame.minY == guide.recordPanel?.frame.maxY,"the column stands on the bar with no gap")
                cameraColumn.closeSoon()
                cameraColumn.update(CACurrentMediaTime(),mouse:CGPoint(x:-9000,y:-9000),allowed:true,isolated:isolated)
                expect(cameraColumn.open,"the column waits a moment after a click")
                cameraColumn.update(CACurrentMediaTime()+5,mouse:CGPoint(x:-9000,y:-9000),allowed:true,isolated:isolated)
                expect(!cameraColumn.open,"then shrinks away")
            } else { expect(false,"position button in the bar") }
            // The position button swaps between the last two positions.
            // Moves glide: halfway, the camera is between the two places.
            setCameraLayout(.portrait)
            if let g = cameraGlide {
                stepCameraGlide(g+Self.cameraGlideTime/2)
                expect(gpu.cameraMorph.map { $0.t > 0.3 && $0.t < 0.7 } == true && guide.cameraMorphing,"the camera glides between positions")
                stepCameraGlide(g+1)
                expect(gpu.cameraMorph == nil && !guide.cameraMorphing,"and lands")
            } else { expect(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,"the camera glides between positions") }
            setCameraLayout(.slant); setCameraLayout(.small)
            expect(previousCamera?.layout == .slant,"the last position is remembered")
            // Dragging the picture sideways walks the positions: small, slanted, portrait, full, and on to the other side.
            cameraGesture(0,0); cameraGesture(1,-2*Self.cameraGestureStep)
            expect(cameraLayout == .portrait && !cameraOnLeft,"dragging left from the small right panel reaches portrait")
            cameraGesture(1,-5*Self.cameraGestureStep); cameraGesture(2,-5*Self.cameraGestureStep)
            expect(cameraLayout == .slant && cameraOnLeft && gpu.cameraOnLeft,"further left: glued to the left, slanted")
            if let back = previousCamera { placeCamera(back) }
            expect(cameraLayout == .small && !cameraOnLeft,"and the previous place is where the drag began")
            // Down from the small picture to the corner and up again, on both sides, also on the way there.
            func way(_ moves:[(CGFloat,CGFloat)]) -> String {
                cameraGesture(0,0)
                for m in moves { cameraGesture(1,m.0*Self.cameraGestureStep,m.1*Self.cameraGestureStep) }
                let last = moves.last ?? (0,0); cameraGesture(2,last.0*Self.cameraGestureStep,last.1*Self.cameraGestureStep)
                return "\(cameraLayout)"+(cameraLayout.centred ? "" : cameraOnLeft ? " left" : " right")
            }
            placeCamera((.small,false))
            let trip = [way([(0,1)]),way([(0,-1)]),way([(0,1)]),way([(-1,0)]),way([(1,1)]),way([(-8,0)]),way([(0,-1)]),way([(0,1)]),way([(1,0)])]
            expect(trip == ["smallBelow right","small right","smallBelow right","slant right","smallBelow right","smallBelow left","small left","smallBelow left","slant left"],"the lower corners are one drag below the small places: "+trip.joined(separator:", "))
            placeCamera((.small,false))
            // In cinema the middle of the way from left to right fills the frame, and only the middle.
            let shape = framing.format, cropWas = framing.crop
            framing.change(.cinema); draw(CACurrentMediaTime())
            placeCamera((.small,true))
            cameraGesture(0,0); cameraGesture(1,4*Self.cameraGestureStep)
            if let m = cameraZoomMotion { stepCameraZoom(m.start+1) }
            if let g = cameraGlide { stepCameraGlide(g+1) }
            expect(cameraLayout == .full && cameraZoomed && abs((cameraScreenRect()?.width ?? 0)-(guide.screenCrop?.width ?? -9)) <= 1,"dragging through the middle in cinema fills the frame, no bars at the sides")
            cameraGesture(1,8*Self.cameraGestureStep); cameraGesture(2,8*Self.cameraGestureStep)
            expect(cameraLayout == .small && !cameraOnLeft && !cameraZoomed,"and the small picture on the right is whole again")
            // A camera in the middle of a wider frame starts filling it; back in 16:9 it is whole again.
            setCameraLayout(.full); setCameraZoom(false)
            if let g = cameraGlide { stepCameraGlide(g+1) }
            fillMiddle(now:true); draw(CACurrentMediaTime())
            expect(cameraZoomed && gpu.cameraZoom == Self.cameraZoomStep && abs((cameraScreenRect()?.width ?? 0)-(guide.screenCrop?.width ?? -9)) <= 1,"in cinema the camera starts filling the frame")
            framing.change(.wide); fillMiddle(now:true)
            expect(!cameraZoomed && gpu.cameraZoom == 1,"and in 16:9 it is not zoomed")
            // From the left edge to filled: one motion, and the picture never leaves the edge it came from.
            framing.change(.cinema); setCameraZoom(false); placeCamera((.fullEdge,true))
            if let g = cameraGlide { stepCameraGlide(g+1) }
            if let m = cameraZoomMotion { stepCameraZoom(m.start+1) }
            draw(CACurrentMediaTime())
            func share() -> CGRect {
                let q = gpu.cameraQuad(in:CGRect(x:0,y:0,width:2000,height:900),aspect:16.0/9).bounds
                return CGRect(x:q.minX/2000,y:q.minY/900,width:q.width/2000,height:q.height/900)
            }
            let edge = share()
            placeCamera((.full,false)); fillMiddle()
            if let g = cameraGlide {
                var stays = abs(edge.minX) < 0.002 && abs(edge.width-0.8) < 0.002 && cameraZoomMotion == nil, widths = [share().width]
                for k in 1...10 { stepCameraGlide(g+Self.cameraGlideTime*Double(k)/10); let s = share(); stays = stays && abs(s.minX) < 0.002; widths.append(s.width) }
                expect(stays && zip(widths,widths.dropFirst()).allSatisfy { $1 >= $0-1e-6 } && abs(widths[0]-0.8) < 0.002 && abs(widths[10]-1) < 0.002 && widths[5] > 0.85 && widths[5] < 0.95,"from the left edge to filled in one motion, glued to the edge all the way")
                placeCamera((.fullEdge,false))
                if let g = cameraGlide { stepCameraGlide(g+Self.cameraGlideTime/2) }
                let half = share()
                expect(abs(half.maxX-1) < 0.002 && half.width > 0.85 && half.width < 0.95 && !cameraZoomed,"and from filled to the right edge the same way")
                if let g = cameraGlide { stepCameraGlide(g+1) }
            } else { expect(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,"the camera glides to the middle") }
            placeCamera((.full,false)); if let g = cameraGlide { stepCameraGlide(g+1) }
            // After a minute the strip is gone and its place free; the narrow edge below brings it back.
            if let bar = guide.recordPanel, let crop = guide.screenCrop {
                let away = CGPoint(x:crop.midX,y:crop.midY), on = CGPoint(x:bar.frame.midX,y:bar.frame.midY), t0 = CACurrentMediaTime()
                stripUsed = t0; stripStays = Self.stripTime
                func run(_ from:Double,_ to:Double,_ m:CGPoint) { for t in stride(from:from,through:to,by:0.05) { stepStrip(t0+t,mouse:m,always:true) } }
                func faint() -> Bool { abs(bar.alphaValue-Self.stripFaint) < 0.001 && bar.ignoresMouseEvents && !overControls(on) }
                func full() -> Bool { bar.alphaValue == 1 && !bar.ignoresMouseEvents && overControls(on) }
                laser.set(.pen(.ballpoint))
                run(0,58,away); let yet = bar.alphaValue; run(58,63,away); let gone = faint()
                // With a pen in hand one can write under it; at the edge it comes back.
                run(63,63.5,on); let still = faint(); run(63.5,64.6,CGPoint(x:bar.frame.midX,y:crop.minY+3)); let back = full()
                run(65,74,away); let again = faint(); laser.set(nil); run(74,75,on); let mouse = full()
                expect(yet == 1 && gone && still && back && again && mouse,"after a minute one sees through the strip, and it comes back at the edge or to the mouse \(yet) \(gone) \(still) \(back) \(again) \(mouse)")
                guide.stripHidden = false; bar.alphaValue = 1; bar.ignoresMouseEvents = false; stripUsed = CACurrentMediaTime(); stripStays = Self.stripTime
            }
            // Portrait: the bar stands at the right edge, from the corner handle up.
            let lying = guide.recordPanel?.frame.height ?? 0
            framing.change(.portrait); framing.setCrop(CGRect(x:700,y:60,width:432,height:960)); fitCameraPlace(); draw(CACurrentMediaTime())
            if let bar = guide.recordPanel, let crop = guide.screenCrop, let grip = guide.gripPanel?.frame, let row = guide.recordRow {
                row.layoutSubtreeIfNeeded()
                func inside(_ v:NSView) -> CGFloat { let r = v.convert(v.bounds,to:nil); return r.midY }
                let heights = [frameRecord,frameResolution,frameMic,frameCamera,frameMove,frameLens,frameBoard,frameCurtain,frameClear,frameLaser,framePen].map(inside)
                let up = zip(heights,heights.dropFirst()).allSatisfy { $0 < $1 }
                expect(barUpright && up && abs(bar.frame.maxX-(crop.maxX-CropGuide.margin)) <= 1 && bar.frame.minY >= grip.maxY && bar.frame.height > 5*bar.frame.width && crop.contains(bar.frame),"in an upright frame the bar is a column at the right edge, from the record button up \(bar.frame) \(crop) \(heights.map { Int($0) })")
                expect(abs(bar.frame.width-lying) <= 1,"the column is as narrow as the row is high \(bar.frame.width) \(lying) \(barGroups.joined().map { "\($0.frame.width)" })")
                let widths = row.arrangedSubviews.map(\.frame.width), cut = barButtons.filter { v in !v.isHidden && !(v.superview.map { $0.bounds.minX-0.6 <= v.frame.minX && $0.bounds.maxX+0.6 >= v.frame.maxX } ?? false) }.map { "\($0.frame) in \($0.superview?.bounds ?? .zero)" }
                expect(cut.isEmpty && (widths.max() ?? 9)-(widths.min() ?? 0) < 0.6,"every button is whole and all groups are equally wide \(widths) \(cut)")
                expect(guide.movePanel?.isVisible == true && guide.upperMovePanel?.isVisible == true,"and both handles for moving are there")
                moveColumn.toggle(isolated:isolated)
                expect(moveColumn.open && moveColumn.targetFrame.maxX == bar.frame.minX && abs(moveColumn.targetFrame.midY-(moveColumn.place?.midY ?? -99)) <= 1,"what opens from it opens to the left, beside its button \(moveColumn.targetFrame)")
                moveColumn.close()
                if let c = CGContext(data:nil,width:Int(row.bounds.width*2),height:Int(row.bounds.height*2),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) {
                    c.setFillColor(CGColor(gray:0.55,alpha:1)); c.fill(CGRect(x:0,y:0,width:row.bounds.width*2,height:row.bounds.height*2)); c.scaleBy(x:2,y:2)
                    row.window?.displayIfNeeded(); CATransaction.flush(); row.layer?.render(in:c)
                    if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE column "+png.base64EncodedString()) }
                }
            }
            // A low frame: the bar keeps its size and reaches out past the upper edge.
            framing.setCrop(CGRect(x:700,y:500,width:180,height:400)); fitCameraPlace(); draw(CACurrentMediaTime())
            if let bar = guide.recordPanel, let crop = guide.screenCrop, let row = guide.recordRow {
                expect(bar.frame.height == row.fittingSize.height.rounded(.up) && bar.frame.maxY > crop.maxY && bar.frame.maxX < crop.maxX,"in a low frame it keeps its size and overflows at the top \(bar.frame) \(crop)")
                expect(guide.movePanel?.isVisible == true && guide.upperMovePanel?.isVisible != true,"the handle under it makes room; the lower one stays")
            }
            // Over a corner the pointer shows what the corner does.
            if let resize = guide.grip, let move = guide.upperMoveGrip {
                let a = resize.bounds, b = move.bounds
                let in1 = resize.pointer(at:CGPoint(x:a.maxX-5,y:5)) === FramePointer.resize, in2 = move.pointer(at:CGPoint(x:b.maxX-5,y:b.maxY-5)) === FramePointer.move
                let out = resize.pointer(at:CGPoint(x:2,y:a.maxY-2)) === NSCursor.arrow
                expect(in1 && in2 && out && FramePointer.resize !== NSCursor.crosshair,"the pointer turns into resize or move arrows over the corners \(in1) \(in2) \(out)")
            }
            // For the audience: an arrow, but none where the pointer means moving or resizing, nor while somebody types.
            if let crop = guide.screenCrop, let grip = guide.gripPanel?.frame, let bar = guide.topPanel?.frame {
                let middle = CGPoint(x:crop.midX,y:crop.maxY+30), wanted = cameraWanted
                let plain = outputArrow(middle,typedAgo:9,movedAgo:1), typing = outputArrow(middle,typedAgo:1,movedAgo:9)
                let corner = outputArrow(CGPoint(x:grip.maxX-4,y:grip.minY+4),typedAgo:9,movedAgo:1), side = Tilt.corners(CGRect(x:0,y:0,width:200,height:100)), byEdge = DragHints.grip(CGPoint(x:6,y:50),side,[.left],within:10) == .across && DragHints.grip(CGPoint(x:60,y:50),side,[.left],within:10) == nil && DragHints.grip(CGPoint(x:-2,y:50),side,[.left],within:10) == nil
                let onBar = outputArrow(CGPoint(x:bar.midX,y:bar.midY),typedAgo:9,movedAgo:1)
                guide.carried = true; let carrying = outputArrow(middle,typedAgo:9,movedAgo:1), shape = dragPointer; guide.carried = false
                expect(wanted && plain != nil && onBar == nil && typing == nil && corner == nil && byEdge && carrying == nil && shape === FramePointer.move && dragPointer == nil,"the audience sees only the ordinary arrow, not over MangoFrame's bars, and the pointer keeps its shape while dragging \(plain != nil) \(onBar == nil) \(typing == nil) \(corner == nil) \(byEdge) \(carrying == nil)")
                // The × on the picture.
                if let x = cameraCloseFrame(), let picture = cameraScreenRect() {
                    let hits = guide.upperMovePanel.map { $0.isVisible && $0.frame.intersects(x) } ?? false
                    expect(picture.contains(x) && x.midY > picture.midY && x.midX > picture.midX && !hits,"a × in the picture's upper right corner, beside the frame's handle")
                } else { expect(false,"a place for the × on the picture") }
            }
            // Dragged towards the projector, the pointer stays on the frame's screen.
            let own = CGRect(x:0,y:0,width:1728,height:1117)
            expect(own.contains(Self.inside(CGPoint(x:2400,y:500),own)) && Self.inside(CGPoint(x:2400,y:500),own).y == 500 && own.contains(Self.inside(CGPoint(x:-5,y:-90),own)) && Self.inside(CGPoint(x:9,y:9),own) == CGPoint(x:9,y:9),"while the frame is dragged the pointer is kept on its own screen")
            // The arrows button is a handle too: a drag moves the frame, a click opens the column.
            let stood = framing.crop
            frameMove.drag(CGPoint(x:1,y:1)); let still = !frameMove.dragging
            frameMove.drag(CGPoint(x:-40,y:25))
            let goal = framing.target, at = CGPoint(x:stood.minX-40,y:stood.minY+25)
            let carried = guide.isDragging && frameMove.dragging && goal.origin == at && goal.size == stood.size
            frameMove.drop()
            expect(still && carried && !guide.isDragging && !moveColumn.open && framing.target.minX == stood.minX-40,"dragging the arrows button moves the frame like the corner handles, and opens nothing")
            framing.setCrop(stood); draw(CACurrentMediaTime())
            // The camera's places in a portrait frame.
            let tallArea = CGRect(x:0,y:0,width:864,height:1920)
            let half = CameraLayout.half.quad(in:tallArea,aspect:16.0/9), low = CameraLayout.corner.quad(in:tallArea,aspect:16.0/9), lowLeft = CameraLayout.corner.quad(in:tallArea,aspect:16.0/9,left:true)
            let below = half.bounds == CGRect(x:0,y:960,width:864,height:960) && low.bounds == CGRect(x:591,y:1434,width:273,height:486) && lowLeft.bounds == CGRect(x:0,y:1434,width:273,height:486)
            func up(_ l:CameraLayout,_ left:Bool = false) -> CGRect { l.quad(in:tallArea,aspect:16.0/9,left:left).bounds }
            let aboveIt = up(.halfTop) == CGRect(x:0,y:0,width:864,height:960) && up(.cornerTop) == CGRect(x:591,y:0,width:273,height:486) && up(.cornerTop,true) == CGRect(x:0,y:0,width:273,height:486)
            let wholeLow = CameraLayout.whole.quad(in:tallArea,aspect:16.0/9), wholeHigh = CameraLayout.wholeTop.quad(in:tallArea,aspect:16.0/9), uncut = CGRect(x:0,y:0,width:1,height:1)
            expect(wholeLow.bounds == CGRect(x:0,y:1434,width:864,height:486) && wholeHigh.bounds == CGRect(x:0,y:0,width:864,height:486) && close(wholeLow.crop,uncut) && close(wholeHigh.crop,uncut),"the whole camera picture as wide as the frame, not cut, at the bottom or the top")
            let middleCut = abs(half.crop.midX-0.5) < 1e-9 && abs(low.crop.midX-0.5) < 1e-9 && abs(half.crop.width*16/9-0.9) < 1e-6 && abs(low.crop.width*16/9-0.5625) < 0.002
            expect(below && aboveIt && middleCut,"portrait: the lower or upper half over the full width, or a 9:16 corner as high as the frame's width × 9/16, cut around the middle")
            expect(cameraPlaces == [.full,.wholeTop,.halfTop,.half,.whole,.cornerTop,.corner] && cameraLayout == .full,"nothing slanted in a portrait frame")
            let s = Self.cameraGestureStep
            func drag(_ x:CGFloat,_ y:CGFloat) -> String {
                cameraGesture(0,0); cameraGesture(1,x*s/2,y*s/2); cameraGesture(2,x*s,y*s)
                if let g = cameraGlide { stepCameraGlide(g+1) }
                return "\(cameraLayout)"+(cameraLayout.isCorner ? cameraOnLeft ? " left" : " right" : "")
            }
            let moves: [(CGFloat,CGFloat)] = [(0,1),(1,0),(-1,0),(0,-1),(1,1),(-1,-1),(0,-1),(-1,0),(1,1),(1,-1),(0,1),(0,-1),(-1,1),(1,0),(0,1),(0,-2),(0,2),(-1,0),(1.2,-0.8),(0,2),(0,-1),(0,1),(0,-4),(1,0),(0,-1),(-1,0),(0,1)]
            let walk: [String] = moves.map { drag($0.0,$0.1) }
            let route = ["half","corner right","half","full","corner right","full","halfTop","cornerTop left","full","cornerTop right","corner right","cornerTop right","full","full","half","halfTop","half","corner left","full","whole","half","whole","wholeTop","cornerTop right","cornerTop right","halfTop","full"]
            expect(walk == route,"down, right, up and diagonal drags, above and below: "+walk.joined(separator:", "))
            // A new move on the way goes on at the speed of the old one, also back again.
            var jerk: CGFloat = 0, fastest: CGFloat = 0, kept = true
            for (a,b) in [(CameraLayout.half,CameraLayout.cornerTop),(.half,.full),(.corner,.halfTop),(.whole,.halfTop)] {
                placeCamera((.full,false)); if let g = cameraGlide { stepCameraGlide(g+1) }
                placeCamera((a,false))
                guard let g = cameraGlide else { continue }
                let at = g+Self.cameraGlideTime*0.45, dt = 0.004
                func box(_ t:Double) -> CGRect { stepCameraGlide(t); return gpu.cameraQuad(in:tallArea,aspect:16.0/9).bounds }
                let p = box(at-dt), q = box(at)
                placeCamera((b,true))
                guard let g2 = cameraGlide else { continue }
                let start = box(g2), next = box(g2+dt), was = CGPoint(x:q.midX-p.midX,y:q.midY-p.midY), now = CGPoint(x:next.midX-start.midX,y:next.midY-start.midY)
                fastest = max(fastest,hypot(was.x,was.y))
                jerk = max(jerk,hypot(now.x-was.x,now.y-was.y)/max(0.01,hypot(was.x,was.y)))
                if abs(start.midX-q.midX) > 0.5 || abs(start.midY-q.midY) > 0.5 { kept = false }
                for k in 0...20 { stepCameraGlide(g2+Self.cameraGlideTime*Double(k)/20); let r = gpu.cameraQuad(in:tallArea,aspect:16.0/9).bounds
                    if !tallArea.insetBy(dx:-2,dy:-2).contains(r) { kept = false } }
                stepCameraGlide(g2+1)
            }
            expect(kept && fastest > 1 && jerk < 0.5,String(format:"a new move of the camera picture goes on at the speed of the old one: at most %.0f%% of it changes at once, and it stays in the frame \(kept)",jerk*100))
            // From the whole frame to the lower half and to a corner nothing is stretched on the way.
            func stretch() -> CGFloat {
                let q = gpu.cameraQuad(in:tallArea,aspect:16.0/9), b = q.bounds
                let x: CGFloat = b.width/(q.crop.width*16.0/9), y: CGFloat = b.height/q.crop.height
                return x/y
            }
            var worst: CGFloat = 0, inside = true
            let round: [(CameraLayout,Bool)] = [(.half,false),(.full,false),(.cornerTop,true),(.corner,false),(.full,false),(.whole,false),(.half,false),(.wholeTop,false),(.full,false)]
            for to in round {
                placeCamera((to.0,to.1))
                guard let g = cameraGlide else { continue }
                for k in 0...20 {
                    stepCameraGlide(g+Self.cameraGlideTime*Double(k)/20)
                    let q = gpu.cameraQuad(in:tallArea,aspect:16.0/9)
                    worst = max(worst,abs(stretch()-1))
                    if q.crop.minX < -1e-6 || q.crop.maxX > 1.000001 || q.crop.minY < -1e-6 || q.crop.maxY > 1.000001 { inside = false }
                }
                stepCameraGlide(g+1)
            }
            expect(worst < 0.004 && inside,"on the way between two places the picture keeps its proportions, it is only cut differently: \(worst)")
            // Two pixels off the edges.
            let wasWide = gpu.frameWidth
            gpu.frameWidth = 864; gpu.cameraGap = true   // 12 of 1920: 12 here, 5.4 in the wide frame below
            func placed(_ l:CameraLayout,_ left:Bool = false,_ r:CGRect? = nil) -> CameraQuad { gpu.cameraLayout = l; gpu.cameraOnLeft = left; return gpu.cameraQuad(in:r ?? tallArea,aspect:16.0/9) }
            let wide = CGRect(x:0,y:0,width:864,height:486)
            var flushed = true
            for l in [CameraLayout.full,CameraLayout.half,CameraLayout.halfTop] {
                let q: CameraQuad = placed(l), b = q.bounds
                if q.edged != 0 || b.minX != 0 || b.width != 864 { flushed = false }
            }
            let lowGap: CameraQuad = placed(.corner), highGap: CameraQuad = placed(.cornerTop,true)
            let sideGap: CameraQuad = placed(.small,false,wide), stripGap: CameraQuad = placed(.portrait,false,wide)
            let cinemaGap: CameraQuad = placed(.full,false,CGRect(x:0,y:0,width:864,height:388.8))
            gpu.cameraGap = false; gpu.cameraLayout = cameraLayout; gpu.cameraOnLeft = cameraOnLeft; gpu.frameWidth = wasWide
            let lowBox = CGRect(x:579,y:1422,width:273,height:486), highBox = CGRect(x:12,y:12,width:273,height:486), cinemaBox = cinemaGap.bounds
            func near(_ a:CGRect,_ b:CGRect) -> Bool { abs(a.minX-b.minX) < 1e-6 && abs(a.minY-b.minY) < 1e-6 && abs(a.width-b.width) < 1e-6 && abs(a.height-b.height) < 1e-6 }
            let corners = near(lowGap.bounds,lowBox) && near(highGap.bounds,highBox) && lowGap.edged == 1
            let sides = abs(sideGap.bounds.maxX-858.6) < 1e-6 && sideGap.edged == 1 && stripGap.edged == 0 && stripGap.bounds.maxX == 864
            let cutEnd: CGFloat = abs(cinemaBox.maxY-383.4)
            let cut = cinemaGap.edged == 1 && abs(cinemaBox.minY-5.4) < 1e-6 && cutEnd < 1e-6
            let across: CGFloat = cinemaGap.bounds.width/(cinemaGap.crop.width*16.0/9), down: CGFloat = cinemaGap.bounds.height/cinemaGap.crop.height
            expect(flushed && corners && sides && cut && abs(across/down-1) < 0.01,"12 pixels in 1920 off one or two edges of the frame, flush when three or four are shared: \(flushed) \(corners) \(sides) \(cut) \(across/down)")
            _ = drag(1,1); draw(CACurrentMediaTime())
            if let r = cameraScreenRect(), let crop = guide.screenCrop { expect(abs(r.maxX-crop.maxX) <= 1 && abs(r.minY-crop.minY) <= 1 && abs(r.height-crop.width*9/16) <= 1,"the corner is the frame's lower right") }
            expect(cameraSide.isEnabled && Set(cameraColumn.views.compactMap { ($0 as? NSButton)?.tag }).isSuperset(of:[CameraLayout.half.rawValue]) && !cameraColumn.views.contains { $0 === cameraLayoutButtons[CameraLayout.slant.rawValue] },"L R works there, and the column has only portrait places")
            framing.change(shape); fitCameraPlace()
            expect(cameraLayout == .smallBelow && cameraPlaces.contains(.slant) && !cameraPlaces.contains(.half),"back in a wide frame the lower corner becomes the small picture in its lower corner")
            framing.change(.tall); fitCameraPlace(); draw(CACurrentMediaTime())
            let box = guide.screenCrop ?? .zero, shapeNow: CGFloat = box.width/max(1,box.height)
            let sixteen = cameraPlaces == CameraLayout.upright && cameraLayout == .corner && abs(shapeNow-0.5625) < 0.01
            expect(sixteen,"9:16 has the same camera places as 9:20")
            framing.change(shape); framing.setCrop(cropWas); draw(CACurrentMediaTime())
            if let m = cameraZoomMotion { stepCameraZoom(m.start+1) }
            setCameraLayout(.full); setCameraSide(left:false)
            if let g = cameraGlide { stepCameraGlide(g+1) }
            cameraZoom.performClick(nil)
            if let m = cameraZoomMotion {
                stepCameraZoom(m.start+Self.cameraZoomTime/2)
                let middle = gpu.cameraZoom
                stepCameraZoom(m.start+1)
                expect(abs(middle-1.125)<0.01 && gpu.cameraZoom == 1.25 && cameraZoom.title == "−" && cameraZoomMotion == nil,"+ glides the camera to 1.25× and turns into −")
            } else { expect(false,"camera zoom glides") }
            cameraZoom.performClick(nil); stepCameraZoom(CACurrentMediaTime()+1)
            expect(!cameraZoomed && gpu.cameraZoom == 1 && cameraZoom.title == "+","− glides back to 1×")
            cameraMirror.performClick(nil)
            expect(cameraMirrored && gpu.mirrorCamera,"mirror button turns the mirror on")
            cameraMirror.performClick(nil)
            expect(!cameraMirrored && !gpu.mirrorCamera,"and off")
            setCameraLayout(.full)
            guide.hide(); expect(!p.isVisible,"camera hides with the frame")
            draw(CACurrentMediaTime()); expect(p.isVisible,"camera returns with the frame")
        } else { expect(false,"camera panel created") }
        cameraWanted = false
        guide.setCamera(nil); syncCameraBar(); draw(CACurrentMediaTime())
        expect(guide.cameraPanel == nil && cameraPlace.isHidden && cameraSide.isHidden && !cameraColumn.open,"camera off hides its buttons")
        if chosenCamera == nil {
            setCamera(true)
            expect(!cameraWanted && camera == nil && cameraNote?.hasPrefix("No camera") == true,"missing camera is explained")
            cameraNote = nil
        }

        // The recording's bar along the lower edge.
        guide.progress = 0.25; guide.border = .recording; draw(CACurrentMediaTime())
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let flashes = guide.restLayer.animation(forKey:"flash") != nil, calm = guide.glowLayer.animationKeys()?.isEmpty ?? true
        guide.border = .paused
        expect((still || flashes) && calm && guide.restLayer.animation(forKey:"flash") == nil && guide.restLayer.opacity < 0.5,"what is left of the longest video flashes green while recording, the frame itself is steady, and paused nothing flashes")
        guide.progress = nil
        guide.border = .normal
        framing.setCrop(old); draw(CACurrentMediaTime())
    }

    func recordRow() -> [NSView] { barButtons.filter { !$0.isHidden } }
    /// The renderer's own camera picture: solid, in place, in every layout, and hidden by blanking.
    private func checkCameraOutput(_ expect:(Bool,String)->Void) {
        // Three bands: left quarter, middle half and right quarter, for the zoom and mirror checks.
        let left: [UInt8] = [40,200,90,255], middle: [UInt8] = [200,60,30,255], right: [UInt8] = [30,40,210,255]
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil,640,480,kCVPixelFormatType_32BGRA,
            [kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
        guard let picture = made else { expect(false,"synthetic camera picture"); return }
        CVPixelBufferLockBaseAddress(picture,[])
        let p = CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to:UInt8.self), row = CVPixelBufferGetBytesPerRow(picture)
        for y in 0..<480 { for x in 0..<640 { for k in 0..<4 { p[y*row+x*4+k] = (x < 160 ? left : x < 480 ? middle : right)[k] } } }
        CVPixelBufferUnlockBaseAddress(picture,[])
        gpu.accept(Frame(buffer:pattern(CGSize(width:1920,height:1080)).buffer,time:0,pattern:false))
        var f = Framing(CGSize(width:1920,height:1080))
        let plain = gpu.probe(f,w:640,h:360), old = gpu.revision
        func shows(_ b:[UInt8],_ x:Int,_ y:Int,_ c:[UInt8]) -> Bool { (0..<3).allSatisfy { abs(Int(b[4*(y*640+x)+$0])-Int(c[$0])) <= 2 } }
        func same(_ b:[UInt8],_ x:Int,_ y:Int) -> Bool { (0..<3).allSatisfy { b[4*(y*640+x)+$0] == plain[4*(y*640+x)+$0] } }
        expect(gpu.acceptCamera(picture) && gpu.revision != old,"camera picture reaches the renderer and renews the movie frame")
        gpu.cameraLayout = .full
        let whole = gpu.probe(f,w:640,h:360)
        // 4:3 picture at full height: 480 wide, from x 80 to 560.
        expect(shows(whole,100,180,left) && shows(whole,320,180,middle) && shows(whole,540,180,right) && same(whole,70,180) && same(whole,570,180),"whole camera picture, centred and solid in the output")
        // This 4:3 camera is narrower than the 16:9 frame: zoom widens it to fill the frame, bars included.
        gpu.cameraZoom = CameraLayout.zoomStep
        let near = gpu.probe(f,w:640,h:360)
        expect(shows(near,20,180,left) && shows(near,320,180,middle) && shows(near,620,180,right) && gpu.revision != old,"zoom fills the frame with a narrower camera")
        gpu.cameraLayout = .portrait; gpu.cameraZoom = 2
        let tight = gpu.probe(f,w:640,h:360)
        expect(shows(tight,500,180,middle) && shows(tight,639,180,middle),"zoom ×2 shows the middle of a side panel")
        gpu.cameraLayout = .full
        gpu.cameraZoom = 1
        gpu.mirrorCamera = true
        let turned = gpu.probe(f,w:640,h:360)
        expect(shows(turned,100,180,right) && shows(turned,540,180,left),"mirror swaps the camera's left and right in the output")
        gpu.mirrorCamera = false
        gpu.cameraLayout = .portrait
        let strip = gpu.probe(f,w:640,h:360)
        expect(shows(strip,500,180,middle) && same(strip,420,180) && shows(strip,639,0,middle) && shows(strip,639,359,middle),"portrait strip at the right edge, full height")
        gpu.cameraOnLeft = true
        let leftStrip = gpu.probe(f,w:640,h:360)
        expect(shows(leftStrip,100,180,middle) && same(leftStrip,220,180) && shows(leftStrip,0,0,middle),"L puts the strip on the left edge")
        gpu.cameraOnLeft = false
        gpu.cameraLayout = .slant
        let tilt = gpu.probe(f,w:640,h:360)
        // 360/2.22 = 162 wide: far (left) side 82% tall, centred; right side full height.
        expect(shows(tilt,560,180,middle) && same(tilt,480,4) && shows(tilt,480,40,middle) && shows(tilt,638,2,middle) && same(tilt,470,180),"tilted panel drawn in perspective")
        gpu.cameraLayout = .small
        let tiny = gpu.probe(f,w:640,h:360)
        expect(shows(tiny,600,180,middle) && same(tiny,600,60) && same(tiny,600,300) && same(tiny,540,180),"small tilted panel, half size on the right")
        // Off the edges: the slide in the gap and in the round corner, a fine lighter line, then the picture.
        // In an upright frame, 360 × 640: the corner place is 114 × 203 at the lower right, moved 4 (12 in 1920) up and to the left.
        var tall = Framing(CGSize(width:1920,height:1080)); tall.change(.tall)
        gpu.cameraGap = true; gpu.frameWidth = 360; gpu.cameraLayout = .corner
        let apart = gpu.probe(tall,w:360,h:640)
        _ = gpu.acceptCamera(nil); let bare = gpu.probe(tall,w:360,h:640); _ = gpu.acceptCamera(picture)
        gpu.cameraGap = false
        if let c = CGContext(data:nil,width:360,height:640,bitsPerComponent:8,bytesPerRow:1440,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                             bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let to = c.data {
            apart.withUnsafeBytes { to.copyMemory(from:$0.baseAddress!,byteCount:360*640*4) }
            if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE gap "+png.base64EncodedString()) }
        }
        func at(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { let i = 4*(y*360+x); return [Int(b[i]),Int(b[i+1]),Int(b[i+2])] }
        func free(_ x:Int,_ y:Int) -> Bool { at(apart,x,y) == at(bare,x,y) }
        let onLine = at(apart,242,520)[1], within = at(apart,254,520)[1]
        let slide = free(358,520) && free(300,638) && free(355,635) && free(242,433) && free(240,520)
        let inside = zip(at(apart,295,520),middle).allSatisfy { abs($0-Int($1)) <= 2 }
        expect(slide && inside && !free(242,520) && onLine > within,"round corners, a fine line and some of the slide around the camera in the output: \(slide) \(inside) \(onLine) \(within)")
        // The ordinary arrow is drawn into the output, under the camera.
        gpu.cameraLayout = .full; _ = gpu.acceptCamera(nil)
        let revision = gpu.revision
        gpu.arrow = CGPoint(x:960,y:540)
        let pointed = gpu.probe(f,w:640,h:360), size = NSCursor.arrow.image.size
        var changed = 0, stray = 0
        for y in 0..<360 { for x in 0..<640 where !same(pointed,x,y) { changed += 1; if abs(x-320) > Int(size.width)+4 || abs(y-180) > Int(size.height)+4 { stray += 1 } } }
        gpu.arrow = nil
        expect(gpu.revision > revision && changed > 8 && stray == 0 && gpu.probe(f,w:640,h:360) == plain,"the ordinary arrow shows in the output, at the mouse: \(changed) \(stray)")
        _ = gpu.acceptCamera(picture)
        gpu.cameraLayout = .full
        // Transparency reaches the output: a green picture lets the slide through, a skin colour stays.
        func paint(_ c:[UInt8]) {
            CVPixelBufferLockBaseAddress(picture,[])
            for y in 0..<480 { for x in 0..<640 { for k in 0..<4 { p[y*row+x*4+k] = c[k] } } }
            CVPixelBufferUnlockBaseAddress(picture,[])
            _ = gpu.acceptCamera(picture)
        }
        func away(_ c:[UInt8],_ key:CameraKeyColor) -> Int {
            paint(c); gpu.cameraKeyColor = key; gpu.cameraKeyStrength = 0.75
            let b = gpu.probe(f,w:640,h:360), i = 4*(90*640+200)
            return (0..<3).map { abs(Int(b[i+$0])-Int(c[$0])) }.max() ?? 0
        }
        let rev = gpu.revision
        expect(away([64,176,0,255],.green) > 60 && gpu.revision > rev,"green lets the slide through in the output")
        expect(away([199,199,199,255],.gray) >= 20 && away([199,199,199,255],.black) <= 2,"light gray is a key of its own")
        expect(away([140,166,217,255],.green) <= 3 && away([140,166,217,255],.gray) <= 3 && away([140,166,217,255],.white) <= 3,"a face stays solid")
        let close = away([215,215,215,255],.gray)
        expect(close > 2,"a gray near the key is partly see-through")
        expect(away([140,166,217,255],.all) > 20 && away([20,20,20,255],.all) > 60,"A makes every colour half see-through")
        gpu.cameraKeyStrength = 0; gpu.cameraKeyColor = .green
        f.setBlank(true)
        expect(gpu.probe(f,w:64,h:36).enumerated().allSatisfy { $0.offset%4 == 3 || $0.element == 0 },"blank hides the camera too")
        f.setBlank(false)
        expect(gpu.acceptCamera(nil) && gpu.probe(f,w:640,h:360) == plain,"output is clean again without the camera")
        setPattern()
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
        let logo = LogoIntro.panel(center:.zero,still:true)
        if let v = logo.contentView { show("logo",v) }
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
final class CameraStandIn: NSView {
    override func draw(_ r:NSRect) {
        NSColor(srgbRed:0.25,green:0.36,blue:0.45,alpha:1).setFill(); bounds.fill()
        NSColor(srgbRed:0.85,green:0.72,blue:0.60,alpha:1).setFill()
        let d = bounds.height*0.42
        NSBezierPath(ovalIn:CGRect(x:bounds.midX-d/2,y:bounds.midY-d*0.2,width:d,height:d)).fill()
    }
}
/// A view as a picture in the check's report.
func picturesOf(_ name:String,_ view:NSView?,_ k:CGFloat = 2) {
    guard let view, view.bounds.width > 0 else { return }
    view.layoutSubtreeIfNeeded()
    let s = view.bounds.size
    guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(s.width*k),pixelsHigh:Int(s.height*k),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                                     colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { return }
    rep.size = s; view.cacheDisplay(in:view.bounds,to:rep)
    if let png = rep.representation(using:.png,properties:[:]) { print("PICTURE \(name) "+png.base64EncodedString()) }
}
