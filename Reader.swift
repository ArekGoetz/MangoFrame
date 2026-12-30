import AppKit
import PDFKit
import MetalKit
import UniformTypeIdentifiers

/// A panel that can take the keyboard without making MangoFrame the active app. MangoFrame has no Edit menu, so the usual
/// keys for text are handed on here.
final class KeyPanel: NSPanel {
    var onEscape: (()->Void)?
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender:Any?) { onEscape?() }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command,.option,.control,.shift]) == .command, firstResponder is NSText {
            let edit: [String:Selector] = ["v":#selector(NSText.paste(_:)),"c":#selector(NSText.copy(_:)),"x":#selector(NSText.cut(_:)),"a":#selector(NSText.selectAll(_:))]
            if let key = event.charactersIgnoringModifiers?.lowercased(), let action = edit[key], NSApp.sendAction(action,to:nil,from:self) { return true }
        }
        return super.performKeyEquivalent(with:event)
    }
    /// Somebody is typing into a field of this panel.
    var typing: Bool { isVisible && isKeyWindow && firstResponder is NSText }
    static func make(_ title:String,_ frame:CGRect,level:NSWindow.Level) -> KeyPanel {
        let p = KeyPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.title = title; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.isMovable = false
        p.level = level; p.appearance = NSAppearance(named:.darkAqua)
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        return p
    }
}

/// Takes a PDF, or a link to one, that is dropped on it.
final class DropView: NSView {
    var onDrop: ((URL)->Void)?, onHover: ((Bool)->Void)?
    override init(frame:NSRect) { super.init(frame:frame); registerForDraggedTypes([.fileURL,.URL]) }
    required init(coder:NSCoder) { fatalError() }
    static func url(_ s:NSDraggingInfo) -> URL? {
        let all = s.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:nil) as? [URL] ?? []
        return all.first { !$0.isFileURL || $0.pathExtension.lowercased() == "pdf" }
    }
    override func draggingEntered(_ s:NSDraggingInfo) -> NSDragOperation { let ok = Self.url(s) != nil; onHover?(ok); return ok ? .copy : [] }
    override func draggingExited(_ s:NSDraggingInfo?) { onHover?(false) }
    override func draggingEnded(_ s:NSDraggingInfo) { onHover?(false) }
    override func performDragOperation(_ s:NSDraggingInfo) -> Bool {
        guard let u = Self.url(s) else { return false }
        DispatchQueue.main.async { [weak self] in self?.onDrop?(u) }
        return true
    }
}

/// A PDF as slides. In its pane lie the page that is talked about and, in a corner, one to look back at (Deck). MangoFrame
/// draws the pages itself, here and for the audience. Their paper is see-through over one another, but not over what lies
/// under the pane, which has the paper's colour. The strip with the buttons and the row of small pages are only here.
/// Writing on a page belongs to the page.
final class Reader: NSObject, NSTextFieldDelegate {
    private(set) var strip: KeyPanel?, chooser: KeyPanel?
    private(set) var document: PDFDocument?, id = 0, name = ""
    private(set) var shown = false
    var asking: Bool { chooser?.isVisible == true }
    var typing: Bool { chooser?.typing == true }
    let field = NSTextField(), note = NSTextField(labelWithString:""), counter = NSTextField(labelWithString:"")
    private let zone = CAShapeLayer(), stack = NSStackView()
    private var secondButton = FrameButton(), widthButton = FrameButton()
    private var loading: URLSessionDataTask?
    /// Something about the pages looks different now; and whether they are to be shown at all.
    var moved: (()->Void)?, changed: (()->Void)?
    private var isolated = false, stripUntil = -1e9

    // MARK: how the pages lie
    private(set) var deck = Deck()
    /// Each page's own shape (width to height), and the part of it that shows: a third of the margins that all pages have.
    private(set) var shapes = [CGFloat](), cut = CGRect(x:0,y:0,width:1,height:1)
    private var stepped = -1e9
    var moving: Bool { shown && (deck.moving || paper != paperGoal) }
    /// The pane's shape, asked for when it matters.
    var shape: (()->CGFloat)?
    private func fit() { deck.fit(shape?() ?? 9.0/16) }
    /// After any change of the deck: `now` puts everything into its place at once.
    private func did() {
        lookAtPaper(); count(); moved?()
    }
    private func change(_ f:(inout Deck)->Void) {
        if !deck.moving { stepped = CACurrentMediaTime() }
        deck.still = isolated && !slowly || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        fit(); f(&deck); did()
    }
    /// The checks see everything arrive at once, except where they look at just that.
    var slowly = false
    func step(_ now:Double) {
        guard shown || !deck.slots.isEmpty else { return }
        let r = shape?() ?? 9.0/16
        if abs(r-deck.ratio) > 1e-6 { deck.fit(r); moved?() }
        guard moving else { return }
        let dt = min(0.05,max(0,now-stepped)); stepped = now
        deck.step(dt)
        if paper != paperGoal {
            paper += (paperGoal-paper)*Float(1-exp(-dt/0.12))
            let off = paperGoal-paper
            if abs(off.x)+abs(off.y)+abs(off.z) < 0.006 { paper = paperGoal }
        }
        moved?()
    }
    var page: Int { deck.mainPage }
    func go(_ n:Int,from b:CGRect? = nil) { change { $0.go(n,from:b) } }
    func swap() { change { $0.swap() } }
    func pin(_ n:Int?,from b:CGRect? = nil) { change { $0.pin(n,from:b) } }
    func setSecond(_ on:Bool) { change { $0.setSecond(on) } }
    func drag(_ phase:Int,_ n:Int,_ dx:CGFloat,_ dy:CGFloat) { change { $0.drag(phase,n,dx,dy) } }
    func offer(_ n:Int,from b:CGRect? = nil) { change { $0.offer(n,from:b) } }
    func pull(_ phase:Int,_ n:Int,_ box:CGRect,_ dx:CGFloat,_ dy:CGFloat) { change { $0.pull(phase,n,box,dx,dy) } }
    /// The page that is presented, or both where two are equally large.
    var mains: Set<Int> {
        if let n = deck.coming { return [deck.current,n] }
        let main = deck.mainPage
        guard let a = deck.slots[main], let b = deck.slots.first(where:{ $0.key != main && !$0.value.leaving && ($0.value.role == .corner || $0.value.role == .aside) }) else { return [main] }
        return b.value.w.goal/b.value.aspect > 0.9*a.w.goal/a.aspect ? [main,b.key] : [main]
    }

    /// Larger or smaller around a spot of the pane, given in shares of it.
    func zoom(to z:CGFloat,around p:CGPoint = CGPoint(x:0.5,y:0.5)) { sizedAt = CACurrentMediaTime(); change { d in d.enlarge(to:z,around:CGPoint(x:p.x,y:p.y*d.ratio)) } }
    private var turned = CGPoint.zero, turnedAt = -1e9, locked = false
    /// The wheel, in widths of the pane. An enlarged page moves; at its end, or where the whole page shows, it turns pages:
    /// one for each push.
    func scroll(_ dx:CGFloat,_ dy:CGFloat,pushing:Bool,_ now:Double) {
        if now-turnedAt > 0.25 { turned = .zero; locked = false }
        turnedAt = now
        var rest = CGPoint(x:dx,y:dy)
        let over = deck.overflows
        if over.down || over.across { change { d in rest = d.scroll(dx,dy) }; if abs(rest.y) < abs(dy)*0.5, dy != 0 { turned = .zero; locked = true } }
        guard pushing, !locked else { return }
        turned.x += over.across ? 0 : rest.x; turned.y += rest.y
        let way = abs(turned.y) >= abs(turned.x) ? -turned.y : -turned.x
        guard abs(way) > (over.down ? 0.07 : 0.035) else { return }
        locked = true; turned = .zero
        let n = deck.current+(way > 0 ? 1 : -1)
        if shapes.indices.contains(n) { change { $0.go(n,atEnd:way < 0 && over.down) } }
    }
    /// A page's box in shares of the pane, and the part of the page in it. The large one goes on beyond its edges, so that
    /// one can write beside it too.
    func part(_ n:Int) -> (box:CGRect,part:CGRect)? {
        guard let s = deck.slots[n], s.alpha.at > 0 else { return nil }
        let r = deck.ratio, b = s.box, q = CGRect(x:b.minX,y:b.minY/r,width:b.width,height:b.height/r)
        guard s.role == .main else { return (q,cut) }
        return (CGRect(x:0,y:0,width:1,height:1),CGRect(x:cut.minX-q.minX/q.width*cut.width,y:cut.minY-q.minY/q.height*cut.height,width:cut.width/q.width,height:cut.height/q.height))
    }
    /// The page at a spot of the pane, given in shares of it: the one in front there, else the large one.
    func page(at p:CGPoint) -> Int { deck.page(at:CGPoint(x:p.x,y:p.y*deck.ratio)) ?? deck.mainPage }
    func small(at p:CGPoint) -> Int? { deck.page(at:CGPoint(x:p.x,y:p.y*deck.ratio)).flatMap { deck.slots[$0]?.role == .main ? nil : $0 } }
    func alpha(_ n:Int) -> CGFloat { deck.slots[n]?.alpha.at ?? 0 }

    // MARK: the pages as pictures
    private struct Sheet { let texture: MTLTexture, pixels: Int, light: [UInt8], columns: Int, paper: SIMD3<Float>, busy: [Bool] }
    private var sheets = [Int:Sheet](), drawing = Set<Int>(), sizedAt = -1e9
    private let work = DispatchQueue(label:"lecture.pdf",qos:.userInitiated)
    /// The pane's colour: the paper of the page in it.
    private(set) var paper = SIMD3<Float>(1,1,1)
    private var paperGoal = SIMD3<Float>(1,1,1)
    private func lookAtPaper() {
        if let s = sheets[deck.mainPage] { paperGoal = s.paper }
        if deck.still { paper = paperGoal }
    }
    /// How much of a part of a page (shares of the part that shows) has something on it.
    private func busy(_ n:Int,_ r:CGRect) -> CGFloat {
        guard let s = sheets[n] else { return 0 }
        let rows = s.busy.count/s.columns
        func range(_ a:CGFloat,_ b:CGFloat,_ n:Int) -> Range<Int> { let i = max(0,min(n,Int(a*CGFloat(n)))); return i..<max(i,min(n,Int((b*CGFloat(n)).rounded(.up)))) }
        let xs = range(cut.minX+r.minX*cut.width,cut.minX+r.maxX*cut.width,s.columns), ys = range(cut.minY+r.minY*cut.height,cut.minY+r.maxY*cut.height,rows)
        guard !xs.isEmpty, !ys.isEmpty else { return 0 }
        var sum = 0
        for y in ys { for x in xs where s.busy[y*s.columns+x] { sum += 1 } }
        return CGFloat(sum)/CGFloat(xs.count*ys.count)
    }
    /// Puts a drawn page where the graphics processor can use it.
    var texture: ((UnsafeRawPointer,Int,Int,Int)->MTLTexture?)?
    private lazy var blank: MTLTexture? = { let white: [UInt8] = [255,255,255,255]; return white.withUnsafeBytes { texture?($0.baseAddress!,1,1,4) } }()
    /// For the renderer, from the back to the front.
    func views(_ ratio:CGFloat) -> [Renderer.PageView] {
        // Alone at the bottom, the large page needs no paper of its own: the pane has the same colour.
        let alone = !deck.slots.contains { $0.value.leaving }
        return deck.order.compactMap { n in
            guard let s = deck.slots[n], s.alpha.at > 0, let t = sheets[n]?.texture ?? blank else { return nil }
            let b = s.box, r = deck.ratio
            return Renderer.PageView(texture:t,number:n,box:CGRect(x:b.minX,y:b.minY/r,width:b.width,height:b.height/r),part:cut,alpha:Float(s.alpha.at),back:s.role == .main && alone && !s.travelling ? 0 : Float(s.back.at),
                                     paper:sheets[n]?.paper ?? SIMD3<Float>(1,1,1),line:1,rim:CGRect(x:b.minX,y:b.minY/r,width:b.width,height:b.height/r))
        }
    }
    static func size(_ p:PDFPage) -> CGSize {
        let s = p.bounds(for:.cropBox).size
        return p.rotation%180 == 0 ? s : CGSize(width:s.height,height:s.width)
    }
    /// Draws the pages that show, and those around them, for a pane this many pixels wide, in the background.
    func prepare(_ pixels:CGFloat,_ now:Double) {
        guard shown, let d = document else { return }
        let settled = (now-sizedAt > 0.2 || now < sizedAt) && deck.holding == nil, c = deck.current
        let near = [c+1,c-1,c+2], on = deck.order.reversed().filter { deck.slots[$0]?.leaving == false }
        let want = on+near.filter { shapes.indices.contains($0) && !on.contains($0) }
        for n in sheets.keys where !want.contains(n) && deck.slots[n] == nil && abs(n-c) > 3 { sheets[n] = nil }
        for n in want where !drawing.contains(n) {
            // A page that is small now has been large or will be: it is drawn for that. Never more than about 14 million points.
            let large = min(1,deck.ratio*deck.aspects[n]), goal = deck.slots[n].map { max($0.w.goal,large) } ?? large
            let most = min(4096,(14e6*shapes[n]).squareRoot()), size = Int(min(most,(pixels*goal/cut.width/128).rounded(.up)*128))
            if let s = sheets[n], !settled || s.pixels == size || s.pixels > size && s.pixels < 2*size { continue }
            guard let page = d.page(at:n) else { continue }
            drawing.insert(n)
            let doc = id, make = texture
            let draw = { () -> Sheet? in Self.sheet(page,width:max(64,size),make) }
            if isolated { drawing.remove(n); sheets[n] = draw(); arrived(n); continue }
            work.async { [weak self] in
                let s = draw()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.drawing.remove(n)
                    guard self.id == doc, let s else { return }
                    let first = self.sheets[n] == nil
                    self.sheets[n] = s
                    if first { self.arrived(n) } else { self.moved?() }
                }
            }
        }
    }
    /// A page is drawn for the first time: what lies over it may find a better place.
    private func arrived(_ n:Int) { if deck.slots[n] != nil { change { $0.refresh() } } else { moved?() } }
    /// The margins that all pages have in common, looked for on up to 24 of them, small and in the background.
    private func findMargins(_ d:PDFDocument) {
        let n = d.pageCount, some = n <= 24 ? Array(0..<n) : (0..<24).map { $0*(n-1)/23 }, doc = id
        let pages = some.compactMap { d.page(at:$0) }
        let look = { () -> CGRect in
            var a = CGPoint(x:1,y:1), b = CGPoint.zero
            for p in pages { if let r = Self.content(p) { a.x = min(a.x,r.minX); a.y = min(a.y,r.minY); b.x = max(b.x,r.maxX); b.y = max(b.y,r.maxY) } }
            return Self.trimmed(a.x < b.x && a.y < b.y ? CGRect(x:a.x,y:a.y,width:b.x-a.x,height:b.y-a.y) : CGRect(x:0,y:0,width:1,height:1))
        }
        func use(_ r:CGRect,now:Bool) { cut = r; let a = shapes.map { $0*r.width/r.height }; change { $0.reshape(a,now:now) } }
        if isolated { use(look(),now:true); return }
        let asked = CACurrentMediaTime()
        work.async { [weak self] in let r = look(); DispatchQueue.main.async { if let self, self.id == doc { use(r,now:CACurrentMediaTime()-asked < 0.25) } } }
    }
    /// The part of a page to show, given the part that has something on it: a third of each margin stays.
    static func trimmed(_ r:CGRect) -> CGRect {
        let k: CGFloat = 1.0/3, x = r.minX*(1-k), y = r.minY*(1-k)
        // At least a hundredth of the page on every side, as far as the page goes.
        let least: CGFloat = 0.01, a = max(0,min(x,r.minX-least)), b = max(0,min(y,r.minY-least))
        return CGRect(x:a,y:b,width:min(1,max(1-(1-r.maxX)*(1-k),r.maxX+least))-a,height:min(1,max(1-(1-r.maxY)*(1-k),r.maxY+least))-b)
    }
    /// A small picture of a page.
    static func picture(_ page:PDFPage,width w:Int) -> CGContext? {
        let s = size(page)
        guard s.width > 0, s.height > 0 else { return nil }
        let h = max(1,min(16384,Int((s.height*CGFloat(w)/s.width).rounded())))
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:w,height:h))
        ctx.scaleBy(x:CGFloat(w)/s.width,y:CGFloat(h)/s.height)
        ctx.interpolationQuality = .high
        page.draw(with:.cropBox,to:ctx)
        return ctx
    }
    /// The commonest colour of a picture (blue, green, red), averaged over everything close to it.
    static func paper(_ p:UnsafePointer<UInt8>,_ w:Int,_ h:Int,_ row:Int) -> SIMD3<Int> {
        var count = [Int:(n:Int,sum:SIMD3<Int>)]()
        let step = max(1,w/120)
        for y in stride(from:0,to:h,by:step) { for x in stride(from:0,to:w,by:step) {
            let i = y*row+x*4, v = SIMD3<Int>(Int(p[i]),Int(p[i+1]),Int(p[i+2]))
            let k: Int = (v.x>>4)*256+(v.y>>4)*16+(v.z>>4), old = count[k] ?? (0,.zero)
            count[k] = (old.n+1,old.sum &+ v)
        } }
        guard let most = count.values.max(by:{ $0.n < $1.n }) else { return SIMD3(255,255,255) }
        return SIMD3(most.sum.x/most.n,most.sum.y/most.n,most.sum.z/most.n)
    }
    private static func far(_ p:UnsafePointer<UInt8>,_ i:Int,_ c:SIMD3<Int>) -> Bool { abs(Int(p[i])-c.x)+abs(Int(p[i+1])-c.y)+abs(Int(p[i+2])-c.z) > 40 }
    /// The box around everything on a page that is not plain paper, in shares of the page.
    static func content(_ page:PDFPage) -> CGRect? {
        guard let ctx = picture(page,width:260), let base = ctx.data else { return nil }
        let w = ctx.width, h = ctx.height, row = ctx.bytesPerRow, p = UnsafePointer(base.assumingMemoryBound(to:UInt8.self)), c = paper(p,w,h,row)
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where far(p,y*row+x*4,c) { x0 = min(x0,x); x1 = max(x1,x); y0 = min(y0,y); y1 = max(y1,y) } }
        guard x1 >= x0, y1 >= y0 else { return nil }
        let W = CGFloat(w), H = CGFloat(h)
        return CGRect(x:CGFloat(x0)/W,y:CGFloat(y0)/H,width:CGFloat(x1-x0+1)/W,height:CGFloat(y1-y0+1)/H)
    }
    private static func sheet(_ page:PDFPage,width w:Int,_ make:((UnsafeRawPointer,Int,Int,Int)->MTLTexture?)?) -> Sheet? {
        let s = size(page)
        guard let ctx = picture(page,width:w), let base = ctx.data else { return nil }
        let h = ctx.height, row = ctx.bytesPerRow
        // How light it is, in a coarse grid, for the ink written on it.
        let columns = 40, rows = max(1,Int((CGFloat(columns)*s.height/s.width).rounded())), p = base.assumingMemoryBound(to:UInt8.self)
        var light = [UInt8](repeating:255,count:columns*rows)
        for j in 0..<rows { for i in 0..<columns {
            var sum = 0
            for b in 0..<4 { for a in 0..<4 {
                let x = min(w-1,(4*i+a)*w/(4*columns)), y = min(h-1,(4*j+b)*h/(4*rows)), q = y*row+x*4
                sum += (11*Int(p[q])+59*Int(p[q+1])+30*Int(p[q+2]))/100
            } }
            light[j*columns+i] = UInt8(sum/16)
        } }
        let c = paper(UnsafePointer(p),w,h,row), fine = max(1,w/800)
        var busy = [Bool](repeating:false,count:columns*rows)
        for y in stride(from:0,to:h,by:fine) { let j = min(rows-1,y*rows/h); for x in stride(from:0,to:w,by:fine) where far(UnsafePointer(p),y*row+x*4,c) { busy[j*columns+min(columns-1,x*columns/w)] = true } }
        guard let t = make?(base,w,h,row) else { return nil }
        return Sheet(texture:t,pixels:w,light:light,columns:columns,paper:SIMD3<Float>(Float(c.z),Float(c.y),Float(c.x))/255,busy:busy)
    }
    /// How light a page is at a spot (0 black to 1 white).
    func light(_ n:Int,_ uv:CGPoint) -> CGFloat {
        guard let s = sheets[n] else { return 1 }
        let x = min(s.columns-1,max(0,Int(uv.x*CGFloat(s.columns)))), rows = s.light.count/s.columns, y = min(rows-1,max(0,Int(uv.y*CGFloat(rows))))
        return CGFloat(s.light[y*s.columns+x])/255
    }
    /// A click on a link: to its page here, or into the browser. `uv` in shares of the page.
    func click(_ n:Int,_ uv:CGPoint) -> Bool {
        guard let page = document?.page(at:n) else { return false }
        let s = Self.size(page), there = page.transform(for:.cropBox)
        let p = CGPoint(x:uv.x*s.width,y:(1-uv.y)*s.height).applying(there.inverted())
        guard let a = page.annotation(at:p) else { return false }
        if let url = a.url ?? (a.action as? PDFActionURL)?.url { if !isolated { NSWorkspace.shared.open(url) }; return true }
        guard let to = a.destination ?? (a.action as? PDFActionGoTo)?.destination, let page = to.page, let d = document else { return false }
        let m = d.index(for:page)
        guard shapes.indices.contains(m) else { return false }
        go(m)
        return true
    }

    /// What somebody typed or pasted as an address. A bare name gets https, an arXiv page becomes its PDF.
    static func address(_ typed:String) -> URL? {
        var s = typed.trimmingCharacters(in:CharacterSet(charactersIn:" \n\t\"'<>"))
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("/") || s.hasPrefix("~") { return URL(fileURLWithPath:(s as NSString).expandingTildeInPath) }
        if s.lowercased().hasPrefix("file://") { return URL(string:s) }
        if s.lowercased().hasPrefix("http://") { s = "https://"+s.dropFirst(7) }
        else if !s.lowercased().hasPrefix("https://") {
            guard !s.contains("://"), s.contains("."), !s.contains(" ") else { return nil }
            s = "https://"+s
        }
        guard var c = URLComponents(string:s), let host = c.host, host.contains(".") else { return nil }
        if host.hasSuffix("arxiv.org"), c.path.hasPrefix("/abs/") { c.path = "/pdf/"+c.path.dropFirst(5) }
        return c.url
    }

    // MARK: opening
    func ask(over crop:CGRect,isolated:Bool) {
        self.isolated = isolated
        if chooser == nil { makeChooser() }
        guard let p = chooser else { return }
        note.stringValue = ""; field.stringValue = ""
        p.setFrameOrigin(CGPoint(x:(crop.midX-p.frame.width/2).rounded(),y:(crop.midY-p.frame.height/2).rounded()))
        present(p,isolated:isolated)
        if !isolated { p.makeKey(); p.makeFirstResponder(field) }
        changed?()
    }
    func stopAsking() { loading?.cancel(); loading = nil; chooser?.orderOut(nil); changed?() }
    @objc func goAction(_ sender:Any?) {
        guard let u = Self.address(field.stringValue) else { note.stringValue = field.stringValue.isEmpty ? "" : "That does not look like an address."; return }
        open(u)
    }
    @objc func chooseAction(_ sender:Any?) {
        NSApp.activate(ignoringOtherApps:true)
        let o = NSOpenPanel(); o.allowedContentTypes = [.pdf]; o.allowsMultipleSelection = false; o.level = .modalPanel
        if o.runModal() == .OK, let u = o.url { open(u) }
    }
    static let most: Int64 = 400_000_000
    func open(_ u:URL) {
        loading?.cancel(); loading = nil
        if u.isFileURL {
            guard let d = PDFDocument(url:u) else { note.stringValue = "“\(u.lastPathComponent)” is not a PDF that can be read."; return }
            show(d,name:u.lastPathComponent,key:u.path)
            return
        }
        note.stringValue = "Loading…"
        var ask = URLRequest(url:u); ask.timeoutInterval = 30
        let task = URLSession.shared.dataTask(with:ask) { [weak self] data,answer,error in
            DispatchQueue.main.async {
                guard let self, self.loading?.originalRequest?.url == u else { return }
                self.loading = nil
                if let error { self.note.stringValue = error.localizedDescription; return }
                let code = (answer as? HTTPURLResponse)?.statusCode ?? 200
                guard code < 400 else { self.note.stringValue = code == 404 ? "There is nothing at that address (404)." : "The site did not hand it out (\(code))."; return }
                guard let data, let d = PDFDocument(data:data) else { self.note.stringValue = "What is at that address is not a PDF."; return }
                self.show(d,name:u.lastPathComponent,key:u.absoluteString)
            }
        }
        loading = task; task.resume()
    }
    /// The frame, for the panel that asks.
    var room: (()->CGRect?)?
    func show(_ d:PDFDocument,name:String,key:String) {
        guard d.pageCount > 0 else { note.stringValue = "This PDF has no pages."; return }
        if d.isLocked { note.stringValue = "This PDF needs a password. Open it in Preview."; return }
        document = d; self.name = name
        // The same file later is the same document: its writing is still there.
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h = (h ^ UInt64(b))&*1099511628211 }
        id = Int(truncatingIfNeeded:h)
        sheets = [:]; drawing = []; thumbs = [:]; thumbing = []
        shapes = (0..<d.pageCount).map { n in
            let s = d.page(at:n).map(Self.size) ?? CGSize(width:3,height:4)
            return s.height > 0 ? min(50,max(0.05,s.width/s.height)) : 0.75
        }
        cut = CGRect(x:0,y:0,width:1,height:1)
        deck.busy = { [weak self] n,r in self?.busy(n,r) ?? 0 }
        fit(); deck.open(shapes)
        findMargins(d)
        if strip == nil { makeStrip() }
        chooser?.orderOut(nil)
        reveal()
    }
    func reveal() {
        guard document != nil else { return }
        shown = true
        count(); changed?(); moved?()
    }
    func hide() {
        guard shown else { return }
        shown = false
        strip?.orderOut(nil)
        changed?(); moved?()
    }
    private func count() {
        guard document != nil else { return }
        let words = "\(deck.mainPage+1) / \(shapes.count)"
        if counter.stringValue != words { counter.stringValue = words }
        secondButton.contentTintColor = deck.second ? App.accent : NSColor(white:0.96,alpha:0.95)
        widthButton.contentTintColor = deck.wide ? App.accent : NSColor(white:0.96,alpha:0.95)
    }
    @objc func back(_ sender:Any?) { turn(-1) }
    @objc func on(_ sender:Any?) { turn(1) }
    /// The next page or the one before. While another page has the large place, the presented one comes back first.
    func turn(_ d:Int) {
        let n = deck.current+d
        if deck.swapped, d < 0 { swap() } else if shapes.indices.contains(n) { go(n) }
    }
    @objc func larger(_ sender:Any?) { sizedAt = CACurrentMediaTime(); change { d in d.enlarge(to:d.zoom*1.25,around:CGPoint(x:0.5,y:d.ratio/2),soft:true) } }
    @objc func smaller(_ sender:Any?) { sizedAt = CACurrentMediaTime(); change { d in d.enlarge(to:d.zoom/1.25,around:CGPoint(x:0.5,y:d.ratio/2),soft:true) } }
    @objc func fitAction(_ sender:Any?) { sizedAt = CACurrentMediaTime(); change { $0.setWide(!$0.wide) } }
    @objc func secondAction(_ sender:Any?) { setSecond(!deck.second) }

    // MARK: small pictures of the pages, for the row along the frame
    private var thumbs = [Int:CGImage](), thumbing = Set<Int>()
    private let thumbWork = DispatchQueue(label:"lecture.pdf.small",qos:.utility)
    /// A page's small picture, or nil until it is drawn. `arrived` is called then.
    func thumb(_ n:Int,_ arrived:@escaping ()->Void) -> CGImage? {
        if let t = thumbs[n] { return t }
        guard !thumbing.contains(n), let page = document?.page(at:n) else { return nil }
        if isolated { thumbs[n] = Self.picture(page,width:480)?.makeImage(); return thumbs[n] }
        thumbing.insert(n)
        let doc = id
        thumbWork.async { [weak self] in
            let i = Self.picture(page,width:480)?.makeImage()
            DispatchQueue.main.async {
                guard let self, self.id == doc else { return }
                self.thumbing.remove(n)
                if self.thumbs.count > 140 { for k in self.thumbs.keys where abs(k-n) > 60 { self.thumbs[k] = nil } }
                self.thumbs[n] = i; arrived()
            }
        }
        return nil
    }
    @objc func other(_ sender:Any?) { if let r = room?() { ask(over:r,isolated:isolated) } }
    @objc func shut(_ sender:Any?) { hide() }
    @objc func stopAction(_ sender:Any?) { stopAsking() }

    private func button(_ symbol:String,_ tip:String,_ action:Selector,width:CGFloat = 26) -> FrameButton {
        let b = FrameButton()
        b.isBordered = false; b.title = ""; b.imagePosition = .imageOnly; b.contentTintColor = NSColor(white:0.96,alpha:0.95)
        b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:tip)?.withSymbolConfiguration(.init(pointSize:13,weight:.medium))
        if b.image == nil { b.title = tip; b.imagePosition = .noImage }
        if symbol == "xmark" { App.dressClose(b) }
        b.toolTip = tip; b.setAccessibilityLabel(tip); b.target = self; b.action = action
        b.widthAnchor.constraint(equalToConstant:width).isActive = true; b.heightAnchor.constraint(equalToConstant:24).isActive = true
        return b
    }
    private func makeStrip() {
        let p = KeyPanel.make("MangoFrame PDF controls",CGRect(x:0,y:0,width:300,height:32),level:NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+1))
        p.isOpaque = false; p.backgroundColor = .clear; p.becomesKeyOnlyIfNeeded = true
        counter.font = .monospacedDigitSystemFont(ofSize:12,weight:.semibold); counter.textColor = NSColor(white:0.96,alpha:0.95); counter.alignment = .center
        counter.widthAnchor.constraint(greaterThanOrEqualToConstant:62).isActive = true
        secondButton = button("rectangle.inset.bottomleft.filled","Second page",#selector(secondAction(_:)))
        widthButton = button("arrow.left.and.right","Whole width",#selector(fitAction(_:)))
        for v in [button("chevron.left","Page back",#selector(back(_:))),counter,button("chevron.right","Next page",#selector(on(_:))),
                  button("minus","Smaller",#selector(smaller(_:))),button("plus","Larger",#selector(larger(_:))),widthButton,secondButton,
                  button("folder","Another PDF",#selector(other(_:))),button("xmark","Close",#selector(shut(_:)))] as [NSView] { stack.addArrangedSubview(v) }
        stack.orientation = .horizontal; stack.spacing = 3; stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top:3,left:7,bottom:3,right:7)
        stack.wantsLayer = true; stack.layer?.backgroundColor = App.barShade.cgColor; stack.layer?.cornerRadius = 8
        p.contentView = stack
        strip = p
    }
    /// The strip hangs in the middle of the pane's upper edge while the mouse is near that edge, and goes where the pane goes.
    /// With a pen in hand only right at the edge, so it does not come up under the writing.
    func update(_ now:Double,over pane:CGRect?,in crop:CGRect?,mouse:CGPoint,writing:Bool) {
        guard shown, let pane, let crop, let s = strip else { if let s = strip, s.isVisible { s.orderOut(nil) }; return }
        let high: CGFloat = min(pane.height*0.4,writing ? 16 : 90), zone = CGRect(x:pane.minX,y:pane.maxY-high,width:pane.width,height:high+1)
        if zone.contains(mouse) || s.isVisible && s.frame.insetBy(dx:-8,dy:-8).contains(mouse) { stripUntil = now+0.8 }
        guard now < stripUntil else { if s.isVisible { s.orderOut(nil) }; return }
        let fit = stack.fittingSize, w = fit.width.rounded(.up), h = fit.height.rounded(.up)
        let at = CGRect(x:min(crop.maxX-w,max(crop.minX,pane.midX-w/2)).rounded(),y:(pane.maxY-h-5).rounded(),width:w,height:h)
        if s.frame != at { s.setFrame(at,display:true) }
        if !s.isVisible { present(s,isolated:isolated) }
    }
    private func makeChooser() {
        let size = CGSize(width:460,height:214)
        let p = KeyPanel.make("MangoFrame open PDF",CGRect(origin:.zero,size:size),level:NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+2))
        p.isOpaque = false; p.backgroundColor = .clear; p.isMovable = true; p.isMovableByWindowBackground = true
        p.onEscape = { [weak self] in self?.stopAsking() }
        let v = DropView(frame:CGRect(origin:.zero,size:size))
        v.wantsLayer = true; v.layer?.backgroundColor = NSColor(white:0.09,alpha:0.94).cgColor; v.layer?.cornerRadius = 12
        zone.frame = CGRect(x:18,y:84,width:size.width-36,height:92)
        zone.path = CGPath(roundedRect:zone.bounds,cornerWidth:9,cornerHeight:9,transform:nil)
        zone.fillColor = NSColor(white:1,alpha:0.04).cgColor; zone.strokeColor = NSColor(white:1,alpha:0.4).cgColor; zone.lineWidth = 1.5; zone.lineDashPattern = [7,5]
        v.layer?.addSublayer(zone)
        let drop = NSTextField(labelWithString:"Drop a PDF here")
        drop.font = .systemFont(ofSize:16,weight:.semibold); drop.textColor = NSColor(white:0.96,alpha:0.95); drop.alignment = .center
        drop.frame = CGRect(x:18,y:130,width:size.width-36,height:24); v.addSubview(drop)
        func plain(_ t:String,_ a:Selector,_ r:CGRect) -> NSButton {
            let b = NSButton(title:t,target:self,action:a); b.bezelStyle = .rounded; b.frame = r; v.addSubview(b); return b
        }
        _ = plain("Choose…",#selector(chooseAction(_:)),CGRect(x:size.width/2-52,y:94,width:104,height:28))
        field.placeholderString = "or paste the address of a PDF"
        field.frame = CGRect(x:18,y:42,width:size.width-36-84,height:26); field.font = .systemFont(ofSize:13); field.bezelStyle = .roundedBezel
        field.isEditable = true; field.isSelectable = true; field.cell?.isScrollable = true; field.cell?.wraps = false
        field.target = self; field.action = #selector(goAction(_:)); (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        v.addSubview(field)
        _ = plain("Open",#selector(goAction(_:)),CGRect(x:size.width-18-78,y:40,width:78,height:30))
        note.frame = CGRect(x:20,y:14,width:size.width-40,height:20); note.font = .systemFont(ofSize:12); note.textColor = NSColor(srgbRed:1,green:0.76,blue:0.4,alpha:1); note.lineBreakMode = .byTruncatingTail
        v.addSubview(note)
        let x = button("xmark","Close",#selector(stopAction(_:)),width:22)
        x.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(x)
        NSLayoutConstraint.activate([x.trailingAnchor.constraint(equalTo:v.trailingAnchor,constant:-14),x.topAnchor.constraint(equalTo:v.topAnchor,constant:8)])
        v.onDrop = { [weak self] u in self?.open(u) }
        v.onHover = { [weak self] on in self?.zone.strokeColor = on ? App.accent.cgColor : NSColor(white:1,alpha:0.4).cgColor; self?.zone.fillColor = NSColor(white:1,alpha:on ? 0.12 : 0.04).cgColor }
        p.contentView = v
        chooser = p
    }
    /// A page with a folded corner.
    static func icon(on:Bool) -> NSImage {
        let k = App.iconScale
        return NSImage(size:NSSize(width:19*k,height:18*k),flipped:false) { _ in
            let grow = NSAffineTransform(); grow.scale(by:k); grow.concat()
            let c = on ? App.accent : NSColor(white:0.95,alpha:0.9)
            c.setStroke()
            let p = NSBezierPath(); p.lineWidth = 1.3; p.lineJoinStyle = .round
            p.move(to:CGPoint(x:3.2,y:7)); p.line(to:CGPoint(x:3.2,y:16.8)); p.line(to:CGPoint(x:11.6,y:16.8)); p.line(to:CGPoint(x:15.8,y:12.6)); p.line(to:CGPoint(x:15.8,y:7))
            p.move(to:CGPoint(x:11.6,y:16.8)); p.line(to:CGPoint(x:11.6,y:12.6)); p.line(to:CGPoint(x:15.8,y:12.6)); p.stroke()
            let t = NSAttributedString(string:"PDF",attributes:[.font:NSFont.systemFont(ofSize:7.6,weight:.heavy),.foregroundColor:c]), s = t.size()
            t.draw(at:CGPoint(x:9.5-s.width/2,y:-0.6))
            return true
        }
    }
}

extension App {
    /// The PDF button: opens one, or shows and hides the one that is open.
    @objc func pdfAction(_ sender:NSButton) {
        guard let crop = guide.screenCrop else { return }
        if reader.asking { reader.stopAsking() }
        else if reader.shown { reader.hide() }
        else if reader.document != nil { reader.reveal() }
        else { reader.ask(over:crop,isolated:isolated) }
    }
    func setupReader() {
        reader.room = { [weak self] in self?.guide.screenCrop }
        reader.shape = { [weak self] in self?.pdfRatio ?? 9.0/16 }
        reader.texture = { [weak self] p,w,h,row in self?.gpu.pageTexture(p,width:w,height:h,row:row) }
        gpu.pages = { [weak self] ratio in (self?.reader.paper ?? SIMD3<Float>(1,1,1),self?.reader.views(ratio) ?? []) }
        reader.moved = { [weak self] in
            guard let self else { return }
            self.gpu.change(.pdf) { _ in }
            self.laser.follow(CACurrentMediaTime()); self.showPane(self.pdf); self.pace(); self.dirty = true
        }
        reader.changed = { [weak self] in
            guard let self else { return }
            self.setPane(self.pdf,self.reader.shown)
            if self.reader.shown { self.preparePages(CACurrentMediaTime()) }
            self.syncTools()
        }
    }
    func setupPDFSurface(_ s:PaneSurface) {
        s.onScroll = { [weak self] e in self?.scrollPages(e) }
        s.onPinch = { [weak self] d,p in
            guard let self, let at = self.onPages(p) else { return }
            self.reader.zoom(to:self.reader.deck.zoom*(1+d),around:at)
        }
        s.onClick = { [weak self] p in
            guard let self, let at = self.onPages(p) else { return }
            // The small page and the large one change places; a link on the large one is followed.
            if let n = self.peel.pressed { self.peel.pressed = nil; self.reader.go(n,from:self.peel.box); return }
            if let n = self.reader.small(at:at) { if self.reader.deck.coming != nil { self.reader.go(n) } else { self.reader.swap() }; return }
            guard let s = self.source else { return }
            let q = sourcePoint(p,screen:self.position(s.frame))
            if let v = self.paneAt(q), case .page(_,let n) = v.pane { _ = self.reader.click(n,v.picture(q)) }
        }
        // A small page is dragged by itself; anywhere else the pane goes along.
        let whole = s.onGesture
        var page: Int?, from = CGPoint.zero, next: Int?, pulled = false
        s.onGesture = { [weak self] phase,d in
            guard let self else { return }
            let m = NSEvent.mouseLocation
            if phase == 0 {
                page = self.smallPage(at:m); from = self.onPages(m) ?? .zero
                self.peel.pressed = page == nil ? self.nextPage(at:m) : nil; next = self.peel.pressed
                if next != nil { self.peel.box = self.peel.place }
            }
            if let n = next {
                let at = self.unitPoint(m) ?? from, k = self.reader.deck.ratio, d = CGPoint(x:at.x-from.x,y:(at.y-from.y)*k)
                // A click brings the page; only a drag takes it into the hand.
                if phase == 1, !pulled, hypot(d.x,d.y) > 0.006 { pulled = true; self.peel.pressed = nil; self.reader.pull(0,n,self.peel.box,0,0) }
                if pulled, phase > 0 { self.reader.pull(phase,n,self.peel.box,d.x,d.y) }
                if phase == 2 { next = nil; pulled = false }
                return
            }
            guard let n = page else { whole?(phase,d); return }
            let at = self.unitPoint(m) ?? from
            self.reader.drag(phase,n,at.x-from.x,(at.y-from.y)*self.reader.deck.ratio)
            if phase == 2 { page = nil }
        }
        s.registerForDraggedTypes([.fileURL,.URL])
        s.onDrop = { [weak self] u in self?.reader.open(u) }
    }
    /// The small page at a point of the screen.
    func smallPage(at m:CGPoint) -> Int? { onPages(m).flatMap { reader.small(at:$0) } }
    /// A point of the screen in shares of the PDF's pane, tilted or not; nil while there is none.
    func unitPoint(_ m:CGPoint) -> CGPoint? {
        guard let s = source, let v = laser.pageBox?() else { return nil }
        var whole = v; whole.crop = CGRect(x:0,y:0,width:1,height:1)
        return whole.picture(sourcePoint(m,screen:position(s.frame)))
    }
    /// The same, but nil beside the pane or behind something else.
    private func onPages(_ m:CGPoint) -> CGPoint? { reader.shown && slab(at:m) == .pdf ? unitPoint(m) : nil }
    /// The wheel over the pages, also with a pen in hand. With ⌘ it changes their size.
    func scrollPages(_ e:NSEvent) {
        let m = NSEvent.mouseLocation
        guard let at = onPages(m), let r = paneScreenRect(.pdf) else { return }
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
        if e.modifierFlags.contains(.command) { reader.zoom(to:reader.deck.zoom*exp(e.scrollingDeltaY*k*0.004),around:at); return }
        reader.scroll(e.scrollingDeltaX*k/r.width,e.scrollingDeltaY*k/r.width,pushing:e.momentumPhase == [],CACurrentMediaTime())
    }
    /// The pages are drawn as sharp as anybody sees them: this screen, the projector or the movie.
    func preparePages(_ now:Double) {
        guard reader.shown, pdf.glide == nil, let crop = guide.screenCrop, let r = paneScreenRect(.pdf), crop.width > 1 else { return }
        var pixels = crop.width*(source?.backingScaleFactor ?? 2)
        if recorder.recording { pixels = max(pixels,CGFloat(resolution.dimensions(framing.format).width)) }
        if let o = output, o.isVisible, audience != nil { pixels = max(pixels,audience.drawableSize.width) }
        // Under the glass they are as sharp as anywhere.
        if lens.on { pixels *= Lens.powers.upperBound }
        reader.prepare(pixels*r.width/crop.width,now)
    }
    func stepReader(_ now:Double,mouse:CGPoint) {
        reader.step(now); preparePages(now)
        reader.update(now,over:pdf.on ? paneScreenRect(.pdf) : nil,in:guide.screenCrop,mouse:mouse,writing:laser.on)
        updatePageButtons(now,mouse); stepThumbs(now,mouse); stepPeel(now,mouse)
    }
    /// What is switched on among the board, the curtain and the PDF.
    func syncTools() {
        syncLights()
        frameBoard.image = Chalkboard.icon(on:boardOn); frameCurtain.image = Curtain.icon(on:curtain.on); framePDF.image = Reader.icon(on:reader.shown || reader.asking)
        frameBoard.toolTip = boardOn ? "Remove chalkboard" : "Chalkboard"
        frameCurtain.toolTip = curtain.on ? "Remove curtain" : "Curtain"
        framePDF.toolTip = reader.shown ? "Hide PDF" : reader.document != nil ? "Show PDF" : "Open PDF"
        frameLens.image = Lens.icon(on:lens.on); frameLens.toolTip = lens.on ? "Remove the glass" : "Magnifying glass"
        boardClear.contentTintColor = board.clear ? Self.accent : NSColor(white:0.95,alpha:0.92)
        boardClear.toolTip = "See-through board"; boardClear.setAccessibilityLabel("See-through board"); boardClear.setAccessibilityValue(board.clear ? "On" : "Off")
        boardColor.image = Chalkboard.swatch(slate:!gpu.slate); boardColor.toolTip = gpu.slate ? "Green board" : "Black board"; boardColor.setAccessibilityLabel(boardColor.toolTip ?? "")
        for (b,on) in [(frameBoard,boardOn),(frameCurtain,curtain.on),(framePDF,reader.shown),(frameLens,lens.on)] { b.setAccessibilityLabel(b.toolTip ?? ""); b.setAccessibilityValue(on ? "On" : "Off") }
    }
}
