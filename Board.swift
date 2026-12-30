import AppKit
import MetalKit

/// A dark green classroom board, wiped many times, with an aluminium ledge. The picture is worked out here (BoardPicture).
enum Chalkboard {
    /// How light it is, for the inks written on it.
    static let light: CGFloat = 0.16
    /// How solid it is when one may see through it.
    static var clear: CGFloat = 0.6
    /// A little board with a line of chalk and its ledge; green while it is on.
    static func icon(on:Bool) -> NSImage {
        let k = App.iconScale
        return NSImage(size:NSSize(width:19*k,height:16*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            let line = on ? App.accent : NSColor(white:0.95,alpha:0.9)
            let board = NSBezierPath(roundedRect:CGRect(x:1.5,y:4,width:16,height:10.5),xRadius:1.6,yRadius:1.6)
            NSColor(srgbRed:0.11,green:0.34,blue:0.24,alpha:on ? 1 : 0.65).setFill(); board.fill()
            line.setStroke(); board.lineWidth = 1.3; board.stroke()
            let ledge = NSBezierPath(); ledge.move(to:CGPoint(x:3,y:1.6)); ledge.line(to:CGPoint(x:16,y:1.6)); ledge.lineWidth = 1.5; ledge.lineCapStyle = .round; ledge.stroke()
            let chalk = NSBezierPath(); chalk.lineWidth = 1.2; chalk.lineCapStyle = .round
            chalk.move(to:CGPoint(x:4.5,y:8)); chalk.curve(to:CGPoint(x:9,y:9.5),controlPoint1:CGPoint(x:5.5,y:13),controlPoint2:CGPoint(x:7.5,y:4.5))
            chalk.move(to:CGPoint(x:10.8,y:9)); chalk.line(to:CGPoint(x:14.5,y:9))
            NSColor(white:0.97,alpha:0.95).setStroke(); chalk.stroke()
            return true
        }
    }
}

extension Chalkboard {
    /// A little empty board in the colour it would get: black slate or green.
    static func swatch(slate:Bool) -> NSImage {
        let k = App.iconScale
        return NSImage(size:NSSize(width:19*k,height:16*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            let board = NSBezierPath(roundedRect:CGRect(x:1.8,y:2.6,width:15.4,height:10.8),xRadius:1.8,yRadius:1.8)
            (slate ? NSColor(srgbRed:0.10,green:0.11,blue:0.12,alpha:1) : NSColor(srgbRed:0.11,green:0.36,blue:0.25,alpha:1)).setFill(); board.fill()
            NSColor(white:0.80,alpha:0.95).setStroke(); board.lineWidth = 1.4; board.stroke()
            return true
        }
    }
}

/// Thin gray bars inside the edges of a picture that can be dragged: one on each side it can go to, and an arc in a corner
/// where it can go diagonally. The side or corner across from it serves for the same way and has a smaller one. Only on this
/// screen.
final class DragHints: NSView {
    enum Way: Int, CaseIterable {
        case left, right, up, down, upLeft, upRight, downLeft, downRight
        /// In steps of a drag, y down.
        var step: (x:CGFloat,y:CGFloat) { [(-1,0),(1,0),(0,-1),(0,1),(-1,-1),(1,-1),(-1,1),(1,1)][rawValue] }
        var diagonal: Bool { rawValue > 3 }
    }
    static let calm: Float = 0.42, near: Float = 0.8, thick: CGFloat = 5, inset: CGFloat = 7
    /// By what a picture is held: its sides move it across, its upper and lower edge up and down, and two corners across from
    /// each other along the line between them, each only the way that is natural there. `any`: all of it, every way.
    enum Grip: Equatable {
        case any, across, upDown, falling, rising
        /// Taken well inside: only to places where the picture is as large as it is.
        case inside
        var ways: Set<Way> {
            switch self {
            case .any, .inside: return Set(Way.allCases)
            case .across: return [.left,.right]
            case .upDown: return [.up,.down]
            case .falling: return [.upLeft,.downRight]
            case .rising: return [.upRight,.downLeft]
            }
        }
        /// What of a drag counts, y down.
        func along(_ d:CGPoint) -> CGPoint {
            switch self {
            case .any, .inside: return d
            case .across: return CGPoint(x:d.x,y:0)
            case .upDown: return CGPoint(x:0,y:d.y)
            case .falling: let t = (d.x+d.y)/2; return CGPoint(x:t,y:t)
            case .rising: let t = (d.x-d.y)/2; return CGPoint(x:t,y:-t)
            }
        }
    }
    /// How a picture is held at a point inside it, y down, if it can go that way; nil away from its edges.
    static func grip(_ p:CGPoint,_ c:[CGPoint],_ ways:Set<Way>,within d:CGFloat) -> Grip? {
        guard c.count == 4 else { return nil }
        // How far it is from the upper, right, lower and left side.
        let far: [CGFloat] = (0..<4).map { i in
            let a = c[i], b = c[(i+1)%4], x = b.x-a.x, y = b.y-a.y
            return (x*(p.y-a.y)-y*(p.x-a.x))/max(1e-6,hypot(x,y))
        }
        guard far.allSatisfy({ $0 >= 0 }) else { return nil }
        let e = d*1.25
        if max(far[0],far[3]) <= e || max(far[1],far[2]) <= e, !ways.isDisjoint(with:Grip.falling.ways) { return .falling }
        if max(far[0],far[1]) <= e || max(far[2],far[3]) <= e, !ways.isDisjoint(with:Grip.rising.ways) { return .rising }
        let side = ways.isDisjoint(with:Grip.across.ways) ? CGFloat.infinity : min(far[1],far[3])
        let edge = ways.isDisjoint(with:Grip.upDown.ways) ? CGFloat.infinity : min(far[0],far[2])
        guard min(side,edge) <= d else { return nil }
        return side <= edge ? .across : .upDown
    }
    private let bars = CAShapeLayer()
    private(set) var ways = Set<Way>(), inside = Set<Way>()
    /// Where it can go when it is held like that.
    func open(_ g:Grip) -> Set<Way> { g == .inside ? inside : ways.intersection(g.ways) }
    /// Something else in the frame has moved, and with it where this picture can go.
    func allow(_ w:Set<Way>,inside i:Set<Way>) {
        inside = i
        if w != ways, let quad { show(quad,w) }
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        bars.fillColor = nil; bars.strokeColor = NSColor(white:0.86,alpha:1).cgColor; bars.lineCap = .round; bars.lineWidth = Self.thick
        bars.shadowColor = .black; bars.shadowOpacity = 0.55; bars.shadowRadius = 1.6; bars.shadowOffset = .zero
        bars.opacity = 0
        layer?.addSublayer(bars)
    }
    required init(coder:NSCoder) { fatalError() }
    override func hitTest(_ p:NSPoint) -> NSView? { nil }
    /// Where a drag of one step in each direction leads. A diagonal counts only if it leads somewhere neither of its two
    /// straight halves does.
    static func ways<T:Equatable>(from:T,_ to:(CGFloat,CGFloat)->T) -> Set<Way> {
        Set(Way.allCases.filter { w in
            let s = w.step, there = to(s.x,s.y)
            return there != from && (!w.diagonal || there != to(s.x,0) && there != to(0,s.y))
        })
    }
    /// A broad arrow around zero, y up, as long as `r` to either side.
    static func arrow(_ w:Way,_ r:CGFloat) -> CGPath {
        let p = CGMutablePath(), long = hypot(w.step.x,w.step.y), x = w.step.x/long, y = -w.step.y/long
        for (n,q) in [(1.0,0.0),(0.02,0.80),(0.02,0.30),(-0.92,0.30),(-0.92,-0.30),(0.02,-0.30),(0.02,-0.80)].enumerated() {
            let a = CGFloat(q.0)*r, b = CGFloat(q.1)*r, at = CGPoint(x:a*x-b*y,y:a*y+b*x)
            if n == 0 { p.move(to:at) } else { p.addLine(to:at) }
        }
        p.closeSubpath()
        return p
    }
    /// The same with a point at either end, where it can go back and forth.
    static func double(_ w:Way,_ r:CGFloat) -> CGPath {
        let p = CGMutablePath(), long = hypot(w.step.x,w.step.y), x = w.step.x/long, y = -w.step.y/long
        for (n,q) in [(1.5,0.0),(0.60,0.78),(0.60,0.28),(-0.60,0.28),(-0.60,0.78),(-1.5,0.0),(-0.60,-0.78),(-0.60,-0.28),(0.60,-0.28),(0.60,-0.78)].enumerated() {
            let a = CGFloat(q.0)*r, b = CGFloat(q.1)*r, at = CGPoint(x:a*x-b*y,y:a*y+b*x)
            if n == 0 { p.move(to:at) } else { p.addLine(to:at) }
        }
        p.closeSubpath()
        return p
    }
    /// The arrows there are: one for each way, but one with two points for a way and its opposite.
    static func arrows(_ ways:Set<Way>) -> [(way:Way,both:Bool)] {
        turn.enumerated().compactMap { n,w in
            guard ways.contains(w) else { return nil }
            let back = turn[(n+4)%8]
            return ways.contains(back) ? (n < 4 ? (w,true) : nil) : (w,false)
        }
    }
    /// The arrows one after the other, clockwise: how long each is there, and how long it takes to come and to go.
    static let turn: [Way] = [.up,.upRight,.right,.downRight,.down,.downLeft,.left,.upLeft], fade = 0.55
    static var stay = 1.35, solid: CGFloat = 0.62
    /// How far an arrow reaches to either side.
    static var size: CGFloat = 5.6
    /// They look different now.
    static func forget() { cursors = [:] }
    private static let fine = 24.0
    private static var cursors = [String:NSCursor]()
    /// How much of each arrow shows a while after the mouse has come. Every arrow has one turn; then there is none.
    static func showing(_ ways:Set<Way>,at t:Double) -> [(way:Way,both:Bool,alpha:CGFloat,drift:CGFloat)] {
        func soft(_ x:Double) -> CGFloat { let v = CGFloat(min(1,max(0,x))); return v*v*(3-2*v) }
        let all = arrows(ways)
        // A single one has nothing to take turns with.
        guard all.count > 1 else { return [] }
        return all.enumerated().compactMap { n,w in
            let from = Double(n)*stay, a = min(soft((t-from)/fade),1-soft((t-from-stay)/fade))
            return a > 0.004 ? (w.way,w.both,a,w.both ? 0 : CGFloat((t-from)/(stay+fade))*4-2) : nil
        }
    }
    /// The pointer over an edge: small arrows for all the ways the picture can go, out of which one after the other appears
    /// alone, once around; each drifts a little the way it points. Back and forth is one arrow with two points. `only` while
    /// the picture really goes there.
    static func cursor(_ ways:Set<Way>,at t:Double = 0,only:Way? = nil) -> NSCursor {
        guard only != nil || !ways.isEmpty else { return .arrow }
        let step = Int(max(0,t)*fine), here = only.map { o in ways.contains(turn[((turn.firstIndex(of:o) ?? 0)+4)%8]) } ?? false
        let parts = only.map { [(way:$0,both:here,alpha:CGFloat(1),drift:CGFloat(0))] } ?? showing(ways,at:Double(step)/fine)
        let key = only.map { "only \($0.rawValue) \(here)" } ?? "\(ways.map(\.rawValue).sorted()) \(step)"
        if let c = cursors[key] { return c }
        let side: CGFloat = 42, r = size, rest = 1-min(1,parts.map(\.alpha).reduce(0,+)), list = arrows(ways)
        let i = NSImage(size:NSSize(width:side,height:side),flipped:false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            func draw(_ all:[(path:CGPath,alpha:CGFloat)]) {
                guard let a = all.first?.alpha else { return }
                c.saveGState(); c.setAlpha(a*solid); c.setLineJoin(.round)
                // One picture, so that the dark edge does not shine through the white, nor one arrow's edge cut another.
                c.beginTransparencyLayer(auxiliaryInfo:nil)
                for q in all { c.addPath(q.path); c.setStrokeColor(CGColor(gray:0,alpha:1)); c.setLineWidth(2.9); c.strokePath() }
                for q in all { c.addPath(q.path); c.setFillColor(CGColor(gray:1,alpha:1)); c.setStrokeColor(CGColor(gray:1,alpha:1)); c.setLineWidth(0.9); c.drawPath(using:.fillStroke) }
                c.endTransparencyLayer(); c.restoreGState()
            }
            func put(_ w:Way,_ both:Bool,_ r:CGFloat,_ drift:CGFloat) -> CGPath {
                let long = hypot(w.step.x,w.step.y)
                var t = CGAffineTransform(translationX:side/2+w.step.x/long*drift,y:side/2-w.step.y/long*drift)
                let p = both ? double(w,r) : arrow(w,r)
                return p.copy(using:&t) ?? p
            }
            // All of them at once around the pointer, smaller; then each alone in the middle.
            if rest > 0.01 { draw(list.map { (put($0.way,$0.both,list.count == 1 ? r : r*0.72,list.count == 1 || $0.both ? 0 : r*0.95),rest) }) }
            for q in parts { draw([(put(q.way,q.both,r,q.drift),q.alpha)]) }
            return true
        }
        let c = NSCursor(image:i,hotSpot:NSPoint(x:side/2,y:side/2))
        cursors[key] = c
        return c
    }
    /// No pointer: the arrow on the picture's edge stands for it.
    static let nothing: NSCursor = {
        let i = NSImage(size:NSSize(width:16,height:16),flipped:false) { _ in true }
        return NSCursor(image:i,hotSpot:.zero)
    }()

    // MARK: the arrow that goes with the edge
    /// While a picture is moved the arrow stays at the very spot of its edge where it was taken, however the picture grows,
    /// shrinks and trails the hand; let go, it goes on with it until it has arrived, and fades.
    private let sign = CALayer()
    private var quad: CameraQuad?, spot: CGPoint?, signMoved = -1e9, signStepped = -1e9
    private(set) var holding = false
    var signShown: Bool { sign.opacity > 0 && spot != nil }
    /// Where the arrow is, in this view, y down.
    private(set) var signAt = CGPoint.zero
    /// A point as shares of a quad: across between its left and right side, down between its upper and lower one there.
    static func share(_ p:CGPoint,_ c:[CGPoint]) -> CGPoint {
        func u(_ t:CGFloat) -> CGFloat { let a = c[0].x+(c[3].x-c[0].x)*t, b = c[1].x+(c[2].x-c[1].x)*t; return (p.x-a)/max(1,b-a) }
        let x = u(0.5), a = c[0].y+(c[1].y-c[0].y)*x, b = c[3].y+(c[2].y-c[3].y)*x
        return CGPoint(x:x,y:(p.y-a)/max(1,b-a))
    }
    static func point(_ s:CGPoint,_ c:[CGPoint]) -> CGPoint {
        let a = CGPoint(x:c[0].x+(c[1].x-c[0].x)*s.x,y:c[0].y+(c[1].y-c[0].y)*s.x), b = CGPoint(x:c[3].x+(c[2].x-c[3].x)*s.x,y:c[3].y+(c[2].y-c[3].y)*s.x)
        return CGPoint(x:a.x+(b.x-a.x)*s.y,y:a.y+(b.y-a.y)*s.y)
    }
    /// Taken at a point of this view, y down.
    func take(at p:CGPoint,_ look:NSCursor) {
        guard let quad else { return }
        spot = Self.share(p,quad.corners); holding = true
        if sign.superlayer == nil { layer?.addSublayer(sign) }
        CATransaction.begin(); CATransaction.setDisableActions(true); sign.opacity = 1; CATransaction.commit()
        self.look(look); placeSign()
    }
    func look(_ c:NSCursor) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sign.bounds = CGRect(origin:.zero,size:c.image.size); sign.contentsScale = window?.backingScaleFactor ?? 2; sign.contents = c.image.layerContents(forContentsScale:sign.contentsScale)
        CATransaction.commit()
    }
    func letGo() { holding = false; signMoved = CACurrentMediaTime() }
    private func placeSign() {
        guard let spot, let quad else { return }
        let p = Self.point(spot,quad.corners)
        if hypot(p.x-signAt.x,p.y-signAt.y) > 0.3 { signMoved = CACurrentMediaTime() }
        signAt = p
        CATransaction.begin(); CATransaction.setDisableActions(true); sign.position = CGPoint(x:p.x,y:bounds.height-p.y); CATransaction.commit()
    }
    /// Every tick: it fades once the picture has come to rest, and at once when a pen is on.
    func step(_ now:Double,quick:Bool = false) {
        let dt = min(0.1,max(0,now-signStepped)); signStepped = now
        guard spot != nil, !holding, quick || now-signMoved > 0.7 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); sign.opacity = max(0,sign.opacity-Float(dt/(quick ? 0.15 : 0.5))); CATransaction.commit()
        if sign.opacity == 0 { spot = nil }
    }
    /// The way a drag goes, among those that lead somewhere; `d` with y down.
    static func way(_ d:CGPoint,among ways:Set<Way>) -> Way? {
        let far = hypot(d.x,d.y)
        guard far > 0 else { return nil }
        func along(_ w:Way) -> CGFloat { (w.step.x*d.x+w.step.y*d.y)/hypot(w.step.x,w.step.y)/far }
        return ways.max { along($0) < along($1) }.flatMap { along($0) > 0.55 ? $0 : nil }
    }
    /// `q` in this view's points, y pointing down.
    static func path(_ q:CameraQuad,_ ways:Set<Way>,scale k:CGFloat) -> CGPath {
        let p = CGMutablePath(), c = q.corners, b = q.bounds
        guard b.width > 40*k, b.height > 40*k else { return p }
        let d = inset*k
        func mix(_ a:CGPoint,_ b:CGPoint,_ t:CGFloat) -> CGPoint { CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t) }
        /// A bar in the middle of an edge, moved inwards.
        func bar(_ a:CGPoint,_ b:CGPoint,_ inX:CGFloat,_ inY:CGFloat,_ much:CGFloat) {
            let long = hypot(b.x-a.x,b.y-a.y), half = min(26*k,long*0.11)*much/max(1,long)
            for (n,t) in [0.5-half,0.5+half].enumerated() {
                let m = mix(a,b,t), at = CGPoint(x:m.x+inX*d,y:m.y+inY*d)
                if n == 0 { p.move(to:at) } else { p.addLine(to:at) }
            }
        }
        /// All of it where the picture goes to, less at the side it can be pushed from.
        func much(_ w:Way,_ back:Way) -> CGFloat? { ways.contains(w) ? 1 : ways.contains(back) ? 0.5 : nil }
        if let m = much(.left,.right) { bar(c[0],c[3],1,0,m) }
        if let m = much(.right,.left) { bar(c[1],c[2],-1,0,m) }
        if let m = much(.up,.down) { bar(c[0],c[1],0,1,m) }
        if let m = much(.down,.up) { bar(c[3],c[2],0,-1,m) }
        let arm = min(26*k,b.width*0.16,b.height*0.16)
        for (w,back,i,x,y) in [(Way.upLeft,Way.downRight,0,CGFloat(1),CGFloat(1)),(.upRight,.downLeft,1,-1,1),(.downRight,.upLeft,2,-1,-1),(.downLeft,.upRight,3,1,-1)] {
            guard let m = much(w,back) else { continue }
            let o = CGPoint(x:c[i].x+x*d,y:c[i].y+y*d), a = arm*(m == 1 ? 1 : 0.6)
            p.move(to:CGPoint(x:o.x+x*a,y:o.y)); p.addQuadCurve(to:CGPoint(x:o.x,y:o.y+y*a),control:o)
        }
        return p
    }
    func show(_ q:CameraQuad,_ ways:Set<Way>) {
        self.ways = ways; quad = q; placeSign()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bars.frame = bounds
        bars.lineWidth = Self.thick*App.uiScale
        var flip = CGAffineTransform(a:1,b:0,c:0,d:-1,tx:0,ty:bounds.height)
        bars.path = Self.path(q,ways,scale:App.uiScale).copy(using:&flip)
        CATransaction.commit()
    }
    func fade(to o:Float) { if bars.opacity != o { bars.opacity = o } }
    var shown: Float { bars.opacity }
    /// Whether a point of the screen is this near to one of the bars.
    func near(_ p:CGPoint,within d:CGFloat) -> Bool {
        guard let w = window, let path = bars.path, !path.isEmpty else { return false }
        // The reach around the bars is worked out once for each place, not at every move of the mouse.
        if reach?.path !== path || reach?.d != d { reach = (path,d,path.copy(strokingWithWidth:2*d,lineCap:.round,lineJoin:.round,miterLimit:1)) }
        let q = convert(w.convertPoint(fromScreen:p),from:nil)
        guard path.boundingBoxOfPath.insetBy(dx:-d,dy:-d).contains(q) else { return false }
        return reach?.area.contains(q) == true
    }
    private var reach: (path:CGPath,d:CGFloat,area:CGPath)?
}

extension App {
    typealias Spot = (layout:CameraLayout,left:Bool)
    /// Where a drag from one place leads: in a wide frame along the row of places, and from the small one down into its
    /// corner; in an upright frame over the small map of places.
    func dragged(_ from:Spot,_ dx:CGFloat,_ dy:CGFloat,_ ladder:[Spot]) -> Spot {
        if frameUpright { return uprightPlace(from,dx,dy) }
        let steps = Int((dx/Self.cameraGestureStep).rounded())
        var to = ladder[max(0,min(ladder.count-1,cameraIndex(from.layout,left:from.left,in:ladder)+steps))]
        if to.layout == .small, (from.layout == .smallBelow ? 1 : 0)+Int((dy/Self.cameraGestureStep).rounded()) >= 1 { to.layout = .smallBelow }
        return to
    }
    private struct SpotKey: Equatable { let layout: CameraLayout, left: Bool }
    func dragWays(_ from:Spot,_ ladder:[Spot]) -> Set<DragHints.Way> { dragWays(from,aspect:cameraAspect) { self.dragged($0,$1,$2,ladder) } }
    /// Also diagonal: where the picture really goes sideways and up or down at once, as from a lower corner to the side above.
    func dragWays(_ from:Spot,aspect:CGFloat = 16.0/9,_ to:(Spot,CGFloat,CGFloat)->Spot) -> Set<DragHints.Way> {
        func key(_ s:Spot) -> SpotKey { SpotKey(layout:s.layout,left:s.layout.centred ? false : s.left) }
        let step = Self.cameraGestureStep, frame = CGRect(x:0,y:0,width:1000*framing.format.ratio,height:1000)
        func middle(_ s:Spot) -> CGPoint { let b = s.layout.quad(in:frame,aspect:aspect,left:s.left).bounds; return CGPoint(x:b.midX,y:b.midY) }
        var out = DragHints.ways(from:key(from)) { key(to(from,$0*step,$1*step)) }
        let here = middle(from)
        for w in DragHints.Way.allCases where w.diagonal && !out.contains(w) {
            let there = to(from,w.step.x*step,w.step.y*step)
            guard key(there) != key(from) else { continue }
            let m = middle(there), x = (m.x-here.x)*w.step.x, y = (m.y-here.y)*w.step.y
            if min(x,y) > 0.3*max(x,y), min(x,y) > 1 { out.insert(w) }
        }
        return out
    }
    /// The ways one of the three pictures can go from where it is now. Only where it really gets: another picture may have the
    /// place, and what is larger does not make way for what is smaller.
    func slabWays(_ s:Slab) -> Set<DragHints.Way> {
        let at = spot(s), rest = spots()
        let key = WayKey(layout:at.layout,left:at.left,ratio:framing.format.ratio,aspect:s == .camera ? cameraAspect : s == .board ? Renderer.boardAspect : 16.0/9,
                         others:Slab.allCases.map { o in o == s ? -1 : rest[o].map { $0.layout.rawValue*2+($0.left ? 1 : 0) } ?? -2 },beside:s == .pdf ? pdf.beside : nil,narrow:cameraNarrower)
        if let old = waysSeen[s], old.key == key { return old.ways }
        var ways = Set<DragHints.Way>()
        if s == .pdf, let b = pdf.beside {
            // Towards the camera picture.
            switch b.layout { case .half, .whole: ways = [.down]; case .halfTop, .wholeTop: ways = [.up]; default: ways = [b.left ? .left : .right] }
        } else {
            ways = dragWays(at,aspect:key.aspect) { from,x,y in
                for n in 1...3 {
                    let k = CGFloat(n), to = self.dragged(s,from,k*x,k*y)
                    if Self.same(to,from) { continue }
                    var base = rest; base[s] = from
                    let real = self.apart(s,to:to,base:base)[s] ?? to
                    if !Self.same(real,from) { return real }
                }
                return from
            }
        }
        waysSeen[s] = (key,ways)
        return ways
    }
    struct WayKey: Equatable { let layout: CameraLayout, left: Bool, ratio: CGFloat, aspect: CGFloat, others: [Int], beside: Renderer.Beside?, narrow: Bool }
}
