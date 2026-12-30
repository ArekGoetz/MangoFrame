import AppKit

/// What the mouse pointer looks like is decided here and nowhere else. Many things in the frame have a pointer of their own,
/// and where two of them meet each used to set it in turn, so it flickered. Now there is one answer for one place, and it
/// changes only when the mouse has really gone from one thing to the other.
extension App {
    /// One kind of pointer. Kinds are compared, not pictures: the arrows over an edge change all the time and are one kind.
    enum PointerKind: Equatable {
        case none, hidden, plain, dragged, corner(Int), edge(Slab), glass, finger, updown, noose
        var number: Int {
            switch self {
            case .none: return 0; case .hidden: return 1; case .plain: return 2; case .dragged: return 3; case .corner(let n): return 4+n
            case .edge(let s): return 10+s.rawValue; case .glass: return 20; case .finger: return 21; case .updown: return 22; case .noose: return 23
            }
        }
    }
    /// So far the mouse must go, or so long wait, before the pointer changes from one thing to another.
    static let pointerStep: CGFloat = 2.5, pointerRest = 0.06

    /// The one answer for a point of the screen.
    func pointerKind(at m:CGPoint) -> PointerKind {
        if dragPointer != nil { return .dragged }
        if pointerHidden { return .hidden }
        if overFeel(m) { return .plain }
        guard guide.visible else { return .none }
        if videoPlayer.shown, videoPlayer.panel?.frame.contains(m) == true { return .plain }
        if dashboard.shown, dashboard.inside?.frame.contains(m) == true { return .plain }
        for (n,c) in ([(guide.gripPanel,CornerStyle.bottomRight),(guide.movePanel,.bottomLeft),(guide.upperMovePanel,.upperRight)] as [(NSPanel?,CornerStyle)]).enumerated() {
            if let p = c.0, p.isVisible, p.frame.contains(m), c.1.smallTriangle(CGRect(origin:.zero,size:p.frame.size)).contains(CGPoint(x:m.x-p.frame.minX,y:m.y-p.frame.minY)) { return .corner(n) }
        }
        if curtain.on, let t = curtain.tab, t.isVisible, t.frame.contains(m) { return .updown }
        if overNumbers(m) || wall.overview && slab(at:m) == .board && !overButtons(m) { return .finger }
        if overButtons(m) { return .plain }
        switch barHold {
        case .slab(let s)?: return .edge(s)
        case .lens?: return .glass
        case .shelf(let i)?: return i == chalkInHand ? .plain : .finger
        case .wall?: return .finger
        case nil: break
        }
        if laser.on { return laser.lasso && guide.screenCrop?.contains(m) == true ? .noose : guide.screenCrop?.contains(m) == true ? .plain : .none }
        if lens.on, lens.frame?.insetBy(dx:-9,dy:-9).contains(m) == true { return .glass }
        if curtain.on, curtainEdge(at:m) { return .updown }
        if shelfItem(at:m) != nil { return .finger }
        if let s = slab(at:m), let g = edgeGrip(s,m) { surface(s)?.grip = g; return .edge(s) }
        // Over what MangoFrame does not take, the pointer belongs to the program that lies there.
        return slab(at:m) != nil ? .plain : .none
    }
    private func cursor(_ k:PointerKind) -> NSCursor? {
        switch k {
        case .none: return nil
        case .hidden: return PenView.empty
        case .plain: return .arrow
        case .dragged: return dragPointer ?? .arrow
        case .corner(let n): return n == 0 ? FramePointer.resize : FramePointer.move
        case .edge(let s): return surface(s)?.hand ?? .arrow
        case .glass: return CameraSurface.cross
        case .finger: return .pointingHand
        case .updown: return .resizeUpDown
        case .noose: return Self.noose
        }
    }
    /// Asked by every tick and by every move of the mouse over something of ours.
    func showPointer() {
        let m = NSEvent.mouseLocation, now = CACurrentMediaTime()
        guard let c = settlePointer(pointerKind(at:m),at:m,now) else { return }
        c.set()
    }
    /// What to show, with a little inertia: at once out of nothing, into a drag and out of it, else after a real step or a rest.
    @discardableResult func settlePointer(_ want:PointerKind,at m:CGPoint,_ now:Double) -> NSCursor? {
        let n = want.number, at = pointerIs
        if n == at { pointerSeen = (m,now); pointerNext = n }
        else {
            if pointerNext != n { pointerNext = n; pointerAt = now }
            let free = [0,1,3].contains(at) || n == 1 || n == 3
            if !free, hypot(m.x-pointerSeen.at.x,m.y-pointerSeen.at.y) < Self.pointerStep, now-pointerAt < Self.pointerRest { return pointerShown }
        }
        let changed = n != at
        pointerIs = n
        if changed { pointerSeen = (m,now) }
        // The arrows begin anew when the mouse comes to an edge.
        if case .edge(let s) = want { surface(s)?.arrive(); if !laser.on { edgeSeen = .slab(s) } } else { edgeSeen = want == .finger ? .item : .none }
        let c = cursor(want)
        pointerShown = c
        // Leaving everything of ours: an ordinary arrow once, then the pointer is no longer our business.
        return c ?? (changed ? .arrow : nil)
    }
    private func curtainEdge(at m:CGPoint) -> Bool { curtain.panel?.isVisible == true && curtain.panel?.ignoresMouseEvents == false && curtain.panel?.frame.contains(m) == true && slab(at:m) == nil }
    /// A small noose, for the lasso; its hot spot is where the loop begins.
    static let noose: NSCursor = {
        let i = NSImage(size:NSSize(width:26,height:24),flipped:false) { _ in
            let p = NSBezierPath(ovalIn:CGRect(x:7,y:9,width:16,height:11)); p.move(to:CGPoint(x:9.5,y:11)); p.curve(to:CGPoint(x:3,y:3),controlPoint1:CGPoint(x:7,y:8.5),controlPoint2:CGPoint(x:8,y:4))
            p.lineCapStyle = .round
            NSColor(white:0,alpha:0.85).setStroke(); p.lineWidth = 4; p.stroke()
            NSColor(srgbRed:1,green:0.90,blue:0.66,alpha:1).setStroke(); p.lineWidth = 1.8; p.stroke()
            return true
        }
        return NSCursor(image:i,hotSpot:NSPoint(x:3,y:21))
    }()
}
