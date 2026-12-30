import Foundation

/// A clean shape for a hand-drawn stroke, only when the intent is clear. Every returned shape
/// lies within `limit` of the drawn line, as a fraction of the drawing's diagonal; a straight line may then be
/// turned about its start onto a clock direction.
enum InkShape: Equatable {
    case line(CGPoint,CGPoint), arrow(CGPoint,CGPoint), circle(CGPoint,CGFloat), rectangle([CGPoint]), polygon([CGPoint]), closed([CGPoint])

    static func length(_ p:[CGPoint]) -> CGFloat { zip(p,p.dropFirst()).reduce(0) { $0+hypot($1.1.x-$1.0.x,$1.1.y-$1.0.y) } }
    static func resample(_ p:[CGPoint],_ n:Int) -> [CGPoint] {
        guard let first = p.first, let last = p.last, n > 1 else { return p }
        let step = length(p)/CGFloat(n-1)
        guard step > 0 else { return Array(repeating:first,count:n) }
        var out = [first], walked: CGFloat = 0
        for (a,b) in zip(p,p.dropFirst()) {
            let d = hypot(b.x-a.x,b.y-a.y)
            guard d > 0 else { continue }
            while out.count < n, walked+d >= step*CGFloat(out.count)-1e-9 {
                let t = (step*CGFloat(out.count)-walked)/d
                out.append(CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t))
            }
            walked += d
        }
        while out.count < n { out.append(last) }
        return out
    }
    static func distance(_ p:CGPoint,_ a:CGPoint,_ b:CGPoint) -> CGFloat {
        let vx = b.x-a.x, vy = b.y-a.y, q = vx*vx+vy*vy
        let t = q == 0 ? 0 : min(1,max(0,((p.x-a.x)*vx+(p.y-a.y)*vy)/q))
        return hypot(p.x-a.x-vx*t,p.y-a.y-vy*t)
    }
    private static func toOutline(_ p:CGPoint,_ v:[CGPoint]) -> CGFloat {
        v.indices.map { distance(p,v[$0],v[($0+1)%v.count]) }.min() ?? .infinity
    }
    /// Indices of the points needed to stay within `tolerance` (Douglas–Peucker).
    private static func simplify(_ p:[CGPoint],_ tolerance:CGFloat) -> [Int] {
        var keep: Set<Int> = [0,p.count-1], open = [(0,p.count-1)]
        while let (i,j) = open.popLast() {
            var worst = tolerance, at = -1
            for q in (i+1)..<max(i+1,j) {
                let d = distance(p[q],p[i],p[j])
                if d > worst { worst = d; at = q }
            }
            if at >= 0 { keep.insert(at); open.append((i,at)); open.append((at,j)) }
        }
        return keep.sorted()
    }

    /// An erasing scribble: five passes (four reversals) of a quick back-and-forth motion along one axis.
    struct Box {
        let center: CGPoint, angle: CGFloat, half: CGSize
        func contains(_ p:CGPoint,slack:CGFloat) -> Bool {
            let dx = p.x-center.x, dy = p.y-center.y
            let u = dx*cos(angle)+dy*sin(angle), v = -dx*sin(angle)+dy*cos(angle)
            return abs(u) <= half.width+slack && abs(v) <= half.height+slack
        }
    }
    static func scribble(_ raw:[CGPoint]) -> Box? {
        guard raw.count >= 8 else { return nil }
        let p = resample(raw,120), n = CGFloat(p.count)
        let mx = p.map(\.x).reduce(0,+)/n, my = p.map(\.y).reduce(0,+)/n
        var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
        for q in p { xx += (q.x-mx)*(q.x-mx); yy += (q.y-my)*(q.y-my); xy += (q.x-mx)*(q.y-my) }
        let angle = 0.5*atan2(2*xy,xx-yy), c = cos(angle), s = sin(angle)
        let u = p.map { ($0.x-mx)*c+($0.y-my)*s }, v = p.map { -($0.x-mx)*s+($0.y-my)*c }
        let span = u.max()!-u.min()!
        guard span >= 25 else { return nil }
        // Reversals along that axis, each at least 30% of its span.
        let h = 0.3*span
        var turns = 0, d: CGFloat = 0, ref = u[0]
        for x in u {
            if d >= 0 && x > ref || d <= 0 && x < ref {
                if d == 0 && abs(x-ref) > h { d = x > ref ? 1 : -1 }
                if d != 0 { ref = x }
            } else if d != 0 && abs(x-ref) > h { turns += 1; d = -d; ref = x }
            else if d == 0 && abs(x-ref) > h { d = x > ref ? 1 : -1; ref = x }
        }
        var du: CGFloat = 0, dv: CGFloat = 0
        for i in 1..<p.count { du += abs(u[i]-u[i-1]); dv += abs(v[i]-v[i-1]) }
        guard turns >= 4, du >= 2.5*dv else { return nil }
        let cu = (u.max()!+u.min()!)/2, cv = (v.max()!+v.min()!)/2
        return Box(center:CGPoint(x:mx+cu*c-cv*s,y:my+cu*s+cv*c),angle:angle,
                   half:CGSize(width:span/2,height:(v.max()!-v.min()!)/2))
    }

    /// tan 6°: how far from level or plumb a line or side may lean and still be set straight.
    static let axisSlope: CGFloat = 0.105
    /// A figure turns once; handwriting turns back and forth far more.
    static let wiggleLimit: CGFloat = 1.3
    /// The preferred directions of a straight line: the N-th roots of unity, 12 as on a clock unless chosen otherwise, and
    /// always level and plumb. A line may go any way, but one of these is much easier to hit.
    static let directionChoices = [3,4,5,6,7,8,9,10,12,15,16,20]
    static var directions = 12 { didSet { preferred = lines(directions) } }
    private static var preferred = lines(12)
    /// The slants of a line, from 0 to π, that belong to N directions.
    static func lines(_ n:Int) -> [CGFloat] {
        var out = [CGFloat]()
        for a in (0..<n).map({ 2*CGFloat.pi*CGFloat($0)/CGFloat(n) })+[0,CGFloat.pi/2] {
            var r = a.truncatingRemainder(dividingBy:CGFloat.pi)
            if r > CGFloat.pi-1e-9 { r = 0 }
            if !out.contains(where:{ abs($0-r) < 1e-9 }) { out.append(r) }
        }
        return out.sorted()
    }
    /// How far from a preferred direction a line is still turned onto it: 7°, but no more than a third of the way to the next.
    static let snapShare: CGFloat = 0.34
    static var snapMost = 7*CGFloat.pi/180
    /// How likely it is that a line this far from a preferred direction was meant to have it. Near one it is nearly sure and
    /// farther away less and less; any other direction is possible, only less probable. `braking`, from 0 to 1, is how much the
    /// pen slowed down towards its end: a hand that brakes aims at a point, and then the line ends where it does. Level and
    /// plumb are meant twice as often as the others.
    static func meant(_ off:CGFloat,room:CGFloat,hold:Double = 0,braking:CGFloat = 0,level:Bool = false) -> CGFloat {
        // The most obvious figure, after a long rest, does not ask how the pen came there.
        let longest = hold >= holdObvious, b = longest ? 0 : min(1,max(0,braking))
        let spread = min(snapMost,snapShare*room)/2.6*(longest ? 3 : eager(hold))
        let odds = 29.4*(1-b)*(1-b)*(1-b)*(level && b > 0 ? 2 : 1)*exp(-pow(off/spread,2)/2)
        return odds/(1+odds)
    }
    /// The preferred direction a line takes, if it was more likely meant than not.
    static func aim(_ angle:CGFloat,_ hold:Double = 0,braking:CGFloat = 0) -> CGFloat? {
        let pi = CGFloat.pi, all = preferred, n = all.count
        var a = angle.truncatingRemainder(dividingBy:pi); if a < 0 { a += pi }
        func far(_ x:CGFloat,_ y:CGFloat) -> CGFloat { let d = abs(x-y); return min(d,pi-d) }
        guard let i = all.indices.min(by:{ far(all[$0],a) < far(all[$1],a) }) else { return nil }
        var d = a-all[i]; if d > pi/2 { d -= pi }; if d < -pi/2 { d += pi }
        // The room to the neighbour on the side where the line leans.
        let next = d >= 0 ? all[(i+1)%n]-all[i] : all[i]-all[(i+n-1)%n], room = next <= 0 ? next+pi : next
        let level = all[i] < 1e-9 || abs(all[i]-pi/2) < 1e-9
        return abs(d) <= 0.48*room && meant(abs(d),room:room,hold:hold,braking:braking,level:level) >= 0.5 ? angle-d : nil
    }
    /// Holding the pen still at the end: from 3 s the likeliest figure is taken with a wider tolerance,
    /// from 5 s the most obvious one: a straight segment, a circle, or a level rectangle through the held point.
    /// The figure already appears while the button is held, once the pen has rested for `holdSnap`.
    static var holdSnap = 0.7, holdLikely = 3.0, holdObvious = 5.0
    /// How much more likely a figure is after resting this long: from 1 at the first moment to 2 at 3 s.
    static func eager(_ hold:Double) -> CGFloat { 1+CGFloat(min(1,max(0,(hold-holdSnap)/(holdLikely-holdSnap)))) }
    /// Resting a little longer on a segment that already shows puts an arrowhead at the held end.
    static var holdArrow = 0.9
    static func recognize(_ raw:[CGPoint],limit:CGFloat = 0.04,slowStart:Bool = false,slowEnd:Bool = false,hold:Double = 0,braking:CGFloat = 0) -> InkShape? {
        guard raw.count >= 3 else { return nil }
        // A deliberate start and finish makes a figure a little more likely; so does a held pen, more the longer.
        let more = eager(hold), limit = limit*(slowStart && slowEnd ? 1.3 : 1)*more
        if hold >= holdObvious, let obvious = obvious(raw,hold) { return obvious }
        let count = 96, p = resample(raw,count), whole = length(resample(raw,25))
        let xs = p.map(\.x), ys = p.map(\.y)
        let size = hypot(xs.max()!-xs.min()!,ys.max()!-ys.min()!), slack = limit*size
        guard size >= 40 else { return nil }
        let a = p[0], b = p[count-1], gap = hypot(b.x-a.x,b.y-a.y)
        let straight: CGFloat = (slowStart && slowEnd ? 0.95 : 0.97)-0.07*(more-1)
        if gap > straight*whole {
            let u = a
            var v = b
            // Near a preferred direction: keep the start, turn the end onto it.
            if let nearest = aim(atan2(b.y-a.y,b.x-a.x),hold,braking:braking) { v = CGPoint(x:a.x+gap*cos(nearest),y:a.y+gap*sin(nearest)) }
            // Straight enough is judged by the stroke itself, before it is turned.
            return p.allSatisfy { distance($0,a,b) <= slack } ? .line(u,v) : nil
        }
        guard gap <= 2*slack, whole >= 2*size else { return nil }
        // Close the gap by moving both ends half way, less and less along the stroke.
        let q: [CGPoint] = (0..<count-1).map { i in
            let t = CGFloat(i)/CGFloat(count-1)-0.5
            return CGPoint(x:p[i].x-(b.x-a.x)*t,y:p[i].y-(b.y-a.y)*t)
        }
        let n = q.count
        func at(_ v:[CGPoint],_ i:Int) -> CGPoint { v[((i%v.count)+v.count)%v.count] }
        var area: CGFloat = 0
        for i in 0..<n { area += (q[i].x*at(q,i+1).y-at(q,i+1).x*q[i].y)/2 }
        guard abs(area) >= 0.08*size*size else { return nil }
        // Calm the hand's jitter, then require one simple loop: a single full turn.
        let calm: [CGPoint] = (0..<n).map { i in
            let l = at(q,i-1), r = at(q,i+1)
            return CGPoint(x:(l.x+2*q[i].x+r.x)/4,y:(l.y+2*q[i].y+r.y)/4)
        }
        let heading: [CGFloat] = (0..<n).map { i in
            let l = at(calm,i-3), r = at(calm,i+3)
            return atan2(r.y-l.y,r.x-l.x)
        }
        func wrap(_ x:CGFloat,_ period:CGFloat) -> CGFloat { x-(x/period).rounded()*period }
        let turn = (0..<n).map { wrap(heading[($0+1)%n]-heading[$0],2*CGFloat.pi) }
        let full = 2*CGFloat.pi, turned = abs(turn.reduce(0,+))
        guard abs(turned-full) <= 0.3 else { return nil }
        // Handwriting wiggles: back-and-forth turning that a drawn figure does not have. Leave it as written.
        let wiggle = turn.map(abs).reduce(0,+)
        guard wiggle <= Self.wiggleLimit*full else { return nil }
        let c = CGPoint(x:q.map(\.x).reduce(0,+)/CGFloat(n),y:q.map(\.y).reduce(0,+)/CGFloat(n))
        let radii = q.map { hypot($0.x-c.x,$0.y-c.y) }
        let radius = radii.reduce(0,+)/CGFloat(n)

        // Corners: start at the point farthest from the centre, then drop any that lie on their neighbours' line.
        let k = radii.indices.max { radii[$0] < radii[$1] } ?? 0
        let ring = Array(q[k...]+q[..<k]), turns = Array(turn[k...]+turn[..<k])
        var ids = Array(simplify(ring+[ring[0]],slack).dropLast())
        while ids.count > 3 {
            let off = ids.indices.map { distance(ring[ids[$0]],ring[ids[($0+ids.count-1)%ids.count]],ring[ids[($0+1)%ids.count]]) }
            let i = off.indices.min { off[$0] < off[$1] }!
            if off[i] > slack { break }
            ids.remove(at:i)
        }
        // A circle is a little more likely when the drawing began slowly. It becomes the true circle nearest the
        // drawn line that passes the stroke's start and end.
        let round = slack*(slowStart ? 1.4 : 1)
        func circle() -> InkShape {
            let f = circleFit(p)
            return .circle(f.centre,f.radius)
        }
        if slowStart, p.allSatisfy({ abs(hypot($0.x-c.x,$0.y-c.y)-radius) <= round }) { return circle() }
        if (3...8).contains(ids.count), let shape = corners(ring,ids,turns,p,size:size,slack:slack,level:hold >= holdLikely) { return shape }
        if p.allSatisfy({ abs(hypot($0.x-c.x,$0.y-c.y)-radius) <= round }) { return circle() }
        return .closed(q)
    }

    /// The most obvious figure for a long hold: a segment if the stroke runs mostly one way, otherwise a closed
    /// figure: a level rectangle whose edge passes through the held end point, or a circle through start and end.
    static func obvious(_ raw:[CGPoint],_ hold:Double = holdObvious) -> InkShape? {
        let p = resample(raw,96), whole = length(p)
        guard let a = p.first, let b = p.last, whole > 20 else { return nil }
        let xs = p.map(\.x), ys = p.map(\.y)
        let box = CGRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!)
        let gap = hypot(b.x-a.x,b.y-a.y)
        if gap > 0.8*whole {
            var v = b
            if let nearest = aim(atan2(b.y-a.y,b.x-a.x),hold) { v = CGPoint(x:a.x+gap*cos(nearest),y:a.y+gap*sin(nearest)) }
            return .line(a,v)
        }
        guard gap < 0.45*max(box.width,box.height), box.width > 10, box.height > 10 else { return nil }
        // How much of its box the loop fills: a rectangle nearly all of it (a rough one over 82%), a circle about π/4 (78.5%).
        var area: CGFloat = 0
        for i in p.indices { let u = p[i], v = p[(i+1)%p.count]; area += u.x*v.y-v.x*u.y }
        let fill = abs(area)/2/(box.width*box.height)
        if fill > 0.82 {
            var r = box
            // The edge nearest the held point moves onto it.
            let d = [abs(b.x-r.minX),abs(b.x-r.maxX),abs(b.y-r.minY),abs(b.y-r.maxY)], k = d.firstIndex(of:d.min()!)!
            switch k {
            case 0: r = CGRect(x:b.x,y:r.minY,width:r.maxX-b.x,height:r.height)
            case 1: r = CGRect(x:r.minX,y:r.minY,width:b.x-r.minX,height:r.height)
            case 2: r = CGRect(x:r.minX,y:b.y,width:r.width,height:r.maxY-b.y)
            default: r = CGRect(x:r.minX,y:r.minY,width:r.width,height:b.y-r.minY)
            }
            return .rectangle([CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.minX,y:r.maxY)])
        }
        let f = circleFit(p)
        return .circle(f.centre,f.radius)
    }
    /// The true circle nearest the drawn line (least squares, L2) that meets the stroke's start and end.
    /// It passes exactly through both when that costs little. When the ends lie at different distances from the
    /// middle no near circle meets both, so it passes half way between them instead of jumping far away.
    static func circleFit(_ p:[CGPoint]) -> (centre:CGPoint,radius:CGFloat) {
        let a = p[0], b = p[p.count-1], n = CGFloat(p.count), m = CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)
        let c0 = CGPoint(x:p.map(\.x).reduce(0,+)/n,y:p.map(\.y).reduce(0,+)/n)
        func off(_ c:CGPoint,_ r:CGFloat) -> CGFloat { p.map { abs(hypot($0.x-c.x,$0.y-c.y)-r) }.reduce(0,+)/n }
        /// Gauss–Newton for the centre; the radius always reaches `via`. With `along`, the centre stays on that line.
        func fit(_ start:CGPoint,via:CGPoint,along u:CGPoint?) -> CGPoint {
            var c = start
            for _ in 0..<20 {
                let q = CGPoint(x:via.x-c.x,y:via.y-c.y), r = max(1e-6,hypot(q.x,q.y))
                var xx: CGFloat = 1e-6, yy: CGFloat = 1e-6, xy: CGFloat = 0, gx: CGFloat = 0, gy: CGFloat = 0
                for s in p {
                    let v = CGPoint(x:s.x-c.x,y:s.y-c.y), d = max(1e-6,hypot(v.x,v.y)), e = d-r
                    let jx = q.x/r-v.x/d, jy = q.y/r-v.y/d
                    xx += jx*jx; yy += jy*jy; xy += jx*jy; gx += jx*e; gy += jy*e
                }
                var step: CGPoint
                if let u {
                    let t = -(gx*u.x+gy*u.y)/max(1e-9,xx*u.x*u.x+2*xy*u.x*u.y+yy*u.y*u.y)
                    step = CGPoint(x:u.x*t,y:u.y*t)
                } else {
                    let det = xx*yy-xy*xy
                    guard abs(det) > 1e-12 else { break }
                    step = CGPoint(x:-(yy*gx-xy*gy)/det,y:-(xx*gy-xy*gx)/det)
                }
                let l = hypot(step.x,step.y), most = 0.3*r
                if l > most { step.x *= most/l; step.y *= most/l }
                c.x += step.x; c.y += step.y
                if l < 1e-4 { break }
            }
            return c
        }
        let near = fit(c0,via:m,along:nil), nearR = hypot(m.x-near.x,m.y-near.y)
        let d = CGPoint(x:b.x-a.x,y:b.y-a.y), l = hypot(d.x,d.y)
        guard l > 1e-6 else { return (near,nearR) }
        let u = CGPoint(x:-d.y/l,y:d.x/l), t = (near.x-m.x)*u.x+(near.y-m.y)*u.y
        let both = fit(CGPoint(x:m.x+u.x*t,y:m.y+u.y*t),via:a,along:u), bothR = hypot(a.x-both.x,a.y-both.y)
        return off(both,bothR) <= off(near,nearR)+0.02*nearR ? (both,bothR) : (near,nearR)
    }
    private static func corners(_ ring:[CGPoint],_ ids:[Int],_ turns:[CGFloat],_ drawn:[CGPoint],size:CGFloat,slack:CGFloat,level:Bool = false) -> InkShape? {
        let n = ring.count, m = ids.count, v = ids.map { ring[$0] }
        // Real corners take nearly all of the turning; a round shape spreads it out.
        var near: CGFloat = 0
        for i in 0..<n where ids.contains(where:{ min((i-$0+n)%n,($0-i+n)%n) <= 4 }) { near += turns[i] }
        guard abs(near) > 1.76*CGFloat.pi else { return nil }
        let angles: [CGFloat] = (0..<m).map { i in
            let l = v[(i+m-1)%m], o = v[i], r = v[(i+1)%m]
            let dot = (l.x-o.x)*(r.x-o.x)+(l.y-o.y)*(r.y-o.y)
            let lengths = hypot(l.x-o.x,l.y-o.y)*hypot(r.x-o.x,r.y-o.y)
            return acos(max(-1,min(1,dot/lengths)))*180/CGFloat.pi
        }
        guard angles.allSatisfy({ $0 > 25 && $0 < 150 }),
              (0..<m).allSatisfy({ hypot(v[($0+1)%m].x-v[$0].x,v[($0+1)%m].y-v[$0].y) > 0.12*size }) else { return nil }
        // Fit each side to its own points, away from the corners, and meet neighbouring sides.
        struct Side { var x, y, angle: CGFloat }
        let sides: [Side] = (0..<m).map { i in
            let s = ids[i], e = i+1 < m ? ids[i+1] : ids[0]+n, cut = max(1,(e-s)/6)
            var pts = s+cut <= e-cut ? (s+cut...e-cut).map { ring[$0%n] } : []
            if pts.count < 2 { pts = [ring[s%n],ring[e%n]] }
            let k = CGFloat(pts.count), mx = pts.map(\.x).reduce(0,+)/k, my = pts.map(\.y).reduce(0,+)/k
            var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
            for q in pts { xx += (q.x-mx)*(q.x-mx); yy += (q.y-my)*(q.y-my); xy += (q.x-mx)*(q.y-my) }
            // A side within about 6° of horizontal or vertical becomes exactly that.
            var angle = 0.5*atan2(2*xy,xx-yy)
            let quarter = CGFloat.pi/2, nearest = (angle/quarter).rounded()*quarter
            // Only after a hold: a quick polygon keeps its own slant.
            if level, abs(angle-nearest) <= atan(axisSlope) { angle = nearest }
            return Side(x:mx,y:my,angle:angle)
        }
        func vertices(_ s:[Side]) -> [CGPoint]? {
            var out = [CGPoint]()
            for i in 0..<m {
                let l = s[(i+m-1)%m], r = s[i], d = sin(r.angle-l.angle)
                guard abs(d) >= 0.2 else { return nil }
                let t = ((r.x-l.x)*sin(r.angle)-(r.y-l.y)*cos(r.angle))/d
                out.append(CGPoint(x:l.x+t*cos(l.angle),y:l.y+t*sin(l.angle)))
            }
            let fits = drawn.allSatisfy { toOutline($0,out) <= slack } && out.allSatisfy { toOutline($0,ring) <= slack }
            return fits ? out : nil
        }
        if m == 4, angles.allSatisfy({ abs($0-90) < 12 }) {
            let right = CGFloat.pi/2
            func fold(_ x:CGFloat) -> CGFloat { x-(x/right).rounded()*right }
            let tilt = fold(sides[0].angle+sides.map { fold($0.angle-sides[0].angle) }.reduce(0,+)/4)
            // Nearly level rectangles become level, if that still stays close enough.
            // Only after a hold: a quick rectangle keeps its own slant.
            let tries: [CGFloat] = level && abs(tilt) < 4*CGFloat.pi/180 ? [0,tilt] : [tilt]
            for t in tries {
                let square = sides.map { Side(x:$0.x,y:$0.y,angle:t+(($0.angle-t)/right).rounded()*right) }
                if let out = vertices(square) { return .rectangle(out) }
            }
        }
        return vertices(sides).map { .polygon($0) }
    }
}
