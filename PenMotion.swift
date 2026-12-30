import Foundation

/// Where to show the pen in each picture of the display. The trackpad reports 60 to 125 places a second, unevenly, and the
/// display shows up to 120 pictures at its own times: showing simply the last place makes the pen stand still in one
/// picture and take a double step in the next. So the pen is shown a constant moment behind the hand, on the smooth curve
/// through the reported places: just far enough that the next report is always there in time.
struct PenMotion {
    private var seen = [(t:Double,p:CGPoint)]()
    /// The usual time between two reports, how late they arrive, and how far behind the hand the pen is shown.
    private(set) var interval = 1.0/90, late = 0.004
    /// Longer than this without a report is a rest, not a movement.
    static let rest = 0.04, keep = 8
    var behind: Double { min(0.028,interval+late) }

    mutating func reset() { seen = [] }
    /// A place reported by the hand's device.
    mutating func add(_ p:CGPoint,at t:Double,arrived now:Double) {
        // The latest of the recent ones counts, and is forgotten slowly.
        late = min(0.014,max(now-t,late+(max(0.001,now-t)-late)*0.02))
        if let l = seen.last {
            if t <= l.t { seen[seen.count-1].p = p; return }
            let dt = t-l.t
            if hypot(p.x-l.p.x,p.y-l.p.y) > 300 { seen = [] }
            // After a rest the movement starts now, not when the last one ended.
            else if dt > Self.rest { seen = [(t-interval,l.p)] }
            else { interval += (max(0.004,dt)-interval)*0.1 }
        }
        seen.append((t,p))
        if seen.count > Self.keep { seen.removeFirst(seen.count-Self.keep) }
    }
    var last: CGPoint? { seen.last?.p }
    /// The place for the picture shown at time `now`.
    func place(at now:Double) -> CGPoint? {
        guard let l = seen.last else { return nil }
        let t = now-behind
        guard t < l.t, let i = seen.lastIndex(where:{ $0.t <= t }), i+1 < seen.count else { return t >= l.t ? l.p : seen[0].p }
        // Catmull–Rom between two reports, for uneven times.
        let a = seen[i], b = seen[i+1], h = b.t-a.t, u = (t-a.t)/h
        func slope(_ k:Int) -> CGPoint {
            guard k > 0, k+1 < seen.count else {
                let m = max(0,min(seen.count-2,k == 0 ? 0 : k-1)), d = seen[m+1].t-seen[m].t
                return CGPoint(x:(seen[m+1].p.x-seen[m].p.x)/CGFloat(d),y:(seen[m+1].p.y-seen[m].p.y)/CGFloat(d))
            }
            let d = CGFloat(seen[k+1].t-seen[k-1].t)
            return CGPoint(x:(seen[k+1].p.x-seen[k-1].p.x)/d,y:(seen[k+1].p.y-seen[k-1].p.y)/d)
        }
        let s = slope(i), e = slope(i+1)
        let a0 = CGFloat((1+2*u)*(1-u)*(1-u)), a1 = CGFloat(u*(1-u)*(1-u)*h), b0 = CGFloat(u*u*(3-2*u)), b1 = CGFloat(u*u*(u-1)*h)
        return CGPoint(x:a0*a.p.x+a1*s.x+b0*b.p.x+b1*e.x,y:a0*a.p.y+a1*s.y+b0*b.p.y+b1*e.y)
    }
    /// Still on the way to its last place.
    func moving(at now:Double) -> Bool { seen.last.map { now-behind < $0.t+0.01 } ?? false }
}
