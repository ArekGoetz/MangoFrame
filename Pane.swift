import AppKit
import MetalKit

/// What can lie in the frame besides the camera picture, and is moved in the same way.
enum PaneKind: Int, CaseIterable { case pdf, board }
/// The three pictures that share the frame, from below.
enum Slab: Int, CaseIterable { case pdf, board, camera }

/// The chalkboard or the PDF: its place, its way to the next one, how it comes and goes, and its window here.
final class Pane {
    let kind: PaneKind
    init(_ kind:PaneKind) { self.kind = kind }
    var slab: Slab { kind == .pdf ? .pdf : .board }
    /// `clear`: one may see through it (the board only).
    var on = false, layout = CameraLayout.full, left = false, clear = false
    var glide: Double?, stepped = 0.0, gesture: App.Spot?
    /// The PDF only: it fills what the camera picture leaves of the frame, and `layout` is where it goes back to; and where
    /// the camera was when a drag began.
    var beside: Renderer.Beside?, cameraFrom: App.Spot?
    /// The frame's shape it was last fitted to.
    var shape: CGFloat = 0
    /// Coming or going since then, from this much of it.
    var fade: (from:CGFloat,start:Double)?
    var panel: NSPanel?, surface: PaneSurface?, drawing: App.CameraDrawing?
    let close = CloseBox()
    /// What it pushed aside when it came: that goes back when it leaves, unless somebody has moved it since.
    var pushed = [(slab:Slab,from:App.Spot,to:App.Spot)]()
    static var fadeTime = 0.4
}
/// The small × in a picture's upper right corner.
final class CloseBox {
    var panel: NSPanel?, shown = false, alpha: CGFloat = 0, until = -1e9
}

/// The window of a pane. It also takes the wheel, a pinch, a click that does not move, and a PDF that is dropped on it.
final class PaneSurface: CameraSurface {
    var onScroll: ((NSEvent)->Void)?, onPinch: ((CGFloat,CGPoint)->Void)?, onClick: ((CGPoint)->Void)?, onDrop: ((URL)->Void)?
    override func scrollWheel(with event:NSEvent) { onScroll?(event) }
    override func magnify(with event:NSEvent) { onPinch?(event.magnification,NSEvent.mouseLocation) }
    override func clicked() { onClick?(NSEvent.mouseLocation) }
    override func draggingEntered(_ s:NSDraggingInfo) -> NSDragOperation { onDrop != nil && DropView.url(s) != nil ? .copy : [] }
    override func performDragOperation(_ s:NSDraggingInfo) -> Bool {
        guard let onDrop, let u = DropView.url(s) else { return false }
        DispatchQueue.main.async { onDrop(u) }
        return true
    }
}

extension App {
    var boardOn: Bool { board.on }
    var boardLayout: CameraLayout { get { board.layout } set { board.layout = newValue } }
    var boardOnLeft: Bool { get { board.left } set { board.left = newValue } }
    var panes: [Pane] { [pdf,board] }
    func pane(_ s:Slab) -> Pane? { s == .pdf ? pdf : s == .board ? board : nil }

    // MARK: places
    /// From the left edge to the right one. In a frame wider than 16:9 also the whole height at either edge as a 16:9
    /// picture, as for a camera.
    func paneLadder() -> [Spot] {
        let wide = framing.format.ratio > 16.0/9+0.02
        let left: [Spot] = [(.small,true),(.slant,true),(.portrait,true)]+(wide ? [(.fullEdge,true)] : [])
        let right: [Spot] = (wide ? [(.fullEdge,false)] : [])+[(.portrait,false),(.slant,false),(.small,false)]
        return left+[(.full,false)]+right
    }
    /// The board's own shape is 20:9. In a frame that is higher it can stand whole at the lower or the upper edge.
    var boardFitsWhole: Bool { framing.format.ratio < Renderer.boardAspect-0.02 }
    /// Where a drag leads. The board has two more places in a wide frame: down and up from the whole frame.
    func dragged(_ s:Slab,_ from:Spot,_ dx:CGFloat,_ dy:CGFloat) -> Spot {
        guard s == .board, !frameUpright, boardFitsWhole else { return dragged(from,dx,dy,ladder(s)) }
        let level = from.layout == .whole ? 1 : from.layout == .wholeTop ? -1 : 0, middle = from.layout == .full || level != 0
        let to = dragged(middle ? (.full,false) : from,dx,dy,paneLadder())
        guard to.layout == .full else { return to }
        // Into the middle from a side it comes in its own shape.
        guard middle else { return (.whole,false) }
        // Up from the lower edge to the upper one, and from there over the whole frame; down again to the lower edge.
        let n = Int((dy/Self.cameraGestureStep).rounded())
        if n >= 1 { return (.whole,false) }
        if n == 0 { return (from.layout,false) }
        return (level == 1 && n == -1 || level == 0 ? .wholeTop : .full,false)
    }
    func ladder(_ s:Slab) -> [Spot] { s == .camera ? cameraLadder() : paneLadder() }
    func isOn(_ s:Slab) -> Bool { s == .camera ? camera != nil || cameraWanted : pane(s)?.on == true }
    func spot(_ s:Slab) -> Spot { pane(s).map { ($0.layout,$0.left) } ?? (cameraLayout,cameraOnLeft) }
    static func same(_ a:Spot,_ b:Spot) -> Bool { a.layout == b.layout && (a.layout.centred || a.left == b.left) }
    /// The places on one side by size, the smallest first; the whole frame comes last.
    private func sizes(_ s:Slab,like p:Spot) -> [Spot] {
        if frameUpright {
            let above = p.layout.row < 0
            return above ? [(.cornerTop,p.left),(.wholeTop,false),(.halfTop,false),(.full,false)] : [(.corner,p.left),(.whole,false),(.half,false),(.full,false)]
        }
        let edge = ladder(s).contains { $0.layout == .fullEdge }
        let own: [Spot] = s == .board && boardFitsWhole ? [(p.layout == .wholeTop ? .wholeTop : .whole,false)] : []
        return [(p.layout == .smallBelow ? .smallBelow : .small,p.left),(.slant,p.left),(.portrait,p.left)]+(edge ? [(.fullEdge,p.left)] : [])+own+[(.full,false)]
    }
    private func rank(_ s:Slab,_ p:Spot) -> Int { sizes(s,like:p).firstIndex { $0.layout == p.layout } ?? 0 }
    private func larger(_ s:Slab,_ p:Spot) -> Spot? { let all = sizes(s,like:p), i = rank(s,p)+1; return i < all.count ? all[i] : nil }
    /// From the middle it goes to the side it came from.
    private func smaller(_ s:Slab,_ p:Spot,home:Spot) -> Spot? {
        let from: Spot = p.layout == .full ? (home.layout == .full ? (frameUpright ? .half : .portrait,false) : home) : p
        let all = sizes(s,like:from), i = (p.layout == .full ? all.count-1 : rank(s,p))-1
        return i >= 0 ? all[i] : nil
    }
    /// Two pictures never take the same place. The one that was larger before stays larger: it gets the smallest place
    /// above the other's, so that both can still be reached. Of two whole ones the smaller gets the next place below.
    func apart(_ moved:Slab,to:Spot,base:[Slab:Spot]) -> [Slab:Spot] {
        var want = base
        want[moved] = to
        let list = Slab.allCases.filter { want[$0] != nil }
        for _ in 0..<8 {
            var pair: (Slab,Slab)?
            // A camera picture over the whole frame may cover a PDF.
            for (n,a) in list.enumerated() { for b in list.dropFirst(n+1) where pair == nil && !(a == .pdf && b == .camera && want[b]?.layout == .full) { if let p = want[a], let q = want[b], Self.same(p,q) { pair = (a,b) } } }
            guard let (a,b) = pair, let at = want[a], let p = base[a], let q = base[b] else { break }
            func area(_ p:Spot) -> CGFloat { let b = p.layout.quad(in:CGRect(x:0,y:0,width:1000*framing.format.ratio,height:1000),aspect:16.0/9,left:p.left).bounds; return p.layout == .full ? 1e9 : b.width*b.height }
            let A = area(p), B = area(q), big = A > B+1 ? a : B > A+1 ? b : (a == moved ? a : b), small = big == a ? b : a
            if let up = larger(big,at) { want[big] = up }
            else if let down = smaller(small,at,home:base[small] ?? at) { want[small] = down }
            else { break }
        }
        return want
    }
    /// Where everything that shows now is.
    /// A PDF beside the camera picture is in nobody's way: it has what is left.
    func spots() -> [Slab:Spot] { Dictionary(uniqueKeysWithValues:Slab.allCases.filter { isOn($0) && !($0 == .pdf && pdf.beside != nil) }.map { ($0,spot($0)) }) }
    // MARK: the PDF beside the camera
    /// The camera picture where it is, or goes to, if it has three edges in common with the frame and leaves room beside it.
    func cameraBeside(_ p:Spot? = nil) -> Renderer.Beside? {
        let p = p ?? spot(.camera)
        guard isOn(.camera) else { return nil }
        let b = Renderer.Beside(layout:p.layout,left:p.layout.centred ? false : p.left,zoom:cameraZoomed && p.layout == .fullEdge ? Self.cameraZoomStep : 1,aspect:cameraAspect)
        return gpu.rest(b,in:CGRect(x:0,y:0,width:8000*framing.format.ratio,height:8000)) == nil ? nil : b
    }
    /// While the camera picture has three edges in common with the frame, the PDF fills the rest, and moves there with it;
    /// so the two never lie over each other. With a smaller camera picture the PDF is back in its own place.
    func syncBeside() {
        guard gpu != nil, !besideBusy, pdf.on || gpu.pane(.pdf).shade == 0 else { return }
        let want = pdf.on ? cameraBeside() : nil
        guard want != pdf.beside else { return }
        besideBusy = true; defer { besideBusy = false }
        if want == nil, pdf.on {
            // Its own place may be taken by now.
            let own = spot(.pdf)
            if isOn(.camera), own.layout != .full, Self.same(own,spot(.camera)) { pdf.layout = .full }
        }
        move(pdf,(pdf.layout,pdf.left),beside:want)
        // On the way together, and there at the same moment.
        if pdf.glide != nil, let g = cameraGlide ?? cameraZoomMotion?.start { pdf.glide = g }
        if want == nil, pdf.on, isOn(.board), Self.same(spot(.board),spot(.pdf)), pdf.gesture == nil { relocate(.pdf,to:spot(.pdf)) }
    }
    /// A PDF beside the camera is dragged: one step towards the camera picture it takes the whole frame and the camera is
    /// small, two steps and they have changed sides.
    func besideDrag(_ from:Spot,_ dx:CGFloat,_ dy:CGFloat) -> (camera:Spot,own:Bool) {
        let step = Self.cameraGestureStep, n: Int
        switch from.layout {
        case .half, .whole: n = Int((dy/step).rounded())
        case .halfTop, .wholeTop: n = Int((-dy/step).rounded())
        default: n = Int(((from.left ? -dx : dx)/step).rounded())
        }
        if n <= 0 { return (from,false) }
        if n == 1 { return (frameUpright ? (from.layout.row > 0 ? .corner : .cornerTop,cameraOnLeft) : (.small,from.left),true) }
        let other: [CameraLayout:CameraLayout] = [.half:.halfTop,.halfTop:.half,.whole:.wholeTop,.wholeTop:.whole]
        return (other[from.layout].map { ($0,false) } ?? (from.layout,!from.left),true)
    }
    /// Moves everything but one of them to these places.
    func moveOthers(_ s:Slab,_ all:[Slab:Spot]) {
        for (o,p) in all where o != s && !Self.same(p,spot(o)) {
            if let other = pane(o) { place(other,p) } else { placeCamera(p); fillMiddle() }
        }
    }
    /// Something comes into the frame at a place that is taken: what is there steps aside, out of the way of what comes.
    func makeRoom(for s:Slab) -> [(slab:Slab,from:Spot,to:Spot)] {
        var moves = [(slab:Slab,from:Spot,to:Spot)]()
        let here = spot(s)
        for o in Slab.allCases where o != s && isOn(o) && (Self.same(spot(o),here) || o.rawValue > s.rawValue && spot(o).layout == .full) && !(o == .camera && s == .pdf && cameraBeside() != nil) {
            let choice: [Spot]
            switch (o,frameUpright) {
            case (.camera,false): choice = [(.small,false),(.small,true),(.smallBelow,false)]
            case (.board,false): choice = [(.slant,false),(.slant,true),(.portrait,false)]
            case (.pdf,false): choice = [(.portrait,true),(.portrait,false),(.slant,true)]
            case (.camera,true): choice = [(.corner,false),(.corner,true),(.cornerTop,false)]
            case (.board,true): choice = [(.half,false),(.halfTop,false),(.corner,false)]
            case (.pdf,true): choice = [(.halfTop,false),(.half,false),(.cornerTop,false)]
            }
            let taken = Slab.allCases.filter { $0 != o && isOn($0) }.map(spot)+[here]
            guard let to = choice.first(where:{ c in !taken.contains { Self.same($0,c) } }) else { continue }
            moves.append((o,spot(o),to))
            if let p = pane(o) { place(p,to) } else { placeCamera(to) }
        }
        return moves
    }

    // MARK: coming and going
    func setBoard(_ on:Bool) { setPane(board,on) }
    @objc func boardAction(_ sender:NSButton) {
        setBoard(!board.on)
        if board.on { if !boardColumn.open { boardColumn.toggle(isolated:isolated) } } else { boardColumn.close() }
    }
    /// The board solid or half see-through; what is written on it stays solid.
    func setBoardClear(_ on:Bool) {
        board.clear = on
        if !isolated { UserDefaults.standard.set(on,forKey:"BoardClear") }
        gpu.change(.board) { $0.solid = on ? Chalkboard.clear : 1 }
        laser.redraw(); syncTools(); showPane(board); dirty = true
    }
    @objc func boardClearAction(_ sender:NSButton) { setBoardClear(!board.clear) }
    /// Green, or black like slate: the two colours that lecture halls have.
    func setSlate(_ on:Bool) {
        gpu.slate = on
        if !isolated { UserDefaults.standard.set(on,forKey:"BoardSlate") }
        syncTools(); showPane(board); dirty = true
    }
    @objc func boardColorAction(_ sender:NSButton) { setSlate(!gpu.slate) }
    func setPane(_ p:Pane,_ on:Bool) {
        guard on != p.on else { return }
        let now = CACurrentMediaTime(), shade = gpu.pane(p.kind).shade
        if on {
            if p.kind == .board { gpu.readyBoard(now:true) }
            fitPanePlace(p)
            if shade == 0 { p.glide = nil; gpu.change(p.kind) { $0.morph = nil } }
            p.pushed = makeRoom(for:p.slab)
        }
        p.on = on; p.gesture = nil
        if p.kind == .pdf { syncBeside() }
        if !on {
            for m in p.pushed where isOn(m.slab) && Self.same(spot(m.slab),m.to) && !Slab.allCases.contains(where:{ $0 != m.slab && isOn($0) && Self.same(spot($0),m.from) }) {
                if let o = pane(m.slab) { place(o,m.from) } else { placeCamera(m.from); fillMiddle() }
            }
            p.pushed = []
        }
        if (synthetic && !slowInTests) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { p.fade = nil }
        else { p.fade = (shade,now) }
        gpu.change(p.kind) { $0.layout = p.layout; $0.left = p.left; if p.fade == nil { $0.shade = on ? 1 : 0 } }
        syncPane(p,now,mouse:NSEvent.mouseLocation); showPane(p)
        // What is written on it comes and goes with it, picture by picture.
        laser.follow(now); laser.redraw()
        stackGlass(always:true); syncTools(); laser.lookAgain(); startCameraLink(); pace(); dirty = true
    }
    /// How much of a pane shows, for the writing on it.
    func shade(_ p:VideoPlace.Pane) -> CGFloat {
        switch p { case .camera: return 1; case .slate: return gpu.pane(.board).shade; case .page(_,let n): return gpu.pane(.pdf).shade*(n < 0 ? 1 : reader.alpha(n)) }
    }
    func stepPaneFade(_ p:Pane,_ now:Double) {
        guard let f = p.fade else { return }
        let u = CGFloat(min(1,max(0,(now-f.start)/Pane.fadeTime))), e = u*u*(3-2*u), goal: CGFloat = p.on ? 1 : 0
        if u >= 1 { p.fade = nil }
        gpu.change(p.kind) { $0.shade = u >= 1 ? goal : f.from+(goal-f.from)*e }
        laser.redraw(); dirty = true
    }
    /// After the frame has changed shape: the nearest place that this shape has.
    func fitPanePlace(_ p:Pane) {
        let own: [CameraLayout] = p.kind == .board && boardFitsWhole ? [.whole,.wholeTop] : [], was = p.shape
        p.shape = framing.format.ratio
        // A board that filled a 20:9 frame does not turn into one of another shape.
        if p.kind == .board, p.layout == .full, was > Renderer.boardAspect-0.02, boardFitsWhole { p.layout = .whole; p.glide = nil; gpu.change(.board) { $0.morph = nil; $0.layout = .whole } }
        let places = frameUpright ? CameraLayout.upright : CameraLayout.across.filter { l in l != .fullEdge || paneLadder().contains { $0.layout == .fullEdge } }+own
        guard !places.contains(p.layout) else { return }
        p.layout = frameUpright ? ([.small,.smallBelow].contains(p.layout) ? .corner : .full) : (p.layout == .corner ? .smallBelow : p.layout.isCorner ? .small : .full)
        p.glide = nil; p.gesture = nil; p.pushed = []
        gpu.change(p.kind) { $0.morph = nil; $0.layout = p.layout }
    }

    // MARK: moving
    func dragBoard(_ phase:Int,_ dx:CGFloat,_ dy:CGFloat = 0) { dragPane(board,phase,dx,dy) }
    func dragPane(_ p:Pane,_ phase:Int,_ dx:CGFloat,_ dy:CGFloat = 0) {
        if phase == 0 { p.gesture = (p.layout,p.left); p.cameraFrom = p.beside != nil ? spot(.camera) : nil; dragBase = spots(); return }
        guard let from = p.gesture else { return }
        if let was = p.cameraFrom {
            let to = besideDrag(was,dx,dy)
            if to.own { p.layout = .full; gpu.change(p.kind) { $0.layout = .full } }
            if !Self.same(to.camera,spot(.camera)) { relocate(.camera,to:to.camera) }
            if phase == 2 { p.gesture = nil; p.cameraFrom = nil; dragBase = [:] }
            return
        }
        relocate(p.slab,to:dragged(p.slab,from,dx,dy))
        if phase == 2 { p.gesture = nil; dragBase = [:] }
    }
    /// One of the pictures is wanted at a place; the others make way as far as they must, and come back as it moves on.
    func relocate(_ s:Slab,to:Spot) {
        var base = dragBase
        if base[s] == nil { base = spots() }
        base[s] = base[s] ?? spot(s)
        let all = apart(s,to:to,base:base)
        if let mine = all[s], !Self.same(mine,spot(s)) {
            if let p = pane(s) { place(p,mine) } else { placeCamera(mine); fillMiddle() }
        }
        moveOthers(s,all)
    }
    func place(_ p:Pane,_ to:Spot) {
        // Beside the camera only the place it goes back to changes.
        if p.beside != nil { p.layout = to.layout; p.left = to.left; gpu.change(p.kind) { $0.layout = to.layout; $0.left = to.left }; return }
        move(p,to,beside:nil)
    }
    private func move(_ p:Pane,_ to:Spot,beside:Renderer.Beside?) {
        let ratio = framing.format.ratio
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, gpu.pane(p.kind).shade > 0 {
            let seen = gpu.paneNow(p.kind,ratio:ratio)
            var push: Renderer.CameraPush?
            if p.glide != nil {
                let dt = 0.004
                stepPaneGlide(p,p.stepped+dt)
                push = Renderer.CameraPush(seen,gpu.paneNow(p.kind,ratio:ratio),per:CGFloat(Self.cameraGlideTime/dt))
            }
            p.glide = CACurrentMediaTime(); p.stepped = p.glide ?? 0
            p.layout = to.layout; p.left = to.left; p.beside = beside
            gpu.change(p.kind) { $0.layout = to.layout; $0.left = to.left; $0.beside = beside; $0.morph = Renderer.CameraMorph(from:seen) }
            if let push { let k = keptPush(p,push,from:seen); gpu.change(p.kind) { $0.morph = Renderer.CameraMorph(from:seen,t:0,h:0,push:k) } }
            startCameraLink()
        } else {
            p.layout = to.layout; p.left = to.left; p.beside = beside; p.glide = nil
            gpu.change(p.kind) { $0.layout = to.layout; $0.left = to.left; $0.beside = beside; $0.morph = nil }
        }
        dirty = true
    }
    /// As much of the old speed as keeps it inside the frame on its way.
    private func keptPush(_ p:Pane,_ push:Renderer.CameraPush,from seen:CameraQuad) -> Renderer.CameraPush? {
        let ratio = framing.format.ratio
        func fits(_ k:CGFloat) -> Bool {
            for n in 0...24 {
                let s = Self.glideShape(Double(n)/24)
                gpu.change(p.kind) { $0.morph = Renderer.CameraMorph(from:seen,t:s.t,h:s.h,push:push.scaled(k)) }
                let q = gpu.paneNow(p.kind,ratio:ratio), b = q.bounds, c = q.crop, e: CGFloat = 0.0015
                if b.minX < -e || b.minY < -e || b.maxX > 1+e || b.maxY > 1+e || b.width < 0.05 || b.height < 0.05 { return false }
                if c.minX < -e || c.minY < -e || c.maxX > 1+e || c.maxY > 1+e { return false }
            }
            return true
        }
        return [CGFloat(1),0.8,0.6,0.4,0.2].first(where:fits).map(push.scaled)
    }
    func stepPaneGlide(_ p:Pane,_ now:Double) {
        guard let g = p.glide else { return }
        p.stepped = now
        let u = min(1,max(0,(now-g)/Self.cameraGlideTime)), s = Self.glideShape(u)
        if u >= 1 { p.glide = nil; gpu.change(p.kind) { $0.morph = nil } }
        else { gpu.change(p.kind) { if let m = $0.morph { $0.morph = Renderer.CameraMorph(from:m.from,t:s.t,h:s.h,push:m.push) } } }
        dirty = true
    }
    /// Both panes, for a moment in time.
    func stepPanes(_ now:Double) { for p in panes { stepPaneGlide(p,now); stepPaneFade(p,now) }; stepLedge(now); stepWall(now) }
    var panesMoving: Bool { panes.contains { $0.glide != nil || $0.fade != nil } || wall.moving || !ledge.isEmpty || stripFading }

    // MARK: where they are
    /// A picture's corners on the screen as a place for writing, in source points.
    func sourcePlace(_ q:CameraQuad,_ crop:CGRect,moving:Bool,_ pane:VideoPlace.Pane) -> VideoPlace? {
        guard let s = source else { return nil }
        let b = q.bounds, at = sourcePoint(CGPoint(x:crop.minX+b.minX,y:crop.maxY-b.minY),screen:position(s.frame))
        return VideoPlace(box:CGRect(origin:at,size:b.size),crop:q.crop,mirror:false,
                          corners:q.corners.map { sourcePoint(CGPoint(x:crop.minX+$0.x,y:crop.maxY-$0.y),screen:position(s.frame)) },moving:moving,pane:pane)
    }
    /// The PDF's quad on this screen's frame, and how many times as high as wide it is.
    private func pdfQuad() -> (quad:CameraQuad,crop:CGRect,ratio:CGFloat)? {
        guard gpu.pane(.pdf).shade > 0, let crop = guide.screenCrop else { return nil }
        let q = gpu.paneQuad(.pdf,in:CGRect(origin:.zero,size:crop.size)), b = q.bounds
        return b.width > 1 && b.height > 1 ? (q,crop,b.height/b.width) : nil
    }
    var pdfRatio: CGFloat { pdfQuad()?.ratio ?? 9.0/16 }
    func panePlace(_ p:VideoPlace.Pane) -> VideoPlace? {
        switch p {
        case .camera: return cameraSourcePlace()
        case .slate(let n):
            if n >= 0 { return boardPlace(n) }
            guard gpu.pane(.board).shade > 0, let crop = guide.screenCrop else { return nil }
            return sourcePlace(gpu.paneQuad(.board,in:CGRect(origin:.zero,size:crop.size)),crop,moving:board.glide != nil,.board)
        case .page(let d,let n):
            // Page −1 stands for the whole pane.
            guard d == reader.id, let (q,crop,_) = pdfQuad() else { return nil }
            if n < 0 { return sourcePlace(q,crop,moving:pdf.glide != nil,p) }
            guard let seen = reader.part(n), let s = reader.deck.slots[n] else { return nil }
            let box = CameraQuad(corners:Tilt(q.corners).corners(seen.box),crop:seen.part)
            return sourcePlace(box,crop,moving:pdf.glide != nil || s.travelling || reader.deck.holding == n,p)
        }
    }
    /// The board or the PDF page at a point.
    func paneAt(_ p:CGPoint) -> VideoPlace? {
        if let b = panePlace(.board), b.box.contains(p) { return boardPlace(wall.current) ?? b }
        guard var v = panePlace(.page(reader.id,-1)), v.box.contains(p) else { return nil }
        v.crop = CGRect(x:0,y:0,width:1,height:1)
        return panePlace(.page(reader.id,reader.page(at:v.picture(p))))
    }
    func paneScreenRect(_ k:PaneKind) -> CGRect? {
        guard gpu.pane(k).shade > 0, let crop = guide.screenCrop else { return nil }
        let b = gpu.paneQuad(k,in:CGRect(origin:.zero,size:crop.size)).bounds
        return CGRect(x:crop.minX+b.minX,y:crop.maxY-b.maxY,width:b.width,height:b.height)
    }
    func boardScreenRect() -> CGRect? { paneScreenRect(.board) }
    func screenRect(_ s:Slab) -> CGRect? { s == .camera ? (camera != nil || cameraStandsIn ? cameraScreenRect() : nil) : pane(s).flatMap { $0.on ? paneScreenRect($0.kind) : nil } }
    /// The picture in front at a point of the screen.
    func slab(at m:CGPoint) -> Slab? { Slab.allCases.reversed().first { screenRect($0)?.contains(m) == true } }
    func surface(_ s:Slab) -> CameraSurface? { s == .camera ? cameraSurface : pane(s)?.surface }
    var dragging: Slab? { cameraGestureStart != nil ? .camera : panes.first { $0.gesture != nil }?.slab }

    // MARK: with a pen in hand
    static let holdReach: CGFloat = 20, holdLeave: CGFloat = 32
    /// Near one of the bars at the edges of a picture the pen becomes a hand, which can move that picture.
    func lookForBars(_ now:Double,_ m:CGPoint) {
        guard laser.on, !laser.drawing, !laser.roping, guide.visible, !guide.isDragging else { if dragging == nil { setHold(nil) }; return }
        if dragging != nil || wiping != nil { return }
        // The boards' numbers lie under the sheet the pen writes on; for them, and to choose one of them all, it lets go.
        if overNumbers(m) || wall.overview && slab(at:m) == .board && !overButtons(m) { setHold(.wall); return }
        // Where a button lies, a click is for that.
        if overButtons(m) { setHold(nil); return }
        if lens.on, lensEdge(m) { setHold(.lens); return }
        if lens.frame?.contains(m) != true, let i = shelfItem(at:m) { setHold(.shelf(i)); return }
        // While the pen is the board's, the camera picture is there to be moved: by its edges as always, elsewhere as it is.
        if penForBoard, laser.mode?.isPen == true, lens.frame?.contains(m) != true, slab(at:m) == .camera, !overButtons(m) {
            let ways = slabWays(.camera), edge = grip(.camera,m).flatMap { ways.isDisjoint(with:$0.ways) ? nil : $0 }
            surface(.camera)?.grip = edge ?? .inside
            setHold(edge != nil || !cameraCarries.isEmpty ? .slab(.camera) : nil); return
        }
        guard lens.on == false || lens.frame?.contains(m) != true, let s = slab(at:m), let hints = surface(s)?.hints,
              hints.near(m,within:barHold == .slab(s) ? Self.holdLeave : Self.holdReach) else { setHold(nil); return }
        // Not in the seam between it and something else.
        let g = grip(s,m)
        guard barHold == .slab(s) || g.map({ clear(m,for:.edge(s,$0)) }) == true else { setHold(nil); return }
        // And only where it can really go somewhere.
        guard !slabWays(s).isDisjoint(with:(g ?? surface(s)?.grip ?? .any).ways) else { setHold(nil); return }
        if let g { surface(s)?.grip = g }
        setHold(.slab(s))
    }
    enum Edge: Equatable { case none, item, slab(Slab) }
    /// The arrows at the pointer change from one to the other.
    var arrowsTurn: Bool { if case .slab = edgeSeen { return !laser.on }; if case .slab? = barHold { return true }; return dragging != nil }
    /// How broad the edges are by which a picture is moved: a little broader than the bar with the buttons.
    var edgeBand: CGFloat { 1.3*(guide.recordPanel.map { min($0.frame.width,$0.frame.height)/(barDouble ? 2 : 1) } ?? 40*Self.uiScale) }
    func slabQuad(_ s:Slab,_ crop:CGRect) -> CameraQuad? {
        let all = CGRect(origin:.zero,size:crop.size)
        guard isOn(s) else { return nil }
        switch s { case .camera: return camera == nil && !synthetic ? nil : gpu.cameraQuad(in:all,aspect:cameraAspect); case .board: return gpu.paneQuad(.board,in:all); case .pdf: return gpu.paneQuad(.pdf,in:all) }
    }
    /// What the mouse would do at a point.
    enum Deed: Equatable { case none, control, edge(Slab,DragHints.Grip), item(BoardPicture.Item), page(Int) }
    static let dead: CGFloat = 4.5
    private func deed(at m:CGPoint) -> Deed {
        if barHold == nil, wiping == nil, overControls(m) { return .control }
        if let i = shelfItem(at:m) { return .item(i) }
        guard let s = slab(at:m) else { return .none }
        if s == .pdf, let n = smallPage(at:m) ?? nextPage(at:m) { return .page(n) }
        return grip(s,m).map { .edge(s,$0) } ?? .none
    }
    /// Where two different things could be done within a few points of each other nothing is done: a narrow seam between them,
    /// so that a tremble of the hand does not switch from one to the other.
    func clear(_ m:CGPoint,for d:Deed) -> Bool {
        let r = Self.dead*Self.uiScale
        for k in 0..<8 {
            let a = CGFloat(k)*CGFloat.pi/4, o = deed(at:CGPoint(x:m.x+r*cos(a),y:m.y+r*sin(a)))
            if o != .none, o != d { return false }
        }
        return true
    }
    /// Whether a picture is taken hold of at a point: near one of its edges, not where something else lies there or close by.
    func onEdge(_ s:Slab,_ m:CGPoint) -> Bool { edgeGrip(s,m) != nil }
    func edgeGrip(_ s:Slab,_ m:CGPoint) -> DragHints.Grip? { grip(s,m).flatMap { clear(m,for:.edge(s,$0)) ? $0 : nil } }
    /// How it is held there, whatever is close by.
    func grip(_ s:Slab,_ m:CGPoint) -> DragHints.Grip? {
        guard let crop = guide.screenCrop, let q = slabQuad(s,crop), slab(at:m) == s else { return nil }
        if s == .board, shelfItem(at:m) != nil { return nil }
        if s == .pdf, smallPage(at:m) != nil || nextPage(at:m) != nil { return nil }
        let b = q.bounds
        return DragHints.grip(CGPoint(x:m.x-crop.minX,y:crop.maxY-m.y),q.corners,slabWays(s),within:min(edgeBand,0.32*min(b.width,b.height)))
    }
    /// Well inside the camera picture, where it can be taken too and goes only where it stays as large as it is.
    func inCamera(_ m:CGPoint) -> Bool { slab(at:m) == .camera && !overControls(m) && grip(.camera,m) == nil && !cameraCarries.isEmpty }
    /// A drag moves a picture only if it begins at an edge, the camera picture also from its middle.
    func byEdge(_ s:Slab,_ go:@escaping (Int,CGPoint)->Void) -> (Int,CGPoint)->Void {
        var held: DragHints.Grip?
        return { [weak self] phase,d in
            if phase == 0, let self {
                let m = NSEvent.mouseLocation
                held = self.barHold == .slab(s) ? self.surface(s)?.grip ?? .any : self.edgeGrip(s,m) ?? (s == .camera && self.inCamera(m) ? .inside : nil)
                self.surface(s)?.grip = held ?? .any
            }
            if let held { go(phase,held.along(d)) }
        }
    }
    enum Hold: Equatable { case slab(Slab), lens, shelf(BoardPicture.Item), wall }
    private func setHold(_ h:Hold?) {
        guard h != barHold else { return }
        barHold = h
        laser.inputWindow?.ignoresMouseEvents = h != nil
        var chalk = false
        if case .shelf(let i)? = h, i == chalkInHand { chalk = true }
        if h != nil { laser.motion.reset(); if !chalk { movePenSprite(to:nil) } }
    }
    /// Which window takes the mouse, and how strongly the bars show.
    func giveMouse(_ mouse:CGPoint) {
        let now = CACurrentMediaTime()
        let top = lens.on && !laser.on && lens.frame?.contains(mouse) == true ? nil : slab(at:mouse)
        for s in Slab.allCases {
            let window: NSWindow? = s == .camera ? guide.cameraPanel : pane(s)?.panel
            var held = dragging == s || barHold == .slab(s)
            if s == .board, case .shelf? = barHold { held = true }
            let over = dragging == s || dragging == nil && top == s
            let ignore = laser.on ? !held : !(over && isOn(s))
            if let w = window, w.ignoresMouseEvents != ignore { w.ignoresMouseEvents = ignore }
            let calm = laser.on ? DragHints.calm*0.7 : DragHints.calm
            surface(s)?.hints.allow(slabWays(s),inside:s == .camera ? cameraCarries.ways : [])
            surface(s)?.hints.step(now,quick:laser.on || edgeSeen == .slab(s))
            surface(s)?.hints.fade(to:!isOn(s) || !guide.visible ? 0 : held ? 1 : over && !laser.on ? DragHints.near : calm)
        }
    }

    // MARK: their windows
    /// A pane's window, as large as the frame.
    func syncPane(_ p:Pane,_ now:Double,mouse:CGPoint) {
        guard gpu.pane(p.kind).shade > 0 || p.fade != nil, guide.visible, let crop = guide.screenCrop else {
            if p.panel?.isVisible == true { p.panel?.orderOut(nil); p.drawing = nil }
            hideClose(p.close); return
        }
        if p.panel == nil {
            let s = PaneSurface(gpu.device)
            s.onGesture = byEdge(p.slab) { [weak self,weak p] phase,d in if let p { self?.dragPane(p,phase,d.x,d.y) } }
            let w = Laser.overlay(crop,level:CropGuide.cameraLevel.rawValue)
            w.title = p.kind == .pdf ? "MangoFrame PDF" : "MangoFrame chalkboard"; w.contentView = s
            p.panel = w; p.surface = s
            if p.kind == .pdf { setupPDFSurface(s) } else { setupBoardSurface(s) }
        }
        if p.surface?.taken == nil {
            p.surface?.overEdge = { [weak self,weak p] m in p.map { self?.onEdge($0.slab,m) == true } ?? false }
            p.surface?.taken = { [weak self,weak p] in p.map { self?.barHold == .slab($0.slab) } ?? false }
        }
        guard let w = p.panel else { return }
        if w.frame != crop { w.setFrame(crop,display:true) }
        if !w.isVisible { present(w,isolated:isolated); p.drawing = nil }
        p.surface?.allWays = frameUpright || p.layout == .small || p.layout == .smallBelow
        let place = p.on && p.gesture == nil && p.glide == nil && !guide.isDragging ? closeFrame(gpu.paneQuad(p.kind,in:CGRect(origin:.zero,size:crop.size))) : nil
        updateClose(p.close,at:place,over:slab(at:mouse) == p.slab,now,mouse,tip:p.kind == .pdf ? "Close the PDF" : "Remove the chalkboard",#selector(closePane(_:)),tag:p.kind.rawValue)
    }
    @objc func closePane(_ sender:NSButton) {
        guard let k = PaneKind(rawValue:sender.tag) else { return }
        if k == .pdf { reader.hide() } else { setBoard(false); boardColumn.close() }
    }
    func showPane(_ p:Pane) {
        guard let surface = p.surface, p.panel?.isVisible == true else { p.drawing = nil; return }
        surface.matchBackingSize()
        let area = CGRect(origin:.zero,size:surface.bounds.size), next = CameraDrawing(revision:gpu.paneRevision[p.kind.rawValue],area:area,size:surface.drawableSize)
        if next != p.drawing, gpu.renderPane(p.kind,surface,area:area) {
            p.drawing = next
            surface.hints.show(gpu.paneQuad(p.kind,in:area),slabWays(p.slab))
        }
    }
    func showPanes() { panes.forEach(showPane) }
    /// PDF, curtain, board with its numbers, camera and the sheet the pen writes on have the same level; this is their order from below.
    /// The glass has the level of the writing and lies over it. A click can lift a window, so the order is looked at again
    /// a few times a second.
    func stackGlass(always:Bool = false) {
        let now = CACurrentMediaTime()
        for (n,group) in ([[pdf.panel,curtain.panel,board.panel,boardNumbers,wallPanel,guide.cameraPanel,laser.inputWindow],[laser.canvasWindow,lens.panel]] as [[NSPanel?]]).enumerated() {
            let order = group.compactMap { $0 }.filter(\.isVisible), numbers = order.map(\.windowNumber)
            let known = numbers == glassOrder[n]
            if known, !always, now-glassLooked[n] < 0.2, now >= glassLooked[n] { continue }
            glassOrder[n] = numbers; glassLooked[n] = now
            guard order.count > 1 else { continue }
            if known {
                // Front to back, as they really are.
                let real = (NSWindow.windowNumbers(options:[]) ?? []).map(\.intValue).filter(numbers.contains)
                if real.isEmpty || real == numbers.reversed() { continue }
            }
            for (low,high) in zip(order,order.dropFirst()) { high.order(.above,relativeTo:low.windowNumber) }
        }
    }

    // MARK: the × on a picture
    /// So far from both edges: the corner itself is there to take hold of the picture.
    static func closeGap(_ b:CGRect) -> CGFloat { min(closeInset*uiScale,0.16*min(b.width,b.height)) }
    /// Its place near a picture's upper right corner, out of the way of the frame's own handle there.
    func closeFrame(_ q:CameraQuad) -> CGRect? {
        guard let crop = guide.screenCrop else { return nil }
        let top = q.corners[1], side = (Self.closeSide*Self.uiScale).rounded(), gap = Self.closeGap(q.bounds)
        guard q.bounds.width > 3*side, q.bounds.height > 3*side else { return nil }
        var r = CGRect(x:(crop.minX+top.x-gap-side).rounded(),y:(crop.maxY-top.y-gap-side).rounded(),width:side,height:side)
        if let g = guide.upperMovePanel, g.isVisible, g.frame.insetBy(dx:-4,dy:-4).intersects(r) { r.origin.x = (g.frame.minX-4-side).rounded() }
        return r
    }
    /// A quiet × while the mouse is over the picture; with a pen in hand only close to its corner.
    func updateClose(_ c:CloseBox,at place:CGRect?,over:Bool,_ now:Double,_ mouse:CGPoint,tip:String,_ action:Selector,tag:Int = 0) {
        let near = place.map { $0.insetBy(dx:-6,dy:-6).contains(mouse) } ?? false
        let close = laser.on ? !laser.drawing && place.map { $0.insetBy(dx:-26,dy:-26).contains(mouse) } ?? false : over && !overControls(mouse)
        if place != nil, near && !laser.drawing || close { c.until = now+0.4 }
        guard let place, now < c.until else { hideClose(c); return }
        if c.panel == nil {
            let p = Laser.overlay(place,level:NSWindow.Level.floating.rawValue)
            p.title = "MangoFrame × "+tip; p.ignoresMouseEvents = false
            let b = FrameButton(frame:CGRect(origin:.zero,size:place.size))
            b.isBordered = false; b.wantsLayer = true; Self.dressClose(b)
            b.layer?.backgroundColor = NSColor(white:0.05,alpha:0.45).cgColor
            b.toolTip = tip; b.setAccessibilityLabel(tip)
            b.target = self; b.action = action; b.tag = tag
            p.contentView = b; p.alphaValue = 0
            c.panel = p
        }
        guard let p = c.panel else { return }
        if p.frame != place { if p.frame.size != place.size, tag == 0, c !== pagePin, let b = p.contentView as? FrameButton { Self.dressClose(b) }; p.setFrame(place,display:true) }
        if let b = p.contentView as? FrameButton { b.font = .systemFont(ofSize:(9*Self.uiScale).rounded(),weight:.semibold); b.layer?.cornerRadius = (place.width*0.25).rounded(); b.layer?.cornerCurve = .continuous }
        if !c.shown { c.shown = true; present(p,isolated:isolated) }
        let want: CGFloat = near ? 1 : 0.6
        if c.alpha != want {
            c.alpha = want
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; p.animator().alphaValue = want }
        }
    }
    func hideClose(_ c:CloseBox) {
        guard c.shown else { return }
        c.shown = false; c.alpha = 0
        c.panel?.alphaValue = 0; c.panel?.orderOut(nil)
    }
    var closeBoxes: [CloseBox] { [cameraCloseBox,board.close,pdf.close,lens.close,pageClose,pagePin] }
}
