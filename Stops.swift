import Foundation

/// What a part of the screen looks like row by row, and the natural places in it for the edge of the curtain: the gaps
/// between paragraphs, those between lines, and where a picture or a coloured box begins or ends. Each has a weight: the
/// higher the gap, and the more of its rows is the plain background, the more it draws the edge to itself.
struct ScreenRows {
    struct Stop: Equatable {
        var at: Int, worth: Double
        /// One of those that a click or a key goes to.
        var main = false
    }
    /// The commonest colour, from 0 to 1, and how much of each row has it.
    private(set) var back = SIMD3<Double>(1,1,1), share = [Double]()
    /// How far each row is from the usual background, how much changes along it, and its mean colour; all from 0 to 1.
    private(set) var ink = [Double](), detail = [Double](), mean = [SIMD3<Double>]()
    /// `pixel(x,y)` gives a colour from 0 to 255 for each channel, for `width` samples in each of `height` rows.
    init(width:Int,height:Int,pixel:(Int,Int)->SIMD3<Int32>) {
        guard width > 1, height > 0 else { return }
        // The background is what most of the area is made of: the commonest colour, averaged over everything close to it.
        var count = [Int:(n:Int,sum:SIMD3<Double>)]()
        for y in stride(from:0,to:height,by:3) { for x in stride(from:0,to:width,by:3) {
            let c = pixel(x,y), k = Int(c.x>>4)<<8 | Int(c.y>>4)<<4 | Int(c.z>>4), v = SIMD3<Double>(Double(c.x),Double(c.y),Double(c.z))
            let old = count[k] ?? (0,.zero)
            count[k] = (old.n+1,old.sum+v)
        } }
        guard let most = count.values.max(by:{ $0.n < $1.n }) else { return }
        let back = most.sum/Double(most.n)
        self.back = back/255
        share.reserveCapacity(height); ink.reserveCapacity(height); detail.reserveCapacity(height); mean.reserveCapacity(height)
        for y in 0..<height {
            var far = 0.0, change = 0.0, plain = 0, sum = SIMD3<Double>.zero, before: SIMD3<Double>?
            for x in 0..<width {
                let c = pixel(x,y), v = SIMD3<Double>(Double(c.x),Double(c.y),Double(c.z)), d = v-back
                let off = abs(d.x)+abs(d.y)+abs(d.z)
                far += min(1,off/300); if off < 30 { plain += 1 }
                if let b = before { let e = v-b; change += min(1,(abs(e.x)+abs(e.y)+abs(e.z))/200) }
                sum += v; before = v
            }
            share.append(Double(plain)/Double(width)); ink.append(far/Double(width)); detail.append(change/Double(width)); mean.append(sum/Double(width)/255)
        }
    }
    /// Handwriting over the screen counts like print.
    mutating func write(from a:Int,to b:Int) {
        guard b > a else { return }
        for y in max(0,a)..<max(0,min(ink.count,b)) { ink[y] = 1; detail[y] = 1; share[y] = 0 }
    }
    /// Rows with nothing in them: close to the background, or a plain colour of their own, as inside an empty box. What is
    /// the same in nearly all rows, like a sidebar, does not count.
    var quiet: [Bool] {
        func calm(_ v:[Double]) -> [Bool] {
            let s = v.sorted(), low = s[s.count/20], mid = s[s.count*6/10], high = s[s.count*9/10]
            let limit = low+max(0.0025,0.10*max(mid-low,(high-low)*0.4))
            return v.map { $0 <= limit }
        }
        guard ink.count > 20 else { return ink.map { _ in false } }
        let a = calm(ink), b = calm(detail)
        return ink.indices.map { b[$0] && (a[$0] || detail[$0] < 0.004) }
    }
    static let strip = 16
    /// All of them from the top down, as rows.
    func stops() -> [Stop] {
        let n = ink.count
        guard n > 4*Self.strip else { return [] }
        let quiet = self.quiet, most = Double(3*Self.strip)
        var gaps = [(from:Int,to:Int)](), start: Int?
        for y in 0...n {
            if y < n, quiet[y] { if start == nil { start = y } }
            else if let s = start { gaps.append((s,y)); start = nil }
        }
        // Above the first and below the last thing there is nothing to divide.
        var places = [Stop]()
        for g in gaps where g.from > 0 && g.to < n && g.to-g.from >= 3 {
            let high = Double(g.to-g.from), plain = share[g.from..<g.to].reduce(0,+)/high
            // The edge hangs in the middle, or, where the gap is very wide, close above what comes next.
            places.append(Stop(at:high > most ? g.to-Self.strip : (g.from+g.to)/2,worth:min(high,most)/most*(0.3+0.7*plain)))
        }
        // Where the colour of the whole row changes from one to the next: the edge of a picture, a box or a slide's title.
        var last: (at:Int,jump:Double)?
        func edge() { if let e = last, !places.contains(where:{ abs($0.at-e.at) < 8 }) { places.append(Stop(at:e.at,worth:min(0.5,0.33*e.jump))) }; last = nil }
        for y in Self.strip..<(n-Self.strip) {
            func side(_ r:Range<Int>) -> SIMD3<Double> { r.reduce(SIMD3<Double>.zero) { $0+mean[$1] }/Double(r.count) }
            let d = side(y..<y+4)-side(y-4..<y), jump = abs(d.x)+abs(d.y)+abs(d.z)
            guard jump > 0.25 else { continue }
            if let l = last, y-l.at < Self.strip { if l.jump < jump { last = (y,jump) } } else { edge(); last = (y,jump) }
        }
        edge()
        places.sort { $0.at < $1.at }
        // A click goes to the best of them, some way apart; gaps between lines count only where there is nothing much better.
        let best = places.map(\.worth).max() ?? 0, apart = max(Self.strip,n/16)
        for i in places.indices.sorted(by:{ places[$0].worth > places[$1].worth }) where places[i].worth >= 0.4*best {
            if !places.contains(where:{ $0.main && abs($0.at-places[i].at) < apart }) { places[i].main = true }
        }
        return places
    }
}

/// A height the curtain's edge is drawn to, and from how far.
struct CurtainStop: Equatable {
    var at: CGFloat, reach: CGFloat, main = false
    /// The weights as distances: a gap between paragraphs is felt from 30 points away, one between lines from a few.
    static func weighed(_ s:[ScreenRows.Stop],from top:CGFloat) -> [CurtainStop] {
        let best = s.map(\.worth).max() ?? 0
        return s.map { CurtainStop(at:top+CGFloat($0.at),reach:5+26*CGFloat(pow($0.worth/max(best,1e-6),0.8)*min(1,0.35+best)),main:$0.main) }
    }
    /// The stop whose pull is felt most at a height, or nil where none reaches.
    static func pull(_ y:CGFloat,_ stops:[CurtainStop]) -> CurtainStop? {
        stops.filter { abs($0.at-y) <= $0.reach }.min { abs($0.at-y)/$0.reach < abs($1.at-y)/$1.reach }
    }
}

/// The hand on the curtain. A quick hand is drawn to the natural heights; a slow one puts the edge exactly where it wants.
struct CurtainHand {
    private(set) var free = false
    private var caught: CurtainStop?
    private var at: (y:CGFloat,t:Double)?, slow: (y:CGFloat,t:Double)?, speed: CGFloat = 0
    static let fast: CGFloat = 170, calm: CGFloat = 70, enough: CGFloat = 5, patience = 0.45
    /// The hand would have the edge at `y` now: where it goes.
    mutating func move(_ y:CGFloat,_ now:Double,_ stops:[CurtainStop]) -> CGFloat {
        if let a = at, now > a.t {
            let dt = min(0.2,now-a.t), v = abs(y-a.y)/CGFloat(max(0.004,dt))
            speed += (v-speed)*CGFloat(1-exp(-dt/0.06))
        }
        at = (y,now)
        if speed > Self.fast { free = false; slow = nil }
        else if speed < Self.calm {
            // Every hand slows down as it arrives; only one that goes on slowly means it.
            if let s = slow { if abs(y-s.y) > Self.enough, now-s.t > Self.patience { free = true } } else { slow = (y,now) }
        }
        guard !free, let s = CurtainStop.pull(y,stops), speed >= Self.calm || s == caught else { caught = nil; return y }
        caught = s
        return s.at
    }
}
