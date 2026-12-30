import AppKit

/// Draw the six controls as scalable strokes so their contrast and size don't depend on the font.
final class LecturePad: NSButton {
    static let holdTime: TimeInterval = 0.450
    private var downAt: TimeInterval?
    /// Kept here, not given to the system, which would show a second tip of its own.
    private var words: String?
    override var toolTip: String? { get { words } set { words = newValue } }
    var isTrackingPress: Bool { downAt != nil }
    private(set) var longRelease = false

    // Keep the run loop free for capture and rendering. Never send an action on
    // mouse-down or via a repeating timer. AXPress / performClick remain taps.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    private func inside(_ event:NSEvent) -> Bool {
        guard let window, window.isVisible, window.windowNumber == event.windowNumber else { return false }
        return !isHiddenOrHasHiddenAncestor && bounds.contains(convert(event.locationInWindow,from:nil))
    }
    override func mouseDown(with event:NSEvent) {
        cancelPress()
        guard isEnabled && inside(event) else { return }
        downAt = event.timestamp
        needsDisplay = true
    }
    override func mouseDragged(with event:NSEvent) {
        if !inside(event) { cancelPress() }
    }
    override func mouseUp(with event:NSEvent) {
        guard let start = downAt else { return }
        cancelPress()
        guard isEnabled, inside(event), event.timestamp >= start, let action else { return }
        longRelease = event.timestamp+1e-9 >= start+Self.holdTime
        defer { longRelease = false }
        _ = sendAction(action,to:target)
    }
    override func cancelOperation(_ sender: Any?) { cancelPress() }
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        cancelPress()
        super.viewWillMove(toWindow:newWindow)
    }
    func cancelPress() {
        guard downAt != nil else { return }
        downAt = nil
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let inset = min(2.5,bounds.height*0.06), round = min(15,bounds.height*0.28)
        let tile = NSBezierPath(roundedRect:bounds.insetBy(dx:inset,dy:inset),xRadius:round,yRadius:round)
        NSColor(white:0.07,alpha:isEnabled ? ((isHighlighted || isTrackingPress) ? 0.56 : 0.26) : 0.14).setFill()
        tile.fill()
        let accent = NSColor(white:0.96,alpha:isEnabled ? 0.95 : 0.35)
        accent.withAlphaComponent(isEnabled ? 0.24 : 0.08).setStroke()
        tile.lineWidth = 0.8
        tile.stroke()
        guard let a = Action(rawValue:tag) else { return }
        let mark = NSBezierPath()
        mark.lineCapStyle = .round
        mark.lineJoinStyle = .round
        let scale = min(1,bounds.height/72,bounds.width/75)
        mark.lineWidth = 4.8*scale
        func stroke(_ x:CGFloat,_ y:CGFloat,_ dx:CGFloat,_ dy:CGFloat) {
            mark.move(to:NSPoint(x:bounds.midX+x*scale,y:bounds.midY+y*scale))
            mark.line(to:NSPoint(x:bounds.midX+dx*scale,y:bounds.midY+dy*scale))
        }
        if a == .plus || a == .minus {
            stroke(-18,0,18,0)
            if a == .plus { stroke(0,-18,0,18) }
        } else {
            let x: CGFloat = a == .left ? -1 : a == .right ? 1 : 0
            let y: CGFloat = (a == .up ? 1 : a == .down ? -1 : 0) * (isFlipped ? -1 : 1)
            stroke(-19*x,-19*y,19*x,19*y)
            stroke(3*x+16*y,3*y-16*x,19*x,19*y)
            stroke(3*x-16*y,3*y+16*x,19*x,19*y)
        }
        // Thin dark keyline keeps the neutral glyph readable on a white slide.
        NSColor(white:0.05,alpha:isEnabled ? 0.76 : 0.17).setStroke()
        mark.lineWidth += 2*scale
        mark.stroke()
        mark.lineWidth -= 2*scale
        ((isHighlighted || isTrackingPress) && isEnabled ? NSColor.white : accent).setStroke()
        mark.stroke()
    }
}
