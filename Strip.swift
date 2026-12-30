import AppKit

/// The strip with the buttons steps back by itself: after a minute without the mouse it fades until one sees through it, and
/// a pen can write under it. The mouse coming to it brings it back; with a pen in hand, at the frame's edge or waiting there.
extension App {
    static let stripPeek = 6.0
    static var stripTime = 60.0, stripFaint: CGFloat = 0.48
    /// The narrow piece of the frame's edge that brings it back: beside its place, or below it.
    func stripEdgeZone(_ bar:CGRect,_ crop:CGRect) -> CGRect {
        let d = 9*Self.uiScale
        return frameUpright ? CGRect(x:crop.maxX-d,y:bar.minY-20,width:d+5,height:bar.height+40) : CGRect(x:bar.minX-30,y:crop.minY-5,width:crop.maxX-bar.minX+30,height:d+5)
    }
    /// It is needed: somebody chooses something, or a recording is about to begin.
    private var stripWanted: Bool { columns.contains { $0.open } || menuOpen || dashboard.shown || countdown != nil || guide.isDragging }
    func stepStrip(_ now:Double,mouse:CGPoint,always:Bool = false) {
        guard always || !synthetic && !isolated else { return }
        guard let p = guide.recordPanel, let crop = guide.screenCrop, guide.visible else { stripUsed = now; return }
        let dt = min(0.1,max(0,now-stripAt)); stripAt = now
        let hidden = guide.stripHidden, over = p.frame.insetBy(dx:-4,dy:-4).contains(mouse)
        if stripWanted { stripUsed = now; stripStays = Self.stripTime; guide.stripHidden = false }
        else if !hidden, over, !laser.drawing {
            stripUsed = now
            // Used, not only looked at: it stays longer.
            if NSEvent.pressedMouseButtons != 0 { stripStays = Self.stripTime }
        } else if hidden, !laser.drawing, dragging == nil, wiping == nil, over || stripEdgeZone(p.frame,crop).contains(mouse) {
            // Not for a mouse that only passes.
            if let since = stripEdge { if now-since >= (stripEdgeZone(p.frame,crop).contains(mouse) ? 0.12 : laser.on ? 1.0 : 0.05) { guide.stripHidden = false; stripUsed = now; stripStays = laser.on ? Self.stripPeek : Self.stripTime; stripEdge = nil } } else { stripEdge = now }
        } else { stripEdge = nil }
        if !guide.stripHidden, now-stripUsed > stripStays { guide.stripHidden = true }
        let want: CGFloat = guide.stripHidden ? Self.stripFaint : 1, at = p.alphaValue
        if at != want {
            let step = CGFloat(dt)/(want < 1 ? 0.6 : 0.18)
            p.alphaValue = at > want ? max(want,at-step) : min(want,at+step)
        }
        let away = guide.stripHidden
        if p.ignoresMouseEvents != away { p.ignoresMouseEvents = away }
    }
    var stripFading: Bool { guide.recordPanel.map { $0.isVisible && $0.alphaValue != (guide.stripHidden ? Self.stripFaint : 1) } ?? false }

    // MARK: directions
    @objc func directionsAction(_ item:NSMenuItem) {
        guard let n = item.representedObject as? Int, InkShape.directionChoices.contains(n) else { return }
        InkShape.directions = n
        if !isolated { UserDefaults.standard.set(n,forKey:"Directions") }
    }
    private static var directionIcons = [Int:NSImage]()
    /// The directions from a middle, as rays; level and plumb, which always count too, fainter where they are not among them.
    static func directionIcon(_ n:Int) -> NSImage {
        if let i = directionIcons[n] { return i }
        let side: CGFloat = 18
        let i = NSImage(size:NSSize(width:side,height:side),flipped:false) { _ in
            func ray(_ a:CGFloat,_ alpha:CGFloat,_ width:CGFloat) {
                let p = NSBezierPath(); p.lineWidth = width; p.lineCapStyle = .round
                p.move(to:CGPoint(x:side/2+1.6*cos(a),y:side/2+1.6*sin(a))); p.line(to:CGPoint(x:side/2+8*cos(a),y:side/2+8*sin(a)))
                NSColor.black.withAlphaComponent(alpha).setStroke(); p.stroke()
            }
            let all = (0..<n).map { 2*CGFloat.pi*CGFloat($0)/CGFloat(n) }
            for k in 0..<4 {
                let a = CGFloat(k)*CGFloat.pi/2
                if !all.contains(where:{ abs($0-a) < 1e-6 }) { ray(a,0.30,0.8) }
            }
            for a in all { ray(a,1,n > 12 ? 0.9 : 1.2) }
            return true
        }
        i.isTemplate = true
        directionIcons[n] = i
        return i
    }
}
