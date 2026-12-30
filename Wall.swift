import AppKit

/// Nine chalkboards, as in a large classroom: three columns side by side, in each of them three boards on tracks. One of the
/// three hangs low, where one writes, the others above it, out of the frame. When a high one is asked for it comes down in
/// front, while the low one goes up. 1 to 3 hang on the left from below, 4 to 6 in the
/// middle, 7 to 9 on the right: a board that is not down is at
/// home, and only the lowest one gives its place away and waits where the one that is down belongs.
struct BoardWall {
    static let rows = 3, columns = 3, count = rows*columns
    static func column(_ n:Int) -> Int { n/rows }
    static func row(_ n:Int) -> Int { n%rows }
    private(set) var current = 0
    /// How fast they move, against the usual.
    static var quick = 1.0
    /// Which column one looks at; how far each board is out of the frame, from 0 to 1; and how high it hangs, in boards.
    private var view = Soft(0,pace:4.6), out: [Soft], hang: [Soft]
    /// One steps back and sees all of them, from 0 to 1.
    private(set) var back = Soft(0,pace:4.4)
    var overview: Bool { back.goal > 0.5 }
    mutating func overview(_ on:Bool,now:Bool = false) { back.goal = on ? 1 : 0; if now { back.put(back.goal) } }
    /// The one that is down in each column.
    private var down = [Int](repeating:0,count:BoardWall.columns)
    private var stepped = -1e9
    init() {
        out = (0..<Self.count).map { Soft(Self.row($0) == 0 ? 0 : 1,pace:5.2) }
        hang = (0..<Self.count).map { Soft(CGFloat(Self.row($0)),pace:5.2) }
    }
    var moving: Bool { back.moving || view.moving || out.contains { $0.moving } || hang.contains { $0.moving } }
    mutating func show(_ n:Int,now:Bool = false) {
        guard (0..<Self.count).contains(n) else { return }
        let c = Self.column(n)
        current = n; down[c] = Self.row(n); view.goal = CGFloat(c)
        for r in 0..<Self.rows {
            let i = c*Self.rows+r
            out[i].goal = r == down[c] ? 0 : 1
            hang[i].goal = CGFloat(r == down[c] ? 0 : r == 0 ? down[c] : r)
        }
        if now { view.put(view.goal); for i in out.indices { out[i].put(out[i].goal); hang[i].put(hang[i].goal) } }
    }
    mutating func step(_ now:Double) {
        let dt = min(0.05,max(0,now-stepped)); stepped = now
        back.pace = Self.quick*4.4; view.pace = Self.quick*4.6; for i in out.indices { out[i].pace = Self.quick*5.2; hang[i].pace = Self.quick*5.2 }
        back.step(dt,fine:0.0005); view.step(dt,fine:0.0005); for i in out.indices { out[i].step(dt,fine:0.0005); hang[i].step(dt,fine:0.0005) }
    }
    /// Where a board is, in widths and heights of the place where one looks; y down.
    func at(_ n:Int) -> CGPoint { CGPoint(x:CGFloat(Self.column(n))-view.at,y:-out[n].at) }
    /// Where all of them are seen: as they hang, 1 to 3 on the left from below, 4 to 6 in the middle, 7 to 9 on the right.
    static let small: CGFloat = 0.30
    static func cell(_ n:Int) -> CGRect {
        let s = small, x = 0.5-s/2+(CGFloat(column(n))-CGFloat(columns-1)/2)*(s+0.016), y = 0.5-s/2+CGFloat(1-row(n))*(s+0.028)
        return CGRect(x:x,y:y,width:s,height:s)
    }
    /// Its place now, in shares of the place where one looks.
    func rect(_ n:Int) -> CGRect {
        let p = at(n), t = back.at, c = Self.cell(n)
        guard t > 0 else { return CGRect(origin:p,size:CGSize(width:1,height:1)) }
        let s = 1+(Self.small-1)*t
        return CGRect(x:p.x+(c.minX-p.x)*t,y:p.y+(c.minY-p.y)*t,width:s,height:s)
    }
    static func shows(_ r:CGRect) -> Bool { r.minX < 0.9999 && r.maxX > 0.0001 && r.minY < 0.9999 && r.maxY > 0.0001 }
    /// How high it hangs: 0 where one writes, 1 and 2 above.
    func high(_ n:Int) -> CGFloat { hang[n].at }
    /// The boards one sees some of, those behind first.
    var seen: [Renderer.BoardSeen] {
        func order(_ n:Int) -> Int { n == current && back.at > 0 ? 2 : front(n) ? 1 : 0 }
        return (0..<Self.count).sorted { order($0) == order($1) ? $0 < $1 : order($0) < order($1) }.compactMap { n in
            let r = rect(n)
            return Self.shows(r) ? Renderer.BoardSeen(number:n,at:r.origin,scale:r.width) : nil
        }
    }
    /// The one that comes down, or hangs low, is in front of the others of its column.
    func front(_ n:Int) -> Bool { down[Self.column(n)] == Self.row(n) }
}

extension App {
    /// Another of the boards.
    func showBoard(_ n:Int) {
        guard n != wall.current, board.on else { return }
        wall.step(CACurrentMediaTime())
        wall.show(n,now:synthetic && !slowInTests || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        wallMoved(); syncBoardNumbers(); startCameraLink(); pace()
    }
    private func wallMoved() {
        placeBoardNumbers()
        let seen = wall.seen
        if gpu.wall != seen { gpu.wall = seen }
        if gpu.ledgeDown != wall.back.at { gpu.ledgeDown = wall.back.at }
        laser.follow(CACurrentMediaTime()); laser.redraw(); dirty = true
    }
    func stepWall(_ now:Double) {
        guard wall.moving else { return }
        wall.step(now); wallMoved()
    }
    /// One of the boards as a place for writing; nil while it is out of sight. Its corners are those of the whole place, so
    /// that writing is cut there; `itself` gives its own.
    func boardPlace(_ n:Int,itself:Bool = false) -> VideoPlace? {
        guard var v = panePlace(.board) else { return nil }
        v.pane = .slate(n); v.moving = v.moving || wall.moving
        let p = wall.rect(n), c = v.crop
        guard BoardWall.shows(p) else { return nil }
        if itself {
            let t = Tilt(v.corners), box = p.intersection(CGRect(x:0,y:0,width:1,height:1))
            guard box.width > 0.001, box.height > 0.001 else { return nil }
            v.corners = t.corners(box)
            let x = v.corners.map(\.x), y = v.corners.map(\.y)
            v.box = CGRect(x:x.min() ?? 0,y:y.min() ?? 0,width:(x.max() ?? 0)-(x.min() ?? 0),height:(y.max() ?? 0)-(y.min() ?? 0))
        } else { v.crop = CGRect(x:c.minX-p.minX/p.width*c.width,y:c.minY-p.minY/p.height*c.height,width:c.width/p.width,height:c.height/p.height) }
        return v
    }
    /// The boards in front of one of them while they pass each other.
    func boardsOver(_ n:Int) -> [VideoPlace] {
        guard wall.moving, !wall.front(n) else { return [] }
        return (0..<BoardWall.count).filter { $0 != n && BoardWall.column($0) == BoardWall.column(n) }.compactMap { boardPlace($0,itself:true) }
    }

    // MARK: their numbers
    static var numberSize: CGSize { CGSize(width:(24*uiScale).rounded(),height:(17*uiScale).rounded()) }
    static var numberGap: CGFloat { (4*uiScale).rounded() }
    /// Nine small numbers in the middle of the board's upper edge, only on this screen. They lie as the boards hang in the
    /// room: left and right, the ones above in the upper rows. When two boards pass each other, so do their numbers.
    func stepBoardNumbers(_ now:Double,mouse:CGPoint) {
        guard board.on, board.glide == nil, wall.back.at == 0, !wall.overview, guide.visible, let r = paneScreenRect(.board), r.width >= 170*Self.uiScale, r.height >= 130*Self.uiScale else {
            if boardNumbers?.isVisible == true { boardNumbers?.orderOut(nil) }
            return
        }
        if boardNumbers == nil { makeBoardNumbers() }
        guard let p = boardNumbers else { return }
        let across = CGFloat(BoardWall.columns), up = CGFloat(BoardWall.rows)
        let w = across*Self.numberSize.width+(across-1)*Self.numberGap, h = up*Self.numberSize.height+(up-1)*Self.numberGap
        let wide = Self.numberGap*2+Self.numberSize.width
        let edge = CGFloat(BoardPicture.frame)*(guide.screenCrop.map { max($0.width,$0.height) } ?? 1920)/1920
        let at = CGRect(x:(r.midX-w/2).rounded(),y:(r.maxY-edge-h-20*Self.uiScale).rounded(),width:w+wide,height:h)
        if p.frame != at { let new = p.frame.size != at.size; p.setFrame(at,display:true); if new { syncBoardNumbers() } }
        if !p.isVisible { present(p,isolated:isolated) }
        // Between the numbers one can take hold of the board.
        let pass = !overNumbers(mouse)
        if p.ignoresMouseEvents != pass { p.ignoresMouseEvents = pass }
        // Only the outline of the number of the board one sees. The mouse on it, with nothing being drawn, turns it into the
        // small numbers of all of them, and they stay until it has gone some way.
        let k = Self.uiScale, here = at.insetBy(dx:numbersOpen ? -26*k : -2*k,dy:numbersOpen ? -20*k : -2*k).contains(mouse) && !laser.drawing
        if !here { numbersAt = nil; numbersOpen = false }
        else if !numbersOpen {
            // A pen that only passes does not open them.
            let since = numbersAt ?? now; numbersAt = since
            if synthetic || now-since >= (laser.on ? 0.22 : 0.06) { numbersOpen = true } else { dirty = true }
        }
        let near = numbersOpen, want: CGFloat = laser.drawing ? 0.5 : 1
        if abs(p.alphaValue-want) > 0.01 { p.alphaValue += (want-p.alphaValue)*0.2; dirty = true } else if p.alphaValue != want { p.alphaValue = want }
        for b in numberButtons+[wallButton].compactMap({ $0 }) {
            let show: CGFloat = near ? 1 : 0, a = b.alphaValue
            if a != show { b.alphaValue = abs(a-show) < 0.02 || synthetic ? show : a+(show-a)*(show > a ? 0.22 : 0.09); dirty = true }
            if b.isHidden != (b.alphaValue == 0) { b.isHidden = b.alphaValue == 0 }
        }
        if let v = numberOutline {
            // In the middle of the board, over the place of the small ones.
            let side = h, box = CGRect(x:(w-side)/2,y:0,width:side,height:side)
            if v.frame != box { v.frame = box }
            if v.number != wall.current { v.number = wall.current }
            let show: CGFloat = near ? 0 : 1, a = v.alphaValue
            if a != show { v.alphaValue = abs(a-show) < 0.02 || synthetic ? show : a+(show-a)*0.2; dirty = true }
        }
    }
    var numberOutline: NumberOutline? { boardNumbers?.contentView?.subviews.first { $0 is NumberOutline } as? NumberOutline }
    private func makeBoardNumbers() {
        let p = Laser.overlay(CGRect(x:0,y:0,width:100,height:20),level:CropGuide.cameraLevel.rawValue)
        p.title = "MangoFrame boards"; p.ignoresMouseEvents = false
        let box = NSView(frame:CGRect(x:0,y:0,width:100,height:20)); box.wantsLayer = true
        box.addSubview(NumberOutline(frame:CGRect(x:0,y:0,width:50,height:50)))
        for n in 0..<BoardWall.count {
            let b = FrameButton(frame:CGRect(origin:.zero,size:Self.numberSize))
            b.isBordered = false; b.wantsLayer = true; b.title = "\(n+1)"; b.tag = n; b.toolTip = "Board \(n+1)"; b.setAccessibilityLabel("Board \(n+1)")
            b.layer?.cornerCurve = .continuous
            b.target = self; b.action = #selector(boardNumber(_:))
            box.addSubview(b)
        }
        let all = FrameButton(frame:CGRect(origin:.zero,size:Self.numberSize))
        all.isBordered = false; all.wantsLayer = true; all.title = ""; all.tag = Self.wallTag; all.toolTip = "All boards"; all.setAccessibilityLabel("All boards at once")
        all.layer?.cornerCurve = .continuous; all.target = self; all.action = #selector(wallAction(_:))
        box.addSubview(all)
        p.contentView = box
        boardNumbers = p; syncBoardNumbers()
    }
    /// Where the numbers can be clicked now.
    func overNumbers(_ m:CGPoint) -> Bool {
        guard let p = boardNumbers, p.isVisible, p.frame.contains(m) else { return false }
        let q = CGPoint(x:m.x-p.frame.minX,y:m.y-p.frame.minY)
        // A camera picture in front hides them.
        guard slab(at:m) == .board else { return false }
        return (numberButtons+[wallButton].compactMap { $0 }).contains { !$0.isHidden && $0.frame.insetBy(dx:-3,dy:-3).contains(q) }
    }
    var numberButtons: [FrameButton] { boardNumbers?.contentView?.subviews.compactMap { $0 as? FrameButton }.filter { $0.tag != Self.wallTag }.sorted { $0.tag < $1.tag } ?? [] }
    static let wallTag = 90
    var wallButton: FrameButton? { boardNumbers?.contentView?.subviews.first { ($0 as? FrameButton)?.tag == Self.wallTag } as? FrameButton }
    /// Each number where its board hangs.
    func placeBoardNumbers() {
        let s = Self.numberSize, g = Self.numberGap
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for b in numberButtons {
            let at = CGRect(x:CGFloat(BoardWall.column(b.tag))*(s.width+g),y:wall.high(b.tag)*(s.height+g),width:s.width,height:s.height)
            if b.frame != at { b.frame = at }
            let z: CGFloat = wall.front(b.tag) ? 1 : 0
            if b.layer?.zPosition != z { b.layer?.zPosition = z }
        }
        CATransaction.commit()
    }
    @objc func boardNumber(_ sender:NSButton) { showBoard(sender.tag) }
    func syncBoardNumbers() {
        placeBoardNumbers()
        if let b = wallButton {
            let s = Self.numberSize, g = Self.numberGap, k = Self.uiScale
            b.frame = CGRect(x:CGFloat(BoardWall.columns)*(s.width+g)+g,y:s.height+g,width:s.width,height:s.height)
            b.layer?.cornerRadius = 4.5*k; b.layer?.borderWidth = 1.1*k; b.layer?.borderColor = NSColor(white:0.95,alpha:0.55).cgColor
            b.layer?.backgroundColor = NSColor(white:0.05,alpha:0.66).cgColor
            b.imagePosition = .imageOnly
            b.image = NSImage(size:NSSize(width:14*k,height:12*k),flipped:false) { r in
                NSColor(white:0.96,alpha:0.9).setFill()
                for x in 0..<3 { for y in 0..<3 { NSBezierPath(roundedRect:CGRect(x:r.width*(0.01+0.34*CGFloat(x)),y:r.height*(0.02+0.34*CGFloat(y)),width:r.width*0.29,height:r.height*0.27),xRadius:0.8*k,yRadius:0.8*k).fill() } }
                return true
            }
        }
        let written = laser.boardsWritten
        for b in numberButtons {
            let on = b.tag == wall.current
            b.layer?.cornerRadius = 4.5*Self.uiScale; b.layer?.borderWidth = 1.1*Self.uiScale
            b.layer?.borderColor = on ? Self.accent.cgColor : NSColor(white:0.95,alpha:0.55).cgColor
            b.layer?.backgroundColor = NSColor(white:0.05,alpha:on ? 0.80 : 0.66).cgColor
            // What has something on it is a little brighter.
            let ink = on ? Self.accent : NSColor(white:0.96,alpha:written.contains(b.tag) ? 0.98 : 0.62)
            b.attributedTitle = NSAttributedString(string:"\(b.tag+1)",attributes:[.font:NSFont.systemFont(ofSize:(11*Self.uiScale).rounded(),weight:on || written.contains(b.tag) ? .bold : .medium),.foregroundColor:ink])
            b.setAccessibilityValue(on ? "Shown" : written.contains(b.tag) ? "Written on" : "Empty")
        }
    }
}

/// Which board one sees: its number as a thin outline, a little larger than the small numbers it turns into.
final class NumberOutline: NSView {
    var number = -1 { didSet { if number != oldValue { needsDisplay = true } } }
    /// How much of it shows.
    static var shows: CGFloat = 0.42
    override func hitTest(_ p:NSPoint) -> NSView? { nil }
    override func draw(_ dirty:NSRect) {
        let size = (bounds.height*0.62).rounded()
        var font = NSFont.systemFont(ofSize:size,weight:.bold)
        if let d = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor:d,size:size) { font = f }
        let t = NSAttributedString(string:"\(number+1)",attributes:[.font:font,.strokeWidth:3.6,.strokeColor:NSColor(white:0.97,alpha:Self.shows)]), s = t.size()
        t.draw(at:CGPoint(x:bounds.midX-s.width/2,y:bounds.midY-s.height/2))
    }
}

/// All boards at once, to choose one: this sheet lies over them, on this screen only, and marks the one under the mouse.
final class WallView: NSView {
    var cells = [CGRect]() { didSet { if cells != oldValue { needsDisplay = true } } }
    var current = 0 { didSet { needsDisplay = true } }
    private(set) var over: Int? { didSet { if over != oldValue { needsDisplay = true } } }
    var onPick: ((Int?)->Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
    }
    func cell(_ p:CGPoint) -> Int? { cells.firstIndex { $0.contains(p) } }
    override func mouseMoved(with event:NSEvent) { over = cell(convert(event.locationInWindow,from:nil)); FramePointer.look?() }
    override func mouseExited(with event:NSEvent) { over = nil }
    override func mouseDown(with event:NSEvent) {}
    override func mouseUp(with event:NSEvent) { onPick?(cell(convert(event.locationInWindow,from:nil))) }
    override func draw(_ dirty:NSRect) {
        let k = App.uiScale
        for (n,c) in cells.enumerated() {
            let hot = n == over, here = n == current
            if hot || here {
                let line = NSBezierPath(roundedRect:c.insetBy(dx:-2*k,dy:-2*k),xRadius:4*k,yRadius:4*k); line.lineWidth = (hot ? 3 : 1.5)*k
                App.accent.withAlphaComponent(hot ? 1 : 0.75).setStroke(); line.stroke()
            }
            let box = CGRect(x:c.minX+6*k,y:c.maxY-(22*k)-5*k,width:26*k,height:22*k)
            NSColor(white:0.05,alpha:0.66).setFill(); NSBezierPath(roundedRect:box,xRadius:5*k,yRadius:5*k).fill()
            let t = NSAttributedString(string:"\(n+1)",attributes:[.font:NSFont.systemFont(ofSize:14*k,weight:.bold),.foregroundColor:hot || here ? App.accent : NSColor(white:0.96,alpha:0.9)]), s = t.size()
            t.draw(at:CGPoint(x:box.midX-s.width/2,y:box.midY-s.height/2))
        }
    }
}

extension App {
    @objc func wallAction(_ sender:Any?) { seeWall(!wall.overview) }
    /// One steps back and sees all the boards, with what is on them; a click on one goes there. The audience sees it too.
    func seeWall(_ on:Bool,pick n:Int? = nil) {
        guard on != wall.overview, !on || board.on else { return }
        let now = synthetic && !slowInTests || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        wall.step(CACurrentMediaTime())
        if let n, n != wall.current { wall.show(n,now:true) }
        wall.overview(on,now:now)
        wallMoved(); syncBoardNumbers(); startCameraLink(); pace()
    }
    func stepWallView(_ now:Double) {
        if !board.on, wall.overview || wall.back.at > 0 { wall.overview(false,now:true); wallMoved() }
        guard wall.overview, wall.back.at > 0.55, board.glide == nil, guide.visible, let crop = guide.screenCrop, let s = source else {
            if wallPanel?.isVisible == true { wallPanel?.orderOut(nil) }
            return
        }
        if wallPanel == nil {
            let p = Laser.overlay(crop,level:CropGuide.cameraLevel.rawValue), v = WallView(frame:CGRect(origin:.zero,size:crop.size))
            p.title = "MangoFrame all boards"; p.contentView = v; p.ignoresMouseEvents = false; p.backgroundColor = NSColor(white:0,alpha:0.01)
            v.onPick = { [weak self] n in self?.seeWall(false,pick:n) }
            wallPanel = p; wallView = v
        }
        guard let p = wallPanel, let v = wallView, let r = paneScreenRect(.board) else { return }
        if p.frame != r { p.setFrame(r,display:true) }
        let at = position(s.frame)
        v.cells = (0..<BoardWall.count).map { n in
            guard let b = boardPlace(n,itself:true)?.box else { return .zero }
            return CGRect(x:at.minX+b.minX-r.minX,y:at.maxY-b.maxY-r.minY,width:b.width,height:b.height)
        }
        if v.current != wall.current { v.current = wall.current }
        p.alphaValue = min(1,max(0,(wall.back.at-0.55)/0.4))
        if !p.isVisible { present(p,isolated:isolated) }
    }
}
