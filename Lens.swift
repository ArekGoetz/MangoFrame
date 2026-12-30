import AppKit
import MetalKit

/// A magnifying glass: a rectangle in the frame that shows what lies in its middle up to twice as large. It is centred on
/// what it magnifies as long as it fits into the frame, and stays inside the frame otherwise. The audience sees it too.
final class Lens {
    private(set) var on = false
    /// The middle of what it magnifies, as shares of the frame (y down), and how far it has opened, from 0 to 1.
    private var u = Soft(0.5,pace:Soft.hand), v = Soft(0.5,pace:Soft.hand), open = Soft(0,pace:4.6), size = Soft(2,pace:9)
    private var stepped = -1e9
    static let powers: ClosedRange<CGFloat> = 1.2...2
    fileprivate(set) var panel: NSPanel?, surface: PaneSurface?
    let close = CloseBox()
    /// The hand holds it, and where it held it.
    private(set) var grab: CGPoint?
    /// Where it is on the screen, while it shows.
    fileprivate(set) var frame: CGRect?
    fileprivate var drawn: (revision:Int,view:Renderer.LensView,crop:CGRect,size:CGSize)?
    /// When somebody last did something with it: forgotten, it goes by itself.
    static let patience = 30.0
    fileprivate(set) var used = -1e9, seenMouse = CGPoint.zero
    var power: CGFloat { size.goal }
    var moving: Bool { on && (u.moving || v.moving || open.moving || size.moving || grab != nil) || !on && open.moving }
    var shown: Bool { on || open.at > 0.001 }
    /// It moves, or has just moved.
    private var movedAt = -1e9
    func lively(_ now:Double) -> Bool { if moving { movedAt = now }; return now-movedAt < 0.7 }

    /// It comes out of `from`, its button, and stops at `p`, close by.
    func set(_ on:Bool,at p:CGPoint? = nil,from:CGPoint? = nil) {
        self.on = on; grab = nil
        if on, open.at < 0.001 {
            let p = p ?? CGPoint(x:0.5,y:0.42), q = from ?? p
            u.pace = 4.6; v.pace = 4.6; u.put(q.x); v.put(q.y); u.goal = p.x; v.goal = p.y
        }
        open.pace = on ? 4.6 : 7; open.goal = on ? 1 : 0
    }
    /// Gone at once.
    func drop() { on = false; grab = nil; open.put(0) }
    func settle() { open.put(open.goal); u.put(u.goal); v.put(v.goal); size.put(size.goal) }
    func power(_ p:CGFloat) { size.goal = min(Self.powers.upperBound,max(Self.powers.lowerBound,p)) }
    func step(_ now:Double) {
        let dt = min(0.05,max(0,now-stepped)); stepped = now
        u.step(dt,fine:0.0002); v.step(dt,fine:0.0002); open.step(dt,fine:0.002); size.step(dt,fine:0.002)
    }
    /// How large it is, as shares of the frame: wide enough for a line of a formula, in an upright frame nearly all of it.
    static func share(_ crop:CGRect) -> CGSize { crop.width >= crop.height ? CGSize(width:0.46,height:0.38) : CGSize(width:0.84,height:0.22) }
    /// What it shows and where, in a frame given in source points.
    func view(in crop:CGRect) -> Renderer.LensView? {
        guard shown, crop.width > 1 else { return nil }
        let share = Self.share(crop), full = CGSize(width:share.width*crop.width,height:share.height*crop.height), o = open.at
        // It opens out of the thing itself: from its true size to the larger one.
        let m = 1+(size.at-1)*o, from = CGSize(width:full.width/size.at,height:full.height/size.at), to = CGSize(width:from.width*m,height:from.height*m)
        func inside(_ c:CGFloat,_ half:CGFloat,_ a:CGFloat,_ b:CGFloat) -> CGFloat { min(max(c,a+half),b-half) }
        let c = CGPoint(x:inside(crop.minX+u.at*crop.width,from.width/2,crop.minX,crop.maxX),y:inside(crop.minY+v.at*crop.height,from.height/2,crop.minY,crop.maxY))
        let d = CGPoint(x:inside(c.x,to.width/2,crop.minX,crop.maxX),y:inside(c.y,to.height/2,crop.minY,crop.maxY))
        return Renderer.LensView(from:CGRect(x:c.x-from.width/2,y:c.y-from.height/2,width:from.width,height:from.height),
                                 to:CGRect(x:d.x-to.width/2,y:d.y-to.height/2,width:to.width,height:to.height),alpha:min(1,max(0,o)))
    }
    /// 0 takes hold, 1 moves, 2 lets go; the way in shares of the frame, y down.
    func drag(_ phase:Int,_ dx:CGFloat,_ dy:CGFloat,_ crop:CGRect) {
        if phase == 0 { u.pace = Soft.hand; v.pace = Soft.hand; grab = CGPoint(x:u.goal,y:v.goal); return }
        guard let g = grab else { return }
        let s = Self.share(crop), hx = s.width/size.goal/2, hy = s.height/size.goal/2
        u.goal = min(1-hx,max(hx,g.x+dx)); v.goal = min(1-hy,max(hy,g.y+dy))
        if phase == 2 { grab = nil }
    }
    static func icon(on:Bool) -> NSImage {
        let k = App.iconScale
        return NSImage(size:NSSize(width:18*k,height:18*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            let c = on ? App.accent : NSColor(white:0.95,alpha:0.9), ring = NSBezierPath(ovalIn:CGRect(x:2,y:5.4,width:10.6,height:10.6))
            NSColor(white:1,alpha:on ? 0.22 : 0.10).setFill(); ring.fill()
            c.setStroke(); ring.lineWidth = 1.5; ring.stroke()
            let stem = NSBezierPath(); stem.move(to:CGPoint(x:11.4,y:6.6)); stem.line(to:CGPoint(x:15.8,y:2.2)); stem.lineWidth = 2.6; stem.lineCapStyle = .round; stem.stroke()
            let shine = NSBezierPath(); shine.appendArc(withCenter:CGPoint(x:7.3,y:10.7),radius:3.2,startAngle:105,endAngle:165); shine.lineWidth = 1.1; shine.lineCapStyle = .round
            NSColor(white:1,alpha:0.75).setStroke(); shine.stroke()
            return true
        }
    }
}

extension App {
    @objc func lensAction(_ sender:NSButton) { setLens(!lens.on) }
    /// Where the glass comes from and where it stops: its button, and just above the bar (or beside it), in shares of the frame.
    func lensHome() -> (from:CGPoint,at:CGPoint)? {
        guard let crop = guide.screenCrop, let bar = guide.recordPanel?.frame, let w = frameLens.window, crop.width > 1 else { return nil }
        w.contentView?.layoutSubtreeIfNeeded()
        let b = w.convertToScreen(frameLens.convert(frameLens.bounds,to:nil)), s = Lens.share(crop), half = CGSize(width:s.width*crop.width/2,height:s.height*crop.height/2), gap = 10*Self.uiScale
        func share(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:min(1,max(0,(x-crop.minX)/crop.width)),y:min(1,max(0,(crop.maxY-y)/crop.height))) }
        let x = barUpright ? bar.minX-gap-half.width : b.midX, y = barUpright ? b.midY : bar.maxY+gap+half.height
        return (share(b.midX,b.midY),share(min(crop.maxX-half.width-gap,max(crop.minX+half.width+gap,x)),min(crop.maxY-half.height-gap,max(crop.minY+half.height+gap,y))))
    }
    func setLens(_ on:Bool) {
        guard on != lens.on else { return }
        // The glass is for looking: with it, no tool.
        if on, laser.on { laser.set(nil) }
        if on, !synthetic, stream == nil {
            // It needs the picture of the screen, like a recording.
            startSharing()
            guard stream != nil else { return }
        }
        let near = on && !(synthetic && !slowInTests) ? lensHome() : nil
        lens.set(on,at:near?.at,from:near?.from); lens.used = CACurrentMediaTime()
        if synthetic && !slowInTests || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { lens.settle() }
        stepLens(CACurrentMediaTime(),mouse:NSEvent.mouseLocation)
        syncTools(); pace(); dirty = true
        if !on, !lens.shown { stopCaptureIfUnused() }
    }
    /// Somebody writes, or takes something from the ledge: the glass goes.
    func closeGlassForTool() { if lens.on { setLens(false) } }
    /// The capture has ended, and the glass with it.
    func dropLens() { lens.drop(); gpu.lens = nil; hideLens(); syncTools() }
    @objc func closeLens(_ sender:NSButton) { setLens(false) }
    private func hideLens() {
        lens.frame = nil; lens.drawn = nil
        if lens.panel?.isVisible == true { lens.panel?.orderOut(nil) }
        hideClose(lens.close)
    }
    func stepLens(_ now:Double,mouse:CGPoint) {
        let was = lens.shown
        if lens.on {
            // The mouse moving over it is use; so is taking it or changing its power.
            if lens.grab != nil || lens.frame?.contains(mouse) == true && hypot(mouse.x-lens.seenMouse.x,mouse.y-lens.seenMouse.y) > 1 { lens.used = now }
            lens.seenMouse = mouse
            if now-lens.used > Lens.patience { setLens(false); return }
        }
        lens.step(now)
        // 60 pictures of the screen a second while it moves, else as many as always.
        stream?.pace(lens.on && lens.lively(now) ? max(60,fps) : fps)
        let view = gpu.hasPicture ? lens.view(in:framing.crop) : nil
        if gpu.lens != view { gpu.lens = view; dirty = true }
        guard let view, guide.visible, let crop = guide.screenCrop else {
            if lens.frame != nil || lens.close.shown { hideLens() }
            if was, !lens.on, !lens.shown { stopCaptureIfUnused() }
            return
        }
        let k = crop.width/max(1,framing.crop.width)
        let at = CGRect(x:crop.minX+(view.to.minX-framing.crop.minX)*k,y:crop.maxY-(view.to.maxY-framing.crop.minY)*k,width:view.to.width*k,height:view.to.height*k)
        lens.frame = at
        if lens.panel == nil { makeLens(crop) }
        guard let p = lens.panel else { return }
        if p.frame != crop { p.setFrame(crop,display:false); lens.drawn = nil }
        if !p.isVisible { present(p,isolated:isolated); lens.drawn = nil }
        // The pen writes through it; only its rim can be taken then.
        let ignore = laser.on && barHold != .lens && lens.grab == nil || !lens.on || lens.grab == nil && !at.insetBy(dx:-9,dy:-9).contains(mouse)
        if p.ignoresMouseEvents != ignore { p.ignoresMouseEvents = ignore }
        let side = (Self.closeSide*Self.uiScale).rounded(), gap = Self.closeGap(at).rounded()
        let corner = lens.on && lens.grab == nil && !guide.isDragging ? CGRect(x:(at.maxX-gap-side).rounded(),y:(at.maxY-gap-side).rounded(),width:side,height:side) : nil
        updateClose(lens.close,at:corner,over:at.contains(mouse),now,mouse,tip:"Remove the glass",#selector(closeLens(_:)))
    }
    /// Close to its rim, from either side.
    func lensEdge(_ m:CGPoint) -> Bool {
        guard let r = lens.frame else { return false }
        let far: CGFloat = barHold == .lens ? 16 : 9
        return r.insetBy(dx:-far,dy:-far).contains(m) && !r.insetBy(dx:far,dy:far).contains(m)
    }
    private func makeLens(_ at:CGRect) {
        let s = PaneSurface(gpu.device)
        s.allWays = true; s.fixedHand = CameraSurface.cross; s.overEdge = { _ in true }
        s.onGesture = { [weak self] phase,d in
            guard let self, let crop = self.guide.screenCrop else { return }
            self.lens.drag(phase,d.x/crop.width,d.y/crop.height,crop); self.pace(); self.dirty = true
        }
        s.onScroll = { [weak self] e in self?.powerLens(by:e.scrollingDeltaY*(e.hasPreciseScrollingDeltas ? 0.004 : 0.05)) }
        s.onPinch = { [weak self] d,_ in self?.powerLens(by:d) }
        let p = Laser.overlay(at,level:NSWindow.Level.floating.rawValue-1)
        p.title = "MangoFrame glass"
        p.contentView = s
        lens.panel = p; lens.surface = s
    }
    private func powerLens(by d:CGFloat) { lens.used = CACurrentMediaTime(); lens.power(lens.power*(1+d)); pace(); dirty = true }
    /// The glass on this screen, drawn when anything in it or about it has changed.
    func showLens(_ now:Double) {
        guard let view = gpu.lens, let s = lens.surface, lens.panel?.isVisible == true else { return }
        s.matchBackingSize()
        if let d = lens.drawn, d.revision == gpu.revision, d.view == view, d.crop == framing.crop, d.size == s.drawableSize { return }
        if gpu.renderLens(s,framing,now) { lens.drawn = (gpu.revision,view,framing.crop,s.drawableSize) }
    }
    /// Under the glass: what a point on it stands for, and how many times larger it is shown. Nil beside it.
    func throughLens(_ p:CGPoint) -> (view:Renderer.LensView,power:CGFloat)? {
        guard lens.on, let v = gpu.lens, v.to.contains(p) else { return nil }
        return (v,v.to.width/max(1,v.from.width))
    }
}
