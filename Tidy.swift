import Foundation

/// Makes handwriting a little easier to read without making it anybody else's. When a stroke is finished its jitter is
/// smoothed out, and if it looks like a letter, a digit or a sign it knows, it is drawn some of the way towards that: the
/// known shape is first bent to the size, the slant and the width it was written in, so only what strays from it is mended.
/// What is written the same way again and again counts more than the known shape: that is the hand's own style. A stroke that
/// is unlike everything known, or that could be two different things, is only smoothed.
struct Tidy {
    static let points = 48
    /// How far towards the letter at most, and how far any point may go, in shares of the letter's size.
    static let pull: CGFloat = 0.42, most: CGFloat = 0.07
    /// How unlike a known shape a stroke may be, on average, in shares of its size, and how much nearer than the next one.
    static let near: CGFloat = 0.075, clearly: CGFloat = 1.18
    /// Sizes that can be letters, in points.
    static let letters: ClosedRange<CGFloat> = 9...260

    /// What the hand makes of each letter, as it was written: the average of its shapes, each set to one size.
    private(set) var own = [String:(shape:[CGPoint],times:Int)]()
    private(set) var last: (name:String,off:CGFloat)?

    /// The stroke, mended; as many points as before.
    mutating func mend(_ p:[CGPoint]) -> [CGPoint] {
        last = nil
        guard p.count >= 5 else { return p }
        let box = Self.box(p), size = max(box.width,box.height)
        guard size > 4 else { return p }
        let calm = Self.smooth(p,by:min(3.2,0.022*size))
        guard Self.letters.contains(size) else { return calm }
        // A line is only made straighter.
        let long = Self.length(calm)
        if let a = calm.first, let b = calm.last {
            let chord = hypot(b.x-a.x,b.y-a.y)
            if chord > 0.94*long {
                let vx = b.x-a.x, vy = b.y-a.y
                let bent = calm.map { (q:CGPoint) -> CGFloat in let x = q.x-a.x, y = q.y-a.y; return abs(x*vy-y*vx)/max(1,chord) }.max() ?? 0
                guard bent < 0.07*chord else { return calm }
                return calm.map { (q:CGPoint) -> CGPoint in
                    let t: CGFloat = ((q.x-a.x)*vx+(q.y-a.y)*vy)/max(1,chord*chord), on = CGPoint(x:a.x+vx*t,y:a.y+vy*t)
                    return CGPoint(x:q.x+(on.x-q.x)*0.55,y:q.y+(on.y-q.y)*0.55)
                }
            }
        }
        // Whole words in one stroke are too long to be one letter.
        guard long < 7.5*size else { return calm }
        let q = Self.resample(calm,Self.points)
        guard let (name,shape,off) = Self.known(q,size) else { return calm }
        last = (name,off)
        var aim = shape
        // The same letter as this hand has written it before.
        if let mine = own[name], mine.times >= 2, let fit = Self.fitted(mine.shape,to:q), Self.apart(fit,q)/size < Self.near {
            let w = min(0.7,0.2*CGFloat(mine.times))
            aim = zip(aim,fit).map { CGPoint(x:$0.x+($1.x-$0.x)*w,y:$0.y+($1.y-$0.y)*w) }
        }
        remember(name,q,size)
        // How sure it is: all the way where it is very like it, less and less the farther it is.
        let sure = min(1,max(0,(Self.near-off)/(Self.near*0.55)))
        guard sure > 0 else { return calm }
        // Each point towards its part of the letter; neighbours go together, so nothing new is bent.
        let part = Self.matched(q,aim)
        var move = zip(q,part).map { CGPoint(x:$1.x-$0.x,y:$1.y-$0.y) }
        move = Self.blur(move,2.6)
        let cap = Self.most*size
        move = move.map { d in
            let l = hypot(d.x,d.y)*Self.pull*sure, k = l > 0 ? cap*tanh(l/cap)/hypot(d.x,d.y) : 0
            return CGPoint(x:d.x*k,y:d.y*k)
        }
        return Self.carry(calm,move)
    }
    private mutating func remember(_ name:String,_ q:[CGPoint],_ size:CGFloat) {
        let c = Self.middle(q), one = q.map { CGPoint(x:($0.x-c.x)/size,y:($0.y-c.y)/size) }
        guard let old = own[name] else { own[name] = (one,1); return }
        let k = 1/CGFloat(min(8,old.times+1))
        own[name] = (zip(old.shape,one).map { CGPoint(x:$0.x+($1.x-$0.x)*k,y:$0.y+($1.y-$0.y)*k) },old.times+1)
    }

    // MARK: smoothing
    /// Takes the tremble out of a line and leaves its corners and its ends.
    static func smooth(_ p:[CGPoint],by s:CGFloat) -> [CGPoint] {
        guard p.count >= 5, s > 0.05 else { return p }
        let at = lengths(p), all = at[at.count-1]
        guard all > 6*s else { return p }
        // Evenly spaced first: a slow hand leaves many points where it trembles.
        let step = max(0.5,s*0.6), n = min(1200,max(8,Int(all/step))), even = resample(p,n+1)
        let gap = all/CGFloat(n), soft = blurred(even,s/gap)
        var move = [CGPoint](); move.reserveCapacity(even.count)
        let r = max(1,Int((2.6*s/gap).rounded()))
        for i in even.indices {
            // At a corner the smoothed line would cut it off.
            let a = soft[max(0,i-r)], b = soft[i], c = soft[min(soft.count-1,i+r)]
            let u = CGPoint(x:b.x-a.x,y:b.y-a.y), v = CGPoint(x:c.x-b.x,y:c.y-b.y), l = hypot(u.x,u.y)*hypot(v.x,v.y)
            let cosine = l > 0 ? (u.x*v.x+u.y*v.y)/l : 1
            let keep = min(1,max(0,(cosine-0.25)/0.45)), end = min(1,CGFloat(min(i,even.count-1-i))/CGFloat(2*r))
            let w = keep*end
            move.append(CGPoint(x:(soft[i].x-even[i].x)*w,y:(soft[i].y-even[i].y)*w))
        }
        return carry(p,move)
    }
    private static func blurred(_ p:[CGPoint],_ s:CGFloat) -> [CGPoint] { blur(p,s) }
    /// A Gaussian average along the points; at the ends of what there is.
    static func blur(_ p:[CGPoint],_ s:CGFloat) -> [CGPoint] {
        guard s > 0.1, p.count > 2 else { return p }
        let r = max(1,Int((2.6*s).rounded(.up))), w = (-r...r).map { exp(-CGFloat($0*$0)/(2*s*s)) }
        return p.indices.map { i in
            // As far to one side as to the other, so an end does not creep inwards.
            let m = min(r,i,p.count-1-i)
            var x: CGFloat = 0, y: CGFloat = 0, sum: CGFloat = 0
            for k in -m...m { let a = w[k+r]; x += p[i+k].x*a; y += p[i+k].y*a; sum += a }
            return CGPoint(x:x/sum,y:y/sum)
        }
    }
    /// Moves given at even distances along a line, carried over to its own points.
    static func carry(_ p:[CGPoint],_ move:[CGPoint]) -> [CGPoint] {
        let at = lengths(p), all = max(1e-6,at[at.count-1]), n = CGFloat(move.count-1)
        return p.indices.map { i in
            let u = at[i]/all*n, k = min(move.count-2,max(0,Int(u))), t = u-CGFloat(k), a = move[k], b = move[k+1]
            return CGPoint(x:p[i].x+a.x+(b.x-a.x)*t,y:p[i].y+a.y+(b.y-a.y)*t)
        }
    }

    // MARK: recognition
    /// The known shape a stroke is most like, set to the way it was written, and how far off it is.
    static func known(_ q:[CGPoint],_ size:CGFloat) -> (name:String,shape:[CGPoint],off:CGFloat)? {
        var best: (String,[CGPoint],CGFloat)?, second = CGFloat.infinity
        for (name,shape) in shapes {
            guard let fit = fitted(shape,to:q) else { continue }
            let off = apart(fit,q)/size
            if best == nil || off < best!.2 {
                if let b = best, b.0 != name { second = min(second,b.2) }
                best = (name,fit,off)
            } else if name != best!.0 { second = min(second,off) }
        }
        guard let b = best, b.2 < near, second > b.2*clearly || b.2 < 0.018 else { return nil }
        return b
    }
    /// A shape moved, stretched, slanted and turned a little so that it comes as near to a stroke as it can; nil where it
    /// would have to be bent too much to be the same letter.
    static func fitted(_ s:[CGPoint],to q:[CGPoint]) -> [CGPoint]? {
        let n = CGFloat(s.count), a = middle(s), b = middle(q)
        var xx: CGFloat = 1e-9, xy: CGFloat = 0, yy: CGFloat = 1e-9, ux: CGFloat = 0, uy: CGFloat = 0, vx: CGFloat = 0, vy: CGFloat = 0
        for (p,r) in zip(s,q) {
            let x = p.x-a.x, y = p.y-a.y, u = r.x-b.x, v = r.y-b.y
            xx += x*x; xy += x*y; yy += y*y; ux += u*x; uy += u*y; vx += v*x; vy += v*y
        }
        // A little stiffness towards plain scaling keeps flat strokes from being sheared at will.
        let even = (ux+vy)/(xx+yy), stiff = 0.06*(xx+yy)/2
        xx += stiff; yy += stiff; ux += stiff*even; vy += stiff*even
        let d = xx*yy-xy*xy
        guard d > 1e-12*n else { return nil }
        let m11 = (ux*yy-uy*xy)/d, m12 = (uy*xx-ux*xy)/d, m21 = (vx*yy-vy*xy)/d, m22 = (vy*xx-vx*xy)/d
        // How wide, how high, turned and slanted it has become.
        let wide = hypot(m11,m21), turn = atan2(m21,m11), high = (m11*m22-m12*m21)/max(1e-9,wide), slant = (m11*m12+m21*m22)/max(1e-9,wide*wide)
        guard wide > 0, high > 0, wide/high > 0.42, wide/high < 2.4, abs(turn) < 0.42, abs(slant)*wide/high < 0.85 else { return nil }
        return s.map { p in let x = p.x-a.x, y = p.y-a.y; return CGPoint(x:b.x+m11*x+m12*y,y:b.y+m21*x+m22*y) }
    }
    static func apart(_ a:[CGPoint],_ b:[CGPoint]) -> CGFloat { zip(a,b).map { hypot($0.x-$1.x,$0.y-$1.y) }.reduce(0,+)/CGFloat(max(1,a.count)) }
    /// For every point of a stroke its counterpart on the letter: a hand is not as quick in every part of it.
    static func matched(_ q:[CGPoint],_ s:[CGPoint]) -> [CGPoint] {
        let n = q.count, w = 6, far = CGFloat.infinity
        var cost = [CGFloat](repeating:far,count:n*n), from = [Int8](repeating:0,count:n*n)
        for i in 0..<n { for j in max(0,i-w)...min(n-1,i+w) {
            let d = pow(q[i].x-s[j].x,2)+pow(q[i].y-s[j].y,2)
            if i == 0 && j == 0 { cost[0] = d; continue }
            let a = i > 0 && j > 0 ? cost[(i-1)*n+j-1] : far, b = i > 0 ? cost[(i-1)*n+j] : far, c = j > 0 ? cost[i*n+j-1] : far, least = min(a,b,c)
            cost[i*n+j] = least+d; from[i*n+j] = least == a ? 0 : least == b ? 1 : 2
        } }
        var sum = [CGPoint](repeating:.zero,count:n), count = [CGFloat](repeating:0,count:n), i = n-1, j = n-1
        while true {
            sum[i].x += s[j].x; sum[i].y += s[j].y; count[i] += 1
            if i == 0 && j == 0 { break }
            switch from[i*n+j] { case 0: i -= 1; j -= 1; case 1: i -= 1; default: j -= 1 }
            i = max(0,i); j = max(0,j)
        }
        return zip(sum,count).map { CGPoint(x:$0.x/max(1,$1),y:$0.y/max(1,$1)) }
    }

    // MARK: measuring
    static func lengths(_ p:[CGPoint]) -> [CGFloat] {
        var at: [CGFloat] = [0]; at.reserveCapacity(p.count)
        for i in 1..<max(1,p.count) { at.append(at[i-1]+hypot(p[i].x-p[i-1].x,p[i].y-p[i-1].y)) }
        return at
    }
    static func length(_ p:[CGPoint]) -> CGFloat { lengths(p).last ?? 0 }
    static func middle(_ p:[CGPoint]) -> CGPoint { let n = CGFloat(max(1,p.count)); return CGPoint(x:p.map(\.x).reduce(0,+)/n,y:p.map(\.y).reduce(0,+)/n) }
    static func box(_ p:[CGPoint]) -> CGRect {
        guard let a = p.first else { return .zero }
        var x0 = a.x, x1 = a.x, y0 = a.y, y1 = a.y
        for q in p { x0 = min(x0,q.x); x1 = max(x1,q.x); y0 = min(y0,q.y); y1 = max(y1,q.y) }
        return CGRect(x:x0,y:y0,width:x1-x0,height:y1-y0)
    }
    static func resample(_ p:[CGPoint],_ n:Int) -> [CGPoint] {
        let at = lengths(p), all = at[at.count-1]
        guard all > 0, n > 1 else { return Array(repeating:p.first ?? .zero,count:n) }
        var out = [CGPoint](), k = 0; out.reserveCapacity(n)
        for i in 0..<n {
            let d = all*CGFloat(i)/CGFloat(n-1)
            while k < p.count-2, at[k+1] < d { k += 1 }
            let l = at[k+1]-at[k], t = l > 0 ? min(1,max(0,(d-at[k])/l)) : 0
            out.append(CGPoint(x:p[k].x+(p[k+1].x-p[k].x)*t,y:p[k].y+(p[k+1].y-p[k].y)*t))
        }
        return out
    }

    // MARK: the letters
    /// Letters, digits and signs that are written in one go, y down, as the points a hand passes; a `nil` between two points
    /// is a corner. The same name may have several ways of being written.
    private static let written: [(String,[(CGFloat,CGFloat)?])] = [
        ("0",[(0.50,0),(0.15,0.18),(0,0.52),(0.16,0.86),(0.48,1),(0.82,0.84),(0.96,0.48),(0.82,0.14),(0.50,0)]),
        ("0",[(0.50,0),(0.84,0.16),(0.98,0.50),(0.82,0.86),(0.48,1),(0.14,0.84),(0,0.50),(0.16,0.14),(0.50,0)]),
        ("0",[(0.80,0.12),(0.45,0),(0.12,0.20),(0,0.54),(0.18,0.88),(0.52,1),(0.86,0.80),(0.96,0.44),(0.80,0.12)]),
        ("1",[(0,0.30),(0.36,0),nil,(0.36,1)]),
        ("2",[(0.04,0.24),(0.22,0.04),(0.50,0),(0.74,0.12),(0.76,0.36),(0.52,0.64),(0.02,1),nil,(0.86,1)]),
        ("2",[(0.04,0.22),(0.24,0.03),(0.54,0),(0.76,0.16),(0.70,0.44),(0.40,0.76),(0.14,0.98),(0.06,0.90),(0.24,0.84),(0.54,0.96),(0.90,0.94)]),
        ("3",[(0.04,0.12),(0.32,0),(0.62,0.08),(0.66,0.28),(0.46,0.45),(0.24,0.48),nil,(0.52,0.50),(0.76,0.66),(0.70,0.90),(0.38,1),(0,0.90)]),
        ("4",[(0.42,0),(0.26,0.32),(0,0.66),nil,(0.84,0.66)]),
        ("5",[(0.76,0),(0.12,0.02),nil,(0.06,0.44),nil,(0.36,0.36),(0.70,0.50),(0.74,0.78),(0.44,0.99),(0,0.92)]),
        ("5",[(0.10,0),(0.04,0.42),nil,(0.36,0.34),(0.70,0.50),(0.74,0.78),(0.44,0.99),(0,0.92)]),
        ("6",[(0.66,0),(0.32,0.18),(0.06,0.52),(0.04,0.82),(0.30,1),(0.60,0.92),(0.68,0.70),(0.48,0.54),(0.20,0.62),(0.05,0.80)]),
        ("7",[(0,0.04),(0.74,0),nil,(0.46,0.46),(0.26,1)]),
        ("8",[(0.68,0.12),(0.40,0),(0.12,0.12),(0.16,0.34),(0.46,0.50),(0.72,0.72),(0.60,0.94),(0.34,1),(0.08,0.86),(0.14,0.64),(0.44,0.46),(0.68,0.26),(0.68,0.12)]),
        ("8",[(0.40,0),(0.10,0.14),(0.18,0.36),(0.46,0.50),(0.74,0.74),(0.40,1),(0.06,0.76),(0.30,0.50),(0.62,0.34),(0.70,0.14),(0.40,0)]),
        ("9",[(0.66,0.14),(0.38,0),(0.08,0.12),(0.04,0.36),(0.28,0.50),(0.56,0.38),(0.68,0.12),nil,(0.62,0.52),(0.50,1)]),
        ("9",[(0.66,0.14),(0.38,0),(0.08,0.12),(0.04,0.36),(0.28,0.50),(0.56,0.38),(0.68,0.12),nil,(0.66,0.62),(0.46,0.98),(0.08,0.92)]),
        ("a",[(0.80,0.12),(0.44,0),(0.10,0.24),(0,0.62),(0.20,0.96),(0.52,0.86),(0.78,0.46),(0.82,0.08),nil,(0.80,0.66),(0.88,0.94),(1.08,0.90)]),
        ("a",[(0.80,0.12),(0.44,0),(0.10,0.24),(0,0.62),(0.20,0.98),(0.52,0.86),(0.80,0.40),nil,(0.84,1)]),
        ("b",[(0,0),(0,1),nil,(0.06,0.66),(0.30,0.50),(0.54,0.60),(0.58,0.82),(0.34,1),(0.02,0.94)]),
        ("c",[(0.80,0.14),(0.48,0),(0.14,0.20),(0,0.54),(0.16,0.88),(0.48,1),(0.84,0.86)]),
        ("d",[(0.56,0.58),(0.30,0.48),(0.06,0.62),(0,0.82),(0.18,1),(0.44,0.88),(0.60,0.54),(0.64,0),nil,(0.64,0.80),(0.76,1)]),
        ("d",[(0.56,0.58),(0.30,0.48),(0.06,0.62),(0,0.82),(0.18,1),(0.44,0.88),(0.60,0.54),(0.62,0),nil,(0.62,1)]),
        ("e",[(0.06,0.54),(0.50,0.48),(0.82,0.30),(0.66,0.04),(0.34,0.04),(0.06,0.32),(0.04,0.70),(0.32,1),(0.86,0.84)]),
        ("g",[(0.62,0.08),(0.34,0),(0.06,0.14),(0.04,0.38),(0.28,0.50),(0.54,0.38),(0.64,0.08),nil,(0.62,0.66),(0.46,0.98),(0.16,0.98),(0,0.84)]),
        ("h",[(0,0),(0,1),nil,(0.06,0.70),(0.26,0.50),(0.46,0.58),(0.50,1)]),
        ("j",[(0.42,0),(0.42,0.74),(0.28,0.98),(0,0.90)]),
        ("m",[(0,0.04),(0,1),nil,(0.10,0.34),(0.34,0.02),(0.54,0.24),(0.54,1),nil,(0.64,0.34),(0.90,0.02),(1.10,0.24),(1.12,1)]),
        ("n",[(0,0.04),(0,1),nil,(0.12,0.36),(0.42,0.02),(0.70,0.18),(0.76,1)]),
        ("p",[(0,0),(0,1),nil,(0.02,0.20),(0.24,0.02),(0.50,0.10),(0.54,0.34),(0.30,0.52),(0.02,0.44)]),
        ("q",[(0.56,0.08),(0.30,0),(0.04,0.14),(0.02,0.36),(0.24,0.50),(0.50,0.36),(0.58,0.06),nil,(0.58,1)]),
        ("r",[(0,0.04),(0,1),nil,(0.12,0.40),(0.36,0.08),(0.66,0.10)]),
        ("s",[(0.70,0.10),(0.38,0),(0.08,0.12),(0.12,0.36),(0.44,0.50),(0.70,0.70),(0.58,0.94),(0.28,1),(0,0.88)]),
        ("u",[(0,0),(0.02,0.64),(0.26,0.98),(0.58,0.84),(0.78,0.40),(0.80,0),nil,(0.80,0.70),(0.94,0.98)]),
        ("u",[(0,0),(0.02,0.64),(0.36,1),(0.70,0.70),(0.76,0)]),
        ("v",[(0,0),(0.38,1),nil,(0.76,0)]),
        ("w",[(0,0),(0.24,1),nil,(0.50,0.24),nil,(0.76,1),nil,(1.02,0)]),
        ("w",[(0,0),(0.06,0.74),(0.28,1),(0.48,0.72),(0.52,0.16),nil,(0.58,0.74),(0.80,1),(1.00,0.72),(1.02,0)]),
        ("y",[(0,0),(0.06,0.34),(0.28,0.50),(0.54,0.36),(0.62,0),nil,(0.60,0.66),(0.42,0.98),(0.08,0.92)]),
        ("z",[(0,0),(0.80,0),nil,(0,1),nil,(0.84,1)]),
        ("L",[(0,0),(0,1),nil,(0.60,1)]),
        ("M",[(0,1),(0.10,0),nil,(0.46,0.72),nil,(0.84,0),nil,(0.94,1)]),
        ("N",[(0,1),(0,0),nil,(0.70,1),nil,(0.70,0)]),
        ("alpha",[(0.96,0.06),(0.70,0.56),(0.36,0.98),(0.04,0.72),(0.06,0.26),(0.36,0.02),(0.64,0.36),(0.80,0.82),(1.04,0.94)]),
        ("gamma",[(0,0.08),(0.20,0),(0.36,0.26),(0.42,0.70),(0.30,1),(0.20,0.82),(0.40,0.44),(0.76,0)]),
        ("delta",[(0.62,0.06),(0.36,0),(0.20,0.14),(0.40,0.36),(0.62,0.62),(0.56,0.92),(0.28,1),(0.02,0.82),(0.08,0.54),(0.36,0.40)]),
        ("epsilon",[(0.72,0.10),(0.40,0),(0.10,0.14),(0.14,0.38),(0.46,0.46),nil,(0.12,0.54),(0,0.80),(0.28,1),(0.74,0.88)]),
        ("sigma",[(1.10,0.04),(0.50,0),(0.10,0.22),(0,0.60),(0.24,0.98),(0.62,0.92),(0.82,0.54),(0.64,0.12),(0.40,0.02)]),
        ("omega",[(0.16,0.06),(0,0.50),(0.14,0.96),(0.42,0.90),(0.54,0.40),(0.66,0.90),(0.94,0.96),(1.10,0.50),(0.92,0.04)]),
        ("partial",[(0.10,0.16),(0.36,0),(0.64,0.20),(0.68,0.60),(0.46,0.96),(0.16,0.98),(0.02,0.76),(0.20,0.50),(0.48,0.48),(0.68,0.62)]),
        ("infinity",[(1,0.50),(0.56,0.08),(0.08,0.20),(0,0.60),(0.40,0.96),(0.92,0.64),(1.32,0.14),(1.80,0.04),(2.04,0.44),(1.72,0.92),(1.24,0.74),(1,0.50)]),
        ("integral",[(0.62,0.06),(0.46,0),(0.34,0.16),(0.32,0.50),(0.28,0.86),(0.16,1),(0,0.93)]),
        ("root",[(0,0.62),(0.14,0.52),nil,(0.32,1),nil,(0.56,0),nil,(1.60,0)]),
        ("Sigma",[(0.76,0),(0,0),nil,(0.42,0.48),nil,(0,1),nil,(0.80,1)]),
        ("(",[(0.26,0),(0.05,0.28),(0,0.54),(0.08,0.78),(0.28,1)]),
        (")",[(0,0),(0.21,0.28),(0.26,0.54),(0.18,0.78),(0,1)]),
        ("~",[(0,0.70),(0.22,0.18),(0.46,0.36),(0.70,0.74),(0.94,0.50),(1.04,0.10)]),
    ]
    /// Rounded between the corners, and evenly spaced.
    static let shapes: [(name:String,points:[CGPoint])] = written.map { name,p in (name,resample(rounded(p),points)) }
    private static func rounded(_ p:[(CGFloat,CGFloat)?]) -> [CGPoint] {
        var pieces = [[CGPoint]](), piece = [CGPoint]()
        for q in p {
            if let q { piece.append(CGPoint(x:q.0,y:q.1)) } else if let l = piece.last { pieces.append(piece); piece = [l] }
        }
        pieces.append(piece)
        return pieces.flatMap { c -> [CGPoint] in
            guard c.count > 2 else { return c }
            var out = [CGPoint]()
            for i in 0..<c.count-1 {
                let a = c[max(0,i-1)], b = c[i], d = c[i+1], e = c[min(c.count-1,i+2)]
                for k in 0..<10 {
                    let t = CGFloat(k)/10, t2 = t*t, t3 = t2*t
                    func mix(_ a:CGFloat,_ b:CGFloat,_ d:CGFloat,_ e:CGFloat) -> CGFloat {
                        let one: CGFloat = 2*b+(d-a)*t, two: CGFloat = 2*a-5*b+4*d-e, three: CGFloat = 3*b-a-3*d+e
                        return 0.5*(one+two*t2+three*t3)
                    }
                    out.append(CGPoint(x:mix(a.x,b.x,d.x,e.x),y:mix(a.y,b.y,d.y,e.y)))
                }
            }
            return out+[c[c.count-1]]
        }
    }
}
