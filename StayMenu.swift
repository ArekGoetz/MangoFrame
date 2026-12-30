import AppKit

/// A line of a menu that stays open when it is clicked: the choice is made, the marks move, and one can go on choosing.
final class MenuRow: NSView {
    weak var item: NSMenuItem?
    var chosen: (()->Void)?
    private var inside = false
    private static let font = NSFont.menuFont(ofSize:0)
    init(_ i:NSMenuItem) {
        item = i
        super.init(frame:CGRect(x:0,y:0,width:Self.width(i),height:22))
        autoresizingMask = [.width]
        setAccessibilityRole(.menuItem); setAccessibilityLabel(i.title)
    }
    required init(coder:NSCoder) { fatalError() }
    private static func width(_ i:NSMenuItem) -> CGFloat {
        let words: CGFloat = (i.title as NSString).size(withAttributes:[.font:font]).width, picture: CGFloat = i.image.map { $0.size.width+5 } ?? 0
        return (words+picture+46).rounded(.up)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect,.enabledDuringMouseDrag],owner:self,userInfo:nil))
    }
    override func mouseEntered(with e:NSEvent) { inside = true; needsDisplay = true }
    override func mouseExited(with e:NSEvent) { inside = false; needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); inside = false; needsDisplay = true }
    override func acceptsFirstMouse(for e:NSEvent?) -> Bool { true }
    override func mouseUp(with e:NSEvent) { choose() }
    override func accessibilityPerformPress() -> Bool { choose(); return true }
    func choose() {
        guard let i = item, i.isEnabled, let a = i.action else { return }
        NSApp.sendAction(a,to:i.target,from:i)
        chosen?()
    }
    override func draw(_ r:NSRect) {
        guard let i = item else { return }
        let on = inside && i.isEnabled && i.action != nil
        if on {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect:bounds.insetBy(dx:5,dy:0),xRadius:5,yRadius:5).fill()
        }
        let ink = on ? NSColor.selectedMenuItemTextColor : i.isEnabled ? NSColor.labelColor : NSColor.disabledControlTextColor
        func write(_ s:String,_ x:CGFloat) {
            let t = NSAttributedString(string:s,attributes:[.font:Self.font,.foregroundColor:ink]), h = t.size().height
            t.draw(at:CGPoint(x:x,y:(bounds.height-h)/2))
        }
        if i.state == .on { write("✓",10) }
        var x: CGFloat = 24
        if let p = i.image {
            let at = CGRect(x:x,y:((bounds.height-p.size.height)/2).rounded(),width:p.size.width,height:p.size.height)
            if p.isTemplate, let c = NSGraphicsContext.current?.cgContext {
                c.beginTransparencyLayer(auxiliaryInfo:nil); p.draw(in:at); ink.set(); at.fill(using:.sourceAtop); c.endTransparencyLayer()
            } else { p.draw(in:at) }
            x += p.size.width+5
        }
        write(i.title,x)
    }
}

extension App {
    /// What opens something of its own, or ends the menu's use, closes it as always.
    static let closing: Set<Int> = [106,110,111,113,120,121,122]
    /// Every choice in a menu and in the menus under it stays open when it is clicked. `fresh` makes the menu anew, to see what
    /// a choice has changed.
    func stay(_ root:NSMenu,_ fresh:@escaping ()->NSMenu) {
        func dress(_ m:NSMenu) {
            for i in m.items {
                if let s = i.submenu { dress(s); continue }
                guard i.action != nil, i.view == nil, !Self.closing.contains(i.tag) else { continue }
                let row = MenuRow(i)
                row.chosen = { [weak root] in if let root { Self.renew(root,from:fresh()) } }
                i.view = row
            }
        }
        dress(root)
    }
    /// The marks, words and pictures of a menu as they are in a new one. Lines are never added or taken away while it is open.
    static func renew(_ m:NSMenu,from new:NSMenu) {
        func key(_ i:NSMenuItem) -> String {
            // 1:1 on and off are two commands of one line.
            let tag = i.tag == 108 ? 107 : i.tag, act = i.action.map { NSStringFromSelector($0) } ?? "-", what = i.representedObject.map { "\($0)" } ?? ""
            return "\(tag) \(act) \(what) \(i.submenu != nil ? String(i.title.prefix { $0 != "·" }) : "")"
        }
        var by = [String:NSMenuItem]()
        for i in new.items where by[key(i)] == nil { by[key(i)] = i }
        for i in m.items {
            guard let n = by[key(i)] else { continue }
            if i.title != n.title { i.title = n.title }
            if i.state != n.state { i.state = n.state }
            i.isEnabled = n.isEnabled; i.tag = n.tag
            if i.submenu != nil { i.image = n.image }
            if let a = i.submenu, let b = n.submenu { renew(a,from:b) }
            i.view?.needsDisplay = true
        }
    }
    func moreMenu() -> NSMenu { let m = NSMenu(title:"More"); menuNeedsUpdate(m); return m }

    // MARK: videos
    /// The videos last recorded, and any other one.
    func videoMenu() -> NSMenu {
        let m = NSMenu(title:"Videos"), all = VideoPlayer.videos(in:videosFolder).prefix(12)
        let busy = recorder.recording || recorder.finishing || countdown != nil
        for u in all {
            let i = NSMenuItem(title:u.deletingPathExtension().lastPathComponent,action:busy ? nil : #selector(videoItem(_:)),keyEquivalent:"")
            i.target = self; i.representedObject = u
            let v = try? u.resourceValues(forKeys:[.fileSizeKey])
            if let s = v?.fileSize { i.title += "    "+ByteCountFormatter.string(fromByteCount:Int64(s),countStyle:.file) }
            m.addItem(i)
        }
        if all.isEmpty { m.addItem(NSMenuItem.sectionHeader(title:"No videos yet")) }
        m.addItem(.separator())
        let other = NSMenuItem(title:"Choose a video…",action:busy ? nil : #selector(chooseVideo(_:)),keyEquivalent:"")
        other.target = self; m.addItem(other)
        return m
    }
    @objc func videoItem(_ i:NSMenuItem) { if let u = i.representedObject as? URL { dashboard.dismiss(); playVideo(u) } }
    @objc func chooseVideo(_ i:NSMenuItem) {
        dashboard.dismiss()
        NSApp.activate(ignoringOtherApps:true)
        let o = NSOpenPanel(); o.allowedContentTypes = [.movie]; o.allowsMultipleSelection = false; o.level = .modalPanel; o.directoryURL = videosFolder
        if o.runModal() == .OK, let u = o.url { playVideo(u) }
    }
}
