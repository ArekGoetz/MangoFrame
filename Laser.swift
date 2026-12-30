import AppKit
import QuartzCore

/// The pen's three looks.
enum PenStyle: Int, CaseIterable {
    case ballpoint, fountain, chalk
    var label: String { ["Ballpoint","Fountain pen","Chalk"][rawValue] }
    var symbol: String { ["pencil","signature","scribble.variable"][rawValue] }
}
/// The fading laser, or the azure pen whose writing stays.
enum InkKind: Equatable {
    case laser, pen(PenStyle)
    var isPen: Bool { self != .laser }
}

/// How a stroke looks, on this screen and in the output alike.
enum Ink {
    // Ember: amber pushed toward orange, with a dark outline.
    static let coreColor = CGColor(srgbRed:1,green:0.47,blue:0.10,alpha:1)
    static let outlineColor = CGColor(srgbRed:0.11,green:0.04,blue:0.01,alpha:0.92)
    // Azure ink, a darker fountain-pen ink, and pale blue chalk.
    static let penColor = CGColor(srgbRed:0.0,green:0.50,blue:1.0,alpha:1)
    static let fountainColor = CGColor(srgbRed:0.0,green:0.36,blue:0.86,alpha:1)
    static let chalkColor = CGColor(srgbRed:0.66,green:0.84,blue:1.0,alpha:0.93)
    static let penOutline = CGColor(srgbRed:0.01,green:0.05,blue:0.14,alpha:0.7)
    /// Each ink as its (dark, bright) pair: dark over light backgrounds, bright over dark ones. Two per tool, and none twice.
    static func pairs(_ k:InkKind) -> [(dark:[CGFloat],bright:[CGFloat])] {
        let p = usualPairs(k)
        guard !Feel.inks.isEmpty else { return p }
        return p.indices.map { i in (Feel.inks[Feel.inkKey(k,i,false)] ?? p[i].dark,Feel.inks[Feel.inkKey(k,i,true)] ?? p[i].bright) }
    }
    static func usualPairs(_ k:InkKind) -> [(dark:[CGFloat],bright:[CGFloat])] {
        func c(_ h:Int) -> [CGFloat] { [CGFloat(h>>16&255)/255,CGFloat(h>>8&255)/255,CGFloat(h&255)/255] }
        switch k {
        // Bright yellow, which vanishes quickly, and bright cyan, which stays for half a minute.
        case .laser: return [(c(0xF5C300),c(0xFFEE33)),(c(0x00A3DB),c(0x35F0FF))]
        // Royal blue and green.
        case .pen(.ballpoint): return [(c(0x1550E6),c(0x62A8FF)),(c(0x0A8A3C),c(0x45E070))]
        // Violet and bordeaux.
        case .pen(.fountain): return [(c(0x741FC2),c(0xBF8BFF)),(c(0x9E1230),c(0xFF7768))]
        // Cream, a little grayer over white so it still shows faintly, and rose.
        case .pen(.chalk): return [([0.88,0.85,0.77],[0.985,0.965,0.90]),(c(0xCC2E8A),c(0xFF9FD2))]
        }
    }
    static func palette(_ k:InkKind) -> [CGColor] { pairs(k).indices.map { ink(k,$0) } }
    /// The ink for a background of this lightness (0 black, 1 white); it changes with the background.
    static func ink(_ k:InkKind,_ i:Int,background:CGFloat = 0.5) -> CGColor {
        let p = pairs(k), c = p[max(0,min(p.count-1,i))]
        let t = min(1,max(0,(background-0.35)/0.25)), s = t*t*(3-2*t)
        let v = (0..<3).map { c.bright[$0]+(c.dark[$0]-c.bright[$0])*s }
        return CGColor(srgbRed:v[0],green:v[1],blue:v[2],alpha:k == .pen(.chalk) ? 0.94 : 1)
    }
    /// Every stroke's edge is a middle gray, neither white nor black.
    static let rimColor = CGColor(gray:0.5,alpha:0.85)
    static func edge(for c:CGColor,laser:Bool) -> CGColor { rimColor }
    /// Thinner where a stroke begins and ends, over a few widths.
    static func taper(_ points:[CGPoint],_ widths:[CGFloat]) -> [CGFloat] {
        guard points.count > 2, widths.count == points.count else { return widths }
        var along = [CGFloat](repeating:0,count:points.count)
        for i in 1..<points.count { along[i] = along[i-1]+hypot(points[i].x-points[i-1].x,points[i].y-points[i-1].y) }
        let total = along.last ?? 0
        return points.indices.map { i in
            let reach = 3.5*widths[i], d = min(along[i],total-along[i])
            let t = min(1,d/max(reach,0.001)), s = t*t*(3-2*t)
            return widths[i]*(0.5+0.5*s)
        }
    }
    /// Samples joined by Catmull-Rom curves, a point every 2 or so.
    static func densify(_ p:[CGPoint],_ w:[CGFloat]) -> ([CGPoint],[CGFloat]) {
        guard p.count > 2, w.count == p.count else { return (p,w) }
        var outP = [p[0]], outW = [w[0]]
        for i in 0..<p.count-1 {
            let a = p[max(0,i-1)], b = p[i], c = p[i+1], d = p[min(p.count-1,i+2)]
            let n = max(1,min(12,Int(hypot(c.x-b.x,c.y-b.y)/2)))
            for k in 1...n {
                let t = CGFloat(k)/CGFloat(n), t2 = t*t, t3 = t2*t
                func cr(_ a:CGFloat,_ b:CGFloat,_ c:CGFloat,_ d:CGFloat) -> CGFloat {
                    0.5*(2*b+(c-a)*t+(2*a-5*b+4*c-d)*t2+(3*b-a-3*c+d)*t3)
                }
                outP.append(CGPoint(x:cr(a.x,b.x,c.x,d.x),y:cr(a.y,b.y,c.y,d.y)))
                outW.append(w[i]+(w[i+1]-w[i])*t)
            }
        }
        return (outP,outW)
    }
    /// The cyan laser is 30% transparent, the wide yellow one 40%; the pen is solid.
    static func opacity(_ k:InkKind,_ color:Int = 1) -> CGFloat { k == .laser ? (color == 0 ? yellowShows : cyanShows) : 1 }
    static var yellowShows: CGFloat = 0.60, cyanShows: CGFloat = 0.70
    /// The laser and the pen turn themselves off after this long without writing.
    static var idleOff = 45.0
    /// Yellow stays for 3 s after release and is gone 3 s later: it disappears in the order and rhythm in which it was
    /// drawn, each part softly. Cyan fades all at once over 30 s, slowly at first.
    static var stay = 3.0, long = 30.0
    static func life(_ color:Int) -> Double { color == 0 ? 2*stay : long }
    static func fade(age:Double) -> CGFloat { let u = min(1,max(0,age/life(1))); return CGFloat(1-u*u*u) }
    /// How much of each point still shows: `u` from 0 to 1 after release, `at` the points' own times from 0 to 1.
    static let soft = 0.3
    static func vanish(_ u:Double,at:[Double]) -> [CGFloat] {
        let front = u*(1+soft)
        return at.map { let a = min(1,max(0,($0+soft-front)/soft)); return CGFloat(a*a*(3-2*a)) }
    }
    static let holdReach: CGFloat = 4
    /// How long the pen has rested at the stroke's end.
    static func holdDuration(_ points:[CGPoint],_ times:[Double],at now:Double) -> Double {
        guard let last = points.last, points.count == times.count, points.count > 1 else { return 0 }
        var start = points.count-1
        while start > 0, hypot(points[start-1].x-last.x,points[start-1].y-last.y) <= holdReach { start -= 1 }
        return start > 0 ? max(0,now-times[start]) : 0
    }
    /// The laser is 1.5/400 of the window height; the pen half of that.
    /// The yellow laser, which vanishes quickly, is two and a quarter times as wide.
    static func width(windowHeight h:CGFloat,kind:InkKind = .laser,color:Int = 1) -> CGFloat {
        let own: CGFloat
        switch kind {
        case .laser: own = color == 0 ? broad.yellow : broad.cyan
        case .pen(.ballpoint): own = broad.ballpoint
        case .pen(.fountain): own = broad.fountain
        case .pen(.chalk): own = broad.chalk
        }
        return (kind == .laser ? max(3,h*1.5/400)*(color == 0 ? 2.25 : 1) : max(1.5,h*0.75/400))*1.25*1.2*own
    }
    /// How wide each is, against the usual.
    static var broad = (chalk:CGFloat(1),ballpoint:CGFloat(1),fountain:CGFloat(1),yellow:CGFloat(1),cyan:CGFloat(1))
    /// How far the drawing reaches beyond the stroke's centre line.
    static func reach(_ k:InkKind,_ width:CGFloat) -> CGFloat {
        switch k {
        case .laser, .pen(.ballpoint): return outline(width)/2+1
        case .pen(.fountain): return width*1.4+2
        case .pen(.chalk): return width*2.4+2
        }
    }
    /// Whether a stroke starts, and ends, more slowly than it moves on average: a sign of a deliberate figure.
    static func slowEnds(_ p:[CGPoint],_ t:[Double]) -> (Bool,Bool) {
        guard p.count >= 8, p.count == t.count, let t0 = t.first, let t1 = t.last, t1 > t0 else { return (false,false) }
        let total = InkShape.length(p), mean = total/CGFloat(t1-t0)
        guard total > 0, mean > 0 else { return (false,false) }
        func speed(_ range:ClosedRange<Int>) -> CGFloat {
            let q = Array(p[range]), dt = t[range.upperBound]-t[range.lowerBound]
            return dt > 0 ? InkShape.length(q)/CGFloat(dt) : mean
        }
        let k = max(2,p.count/7)
        return (speed(0...k) < 0.75*mean,speed((p.count-1-k)...(p.count-1)) < 0.75*mean)
    }
    /// How much a stroke brakes towards its end, from 0 to 1: how long its last quarter takes, against the quarters in its
    /// middle. A hand that only stops takes less than twice as long, one that aims at a point much longer. The very end does
    /// not count, nor how long the pen rests there.
    static func braking(_ p:[CGPoint],_ t:[Double]) -> CGFloat {
        guard p.count >= 8, p.count == t.count else { return 0 }
        var far: [CGFloat] = [0]; far.reserveCapacity(p.count)
        for i in 1..<p.count { far.append(far[i-1]+hypot(p[i].x-p[i-1].x,p[i].y-p[i-1].y)) }
        let all = far[far.count-1]
        guard all > 20 else { return 0 }
        func when(_ share:CGFloat) -> Double {
            let d = share*all
            guard let i = far.firstIndex(where:{ $0 >= d }), i > 0 else { return t[0] }
            let u = far[i]-far[i-1]
            return u > 0 ? t[i-1]+(t[i]-t[i-1])*Double((d-far[i-1])/u) : t[i]
        }
        let middle = (when(0.75)-when(0.25))/0.50, end = (when(0.97)-when(0.75))/0.22
        guard middle > 1e-6 else { return 0 }
        return min(1,max(0,CGFloat(end/middle)-1.9)/1.6)
    }
    /// A fountain pen: thinner when fast, and thinner along its nib's 45° edge.
    static func nib(_ points:[CGPoint],_ times:[Double],width:CGFloat) -> [CGFloat] {
        guard points.count == times.count, points.count > 1 else { return points.map { _ in width } }
        var out = [CGFloat](), last = width
        for i in points.indices {
            let a = points[max(0,i-1)], b = points[min(points.count-1,i+1)]
            let dt = max(0.004,times[min(points.count-1,i+1)]-times[max(0,i-1)])
            let speed = hypot(b.x-a.x,b.y-a.y)/CGFloat(dt)
            let angle = atan2(b.y-a.y,b.x-a.x)
            // Slower is a little heavier, faster a little lighter, as pressure would make it.
            let w = width*(1.50-0.85*min(1,speed/1400))*(0.62+0.38*abs(sin(angle - .pi/4)))
            last = i == 0 ? w : last+(w-last)*0.35
            out.append(last)
        }
        return out
    }
    /// Draws one stroke in source points, y pointing down, minus the windows in front of it.
    /// Over the live camera it gets a faint glass sheen.
    static func render(_ ctx:CGContext,kind:InkKind,path:CGPath,points:[CGPoint],widths:[CGFloat],width:CGFloat,seed:Int,shaped:Bool,
                       color:Int = 0,background:CGFloat = 0.5,hidden:[CGRect] = [],glass:Bool = false,shows:[CGFloat] = []) {
        ctx.beginTransparencyLayer(auxiliaryInfo:nil)
        let glass = glass && shows.isEmpty
        if glass {
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.addPath(path); ctx.setStrokeColor(CGColor(gray:1,alpha:0.16)); ctx.setLineWidth(width*2.6); ctx.strokePath()
        }
        if shows.count == points.count, points.count > 1 { renderVanishing(ctx,points:points,shows:shows,width:width,core:ink(kind,color,background:background)) }
        else { renderInk(ctx,kind:kind,path:path,points:points,widths:widths,width:width,seed:seed,shaped:shaped,core:ink(kind,color,background:background),background:background) }
        if glass {
            ctx.saveGState()
            ctx.translateBy(x:-width*0.22,y:-width*0.22)
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.addPath(path); ctx.setStrokeColor(CGColor(gray:1,alpha:0.42)); ctx.setLineWidth(max(0.6,width*0.32)); ctx.strokePath()
            ctx.restoreGState()
        }
        if !hidden.isEmpty {
            ctx.setBlendMode(.clear)
            ctx.fill(hidden)
            ctx.setBlendMode(.normal)
        }
        ctx.endTransparencyLayer()
    }
    /// A line that is disappearing. Its fading part is drawn whole and then taken away in steps, each from the line's
    /// beginning to a little farther back than the one before, so there is no seam anywhere along it. What still shows
    /// fully is drawn over that, also where it crosses what has gone.
    private static func renderVanishing(_ ctx:CGContext,points raw:[CGPoint],shows:[CGFloat],width:CGFloat,core:CGColor) {
        var p = raw
        for i in 1..<max(1,raw.count-1) { p[i] = CGPoint(x:(raw[i-1].x+2*raw[i].x+raw[i+1].x)/4,y:(raw[i-1].y+2*raw[i].y+raw[i+1].y)/4) }
        let (line,strength) = densify(p,shows)
        guard let from = strength.firstIndex(where:{ $0 > 0.01 }) else { return }
        let full = strength.firstIndex { $0 > 0.99 } ?? line.count-1
        func stroke(_ range:ClosedRange<Int>,_ color:CGColor,_ w:CGFloat,_ cap:CGLineCap) {
            let piece = CGMutablePath(); piece.addLines(between:Array(line[range]))
            ctx.addPath(piece); ctx.setLineCap(cap); ctx.setLineJoin(.round); ctx.setStrokeColor(color); ctx.setLineWidth(w); ctx.strokePath()
        }
        let passes = [(rimColor,outline(width)),(core,width)], end = line.count-1
        if full > from {
            ctx.beginTransparencyLayer(auxiliaryInfo:nil)
            for (c,w) in passes { stroke(from...min(end,full+1),c,w,.butt) }
            ctx.setBlendMode(.destinationOut)
            let steps = 20
            var before: CGFloat = 1
            for n in stride(from:steps-1,through:1,by:-1) {
                let level = CGFloat(n)/CGFloat(steps)
                guard let last = strength[from...full].lastIndex(where:{ $0 < level+0.5/CGFloat(steps) }), last > from else { continue }
                stroke(from...last,CGColor(gray:0,alpha:1-level/before),outline(width)+3,.butt)
                before = level
            }
            ctx.setBlendMode(.normal)
            ctx.endTransparencyLayer()
        }
        guard full < end else { return }
        // The edge is a little transparent: it replaces what is there instead of darkening it a second time, and the
        // ink begins a touch before the edge does, so the two parts meet without a mark.
        ctx.setBlendMode(.copy)
        for (n,(c,w)) in passes.enumerated() {
            stroke(max(from,full-2*n)...end,c,w,.butt); stroke(max(full,end-1)...end,c,w,.round)
        }
        ctx.setBlendMode(.normal)
    }
    private static func renderInk(_ ctx:CGContext,kind:InkKind,path:CGPath,points:[CGPoint],widths:[CGFloat],width:CGFloat,seed:Int,shaped:Bool,core:CGColor,background:CGFloat) {
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        let rim = rimColor
        func stroke(_ color:CGColor,_ w:CGFloat) {
            ctx.addPath(path); ctx.setStrokeColor(color); ctx.setLineWidth(w); ctx.strokePath()
        }
        switch kind {
        case .laser:
            stroke(rim,outline(width)); stroke(core,width)
        case .pen(.ballpoint):
            stroke(rim,width+2*max(0.5,width*0.22)); stroke(core,width)
        case .pen(.fountain):
            guard !shaped, points.count > 1, widths.count == points.count else {
                stroke(rim,width*1.1+1.2); stroke(core,width*1.1); return
            }
            var p = points
            for i in 1..<max(1,points.count-1) {
                p[i] = CGPoint(x:(points[i-1].x+2*points[i].x+points[i+1].x)/4,y:(points[i-1].y+2*points[i].y+points[i+1].y)/4)
            }
            for (color,extra) in [(rim,CGFloat(1.2)),(core,0)] {
                ctx.setStrokeColor(color)
                for i in 1..<p.count {
                    ctx.setLineWidth((widths[i-1]+widths[i])/2+extra)
                    ctx.move(to:p[i-1]); ctx.addLine(to:p[i]); ctx.strokePath()
                }
            }
        case .pen(.chalk):
            let w = width*2, area = path.boundingBoxOfPath.insetBy(dx:-w*1.2-1,dy:-w*1.2-1)
            // On something light it needs a dark edge to be seen.
            if CGFloat(core.components?.prefix(3).reduce(0,+) ?? 0) > 2, background > 0.35 { stroke(CGColor(srgbRed:0,green:0.04,blue:0.12,alpha:0.22),w+1.5) }
            // Chalk catches on the raised points of a surface: thinly along the edges of the line and as dust beside it, nearly
            // everywhere in its middle. The board shines through a little, and a breath of dust lies around it. The hand turns the
            // stick as it writes, so the line is never quite as wide everywhere. The surface stays where it is, so what is written
            // later over it finds the same points.
            let bones = chalkLine(path,step:max(1.2,w*0.42)), sway = chalkWidths(bones,w,seed:seed)
            let edges: [(CGFloat,CGFloat)] = [(2.1,0.035),(1.50,0.12),(1.22,0.42),(1.04,0.80)], middle: [(CGFloat,CGFloat)] = [(0.86,0.97)]
            for (n,passes) in [edges,middle].enumerated() {
                ctx.saveGState()
                if let (mask,place) = grain(n,area) { ctx.clip(to:area); ctx.clip(to:place,mask:mask) }
                for (wide,much) in passes {
                    ctx.addPath(ribbon(bones,sway,wide)); ctx.setFillColor(core.copy(alpha:core.alpha*much) ?? core); ctx.fillPath(using:.winding)
                }
                ctx.restoreGState()
            }
        }
    }
    /// The middle of a line as points at even distances.
    static func chalkLine(_ path:CGPath,step:CGFloat) -> [CGPoint] {
        var p = [CGPoint]()
        path.applyWithBlock { e in
            let q = e.pointee.points, last = p.last ?? .zero
            switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: p.append(q[0])
            case .addQuadCurveToPoint:
                let c = q[0], b = q[1], n = max(1,min(12,Int((hypot(b.x-last.x,b.y-last.y)/3).rounded(.up))))
                for k in 1...n { let t = CGFloat(k)/CGFloat(n), u = 1-t; p.append(CGPoint(x:u*u*last.x+2*u*t*c.x+t*t*b.x,y:u*u*last.y+2*u*t*c.y+t*t*b.y)) }
            case .addCurveToPoint:
                let c = q[0], d = q[1], b = q[2]
                for k in 1...24 {
                    let t = CGFloat(k)/24, u = 1-t, f0 = u*u*u, f1 = 3*u*u*t, f2 = 3*u*t*t, f3 = t*t*t
                    let x: CGFloat = f0*last.x+f1*c.x+f2*d.x+f3*b.x, y: CGFloat = f0*last.y+f1*c.y+f2*d.y+f3*b.y
                    p.append(CGPoint(x:x,y:y))
                }
            default: break
            }
        }
        guard p.count > 1 else { return p }
        // Counted from the beginning, so what is written stays as it is while the line grows.
        var out = [p[0]], left = step
        for i in 1..<p.count {
            let a = p[i-1], b = p[i], l = hypot(b.x-a.x,b.y-a.y)
            // The pen was lifted between two parts of a figure: they are not joined.
            var at = left
            while at <= l, l > 0, out.count < 4000 { out.append(CGPoint(x:a.x+(b.x-a.x)*at/l,y:a.y+(b.y-a.y)*at/l)); at += step }
            left = at-l
        }
        if let e = p.last, let o = out.last, hypot(e.x-o.x,e.y-o.y) > 0.05 { out.append(e) }
        return out
    }
    /// How wide the line is at each of its points: slowly wider and narrower by about a tenth, and a little thinner where the
    /// chalk is set down.
    static func chalkWidths(_ p:[CGPoint],_ w:CGFloat,seed:Int) -> [CGFloat] {
        func value(_ n:Int,_ k:Int) -> CGFloat {
            var h = UInt64(bitPattern:Int64(n &* 7919 &+ k &* 104729 &+ seed &* 15485863)); h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33
            return CGFloat(h & 0xffff)/65535*2-1
        }
        func smooth(_ x:CGFloat,_ k:Int) -> CGFloat { let i = Int(x.rounded(.down)), t = x-CGFloat(i), s = t*t*(3-2*t); return value(i,k)*(1-s)+value(i+1,k)*s }
        var far: CGFloat = 0
        return p.indices.map { i in
            if i > 0 { far += hypot(p[i].x-p[i-1].x,p[i].y-p[i-1].y) }
            let u = far/w, begun = min(1,0.86+0.14*u/1.5)
            return w*begun*(1+0.11*smooth(u/5.5,1)+0.06*smooth(u/1.7,2))
        }
    }
    /// The line filled between its two edges, `k` times as wide.
    static func ribbon(_ p:[CGPoint],_ w:[CGFloat],_ k:CGFloat) -> CGPath {
        let out = CGMutablePath()
        func round(_ i:Int) { let r = w[i]*k/2; out.addEllipse(in:CGRect(x:p[i].x-r,y:p[i].y-r,width:2*r,height:2*r)) }
        guard p.count > 1 else { if !p.isEmpty { round(0) }; return out }
        var side = [CGPoint](); side.reserveCapacity(p.count)
        for i in p.indices {
            let a = p[max(0,i-1)], b = p[min(p.count-1,i+1)], l = max(1e-6,hypot(b.x-a.x,b.y-a.y))
            side.append(CGPoint(x:-(b.y-a.y)/l,y:(b.x-a.x)/l))
        }
        round(0); round(p.count-1)
        for i in 1..<p.count {
            let a = p[i-1], b = p[i], m = side[i-1], n = side[i], r = w[i-1]*k/2, s = w[i]*k/2
            // Round where it turns sharply.
            if i < p.count-1, m.x*n.x+m.y*n.y < 0.93 { round(i) }
            let q = [CGPoint(x:a.x+m.x*r,y:a.y+m.y*r),CGPoint(x:b.x+n.x*s,y:b.y+n.y*s),CGPoint(x:b.x-n.x*s,y:b.y-n.y*s),CGPoint(x:a.x-m.x*r,y:a.y-m.y*r)]
            // All the same way round as a circle, so that nothing cancels where the line crosses itself.
            var area: CGFloat = 0
            for j in 0..<4 { let c = q[j], d = q[(j+1)%4]; area += c.x*d.y-d.x*c.y }
            out.addLines(between:area >= 0 ? q : q.reversed()); out.closeSubpath()
        }
        return out
    }
    /// The surface that chalk is drawn on: a picture of its raised points for the edges (0) and for the middle (1) of a line,
    /// repeated every 256 points and fixed to the screen's own points.
    private static let tiles: [[UInt8]] = BoardPicture.grain(tile)
    private static let tile = 512, tileSide: CGFloat = 256
    private static var grains = [Int:CGImage](), grainLock = NSLock()
    private static func grain(_ n:Int,_ area:CGRect) -> (CGImage,CGRect)? {
        guard area.width > 0, area.height > 0, area.width < 12_000, area.height < 12_000 else { return nil }
        let x = (area.minX/tileSide).rounded(.down), y = (area.minY/tileSide).rounded(.down)
        let columns = Int((area.maxX/tileSide).rounded(.up)-x), rows = Int((area.maxY/tileSide).rounded(.up)-y)
        guard columns > 0, rows > 0, columns*rows <= 400 else { return nil }
        let place = CGRect(x:x*tileSide,y:y*tileSide,width:CGFloat(columns)*tileSide,height:CGFloat(rows)*tileSide), key = n+2*(columns+64*rows)
        grainLock.lock(); defer { grainLock.unlock() }
        if let old = grains[key] { return (old,place) }
        let one = tiles[n], w = columns*tile
        var all = [UInt8](); all.reserveCapacity(w*rows*tile)
        for _ in 0..<rows { for r in 0..<tile { for _ in 0..<columns { all.append(contentsOf:one[r*tile..<(r+1)*tile]) } } }
        guard let data = CGDataProvider(data:Data(all) as CFData),
              let image = CGImage(width:w,height:rows*tile,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),provider:data,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return nil }
        if grains.count > 24 { grains = [:] }
        grains[key] = image
        return (image,place)
    }
    static func outline(_ width:CGFloat) -> CGFloat { width+2*max(0.75,width*0.3) }

    /// A smooth curve through a light average of the points, exact at both ends.
    static func path(_ raw:[CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = raw.first, let last = raw.last else { return path }
        path.move(to:first)
        guard raw.count > 2 else {
            path.addLine(to:raw.count == 1 ? CGPoint(x:first.x+0.01,y:first.y) : last)
            return path
        }
        var p = raw
        // Where the hand goes slowly its places lie close together, and their trembling is averaged away. Where it goes fast they
        // lie far apart: averaging would cut every bend, so there the curve goes through the places themselves.
        for i in 1..<raw.count-1 {
            let a = raw[i-1], b = raw[i], c = raw[i+1], apart = min(hypot(b.x-a.x,b.y-a.y),hypot(c.x-b.x,c.y-b.y))
            let fast = min(1,max(0,(apart-2)/4)), k = 0.25-0.375*fast
            p[i] = CGPoint(x:b.x+k*(a.x-2*b.x+c.x),y:b.y+k*(a.y-2*b.y+c.y))
        }
        for i in 1..<p.count-1 {
            path.addQuadCurve(to:CGPoint(x:(p[i].x+p[i+1].x)/2,y:(p[i].y+p[i+1].y)/2),control:p[i])
        }
        path.addLine(to:last)
        return path
    }
    static func path(_ shape:InkShape) -> CGPath {
        let path = CGMutablePath()
        switch shape {
        case let .line(a,b): path.move(to:a); path.addLine(to:b)
        case let .arrow(a,b): path.addLines(between:arrow(a,b))
        case let .circle(c,r):
            path.addEllipse(in:CGRect(x:c.x-r,y:c.y-r,width:2*r,height:2*r))
            // A dot at the centre: a zero-length line drawn with round caps.
            path.move(to:c); path.addLine(to:c)
        case let .rectangle(v),let .polygon(v): path.addLines(between:v); path.closeSubpath()
        case let .closed(p):
            func middle(_ i:Int) -> CGPoint { let a = p[i%p.count], b = p[(i+1)%p.count]; return CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2) }
            path.move(to:middle(0))
            for i in 1...p.count { path.addQuadCurve(to:middle(i),control:p[i%p.count]) }
            path.closeSubpath()
        }
        return path
    }
    /// A segment with a small head at its end, in one go of the pen.
    static func arrow(_ a:CGPoint,_ b:CGPoint) -> [CGPoint] {
        let long = hypot(b.x-a.x,b.y-a.y)
        guard long > 1 else { return [a,b] }
        let head = min(19,0.30*long), x = (a.x-b.x)/long*head, y = (a.y-b.y)/long*head, c: CGFloat = cos(0.46), s: CGFloat = sin(0.46)
        return [a,b,CGPoint(x:b.x+x*c-y*s,y:b.y+x*s+y*c),b,CGPoint(x:b.x+x*c+y*s,y:b.y-x*s+y*c)]
    }
    /// Points along a finished stroke, for finding it under the mouse.
    static func trace(_ shape:InkShape?,_ raw:[CGPoint]) -> [CGPoint] {
        switch shape {
        case let .line(a,b)?: return [a,b]
        case let .arrow(a,b)?: return arrow(a,b)
        case let .circle(c,r)?: return (0...48).map { let t = CGFloat($0)/48*2 * .pi; return CGPoint(x:c.x+r*cos(t),y:c.y+r*sin(t)) }
        case let .rectangle(v)?,let .polygon(v)?,let .closed(v)?: return v+[v[0]]
        case nil: return raw.count > 80 ? InkShape.resample(raw,80) : raw
        }
    }
    /// Where the next two samples will land, from the live stroke's speed and its bend.
    /// Redrawn with every real sample, so a wrong guess is corrected at once.
    static func predict(_ points:[CGPoint],_ times:[Double]) -> [CGPoint] {
        guard points.count == times.count, points.count >= 4, let last = points.last, let end = times.last else { return [] }
        let from = times.lastIndex { end-$0 >= 0.03 } ?? 0, dt = end-times[from]
        guard dt > 0.004, dt < 0.2 else { return [] }
        var vx = (last.x-points[from].x)/CGFloat(dt), vy = (last.y-points[from].y)/CGFloat(dt)
        let speed = hypot(vx,vy)
        guard speed > 60 else { return [] }
        // The spacing of recent samples, and the bend between the older and the newer half of the window.
        let n = points.count, h = CGFloat(min(0.02,max(0.004,(end-times[max(0,n-4)])/3)))
        let mid = (from+n-1)/2, t1 = times[mid]-times[from], t2 = end-times[mid]
        var ax: CGFloat = 0, ay: CGFloat = 0
        if t1 > 0.002, t2 > 0.002 {
            let v1x = (points[mid].x-points[from].x)/CGFloat(t1), v1y = (points[mid].y-points[from].y)/CGFloat(t1)
            let v2x = (last.x-points[mid].x)/CGFloat(t2), v2y = (last.y-points[mid].y)/CGFloat(t2)
            ax = (v2x-v1x)/CGFloat((t1+t2)/2); ay = (v2y-v1y)/CGFloat((t1+t2)/2)
            // The bend may turn the line, never more than the speed itself.
            let a = hypot(ax,ay), cap = speed*12
            if a > cap { ax *= cap/a; ay *= cap/a }
            // The speed now, at the newest sample, rather than the average over the window.
            vx = v2x+ax*CGFloat(t2/2); vy = v2y+ay*CGFloat(t2/2)
        }
        var out = [CGPoint]()
        for k in 1...2 {
            let s = h*CGFloat(k)
            var d = CGPoint(x:vx*s+ax*s*s/2,y:vy*s+ay*s*s/2)
            let reach = hypot(d.x,d.y), most = min(18,speed*0.025)*CGFloat(k)/2
            if reach > most { d = CGPoint(x:d.x*most/reach,y:d.y*most/reach) }
            out.append(CGPoint(x:last.x+d.x,y:last.y+d.y))
        }
        return out
    }
}

/// What the renderer needs to repeat a stroke, in source points.
struct InkMark: Equatable {
    let id: Int, revision: Int
    let path: CGPath, box: CGRect, width: CGFloat
    let offset: CGPoint, alpha: CGFloat
    var kind = InkKind.laser, points = [CGPoint](), widths = [CGFloat](), shaped = false, color = 0
    var background: CGFloat = 0.5, hidden = [CGRect](), glass = false
    /// While a yellow laser line disappears: how much of each point still shows.
    var shows = [CGFloat]()
    /// Shows over the camera: written on it, or still being written. Other writing stays behind the camera.
    var front = false
    /// Written on the chalkboard, or on a page of a PDF below it; both lie between the windows and the camera.
    /// `page`: which page, or which of the four boards.
    var board = false, page: Int?
    var level: Int { front ? 3 : board ? 2 : page != nil ? 1 : 0 }
    /// While the camera moves: the perspective map (3 × 3, by rows) that carries the finished drawing along with
    /// the picture, and the picture's box to cut it to. The drawing itself is not made again.
    var warp: [CGFloat]?, clip: CGRect?
    /// Still being written: it is drawn at once, whatever else there is to draw.
    var live = false
    /// A pasted picture instead of a line; `points` are its corners from the upper left on.
    var image: CGImage?
    func render(_ ctx:CGContext) {
        if let image { Self.paste(ctx,image,points,hidden); return }
        Ink.render(ctx,kind:kind,path:path,points:points,widths:widths,width:width,seed:id,shaped:shaped,color:color,
                   background:background,hidden:hidden,glass:glass,shows:shows)
    }
    static func paste(_ ctx:CGContext,_ image:CGImage,_ p:[CGPoint],_ hidden:[CGRect]) {
        guard p.count >= 4 else { return }
        ctx.beginTransparencyLayer(auxiliaryInfo:nil)
        ctx.saveGState()
        // The unit square, its y up, onto the corners.
        ctx.concatenate(CGAffineTransform(a:p[1].x-p[0].x,b:p[1].y-p[0].y,c:p[0].x-p[3].x,d:p[0].y-p[3].y,tx:p[3].x,ty:p[3].y))
        ctx.interpolationQuality = .high
        ctx.draw(image,in:CGRect(x:0,y:0,width:1,height:1))
        ctx.restoreGState()
        if !hidden.isEmpty { ctx.setBlendMode(.clear); ctx.fill(hidden); ctx.setBlendMode(.normal) }
        ctx.endTransparencyLayer()
    }
    static func == (a:Self,b:Self) -> Bool { a.id == b.id && a.revision == b.revision && a.offset == b.offset && a.alpha == b.alpha && a.warp == b.warp && a.clip == b.clip && a.front == b.front && a.board == b.board && a.page == b.page }
}

final class Laser: NSObject {
    struct Under { let id: UInt32, box: CGRect }
    private struct Stroke {
        var id: Int, width: CGFloat, under: Under?
        let kind: InkKind
        /// The drawn object a pen stroke belongs to, named after its first stroke.
        var object = 0
        /// On the camera, a board or a page: the line's width, and its changing widths, where the picture has its usual size.
        var unitWidth: CGFloat = 0, unitWidths = [CGFloat]()
        var points: [CGPoint], times: [Double], widths = [CGFloat]()
        var color = 0
        /// How light the screen is behind it, for its ink; the windows in front of it; written on the live camera.
        var background: CGFloat = 0.5, covered = [CGRect](), video: VideoPlace?
        /// Being erased since this time: it fades out.
        var erasing: Double?
        /// On the camera: where its points and outline sit on the picture itself.
        var uv = [CGPoint](), uvTrace = [CGPoint]()
        /// The camera is moving: how the drawing is carried along, until it lands and is drawn sharply again.
        var warp: [CGFloat]?, clip: CGRect?
        /// A yellow laser line that is disappearing: how far, from 0 to 1.
        var gone: Double?
        /// When the whole line was drawn, where this is a part of one that crossed windows.
        var span: (Double,Double)?
        /// Windows already in front of its own where it began: it was written on top of them.
        var above = Set<UInt32>()
        /// Before the group was made smaller.
        var base: (points:[CGPoint],trace:[CGPoint],path:CGPath)?
        /// `bounds` is the path's own box, worked out once per path.
        var path: CGPath { didSet { bounds = path.boundingBoxOfPath } }
        private(set) var bounds = CGRect.zero
        var trace = [CGPoint](), shape: InkShape? = nil
        /// A pasted picture: its corners are the points.
        var image: CGImage?
        /// Its object has already been made smaller.
        var shrunk = false
        var revision = 0, released: Double? = nil, offset = CGPoint.zero, hidden = false, alpha: CGFloat = 1
        var away = false
        init(id:Int,width:CGFloat,under:Under?,kind:InkKind,points:[CGPoint],times:[Double],path:CGPath) {
            self.id = id; self.width = width; self.under = under; self.kind = kind
            self.points = points; self.times = times; self.path = path
            bounds = path.boundingBoxOfPath
        }
    }
    weak var app: App?
    /// Which tool the mouse draws with, or nil.
    private(set) var mode: InkKind?
    var on: Bool { mode != nil }
    var penStyle = PenStyle.ballpoint
    private(set) var lastActive = 0.0
    /// Slight smoothing; a stroke still begins and ends exactly where the pointer was.
    var smoothing = 1
    private var rawLast: CGPoint?
    /// Takes the acceleration out while a line is being drawn.
    var pen = PenPath()
    /// The pen's way between the reports of the hand's device, and where it stands in the picture being shown (source
    /// points): what is being written ends exactly there, so ink and nib stay together.
    var motion = PenMotion(), tip: (p:CGPoint,t:Double)?
    func show(tip p:CGPoint,at t:Double) {
        // While a held pen shows a figure, the figure stays.
        guard let i = live, snapped == nil else { return }
        if let was = tip, was.p == p, let end = strokes[i].times.last, was.t > end { return }
        tip = (p,t)
        strokes[i].path = Ink.path(visible(strokes[i]).points)
        strokes[i].revision += 1; changed = true
    }
    /// The points to draw. While writing: up to the nib, or, without a display link, a guess at the next two.
    private func visible(_ s:Stroke) -> (points:[CGPoint],widths:[CGFloat]) {
        let all = free(s)
        // On a slanted board the box to cut at is not enough: what leaves it runs along its edge until the pen is lifted.
        guard s.released == nil, let v = s.video, v.pane.isBoard, abs(v.corners[0].y-v.corners[1].y) > 0.5 || abs(v.corners[3].y-v.corners[2].y) > 0.5 else { return all }
        let r = surface(v)
        return (all.points.map { p in let q = v.picture(p); return r.contains(q) ? p : v.screen(CGPoint(x:min(r.maxX,max(r.minX,q.x)),y:min(r.maxY,max(r.minY,q.y)))) },all.widths)
    }
    private func free(_ s:Stroke) -> (points:[CGPoint],widths:[CGFloat]) {
        guard s.released == nil, s.shape == nil else { return (s.points,s.widths) }
        let even = s.widths.count == s.points.count
        if let tip, let first = s.times.first, s.times.count == s.points.count {
            guard tip.t > first else { return ([s.points[0]],even ? [s.widths[0]] : s.widths) }
            let n = max(1,(s.times.lastIndex { $0 <= tip.t-0.002 } ?? 0)+1)
            return (Array(s.points.prefix(n))+[tip.p],even ? Array(s.widths.prefix(n))+[s.widths[n-1]] : s.widths)
        }
        let next = Ink.predict(s.points,s.times)
        return (s.points+next,even ? s.widths+next.map { _ in s.widths.last ?? s.width } : s.widths)
    }
    var reports = PadRate()
    private var filter = OneEuro()
    /// Most recently used ink first, per tool.
    var colorOrder = [String:[Int]]()
    static func toolKey(_ k:InkKind) -> String {
        switch k { case .laser: return "laser"; case .pen(let s): return ["ballpoint","fountain","chalk"][s.rawValue] }
    }
    func colors(_ k:InkKind) -> [Int] {
        let order = (colorOrder[Self.toolKey(k)] ?? []).filter { $0 < Ink.pairs(k).count }
        return order+(0..<Ink.palette(k).count).filter { !order.contains($0) }
    }
    func color(_ k:InkKind) -> Int { colors(k).first ?? 0 }
    func choose(_ color:Int,for k:InkKind) {
        colorOrder[Self.toolKey(k)] = [color]+colors(k).filter { $0 != color }
    }
    // 2 s after the last pen stroke the new writing shrinks by itself to 70%, if that is wanted, but not what was added to an
    // object that is already small.
    static let restBeforeShrink = 2.0
    static var shrinkTime = 0.6, shrinkTo: CGFloat = 0.7
    /// Seconds of rest before pen writing shrinks; 0 turns shrinking off. Set from the options.
    var shrinkDelay = Laser.restBeforeShrink
    private var group = [Int](), lastPenEnd = -1e9
    private var shrinking = [(ids:[Int],anchor:CGPoint,start:Double)]()
    var shrinkingGroup: Bool { !shrinking.isEmpty || !mending.isEmpty }
    private var strokes = [Stroke]()
    private var nextID = 1, liveID: Int?
    private var changed = false, lastShift = -100.0
    /// A window carrying strokes moved a moment ago: keep the display rate up.
    var animating: Bool { CACurrentMediaTime()-lastShift < 0.35 || strokes.contains { $0.erasing != nil || $0.gone != nil } }
    // MARK: erasing
    static var eraseFade = 0.8, undoTime = 30.0
    /// Where writing sits: on the camera picture, on one window, or on the desktop.
    enum Place: Hashable { case video, board(Int), page(Int,Int), window(UInt32), desktop }
    private func place(_ s:Stroke) -> Place {
        switch s.video?.pane {
        case .camera?: return .video
        case .slate(let n)?: return .board(n)
        case .page(let d,let n)?: return .page(d,n)
        case nil: return s.under.map { .window($0.id) } ?? .desktop
        }
    }
    /// How high something lies: windows, the pages of a PDF, the chalkboard, the camera picture.
    private static func height(_ p:VideoPlace.Pane?) -> Int {
        switch p { case .camera?: return 3; case .slate?: return 2; case .page?: return 1; case nil: return 0 }
    }
    private static func height(_ v:VideoPlace?) -> Int { height(v?.pane) }
    /// How broad a board's metal frame is now, in source points.
    var boardEdge: ((VideoPlace)->CGFloat)?
    /// What of a board one can write on: all inside its metal frame, in shares of the board.
    private func surface(_ v:VideoPlace) -> CGRect {
        let e = boardEdge?(v) ?? 0, w = v.box.width/max(1e-6,v.crop.width), h = v.box.height/max(1e-6,v.crop.height)
        return CGRect(x:0,y:0,width:1,height:1).insetBy(dx:min(0.2,e/max(1,w)),dy:min(0.2,e/max(1,h)))
    }
    /// Where writing is cut off: at the picture's edges, on a board inside its frame.
    private func limit(_ v:VideoPlace) -> CGRect {
        guard v.pane.isBoard, v.crop == CGRect(x:0,y:0,width:1,height:1) else { return v.box }
        let e = boardEdge?(v) ?? 0
        return v.box.insetBy(dx:min(v.box.width*0.2,e),dy:min(v.box.height*0.2,e))
    }
    /// How much thinner lines are drawn there: where a whole board or page is shown as a small picture of itself, and in a
    /// small frame. Writing grows and shrinks with the frame, not with the picture it is on.
    private func thin(_ v:VideoPlace) -> CGFloat { max(0.02,(app?.inkScale(v) ?? 1)*(app?.inkShare ?? 1)) }
    /// Something about how writing looks has changed: all of it is drawn again.
    func recolor() { for i in strokes.indices { strokes[i].revision += 1 }; redraw() }
    /// How much of a picture shows while it comes or goes, and how solid it is; and how light a page is at a point.
    var shade: ((VideoPlace.Pane)->(shade:CGFloat,solid:CGFloat))?, pageLight: ((VideoPlace,CGPoint)->CGFloat?)?
    func redraw() { guard !strokes.isEmpty else { return }; changed = true; show(CACurrentMediaTime()) }
    /// The places that hold writing, the most recently written first.
    var places: [Place] {
        var out = [Place]()
        for s in strokes.sorted(by:{ $0.id > $1.id }) where s.erasing == nil && !out.contains(place(s)) { out.append(place(s)) }
        return out
    }
    /// The place of the most recent writing that is not on the camera.
    var lastWindowPlace: Place? { places.first { if case .board = $0 { return false }; return $0 != .video } }
    /// Which of the four boards have something on them.
    var boardsWritten: Set<Int> { Set(strokes.compactMap { s in if s.erasing == nil, case .slate(let n)? = s.video?.pane { return n }; return nil }) }
    /// What the line that is being written is on.
    var livePane: VideoPlace.Pane? { live.flatMap { strokes[$0].video?.pane } }
    private var erased = [Stroke]()
    private var erasedAt = -1e9
    var canUndoErase: Bool { (!erased.isEmpty && CACurrentMediaTime()-erasedAt < Self.undoTime) || strokes.contains { $0.erasing != nil } }
    /// Fades out the writing in the places given (all when nil), in just under a second.
    func erase(_ only:Set<Place>? = nil,at now:Double = CACurrentMediaTime()) {
        erased = []
        if drawing { end(at:now) }
        for i in strokes.indices where strokes[i].erasing == nil && (only?.contains(place(strokes[i])) ?? true) {
            strokes[i].erasing = now
            if strokes[i].released == nil { strokes[i].released = now }
        }
        changed = true; lastShift = now
    }
    /// The board's eraser goes from `a` to `b`: what it touches there is gone, and what is left of a line stays.
    func wipe(_ a:CGPoint,_ b:CGPoint,_ reach:CGFloat,_ board:Int = 0) {
        let way = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y)).insetBy(dx:-reach,dy:-reach)
        var left = [Stroke](), any = false
        for s in strokes {
            guard s.image == nil, s.video?.pane == .slate(board), s.released != nil, s.erasing == nil, !s.hidden, s.warp == nil, let v = s.video, box(s).intersects(way) else { left.append(s); continue }
            let line = s.shape == nil || s.trace.count < 2 ? s.points : s.trace, even = s.shape == nil && s.widths.count == line.count, timed = s.shape == nil && s.times.count == line.count
            // Close points, so that it is cut where the eraser goes.
            var p = [CGPoint](), w = [CGFloat](), t = [Double]()
            for i in line.indices {
                if i > 0 {
                    let q = line[i-1], n = Int(hypot(line[i].x-q.x,line[i].y-q.y)/4)
                    if n > 1 { for k in 1..<n { let u = CGFloat(k)/CGFloat(n)
                        p.append(CGPoint(x:q.x+(line[i].x-q.x)*u,y:q.y+(line[i].y-q.y)*u))
                        w.append(even ? s.widths[i-1]+(s.widths[i]-s.widths[i-1])*u : s.width); t.append(timed ? s.times[i-1]+(s.times[i]-s.times[i-1])*Double(u) : s.times.last ?? 0)
                    } }
                }
                p.append(line[i]); w.append(even ? s.widths[i] : s.width); t.append(timed ? s.times[i] : s.times.last ?? 0)
            }
            let gone = p.map { InkShape.distance($0,a,b) <= reach }
            guard gone.contains(true) else { left.append(s); continue }
            any = true
            var start = 0
            for i in 0...p.count where i == p.count || gone[i] {
                if i-start >= 2 {
                    let r = start..<i, path = Ink.path(Array(p[r]))
                    var part = Stroke(id:nextID,width:s.width,under:nil,kind:s.kind,points:Array(p[r]),times:Array(t[r]),path:path)
                    nextID += 1
                    part.color = s.color; part.background = s.background; part.video = v; part.clip = s.clip; part.released = s.released
                    part.object = s.object; part.shrunk = s.shrunk; part.away = s.away; part.span = s.span; part.trace = part.points
                    if s.kind == .pen(.fountain) || even { part.widths = Array(w[r]) }
                    part.uv = part.points.map(v.picture); part.uvTrace = part.uv
                    let k = thin(v); part.unitWidth = part.width/k; part.unitWidths = part.widths.map { $0/k }
                    left.append(part)
                }
                start = i+1
            }
        }
        guard any else { return }
        strokes = left; erased = []; changed = true; lastShift = CACurrentMediaTime()
        show(CACurrentMediaTime())
    }
    /// Brings back what the last erase took away.
    func undoErase() {
        guard canUndoErase else { return }
        let now = CACurrentMediaTime()
        // Still fading: they simply come back.
        for i in strokes.indices where strokes[i].erasing != nil {
            strokes[i].erasing = nil
            if strokes[i].kind == .laser { strokes[i].released = now; strokes[i].gone = nil }
        }
        for var s in erased {
            // Laser strokes come back fresh; pen writing never fades anyway.
            if s.kind == .laser { s.released = now; s.gone = nil }
            strokes.append(s)
        }
        strokes.sort { $0.id < $1.id }
        erased = []; changed = true; lastShift = now
        show(now)
    }
    private(set) var erasedByScribble = 0
    private var input: NSPanel?, canvas: NSPanel?
    private var eraseUntil = 0.0
    private var layers = [Int:(group:CALayer,revision:Int,ink:InkLayer)]()
    var drawing: Bool { liveID != nil }
    var busy: Bool { on || !strokes.isEmpty }
    /// The live camera picture in source points, from the app.
    var videoPlace: (() -> VideoPlace?)?
    /// The same for the chalkboard and the pages of a PDF, and which of these is at a point.
    var panePlace: ((VideoPlace.Pane) -> VideoPlace?)?, paneAt: ((CGPoint) -> VideoPlace?)?
    private func current(_ p:VideoPlace.Pane) -> VideoPlace? { p == .camera ? videoPlace?() : panePlace?(p) }
    /// The picture a point is on: the camera's, else the board, else a PDF page; nil on an ordinary window.
    func picture(at p:CGPoint) -> VideoPlace? {
        if let v = videoPlace?(), v.box.contains(p) { return v }
        return paneAt?(p)
    }
    /// Where the pictures that carry writing are now, and the two that cover other writing.
    private func pictures() -> [VideoPlace.Pane:VideoPlace] {
        var out = [VideoPlace.Pane:VideoPlace]()
        for p in Set(strokes.compactMap { $0.video?.pane }+[.camera,.board]) { out[p] = current(p) }
        return out
    }
    /// The curtain's edge in source points: what is being written under it does not show to the audience.
    var curtain: CGFloat?
    /// Called when a stroke begins.
    var onWrite: (() -> Void)?
    private var lastRelate = -1e9
    var inputWindow: NSPanel? { input }
    /// How light the captured screen is inside a rectangle (0 black to 1 white), from the app.
    var sampleBackground: ((CGRect) -> CGFloat?)?
    /// The same along a stroke's own points.
    var sampleAlong: (([CGPoint]) -> CGFloat?)?
    private var last = [VideoPlace.Pane:VideoPlace]()
    /// Where the PDF lies, whichever page it shows.
    var pageBox: (()->VideoPlace?)?
    /// The pages that lie in front of a page and cover some of it.
    /// While boards pass each other: those in front of one.
    var boardsOver: ((Int)->[VideoPlace])?
    var pagesOver: ((Int)->[Int])?, pageRank: ((Int)->CGFloat)?
    /// When the camera picture last changed its place. Its writing is carried along as one image until it has
    /// been still for a moment, and only then drawn sharply again, a few strokes at a time.
    private var videoMovedAt = -1e9
    static let settle = 0.25
    private var lastSample = 0.0
    /// The synthetic checks draw on a test picture: real windows on the Mac have nothing to do with it.
    private var tracksWindows: Bool { app.map { !$0.synthetic } ?? false }
    /// Windows in front of `under`'s window (or all, on the desktop) that contain p.
    private func frontAt(_ p:CGPoint,under:Under?) -> [UInt32] {
        windowsInFront(of:under?.id,rows:Director.windowRows()).filter { $0.box.contains(p) }.map(\.id)
    }
    /// Other apps' windows in front of a window, front first, in source points.
    private func windowsInFront(of id:UInt32?,rows:[[String:Any]]) -> [(id:UInt32,box:CGRect)] {
        guard let s = app?.source else { return [] }
        var out = [(id:UInt32,box:CGRect)]()
        for r in rows {
            guard let n = r[kCGWindowNumber as String] as? Int else { continue }
            if let id, UInt32(n) == id { break }
            guard let pid = r[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let layer = r[kCGWindowLayer as String] as? Int, (0...25).contains(layer),
                  (r[kCGWindowAlpha as String] as? Double ?? 1) >= 0.5,
                  let b = r[kCGWindowBounds as String] as? NSDictionary,
                  let box = CGRect(dictionaryRepresentation:b as CFDictionary), box.width >= 4, box.height >= 4 else { continue }
            out.append((UInt32(n),pixelCrop(box.offsetBy(dx:-s.quartzFrame.minX,dy:-s.quartzFrame.minY),source:s.quartzFrame.size,pixels:s.frame.size)))
        }
        return out
    }
    /// Keeps each stroke in its window's place among the windows: hidden where a window in front covers it,
    /// and behind the camera unless it was written on it; strokes on the camera stay on the same spot of its picture.
    /// Its ink follows the lightness of what is behind it. Windows are looked at a few times a second, never
    /// while a stroke is being drawn; the background twice a second at most and also not while drawing.
    private func relate(_ now:Double,cameraOnly:Bool = false) {
        let places = pictures()
        if places != last { videoMovedAt = now; changed = true }
        let settled = now-videoMovedAt >= Self.settle || now < videoMovedAt
        let look = !cameraOnly && !drawing && (now-lastRelate >= 0.15 || now < lastRelate)
        let sample = !cameraOnly && !drawing && (now-lastSample >= 1 || now < lastSample)
        if look { lastRelate = now }
        if sample { lastSample = now }
        let rows = look && tracksWindows ? Director.windowRows() : []
        var fronts = [UInt32?:[(id:UInt32,box:CGRect)]](), landed = 0
        for i in strokes.indices {
            if let was = strokes[i].video {
                guard let v = places[was.pane], v.box.width > 0, v.crop.width > 0, was.box.width > 0, was.crop.width > 0 else {
                    if !strokes[i].hidden { strokes[i].hidden = true; changed = true }
                    continue
                }
                if strokes[i].hidden { strokes[i].hidden = false; changed = true }
                // Only on the picture: what is cropped away is not shown.
                let cut = limit(v)
                if strokes[i].clip != cut { strokes[i].clip = cut; changed = true }
                if strokes[i].released == nil {}
                else if v.same(was) {
                    if strokes[i].warp != nil { strokes[i].warp = nil; changed = true }
                } else if settled, !v.moving, landed < (patient ? 5000 : 1500), !shrinking.contains(where:{ $0.ids.contains(strokes[i].id) }) {
                    landed += 100+strokes[i].points.count
                    land(i,v); lastShift = now
                } else {
                    // The finished drawing goes along with the picture as it is.
                    let w = v.carry(from:was)
                    if w != strokes[i].warp { strokes[i].warp = w; changed = true }
                    lastShift = now
                }
            }
            if look, strokes[i].video == nil {
                let key = strokes[i].under?.id
                let front = fronts[key] ?? windowsInFront(of:key,rows:rows)
                fronts[key] = front
                // The camera covers this writing too; that is done by drawing order, so nothing is drawn again when it moves.
                let cover = front.filter { !strokes[i].above.contains($0.id) }.map(\.box)
                if cover != strokes[i].covered { strokes[i].covered = cover; strokes[i].revision += 1; changed = true }
            }
            // The camera picture changes all the time: writing on it keeps one ink.
            if sample, strokes[i].image == nil, Self.height(strokes[i].video) < 2, !strokes[i].hidden, strokes[i].warp == nil, !strokes[i].points.isEmpty,
               let light = pageLightness(strokes[i]) ?? (strokes[i].video != nil ? nil : lightness(strokes[i]) ?? sampleBackground?(box(strokes[i]).insetBy(dx:-6,dy:-6))), abs(light-strokes[i].background) > 0.06 {
                strokes[i].background = light; strokes[i].revision += 1; changed = true
            }
        }
        last = places
    }
    /// Draws a camera stroke anew where its picture is now.
    private func land(_ i:Int,_ v:VideoPlace) {
        guard let was = strokes[i].video else { return }
        if strokes[i].uv.count != strokes[i].points.count { pin(i,was) }
        strokes[i].points = strokes[i].uv.map(v.screen)
        strokes[i].trace = strokes[i].uvTrace.map(v.screen)
        strokes[i].path = strokes[i].image != nil ? Self.sheet(strokes[i].points) : strokes[i].shape == nil ? Ink.path(strokes[i].points) : Self.outline(strokes[i].trace,shape:strokes[i].shape)
        strokes[i].base = nil; strokes[i].warp = nil
        // Whatever size the picture has, a line stays as wide as chalk or a pen is.
        let k = thin(v)
        strokes[i].width = strokes[i].unitWidth*k
        strokes[i].widths = strokes[i].unitWidths.map { $0*k }
        strokes[i].video = v; strokes[i].video?.moving = false
        strokes[i].revision += 1; changed = true
    }
    /// The frame or the camera has just moved in this same pass: its writing goes with it at once, not one picture later.
    func follow(_ now:Double) {
        guard !strokes.isEmpty, pictures() != last else { return }
        relate(now,cameraOnly:true)
        if changed { show(now) }
    }
    /// The background is worth a look right away (a new picture of the screen has arrived).
    func lookAgain() { lastSample = -1e9 }
    /// How light a page of the PDF is under a stroke on it.
    private func pageLightness(_ s:Stroke) -> CGFloat? {
        guard let v = s.video, case .page = v.pane, let pageLight else { return nil }
        let step = max(1,s.points.count/16), seen = stride(from:0,to:s.points.count,by:step).compactMap { pageLight(v,s.points[$0]) }
        return seen.isEmpty ? nil : seen.reduce(0,+)/CGFloat(seen.count)
    }
    /// How light the screen is right under a stroke: up to 24 of its points.
    private func lightness(_ s:Stroke) -> CGFloat? {
        guard let sampleAlong, !s.points.isEmpty else { return nil }
        let step = max(1,s.points.count/24)
        return sampleAlong(stride(from:0,to:s.points.count,by:step).map { CGPoint(x:s.points[$0].x+s.offset.x,y:s.points[$0].y+s.offset.y) })
    }
    var count: Int { strokes.filter { $0.erasing == nil }.count }
    var lastShape: InkShape? { strokes.last?.shape }
    /// The boxes of what is written on windows and pages, in source points.
    func written() -> [CGRect] {
        strokes.filter { $0.erasing == nil && !$0.hidden && Self.height($0.video) < 2 }.map(box)
    }
    /// The points of a disappearing line and how much of each shows. A figure goes evenly along its outline.
    private func vanishing(_ s:Stroke,_ u:Double) -> (points:[CGPoint],shows:[CGFloat]) {
        if s.shape == nil, let a = s.span?.0 ?? s.times.first, let b = s.span?.1 ?? s.times.last, b > a, s.times.count == s.points.count {
            return (s.points,Ink.vanish(u,at:s.times.map { ($0-a)/(b-a) }))
        }
        let p = InkShape.resample(s.trace.count > 1 ? s.trace : s.points.count > 1 ? s.points : [s.points[0],CGPoint(x:s.points[0].x+0.01,y:s.points[0].y)],72)
        return (p,Ink.vanish(u,at:p.indices.map { Double($0)/Double(max(1,p.count-1)) }))
    }
    var marks: [InkMark] { marks(strokes.filter { !$0.hidden && $0.alpha > 0 }) }
    private func marks(_ some:[Stroke]) -> [InkMark] {
        // `s.bounds` is kept with the path: with much writing on the screen, working it out again each time slowed the pen.
        some.map { s in
            let drawn = visible(s), leaving = s.gone.map { vanishing(s,$0) }
            let edge = Ink.reach(s.kind,s.width)
            return InkMark(id:s.id,revision:s.revision,path:s.path,box:s.bounds.insetBy(dx:-edge,dy:-edge),
                           width:s.width,offset:s.offset,alpha:s.alpha*Ink.opacity(s.kind,s.color),kind:s.kind,
                           points:leaving?.points ?? (s.shape != nil ? s.trace : drawn.points),
                           widths:drawn.widths,
                           shaped:s.shape != nil,color:s.color,background:s.background,
                           hidden:s.covered.map { $0.offsetBy(dx:-s.offset.x,dy:-s.offset.y) },glass:s.video?.pane == .camera,shows:leaving?.shows ?? [],
                           front:s.video?.pane == .camera || s.released == nil && s.video == nil,board:s.video?.pane.isBoard == true,page:s.video.flatMap { v in switch v.pane { case .page(_,let n), .slate(let n): return n; case .camera: return nil } },warp:s.warp,clip:clip(s),live:s.released == nil,image:s.image)
        }
    }
    /// What is being written elsewhere than on the camera or the board shows over everything, but not under the curtain.
    private func clip(_ s:Stroke) -> CGRect? {
        guard s.released == nil, s.video == nil, let curtain else { return s.clip }
        let free = CGRect(x:-1e5,y:-1e5,width:2e5,height:1e5+curtain)
        return s.clip.map { $0.intersection(free) } ?? free
    }
    /// The visible box of a window in source points, or nil while it is closed, minimized or on another desktop.
    lazy var locate: (UInt32)->CGRect? = { [weak self] id in
        guard let s = self?.app?.source,
              let row = (CGWindowListCopyWindowInfo([.optionIncludingWindow],id) as? [[String:Any]])?.first,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              let b = row[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation:b as CFDictionary) else { return nil }
        return pixelCrop(box.offsetBy(dx:-s.quartzFrame.minX,dy:-s.quartzFrame.minY),source:s.quartzFrame.size,pixels:s.frame.size)
    }

    // MARK: strokes
    func under(_ p:CGPoint) -> Under? {
        guard let s = app?.source, let id = Director.pointerWindow(s,point:p,rows:Director.windowRows()), let box = locate(id) else { return nil }
        return Under(id:id,box:box)
    }
    func begin(_ p:CGPoint,at now:Double,under:Under?) {
        guard let s = app?.source else { return }
        if lasso { beginLasso(p); return }
        let kind = mode ?? .laser
        // Through the glass a line looks as wide as anywhere else, so it is thinner in truth.
        let home = picture(at:p) ?? (kind.isPen ? app?.boardBeside(p) : nil)
        // As wide everywhere in the frame, whatever window lies there and however large it is, and in a small frame as much
        // thinner as the frame is smaller: against the frame, and in the recording, it is always the same.
        let width = Ink.width(windowHeight:s.frame.height,kind:kind,color:color(kind))*(app?.inkShare ?? 1)/(through?.power ?? 1)*(kind.isPen ? app?.inkScale(home) ?? 1 : 1)
        if kind.isPen { group.append(nextID) }
        onWrite?()
        filter = OneEuro(); tip = nil
        let p = smoothing == 0 ? p : filter.step(p,at:now,level:smoothing)
        var stroke = Stroke(id:nextID,width:width,under:under,kind:kind,points:[p],times:[now],path:Ink.path([p]))
        stroke.color = color(kind)
        // Written on the live camera: it moves with the picture and shows over it.
        if let v = home {
            stroke = Stroke(id:nextID,width:width,under:nil,kind:kind,points:[p],times:[now],path:Ink.path([p])); stroke.color = color(kind); stroke.video = v; stroke.clip = limit(v)
        }
        if stroke.video == nil, tracksWindows { stroke.above = Set(frontAt(p,under:under)) }
        stroke.background = stroke.video.flatMap { light($0,at:p) } ?? sampleBackground?(CGRect(x:p.x-20,y:p.y-20,width:40,height:40)) ?? 0.5
        stroke.widths = [width]
        strokes.append(stroke)
        liveID = nextID; nextID += 1; changed = true
        // The nib is still a moment behind: only the first point until it gets there.
        if app?.penLink != nil { tip = (p,now-1) }
        erased = []
        snapped = nil; snapTried = 0; pressed = false
        lastActive = CACurrentMediaTime()
    }
    /// The pen rests at the end of a stroke with the button still down: the figure appears now, not only on release.
    /// The longer it rests, the more readily, and the simpler and straighter. Moving on goes back to the drawn line.
    private(set) var snapped: CGPoint?
    private var snapTried = 0.0
    static let snapRelease: CGFloat = 12
    /// The button is held down without moving: after a good half second the tool changes to its other colour. Going on from there
    /// draws in it; letting go leaves nothing behind.
    private var pressed = false
    static var pressTime = 0.65
    static let pressReach: CGFloat = 4
    private func still(_ s:Stroke) -> Bool { guard let a = s.points.first else { return false }; return s.points.allSatisfy { hypot($0.x-a.x,$0.y-a.y) <= Self.pressReach } }
    private func press(_ now:Double) -> Bool {
        guard let i = live, let t = strokes[i].times.first, tapped != nil, still(strokes[i]) else { return false }
        if !pressed, now-t >= Self.pressTime {
            pressed = true
            tapped?()
            strokes[i].color = color(strokes[i].kind); strokes[i].revision += 1; changed = true
        }
        return true
    }
    private func snapHeld(_ now:Double) {
        if press(now) { return }
        guard let i = live, strokes[i].points.count >= 3 else { return }
        let points = strokes[i].points, times = strokes[i].times
        let hold = Ink.holdDuration(points,times,at:now)
        guard hold >= InkShape.holdSnap else { snapTried = 0; return }
        let was = snapTried
        // A segment has been there for a moment and the pen still rests on its end: it becomes an arrow.
        if snapped != nil, case let .line(a,b)? = strokes[i].shape, hold-snappedHold >= InkShape.holdArrow { reshape(i,.arrow(a,b)); return }
        // Looked for four times a second until there is a figure; then once more at each stage.
        let stage = was < InkShape.holdLikely && hold >= InkShape.holdLikely || was < InkShape.holdObvious && hold >= InkShape.holdObvious
        guard stage || snapped == nil && (was == 0 || hold-was >= 0.25) else { return }
        snapTried = hold
        guard InkShape.scribble(points) == nil else { return }
        let (slowStart,slowEnd) = Ink.slowEnds(points,times)
        guard let shape = InkShape.recognize(points,slowStart:slowStart,slowEnd:slowEnd,hold:hold,braking:Ink.braking(points,times)) else { return }
        // The arrow keeps its head when the segment is looked at again.
        var new = shape
        if case .arrow? = strokes[i].shape, case let .line(a,b) = shape { new = .arrow(a,b) }
        guard new != strokes[i].shape else { return }
        reshape(i,new)
        if snapped == nil { snapped = points.last; snappedHold = hold }
    }
    private func reshape(_ i:Int,_ shape:InkShape) {
        strokes[i].shape = shape
        strokes[i].path = Ink.path(shape)
        strokes[i].trace = Ink.trace(shape,strokes[i].points)
        strokes[i].revision += 1; changed = true
    }
    /// How long the pen had rested when the figure came.
    private var snappedHold = 0.0
    /// The camera picture changes all the time, so writing on it keeps one ink; the board is dark; a page is known.
    func light(_ v:VideoPlace,at p:CGPoint) -> CGFloat? { v.pane == .camera ? 0.5 : v.pane.isBoard ? Chalkboard.light : pageLight?(v,p) }
    func extend(_ p:CGPoint,at now:Double) {
        if lasso { extendLasso(p); return }
        guard let i = live else { return }
        rawLast = p
        let p = smoothing == 0 ? p : filter.step(p,at:now,level:smoothing)
        if let last = strokes[i].points.last, hypot(p.x-last.x,p.y-last.y) < 0.35 { return }
        strokes[i].points.append(p); strokes[i].times.append(now)
        if strokes[i].kind == .pen(.fountain) { strokes[i].widths = Ink.nib(strokes[i].points,strokes[i].times,width:strokes[i].width) }
        lastActive = CACurrentMediaTime()
        if let s = snapped {
            guard hypot(p.x-s.x,p.y-s.y) > Self.snapRelease else { return }
            // The stroke goes on after all.
            snapped = nil; snapTried = 0
            strokes[i].shape = nil; strokes[i].trace = []; changed = true
        }
        // With the display link the next picture draws it, up to the nib.
        if tip != nil { return }
        strokes[i].path = Ink.path(visible(strokes[i]).points)
        strokes[i].revision += 1; changed = true
    }
    func end(at now:Double) {
        if lasso { endLasso(); return }
        guard let i = live else { return }
        tip = nil
        lastActive = CACurrentMediaTime()
        if strokes[i].kind.isPen { lastPenEnd = now }
        // The smoothed line lags a touch: finish exactly at the pointer.
        if let r = rawLast, let l = strokes[i].points.last, hypot(r.x-l.x,r.y-l.y) > 0.3, let t = strokes[i].times.last {
            strokes[i].points.append(r); strokes[i].times.append(t)
            if !strokes[i].widths.isEmpty { strokes[i].widths.append(strokes[i].widths.last!) }
        }
        rawLast = nil
        if pressed, still(strokes[i]) {
            group.removeAll { $0 == strokes[i].id }
            strokes.remove(at:i); liveID = nil; snapped = nil; snapTried = 0; pressed = false; changed = true
            return
        }
        if tapped != nil, now-(strokes[i].times.first ?? now) < Self.tapTime, isTap(i) {
            group.removeAll { $0 == strokes[i].id }
            strokes.remove(at:i); liveID = nil; snapped = nil; snapTried = 0; changed = true
            tapped?()
            return
        }
        // What a held pen already shows is what stays.
        let held = snapped != nil ? strokes[i].shape : nil
        snapped = nil; snapTried = 0
        // A quick back-and-forth scribble erases what it covers, and itself.
        if strokes[i].kind == .pen(.fountain) { strokes[i].widths = Ink.nib(strokes[i].points,strokes[i].times,width:strokes[i].width) }
        if held == nil, let box = InkShape.scribble(strokes[i].points) {
            let id = strokes[i].id, reach = strokes[i].width*2
            let hit = strokes.filter { s in
                s.id != id && s.image == nil && !s.hidden && s.alpha > 0 &&
                InkShape.resample(s.trace.count > 1 ? s.trace : s.points,100).contains { box.contains(CGPoint(x:$0.x+s.offset.x,y:$0.y+s.offset.y),slack:reach) }
            }.map(\.id)
            if !hit.isEmpty {
                strokes.removeAll { hit.contains($0.id) || $0.id == id }
                erasedByScribble += hit.count
                liveID = nil; changed = true
                return
            }
        }
        let (slowStart,slowEnd) = Ink.slowEnds(strokes[i].points,strokes[i].times)
        let shape = held ?? InkShape.recognize(strokes[i].points,slowStart:slowStart,slowEnd:slowEnd,hold:Ink.holdDuration(strokes[i].points,strokes[i].times,at:now),braking:Ink.braking(strokes[i].points,strokes[i].times))
        strokes[i].shape = shape
        strokes[i].path = shape.map(Ink.path) ?? Ink.path(strokes[i].points)
        strokes[i].trace = Ink.trace(shape,strokes[i].points)
        strokes[i].released = now
        strokes[i].revision += 1; changed = true
        liveID = nil
        if let v = strokes[i].video { pin(i,v) }
        if strokes[i].kind.isPen, let v = strokes[i].video { app?.penForBoard = v.pane.isBoard }
        let id = strokes[i].id, fresh = nextID
        // What was begun on a board never shows beside it; anything else belongs to whatever it crosses.
        if strokes[i].video?.pane.isBoard == true { keepOnBoard(i) } else { splitByPlace(i) }
        for s in strokes where s.id == id || s.id >= fresh { join(s.id) }
        if shape == nil { mend(id,at:now); for s in strokes where s.id >= fresh && s.video?.pane.isBoard == true { mend(s.id,at:now) } }
    }
    /// Handwriting is made a little clearer right after the pen is lifted: the line glides from what was drawn to what is
    /// easier to read.
    var tidies = true
    private(set) var tidy = Tidy()
    private var mending = [(id:Int,from:[CGPoint],to:[CGPoint],start:Double)]()
    static let mendTime = 0.16
    private func mend(_ id:Int,at now:Double) {
        guard tidies, let i = strokes.firstIndex(where:{ $0.id == id }), strokes[i].kind.isPen, strokes[i].warp == nil, strokes[i].points.count >= 5 else { return }
        let from = strokes[i].points, to = tidy.mend(from)
        guard to.count == from.count, zip(from,to).contains(where:{ hypot($0.x-$1.x,$0.y-$1.y) > 0.15 }) else { return }
        mending.append((id,from,to,now))
        if app?.synthetic == true && app?.slowInTests != true { stepMend(now+1) }
    }
    private func stepMend(_ now:Double) {
        guard !mending.isEmpty else { return }
        for m in mending {
            guard let i = strokes.firstIndex(where:{ $0.id == m.id }), strokes[i].points.count == m.to.count, strokes[i].base == nil, strokes[i].warp == nil, strokes[i].erasing == nil else { continue }
            let u = CGFloat(min(1,max(0,(now-m.start)/Self.mendTime))), e = u*u*(3-2*u)
            strokes[i].points = u >= 1 ? m.to : zip(m.from,m.to).map { CGPoint(x:$0.x+($1.x-$0.x)*e,y:$0.y+($1.y-$0.y)*e) }
            strokes[i].trace = strokes[i].points; strokes[i].path = Ink.path(strokes[i].points)
            if let v = strokes[i].video { pin(i,v) }
            strokes[i].revision += 1; changed = true
        }
        mending.removeAll { now-$0.start >= Self.mendTime || !strokes.map(\.id).contains($0.id) }
    }
    /// A quick tap away from any writing changes to the tool's other colour. Beside writing it is a dot: an i, a decimal
    /// point, a product.
    var tapped: (()->Void)?
    static let tapTime = 0.25, tapReach: CGFloat = 3, dotRoom: CGFloat = 40
    private func isTap(_ i:Int) -> Bool {
        let s = strokes[i]
        guard let a = s.points.first, let t0 = s.times.first, let t1 = s.released ?? s.times.last, t1-t0 < Self.tapTime,
              s.points.allSatisfy({ hypot($0.x-a.x,$0.y-a.y) <= Self.tapReach }) else { return false }
        let room = CGRect(x:a.x-Self.dotRoom,y:a.y-Self.dotRoom,width:2*Self.dotRoom,height:2*Self.dotRoom)
        return !strokes.contains { $0.id != s.id && $0.erasing == nil && !$0.hidden && $0.alpha > 0 && box($0).insetBy(dx:-1,dy:-1).intersects(room) }
    }
    // MARK: objects
    private func box(_ s:Stroke) -> CGRect {
        let b = s.bounds.offsetBy(dx:s.offset.x,dy:s.offset.y)
        guard let h = s.warp else { return b }
        // Being carried along with the camera: where it shows now.
        let q = [CGPoint(x:b.minX,y:b.minY),CGPoint(x:b.maxX,y:b.minY),CGPoint(x:b.minX,y:b.maxY),CGPoint(x:b.maxX,y:b.maxY)].map { p -> CGPoint in
            let a = VideoPlace.apply(h,p); return CGPoint(x:a.x/a.w,y:a.y/a.w)
        }
        let xs = q.map(\.x), ys = q.map(\.y)
        return CGRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!)
    }
    private func samples(_ s:Stroke) -> [CGPoint] {
        InkShape.resample(s.trace.count > 1 ? s.trace : s.points,24).map { CGPoint(x:$0.x+s.offset.x,y:$0.y+s.offset.y) }
    }
    /// Puts a finished pen stroke into the object it most likely belongs to, or into a new one. A stroke that
    /// belongs to two objects makes them one.
    private func join(_ id:Int) {
        guard let i = strokes.firstIndex(where:{ $0.id == id }), strokes[i].kind.isPen, let started = strokes[i].times.first else { return }
        strokes[i].object = id
        let s = strokes[i], mine = box(s), home = place(s)
        let others = strokes.filter { $0.id != id && $0.image == nil && $0.kind.isPen && $0.object != 0 && $0.released != nil && $0.erasing == nil && !$0.hidden && place($0) == home }
        guard !others.isEmpty else { return }
        var grown = [Int:Double](), joined = Set<Int>(), points: [CGPoint]?
        for o in others { grown[o.object] = max(grown[o.object] ?? -1e9,o.released ?? -1e9) }
        for o in others.reversed() where !joined.contains(o.object) {
            let b = box(o)
            guard b.insetBy(dx:-InkObjects.reach,dy:-InkObjects.reach).intersects(mine) else { continue }
            let p = points ?? samples(s); points = p
            let small = min(hypot(b.width,b.height),hypot(mine.width,mine.height))
            if InkObjects.probability(gap:InkObjects.gap(p,samples(o)),small:small,wait:started-(o.released ?? started),
                                      quiet:started-(grown[o.object] ?? started)) >= 0.5 { joined.insert(o.object) }
        }
        guard let first = joined.min() else { return }
        for k in strokes.indices where strokes[k].id == id || joined.contains(strokes[k].object) { strokes[k].object = first }
    }
    /// How many objects the pen writing makes, and which one a point is on.
    var objects: Set<Int> { Set(strokes.filter { $0.kind.isPen && $0.erasing == nil }.map(\.object)) }
    func object(near p:CGPoint) -> Int? { stroke(near:p).flatMap { id in strokes.first { $0.id == id && $0.kind.isPen }?.object } }
    private func members(_ object:Int) -> [Int] { strokes.indices.filter { strokes[$0].kind.isPen && strokes[$0].object == object && strokes[$0].erasing == nil } }
    func objectSize(_ object:Int) -> Int { members(object).count }
    func objectBox(_ object:Int) -> CGRect? {
        let b = members(object).filter { !strokes[$0].hidden }.map { box(strokes[$0]) }
        return b.dropFirst().reduce(b.first) { $0?.union($1) }
    }
    func eraseObject(_ object:Int,at now:Double = CACurrentMediaTime()) {
        erased = []
        for i in members(object) { strokes[i].erasing = now }
        changed = true; lastShift = now
    }
    /// Moves an object by this much, in source points (y down).
    func moveObject(_ object:Int,by d:CGPoint) {
        for i in members(object) {
            if strokes[i].warp != nil, let v = strokes[i].video.flatMap({ current($0.pane) }) { land(i,v) }
            if let v = strokes[i].video {
                var t = CGAffineTransform(translationX:d.x,y:d.y)
                strokes[i].points = strokes[i].points.map { $0.applying(t) }
                strokes[i].trace = strokes[i].trace.map { $0.applying(t) }
                strokes[i].path = strokes[i].path.copy(using:&t) ?? strokes[i].path
                strokes[i].base = nil
                pin(i,v); strokes[i].revision += 1
            } else {
                // Only its place changes; the drawing is not made again.
                strokes[i].offset.x += d.x; strokes[i].offset.y += d.y
                if let u = strokes[i].under { strokes[i].under = Under(id:u.id,box:u.box.offsetBy(dx:-d.x,dy:-d.y)) }
            }
        }
        lastPenEnd = CACurrentMediaTime(); lastActive = lastPenEnd; lastShift = lastPenEnd; changed = true
    }
    /// Making an object larger or smaller: the corner of its box farthest from the hand stays, and the point under the hand
    /// goes with it. Lines keep their width, as when writing shrinks by itself.
    private var sizing: (object:Int,anchor:CGPoint,from:CGPoint,now:CGPoint,least:CGFloat,base:[Int:(points:[CGPoint],trace:[CGPoint],path:CGPath)])?
    private(set) var sizedBy: CGFloat = 1
    func beginResize(_ object:Int,from p:CGPoint) {
        let ids = Set(members(object).map { strokes[$0].id })
        for i in members(object) { if strokes[i].warp != nil, let v = strokes[i].video.flatMap({ current($0.pane) }) { land(i,v) } }
        guard let b = objectBox(object), !ids.isEmpty else { return }
        // It has its own size from now on and does not shrink by itself any more.
        let going: [(ids:[Int],anchor:CGPoint,start:Double)] = shrinking.map { s in (ids:s.ids.filter { !ids.contains($0) },anchor:s.anchor,start:s.start) }
        shrinking = going.filter { !$0.ids.isEmpty }
        var base = [Int:(points:[CGPoint],trace:[CGPoint],path:CGPath)]()
        for i in members(object) {
            strokes[i].shrunk = true; strokes[i].base = nil
            base[strokes[i].id] = (strokes[i].points,strokes[i].trace,strokes[i].path)
        }
        let anchor = CGPoint(x:p.x < b.midX ? b.maxX : b.minX,y:p.y < b.midY ? b.maxY : b.minY)
        // The hand is never so near the corner that a small motion would do a lot.
        var from = p
        let far = hypot(p.x-anchor.x,p.y-anchor.y)
        if far < 40 { from = CGPoint(x:anchor.x+(p.x < b.midX ? -30 : 30),y:anchor.y+(p.y < b.midY ? -30 : 30)) }
        sizing = (object,anchor,from,from,min(1,12/max(1,max(b.width,b.height))),base)
        sizedBy = 1
    }
    func resizeObject(by d:CGPoint) {
        guard var s = sizing else { return }
        s.now = CGPoint(x:s.now.x+d.x,y:s.now.y+d.y); sizing = s
        let v = CGPoint(x:s.from.x-s.anchor.x,y:s.from.y-s.anchor.y), w = CGPoint(x:s.now.x-s.anchor.x,y:s.now.y-s.anchor.y)
        let f = min(8,max(s.least,(v.x*w.x+v.y*w.y)/max(1,v.x*v.x+v.y*v.y)))
        sizedBy = f
        for i in members(s.object) {
            guard let b = s.base[strokes[i].id] else { continue }
            let a = CGPoint(x:s.anchor.x-strokes[i].offset.x,y:s.anchor.y-strokes[i].offset.y)
            var t = CGAffineTransform(translationX:a.x,y:a.y).scaledBy(x:f,y:f).translatedBy(x:-a.x,y:-a.y)
            strokes[i].points = b.points.map { $0.applying(t) }
            strokes[i].trace = b.trace.map { $0.applying(t) }
            strokes[i].path = b.path.copy(using:&t) ?? b.path
            if let v = strokes[i].video { pin(i,v) }
            strokes[i].revision += 1
        }
        lastPenEnd = CACurrentMediaTime(); lastActive = lastPenEnd; lastShift = lastPenEnd; changed = true
    }
    func endResize() { sizing = nil }
    /// A copy on the same spot; the caller moves it.
    @discardableResult func copyObject(_ object:Int) -> Int? {
        let from = members(object)
        guard !from.isEmpty else { return nil }
        let new = nextID
        for i in from {
            var c = strokes[i]
            c.id = nextID; nextID += 1
            c.object = new; c.revision += 1; c.away = true
            if group.contains(strokes[i].id) { group.append(c.id) }
            strokes.append(c)
        }
        changed = true; lastShift = CACurrentMediaTime()
        return new
    }
    /// Let go after a drag: the object belongs to the window, the camera picture or the desktop it now lies on.
    func dropObject(_ object:Int) {
        guard let b = objectBox(object) else { return }
        let c = CGPoint(x:b.midX,y:b.midY), video = picture(at:c).flatMap { $0.moving ? nil : $0 }
        let onVideo = video != nil, low = video == nil
        let window = !low || !tracksWindows ? nil : under(c), above = !low || !tracksWindows ? [] : Set(frontAt(c,under:window))
        for i in members(object) {
            guard video?.pane != strokes[i].video?.pane || (!onVideo && tracksWindows && window?.id != strokes[i].under?.id) else { continue }
            let o = strokes[i].offset
            var t = CGAffineTransform(translationX:o.x,y:o.y)
            strokes[i].points = strokes[i].points.map { $0.applying(t) }
            strokes[i].trace = strokes[i].trace.map { $0.applying(t) }
            strokes[i].path = strokes[i].path.copy(using:&t) ?? strokes[i].path
            strokes[i].base = nil; strokes[i].offset = .zero; strokes[i].covered = []
            strokes[i].warp = nil; strokes[i].clip = nil
            if onVideo, let v = video { strokes[i].video = v; strokes[i].clip = limit(v); strokes[i].under = window; strokes[i].above = above; strokes[i].background = light(v,at:c) ?? strokes[i].background; pin(i,v) }
            else { strokes[i].video = nil; strokes[i].under = window; strokes[i].above = above }
            strokes[i].revision += 1
        }
        changed = true; lastRelate = -1e9
    }

    private var live: Int? { liveID.flatMap { id in strokes.firstIndex { $0.id == id } } }
    /// Records where a camera stroke sits on the picture.
    private func pin(_ i:Int,_ v:VideoPlace) {
        strokes[i].uv = strokes[i].points.map(v.picture)
        strokes[i].uvTrace = strokes[i].trace.map(v.picture)
        let k = thin(v)
        strokes[i].unitWidth = strokes[i].width/k
        strokes[i].unitWidths = strokes[i].widths.map { $0/k }
    }
    /// A figure's outline as a polyline through its trace (after a perspective change), with a circle's centre dot.
    static func outline(_ trace:[CGPoint],shape:InkShape?) -> CGPath {
        let p = CGMutablePath()
        guard let first = trace.first else { return p }
        p.move(to:first); trace.dropFirst().forEach { p.addLine(to:$0) }
        switch shape { case .line?, .arrow?: break; default: p.closeSubpath() }
        if case let .circle(c,_)? = shape, trace.count > 2 {
            // The centre of the drawn outline.
            let m = CGPoint(x:trace.map(\.x).reduce(0,+)/CGFloat(trace.count),y:trace.map(\.y).reduce(0,+)/CGFloat(trace.count))
            _ = c; p.move(to:m); p.addLine(to:m)
        }
        return p
    }
    /// Takes away what of a line lies beside its board or on the board's metal frame. What is left keeps to its places.
    private func keepOnBoard(_ i:Int) {
        guard let v = strokes[i].video else { return }
        let s = strokes[i], r = surface(v), line = s.shape == nil || s.trace.count < 2 ? s.points : s.trace
        func on(_ p:CGPoint) -> Bool { r.contains(v.picture(p)) }
        let here = line.map(on)
        guard here.contains(false) else { return }
        let even = s.shape == nil && s.widths.count == line.count, timed = s.shape == nil && s.times.count == line.count
        /// Exactly where it leaves the board.
        func edge(_ a:CGPoint,_ b:CGPoint) -> CGPoint {
            var a = a, b = b
            for _ in 0..<14 { let m = CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2); if on(m) { a = m } else { b = m } }
            return a
        }
        var parts = [Stroke](), start = 0
        for k in 0...line.count where k == line.count || here[k] != here[start] {
            defer { start = k }
            guard start < line.count, here[start] else { continue }
            var p = Array(line[start..<k]), t = (start..<k).map { timed ? s.times[$0] : s.times.last ?? 0 }, w = (start..<k).map { even ? s.widths[$0] : s.width }
            if start > 0 { p.insert(edge(p[0],line[start-1]),at:0); t.insert(t[0],at:0); w.insert(w[0],at:0) }
            if k < line.count { p.append(edge(p[p.count-1],line[k])); t.append(t[t.count-1]); w.append(w[w.count-1]) }
            var part = Stroke(id:nextID,width:s.width,under:nil,kind:s.kind,points:p,times:t,path:Ink.path(p))
            nextID += 1
            part.color = s.color; part.background = s.background; part.video = v; part.clip = limit(v); part.released = s.released
            if let a = s.times.first, let b = s.times.last { part.span = (a,b) }
            part.widths = even ? w : []; part.trace = p
            part.uv = p.map(v.picture); part.uvTrace = part.uv
            let k = thin(v); part.unitWidth = part.width/k; part.unitWidths = part.widths.map { $0/k }
            parts.append(part)
        }
        strokes.remove(at:i)
        group.removeAll { $0 == s.id }
        strokes += parts
        if s.kind.isPen { group += parts.map(\.id) }
        changed = true
    }
    /// The outline of a pasted picture.
    private static func sheet(_ p:[CGPoint]) -> CGPath {
        let path = CGMutablePath()
        if p.count >= 4 { path.addLines(between:Array(p.prefix(4))); path.closeSubpath() }
        return path
    }
    /// A picture on a board, from now on one object like a group of lines. Returns the object.
    @discardableResult func paste(_ image:CGImage,in r:CGRect,on v:VideoPlace) -> Int {
        let p = [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.minX,y:r.maxY)], now = CACurrentMediaTime()
        var s = Stroke(id:nextID,width:0,under:nil,kind:.pen(.ballpoint),points:p,times:p.map { _ in now },path:Self.sheet(p))
        nextID += 1
        s.image = image; s.trace = p+[p[0]]; s.released = now; s.object = s.id; s.shrunk = true; s.away = true
        s.video = v; s.clip = limit(v); s.background = Chalkboard.light
        strokes.append(s); pin(strokes.count-1,v)
        erased = []; lastPenEnd = now; lastActive = now; lastShift = now; changed = true
        show(now)
        return s.object
    }
    /// Takes hold of an object as if the lasso had just caught it.
    func rope(_ object:Int) {
        guard lasso, let app, let s = app.source, let b = objectBox(object) else { return }
        roped = object
        let at = app.position(s.frame)
        showTools(object,near:CGPoint(x:at.minX+b.maxX,y:at.maxY-b.minY))
    }
    /// Splits a finished freehand stroke where it crosses from one window, the camera or the desktop to another,
    /// so each part belongs to, moves with and shrinks with its own place.
    private func splitByPlace(_ i:Int) {
        guard strokes[i].shape == nil, strokes[i].points.count >= 4 else { return }
        let rows = tracksWindows ? Director.windowRows() : []
        var pictures = [Place:VideoPlace]()
        guard videoPlace?() != nil || paneAt != nil || !rows.isEmpty else { return }
        let windows = windowsInFront(of:nil,rows:rows)
        func region(_ p:CGPoint) -> Place {
            if let v = picture(at:p), !v.moving {
                let here: Place
                switch v.pane { case .camera: here = .video; case .slate(let n): here = .board(n); case .page(let d,let n): here = .page(d,n) }
                pictures[here] = v
                return here
            }
            if let w = windows.first(where:{ $0.box.contains(p) }) { return .window(w.id) }
            return .desktop
        }
        let s = strokes[i], regions = s.points.map { region(CGPoint(x:$0.x+s.offset.x,y:$0.y+s.offset.y)) }
        var runs = [(place:Place,range:Range<Int>)]()
        var start = 0
        for k in 1...regions.count where k == regions.count || regions[k] != regions[start] {
            runs.append((regions[start],start..<k)); start = k
        }
        // Tiny pieces join the part before them.
        runs = runs.reduce(into:[]) { out,r in
            if r.range.count < 3, let last = out.last { out[out.count-1] = (last.place,last.range.lowerBound..<r.range.upperBound) } else { out.append(r) }
        }
        guard runs.count > 1 else { return }
        var parts = [Stroke]()
        for r in runs {
            let lo = max(0,r.range.lowerBound-1), range = lo..<r.range.upperBound
            let under: Under? = { if case let .window(id) = r.place, let w = windows.first(where:{ $0.id == id }) { return Under(id:id,box:w.box) }; return nil }()
            let on = pictures[r.place]
            var part = Stroke(id:nextID,width:s.width,under:on != nil ? nil : under,kind:s.kind,
                              points:Array(s.points[range]),times:Array(s.times[range]),path:Ink.path(Array(s.points[range])))
            nextID += 1
            part.color = s.color; if let a = s.times.first, let b = s.times.last { part.span = (a,b) }; part.released = s.released; part.background = s.background
            part.widths = s.widths.count == s.points.count ? Array(s.widths[range]) : []
            part.trace = part.points; part.offset = on != nil ? .zero : s.offset
            if let v = on { part.video = v; part.clip = limit(v); part.background = light(v,at:part.points[part.points.count/2]) ?? s.background }
            parts.append(part)
        }
        strokes.remove(at:i)
        for var p in parts {
            if let v = p.video { p.uv = p.points.map(v.picture); p.uvTrace = p.trace.map(v.picture)
                let k = thin(v); p.unitWidth = p.width/k; p.unitWidths = p.widths.map { $0/k } }
            strokes.append(p)
            if p.kind.isPen { group.append(p.id) }
        }
        group.removeAll { $0 == s.id }
    }
    /// Each place (a window, the camera, the desktop) shrinks its own writing around its own fixed point.
    private func shrink(_ ids:[Int],at now:Double) {
        var byPlace = [Place:[Int]]()
        // What was added to an object that is already small keeps the size it was written in.
        let small = Set(strokes.filter { $0.shrunk && $0.object != 0 }.map(\.object)), ids = Set(ids)
        for s in strokes where ids.contains(s.id) && !s.hidden && !s.shrunk && !small.contains(s.object) { byPlace[place(s),default:[]].append(s.id) }
        for (_,part) in byPlace {
            let pts = strokes.filter { part.contains($0.id) }.flatMap { $0.trace.count > 1 ? $0.trace : $0.points }
            guard let minX = pts.map(\.x).min(), let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { continue }
            for i in strokes.indices where part.contains(strokes[i].id) && strokes[i].base == nil {
                strokes[i].base = (strokes[i].points,strokes[i].trace,strokes[i].path)
            }
            for i in strokes.indices where part.contains(strokes[i].id) { strokes[i].shrunk = true }
            // Toward the middle of the left edge of the rectangle around it.
            shrinking.append((part,CGPoint(x:minX,y:(minY+maxY)/2),now))
        }
    }
    private func stepShrink(_ now:Double) {
        for s in shrinking { stepShrink(s,now) }
        shrinking.removeAll { now-$0.start >= Self.shrinkTime }
    }
    private func stepShrink(_ s:(ids:[Int],anchor:CGPoint,start:Double),_ now:Double) {
        let u = min(1,max(0,(now-s.start)/Self.shrinkTime)), e = CGFloat(u*u*u*(u*(6*u-15)+10))
        let f = 1-(1-Self.shrinkTo)*e, a = s.anchor
        let t = CGAffineTransform(translationX:a.x,y:a.y).scaledBy(x:f,y:f).translatedBy(x:-a.x,y:-a.y)
        for i in strokes.indices where s.ids.contains(strokes[i].id) {
            guard let b = strokes[i].base else { continue }
            strokes[i].points = b.points.map { $0.applying(t) }
            strokes[i].trace = b.trace.map { $0.applying(t) }
            var tt = t
            strokes[i].path = b.path.copy(using:&tt) ?? b.path
            if let v = strokes[i].video { pin(i,v) }
            strokes[i].revision += 1
        }
        changed = true; lastShift = CACurrentMediaTime()
    }
    func erase(_ id:Int) {
        strokes.removeAll { $0.id == id }
        if liveID == id { liveID = nil }
        changed = true
    }
    func clear() {
        guard !strokes.isEmpty else { return }
        strokes.removeAll(); liveID = nil; changed = true
        hideTools()
        group = []; shrinking = []; mending = []
        show(CACurrentMediaTime())
    }
    /// The stroke under the mouse, but only where it can be seen: not through the camera picture or a window in front.
    func stroke(near p:CGPoint,returning:Bool = false) -> Int? {
        let top = Self.height(picture(at:p))
        return strokes.last { s in
            let level = Self.height(s.video)
            if level < top || s.video == nil && s.covered.contains(where:{ $0.contains(p) }) { return false }
            guard s.released != nil, !s.hidden, s.alpha > 0.2, !returning || s.away && s.kind.isPen else { return false }
            let q = CGPoint(x:p.x-s.offset.x,y:p.y-s.offset.y), reach = s.width/2+8
            guard s.bounds.insetBy(dx:-reach-4,dy:-reach-4).contains(q) else { return false }
            if s.image != nil { return true }
            if s.trace.count < 2 { return s.trace.contains { hypot($0.x-q.x,$0.y-q.y) <= reach } }
            return zip(s.trace,s.trace.dropFirst()).contains { InkShape.distance(q,$0,$1) <= reach }
        }?.id
    }

    // MARK: the lasso
    /// The mouse draws a loop instead of a line; what lies in it is one object from then on.
    var lasso = false
    private(set) var loop = [CGPoint]()
    /// What was caught last: its handles stay until the next loop. Taken anywhere inside its box it is moved.
    private(set) var roped: Int?
    private var carried: CGPoint?
    private let loopLayer = CAShapeLayer()
    var roping: Bool { loop.count > 1 || carried != nil }
    func dropLasso() { loop = []; roped = nil; carried = nil; hideTools(); changed = true }
    private func beginLasso(_ p:CGPoint) {
        lastActive = CACurrentMediaTime()
        if let o = roped, let b = objectBox(o), b.insetBy(dx:-8,dy:-8).contains(p) { carried = p; draggingObject = true; return }
        roped = nil; hideTools(); loop = [p]; changed = true
    }
    private func extendLasso(_ p:CGPoint) {
        lastActive = CACurrentMediaTime()
        if let c = carried, let o = roped { moveObject(o,by:CGPoint(x:p.x-c.x,y:p.y-c.y)); carried = p; changed = true; return }
        if let l = loop.last, hypot(l.x-p.x,l.y-p.y) >= 2 { loop.append(p); changed = true }
    }
    private func endLasso() {
        if carried != nil { carried = nil; draggingObject = false; if let o = roped { dropObject(o) }; changed = true; return }
        let l = loop
        loop = []; changed = true
        guard l.count > 5 else { return }
        if let o = catching(l) {
            roped = o
            if let app, let s = app.source, let b = objectBox(o) {
                let at = app.position(s.frame)
                showTools(o,near:CGPoint(x:at.minX+b.maxX,y:at.maxY-b.minY))
            }
        }
    }
    static func inside(_ p:CGPoint,_ l:[CGPoint]) -> Bool {
        var odd = false, j = l.count-1
        for i in l.indices {
            if (l[i].y > p.y) != (l[j].y > p.y), p.x < (l[j].x-l[i].x)*(p.y-l[i].y)/(l[j].y-l[i].y)+l[i].x { odd.toggle() }
            j = i
        }
        return odd
    }
    /// The writing that lies in a loop for the most part becomes one object, whatever it belonged to; what is left of its old
    /// objects stays as it was. Only what one sees, and only on the one thing where the most of it is.
    func catching(_ l:[CGPoint]) -> Int? {
        var by = [Place:[Int]]()
        for i in strokes.indices where strokes[i].kind.isPen && strokes[i].released != nil && strokes[i].erasing == nil && !strokes[i].hidden {
            let p = samples(strokes[i])
            guard !p.isEmpty, p.filter({ Self.inside($0,l) }).count*10 >= p.count*6 else { continue }
            by[place(strokes[i]),default:[]].append(i)
        }
        guard let mine = by.values.max(by:{ $0.count < $1.count }) else { return nil }
        let id = nextID; nextID += 1
        for i in mine { strokes[i].object = id; strokes[i].away = true }
        group = []; changed = true
        return id
    }

    // MARK: every tick
    func tick(_ now:Double,mouse:CGPoint) {
        if on, !drawing, now-lastActive > Ink.idleOff { set(nil) }
        if !group.isEmpty, !drawing, shrinkDelay > 0, now-lastPenEnd >= shrinkDelay { shrink(group,at:now); group = [] }
        stepMend(now); stepShrink(now)
        if !strokes.isEmpty { relate(now) }
        placeInput()
        guard !strokes.isEmpty || changed || !loop.isEmpty else { return }
        snapHeld(now)
        // Every tick, so a stroke glides with its window instead of stepping.
        do {
            var boxes = [UInt32:CGRect?]()
            for i in strokes.indices {
                guard strokes[i].video == nil, let u = strokes[i].under else { continue }
                let box = boxes[u.id] ?? locate(u.id)
                boxes[u.id] = .some(box)
                let offset = box.map { CGPoint(x:$0.minX-u.box.minX,y:$0.minY-u.box.minY) } ?? strokes[i].offset
                if (box == nil) != strokes[i].hidden || offset != strokes[i].offset {
                    if offset != strokes[i].offset { lastShift = now }
                    strokes[i].hidden = box == nil; strokes[i].offset = offset; changed = true
                }
            }
        }
        for i in strokes.indices {
            guard let t = strokes[i].released else { continue }
            var a: CGFloat = 1
            if strokes[i].kind == .laser {
                let age = max(0,now-t)
                if strokes[i].color != 0 { a = (Ink.fade(age:age)*100).rounded()/100 }
                else if age >= Ink.life(0) { a = 0 }
                else if strokes[i].erasing == nil, age > Ink.stay { strokes[i].gone = (age-Ink.stay)/(Ink.life(0)-Ink.stay); strokes[i].revision += 1; changed = true }
            }
            if let e = strokes[i].erasing { a *= CGFloat(max(0,1-(now-e)/Self.eraseFade)) }
            if a != strokes[i].alpha { strokes[i].alpha = a; changed = true }
        }
        // Erased strokes are kept for a while, so a second click on the eraser can bring them back.
        for s in strokes where s.alpha <= 0 && s.erasing != nil {
            var back = s; back.erasing = nil; back.alpha = 1
            erased.append(back); erasedAt = now
        }
        strokes.removeAll { $0.alpha <= 0 && $0.released != nil }
        hover(now,mouse)
        if changed { show(now) }
    }
    private func show(_ now:Double) {
        changed = false
        let marks = self.marks, away = self.marks(strokes.filter { $0.hidden && $0.alpha > 0 && $0.released != nil })
        drawCanvas(marks,away)
        app?.gpu.spare = away
        app?.gpu.ink = marks
        app?.dirty = true
    }

    // MARK: laser and pen on and off
    func toggle() { set(mode == .laser ? nil : .laser) }
    func togglePen() { set(mode?.isPen == true ? nil : .pen(penStyle)) }
    func set(_ value:Bool) { set(value ? .laser : nil) }
    func set(_ value:InkKind?) {
        if lasso { lasso = false; loop = []; roped = nil; changed = true }
        guard value != mode else { return }
        let was = on
        if drawing { end(at:CACurrentMediaTime()) }
        liftPen(); pen.reset(); motion.reset()
        mode = value
        if value != nil { app?.closeGlassForTool() }
        lastActive = CACurrentMediaTime()
        if value == nil { notePad() }
        guard was != on else { app?.syncLaserButton(); return }
        // Every point the mouse or pen reports, not one per screen refresh.
        NSEvent.isMouseCoalescingEnabled = !on
        app?.keys.grabEscape(on)
        app?.syncToolKeys()
        placeInput()
        app?.syncLaserButton()
    }
    private func placeInput() {
        guard on, let app, app.guide.visible, let crop = app.guide.screenCrop else {
            if input?.isVisible == true { end(at:CACurrentMediaTime()); input?.orderOut(nil) }
            return
        }
        if input == nil {
            let p = Self.overlay(crop,level:NSWindow.Level.floating.rawValue-2)
            p.title = "MangoFrame laser"
            p.ignoresMouseEvents = false
            p.backgroundColor = NSColor(white:0,alpha:0.01)
            let v = PenView(frame:CGRect(origin:.zero,size:crop.size))
            v.laser = self
            p.contentView = v
            input = p
        }
        if let p = input {
            if p.frame != crop { p.setFrame(crop,display:false) }
            if !p.isVisible { present(p,isolated:app.isolated) }
        }
    }
    static func overlay(_ frame:CGRect,level:Int) -> LecturePanel {
        let p = LecturePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.isMovable = false
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle,.fullScreenAuxiliary]
        p.level = NSWindow.Level(rawValue:level)
        return p
    }
    func point(_ event:NSEvent) -> CGPoint? {
        guard let w = event.window else { return nil }
        return point(screen:w.convertPoint(toScreen:event.locationInWindow))
    }
    func point(screen p:CGPoint) -> CGPoint? {
        guard let app, let s = app.source else { return nil }
        let q = sourcePoint(p,screen:app.position(s.frame))
        // A line begun on the magnifying glass is written on what one sees in it, to its end.
        if !drawing { through = app.throughLens(q) }
        guard let (v,k) = through else { return q }
        return CGPoint(x:v.from.minX+(q.x-v.to.minX)/k,y:v.from.minY+(q.y-v.to.minY)/k)
    }
    private var through: (view:Renderer.LensView,power:CGFloat)?
    var canvasWindow: NSPanel? { canvas }

    // MARK: this screen
    /// The box of a picture; inside it, all finished writing on it in one sheet that is moved as one image.
    private final class Sheet {
        let box = CALayer(), sheet = CALayer(), hole = CAShapeLayer()
        init() { box.masksToBounds = true; box.addSublayer(sheet); hole.fillColor = CGColor(gray:0,alpha:1) }
    }
    private var sheets = [VideoPlace.Pane:Sheet]()
    /// Finished writing elsewhere, with a hole where the camera is.
    private let behind = CALayer(), hole = CAShapeLayer()
    private let outlineLayer = CAShapeLayer()
    /// With much to draw at once, the finished lines are drawn on other threads and shown when they are ready.
    var patient = false
    private func paint(_ id:Int,_ m:InkMark,_ scale:CGFloat) {
        Renderer.painters.addOperation { [weak self] in
            let i = InkLayer.picture(m,scale)
            onMain {
                guard let i, let l = self?.layers[id], l.revision == m.revision else { return }
                CATransaction.begin(); CATransaction.setDisableActions(true); l.ink.contents = i; CATransaction.commit()
            }
        }
    }
    private func drawCanvas(_ drawn:[InkMark],_ away:[InkMark] = []) {
        guard let app, let s = app.source else { return }
        let frame = app.position(s.frame)
        if strokes.isEmpty {
            for l in layers.values { l.group.removeFromSuperlayer() }
            layers = [:]
            if canvas?.isVisible == true { canvas?.orderOut(nil) }
            return
        }
        if canvas == nil {
            let p = Self.overlay(frame,level:NSWindow.Level.floating.rawValue-1)
            p.title = "MangoFrame laser strokes"
            let v = NSView(frame:CGRect(origin:.zero,size:frame.size))
            v.wantsLayer = true
            p.contentView = v
            canvas = p
        }
        guard let p = canvas, let root = p.contentView?.layer else { return }
        if p.frame != frame { p.setFrame(frame,display:false) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let kept = Set(strokes.map(\.id))
        for id in Array(layers.keys) where !kept.contains(id) { layers[id]?.group.removeFromSuperlayer(); layers[id] = nil }
        let marks = Dictionary((drawn+away).map { ($0.id,$0) },uniquingKeysWith:{ a,_ in a })
        let stale = patient ? strokes.reduce(0) { $0+($1.released != nil && layers[$1.id]?.revision != $1.revision ? 1 : 0) } : 0
        // Writing on a picture is cut to the picture's box, also while it moves.
        if behind.superlayer !== root { root.addSublayer(behind); hole.fillColor = CGColor(gray:0,alpha:1) }
        func whole(_ l:CALayer) { if l.bounds.size != frame.size { l.anchorPoint = .zero; l.position = .zero; l.bounds = CGRect(origin:.zero,size:frame.size) } }
        whole(behind)
        let panes = Set(strokes.compactMap { $0.video?.pane })
        for (k,s) in sheets where !panes.contains(k) { s.box.removeFromSuperlayer(); sheets[k] = nil }
        /// Everything but these pictures.
        func around(_ all:[VideoPlace]) -> CGPath {
            var shape: CGPath = CGPath(rect:behind.bounds,transform:nil)
            for v in all {
                let q = CGMutablePath()
                q.addLines(between:v.corners.map { CGPoint(x:$0.x,y:frame.height-$0.y) }); q.closeSubpath()
                shape = shape.subtracting(q)
            }
            return shape
        }
        var shared = [VideoPlace.Pane:[CGFloat]]()
        /// What of a lower thing still shows through a picture above it.
        func through(_ p:VideoPlace.Pane) -> CGFloat {
            guard let shade else { return 0 }
            let s = shade(p); return 1-s.shade*s.solid
        }
        /// A mask that leaves out these pictures, or lets through as much as they do.
        func cover(_ hole:CAShapeLayer,_ all:[VideoPlace]) {
            hole.frame = CGRect(origin:.zero,size:frame.size); hole.path = around(all)
            let thin = all.filter { through($0.pane) > 0.004 }
            while (hole.sublayers?.count ?? 0) > thin.count { hole.sublayers?.last?.removeFromSuperlayer() }
            while (hole.sublayers?.count ?? 0) < thin.count { let l = CAShapeLayer(); l.fillColor = CGColor(gray:0,alpha:1); hole.addSublayer(l) }
            for (v,l) in zip(thin,hole.sublayers ?? []) {
                let q = CGMutablePath(); q.addLines(between:v.corners.map { CGPoint(x:$0.x,y:frame.height-$0.y) }); q.closeSubpath()
                var shape: CGPath = q
                // Not where another one of them lies over it.
                for o in all where Self.height(o.pane) > Self.height(v.pane) {
                    let r = CGMutablePath(); r.addLines(between:o.corners.map { CGPoint(x:$0.x,y:frame.height-$0.y) }); r.closeSubpath(); shape = shape.subtracting(r)
                }
                (l as? CAShapeLayer)?.path = shape; l.opacity = Float(through(v.pane))
            }
        }
        for pane in panes {
            let s = sheets[pane] ?? Sheet()
            sheets[pane] = s
            if s.box.superlayer !== root { root.addSublayer(s.box) }
            var level = CGFloat(Self.height(pane))
            if case .page(_,let n) = pane { level = 1+0.5*(pageRank?(n) ?? 0) }
            var boards = [VideoPlace]()
            if case .slate(let n) = pane { boards = boardsOver?(n) ?? []; level = boards.isEmpty ? 2.2 : 2 }
            if s.box.zPosition != level { s.box.zPosition = level }
            s.box.opacity = Float(shade?(pane).shade ?? 1)
            whole(s.sheet)
            // While all of it is carried along together, it is one picture moved by one map.
            let mine = strokes.filter { $0.video?.pane == pane && $0.released != nil && !$0.hidden }
            let map = mine.first?.warp.flatMap { w -> [CGFloat]? in mine.allSatisfy { $0.warp == w && $0.erasing == nil } ? w : nil }
            shared[pane] = map
            s.sheet.transform = map.map { VideoPlace.layerTransform($0,height:frame.height) } ?? CATransform3DIdentity
            s.sheet.rasterizationScale = p.backingScaleFactor
            if s.sheet.shouldRasterize != (map != nil) { s.sheet.shouldRasterize = map != nil }
            guard let v = last[pane] else { continue }
            let b = CGRect(x:v.box.minX,y:frame.height-v.box.maxY,width:v.box.width,height:v.box.height)
            if s.box.frame != b { s.box.bounds = b; s.box.position = CGPoint(x:b.midX,y:b.midY) }
            // The camera picture lies over the board, and both over the pages.
            var front: [VideoPlace?] = [last[.camera]]+(pane.isBoard ? boards : [last[.board]])
            if case .page(let d,let n) = pane, let over = pagesOver?(n) { front += over.map { last[.page(d,$0)] ?? current(.page(d,$0)) } }
            let above = front.compactMap { $0 }.filter { $0.pane != pane && Self.height($0.pane) >= Self.height(pane) && $0.box.intersects(v.box) }
            if !above.isEmpty { cover(s.hole,above); if s.box.mask !== s.hole { s.box.mask = s.hole } }
            else if s.box.mask != nil { s.box.mask = nil }
        }
        let over = [last[.camera],last[.board],pageBox?()].compactMap { $0 }.filter { v in
            strokes.contains { $0.video == nil && $0.released != nil && !$0.hidden && box($0).insetBy(dx:-20,dy:-20).intersects(v.box) }
        }
        if !over.isEmpty {
            cover(hole,over)
            if behind.mask !== hole { behind.mask = hole }
        } else if behind.mask != nil { behind.mask = nil }
        for s in strokes {
            if layers[s.id] == nil {
                let group = CALayer()
                let l = InkLayer()
                l.contentsScale = p.backingScaleFactor
                group.addSublayer(l)
                group.zPosition = 4
                root.addSublayer(group)
                layers[s.id] = (group,-1,l)
            }
            guard let l = layers[s.id] else { continue }
            if l.revision != s.revision, let m = marks[s.id] {
                // y up on the screen, y down in source points.
                l.ink.mark = m
                // In whole pixels, so that a picture made elsewhere fits it exactly.
                let k = p.backingScaleFactor, wide = (m.box.width*k).rounded(.up)/k, high = (m.box.height*k).rounded(.up)/k
                l.ink.frame = CGRect(x:m.box.minX,y:frame.height-m.box.minY-high,width:wide,height:high)
                if stale > 2, !m.live { paint(s.id,m,k) } else { l.ink.setNeedsDisplay() }
                layers[s.id]?.revision = s.revision
            }
            l.group.position = CGPoint(x:s.offset.x,y:-s.offset.y)
            l.group.opacity = Float(s.alpha*Ink.opacity(s.kind,s.color))
            l.group.isHidden = s.hidden
            // What is being written shows over everything; once finished it takes its place.
            let live = s.released == nil
            let pane = s.video?.pane, sheet = pane.flatMap { last[$0] == nil ? nil : sheets[$0] }
            let home: CALayer = sheet.map { live ? $0.box : $0.sheet } ?? (live ? root : behind)
            if l.group.superlayer !== home { l.group.zPosition = home === root ? 4 : 0; home.addSublayer(l.group) }
            l.group.transform = (pane.flatMap { shared[$0] } != nil && !live ? nil : s.warp).map { VideoPlace.layerTransform($0,height:frame.height) } ?? CATransform3DIdentity
        }
        // A thin dashed box shows what the handles act on.
        if outlineLayer.superlayer !== root {
            outlineLayer.fillColor = nil; outlineLayer.lineWidth = 1; outlineLayer.lineDashPattern = [5,4]; outlineLayer.zPosition = 3.5
            outlineLayer.strokeColor = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:0.85).cgColor
            root.addSublayer(outlineLayer)
        }
        followTools()
        outlineLayer.contentsScale = p.backingScaleFactor
        if loopLayer.superlayer !== root {
            loopLayer.lineWidth = 1.6; loopLayer.lineDashPattern = [6,4]; loopLayer.zPosition = 5; loopLayer.lineJoin = .round
            loopLayer.strokeColor = App.accent.cgColor; loopLayer.fillColor = App.accent.withAlphaComponent(0.08).cgColor
            root.addSublayer(loopLayer)
        }
        loopLayer.contentsScale = p.backingScaleFactor
        loopLayer.path = loop.count < 2 ? nil : { let q = CGMutablePath(); q.addLines(between:loop.map { CGPoint(x:$0.x,y:frame.height-$0.y) }); return q }()
        outlineLayer.path = held.flatMap(objectBox).map {
            CGPath(roundedRect:CGRect(x:$0.minX-7,y:frame.height-$0.maxY-7,width:$0.width+14,height:$0.height+14),cornerWidth:6,cornerHeight:6,transform:nil)
        }
        CATransaction.commit()
        if !p.isVisible { present(p,isolated:app.isolated) }
    }

    // MARK: the × that appears over a stroke
    private func hover(_ now:Double,_ mouse:CGPoint) {
        guard let app, let s = app.source else { return }
        // Under the glass nothing can be taken hold of.
        if !draggingObject, app.lens.frame?.contains(mouse) == true { hideTools(); rest = nil; return }
        if app.wall.overview { hideTools(); rest = nil; return }
        if !loop.isEmpty { return }
        // What the lasso has caught keeps its handles.
        if lasso, let o = roped, !members(o).isEmpty { return }
        if let o = held, members(o).isEmpty || !draggingObject && underVideo(o) { hideTools() }
        if drawing { hideTools(); rest = nil; return }
        if draggingObject || overTools(mouse) { eraseUntil = now+0.8; return }
        // Laser strokes disappear by themselves and have no handles. The handles wait until the mouse has left a stroke once and comes back to it.
        let p = sourcePoint(mouse,screen:app.position(s.frame))
        for i in strokes.indices where strokes[i].released != nil && !strokes[i].away {
            let q = CGPoint(x:p.x-strokes[i].offset.x,y:p.y-strokes[i].offset.y), reach = strokes[i].width/2+14
            let near = !strokes[i].bounds.insetBy(dx:-reach-4,dy:-reach-4).contains(q) ? false : strokes[i].trace.count < 2 ? strokes[i].trace.contains { hypot($0.x-q.x,$0.y-q.y) <= reach } :
                zip(strokes[i].trace,strokes[i].trace.dropFirst()).contains { InkShape.distance(q,$0,$1) <= reach }
            if !near { strokes[i].away = true }
        }
        if let id = stroke(near:p,returning:true), let s = strokes.first(where:{ $0.id == id }) {
            eraseUntil = now+0.8
            // While the pen is on, only a mouse at rest brings the handles, so they never get in the way of writing.
            if held != s.object, !on || rested(on:s.object,now,mouse) { showTools(s.object,near:mouse) }
        } else {
            rest = nil
            if held != nil, now > eraseUntil { hideTools() }
        }
    }
    /// The camera picture lies over the whole object.
    private func underVideo(_ object:Int) -> Bool {
        guard let b = objectBox(object) else { return false }
        return [current(.camera),current(.board),pageBox?()].compactMap { $0 }.contains { v in v.box.contains(b) && members(object).allSatisfy { Self.height(strokes[$0].video) < Self.height(v) } }
    }
    static let restTime = 0.45
    private var rest: (object:Int,at:CGPoint,since:Double)?
    private func rested(on object:Int,_ now:Double,_ mouse:CGPoint) -> Bool {
        if let r = rest, r.object == object, hypot(mouse.x-r.at.x,mouse.y-r.at.y) <= 5 { return now-r.since >= Self.restTime }
        rest = (object,mouse,now)
        return false
    }

    // MARK: the handles of an object: erase, drag, copy
    private(set) var tools: NSPanel?
    private(set) var held: Int?
    private(set) var toolViews: (erase:FrameButton,drag:InkHandle,size:InkHandle,copy:InkHandle)?
    private var draggingObject = false
    /// Where the handles sit on their object, as shares of its box, so they stay with it however it moves or shrinks.
    private var toolSpot = CGPoint.zero
    /// The handles' place for a spot on an object's box.
    private func toolPlace(_ b:CGRect) -> CGPoint? {
        guard let app, let s = app.source, let t = tools else { return nil }
        let at = app.position(s.frame)
        var p = CGPoint(x:at.minX+b.minX+toolSpot.x*b.width+12,y:at.maxY-b.minY-toolSpot.y*b.height+10)
        if !draggingObject { p = CGPoint(x:min(max(p.x,at.minX),at.maxX-t.frame.width),y:min(max(p.y,at.minY),at.maxY-t.frame.height)) }
        return CGPoint(x:p.x.rounded(),y:p.y.rounded())
    }
    private func followTools() {
        guard let o = held, let t = tools, t.isVisible, let b = objectBox(o), let p = toolPlace(b), t.frame.origin != p else { return }
        t.setFrameOrigin(p)
    }
    func overTools(_ mouse:CGPoint) -> Bool { tools.map { $0.isVisible && $0.frame.insetBy(dx:-6,dy:-6).contains(mouse) } ?? false }
    private func showTools(_ object:Int,near mouse:CGPoint) {
        guard let app else { return }
        let side = (22*App.uiScale).rounded()
        if tools == nil {
            let p = Self.overlay(CGRect(x:0,y:0,width:2*side,height:2*side),level:NSWindow.Level.floating.rawValue+1)
            p.title = "MangoFrame object"
            p.ignoresMouseEvents = false; p.alphaValue = 0.85
            let v = NSView(); v.wantsLayer = true
            v.layer?.backgroundColor = NSColor(white:0.08,alpha:0.72).cgColor
            let x = FrameButton()
            x.isBordered = false; App.dressClose(x)
            x.toolTip = "Erase"; x.setAccessibilityLabel("Erase this object")
            x.target = self; x.action = #selector(eraseObjectAction(_:))
            let drag = InkHandle(letter:nil,symbol:"arrow.up.and.down.and.arrow.left.and.right",tip:"Drag")
            let size = InkHandle(letter:nil,symbol:"arrow.up.left.and.arrow.down.right",tip:"Resize")
            let copy = InkHandle(letter:"C",symbol:"",tip:"Copy")
            func moved(_ d:CGPoint) {
                guard let o = held else { return }
                moveObject(o,by:CGPoint(x:d.x,y:-d.y))
                show(CACurrentMediaTime())
            }
            func dropped() { draggingObject = false; if let o = held { dropObject(o); show(CACurrentMediaTime()) } }
            drag.begin = { [unowned self] in self.draggingObject = true }
            drag.move = { moved($0) }
            drag.end = { dropped() }
            size.begin = { [unowned self] in
                guard let o = self.held, let s = self.app?.source, let at = self.app?.position(s.frame) else { return }
                let m = NSEvent.mouseLocation
                self.draggingObject = true
                self.beginResize(o,from:CGPoint(x:m.x-at.minX,y:at.maxY-m.y))
            }
            size.move = { [unowned self] d in self.resizeObject(by:CGPoint(x:d.x,y:-d.y)); self.show(CACurrentMediaTime()) }
            size.end = { [unowned self] in self.draggingObject = false; self.endResize(); self.show(CACurrentMediaTime()) }
            // C puts a copy a little lower to the right and takes hold of it: keep the button down to drag it at once.
            copy.begin = { [unowned self] in
                guard let o = self.held, let new = self.copyObject(o) else { return }
                self.draggingObject = true; self.held = new
                moved(CGPoint(x:16,y:-16))
            }
            copy.move = { moved($0) }
            copy.end = { dropped() }
            for i in [x,drag,size,copy] as [NSView] { v.addSubview(i) }
            p.contentView = v
            tools = p; toolViews = (x,drag,size,copy)
        }
        guard let p = tools, let v = toolViews else { return }
        held = object; changed = true
        p.setFrame(CGRect(x:(mouse.x+12).rounded(),y:(mouse.y+10).rounded(),width:2*side,height:2*side),display:false)
        if let s = app.source, let b = objectBox(object) {
            let at = app.position(s.frame), q = CGPoint(x:mouse.x-at.minX,y:at.maxY-mouse.y)
            toolSpot = CGPoint(x:min(1,max(0,(q.x-b.minX)/max(1,b.width))),y:min(1,max(0,(q.y-b.minY)/max(1,b.height))))
            if let o = toolPlace(b) { p.setFrameOrigin(o) }
        }
        p.contentView?.layer?.cornerRadius = side*0.42
        App.dressClose(v.erase)
        for (i,x) in ([v.erase,v.drag,v.size,v.copy] as [NSView]).enumerated() { x.frame = CGRect(x:CGFloat(i%2)*side,y:i < 2 ? side : 0,width:side,height:side); x.needsDisplay = true }
        if !p.isVisible { present(p,isolated:app.isolated) }
    }
    private func hideTools() {
        guard held != nil || tools?.isVisible == true else { return }
        held = nil; draggingObject = false; changed = true
        tools?.orderOut(nil)
    }
    @objc private func eraseObjectAction(_ sender:Any?) {
        if let o = held { eraseObject(o); hideTools(); show(CACurrentMediaTime()) }
    }
}

/// Where the camera picture is: its box in source points, the part of the camera picture it shows, and mirroring.
struct VideoPlace: Equatable {
    /// Which picture: the camera's, the chalkboard, or a page (from 0) of a PDF.
    enum Pane: Hashable {
        case camera, slate(Int), page(Int,Int)
        /// The place of the chalkboards, whichever of the four hangs there.
        static let board = Pane.slate(-1)
        var isBoard: Bool { if case .slate = self { return true }; return false }
    }
    var pane = Pane.camera
    var box: CGRect, crop: CGRect = CGRect(x:0,y:0,width:1,height:1), mirror = false
    /// The picture's corners on the screen (top left, top right, bottom right, bottom left), in source points.
    var corners: [CGPoint]
    /// The camera is moving between places; its writing is carried along and drawn sharply again when it lands.
    var moving = false
    init(box:CGRect,crop:CGRect = CGRect(x:0,y:0,width:1,height:1),mirror:Bool = false,corners:[CGPoint]? = nil,moving:Bool = false,pane:Pane = .camera) {
        self.pane = pane
        self.box = box; self.crop = crop; self.mirror = mirror; self.moving = moving
        self.corners = corners ?? [CGPoint(x:box.minX,y:box.minY),CGPoint(x:box.maxX,y:box.minY),CGPoint(x:box.maxX,y:box.maxY),CGPoint(x:box.minX,y:box.maxY)]
    }
    /// Points on the screen for the full height of the camera's own picture.
    var scale: CGFloat { max(1e-6,(corners[3].y-corners[0].y+corners[2].y-corners[1].y)/2/max(1e-6,crop.height)) }
    /// The same picture in the same place, moving or not.
    func same(_ o:VideoPlace) -> Bool { crop == o.crop && mirror == o.mirror && corners == o.corners }
    static func == (a:VideoPlace,b:VideoPlace) -> Bool { a.pane == b.pane && a.crop == b.crop && a.mirror == b.mirror && a.corners == b.corners && a.moving == b.moving }
    /// The perspective map from the unit square (s right, t down) onto the corners: x = (as+bt+c)/(gs+ht+1).
    private var map: [CGFloat] {
        let p = corners
        let dx1 = p[1].x-p[2].x, dx2 = p[3].x-p[2].x, dx3 = p[0].x-p[1].x+p[2].x-p[3].x
        let dy1 = p[1].y-p[2].y, dy2 = p[3].y-p[2].y, dy3 = p[0].y-p[1].y+p[2].y-p[3].y
        var g: CGFloat = 0, h: CGFloat = 0
        let det = dx1*dy2-dx2*dy1
        if abs(dx3) > 1e-9 || abs(dy3) > 1e-9, abs(det) > 1e-12 { g = (dx3*dy2-dx2*dy3)/det; h = (dx1*dy3-dx3*dy1)/det }
        return [p[1].x-p[0].x+g*p[1].x,p[3].x-p[0].x+h*p[3].x,p[0].x,p[1].y-p[0].y+g*p[1].y,p[3].y-p[0].y+h*p[3].y,p[0].y,g,h]
    }
    /// A screen point to its spot on the camera picture (0…1 across the camera's own frame).
    func picture(_ q:CGPoint) -> CGPoint {
        let m = map
        let a11 = m[0]-m[6]*q.x, a12 = m[1]-m[7]*q.x, a21 = m[3]-m[6]*q.y, a22 = m[4]-m[7]*q.y
        let r1 = q.x-m[2], r2 = q.y-m[5], det = a11*a22-a12*a21
        guard abs(det) > 1e-12 else { return .zero }
        let s = (r1*a22-r2*a12)/det, t = (a11*r2-a21*r1)/det
        var u = crop.minX+s*crop.width
        if mirror { u = 1-u }
        return CGPoint(x:u,y:crop.minY+t*crop.height)
    }
    /// A spot on the camera picture back to the screen, as the camera is shown now.
    func screen(_ uv:CGPoint) -> CGPoint {
        let m = map, u = mirror ? 1-uv.x : uv.x
        let s = (u-crop.minX)/crop.width, t = (uv.y-crop.minY)/crop.height, w = m[6]*s+m[7]*t+1
        return CGPoint(x:(m[0]*s+m[1]*t+m[2])/w,y:(m[3]*s+m[4]*t+m[5])/w)
    }
    /// The camera picture to the screen as a 3 × 3 matrix by rows.
    private var matrix: [CGFloat] {
        let m = map, k = mirror ? -1/crop.width : 1/crop.width, c = mirror ? (1-crop.minX)/crop.width : -crop.minX/crop.width
        return Self.times([m[0],m[1],m[2],m[3],m[4],m[5],m[6],m[7],1],[k,0,c,0,1/crop.height,-crop.minY/crop.height,0,0,1])
    }
    static func times(_ a:[CGFloat],_ b:[CGFloat]) -> [CGFloat] {
        (0..<9).map { n in (0..<3).reduce(0) { $0+a[n/3*3+$1]*b[$1*3+n%3] } }
    }
    static func inverse(_ m:[CGFloat]) -> [CGFloat]? {
        let c = [m[4]*m[8]-m[5]*m[7],m[2]*m[7]-m[1]*m[8],m[1]*m[5]-m[2]*m[4],
                 m[5]*m[6]-m[3]*m[8],m[0]*m[8]-m[2]*m[6],m[2]*m[3]-m[0]*m[5],
                 m[3]*m[7]-m[4]*m[6],m[1]*m[6]-m[0]*m[7],m[0]*m[4]-m[1]*m[3]]
        let det = m[0]*c[0]+m[1]*c[3]+m[2]*c[6]
        return abs(det) > 1e-12 ? c.map { $0/det } : nil
    }
    /// Screen points of an earlier place to where the same spots of the picture are now.
    func carry(from was:VideoPlace) -> [CGFloat]? {
        guard let back = Self.inverse(was.matrix) else { return nil }
        let h = Self.times(matrix,back), w = h[6]*was.box.midX+h[7]*was.box.midY+h[8]
        return abs(w) > 1e-9 ? h.map { $0/w } : nil
    }
    static func apply(_ h:[CGFloat],_ p:CGPoint) -> (x:CGFloat,y:CGFloat,w:CGFloat) {
        (h[0]*p.x+h[1]*p.y+h[2],h[3]*p.x+h[4]*p.y+h[5],h[6]*p.x+h[7]*p.y+h[8])
    }
    /// The same map for a layer whose y points up from the bottom of a canvas this high.
    static func layerTransform(_ h:[CGFloat],height:CGFloat) -> CATransform3D {
        let f: [CGFloat] = [1,0,0,0,-1,height,0,0,1], t = times(f,times(h,f))
        var m = CATransform3DIdentity
        m.m11 = t[0]; m.m21 = t[1]; m.m41 = t[2]
        m.m12 = t[3]; m.m22 = t[4]; m.m42 = t[5]
        m.m14 = t[6]; m.m24 = t[7]; m.m44 = t[8]
        return m
    }
}

/// The 1€ filter: steady when the hand is slow, quick when it moves, so smoothing adds no visible lag.
struct OneEuro {
    /// How little a slow hand is smoothed, and how much less a quick one.
    static var steady = 4.5, quick = 0.055
    private var x: CGPoint?, dx = CGPoint.zero, t = 0.0
    mutating func step(_ p:CGPoint,at now:Double,level:Int) -> CGPoint {
        let (minCut,beta): (Double,Double) = level >= 2 ? (0.9,0.008) : (Self.steady,Self.quick)
        guard let last = x else { x = p; t = now; return p }
        let dt = max(1.0/480,min(0.1,now-t)); t = now
        func alpha(_ cut:Double) -> CGFloat { let r = 2*Double.pi*cut*dt; return CGFloat(r/(r+1)) }
        let raw = CGPoint(x:(p.x-last.x)/CGFloat(dt),y:(p.y-last.y)/CGFloat(dt)), ad = alpha(1)
        dx = CGPoint(x:dx.x+(raw.x-dx.x)*ad,y:dx.y+(raw.y-dx.y)*ad)
        let a = alpha(minCut+beta*Double(hypot(dx.x,dx.y)))
        let out = CGPoint(x:last.x+(p.x-last.x)*a,y:last.y+(p.y-last.y)*a)
        x = out
        return out
    }
}

/// One stroke on this screen, drawn by the same code as the output's.
final class InkLayer: CALayer {
    var mark: InkMark?
    override func draw(in ctx:CGContext) {
        guard let m = mark else { return }
        ctx.translateBy(x:0,y:bounds.height); ctx.scaleBy(x:1,y:-1)
        ctx.translateBy(x:-m.box.minX,y:-m.box.minY)
        m.render(ctx)
    }
    override func action(forKey event:String) -> CAAction? { NSNull() }
    /// The same as a picture, on any thread.
    static func picture(_ m:InkMark,_ k:CGFloat) -> CGImage? {
        let w = Int((m.box.width*k).rounded(.up)), h = Int((m.box.height*k).rounded(.up))
        guard w > 0, h > 0, w <= 16384, h <= 16384, let space = CGColorSpace(name:CGColorSpace.sRGB),
              let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.translateBy(x:0,y:CGFloat(h)); ctx.scaleBy(x:k,y:-k)
        ctx.translateBy(x:-m.box.minX,y:-m.box.minY)
        m.render(ctx)
        return ctx.makeImage()
    }
}

/// Takes the mouse or a drawing tablet over the frame while the pen is on.
final class PenView: NSView {
    weak var laser: Laser?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    // MangoFrame draws the pen itself, in a small window of its own, and hides the system pointer. That pointer used to
    // be a second, larger pen, which showed for a moment at the corners, where the two take turns. Now it is empty
    // while hidden and an arrow otherwise, so it can neither flash nor get lost.
    static let empty = NSCursor(image:NSImage(size:NSSize(width:16,height:16),flipped:false) { _ in true },hotSpot:.zero)
    private func setPointer() { FramePointer.look?() }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.arrow) }
    // The panel never becomes key, so the cursor is set on every move as well.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:bounds,options:[.activeAlways,.mouseMoved,.cursorUpdate,.inVisibleRect,.mouseEnteredAndExited],owner:self))
    }
    override func cursorUpdate(with event:NSEvent) { setPointer() }
    override func mouseMoved(with event:NSEvent) {
        setPointer()
        if let p = laser?.travel(event) { went(p,event) }
    }
    override func mouseEntered(with event:NSEvent) {
        setPointer()
        guard let laser, !laser.drawing else { return }
        laser.motion.reset()
        if let w = event.window { laser.app?.movePenSprite(to:w.convertPoint(toScreen:event.locationInWindow)) }
    }
    /// Outside the frame and over its buttons the mouse is an ordinary mouse.
    override func mouseExited(with event:NSEvent) {
        guard let laser, !laser.drawing else { return }
        laser.motion.reset(); laser.app?.movePenSprite(to:nil)
    }
    override func mouseDragged(with event:NSEvent) {
        setPointer()
        guard let laser, let p = laser.travel(event) else { return }
        went(p,event)
        if let q = laser.point(screen:p) { laser.extend(q,at:event.timestamp); if laser.app?.penLink == nil { refresh() } }
    }
    /// The pen's new place: shown with the display's next pictures, or at once where there is no display link.
    private func went(_ p:CGPoint,_ event:NSEvent) {
        if let laser, laser.drawing { laser.reports.add(event) }
        laser?.motion.add(p,at:event.timestamp,arrived:CACurrentMediaTime())
        if laser?.app?.penLink == nil { laser?.app?.movePenSprite(to:p) }
    }
    override func scrollWheel(with event:NSEvent) {
        guard let laser, !laser.drawing, let w = event.window else { return }
        _ = w; laser.app?.scrollPages(event)
    }
    override func mouseDown(with event:NSEvent) {
        guard let laser, let place = laser.travel(event) else { return }
        guard let p = laser.point(screen:place) else { laser.pen.reset(); return }
        laser.begin(p,at:event.timestamp,under:laser.under(p))
        refresh()
    }
    override func mouseUp(with event:NSEvent) {
        // Without acceleration the line ends where the pen is, not where the hidden pointer has gone.
        if laser?.penPointer == nil { mouseDragged(with:event) }
        laser?.end(at:event.timestamp)
        laser?.liftPen()
        refresh()
    }
    // Show the point at once instead of waiting for the next frame.
    private func refresh() { laser?.tick(CACurrentMediaTime(),mouse:laser?.penPointer ?? NSEvent.mouseLocation) }
}

extension App {
    /// A slanted pen; its tip takes the tool's colour while the tool is on.
    static func penIcon(tip:NSColor,on:Bool) -> NSImage {
        let k = App.iconScale
        let i = NSImage(size:NSSize(width:18*k,height:18*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            drawPen(tip:tip,on:on)
            return true
        }
        return i
    }
    /// Where the nib's point is in the 18-point icon, y up: (9, 0.5) turned 45° about the middle.
    static let penNib = CGPoint(x:9+8.5*0.7071,y:9-8.5*0.7071)
    /// The pen in an 18-point square, into the current graphics context.
    static func drawPen(tip:NSColor,on:Bool) {
        let t = NSAffineTransform()
        t.translateX(by:9,yBy:9); t.rotate(byDegrees:45); t.translateX(by:-9,yBy:-9)
        // A very short body and a long nib, so the ink colour shows.
        let body = NSBezierPath(roundedRect:NSRect(x:6.5,y:12.5,width:5,height:4.8),xRadius:1.2,yRadius:1.2)
        body.transform(using:t as AffineTransform)
        // A gray trunk, so the pen shows on dark backgrounds as well as light ones.
        NSColor(white:0.55,alpha:1).setFill(); body.fill()
        NSColor(white:0.95,alpha:on ? 0.95 : 0.8).setStroke(); body.lineWidth = 1.3; body.stroke()
        let nib = NSBezierPath()
        nib.move(to:NSPoint(x:4.5,y:12.5)); nib.line(to:NSPoint(x:13.5,y:12.5)); nib.line(to:NSPoint(x:9,y:0.5)); nib.close()
        nib.transform(using:t as AffineTransform)
        nib.lineJoinStyle = .round
        nib.lineWidth = 0.8
        (on ? tip : NSColor(white:0.95,alpha:0.45)).setFill()
        nib.fill()
        if on { NSColor(white:1,alpha:0.5).setStroke(); nib.stroke() }
    }
    /// The board's eraser; pale while there is nothing to wipe away.
    static func sponge(on:Bool) -> NSImage {
        let k = App.iconScale
        return NSImage(size:NSSize(width:22*k,height:19*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            func c(_ h:Int) -> NSColor { on ? NSColor(srgbRed:CGFloat(h>>16&255)/255,green:CGFloat(h>>8&255)/255,blue:CGFloat(h&255)/255,alpha:1) : NSColor(white:0.18+0.66*CGFloat(h>>8&255)/255,alpha:0.8) }
            // Like the one on the chalkboard's ledge, only shorter: a wooden back over a thick dark felt with chalk in it.
            let felt = NSBezierPath(roundedRect:CGRect(x:1.6,y:3,width:18.8,height:8.4),xRadius:1.6,yRadius:1.6)
            c(0x4A4F59).setFill(); felt.fill()
            NSGraphicsContext.saveGraphicsState(); felt.addClip()
            c(0x31353C).setFill()
            for x in stride(from:CGFloat(4.1),to:20,by:3.0) { CGRect(x:x,y:3,width:0.7,height:8.4).fill() }
            c(0xCFCCC2).withAlphaComponent(on ? 0.85 : 0.5).setFill(); CGRect(x:1.6,y:3,width:18.8,height:2.1).fill()
            NSGraphicsContext.restoreGraphicsState()
            let wood = NSBezierPath(roundedRect:CGRect(x:2.3,y:10.4,width:17.4,height:5.6),xRadius:1.7,yRadius:1.7)
            c(0xB5793F).setFill(); wood.fill()
            NSGraphicsContext.saveGraphicsState(); wood.addClip()
            c(0xD9A265).setFill(); CGRect(x:2.3,y:14.1,width:17.4,height:1.9).fill()
            c(0x8A5628).setFill(); CGRect(x:2.3,y:10.4,width:17.4,height:0.9).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
    }
    static let laserTip = NSColor(srgbRed:1,green:0.62,blue:0.16,alpha:1)
    static let penTip = NSColor(srgbRed:0.12,green:0.58,blue:1,alpha:1)
    /// The camera picture in source points (y down), the part of the camera it shows, and mirroring, while it shows.
    func cameraSourcePlace() -> VideoPlace? {
        guard camera != nil, cameraWanted, let s = source, let crop = guide.screenCrop else { return nil }
        let a = camera.map { $0.size.width/max(1,$0.size.height) } ?? 16.0/9
        let q = gpu.cameraQuad(in:CGRect(origin:.zero,size:crop.size),aspect:a), b = q.bounds
        let at = sourcePoint(CGPoint(x:crop.minX+b.minX,y:crop.maxY-b.minY),screen:position(s.frame))
        let corners = q.corners.map { sourcePoint(CGPoint(x:crop.minX+$0.x,y:crop.maxY-$0.y),screen:position(s.frame)) }
        return VideoPlace(box:CGRect(origin:at,size:b.size),crop:q.crop,mirror:gpu.mirrorCamera,corners:corners,
                          moving:cameraGlide != nil || cameraZoomMotion != nil)
    }
    /// Laser and pen give way to other controls: a click on anything else in MangoFrame turns them off.
    func installPenRelease() {
        penRelease = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown]) { [weak self] e in
            guard let self, self.laser.on, let w = e.window else { return e }
            if w === self.laser.inputWindow || w === self.laser.tools { return e }
            // The curtain, the pages, the pictures in the frame and the glass are moved with the pen in hand.
            if w === self.boardNumbers || w === self.wallPanel || w === self.feelPanel { return e }
            if w === self.curtain.tab || w === self.reader.strip || w === self.thumbs.panel || w === self.lens.panel || w === self.guide.cameraPanel { return e }
            if self.panes.contains(where:{ $0.panel === w }) || self.closeBoxes.contains(where:{ $0.panel === w }) { return e }
            let hit = w.contentView?.hitTest(w.contentView?.convert(e.locationInWindow,from:nil) ?? .zero)
            // Moving and resizing the frame only interrupts them.
            let frame: [NSView] = [self.frameMove,self.guide.grip,self.guide.moveGrip,self.guide.upperMoveGrip].compactMap { $0 }+self.barPads
            let own: [NSView] = [self.frameLaser,self.framePen,self.frameClear,self.frameCurtain,self.frameBoard,self.framePDF,self.frameLens]+self.boardColumn.views+self.penStyleButtons+self.penColorRows.flatMap(\.views)+self.laserColorColumn.views+frame
            var v = hit
            while let x = v { if own.contains(where:{ $0 === x }) { return e }; v = x.superview }
            if self.moveColumn.contains(NSEvent.mouseLocation) || self.penColumn.contains(NSEvent.mouseLocation) || self.laserColorColumn.contains(NSEvent.mouseLocation) { return e }
            self.penColumn.close()
            self.laser.set(nil)
            return e
        }
    }
    /// No system pointer while drawing; the pen shows instead. Needs MangoFrame to set the cursor while in the background.
    func hideSystemPointer(_ hide:Bool) {
        guard hide != pointerHidden, !synthetic else { return }
        if hide { Self.allowBackgroundCursor(); CGDisplayHideCursor(CGMainDisplayID()) } else { CGDisplayShowCursor(CGMainDisplayID()) }
        pointerHidden = hide
    }
    private static var backgroundCursorAllowed = false
    static func allowBackgroundCursor() {
        guard !backgroundCursorAllowed else { return }
        backgroundCursorAllowed = true
        typealias Main = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32,Int32,CFString,CFTypeRef) -> Int32
        guard let lib = dlopen(nil,RTLD_NOW), let m = dlsym(lib,"_CGSDefaultConnection"), let p = dlsym(lib,"CGSSetConnectionProperty") else { return }
        let cid = unsafeBitCast(m,to:Main.self)()
        _ = unsafeBitCast(p,to:SetProperty.self)(cid,cid,"SetsCursorInBackground" as CFString,kCFBooleanTrue)
    }
    /// How light the captured screen is in a rectangle of source points: a 5 × 5 sample of the last frame.
    func screenLightness(_ r:CGRect) -> CGFloat? {
        var points = [CGPoint]()
        for i in 0..<5 { for j in 0..<5 {
            points.append(CGPoint(x:r.minX+r.width*(CGFloat(i)+0.5)/5,y:r.minY+r.height*(CGFloat(j)+0.5)/5))
        } }
        return screenLightness(along:points)
    }
    /// The same at the points given. A few dozen reads: far too little work to slow the pen.
    func screenLightness(along points:[CGPoint]) -> CGFloat? {
        guard let s = source, s.frame.width > 0 else { return nil }
        guard let buffer = lastCapture else { return smallCapture?.lightness(points.map { CGPoint(x:$0.x/s.frame.width,y:$0.y/s.frame.height) }) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(buffer), k = CGFloat(w)/s.frame.width
        var sum: CGFloat = 0, n: CGFloat = 0
        for q in points {
            let x = Int((q.x*k).rounded()), y = Int((q.y*k).rounded())
            guard x >= 0, y >= 0, x < w, y < h else { continue }
            let p = base.advanced(by:y*row+x*4).assumingMemoryBound(to:UInt8.self)
            sum += (0.11*CGFloat(p[0])+0.59*CGFloat(p[1])+0.30*CGFloat(p[2]))/255; n += 1
        }
        return n > 0 ? sum/n : nil
    }
    /// The bars, the open columns, an object's handles and the visible part of the corner handles.
    func overControls(_ m:CGPoint) -> Bool { barHold != nil || wiping != nil || overButtons(m) }
    func overButtons(_ m:CGPoint) -> Bool {
        overFeel(m) || guide.isOverControls(m) || columns.contains { $0.contains(m) } || laser.overTools(m) || overThumbs(m) || closeBoxes.contains { $0.shown && $0.panel?.frame.contains(m) == true } || overNumbers(m) || ([curtain.on ? curtain.tab : nil,reader.strip,reader.chooser] as [NSPanel?]).contains { $0?.isVisible == true && $0?.frame.contains(m) == true }
    }
    /// The pen the mouse becomes while the laser or pen is on: the bar's pen icon, its nib in the ink and at the pointer.
    func movePenSprite(to m:CGPoint?) {
        // Over the empty place of the chalk on the ledge the hand still holds it; there a click puts it back.
        var chalkHome = false
        if case .shelf(let i)? = barHold, i == chalkInHand { chalkHome = true }
        guard let m, laser.on, !laser.lasso, let kind = laser.mode, chalkHome || laser.drawing || !overControls(m), !guide.isDragging else {
            if penSprite?.isVisible == true { penSprite?.orderOut(nil) }
            // Over the frame's own controls the pointer is an ordinary arrow, never a pen.
            if gpu?.pen != nil { gpu.pen = nil; dirty = true }
            hideSystemPointer(false); return
        }
        hideSystemPointer(true)
        // The nib shows the ink that would be written here; looked at a few times a second.
        let now = CACurrentMediaTime()
        if !laser.drawing, now-nibLooked > 0.15, let s = source {
            nibLooked = now
            let p = sourcePoint(m,screen:position(s.frame))
            nibLight = laser.picture(at:p).flatMap { laser.light($0,at:p) } ?? screenLightness(CGRect(x:p.x-20,y:p.y-20,width:40,height:40)) ?? 0.5
        }
        let ink = Ink.ink(kind,laser.color(kind),background:(nibLight*20).rounded()/20)
        let key = (ink.components ?? []).map { String(format:"%.3f",$0) }.joined(separator:",")+"@\(Self.uiScale)"
        if nibImages.count > 60 { nibImages = [:] }
        let image = nibImages[key] ?? Self.penIcon(tip:NSColor(cgColor:ink) ?? Self.laserTip,on:true)
        nibImages[key] = image
        let k = Self.iconScale
        let chalk = chalkInHand, unit = chalkPoints
        if chalk != nil { chalkHand.move(m,now,writing:laser.drawing,width:guide.screenCrop?.width ?? 1920) }
        let nib = CGPoint(x:Self.penNib.x*k,y:Self.penNib.y*k)
        guard let screen = source.map({ position($0.frame) }) else { return }
        // One still panel over the screen with the pen in it: a panel that moves can only stand on whole points, which made
        // a slow pen tremble; a layer goes smoothly between them.
        if penSprite == nil {
            let p = Laser.overlay(screen,level:NSWindow.Level.floating.rawValue+2)
            p.title = "MangoFrame pen pointer"
            let v = NSView(frame:CGRect(origin:.zero,size:screen.size))
            v.wantsLayer = true
            p.contentView = v
            penSprite = p
        }
        guard let p = penSprite, let root = p.contentView?.layer else { return }
        if p.frame != screen { p.setFrame(screen,display:false) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if penLayer.superlayer !== root { root.addSublayer(penLayer) }
        if let chalk {
            let name = "chalk \(chalk) \(unit)"
            if penLayer.name != name {
                penLayer.name = name
                penLayer.contentsScale = p.backingScaleFactor; penLayer.contents = Self.chalkStick(chalk == .rose); penLayer.minificationFilter = .trilinear
                penLayer.bounds = CGRect(x:0,y:0,width:BoardPicture.stick.width*unit,height:BoardPicture.stick.height*unit)
                penLayer.anchorPoint = CGPoint(x:BoardPicture.tip.x/BoardPicture.stick.width,y:1-BoardPicture.tip.y/BoardPicture.stick.height)
            }
            penLayer.transform = CATransform3DMakeRotation(chalkHand.turn.at,0,0,1)
        } else if penLayer.name != key {
            penLayer.transform = CATransform3DIdentity; penLayer.minificationFilter = .linear
            penLayer.name = key
            penLayer.contentsScale = p.backingScaleFactor
            penLayer.contents = image.layerContents(forContentsScale:p.backingScaleFactor)
            penLayer.bounds = CGRect(origin:.zero,size:image.size)
            penLayer.anchorPoint = CGPoint(x:nib.x/image.size.width,y:nib.y/image.size.height)
        }
        let tip = chalk != nil ? chalkHand.tip : m
        penLayer.position = CGPoint(x:tip.x-screen.minX,y:tip.y-screen.minY)
        CATransaction.commit()
        if !p.isVisible { present(p,isolated:isolated) }
        // The same pen in the output and in the recording, as large beside the writing as here.
        if let s = source {
            var mark = PenMark(at:sourcePoint(tip,screen:position(s.frame)),size:18*k,color:key,tip:ink)
            if let chalk { mark.stick = PenMark.Stick(rose:chalk == .rose,turn:chalkHand.turn.at,unit:unit) }
            if gpu.pen != mark {
                gpu.pen = mark
                // Only where somebody sees it: drawing the output for nobody took time from the pen.
                if output?.isVisible == true || showPreview { penMoved = now; dirty = true }
                else if recorder.recording { penMoved = now }
            }
        }
    }
    func setupLaserButton() {
        laser.videoPlace = { [weak self] in self?.cameraSourcePlace() }
        laser.panePlace = { [weak self] p in self?.panePlace(p) }
        laser.paneAt = { [weak self] p in self?.paneAt(p) }
        laser.pageBox = { [weak self] in
            self.flatMap { $0.panePlace(.page($0.reader.id,-1)) }
        }
        laser.shade = { [weak self] p in
            guard let self else { return (1,1) }
            if case .page(_,let n) = p, n >= 0 { return (self.shade(p),self.reader.deck.slots[n]?.back.at ?? 0) }
            return (self.shade(p),p.isBoard && self.board.clear ? Chalkboard.clear : 1)
        }
        laser.pagesOver = { [weak self] n in
            guard let d = self?.reader.deck, let mine = d.slots[n]?.rank else { return [] }
            return d.slots.filter { $0.key != n && $0.value.rank > mine && $0.value.back.at > 0.05 }.map(\.key)
        }
        laser.boardsOver = { [weak self] n in self?.boardsOver(n) ?? [] }
        laser.pageRank = { [weak self] n in
            guard let d = self?.reader.deck, let i = d.order.firstIndex(of:n) else { return 0 }
            return CGFloat(i)/CGFloat(max(1,d.order.count))
        }
        laser.pageLight = { [weak self] v,p in if case .page(_,let n) = v.pane { return self?.reader.light(n,v.picture(p)) }; return nil }
        laser.tapped = { [weak self] in self?.flipInk() }
        laser.onWrite = { [weak self] in
            guard let self, self.classroomOn, self.obsVisible else { return }
            self.classroom.wrote()
        }
        installPenRelease()
        laser.sampleBackground = { [weak self] r in self?.screenLightness(r) }
        laser.sampleAlong = { [weak self] p in self?.screenLightness(along:p) }
        for (b,help,action) in [(frameLaser,"Fading strokes\nKey: L",#selector(laserAction(_:))),
                                (framePen,"Pen: writing\nthat stays\nKey: P",#selector(penAction(_:)))] {
            b.title = ""; b.imagePosition = .imageOnly
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 6
            b.target = self; b.action = action
            b.toolTip = help
        }
        framePen.widthAnchor.constraint(equalToConstant:29).isActive = true
        framePen.heightAnchor.constraint(equalToConstant:24).isActive = true
        // Erase everything, left of the laser; lit only when there is something to erase.
        frameClear.image = Self.sponge(on:false)
        frameClear.title = ""; frameClear.imagePosition = .imageOnly
        frameClear.isBordered = false
        frameClear.toolTip = "Erase all writing"; frameClear.setAccessibilityLabel("Erase all writing")
        frameClear.target = self; frameClear.action = #selector(clearInkAction(_:))
        frameClear.widthAnchor.constraint(equalToConstant:27).isActive = true
        frameClear.heightAnchor.constraint(equalToConstant:24).isActive = true
        func small(_ b:FrameButton,_ w:CGFloat) {
            b.isBordered = false
            b.widthAnchor.constraint(equalToConstant:w).isActive = true
            b.heightAnchor.constraint(equalToConstant:24).isActive = true
        }
        for style in PenStyle.allCases {
            let b = FrameButton()
            b.tag = style.rawValue
            b.image = NSImage(systemSymbolName:style.symbol,accessibilityDescription:style.label)
            b.title = b.image == nil ? String(style.label.prefix(1)) : ""
            b.imagePosition = b.image == nil ? .noImage : .imageOnly
            b.toolTip = style.label; b.setAccessibilityLabel(style.label)
            b.target = self; b.action = #selector(penStyleAction(_:))
            small(b,27)
            penStyleButtons.append(b)
            let row = BarColumn(trigger:b,title:"MangoFrame \(style.label) inks",sideways:true)
            penColorRows.append(row)
        }
        // Chalk, fountain pen, then ballpoint nearest the pen.
        penColumn.opensOnHover = false
        penColumn.set(Array(penStyleButtons.reversed()))
        penColumn.children = penColorRows
        syncLaserButton()
    }
    /// A small square of one ink; the first in a row is the one in use.
    func swatch(_ color:CGColor,tag:Int,action:Selector) -> FrameButton {
        let b = FrameButton()
        b.title = ""; b.isBordered = false; b.tag = tag
        b.wantsLayer = true
        b.layer?.backgroundColor = color.copy(alpha:1)
        b.layer?.cornerRadius = 3
        b.layer?.borderWidth = 1
        b.layer?.borderColor = NSColor(white:1,alpha:0.5).cgColor
        b.target = self; b.action = action
        b.toolTip = "Ink"
        b.widthAnchor.constraint(equalToConstant:(20*Self.uiScale).rounded()).isActive = true
        b.heightAnchor.constraint(equalToConstant:(20*Self.uiScale).rounded()).isActive = true
        return b
    }
    func syncInkSwatches() {
        func fill(_ column:BarColumn?,_ kind:InkKind,_ action:Selector) {
            guard let column else { return }
            let order = laser.colors(kind)
            let current = column.views.map(\.tag)
            guard current != order || column.views.isEmpty else { return }
            column.set(order.map { swatch(Ink.ink(kind,$0),tag:$0,action:action) })
            column.views.first?.layer?.borderColor = NSColor.white.cgColor
            column.views.first?.layer?.borderWidth = 2
        }
        fill(laserColorColumn,.laser,#selector(laserColorAction(_:)))
        for (row,style) in zip(penColorRows,PenStyle.allCases) {
            fill(row,.pen(style),#selector(penColorAction(_:)))
            row.views.forEach { $0.identifier = NSUserInterfaceItemIdentifier("\(style.rawValue)") }
        }
    }
    private static var chalkSticks = [Bool:CGImage]()
    static func chalkStick(_ rose:Bool) -> CGImage? {
        if let i = chalkSticks[rose] { return i }
        let p = BoardPicture.stick(rose,scale:5)
        let i = CGDataProvider(data:Data(p.pixels) as CFData).flatMap { CGImage(width:p.width,height:p.height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:p.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),provider:$0,decode:nil,shouldInterpolate:true,intent:.defaultIntent) }
        chalkSticks[rose] = i
        return i
    }
    func syncLaserButton() {
        let laserOn = laser.mode == .laser, penOn = laser.mode?.isPen == true && !laser.lasso
        if !laser.on { movePenSprite(to:nil) }
        syncPenLink()
        let laserInk = NSColor(cgColor:Ink.ink(.laser,laser.color(.laser))) ?? Self.laserTip
        let penInk = NSColor(cgColor:Ink.ink(.pen(laser.penStyle),laser.color(.pen(laser.penStyle))))?.withAlphaComponent(1) ?? Self.penTip
        frameLaser.image = Self.penIcon(tip:laserOn ? laserInk : .clear,on:laserOn)
        framePen.image = Self.penIcon(tip:penOn ? penInk : .clear,on:penOn)
        frameLaser.layer?.backgroundColor = laserOn ? NSColor(srgbRed:0.36,green:0.21,blue:0.04,alpha:0.7).cgColor : nil
        framePen.layer?.backgroundColor = penOn ? NSColor(srgbRed:0.03,green:0.16,blue:0.36,alpha:0.7).cgColor : nil
        syncPenTips()
        frameLaser.setAccessibilityLabel(laserOn ? "Turn the laser off" : "Turn the laser on")
        framePen.setAccessibilityLabel(penOn ? "Turn the pen off" : "Turn the pen on")
        frameLaser.setAccessibilityValue(laserOn ? "On" : "Off")
        framePen.setAccessibilityValue(penOn ? laser.penStyle.label : "Off")
        for b in penStyleButtons {
            b.contentTintColor = b.tag == laser.penStyle.rawValue ? Self.penTip : NSColor(white:0.92,alpha:0.8)
        }
        syncInkSwatches()
        syncClearButton()
        dirty = true
    }
    func syncPenTips() {
        let allowed = synthetic || screenAllowed, back = "Other color: "
        let pen = laser.mode?.isPen == true ? back+"P\nBack to the\nmouse: M" : allowed ? "Pen: writing\nthat stays\nKey: P" : "Pen. Allow screen\nrecording to match\nthe ink to the\nbackground. Key: P"
        let fade = laser.mode == .laser ? back+"L\nBack to the\nmouse: M" : "Fading strokes\nKey: L"
        if framePen.toolTip != pen { framePen.toolTip = pen }
        if frameLaser.toolTip != fade { frameLaser.toolTip = fade }
    }
    /// Lit when there is something to erase or to bring back; the tip says what the next click does.
    func syncClearButton() {
        let undo = laser.canUndoErase, some = laser.count > 0 || undo
        let tip = undo ? "Undo erase" : laser.places.count > 1 ? "Erase…" : "Erase all writing"
        guard frameClear.isEnabled != some || frameClear.contentTintColor == nil || frameClear.toolTip != tip else { return }
        frameClear.isEnabled = some
        frameClear.toolTip = tip
        frameClear.image = undo ? NSImage(systemSymbolName:"arrow.uturn.backward",accessibilityDescription:tip) : Self.sponge(on:some)
        frameClear.contentTintColor = some ? Self.accent : NSColor(white:0.95,alpha:0.3)
    }
    @objc func laserAction(_ sender:NSButton) {
        performAction(.laser)
        if laser.mode == .laser { if !laserColorColumn.open { laserColorColumn.toggle(isolated:isolated) } } else { laserColorColumn.close() }
    }
    /// Pen: turns it on and opens its column; again closes the column and turns it off.
    @objc func penAction(_ sender:NSButton) {
        // On: one click turns it off. Off: on, with its styles open.
        // While it is the board's, a click makes it write on the camera picture too.
        if laser.mode?.isPen == true, !(penForBoard && isOn(.camera)) { penColumn.close(); laser.set(nil) }
        else {
            penForBoard = false
            laser.set(.pen(laser.penStyle))
            if !penColumn.open { penColumn.toggle(isolated:isolated) }
        }
        syncLaserButton()
    }
    @objc func penStyleAction(_ sender:NSButton) {
        guard let style = PenStyle(rawValue:sender.tag) else { return }
        laser.penStyle = style
        if !isolated { UserDefaults.standard.set(style.rawValue,forKey:"PenStyle") }
        penForBoard = false; laser.set(.pen(style))
        // Its inks open beside it; the other styles' close.
        for (row,s) in zip(penColorRows,PenStyle.allCases) { if s == style { row.toggle(isolated:isolated) } else { row.close() } }
        syncLaserButton()
    }
    @objc func laserColorAction(_ sender:NSButton) {
        laser.choose(sender.tag,for:.laser); saveInks()
        laser.set(.laser)
        syncLaserButton()
    }
    @objc func penColorAction(_ sender:NSButton) {
        guard let style = sender.identifier.flatMap({ Int($0.rawValue) }).flatMap(PenStyle.init(rawValue:)) else { return }
        laser.choose(sender.tag,for:.pen(style)); saveInks()
        laser.penStyle = style
        penForBoard = false; laser.set(.pen(style))
        syncLaserButton()
    }
    func saveInks() { if !isolated { UserDefaults.standard.set(laser.colorOrder,forKey:"TwoInks") } }
    /// The eraser: one place of writing is erased at once; several offer a choice. A second click brings it back.
    @objc func clearInkAction(_ sender:NSButton) {
        if laser.canUndoErase { laser.undoErase(); syncLaserButton(); return }
        guard laser.count > 0 else { return }
        let places = laser.places
        if places.count > 1 {
            let menu = NSMenu()
            func add(_ title:String,_ only:Set<Laser.Place>?) {
                let item = NSMenuItem(title:title,action:#selector(eraseChoice(_:)),keyEquivalent:"")
                item.target = self; item.representedObject = only.map { Array($0) } as Any
                menu.addItem(item)
            }
            if places.contains(.video) { add("Writing on the video",[.video]) }
            let boards = places.filter { if case .board = $0 { return true }; return false }, here = Laser.Place.board(wall.current)
            if board.on, boards.contains(here) { add(boards.count > 1 ? "Writing on this chalkboard" : "Writing on the chalkboard",[here]) }
            if boards.count > 1 || !boards.isEmpty && !(board.on && boards.contains(here)) { add(boards.count > 1 ? "Writing on all chalkboards" : "Writing on the chalkboard",Set(boards)) }
            if let last = laser.lastWindowPlace {
                let pages = places.filter { if case .page = $0 { return true }; return false }
                if pages.contains(last) { add("Writing on this page of the PDF",[last]); if pages.count > 1 { add("Writing in the whole PDF",Set(pages)) } }
                else { add(last == .desktop ? "Writing on the desktop" : "Writing on the last window",[last]) }
            }
            add("All writing",nil)
            NSApp.activate(ignoringOtherApps:true)
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height+4),in:sender)
            return
        }
        let asked = isolated ? Self.eraseAskLimit : UserDefaults.standard.integer(forKey:"EraseConfirmed")
        if asked < Self.eraseAskLimit {
            NSApp.activate(ignoringOtherApps:true)
            let a = NSAlert()
            a.messageText = "Erase all writing?"
            a.informativeText = "Click the eraser again right after to bring it back."
            a.addButton(withTitle:"Erase"); a.addButton(withTitle:"Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(asked+1,forKey:"EraseConfirmed")
        }
        laser.erase()
        syncLaserButton()
    }
    @objc func eraseChoice(_ item:NSMenuItem) {
        laser.erase((item.representedObject as? [Laser.Place]).map(Set.init))
        syncLaserButton()
    }
    static let eraseAskLimit = 3
}
