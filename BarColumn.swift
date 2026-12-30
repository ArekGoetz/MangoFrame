import AppKit

/// A column of buttons hidden above one button of the frame's bottom bar. It grows upward
/// while the mouse is on that button or on the column, and shrinks away a moment after it leaves.
final class BarColumn {
    let trigger: NSButton
    let title: String
    let stack = NSStackView()
    let box = NSView()
    private(set) var panel: LecturePanel?
    private(set) var open = false
    /// Where the column ends up, while it may still be growing.
    private(set) var targetFrame = CGRect.zero
    private var until = 0.0
    static let grow = 0.36
    static var linger = 0.35

    /// A row that grows to the right of its trigger instead of a column above it.
    let sideways: Bool
    /// The bar stands upright at the frame's right edge: everything grows out of it to the left, beside its button.
    static var upright = false
    /// Opens only on a click; the mouse keeps it open.
    var opensOnHover = true
    /// Rows that grow out of this column keep it open while the mouse is on them.
    var children = [BarColumn]()
    init(trigger:NSButton,title:String,sideways:Bool = false) {
        self.trigger = trigger; self.title = title; self.sideways = sideways
        stack.orientation = sideways ? .horizontal : .vertical; stack.alignment = .centerY; stack.spacing = 3
        if !sideways { stack.alignment = .centerX; stack.spacing = 2 }
        stack.edgeInsets = NSEdgeInsets(top:5,left:4,bottom:5,right:4)
        stack.detachesHiddenViews = true
        box.wantsLayer = true
        box.layer?.backgroundColor = App.barShade.cgColor
        box.layer?.cornerRadius = 7
        box.layer?.masksToBounds = true
        // Square where it joins what it grows from, so it reads as one piece with it.
        box.layer?.maskedCorners = sideways ? [.layerMaxXMinYCorner,.layerMaxXMaxYCorner] : [.layerMinXMaxYCorner,.layerMaxXMaxYCorner]
        box.addSubview(stack)
    }
    /// Buttons side by side in each row of a column (2 makes two columns).
    var perRow = 1
    private var flat = [NSView]()
    var views: [NSView] { flat }
    func set(_ views:[NSView]) {
        guard flat.map(ObjectIdentifier.init) != views.map(ObjectIdentifier.init) else { return }
        flat = views
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        if perRow <= 1 || sideways { views.forEach { stack.addArrangedSubview($0) } }
        else {
            for start in stride(from:0,to:views.count,by:perRow) {
                let row = NSStackView(views:Array(views[start..<min(views.count,start+perRow)]))
                row.orientation = .horizontal; row.spacing = 2; row.alignment = .centerY
                stack.addArrangedSubview(row)
            }
        }
        if open { layout() }
    }
    private var size: CGSize {
        stack.layoutSubtreeIfNeeded()
        let s = stack.fittingSize
        if sideways { return CGSize(width:s.width.rounded(.up),height:max(s.height,trigger.bounds.height+4).rounded(.up)) }
        return CGSize(width:max(s.width,trigger.bounds.width+4).rounded(.up),height:s.height.rounded(.up))
    }
    /// The trigger's place on the screen, or nil while it is not shown.
    var place: CGRect? {
        guard !trigger.isHidden, let w = trigger.window, w.isVisible else { return nil }
        w.contentView?.layoutSubtreeIfNeeded()
        return w.convertToScreen(trigger.convert(trigger.bounds,to:nil))
    }
    /// Columns open on a click and stay until a click inside them (which closes them 4 seconds later)
    /// or a click elsewhere in MangoFrame.
    func update(_ now:Double,mouse:CGPoint,allowed:Bool,isolated:Bool) {
        guard allowed, place != nil else { close(); return }
        // A held arrow or zoom button keeps its column; the wait starts again when it is let go.
        if closeAt != nil, flat.contains(where:{ ($0 as? LecturePad)?.isTrackingPress == true }) { closeAt = now+Self.afterClick }
        if open, let t = closeAt, now >= t { closeAt = nil; close() }
        // The bar may change width just after a click (the camera's buttons appear): stay above the button.
        if open, CACurrentMediaTime()-openedAt > Self.grow+0.05, let place, let p = panel {
            let f = frame(place)
            if f != targetFrame { targetFrame = f; stack.frame = CGRect(origin:.zero,size:size); p.setFrame(f,display:true) }
        }
    }
    private var closeAt: Double?
    private var openedAt = 0.0
    /// After a click there is time to click again, to undo a choice or compare two.
    static var afterClick = 4.0
    func closeSoon() { closeAt = CACurrentMediaTime()+Self.afterClick; children.forEach { if $0.open { $0.closeSoon() } } }
    /// A click on the trigger opens the column for a few seconds, or closes it.
    func toggle(isolated:Bool) {
        closeAt = nil
        if open { close(); return }
        guard let place else { return }
        until = CACurrentMediaTime()+3
        show(above:place,isolated:isolated)
    }
    func keep(until t:Double) { until = max(until,t) }
    private func layout() {
        guard let place else { return }
        let s = size
        targetFrame = frame(place)
        stack.frame = CGRect(origin:.zero,size:s)
        panel?.setFrame(targetFrame,display:true)
    }
    func show(above place:CGRect,isolated:Bool) {
        let s = size, frame = frame(place)
        // The stack keeps its full height at the bottom of the panel, so a growing panel uncovers it from below.
        stack.frame = CGRect(origin:.zero,size:s)
        if panel == nil {
            let p = Laser.overlay(frame,level:NSWindow.Level.floating.rawValue+1)
            p.title = title
            p.ignoresMouseEvents = false
            p.appearance = NSAppearance(named:.darkAqua)
            box.frame = CGRect(origin:.zero,size:frame.size)
            box.autoresizingMask = [.width,.height]
            p.contentView = box
            panel = p
        }
        guard let p = panel else { return }
        if open {
            if targetFrame != frame { targetFrame = frame; p.setFrame(frame,display:true) }
            return
        }
        open = true; openedAt = CACurrentMediaTime()
        box.layer?.maskedCorners = Self.upright ? [.layerMinXMinYCorner,.layerMinXMaxYCorner] : sideways ? [.layerMaxXMinYCorner,.layerMaxXMaxYCorner] : [.layerMinXMaxYCorner,.layerMaxXMaxYCorner]
        targetFrame = frame
        p.setFrame(flat(frame),display:false)
        p.alphaValue = 1
        present(p,isolated:isolated)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { p.setFrame(frame,display:true); return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Self.grow
            c.timingFunction = CAMediaTimingFunction(name:.easeOut)
            p.animator().setFrame(frame,display:true)
        }
    }
    func close() {
        children.forEach { $0.close() }
        guard open, let p = panel else { return }
        open = false
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = Self.grow*0.8
            c.timingFunction = CAMediaTimingFunction(name:.easeIn)
            p.animator().setFrame(flat(targetFrame),display:true)
        }) { [weak self] in
            if self?.open == false { p.orderOut(nil) }
        }
    }
    func contains(_ p:CGPoint) -> Bool { open && targetFrame.contains(p) }
    /// The column stands on the bar itself, with no gap; a row starts right at its trigger's panel edge.
    private func barTop(_ place:CGRect) -> CGFloat { trigger.window?.frame.maxY ?? place.maxY }
    private func frame(_ place:CGRect) -> CGRect {
        let s = size
        if Self.upright {
            let bar = trigger.window?.frame ?? place, screen = trigger.window?.screen?.frame
            var y = (place.midY-s.height/2).rounded()
            if let screen { y = max(screen.minY,min(screen.maxY-s.height,y)) }
            return CGRect(x:bar.minX-s.width,y:y,width:s.width,height:s.height)
        }
        if sideways {
            let x = trigger.window.map { $0.frame.maxX } ?? place.maxX
            return CGRect(x:x,y:(place.midY-s.height/2).rounded(),width:s.width,height:s.height)
        }
        return CGRect(x:(place.midX-s.width/2).rounded(),y:barTop(place),width:s.width,height:s.height)
    }
    /// Collapsed against where it grows from.
    private func flat(_ f:CGRect) -> CGRect {
        if Self.upright { return CGRect(x:f.maxX-1,y:f.minY,width:1,height:f.height) }
        return sideways ? CGRect(x:f.minX,y:f.minY,width:1,height:f.height) : CGRect(x:f.minX,y:f.minY,width:f.width,height:1)
    }
}

extension App {
    /// A click inside a column closes it 4 seconds after the last one; a click elsewhere in MangoFrame closes it now.
    /// A click on a column's own button is left to that button.
    func installColumnClicks() {
        columnClicks = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown]) { [weak self] e in
            guard let self, let w = e.window else { return e }
            let hit = w.contentView?.hitTest(w.contentView?.convert(e.locationInWindow,from:nil) ?? .zero)
            func within(_ v:NSView?) -> Bool { var x = hit; while let y = x { if y === v { return true }; x = y.superview }; return false }
            let all = self.columns
            for c in all where c.open && c !== self.stopColumn {
                if within(c.trigger) { continue }
                let childTrigger = c.children.contains { within($0.trigger) }
                if w === c.panel { if !childTrigger { c.closeSoon() } }
                else if c.children.contains(where:{ $0.panel === w }) { c.closeSoon() }
                else { c.close() }
            }
            return e
        }
    }
}
