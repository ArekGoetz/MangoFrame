import AppKit
import ScreenCaptureKit

/// A curtain over the lower part of the frame: pulled down it shows one thing after the other. It has the colour of the
/// background, so what it hides is simply not there yet. Here one can see through it; the projector and the movie get it
/// solid. The chalkboard and the camera picture, and what is written on them, stay in front of it.
final class Curtain {
    private(set) var on = false
    /// Its upper edge, in source points from the top: it follows the hand like the frame does.
    private var edge = Soft(0)
    var y: CGFloat { edge.at }
    var goal: CGFloat { edge.goal }
    private var stepped = -1e9, leaving = false, hand = CurtainHand()
    /// The heights it is drawn to, the more the better they divide what is there.
    var stops = [CurtainStop]()
    /// The hand holds it: where it was.
    private(set) var grab: CGFloat?
    /// The background's colour, on its way to the one last found.
    private(set) var color = SIMD3<Double>(1,1,1)
    private var wanted = SIMD3<Double>(1,1,1)
    var looked = -1e9
    fileprivate(set) var panel: LecturePanel?, tab: LecturePanel?
    fileprivate let clothLayer = CALayer(), hemLayer = CALayer(), marks = CAShapeLayer()
    static let hemHeight: CGFloat = 9, seen: Float = 0.62, near: CGFloat = 9
    var moving: Bool { on && (grab != nil || edge.moving || color != wanted) }

    func open(at y:CGFloat,to goal:CGFloat) { on = true; leaving = false; edge.put(y); color = wanted; send(to:goal) }
    func send(to g:CGFloat,pace:Double = Soft.alone) { edge.goal = g; edge.pace = pace }
    func leave(to g:CGFloat) { leaving = true; grab = nil; send(to:g) }
    func take(at y:CGFloat) { edge.put(y); grab = y; hand = CurtainHand() }
    /// The hand has moved this far since it took hold.
    func pull(_ d:CGFloat,in crop:CGRect,at now:Double) {
        guard let grab else { return }
        let free = min(crop.maxY,max(crop.minY,grab+d))
        send(to:hand.move(free,now,stops.filter { $0.at > crop.minY && $0.at < crop.maxY }),pace:Soft.hand)
    }
    func letGo() { grab = nil }
    /// The background's colour as just looked at. It takes on a new one softly, except where it has only just come.
    func found(_ c:SIMD3<Double>,at t:Double,now:Bool) {
        looked = t
        let off = c-wanted
        if abs(off.x)+abs(off.y)+abs(off.z) > 0.02 { wanted = c }
        if now { color = wanted }
    }
    /// The next good place below the edge or above it; beyond the last one, everything is shown or hidden.
    func next(in crop:CGRect,up:Bool = false) -> CGFloat {
        let main = stops.filter { $0.main && $0.at > crop.minY && $0.at < crop.maxY }.map(\.at)
        return up ? main.last { $0 < goal-4 } ?? crop.minY : main.first { $0 > goal+4 } ?? crop.maxY
    }
    /// Returns true when it has left.
    func step(_ now:Double) -> Bool {
        let dt = min(0.05,max(0,now-stepped)); stepped = now
        edge.step(dt,fine:0.3)
        if color != wanted {
            color += (wanted-color)*(1-exp(-dt/0.12))
            let off = wanted-color
            if abs(off.x)+abs(off.y)+abs(off.z) < 0.006 { color = wanted }
        }
        if leaving, !edge.moving { on = false; leaving = false; return true }
        return false
    }

    /// Its edge on this screen only: a fine line and a soft shade under it. The audience sees no edge.
    static func hem() -> CGImage? {
        let h = 18
        guard let ctx = CGContext(data:nil,width:4,height:h,bitsPerComponent:8,bytesPerRow:16,space:CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue), let p = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        for y in 0..<h {
            // From the top: the line, then the shade that fades into the curtain.
            let line = y < 3, a = line ? 0.9 : 0.34*(1-Double(y-3)/Double(h-3)), c = line ? 0.45 : 0
            for x in 0..<4 { let i = 16*y+4*x; for k in 0..<3 { p[i+k] = UInt8(255*c*a) }; p[i+3] = UInt8(255*a) }
        }
        return ctx.makeImage()
    }
    /// A window blind, drawn down over something written.
    static func icon(on:Bool) -> NSImage {
        let k = App.iconScale
        return NSImage(size:NSSize(width:18*k,height:16*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            let c = on ? App.accent : NSColor(white:0.95,alpha:0.9)
            c.setStroke(); c.setFill()
            let page = NSBezierPath(roundedRect:CGRect(x:2,y:1.5,width:14,height:13),xRadius:1.6,yRadius:1.6); page.lineWidth = 1.3; page.stroke()
            for y in [CGFloat(12),9.6] { let l = NSBezierPath(); l.move(to:CGPoint(x:4.5,y:y)); l.line(to:CGPoint(x:y == 12 ? 13.5 : 11,y:y)); l.lineWidth = 1.1; l.stroke() }
            NSBezierPath(rect:CGRect(x:2,y:2,width:14,height:5.6)).fill()
            return true
        }
    }
}

/// The part of the curtain a hand can take: its edge, and the small grip in the middle of it.
final class CurtainHandle: NSView {
    var grip = false
    /// 0 takes hold, 1 moves (down is positive), 2 lets go.
    var onDrag: ((Int,CGFloat)->Void)?, onClick: (()->Void)?
    private var start: CGPoint?, moved = false, over = false
    private var words: String?
    override var toolTip: String? { get { words } set { words = newValue } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseMoved,.cursorUpdate,.inVisibleRect,.mouseEnteredAndExited],owner:self))
    }
    override func cursorUpdate(with event:NSEvent) { FramePointer.look?() }
    override func mouseMoved(with event:NSEvent) { FramePointer.look?() }
    override func mouseEntered(with event:NSEvent) { over = true; needsDisplay = true; FramePointer.look?() }
    override func mouseExited(with event:NSEvent) { over = false; needsDisplay = true; FramePointer.look?() }
    override func mouseDown(with event:NSEvent) { start = NSEvent.mouseLocation; moved = false }
    override func mouseDragged(with event:NSEvent) {
        guard let start else { return }
        let d = start.y-FramePointer.here().y
        if !moved { guard abs(d) > 3 else { return }; moved = true; onDrag?(0,0) }
        FramePointer.look?(); onDrag?(1,d)
    }
    override func mouseUp(with event:NSEvent) {
        mouseDragged(with:event)
        guard start != nil else { return }
        start = nil; needsDisplay = true
        if moved { onDrag?(2,0) } else { onClick?() }
    }
    override func draw(_ dirty:NSRect) {
        guard grip else { return }
        let r = bounds.insetBy(dx:1,dy:1), body = NSBezierPath(roundedRect:r,xRadius:r.height/2,yRadius:r.height/2)
        NSColor(white:0.10,alpha:over || start != nil ? 0.92 : 0.72).setFill(); body.fill()
        NSColor(white:1,alpha:0.28).setStroke(); body.lineWidth = 1; body.stroke()
        NSColor(white:0.96,alpha:0.95).setStroke()
        for side in [CGFloat(1),-1] {
            let a = NSBezierPath(), y = r.midY+side*r.height*0.13, w = r.height*0.24
            a.move(to:CGPoint(x:r.midX-w,y:y)); a.line(to:CGPoint(x:r.midX,y:y+side*w*0.8)); a.line(to:CGPoint(x:r.midX+w,y:y))
            a.lineWidth = max(1.4,r.height*0.075); a.lineCapStyle = .round; a.lineJoinStyle = .round; a.stroke()
        }
    }
}

extension App {
    @objc func curtainAction(_ sender:NSButton) { setCurtain(!curtain.on) }
    func setCurtain(_ on:Bool) {
        guard on != curtain.on else { return }
        let crop = framing.crop
        curtain.looked = -1e9
        if on {
            curtain.stops = []
            // It comes up from below to the first natural place, so that at least the beginning shows.
            curtain.open(at:crop.maxY,to:crop.minY+crop.height*0.3)
            lookForStops(first:true)
        } else { curtain.leave(to:crop.maxY) }
        syncTools(); pace(); dirty = true
    }
    /// A click on the grip, or Option with ↓ or ↑: to the next good place; a held key goes all the way.
    func nextStop(up:Bool = false,far:Bool = false) {
        let was = curtain.goal, crop = framing.crop
        if far { curtain.send(to:up ? crop.minY : crop.maxY) }
        else { lookForStops(); curtain.send(to:curtain.next(in:crop,up:up)) }
        if curtain.goal != was { pace(); dirty = true }
    }
    func dragCurtain(_ phase:Int,_ d:CGFloat) {
        let crop = framing.crop, k = crop.height/max(1,guide.screenCrop?.height ?? crop.height)
        switch phase {
        case 0: lookForStops(); curtain.take(at:min(crop.maxY,max(crop.minY,curtain.y)))
        case 1: curtain.pull(d*k,in:crop,at:CACurrentMediaTime())
        default: curtain.letGo()
        }
        pace()
    }
    /// Finds the natural places, and the background's colour, in what the frame shows under the curtain now: the captured
    /// picture with the PDF on it, or, while nothing is captured, a picture of the screen taken for this and forgotten at once.
    func lookForStops(first:Bool = false,colorOnly:Bool = false) {
        let f = framing!, crop = f.crop
        guard crop.width > 40, crop.height > 80, let s = source else { return }
        func use(_ base:CGImage?) {
            let rows = colorOnly ? 120 : Int(crop.height)
            guard let seen = gpu.under(f,rows,base:base) else { return }
            let columns = min(640,seen.width), k = CGFloat(seen.width)/CGFloat(columns), xs = (0..<columns).map { Int((CGFloat($0)+0.5)*k)*4 }
            var found = seen.pixels.withUnsafeBufferPointer { p in
                ScreenRows(width:columns,height:rows) { x,y in let i = y*seen.width*4+xs[x]; return SIMD3<Int32>(Int32(p[i]),Int32(p[i+1]),Int32(p[i+2])) }
            }
            curtain.found(SIMD3(found.back.z,found.back.y,found.back.x),at:CACurrentMediaTime(),now:first)
            if !colorOnly {
                for b in laser.written() where b.intersects(crop) { found.write(from:Int(b.minY-crop.minY)-1,to:Int(b.maxY-crop.minY)+2) }
                curtain.stops = CurtainStop.weighed(found.stops(),from:crop.minY)
                if first, curtain.on, curtain.grab == nil, let top = curtain.stops.first(where:{ $0.main }) { curtain.send(to:top.at) }
            }
            dirty = true; pace()
        }
        if gpu.hasPicture, live || synthetic { use(nil); return }
        guard !synthetic, !isolated, screenAllowed else { return }
        let id = s.displayID, size = s.frame.size
        Task { @MainActor [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false),
                  let display = content.displays.first(where:{ $0.displayID == id }), let filter = try? Capture.filter(display,content) else { return }
            let config = SCStreamConfiguration()
            config.width = Int(size.width); config.height = Int(size.height); config.showsCursor = false
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config), self?.curtain.on == true, self?.framing.crop == crop else { return }
            use(image)
        }
    }
    func stepCurtain(_ now:Double,mouse:CGPoint) {
        let c = curtain
        guard c.on else { return }
        // What lies there may change, and the curtain with it.
        if live, c.grab == nil, now-c.looked > 1 || now < c.looked { c.looked = now; lookForStops(colorOnly:true) }
        let gone = c.step(now), tint = SIMD3<Float>(Float(c.color.x),Float(c.color.y),Float(c.color.z))
        if gpu.curtainColor != tint { gpu.curtainColor = tint; dirty = true }
        if gone { syncTools() }
        let edge: CGFloat? = gone ? nil : c.y
        if gpu.curtain != edge { gpu.curtain = edge; laser.curtain = edge; dirty = true }
        guard !gone, guide.visible, let crop = guide.screenCrop else { c.panel?.orderOut(nil); c.tab?.orderOut(nil); return }
        let k = crop.height/max(1,framing.crop.height), down = min(crop.height,max(0,(c.y-framing.crop.minY)*k)), at = crop.maxY-down
        if c.panel == nil { makeCurtain(crop) }
        guard let p = c.panel, let tab = c.tab, let root = p.contentView?.layer else { return }
        if p.frame != crop { p.setFrame(crop,display:false) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        c.clothLayer.backgroundColor = CGColor(colorSpace:CGColorSpaceCreateDeviceRGB(),components:[CGFloat(c.color.x),CGFloat(c.color.y),CGFloat(c.color.z),1])
        c.clothLayer.frame = CGRect(x:0,y:0,width:crop.width,height:crop.height-down)
        let high = (Curtain.hemHeight*max(crop.width,crop.height)/1920).rounded(.up)
        c.hemLayer.frame = CGRect(x:0,y:crop.height-down-high,width:crop.width,height:high)
        // While it is moved, small marks at the left show where it holds.
        c.marks.frame = root.bounds; c.marks.isHidden = c.grab == nil
        let lines = CGMutablePath()
        // The longer a mark, the farther its pull.
        for s in c.stops { let y = crop.height-(s.at-framing.crop.minY)*k; lines.move(to:CGPoint(x:6,y:y)); lines.addLine(to:CGPoint(x:8+s.reach,y:y)) }
        c.marks.path = lines
        CATransaction.commit()
        // Its edge can be taken anywhere, but not while the pen is out: then only the grip in the middle.
        let hold = c.grab != nil && NSEvent.pressedMouseButtons & 1 == 1
        let over = abs(mouse.y-at) <= Curtain.near && crop.insetBy(dx:0,dy:-Curtain.near).contains(mouse) && !guide.isOverControls(mouse)
        let ignore = laser.on || !(over || hold)
        if p.ignoresMouseEvents != ignore { p.ignoresMouseEvents = ignore }
        if !p.isVisible { present(p,isolated:isolated) }
        let w = (58*Self.uiScale).rounded(), h = (22*Self.uiScale).rounded()
        // The board and the camera picture hang in front of the curtain, and of its grip: it goes to where one sees the edge.
        let fronts = [Slab.board,.camera].compactMap { screenRect($0) }, high2 = min(crop.maxY-h-4,max(crop.minY+4,at-h/2))
        guard let free = [CGFloat(0.5),0.3,0.7,0.12,0.88].map({ CGRect(x:(crop.minX+crop.width*$0-w/2).rounded(),y:high2,width:w,height:h) }).first(where:{ r in !fronts.contains { $0.intersects(r) } }) else { if tab.isVisible { tab.orderOut(nil) }; return }
        let place = CGRect(x:free.minX,y:min(crop.maxY-h-4,max(crop.minY+4,at-h/2)).rounded(),width:w,height:h)
        if tab.frame != place { tab.setFrame(place,display:true) }
        if !tab.isVisible { present(tab,isolated:isolated) }
    }
    private func makeCurtain(_ crop:CGRect) {
        let c = curtain, p = Laser.overlay(crop,level:CropGuide.cameraLevel.rawValue), sheet = CurtainHandle(frame:CGRect(origin:.zero,size:crop.size))
        p.title = "MangoFrame curtain"
        sheet.wantsLayer = true
        p.contentView = sheet
        c.clothLayer.opacity = Curtain.seen
        c.hemLayer.contents = Curtain.hem(); c.hemLayer.contentsGravity = .resize
        c.marks.strokeColor = Self.accent.cgColor; c.marks.lineWidth = 2.5; c.marks.lineCap = .round; c.marks.fillColor = nil
        for l in [c.clothLayer,c.hemLayer,c.marks] { sheet.layer?.addSublayer(l) }
        let t = Laser.overlay(.zero,level:NSWindow.Level.floating.rawValue), grip = CurtainHandle(frame:.zero)
        t.title = "MangoFrame curtain grip"; t.ignoresMouseEvents = false
        grip.grip = true; grip.toolTip = "Drag: slowly to\nany height. Click:\nnext, or ⌥↑ ⌥↓"; grip.setAccessibilityLabel("Curtain: drag, or click for the next part")
        t.contentView = grip
        for v in [sheet,grip] {
            v.onDrag = { [weak self] phase,d in self?.dragCurtain(phase,d) }
            v.onClick = { [weak self] in self?.nextStop() }
        }
        c.panel = p; c.tab = t
    }
}
