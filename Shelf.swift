import AppKit

/// Something from the ledge that is not in its place: in the hand, let go, or on its way back. In shares of the board.
struct LedgeThing {
    var x: Soft, y: Soft, turn: Soft
    /// How long it looks: in the hand it points at whoever looks, on the ledge it lies along it.
    var long = Soft(1,pace:7)
    /// It stays where it was let go until then.
    var rests: Double?
    var home = false
    var moving: Bool { rests != nil || x.moving || y.moving || turn.moving || long.moving }
}
/// The stick of chalk in the hand. It leans as it does when one writes: held at a slant, it lags behind the hand a little, and
/// stands up steeper while it is off the board.
struct ChalkHand {
    static let slant: CGFloat = 0.90
    private(set) var turn = Soft(0.90,pace:12), offX = Soft(0,pace:9), offY = Soft(0,pace:9)
    /// Where its tip was last, y up, how quick it was, in points a second, and when it was last moved.
    private(set) var tip = CGPoint.zero, speed = CGPoint.zero, at = -1e9
    private var last: CGPoint?
    var moving: Bool { turn.moving || offX.moving || offY.moving }
    /// Taken from the ledge: lying flat, its tip this far from the pointer.
    mutating func take(_ d:CGPoint?) {
        last = nil; speed = .zero
        if let d { turn.put(0); offX.put(d.x); offY.put(d.y); offX.goal = 0; offY.goal = 0 } else { turn.put(Self.slant); offX.put(0); offY.put(0) }
    }
    mutating func drop() { last = nil; speed = .zero }
    mutating func move(_ p:CGPoint,_ now:Double,writing:Bool,width:CGFloat) {
        let dt = now-at
        if let q = last, dt > 0.0005, dt < 0.2 {
            let k = CGFloat(1-exp(-dt/0.045))
            speed.x += ((p.x-q.x)/CGFloat(dt)-speed.x)*k; speed.y += ((p.y-q.y)/CGFloat(dt)-speed.y)*k
        } else if last == nil || dt >= 0.2 { speed = .zero }
        let u = max(200,width), lean = min(0.34,max(-0.34,speed.x/u*0.50)), dip = min(0.12,max(-0.12,speed.y/u*0.16))
        turn.goal = Self.slant+(writing ? 0 : 0.14)-lean+dip
        let d = min(0.05,max(0,dt))
        turn.step(d,fine:0.002); offX.step(d,fine:0.1); offY.step(d,fine:0.1)
        if dt > 0.0005 || last == nil { last = p; at = now }
        tip = CGPoint(x:p.x+offX.at,y:p.y+offY.at)
    }
    /// The hand rests.
    mutating func still(_ now:Double) { if now-at > 0.06 { speed = .zero } }
}

/// The things on the chalkboard's ledge can be used: a stick of chalk is taken by a click and put back by another; the eraser
/// wipes where it is dragged, and a click on it wipes the whole board, the next one brings it back.
extension App {
    /// A point of the screen in shares of the board, tilted or not.
    func boardPoint(_ m:CGPoint) -> CGPoint? {
        guard let s = source, var v = panePlace(.board) else { return nil }
        v.crop = CGRect(x:0,y:0,width:1,height:1)
        return v.picture(sourcePoint(m,screen:position(s.frame)))
    }
    /// The other way round, in source points.
    func boardSpot(_ p:CGPoint) -> CGPoint? {
        guard var v = panePlace(.board) else { return nil }
        v.crop = CGRect(x:0,y:0,width:1,height:1)
        return v.screen(p)
    }
    /// A line is as wide on a small board or page as on a large one. Only where one sees a whole board or page as a small
    /// picture of itself, all nine boards at once or the page in the corner, its writing is thinner, like all of it.
    /// How large the frame is, against one that takes most of the screen: so much wider or thinner are all lines in it.
    var inkShare: CGFloat {
        guard let s = source, let c = guide.screenCrop ?? framing?.crop else { return 1 }
        return min(1.25,max(0.2,max(c.width,c.height)/(0.85*max(s.frame.width,s.frame.height,1))))
    }
    func inkScale(_ v:VideoPlace?) -> CGFloat {
        guard let v else { return 1 }
        switch v.pane {
        case .camera: return 1
        case .slate(let n): return n >= 0 && wall.back.at > 0 ? wall.rect(n).width : 1
        case .page(_,let n):
            guard n >= 0, n != reader.deck.mainPage, let main = panePlace(.page(reader.id,reader.deck.mainPage)) else { return 1 }
            let share = v.scale/max(1e-6,main.scale)
            return share > 0.8 ? 1 : max(0.2,share)
        }
    }
    /// With the board's chalk in hand a line that begins just beside the board belongs to it, and shows only on it.
    func boardBeside(_ p:CGPoint) -> VideoPlace? {
        guard penForBoard, board.on, board.glide == nil, let b = panePlace(.board), b.box.insetBy(dx:-60*Self.uiScale,dy:-60*Self.uiScale).contains(p) else { return nil }
        return boardPlace(wall.current)
    }
    /// The board's metal frame, in source points.
    func boardEdge(_ v:VideoPlace) -> CGFloat {
        guard case .slate(let n) = v.pane else { return 0 }
        return CGFloat(BoardPicture.frame)*max(framing.crop.width,framing.crop.height)/1920*(n >= 0 ? wall.rect(n).width : 1)
    }
    /// The board's size in its own units, and how large what lies on it is.
    private var boardMeasure: (size:CGSize,trim:CGFloat)? {
        guard let crop = guide.screenCrop else { return nil }
        let whole = CGRect(origin:.zero,size:crop.size)
        return Renderer.boardSize(gpu.paneQuad(.board,in:whole).bounds,in:whole)
    }
    /// Where something of the ledge is, there or on its way, in shares of the board, a little larger than it looks.
    func shelfBox(_ i:BoardPicture.Item) -> CGRect? {
        guard let (s,trim) = boardMeasure else { return nil }
        var r = Renderer.itemBox(i,s,trim)
        if i == .eraser, let e = ledge[i] { r = r.offsetBy(dx:e.x.at-r.midX,dy:e.y.at-r.midY) }
        return r.insetBy(dx:-5*trim/s.width,dy:-5*trim/s.height)
    }
    func shelfItem(at m:CGPoint) -> BoardPicture.Item? {
        guard board.on, board.glide == nil, !wall.moving, !wall.overview, slab(at:m) == .board, let p = boardPoint(m) else { return nil }
        return BoardPicture.Item.allCases.first { shelfBox($0)?.contains(p) == true }
    }
    static let chalkInks: [BoardPicture.Item:Int] = [.cream:0,.rose:1]
    var chalkInHand: BoardPicture.Item? { laser.mode == .pen(.chalk) && !laser.lasso ? (laser.color(.pen(.chalk)) == 0 ? .cream : .rose) : nil }
    func useShelf(_ i:BoardPicture.Item) {
        if i == .lasso { setLasso(!laser.lasso); return }
        guard let ink = Self.chalkInks[i] else {
            if laser.canUndoErase { laser.undoErase() } else { laser.erase([.board(wall.current)]) }
            syncLaserButton(); return
        }
        let chalk = InkKind.pen(.chalk)
        if laser.mode == chalk, laser.color(chalk) == ink { laser.set(nil); return }
        laser.choose(ink,for:chalk); saveInks()
        laser.penStyle = .chalk
        if !isolated { UserDefaults.standard.set(PenStyle.chalk.rawValue,forKey:"PenStyle") }
        nibLooked = -1e9
        // It is lifted from where it lies.
        if let s = source, let (size,trim) = boardMeasure, laser.mode != chalk {
            let r = Renderer.itemBox(i,size,trim)
            if let q = boardSpot(CGPoint(x:r.minX+6*trim/size.width,y:r.midY)) {
                let screen = position(s.frame), m = NSEvent.mouseLocation, tip = CGPoint(x:screen.minX+q.x,y:screen.maxY-q.y)
                chalkHand.take(hypot(tip.x-m.x,tip.y-m.y) < 400 ? CGPoint(x:tip.x-m.x,y:tip.y-m.y) : nil)
            }
        }
        laser.set(chalk); penForBoard = true; syncLaserButton()
    }
    /// The lasso: one draws around what one means, and that is one group from then on, with the same handles as any other.
    func setLasso(_ on:Bool) {
        if on { laser.set(.pen(.ballpoint)); laser.lasso = true } else if laser.lasso { laser.set(nil) }
        laser.dropLasso(); syncShelf(); syncLaserButton(); pace(); dirty = true
    }
    static var eraserTime = 1.0
    /// The eraser is held down: it rubs where it lies, and after a second the whole board is wiped. A mere click does that no
    /// more, only brings back what has just been wiped.
    func stepEraser(_ now:Double) {
        guard let t = eraserDown else { return }
        guard let r = shelfRest(.eraser), board.on else { eraserDown = nil; return }
        if ledge[.eraser] == nil { ledge[.eraser] = LedgeThing(x:Soft(r.x,pace:26),y:Soft(r.y,pace:26),turn:Soft(0,pace:16)); startCameraLink(); pace() }
        let u = min(1,max(0,(now-t-0.15)/(Self.eraserTime-0.15))), done = now-t >= Self.eraserTime
        ledge[.eraser]?.home = false; ledge[.eraser]?.rests = nil
        ledge[.eraser]?.x.goal = r.x+(done ? 0 : CGFloat(sin(now*17)*0.010*u))
        dirty = true
        if done {
            eraserDown = nil; eraserDone = true; ledge[.eraser]?.home = true
            laser.erase([.board(wall.current)]); syncLaserButton()
        }
    }
    /// What is in a hand is not on the ledge. What leaves the hand goes back there by itself.
    func syncShelf() {
        var out = Set<BoardPicture.Item>()
        if let c = chalkInHand { out.insert(c) }
        if wiping != nil { out.insert(.eraser) }
        if laser.lasso { out.insert(.lasso) }
        guard gpu.taken != out else { return }
        let now = CACurrentMediaTime()
        for i in out.subtracting(gpu.taken) where i != .eraser { ledge[i] = nil }
        for i in gpu.taken.subtracting(out) where i != .eraser && i != .lasso && board.on && now-chalkHand.at < 4 && !(synthetic && !slowInTests) {
            // From the hand: its middle, up along the stick.
            let k = chalkPoints*BoardPicture.length/2, t = chalkHand.turn.at, m = CGPoint(x:chalkHand.tip.x+cos(t)*k,y:chalkHand.tip.y+sin(t)*k)
            guard let p = boardPoint(m), p.x > -0.05, p.x < 1.05, p.y > -0.05, p.y < 1.05 else { continue }
            var thing = LedgeThing(x:Soft(p.x,pace:7),y:Soft(p.y,pace:7),turn:Soft(t,pace:7))
            thing.long.put(BoardPicture.length/i.box.width); thing.long.goal = 1
            thing.home = true; ledge[i] = thing
        }
        gpu.taken = out; dirty = true; if !ledge.isEmpty { startCameraLink() }; pace()
    }
    /// Points on the screen for one of the board's units, for the chalk in the hand.
    var chalkPoints: CGFloat { max(0.60*Self.uiScale,1.1*(guide.screenCrop.map { max($0.width,$0.height) } ?? 1920)/1920) }
    /// 0 takes the eraser, 1 moves it, 2 lets go.
    func wipe(_ phase:Int,_ m:CGPoint) {
        guard let at = boardPoint(m) else { if phase == 2 { wiping = nil; syncShelf() }; return }
        if phase == 2 {
            stepLedge(CACurrentMediaTime()); wipeHere(CACurrentMediaTime(),last:true)
            wiping = nil
            // Where it was let go it stays a moment.
            if var e = ledge[.eraser] { e.rests = CACurrentMediaTime()+0.8; e.x.put(e.x.at); e.y.put(e.y.at); ledge[.eraser] = e }
            syncShelf(); syncLaserButton(); pace(); dirty = true
            return
        }
        if ledge[.eraser] == nil, let r = shelfRest(.eraser) { ledge[.eraser] = LedgeThing(x:Soft(r.x,pace:30),y:Soft(r.y,pace:30),turn:Soft(0,pace:10)) }
        ledge[.eraser]?.rests = nil; ledge[.eraser]?.home = false
        ledge[.eraser]?.x.pace = 30; ledge[.eraser]?.y.pace = 30
        ledge[.eraser]?.x.goal = at.x; ledge[.eraser]?.y.goal = at.y
        if wiping == nil { wiping = boardSpot(CGPoint(x:ledge[.eraser]?.x.at ?? at.x,y:ledge[.eraser]?.y.at ?? at.y)); wipeNext = 0 }
        syncShelf(); startCameraLink(); pace(); dirty = true
    }
    private func shelfRest(_ i:BoardPicture.Item) -> CGPoint? { boardMeasure.map { let r = Renderer.itemBox(i,$0.size,$0.trim); return CGPoint(x:r.midX,y:r.midY) } }
    /// Everything that is off the ledge, for a moment in time.
    func stepLedge(_ now:Double) {
        guard !ledge.isEmpty else { if !gpu.loose.isEmpty { gpu.loose = [:] }; return }
        let dt = min(0.05,max(0,now-ledgeStepped)); ledgeStepped = now
        if wiping != nil, let at = boardPoint(NSEvent.mouseLocation), !synthetic { ledge[.eraser]?.x.goal = at.x; ledge[.eraser]?.y.goal = at.y }
        for (i,t) in ledge {
            var t = t
            if let r = t.rests, now >= r { t.rests = nil; t.home = true; t.x.pace = 5.5; t.y.pace = 5.5 }
            if t.home, let r = shelfRest(i) { t.x.goal = r.x; t.y.goal = r.y; t.turn.goal = 0 }
            else if i == .eraser { t.turn.goal = wiping != nil ? min(0.16,max(-0.16,-t.x.speed*0.10)) : t.turn.goal }
            t.x.step(dt,fine:0.0004); t.y.step(dt,fine:0.0004); t.turn.step(dt,fine:0.002); t.long.step(dt,fine:0.004)
            ledge[i] = t.home && !t.moving || !board.on ? nil : t
        }
        let loose = ledge.filter { !gpu.taken.contains($0.key) || $0.key == .eraser }.mapValues { Renderer.Loose(at:CGPoint(x:$0.x.at,y:$0.y.at),turn:$0.turn.at,long:$0.long.at) }
        if gpu.loose != loose { gpu.loose = loose; dirty = true }
        wipeHere(now)
    }
    /// The board's writing goes where the eraser is seen to be. Cutting lines takes its time, so that waits for its turn: the
    /// eraser itself always moves smoothly.
    private func wipeHere(_ now:Double,last:Bool = false) {
        guard let from = wiping, last || now >= wipeNext, let e = ledge[.eraser], let p = boardSpot(CGPoint(x:e.x.at,y:e.y.at)), hypot(p.x-from.x,p.y-from.y) > 1.5 else { return }
        let unit = max(framing.crop.width,framing.crop.height)/1920, began = CACurrentMediaTime()
        laser.wipe(from,p,40*unit*(boardMeasure?.trim ?? 1),wall.current)
        wiping = p
        wipeNext = now+min(0.10,max(0.024,2.5*(CACurrentMediaTime()-began)))
    }
    /// Every tick: the sound of the chalk and of the eraser, and the hand at rest.
    func stepChalk(_ now:Double) {
        chalkHand.still(now)
        // The eraser rubs over the board, or to and fro where it lies.
        let felt = wiping != nil || eraserDown != nil, e = ledge[.eraser], wide = boardMeasure.map { $0.size.width/max(200,guide.screenCrop?.width ?? 1920) } ?? 1
        if felt, board.on, !synthetic, !isolated { chalkSound.ready(now) }
        chalkSound.rub(now,on:felt,felt ? hypot(e?.x.speed ?? 0,(e?.y.speed ?? 0)*0.5)*wide : 0)
        guard laser.mode == .pen(.chalk) else { chalkSound.hear(now,on:false,0); return }
        if board.on, !synthetic, !isolated { chalkSound.ready(now) }
        let writing = laser.drawing && laser.livePane?.isBoard == true
        chalkSound.hear(now,on:writing,hypot(chalkHand.speed.x,chalkHand.speed.y)/max(200,guide.screenCrop?.width ?? 1920))
    }
    @objc func tidyAction(_ item:NSMenuItem) {
        laser.tidies.toggle()
        if !isolated { UserDefaults.standard.set(laser.tidies,forKey:"Tidy") }
    }
    @objc func chalkSoundAction(_ item:NSMenuItem) {
        chalkSound.on.toggle()
        if !isolated { UserDefaults.standard.set(chalkSound.on,forKey:"ChalkSound") }
    }
    func setupBoardSurface(_ s:PaneSurface) {
        let whole = s.onGesture
        var item: BoardPicture.Item?
        s.onGesture = { [weak self] phase,d in
            guard let self else { return }
            let m = NSEvent.mouseLocation
            if phase == 0 { item = self.shelfItem(at:m); self.eraserDone = false; self.eraserDown = item == .eraser ? CACurrentMediaTime() : nil }
            else if phase == 2 || hypot(d.x,d.y) > 3, self.eraserDown != nil { self.eraserDown = nil; self.ledge[.eraser]?.home = true }
            guard let i = item else { whole?(phase,d); return }
            if i == .eraser, !self.eraserDone, self.wiping != nil || phase == 1 && hypot(d.x,d.y) > 3 { self.wipe(phase,m) }
        }
        s.onClick = { [weak self] m in
            guard let self, let i = item else { return }
            item = nil
            if i != .eraser { self.useShelf(i) }
            else if !self.eraserDone, self.laser.canUndoErase { self.laser.undoErase(); self.syncLaserButton() }
        }
    }
}
