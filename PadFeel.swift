import AppKit
import ScreenCaptureKit

/// The pen's place.
/// While nothing is being drawn the pen is the system pointer itself: macOS moves it, MangoFrame only shows a pen there. So
/// it goes wherever the mouse goes, over buttons and out of the frame, and nothing can hold it back.
/// While the button is down, macOS still gives every movement, and MangoFrame only takes the acceleration out: the pen
/// never goes faster for each movement of the hand than the pointer usually does at the speed of writing. When the button
/// comes up, the hidden pointer is put where the line ended, once.
struct PenPath {
    /// With acceleration the pen is the system pointer while drawing, too.
    var acceleration = false
    /// Where the pen is while something is being drawn without acceleration, and nil at all other times.
    private(set) var at: CGPoint?
    private(set) var time = 0.0
    /// The system pointer's place in the last event and its last movement, and where it has been put since.
    private var base: CGPoint?, last = CGPoint.zero, put: (shift:CGPoint,at:Double)?
    private var speed: CGFloat = 0
    /// Points the pointer went and counts the device gave: just now, and at the usual speed of writing.
    private var now = (way:CGFloat(0),counts:CGFloat(0)), usual = (way:CGFloat(0),counts:CGFloat(0))
    /// Usual writing, in points a second.
    static let slow: CGFloat = 60, writing: CGFloat = 400
    /// How far the pen goes for a movement of the hand, against the usual.
    static var quick: CGFloat = 1
    /// For the notes.
    private(set) var pointerWay: CGFloat = 0, penWay: CGFloat = 0, strokes = 0, farthest: CGFloat = 0
    var usualGain: CGFloat { usual.counts > 20 ? usual.way/usual.counts : 0 }

    mutating func reset() { at = nil; base = nil; put = nil; last = .zero; speed = 0; now = (0,0) }
    mutating func clearNotes() { pointerWay = 0; penWay = 0; strokes = 0; farthest = 0 }

    /// The event's place. Just after the pointer was put elsewhere, events that were already on their way still tell the
    /// old place: the hand does not jump, so the place that goes on like before is the right one.
    private mutating func settle(_ place:CGPoint,_ t:Double) -> CGPoint {
        guard let q = put, let b = base else { return place }
        guard t-q.at < 0.2 else { put = nil; return place }
        let moved = CGPoint(x:place.x+q.shift.x,y:place.y+q.shift.y)
        func off(_ p:CGPoint) -> CGFloat { hypot(p.x-b.x-last.x,p.y-b.y-last.y) }
        if off(place) <= off(moved) { put = nil; return place }
        return moved
    }
    /// One movement of the system pointer, and how much of it is left without acceleration.
    private mutating func step(_ d:CGPoint,_ counts:CGPoint,_ t:Double) -> CGFloat {
        let dt = t-time, span = CGFloat(max(0.002,min(0.05,dt)))
        time = t; last = d
        if dt > 0.1 { speed = 0; now = (0,0); last = .zero }
        let way = hypot(d.x,d.y), n = hypot(counts.x,counts.y)
        speed += (way/span-speed)*(1-exp(-span/0.04))
        guard n > 0 else { return 1 }
        let k = exp(-span/0.05), f = exp(-span/4)
        now = (now.way*k+way,now.counts*k+n)
        if speed > Self.slow, speed < Self.writing, way/span < Self.writing { usual = (usual.way*f+way,usual.counts*f+n) }
        guard usualGain > 0, now.way > 0 else { return 1 }
        return max(0.2,min(1,usualGain*now.counts/now.way))
    }
    /// Not drawing: the pen is where the system pointer is.
    mutating func hover(_ place:CGPoint,_ counts:CGPoint,_ t:Double) -> CGPoint {
        let p = settle(place,t)
        if let b = base { _ = step(CGPoint(x:p.x-b.x,y:p.y-b.y),counts,t) } else { time = t }
        base = p
        return p
    }
    /// The button goes down.
    mutating func begin(_ place:CGPoint,_ t:Double) -> CGPoint {
        let p = settle(place,t)
        base = p; time = t; strokes += 1
        speed = 0; now = (0,0)
        at = acceleration ? nil : p
        return p
    }
    /// The hand moves with the button down. `edge` is macOS's own movement where the pointer stands at the screen's edge.
    mutating func draw(_ place:CGPoint,_ counts:CGPoint,_ t:Double,edge:CGPoint? = nil) -> CGPoint {
        guard let from = at else { return hover(place,counts,t) }
        let p = settle(place,t), b = base ?? p, d = edge ?? CGPoint(x:p.x-b.x,y:p.y-b.y)
        let k = step(d,counts,t)*Self.quick, q = CGPoint(x:from.x+d.x*k,y:from.y+d.y*k)
        base = p; at = q
        pointerWay += hypot(d.x,d.y); penWay += hypot(d.x,d.y)*k; farthest = max(farthest,hypot(p.x-q.x,p.y-q.y))
        return q
    }
    mutating func keep(_ p:CGPoint) { if at != nil { at = p } }
    /// The button comes up: where the system pointer has to be put, or nil when it is there.
    mutating func end(_ t:Double) -> CGPoint? {
        guard let p = at else { return nil }
        at = nil
        guard let b = base, hypot(b.x-p.x,b.y-p.y) > 0.6 else { return nil }
        put = (CGPoint(x:p.x-b.x,y:p.y-b.y),t); base = p
        return p
    }
}

/// How often the trackpad or mouse tells the hand's place while one writes, for the notes.
struct PadRate {
    private(set) var n = 0, time = 0.0, between = 0
    private var last = 0.0
    mutating func add(_ e:NSEvent) {
        let dt = e.timestamp-last; last = e.timestamp
        guard dt > 0, dt < 0.03 else { return }
        n += 1; time += dt
        let p = e.cgEvent?.location ?? .zero
        if p.x != p.x.rounded() || p.y != p.y.rounded() { between += 1 }
    }
    var perSecond: Double { time > 0 ? Double(n)/time : 0 }
}

extension Laser {
    private static func counts(_ e:NSEvent) -> CGPoint {
        guard let cg = e.cgEvent else { return .zero }
        return CGPoint(x:cg.getDoubleValueField(.eventUnacceleratedPointerMovementX),y:cg.getDoubleValueField(.eventUnacceleratedPointerMovementY))
    }
    private func plain(_ e:NSEvent) -> Bool {
        guard let app, !app.isolated, !app.synthetic else { return false }
        return e.subtype != .tabletPoint && e.subtype != .tabletProximity
    }
    /// Where the pen is on the screen for this event.
    func travel(_ event:NSEvent) -> CGPoint? {
        guard let w = event.window else { return nil }
        let place = w.convertPoint(toScreen:event.locationInWindow)
        // A tablet's pen writes where it touches.
        guard plain(event) else { pen.reset(); return place }
        if event.type == .leftMouseDown { return pen.begin(place,event.timestamp) }
        guard drawing, pen.at != nil else { return pen.hover(place,Self.counts(event),event.timestamp) }
        // The pointer cannot go on at the screen's edge, the hand can.
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx:-1,dy:-1).contains(place) }?.frame
        let atEdge = screen.map { !$0.insetBy(dx:1.5,dy:1.5).contains(place) } ?? false
        var p = pen.draw(place,Self.counts(event),event.timestamp,edge:atEdge ? CGPoint(x:event.deltaX,y:-event.deltaY) : nil)
        if let s = app?.source?.frame, !s.contains(p) {
            p = CGPoint(x:min(max(p.x,s.minX),s.maxX-1),y:min(max(p.y,s.minY+1),s.maxY)); pen.keep(p)
        }
        return p
    }
    /// The button is up, or the pen is put away: from here on the pointer is the system's, starting where the line ended.
    func liftPen() {
        guard let p = pen.end(CACurrentMediaTime()), let main = NSScreen.screens.first else { return }
        CGWarpMouseCursorPosition(CGPoint(x:p.x,y:main.frame.maxY-p.y))
        // Without this macOS ignores the mouse for a quarter of a second.
        CGAssociateMouseAndMouseCursorPosition(1)
    }
    /// The pen's own place while it is drawing, or nil when the system pointer is right.
    var penPointer: CGPoint? { drawing ? pen.at : nil }
    /// A button that came up unnoticed must not leave a line hanging on the pointer.
    func watchButton(_ now:Double) {
        guard drawing, let app, !app.isolated, !app.synthetic, now-pen.time > 0.3, NSEvent.pressedMouseButtons & 1 == 0 else { return }
        end(at:now); liftPen()
    }
    /// One line for each use of a pen, in build/pen-feel.txt beside the app.
    func notePad() {
        defer { pen.clearNotes(); reports = PadRate() }
        guard let app, !app.isolated, !app.synthetic, pen.strokes > 2 else { return }
        App.note("pen-feel.txt",String(format:"acceleration %@, %d strokes, pointer %.0f points, pen %.0f (%.0f%%), apart at most %.0f, usual gain %.3f, %.0f places a second, %d of %d between whole points",
                          pen.acceleration ? "on" : "off",pen.strokes,Double(pen.pointerWay),Double(pen.penWay),100*Double(pen.penWay/max(1,pen.pointerWay)),Double(pen.farthest),Double(pen.usualGain),reports.perSecond,reports.between,reports.n))
    }
}

/// Whether the letters are somebody's text: after typing or a click in another app they are, until the mouse is moved again.
struct KeyGuard {
    var text = false
    private var from = CGPoint.zero
    static let nudge: CGFloat = 30
    mutating func typed(at p:CGPoint) { text = true; from = p }
    mutating func moved(to p:CGPoint) { if text, hypot(p.x-from.x,p.y-from.y) > Self.nudge { text = false } }
}

extension App {
    /// Pen, laser or mouse, from the keyboard. The letter of the tool in use changes to its other colour.
    func chooseTool(_ t:Hotkeys.Tool) {
        let now = CACurrentMediaTime()
        ownKeyAt = now
        penColumn.close(); laserColorColumn.close()
        if !laser.on, t != .mouse { switchedAt = now }
        switch t {
        case .pen: if laser.mode?.isPen == true { flipInk() } else { penForBoard = false; laser.set(.pen(laser.penStyle)) }
        case .laser: if laser.mode == .laser { flipInk() } else { laser.set(.laser) }
        case .mouse: laser.set(nil); keyGuard.text = false
        }
    }
    func flipInk() {
        guard let kind = laser.mode, let other = laser.colors(kind).dropFirst().first else { return }
        laser.choose(other,for:kind); saveInks()
        nibLooked = -1e9
        syncLaserButton()
    }
    /// P, L and M belong to MangoFrame while nobody types: always while a tool is on, except just after a key for another
    /// app, and with the mouse while it is in the frame and was last moved, not used to click into a text.
    func syncToolKeys() {
        guard !synthetic, !isolated, !checking, !verifying, !frameCheck else { return }
        let now = CACurrentMediaTime(), mouse = NSEvent.mouseLocation, inside = guide.visible && guide.screenCrop?.contains(mouse) == true
        let recording = recorder.recording
        // The pages of a PDF, while nobody has just been typing elsewhere.
        keys.grabPaste(board.on && guide.visible && !reader.typing)
        keys.grabPages(reader.shown && !reader.typing && now-typedAt > 1.5)
        // An address is being typed into MangoFrame's own field.
        if reader.typing { keys.grabLetters([]); keys.grabPause(false); keys.grabNav(false); ownKeyAt = now; return }
        guard laser.on || inside || recording else { keys.grabLetters([]); keys.grabPause(false); keys.grabNav(false); return }
        let ago = CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.keyDown)
        if keys.letters.contains(where:{ CGEventSource.keyState(.combinedSessionState,key:CGKeyCode($0.code)) }) || keys.optionKeyDown { ownKeyAt = now }
        let typed = Self.typed(ago:ago,now:now,own:ownKeyAt) && now-ago > typedAt+0.02
        if typed { typedAt = now-ago }
        let click = now-CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.leftMouseDown), clicked = click > clickedAt+0.02
        if clicked { clickedAt = click }
        if laser.on {
            // The letter was the beginning of a word after all.
            if typed, now-switchedAt < 1 { switchedAt = -1e9; laser.set(nil); keyGuard.typed(at:mouse) }
            else { keys.grabLetters(now-typedAt > 1.5 ? [.pen,.laser,.mouse] : []) }
            keys.grabPause(recording && now-typedAt > 1.5); keys.grabNav(now-typedAt > 1.5)
            return
        }
        if typed || clicked && !overControls(mouse) { keyGuard.typed(at:mouse) }
        keyGuard.moved(to:mouse)
        lookForText(now)
        let free = now-typedAt > 1 && !keyGuard.text && textFocus != true
        keys.grabLetters(free && inside ? [.pen,.laser] : [])
        keys.grabPause(free && recording); keys.grabNav(free && inside)
    }
    /// With the Accessibility permission, whether the text cursor is in an editable text of the app in front.
    private func lookForText(_ now:Double) {
        guard now-textLooked > 0.25, !textBusy else { return }
        textLooked = now
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { textFocus = nil; return }
        textBusy = true
        DispatchQueue.global(qos:.userInitiated).async {
            let found = CaretReader.editing(pid:pid)
            DispatchQueue.main.async { self.textBusy = false; self.textFocus = found }
        }
    }
    func startKeyWatch() {
        let t = Timer(timeInterval:0.02,repeats:true) { [weak self] _ in self?.syncToolKeys() }
        t.tolerance = 0.004
        RunLoop.main.add(t,forMode:.common)
        keyWatch = t
    }
    /// The last key was somebody's typing, not one of the pen's own keys.
    static func typed(ago:Double,now:Double,own:Double) -> Bool { ago < 1.5 && now-ago > own+0.1 }
    /// The pen shows only where it writes: inside the frame, or wherever a line that began there goes.
    func penShows(_ p:CGPoint) -> Bool {
        if laser.drawing { return source.map { position($0.frame).contains(p) } ?? false }
        return guide.visible && guide.screenCrop?.contains(p) == true
    }
    @objc func toolAction(_ sender:NSMenuItem) {
        if let n = sender.representedObject as? Int, let t = Hotkeys.Tool(rawValue:n) { chooseTool(t) }
    }
    @objc func writingAcceleration(_ sender:NSMenuItem) {
        laser.pen.acceleration.toggle()
        if !isolated { UserDefaults.standard.set(laser.pen.acceleration,forKey:"WritingAcceleration") }
    }
    /// While a pen or the laser is on, the display itself asks for the pen's place just before each of its pictures, up to
    /// 120 a second, whatever else is going on.
    func syncPenLink() {
        guard laser.on, !synthetic, !isolated, let screen = source else {
            penLink?.invalidate(); penLink = nil; laser.tip = nil; laser.motion.reset(); return
        }
        if penLink != nil, penLinkScreen == screen.displayID { return }
        penLink?.invalidate()
        let link = screen.displayLink(target:self,selector:#selector(penFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum:60,maximum:120,preferred:120)
        link.add(to:.main,forMode:.common)
        penLink = link; penLinkScreen = screen.displayID
    }
    @objc func penFrame(_ link:CADisplayLink) {
        // The display's own time: evenly spaced, also when this call comes a little late.
        let t = link.timestamp
        guard laser.on, laser.motion.moving(at:t) || laser.drawing, let p = laser.motion.place(at:t) else { return }
        movePenSprite(to:penShows(p) ? p : nil)
        if laser.drawing, let q = laser.point(screen:p) {
            laser.show(tip:q,at:t-laser.motion.behind)
            laser.tick(CACurrentMediaTime(),mouse:p)
        }
    }
    /// Before sharing starts there is no live picture, so while a pen is on, a small picture of the screen is taken
    /// every second to see how light it is. Only its lightness is kept, in memory.
    func lookAtBackground(_ now:Double) {
        guard lastCapture == nil, laser.on else { if !lookingAtScreen { smallCapture = nil; smallCaptureAt = -1e9 }; return }
        guard !synthetic, !isolated, !laser.drawing, !lookingAtScreen, now-smallCaptureAt >= 1 || now < smallCaptureAt,
              let s = source, screenAllowed else { return }
        smallCaptureAt = now; lookingAtScreen = true
        let id = s.displayID, size = s.frame.size
        // The list of screens and apps is asked for again only now and then; the picture itself is cheap.
        let known = lookFilter.flatMap { $0.id == id && now-$0.at < 20 ? $0.filter : nil }
        Task { @MainActor [weak self] in
            defer { self?.lookingAtScreen = false }
            do {
                var filter = known
                if filter == nil {
                    let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
                    guard let display = content.displays.first(where:{ $0.displayID == id }) else { return }
                    let made = try Capture.filter(display,content)
                    filter = made; self?.lookFilter = (id,made,now)
                }
                guard let filter else { return }
                let config = SCStreamConfiguration()
                config.width = 480; config.height = max(1,Int((480*size.height/size.width).rounded()))
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                guard let self, self.laser.on, let map = LightMap(image) else { return }
                self.smallCapture = map
                self.laser.lookAgain()
            } catch {
                self?.lookFilter = nil
                // macOS says the permission is given but refuses: say so on the buttons.
                if (error as? SCStreamError)?.code == .userDeclined { self?.screenDenied = true; self?.syncFrameRecorder() }
                NSLog("Look at the background: %@",error.localizedDescription)
            }
        }
    }

    /// Controls keep their size up to an HD-wide screen and grow with it, to 50% larger at Ultra HD.
    static func controlScale(width:CGFloat) -> CGFloat { min(1.5,max(1,1+0.5*(width-1920)/1920)) }
    func syncControlScale() {
        guard !checking, !verifying, !frameCheck, let w = source?.frame.width else { return }
        let s = Self.controlScale(width:w)
        if abs(s-Self.uiScale) > 0.005 { applyControlScale(s) }
    }
    func applyControlScale(_ s:CGFloat) {
        Self.uiScale = s
        let k = Self.iconScale
        for (c,base) in sizeBase { c.constant = (base*k).rounded() }
        for (b,base) in fontBase { b.font = NSFont.systemFont(ofSize:(base*k).rounded(),weight:.semibold) }
        for b in symbolButtons { b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize:(15*s).rounded(),weight:.regular) }
        cameraInfo.font = .monospacedDigitSystemFont(ofSize:(11*s).rounded(),weight:.medium)
        // Ink squares are made at their final size.
        for c in penColorRows+[laserColorColumn] { c.set([]) }
        syncLaserButton(); slimBar()
        scaleBar()
        guide.refreshBar()
        dashboard.keepInsideGuide()
        dirty = true
    }
}

/// How light a small picture of the screen is, spot by spot. The picture is drawn into a bitmap of a known kind first:
/// macOS may hand it over in any pixel format, and reading only one of them left the inks without a background.
struct LightMap {
    let width: Int, height: Int
    private(set) var light: [UInt8]
    init?(_ image:CGImage) {
        width = image.width; height = image.height
        guard width > 0, height > 0 else { return nil }
        light = [UInt8](repeating:0,count:width*height)
        let w = width, h = height
        let ok = light.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                      space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        if !ok { return nil }
    }
    /// The average at points given as shares of the picture, y down.
    func lightness(_ points:[CGPoint]) -> CGFloat? {
        var sum = 0, n = 0
        for q in points where q.x >= 0 && q.y >= 0 && q.x < 1 && q.y < 1 {
            sum += Int(light[Int(q.y*CGFloat(height))*width+Int(q.x*CGFloat(width))]); n += 1
        }
        return n > 0 ? CGFloat(sum)/CGFloat(n)/255 : nil
    }
}

extension App {
    /// Option and P: pause the recording, and the same again to go on.
    func pauseKey() {
        ownKeyAt = CACurrentMediaTime()
        guard recorder.recording else { return }
        toggleClipPause()
        syncFrameRecorder()
    }
    /// Option with an arrow, plus or minus: one step, like a click on the button; held, all the way.
    func navKey(_ a:Action,_ code:Int) {
        ownKeyAt = CACurrentMediaTime()
        // With the curtain drawn, up and down are its.
        if curtain.on, a == .up || a == .down {
            nextStop(up:a == .up)
            DispatchQueue.main.asyncAfter(deadline:.now()+LecturePad.holdTime) { [weak self] in
                if Hotkeys.down(code), self?.curtain.on == true { self?.nextStop(up:a == .up,far:true) }
            }
            return
        }
        performAction(a)
        DispatchQueue.main.asyncAfter(deadline:.now()+LecturePad.holdTime) { [weak self] in
            if Hotkeys.down(code) { self?.performAction(a,held:true) }
        }
    }
}
