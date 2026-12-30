import AppKit

/// Which pen strokes belong to one drawn object. Each finished stroke is compared with the strokes near it in the
/// same place, by how far apart they are and how long ago they were written (one new row of the pairwise matrix),
/// and joins every object it more probably belongs to than not. The work is done once, when the pen is lifted.
/// The approach follows Peterson et al., "Grouping Strokes into Shapes in Hand-Drawn Diagrams" (AAAI 2010).
enum InkObjects {
    static let reach: CGFloat = 70
    /// The chance that two strokes are parts of one object. `gap` is the distance between them, `small` the size of
    /// the smaller one, `wait` the seconds since the other was finished, `quiet` since its object last grew.
    static func probability(gap:CGFloat,small:CGFloat,wait:Double,quiet:Double) -> Double {
        let near = 18+0.15*min(small,200), pause = max(0,min(wait,1.5*quiet))
        return 1/(1+exp(-(3.2-1.6*Double(gap/near)-pause/4)))
    }
    static func gap(_ a:[CGPoint],_ b:[CGPoint]) -> CGFloat {
        func one(_ p:[CGPoint],_ q:[CGPoint]) -> CGFloat {
            if q.count < 2 { return p.compactMap { x in q.first.map { hypot(x.x-$0.x,x.y-$0.y) } }.min() ?? .infinity }
            return p.map { x in zip(q,q.dropFirst()).map { InkShape.distance(x,$0,$1) }.min()! }.min() ?? .infinity
        }
        return min(one(a,b),one(b,a))
    }
}

/// The small handles beside an object: drag it, or press C for a copy that can be dragged at once.
final class InkHandle: NSView {
    let letter: String?, symbol: String
    var begin: (()->Void)?, move: ((CGPoint)->Void)?, end: (()->Void)?
    private var last: CGPoint?
    init(letter:String?,symbol:String,tip:String) {
        self.letter = letter; self.symbol = symbol
        super.init(frame:.zero)
        toolTip = tip; setAccessibilityLabel(tip); setAccessibilityRole(.button)
    }
    required init?(coder:NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }
    override func mouseDown(with event:NSEvent) { last = NSEvent.mouseLocation; begin?(); needsDisplay = true }
    override func mouseDragged(with event:NSEvent) {
        guard let from = last else { return }
        let p = NSEvent.mouseLocation; last = p
        move?(CGPoint(x:p.x-from.x,y:p.y-from.y))
    }
    override func mouseUp(with event:NSEvent) { guard last != nil else { return }; last = nil; end?(); needsDisplay = true }
    override func draw(_ dirty:NSRect) {
        let color = NSColor(white:1,alpha:0.95), size = bounds.height*0.58
        if let letter {
            let t = NSAttributedString(string:letter,attributes:[.font:NSFont.systemFont(ofSize:size,weight:.bold),.foregroundColor:color])
            t.draw(at:CGPoint(x:bounds.midX-t.size().width/2,y:bounds.midY-t.size().height/2)); return
        }
        let config = NSImage.SymbolConfiguration(pointSize:size,weight:.semibold).applying(.init(paletteColors:[color]))
        guard let i = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?.withSymbolConfiguration(config) else { return }
        i.draw(in:CGRect(x:bounds.midX-i.size.width/2,y:bounds.midY-i.size.height/2,width:i.size.width,height:i.size.height))
    }
}
