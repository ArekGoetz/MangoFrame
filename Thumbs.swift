import AppKit

/// The pages of the PDF in small, in a row under the frame, or inside along its lower edge where there is no room under it;
/// beside an upright frame in a column at the left. Only on this screen. The ones near the mouse grow. Each has its number.
/// A click shows a page, a drag brings it into the frame. The page that is shown has a frame, or both of two. Where more
/// pages lie beyond an end, the mouse there brings an arrow that says how many and pushes the row on.
final class Thumbs: NSView {
    var click: ((Int)->Void)?, drag: ((Int,Int,CGPoint)->Void)?, wheel: ((CGFloat)->Void)?
    /// Along the row from its beginning: each page's middle at rest and its length, before growing.
    private(set) var mids = [CGFloat](), sizes = [CGFloat](), across: CGFloat = 40, down = false
    private var layers = [Int:CALayer](), words = [Int:CATextLayer]()
    /// The arrows at the two ends, how strongly they show, and where the mouse is.
    private let ends = [EndMark(back:true),EndMark(back:false)]
    private var pointer: CGPoint?
    private(set) var mains = Set<Int>()
    private let bar = CALayer(), track = CALayer(), knob = CALayer()
    /// How far the row is pushed along, where the mouse is on it and how strongly it draws the pages up, and the bar.
    private var shift = Soft(0,pace:9), lift = Soft(0,pace:10), mark = Soft(0,pace:9), stepped = -1e9
    private var mouse: CGFloat? { onRow ? hand.at : nil }
    /// The mouse on the row, followed a little softly: it comes in steps, and the pages must not.
    private var hand = Soft(0,pace:32), onRow = false
    private var pressed: (page:Int,at:CGPoint)?, dragged = false
    private(set) var current = 0
    static let gap: CGFloat = 7, grow: CGFloat = 1.45, pad: CGFloat = 5
    var moving: Bool { shift.moving || lift.moving || mark.moving || lift.goal > 0 || ends.contains { $0.seen > 0 && $0.seen < 1 } }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        for l in [track,knob,bar] { l.cornerRadius = 1.5; l.zPosition = 5; layer?.addSublayer(l) }
        bar.backgroundColor = App.accent.cgColor; track.backgroundColor = CGColor(gray:1,alpha:0.16); knob.backgroundColor = CGColor(gray:1,alpha:0.5)
        for e in ends { layer?.addSublayer(e.layer) }
        bar.shadowColor = .black; bar.shadowOpacity = 0.5; bar.shadowRadius = 1.5; bar.shadowOffset = .zero
    }
    required init?(coder:NSCoder) { fatalError() }
    /// `shapes`: width to height of every page; `across`: how thick the row is at rest.
    func set(_ shapes:[CGFloat],across a:CGFloat,down d:Bool) {
        let s = shapes.map { d ? a/$0 : a*$0 }
        guard s != sizes || a != across || d != down else { return }
        sizes = s; across = a; down = d
        var at: CGFloat = 0
        mids = s.map { let m = at+$0/2; at += $0+Self.gap; return m }
        layers.values.forEach { $0.removeFromSuperlayer() }; layers = [:]; words = [:]
        mark.put(mids.indices.contains(current) ? mids[current] : 0); follow(now:true)
    }
    private var long: CGFloat { max(0,(mids.last ?? 0)+(sizes.last ?? 0)/2) }
    private var room: CGFloat { (down ? bounds.height : bounds.width)-2*Self.pad }
    private func clamped(_ v:CGFloat) -> CGFloat { long <= room ? -(room-long)/2*(down ? 0 : 1) : min(max(0,v),long-room) }
    func show(_ n:Int,_ all:Set<Int>? = nil) { mains = all ?? [n]; guard n != current, mids.indices.contains(n) else { return }; current = n; mark.goal = mids[n]; follow() }
    /// The page that is shown comes into the middle of the row.
    func follow(now:Bool = false) {
        guard mids.indices.contains(current) else { return }
        shift.goal = clamped(mids[current]-room/2)
        if now { shift.put(shift.goal); mark.put(mark.goal) }
    }
    func push(_ d:CGFloat) { shift.put(clamped(shift.at+d)) }
    /// How many pages lie beyond the beginning and the end of the row: less than half of them is in sight.
    var beyond: (before:Int,after:Int) {
        guard long > room+1 else { return (0,0) }
        return (mids.prefix { $0 < shift.goal }.count,mids.reversed().prefix { $0 > shift.goal+room }.count)
    }
    /// On by most of what is in sight, so that the last page seen is still there.
    func turn(back:Bool) { shift.goal = clamped(shift.goal+(back ? -1 : 1)*room*0.8) }
    /// The place of an end's arrow, over the outermost page.
    private func endBox(back:Bool) -> CGRect {
        let d = across+2*Self.pad, l = max(46,0.72*across)
        return down ? CGRect(x:0,y:back ? bounds.height-l : 0,width:d,height:l) : CGRect(x:back ? 0 : bounds.width-l,y:0,width:l,height:d)
    }
    /// The arrow under a point: true for the one at the beginning.
    func end(at p:CGPoint) -> Bool? { for (n,back) in [true,false].enumerated() where ends[n].count > 0 && ends[n].seen > 0.3 && endBox(back:back).contains(p) { return back }; return nil }
    var endWords: [String] { ends.map { $0.count > 0 && $0.seen > 0.3 ? $0.words : "" } }
    /// A point of this view along the row, y up.
    private func along(_ p:CGPoint) -> CGFloat { (down ? bounds.height-p.y : p.x)-Self.pad+shift.at }
    /// Where everything is now: grown around the mouse like the icons of the Dock, the rest making way.
    private func places() -> [(page:Int,box:CGRect)] {
        guard !mids.isEmpty else { return [] }
        let lo = shift.at-60, hi = shift.at+room+60, reach = across*1.5
        guard let first = mids.indices.first(where:{ mids[$0]+sizes[$0]/2 >= lo }) else { return [] }
        var out = [(page:Int,box:CGRect)](), extra: CGFloat = 0, before: CGFloat = 0, all = [(Int,CGFloat)]()
        for n in first..<mids.count where mids[n]-sizes[n]/2 <= hi {
            let k = mouse.map { m -> CGFloat in let d = (mids[n]-m)/reach; return 1+Self.grow*lift.at*exp(-d*d) } ?? 1
            all.append((n,k)); extra += sizes[n]*(k-1)
            // As much of each page's growth goes to the left as the mouse has of it on its left: what is under it stays there.
            if let m = mouse { before += sizes[n]*(k-1)*max(0,min(1,(m-mids[n])/sizes[n]+0.5)) }
        }
        var push = -before
        for (n,k) in all {
            let l = sizes[n]*k, a = mids[n]-sizes[n]/2-shift.at+Self.pad+push, thick = across*k
            push += sizes[n]*(k-1)
            out.append((n,down ? CGRect(x:Self.pad,y:bounds.height-a-l,width:thick,height:l) : CGRect(x:a,y:Self.pad,width:l,height:thick)))
        }
        return out
    }
    func page(at p:CGPoint) -> Int? { places().first { $0.box.insetBy(dx:-Self.gap/2,dy:-Self.gap/2).contains(p) }?.page }
    /// Whether a point is on the row or on a page grown out of it.
    func covers(_ p:CGPoint) -> Bool { bounds.contains(p) && ((down ? p.x : p.y) <= across+2*Self.pad && long > 0 && along(p) > -Self.gap && along(p) < long+Self.gap || page(at:p) != nil) }
    func look(_ p:CGPoint?) {
        pointer = p
        let on = p.map(covers) ?? false
        if on, let p { if onRow { hand.goal = along(p) } else { hand.put(along(p)); onRow = true } }
        lift.goal = on ? 1 : 0
        if !on, lift.at < 0.01 { onRow = false }
    }
    func step(_ now:Double,image:(Int)->CGImage?) {
        let dt = min(0.05,max(0,now-stepped)); stepped = now
        shift.step(dt); hand.step(dt,fine:0.05); lift.step(dt,fine:0.002); mark.step(dt)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let all = places(), shown = Set(all.map(\.page))
        for n in layers.keys where !shown.contains(n) { layers[n]?.removeFromSuperlayer(); layers[n] = nil; words[n] = nil }
        for (n,box) in all {
            let l = layers[n] ?? {
                let l = CALayer(); l.contentsGravity = .resize; l.backgroundColor = CGColor(gray:0.92,alpha:1); l.cornerRadius = 2.5; l.masksToBounds = true; l.minificationFilter = .trilinear
                l.borderColor = CGColor(gray:0,alpha:0.35); l.borderWidth = 0.5
                layer?.insertSublayer(l,at:0); layers[n] = l; return l
            }()
            if l.contents == nil, let i = image(n) { l.contents = i }
            if l.frame != box { l.frame = box }
            // What is nearer the mouse lies in front.
            let k = (down ? box.width : box.height)/max(1,across)
            if l.zPosition != k { l.zPosition = k }
            // The page that is shown has a frame of its own; every page a number, see-through, for in small one page looks like another.
            let main = mains.contains(n), wide: CGFloat = main ? 2.5 : 0.5
            if l.borderWidth != wide { l.borderWidth = wide; l.borderColor = main ? App.accent.cgColor : CGColor(gray:0,alpha:0.35) }
            let t = words[n] ?? {
                let t = CATextLayer(); t.string = "\(n+1)"; t.alignmentMode = .center; t.font = NSFont.systemFont(ofSize:10,weight:.heavy); t.contentsScale = 2*(window?.backingScaleFactor ?? 2)
                t.foregroundColor = CGColor(gray:0.10,alpha:0.50); t.shadowColor = .white; t.shadowOpacity = 0.9; t.shadowRadius = 1.6; t.shadowOffset = .zero
                t.fontSize = (min(across,sizes[n])*(n > 98 ? 0.40 : 0.50)).rounded(); t.bounds = CGRect(x:0,y:0,width:max(across,sizes[n]),height:(t.fontSize*1.22).rounded())
                l.addSublayer(t); words[n] = t; return t
            }()
            let middle = CGPoint(x:box.width/2,y:box.height/2)
            if t.position != middle { t.position = middle; t.transform = CATransform3DMakeScale(k,k,1) }
        }
        // The arrows come where the mouse is on the outermost pages.
        let left = beyond
        for (n,back) in [true,false].enumerated() {
            let box = endBox(back:back), reach = across*1.3, on = pointer.map { box.insetBy(dx:down ? 0 : -reach,dy:down ? -reach : 0).contains($0) } ?? false
            ends[n].set(back ? left.before : left.after,at:box,down:down,on:on,dt,now:window == nil)
        }
        // The bar under the page that is shown; where not all fit, a line for the whole and a mark on it.
        let here = all.first { $0.page == current }?.box, l = max(14,(here.map { down ? $0.height : $0.width } ?? 20)*0.72), at = mark.at-shift.at+Self.pad
        let m = !mark.moving ? here.map { down ? bounds.height-$0.midY : $0.midX } ?? at : at
        bar.frame = down ? CGRect(x:0.5,y:bounds.height-m-l/2,width:3,height:l) : CGRect(x:m-l/2,y:0.5,width:l,height:3)
        bar.isHidden = here == nil
        let more = long > room+1
        track.isHidden = !more; knob.isHidden = !more
        if more {
            let part = max(10,room*room/long), s = shift.at/max(1,long-room)*(room-part)
            track.frame = down ? CGRect(x:1,y:Self.pad,width:1.5,height:room) : CGRect(x:Self.pad,y:1,width:room,height:1.5)
            knob.frame = down ? CGRect(x:1,y:bounds.height-Self.pad-s-part,width:1.5,height:part) : CGRect(x:Self.pad+s,y:1,width:part,height:1.5)
        }
    }
    override func mouseDown(with event:NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        if let back = end(at:p) { turn(back:back); return }
        dragged = false; pressed = page(at:p).map { ($0,NSEvent.mouseLocation) }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let q = pressed else { return }
        let m = NSEvent.mouseLocation
        if !dragged { guard hypot(m.x-q.at.x,m.y-q.at.y) > 6 else { return }; dragged = true; drag?(0,q.page,m) }
        drag?(1,q.page,m)
    }
    override func mouseUp(with event:NSEvent) {
        guard let q = pressed else { return }
        pressed = nil
        if dragged { dragged = false; drag?(2,q.page,NSEvent.mouseLocation) } else { click?(q.page) }
    }
    override func scrollWheel(with event:NSEvent) {
        let d = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        wheel?(-d*(event.hasPreciseScrollingDeltas ? 1 : 12))
    }
}

/// An arrow at an end of the row, on a dark round, with the number of pages beyond it.
final class EndMark {
    let layer = CALayer(), back: Bool
    private let text = CATextLayer(), arrow = CAShapeLayer()
    private(set) var count = 0, seen: CGFloat = 0, words = ""
    init(back:Bool) {
        self.back = back
        layer.zPosition = 20; layer.opacity = 0; layer.cornerRadius = 6; layer.backgroundColor = CGColor(gray:0.06,alpha:0.80)
        layer.borderColor = CGColor(gray:1,alpha:0.35); layer.borderWidth = 0.75
        arrow.fillColor = nil; arrow.strokeColor = App.accent.cgColor; arrow.lineWidth = 2.6; arrow.lineCap = .round; arrow.lineJoin = .round
        text.alignmentMode = .center; text.font = NSFont.systemFont(ofSize:10,weight:.semibold); text.fontSize = 10; text.foregroundColor = CGColor(gray:0.97,alpha:1); text.contentsScale = 3
        layer.addSublayer(arrow); layer.addSublayer(text)
    }
    func set(_ n:Int,at box:CGRect,down:Bool,on:Bool,_ dt:Double,now:Bool) {
        if n > 0, n != count { words = "\(n) more"; text.string = words }
        if n > 0 || seen == 0 { count = n }
        let want: CGFloat = on && n > 0 ? 1 : 0
        if seen != want { seen = now ? want : want > seen ? min(1,seen+CGFloat(dt)/0.14) : max(0,seen-CGFloat(dt)/0.25); layer.opacity = Float(seen) }
        guard layer.frame != box else { return }
        layer.frame = box
        let size = box.size, c = CGPoint(x:size.width/2,y:size.height/2+6), r = min(8,0.18*min(size.width,size.height)+2), p = CGMutablePath()
        // Along the row: to the left and right, or, in a column, up and down.
        let u = down ? CGPoint(x:0,y:back ? 1 : -1) : CGPoint(x:back ? -1 : 1,y:0)
        p.move(to:CGPoint(x:c.x-u.x*r*0.5+u.y*r,y:c.y-u.y*r*0.5+u.x*r)); p.addLine(to:CGPoint(x:c.x+u.x*r*0.5,y:c.y+u.y*r*0.5)); p.addLine(to:CGPoint(x:c.x-u.x*r*0.5-u.y*r,y:c.y-u.y*r*0.5-u.x*r))
        arrow.path = p; text.frame = CGRect(x:-6,y:3,width:size.width+12,height:13)
    }
}

/// The row's window, and the page in the hand.
final class ThumbRow {
    var panel: LecturePanel?, view: Thumbs?
    fileprivate(set) var inside = false
    /// A page on its way from the row into the frame: its picture trails the hand.
    fileprivate var ghost: LecturePanel?, ghostLayer = CALayer(), x = Soft(0,pace:14), y = Soft(0,pace:14), w = Soft(60,pace:9), page: Int?
    fileprivate var near = false
    fileprivate(set) var stepped = -1e9
    var moving: Bool { panel?.isVisible == true && view?.moving == true || page != nil }
    var holding: Bool { page != nil }
}

extension App {
    /// How thick the row is: it grows with the frame, but not much.
    static func thumbSize(_ crop:CGRect) -> CGFloat { (min(98,max(44,39+0.034*max(crop.width,crop.height)))*min(1.25,uiScale)).rounded() }
    /// The row's place at rest, without the room for growing, and whether it is inside the frame.
    func thumbPlace(_ crop:CGRect,_ screen:CGRect) -> (rest:CGRect,inside:Bool) {
        let a = Self.thumbSize(crop)+2*Thumbs.pad
        // A little shorter than the frame: by the ☰ bar at either end.
        let short = min(70*Self.uiScale,0.15*max(crop.width,crop.height)).rounded()
        if frameUpright {
            let out = crop.minX-screen.minX >= a+6
            // Inside, the row leaves the corners to the frame's own handles and buttons.
            return (out ? CGRect(x:crop.minX-a-4,y:crop.minY+short,width:a,height:crop.height-2*short) : CGRect(x:crop.minX+5,y:crop.minY+44,width:a,height:max(60,crop.height-92)),!out)
        }
        let out = crop.minY-screen.minY >= a+6
        let end = guide.recordPanel.map { $0.isVisible && $0.frame.minX > crop.minX+160 ? $0.frame.minX-8 : crop.maxX-44 } ?? crop.maxX-44
        return (out ? CGRect(x:crop.minX+short,y:crop.minY-a-4,width:crop.width-2*short,height:a) : CGRect(x:crop.minX+max(44,short),y:crop.minY+5,width:max(60,end-crop.minX-max(44,short)),height:a),!out)
    }
    func hideThumbs() {
        if thumbs.panel?.isVisible == true { thumbs.panel?.orderOut(nil) }
        thumbs.ghost?.orderOut(nil); thumbs.page = nil
    }
    func stepThumbs(_ now:Double,_ mouse:CGPoint) {
        guard reader.shown, pdf.on, reader.shapes.count > 1, guide.visible, let crop = guide.screenCrop, let screen = source.map({ position($0.frame) }) else { hideThumbs(); return }
        let t = thumbs, (rest,inside) = thumbPlace(crop,screen)
        t.inside = inside
        if t.panel == nil {
            let p = Laser.overlay(rest,level:NSWindow.Level.floating.rawValue), v = Thumbs(frame:CGRect(origin:.zero,size:rest.size))
            p.title = "MangoFrame pages"; p.contentView = v
            v.click = { [weak self] n in self?.reader.go(n) }
            v.wheel = { [weak v] d in v?.push(d) }
            v.drag = { [weak self] phase,n,m in self?.dragThumb(phase,n,m) }
            t.panel = p; t.view = v
        }
        guard let p = t.panel, let v = t.view else { return }
        // Room for the pages that grow.
        let more = Self.thumbSize(crop)*(1+Thumbs.grow)+2*Thumbs.pad
        let box = frameUpright ? CGRect(x:rest.minX,y:rest.minY,width:more,height:rest.height) : CGRect(x:rest.minX,y:rest.minY,width:rest.width,height:more)
        if p.frame != box { p.setFrame(box,display:false); v.frame = CGRect(origin:.zero,size:box.size); v.follow(now:true) }
        v.set(reader.shapes,across:Self.thumbSize(crop),down:frameUpright)
        v.show(reader.page,reader.mains)
        let on = CGPoint(x:mouse.x-box.minX,y:mouse.y-box.minY), over = v.covers(on)
        // Inside the frame it steps back while one writes, and comes when the pen is right at the edge.
        let edge = frameUpright ? mouse.x-crop.minX : mouse.y-crop.minY
        if laser.on, inside { if laser.drawing { t.near = false } else if edge >= 0, edge < 14, crop.contains(mouse) { t.near = true } else if !over { t.near = false } } else { t.near = true }
        let want: CGFloat = !t.near ? 0 : inside && !over && !t.holding ? 0.62 : 1
        if abs(p.alphaValue-want) > 0.01 { p.alphaValue += (want-p.alphaValue)*0.25 } else if p.alphaValue != want { p.alphaValue = want }
        let ignore = !(over && t.near) && !t.holding
        if p.ignoresMouseEvents != ignore { p.ignoresMouseEvents = ignore }
        v.look(over && t.near && !t.holding ? on : nil)
        v.step(now) { [weak self,weak v] n in self?.reader.thumb(n) { v?.needsDisplay = true } }
        if !p.isVisible { present(p,isolated:isolated) }
        stepGhost(now)
    }
    /// The mouse is on the row, or on a page grown out of it.
    func overThumbs(_ m:CGPoint) -> Bool {
        guard let p = thumbs.panel, p.isVisible, thumbs.near, let v = thumbs.view else { return false }
        return thumbs.holding || v.covers(CGPoint(x:m.x-p.frame.minX,y:m.y-p.frame.minY))
    }
    /// 0 takes a page out of the row, 1 moves it, 2 lets go. Let go over the pages it lies beside the one that is shown, both
    /// half as large; dragged there once more it stays alone. In their lower left corner it is pinned; anywhere else it goes back.
    func dragThumb(_ phase:Int,_ n:Int,_ m:CGPoint) {
        let t = thumbs
        if phase == 0 {
            guard let image = reader.thumb(n,{}), reader.shapes.indices.contains(n) else { return }
            if t.ghost == nil {
                let g = Laser.overlay(CGRect(x:0,y:0,width:10,height:10),level:NSWindow.Level.floating.rawValue+2), v = NSView(frame:.zero)
                g.title = "MangoFrame page in the hand"; v.wantsLayer = true; g.contentView = v
                t.ghostLayer.contentsGravity = .resize; t.ghostLayer.cornerRadius = 4; t.ghostLayer.masksToBounds = true
                t.ghostLayer.borderColor = Self.accent.cgColor; t.ghostLayer.borderWidth = 1.5
                v.layer?.addSublayer(t.ghostLayer); t.ghost = g
            }
            CATransaction.begin(); CATransaction.setDisableActions(true); t.ghostLayer.contents = image; CATransaction.commit()
            t.page = n; t.x.put(m.x); t.y.put(m.y); t.w.put(Self.thumbSize(guide.screenCrop ?? .zero)*1.6); t.stepped = CACurrentMediaTime()
        }
        guard t.page == n else { return }
        t.x.goal = m.x; t.y.goal = m.y
        let pane = paneScreenRect(.pdf), over = pane?.contains(m) == true
        t.w.goal = over ? (pane?.width ?? 300)*0.3 : Self.thumbSize(guide.screenCrop ?? .zero)*1.6
        if phase == 2 {
            t.page = nil; t.ghost?.orderOut(nil)
            guard over, let r = pane, let at = unitPoint(m) else { return }
            let k = reader.deck.ratio, w = t.w.at/r.width, h = w/reader.deck.aspects[n], from = CGRect(x:at.x-w/2,y:at.y*k-h/2,width:w,height:h)
            if at.x < 0.33, at.y > 0.6 { reader.pin(n,from:from) } else if reader.deck.coming == n || n == reader.deck.current { reader.go(n,from:from) } else { reader.offer(n,from:from) }
            return
        }
        stepGhost(CACurrentMediaTime()); pace()
    }
    private func stepGhost(_ now:Double) {
        let t = thumbs
        guard let n = t.page, let g = t.ghost, reader.shapes.indices.contains(n) else { return }
        let dt = min(0.05,max(0,now-t.stepped)); t.stepped = now
        t.x.step(dt); t.y.step(dt); t.w.step(dt)
        let w = t.w.at, h = w/reader.shapes[n], box = CGRect(x:(t.x.at-w/2).rounded(),y:(t.y.at-h/2).rounded(),width:w.rounded(),height:h.rounded())
        if g.frame != box { g.setFrame(box,display:false) }
        CATransaction.begin(); CATransaction.setDisableActions(true); t.ghostLayer.frame = CGRect(origin:.zero,size:box.size); CATransaction.commit()
        g.alphaValue = 0.94
        if !g.isVisible { present(g,isolated:isolated) }
    }

    // MARK: the pin and the × on the small page
    /// A page's corners on the screen, y down inside the frame.
    func pageQuad(_ n:Int) -> CameraQuad? {
        guard gpu.pane(.pdf).shade > 0, let crop = guide.screenCrop, let s = reader.deck.slots[n], !s.leaving else { return nil }
        let q = gpu.paneQuad(.pdf,in:CGRect(origin:.zero,size:crop.size)), r = reader.deck.ratio, b = s.box
        return CameraQuad(corners:Tilt(q.corners).corners(CGRect(x:b.minX,y:b.minY/r,width:b.width,height:b.height/r)),crop:CGRect(x:0,y:0,width:1,height:1))
    }
    func updatePageButtons(_ now:Double,_ mouse:CGPoint) {
        var close: CGRect?, pin: CGRect?, over = false
        if pdf.on, reader.shown, pdf.glide == nil, !guide.isDragging, reader.deck.holding == nil, reader.deck.coming == nil, let n = reader.deck.swapped ? reader.deck.current : reader.deck.cornerPage, reader.deck.slots[n]?.travelling == false, let q = pageQuad(n) {
            close = closeFrame(q)
            // The pin on the other side. While a page is swapped in there is nothing to pin.
            if !reader.deck.swapped, let c = close, let crop = guide.screenCrop { pin = CGRect(x:(crop.minX+q.corners[0].x+Self.closeGap(q.bounds)).rounded(),y:c.minY,width:c.width,height:c.height) }
            if let at = unitPoint(mouse), slab(at:mouse) == .pdf { over = reader.small(at:at) == n }
        }
        let pinned = reader.deck.pinned != nil && reader.deck.pinned == reader.deck.cornerPage
        updateClose(pageClose,at:close,over:over,now,mouse,tip:reader.deck.swapped ? "Back" : "No second page",#selector(closePage(_:)))
        updateClose(pagePin,at:pin,over:over || pinned,now,mouse,tip:pinned ? "Let it go" : "Keep this page",#selector(pinPage(_:)))
        if let b = pagePin.panel?.contentView as? FrameButton {
            let name = pinned ? "pin.fill" : "pin"
            if b.identifier?.rawValue != name {
                b.identifier = NSUserInterfaceItemIdentifier(name)
                b.image = NSImage(systemSymbolName:name,accessibilityDescription:"Keep this page")?.withSymbolConfiguration(.init(pointSize:(9*Self.uiScale).rounded(),weight:.semibold))
                b.title = b.image == nil ? "P" : ""; b.imagePosition = b.image == nil ? .noImage : .imageOnly
            }
            b.contentTintColor = pinned ? Self.accent : NSColor(white:1,alpha:0.9)
            b.toolTip = pinned ? "Let it go" : "Keep this page"; b.setAccessibilityLabel(b.toolTip ?? "")
        }
    }
    @objc func closePage(_ sender:NSButton) { if reader.deck.swapped { reader.swap() } else { reader.setSecond(false) } }
    @objc func pinPage(_ sender:NSButton) { reader.pin(reader.deck.pinned != nil && reader.deck.pinned == reader.deck.cornerPage ? nil : reader.deck.cornerPage) }
}
