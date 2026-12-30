import Foundation

/// The pages of a PDF as slides in their pane: the one being talked about, and beside it one to look back at. Everything is
/// in widths of the pane, y down. Pages keep their proportions; they glide from place to place.
struct Deck {
    /// The page that is presented; the one in the lower left corner; one more above that where there is room; and the
    /// presented one while another has taken its place for a moment, in the upper right corner. While one page is about to
    /// replace another both are there, half as large: the one that is to go, and the one that is to come.
    enum Role: Int { case main, corner, above, aside, old, new }
    struct Slot {
        var role: Role, leaving = false, rank: Double
        /// Its middle, its width, how much of it shows, and how much of what lies behind it is covered by its own paper.
        var x: Soft, y: Soft, w: Soft, alpha: Soft, back: Soft
        let aspect: CGFloat
        var box: CGRect { CGRect(x:x.at-w.at/2,y:y.at-w.at/aspect/2,width:w.at,height:w.at/aspect) }
        var moving: Bool { x.moving || y.moving || w.moving || alpha.moving || back.moving }
        /// On its way from one place to another, not only fading.
        var travelling: Bool { x.moving || y.moving || w.moving }
    }
    /// How many times as wide as high each page is, as far as it is shown.
    var aspects = [CGFloat]()
    private(set) var current = 0, swapped = false, pinned: Int?
    /// The page that is to come beside the presented one, and which of the two lies in front: the one last in the hand.
    private(set) var coming: Int?, front: Int?
    /// Which way one has turned last: on, or back.
    private var on = true
    /// Whether there is a second page at all.
    private(set) var second = true
    /// As wide as the pane instead of whole, and further enlarged by the hand.
    private(set) var wide = false, zoom: CGFloat = 1
    private var middle = CGPoint.zero
    /// How many times as high as wide the pane is.
    private(set) var ratio: CGFloat = 9.0/16
    /// How much of a part of a page is not plain paper (0 to 1).
    var busy: ((Int,CGRect)->CGFloat)?
    private(set) var slots = [Int:Slot]()
    private var held: (page:Int,x:CGFloat,y:CGFloat)?
    var still = false
    static let gap: CGFloat = 0.012, zooms: ClosedRange<CGFloat> = 1...5

    // MARK: which pages
    /// The page in the corner: the pinned one, else the one before. The first page needs none.
    var cornerPage: Int? {
        if let p = pinned, p != current, aspects.indices.contains(p) { return p }
        return second && current > 0 ? current-1 : nil
    }
    var mainPage: Int { swapped ? cornerPage ?? current : current }
    func roles() -> [(page:Int,role:Role)] {
        guard aspects.indices.contains(current) else { return [] }
        if let n = coming, n != current, aspects.indices.contains(n) { return [(current,.old),(n,.new)] }
        guard let c = cornerPage else { return [(current,.main)] }
        if swapped { return [(c,.main),(current,.aside)] }
        let before = current-1
        return [(current,.main),(c,.corner)]+(second && c != before && before >= 0 ? [(before,.above)] : [])
    }

    // MARK: where they lie
    /// The paper of a page that lies over writing covers it.
    static let cover: CGFloat = 1
    /// Each role's box, and how much its paper covers what is behind it. A role without room is left out.
    static func boxes(_ r:CGFloat,main a:CGFloat,corner c:CGFloat?,above b:CGFloat?,aside s:CGFloat?,scale z:CGFloat = 1,middle:CGPoint = .zero,busy:(CGRect)->CGFloat = { _ in 0 }) -> [Role:(box:CGRect,back:CGFloat)] {
        // Two upright pages in a lying pane are the two pages of an open book: as high as each other, the presented one at the right.
        if r < 1, a < 1, let n = c ?? s, n < 1, z <= 1.0001 {
            let h = min(r,(1-3*gap)/(a+n)), spare = (1-h*(a+n))/3, y = (r-h)/2
            return [.main:(CGRect(x:1-spare-h*a,y:y,width:h*a,height:h),1),(c != nil ? .corner : .aside):(CGRect(x:spare,y:y,width:h*n,height:h),0)]
        }
        let g = gap, mw = min(1,r*a)*z, mh = mw/a, free = CGSize(width:max(0,1-mw),height:max(0,r-mh))
        var out = [Role:(box:CGRect,back:CGFloat)]()
        let small = c ?? s, tall = free.height > free.width
        // The widest the small page can be in the room beside the large one, or below it.
        var cw: CGFloat = 0, up: CGFloat?
        if let n = small, mw <= 1.0001, mh <= r+0.0001 {
            // Beside an upright page the other one can be nearly as large: two pages of a book.
            // In a high pane two lying pages are as large as each other, one above the other, if there is room for that.
            let most = a < 1 ? 0.86 : tall && (free.height-2*g)*n >= 0.9*mw ? 1 : 0.62
            cw = tall ? min((free.height-2*g)*n,most*mw,1-2*g) : min(free.width-2*g,most*mw,0.8*r*n)
            // Beside a lying page in a wide pane it is a fifth larger than the room for it, and lies a little over the large one.
            if !tall, a >= 1, n >= 1, cw >= 0.10 { cw *= 1.2 }
            if let b, c != nil, !tall {
                let both = min(cw,(r-3*g)/(1/n+1/b))
                if both >= 0.12 { cw = both; up = both }
            }
        }
        let roomy = cw >= (tall ? 0.2 : 0.13)
        var m = CGRect(x:(1-mw)/2,y:(r-mh)/2,width:mw,height:mh)
        if mw > 1.0001 { m.origin.x = min(0,max(1-mw,middle.x-mw/2)) }
        if mh > r+0.0001 { m.origin.y = min(0,max(r-mh,middle.y-mh/2)) }
        if roomy, let n = small {
            // What is left over is shared out evenly.
            let ch = cw/n, spare = tall ? max(0,free.height-ch)/3 : max(0,free.width-cw)/3
            if tall { m.origin.y = c != nil ? spare : r-mh-spare } else { m.origin.x = c != nil ? 1-mw-spare : spare }
            let x = max(g,tall ? g : spare), y = max(g,tall ? spare : g), over: CGFloat = !tall && cw+g > free.width ? cover : 0
            if c != nil { out[.corner] = (CGRect(x:x,y:r-max(g,tall ? spare : g)-ch,width:cw,height:ch),over) }
            else { out[.aside] = (CGRect(x:1-x-cw,y:y,width:cw,height:ch),over) }
            if let b, let up { out[.above] = (CGRect(x:x,y:g,width:up,height:up/b),over) }
        } else if let n = small {
            func box(_ w:CGFloat) -> CGRect { c != nil ? CGRect(x:g,y:r-g-w/n,width:w,height:w/n) : CGRect(x:1-g-w,y:g,width:w,height:w/n) }
            func over(_ q:CGRect) -> CGFloat { busy(CGRect(x:(q.minX-m.minX)/m.width,y:(q.minY-m.minY)/m.height,width:q.width/m.width,height:q.height/m.height)) }
            // Over the large page: as large as the empty room there allows, else a little window with paper of its own.
            let whole = mw <= 1.0001 && mh <= r+0.0001, most = min(0.26,0.4*r*n)
            let fits = whole ? [1,0.88,0.77,0.66].map({ box(most*$0) }).first { over($0) < 0.012 } : nil
            out[c != nil ? .corner : .aside] = fits.map { ($0,0) } ?? (box(most*0.82),cover)
        }
        out[.main] = (m,1)
        return out
    }
    /// Two pages of which one is about to replace the other: each about half as large as alone, towards opposite corners, the
    /// later one of the document at the upper right, where pages come from.
    static func halves(_ r:CGFloat,old a:CGFloat,new b:CGFloat,later:Bool) -> [Role:(box:CGRect,back:CGFloat)] {
        let g = gap
        func size(_ a:CGFloat) -> CGSize {
            let whole = min(1,r*a), beside = min(0.5-1.5*g,(r-2*g)*a), stacked = min(0.8*whole,(r-3*g)/2*a), w = max(0.53*whole,beside,stacked)
            return CGSize(width:w,height:w/a)
        }
        let p = size(later ? a : b), q = size(later ? b : a), both = p.height+q.height+g
        // In a high pane they stand close to each other, not at its far ends.
        let edge = max(g,(r-both)/2)
        func low(_ s:CGSize) -> CGRect { CGRect(x:max(g,0.25-s.width/2),y:s.height > 0.7*r ? (r-s.height)/2 : r-edge-s.height,width:s.width,height:s.height) }
        func high(_ s:CGSize) -> CGRect { CGRect(x:min(1-g-s.width,0.75-s.width/2),y:s.height > 0.7*r ? (r-s.height)/2 : edge,width:s.width,height:s.height) }
        return [.old:(later ? low(size(a)) : high(size(a)),1),.new:(later ? high(size(b)) : low(size(b)),1)]
    }
    private func targets() -> [(page:Int,role:Role,box:CGRect,back:CGFloat)] {
        let who = roles()
        if let n = coming, who.count == 2, who[1].role == .new {
            let at = Self.halves(ratio,old:aspects[current],new:aspects[n],later:n > current)
            return who.compactMap { w in at[w.role].map { (w.page,w.role,$0.box,$0.back) } }
        }
        func aspect(_ r:Role) -> CGFloat? { who.first { $0.role == r }.map { aspects[$0.page] } }
        guard let a = aspect(.main) else { return [] }
        let main = mainPage, at = Self.boxes(ratio,main:a,corner:aspect(.corner),above:aspect(.above),aside:aspect(.aside),scale:scale,middle:middle) { busy?(main,$0) ?? 0 }
        return who.compactMap { w in at[w.role].map { (w.page,w.role,$0.box,$0.back) } }
    }
    private var scale: CGFloat { aspects.indices.contains(mainPage) ? zoom*(wide ? 1/min(1,ratio*aspects[mainPage]) : 1) : 1 }
    private func rank(_ r:Role,_ page:Int) -> Double { r == .old || r == .new ? (page == front ? 2 : 1) : [0,1,2,2][r.rawValue] }
    /// Sends every page to where it belongs. `from`: where a page that is new here comes from.
    private mutating func arrange(pace:Double = Soft.alone,from:[Int:CGRect] = [:],now:Bool = false) {
        let want = targets(), pages = Set(want.map(\.page)), put = now || still, small = max(0.12,want.first { $0.role == .corner }?.box.width ?? smallWidth)
        for (n,s) in slots where !pages.contains(n) {
            var s = s
            if !s.leaving {
                // Out of the pane, not fading: down to the left when one goes on, up to the right when one goes back.
                s.leaving = true; s.rank -= 0.5; s.back.put(1)
                // It is as small as the one in the corner when it gets there.
                let w = min(s.w.at*0.85,small), to = outside(CGSize(width:w,height:w/s.aspect),on ? .corner : .aside)
                s.x.goal = to.x; s.y.goal = to.y; s.w.goal = w; s.x.pace = pace; s.y.pace = pace; s.w.pace = pace
            }
            slots[n] = put ? nil : s
        }
        for t in want {
            var s: Slot
            if let old = slots[t.page] {
                s = old
                // On the way from place to place its paper is solid, so nothing shows through what is in motion.
                if !put, s.role != t.role || s.leaving { s.back.put(1) }
            } else {
                // It comes in from outside, growing on its way: from the upper right corner when one goes on, from the lower
                // left when one goes back.
                let w = min(t.box.width*0.72,small), a = aspects[t.page], c = outside(CGSize(width:w,height:w/a),on ? .aside : .corner)
                let b = from[t.page] ?? CGRect(x:c.x-w/2,y:c.y-w/a/2,width:w,height:w/a)
                s = Slot(role:t.role,rank:0,x:Soft(b.midX),y:Soft(b.midY),w:Soft(b.width),alpha:Soft(1),back:Soft(1),aspect:a)
            }
            s.role = t.role; s.leaving = false; s.rank = rank(t.role,t.page)
            s.alpha.goal = 1; s.alpha.pace = 9; s.back.goal = t.back; s.back.pace = 4
            if held?.page != t.page {
                s.x.goal = t.box.midX; s.y.goal = t.box.midY; s.w.goal = t.box.width
                s.x.pace = pace; s.y.pace = pace; s.w.pace = pace
            } else { s.rank = 3 }
            if put { s.x.put(s.x.goal); s.y.put(s.y.goal); s.w.put(s.w.goal); s.alpha.put(1); s.back.put(t.back) }
            slots[t.page] = s
        }
    }

    /// How wide the small page in the corner is, or would be.
    private var smallWidth: CGFloat {
        if let s = slots.values.first(where:{ $0.role == .corner && !$0.leaving }) { return max(0.12,s.w.goal) }
        guard aspects.indices.contains(current) else { return 0.26 }
        let a = aspects[current]
        return max(0.12,Self.boxes(ratio,main:a,corner:a,above:nil,aside:nil)[.corner]?.box.width ?? 0.26)
    }
    /// Where the middle of something is just out of sight beyond a corner of the pane: the lower left or the upper right one.
    private func outside(_ s:CGSize,_ corner:Role) -> CGPoint {
        corner == .corner ? CGPoint(x:-s.width/2-0.01,y:ratio+s.height/2*0.6) : CGPoint(x:1+s.width/2+0.01,y:-s.height/2*0.6)
    }

    // MARK: what the hand does
    mutating func open(_ a:[CGFloat],at n:Int = 0) {
        aspects = a; current = n; swapped = false; pinned = nil; coming = nil; front = nil; second = true; wide = false; zoom = 1; middle = .zero; slots = [:]; held = nil
        arrange(now:true)
    }
    /// The pages show more or less of their margins now.
    mutating func reshape(_ a:[CGFloat],now:Bool) {
        guard a.count == aspects.count, a != aspects else { return }
        aspects = a
        slots = slots.mapValues { s in s }
        var kept = [Int:Slot]()
        for (n,s) in slots { kept[n] = Slot(role:s.role,leaving:s.leaving,rank:s.rank,x:s.x,y:s.y,w:s.w,alpha:s.alpha,back:s.back,aspect:a[n]) }
        slots = kept
        arrange(now:now)
    }
    /// The pane has another shape: the pages lie anew in it, at once as long as they lie in the same manner. Where the new
    /// shape asks for another arrangement, as side by side instead of one above the other, they glide there.
    mutating func fit(_ r:CGFloat) {
        guard abs(r-ratio) > 1e-6, r.isFinite, r > 0 else { return }
        let k = r/ratio, most = 0.03+1.5*abs(k-1)
        if middle != .zero { middle.y *= k }
        ratio = r
        let want = targets(), there = slots.filter { !$0.value.leaving }
        let other = want.count != there.count || want.contains { t in
            guard let s = there[t.page] else { return true }
            return abs(s.x.goal-t.box.midX) > most || abs(s.w.goal-t.box.width) > most || abs(s.y.goal*k-t.box.midY) > most*r
        }
        let on = slots.contains { $0.value.travelling }
        if on || other { for n in slots.keys { slots[n]?.y.stretch(k) } }
        arrange(now:!on && !other)
    }
    /// What lies under a page may have changed: it was only just drawn.
    mutating func refresh() { arrange() }
    mutating func go(_ n:Int,from:CGRect? = nil,atEnd:Bool = false) {
        guard aspects.indices.contains(n), n != current || swapped || coming != nil else { return }
        if n != current { on = n > current } else if let c = coming { on = c < n }
        current = n; swapped = false; coming = nil; zoom = 1
        middle = CGPoint(x:0.5,y:atEnd ? 1e6 : -1e6)
        arrange(from:from.map { [n:$0] } ?? [:])
    }
    /// A page is to replace the presented one: first both are there, half as large. `go` to either of them ends that.
    mutating func offer(_ n:Int,from:CGRect? = nil) {
        guard aspects.indices.contains(n), n != current else { return }
        // Another one than before: the one before leaves the way it came.
        if let c = coming, c != n { on = c < current }
        coming = n; front = n; swapped = false; zoom = 1; middle = .zero
        arrange(from:from.map { [n:$0] } ?? [:])
    }
    /// The page in the corner and the large one change places for a moment, or back.
    mutating func swap() {
        guard cornerPage != nil, coming == nil else { return }
        swapped.toggle(); zoom = 1; middle = CGPoint(x:0.5,y:-1e6)
        arrange()
        // The one that becomes large passes in front.
        if !still { slots[mainPage]?.rank = 3 }
    }
    /// Keeps a page in the corner while one goes on, or lets it go.
    mutating func pin(_ n:Int?,from:CGRect? = nil) {
        guard n == nil || aspects.indices.contains(n!) else { return }
        coming = nil; pinned = n; if n != nil { second = true; swapped = false }
        arrange(from:n.flatMap { p in from.map { [p:$0] } } ?? [:])
    }
    /// The second page goes away, or comes back.
    mutating func setSecond(_ on:Bool) { coming = nil; second = on; if !on { pinned = nil; swapped = false }; self.on = !on; arrange(); self.on = true }
    mutating func setWide(_ on:Bool) { wide = on; zoom = 1; middle = CGPoint(x:0.5,y:-1e6); arrange() }
    /// Larger or smaller around a spot of the pane, which stays where it is.
    mutating func enlarge(to z:CGFloat,around p:CGPoint,soft:Bool = false) {
        guard coming == nil, let s = slots[mainPage] else { return }
        let was = CGRect(x:s.x.goal-s.w.goal/2,y:s.y.goal-s.w.goal/s.aspect/2,width:s.w.goal,height:s.w.goal/s.aspect), old = zoom
        zoom = min(Self.zooms.upperBound,max(Self.zooms.lowerBound,z))
        let k = zoom/old
        middle = CGPoint(x:p.x+(was.midX-p.x)*k,y:p.y+(was.midY-p.y)*k)
        arrange(pace:soft ? Soft.alone : 22)
        settleMiddle()
    }
    private mutating func settleMiddle() { if let s = slots[mainPage] { middle = CGPoint(x:s.x.goal,y:s.y.goal) } }
    /// Moves an enlarged page. Returns how far it could not go any more.
    mutating func scroll(_ dx:CGFloat,_ dy:CGFloat) -> CGPoint {
        guard coming == nil, var s = slots[mainPage] else { return CGPoint(x:dx,y:dy) }
        let w = s.w.goal, h = w/s.aspect
        var rest = CGPoint(x:dx,y:dy)
        if w > 1.0001 { let to = min(w/2,max(1-w/2,s.x.goal+dx)); rest.x = dx-(to-s.x.goal); s.x.put(to) }
        if h > ratio+0.0001 { let to = min(h/2,max(ratio-h/2,s.y.goal+dy)); rest.y = dy-(to-s.y.goal); s.y.put(to) }
        slots[mainPage] = s; middle = CGPoint(x:s.x.goal,y:s.y.goal)
        return rest
    }
    var overflows: (across:Bool,down:Bool) { slots[mainPage].map { ($0.w.goal > 1.0001,$0.w.goal/$0.aspect > ratio+0.0001) } ?? (false,false) }
    /// The front page at a point.
    func page(at p:CGPoint) -> Int? { order.reversed().first { slots[$0]?.leaving == false && slots[$0]?.box.contains(p) == true } }
    /// From the back to the front.
    var order: [Int] { slots.keys.sorted { a,b in let p = slots[a]!.rank, q = slots[b]!.rank; return p == q ? a < b : p < q } }
    /// The next page pulled in by its corner from the upper right: it is in the hand from where it peeped out. Let go near
    /// there it goes back, else it comes.
    mutating func pull(_ phase:Int,_ n:Int,_ box:CGRect,_ dx:CGFloat,_ dy:CGFloat) {
        guard aspects.indices.contains(n), coming == nil, zoom <= 1.0001 else { return }
        if phase == 0 {
            var s = Slot(role:.aside,leaving:false,rank:3,x:Soft(box.midX,pace:Soft.hand*2),y:Soft(box.midY,pace:Soft.hand*2),w:Soft(box.width,pace:Soft.hand),alpha:Soft(1),back:Soft(1),aspect:aspects[n])
            if let old = slots[n] { s.x.put(old.x.at); s.y.put(old.y.at) }
            slots[n] = s; held = (n,box.midX,box.midY); return
        }
        guard let h = held, h.page == n, var s = slots[n] else { return }
        let way = min(1,max(0,hypot(dx,dy)/0.6)), whole = min(1,ratio*s.aspect)
        if phase == 2 {
            held = nil
            if hypot(dx,dy) > 0.10, dx < 0 || dy > 0 { go(n); slots[n]?.rank = 3 } else { on = false; arrange(); on = true }
            return
        }
        s.x.goal = h.x+dx; s.y.goal = h.y+dy; s.w.goal = box.width+(0.8*whole-box.width)*way*way; s.rank = 3
        slots[n] = s
    }
    /// A small page in the hand: 0 takes it, 1 moves it, 2 lets go. It grows towards the middle; let go there, both it and the
    /// large one are shown half as large. Of those two, the one that is then moved to the middle, or once more, stays alone.
    /// Let go anywhere else it goes back.
    mutating func drag(_ phase:Int,_ n:Int,_ dx:CGFloat,_ dy:CGFloat) {
        if phase == 0 {
            if let s = slots[n], s.role != .main { held = (n,s.x.at,s.y.at); if coming != nil { front = n; slots[n]?.rank = 3 } }
            return
        }
        let all = targets()
        guard let h = held, h.page == n, var s = slots[n], let home = all.first(where:{ $0.page == n }) else { held = nil; return }
        let main = all.first { $0.role == .main }?.box, there = main.map { CGPoint(x:$0.midX,y:$0.midY) } ?? CGPoint(x:0.5,y:ratio/2)
        let x = h.x+dx, y = h.y+dy
        let far = hypot(home.box.midX-there.x,home.box.midY-there.y), left = hypot(x-there.x,y-there.y)
        let near = min(1,max(0,1-left/max(0.01,far)))
        if phase == 2 {
            held = nil; s.rank = 3; slots[n] = s
            if coming != nil { if near > 0.45 || hypot(dx,dy) > 0.16 { go(n) } else { arrange() } }
            else if near > 0.3 { if s.role == .aside { swap() } else { offer(n) } } else { arrange() }
            // The one that was in the hand stays in front on its way.
            slots[n]?.rank = 3
            return
        }
        s.x.goal = x; s.y.goal = y; s.w.goal = home.box.width*(1+(coming != nil ? 0.35 : 0.8)*near); s.back.goal = 1
        s.x.pace = Soft.hand*1.6; s.y.pace = Soft.hand*1.6; s.w.pace = Soft.hand; s.rank = 3
        slots[n] = s
    }
    var holding: Int? { held?.page }

    // MARK: every tick
    var moving: Bool { held != nil || slots.contains { $0.value.moving } }
    mutating func step(_ dt:Double) {
        for (n,s) in slots {
            var s = s
            s.x.step(dt,fine:0.0003); s.y.step(dt,fine:0.0003); s.w.step(dt,fine:0.0003); s.alpha.step(dt,fine:0.004)
            // Its paper stays solid until it has arrived.
            if !s.travelling { s.back.step(dt,fine:0.004) }
            if s.leaving, !s.travelling { slots[n] = nil; continue }
            if !s.travelling, held?.page != n, s.rank == 3 { s.rank = rank(s.role,n) }
            slots[n] = s
        }
    }
}
