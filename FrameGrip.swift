import AppKit
import AVFoundation

enum GripMotion: Equatable {
    case horizontal, vertical, zoom
    static func classify(_ d: CGPoint, ratio: CGFloat) -> Self? {
        let distance = hypot(d.x,d.y)
        guard distance >= 6, ratio.isFinite, ratio > 0 else { return nil }
        let tolerance = CGFloat.pi/30  // six degrees; ignore unintentional off-axis drag.
        let ax = atan2(abs(d.y),abs(d.x))
        if ax <= tolerance { return .horizontal }
        if .pi/2-ax <= tolerance { return .vertical }
        let corner = atan2(1,ratio)
        if d.x*d.y > 0 && abs(ax-corner) <= tolerance { return .zoom }
        return nil
    }
}

class HoverGrip: NSView {
    private var words: String?
    override var toolTip: String? { get { words } set { words = newValue } }
    private var hoverArea: NSTrackingArea?
    private(set) var hovered = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.mouseMoved,.cursorUpdate,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        hoverArea = area; addTrackingArea(area)
    }
    override func mouseEntered(with event:NSEvent) { hovered = true; needsDisplay = true; point(event) }
    override func mouseExited(with event:NSEvent) { hovered = false; needsDisplay = true; FramePointer.look?() }
    /// What the pointer turns into over the handle's triangle: the arrows of moving or of resizing.
    var pointer: NSCursor { .arrow }
    var corner: CornerStyle { .bottomLeft }
    /// The handle is being dragged. The frame follows a moment later, so the pointer is often beside it: it keeps its shape.
    var held: Bool { false }
    func pointer(at p:CGPoint) -> NSCursor { held || corner.smallTriangle(bounds).contains(p) ? pointer : .arrow }
    func letGo() { FramePointer.look?() }
    private func point(_ event:NSEvent) { FramePointer.look?() }
    // The panels never become key, so the pointer is set on every move.
    override func cursorUpdate(with event:NSEvent) { point(event) }
    override func mouseMoved(with event:NSEvent) { point(event) }
}
/// Pointers with a dark edge, for any background.
enum FramePointer {
    /// Where the mouse is, kept on the frame's screen while something is dragged.
    static var home: ((CGPoint)->CGPoint)?
    /// Only one place decides what the pointer looks like (Pointer.swift); everything else asks it to look again.
    static var look: (()->Void)?
    static func here() -> CGPoint { let p = NSEvent.mouseLocation; return home?(p) ?? p }
    static let resize = make("arrow.up.left.and.arrow.down.right") ?? .crosshair
    static let move = CameraSurface.cross
    static func make(_ symbol:String) -> NSCursor? {
        guard let i = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:16,weight:.bold).applying(.init(paletteColors:[.white]))) else { return nil }
        let s = NSSize(width:i.size.width+4,height:i.size.height+4)
        let shown = NSImage(size:s,flipped:false) { r in
            let shade = NSShadow(); shade.shadowColor = NSColor(white:0,alpha:0.9); shade.shadowBlurRadius = 2; shade.set()
            i.draw(in:r.insetBy(dx:2,dy:2)); return true
        }
        return NSCursor(image:shown,hotSpot:NSPoint(x:s.width/2,y:s.height/2))
    }
}
private let amber = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:0.8)
enum CornerStyle {
    case bottomLeft, upperRight, bottomRight
    /// The same triangle shrunk toward its corner, so the handle's background is smaller than its reach.
    func smallTriangle(_ bounds:CGRect,_ k:CGFloat = 0.78) -> NSBezierPath {
        let p = triangle(bounds)
        let c: CGPoint
        switch self {
        case .bottomLeft: c = CGPoint(x:bounds.minX,y:bounds.minY)
        case .upperRight: c = CGPoint(x:bounds.maxX,y:bounds.maxY)
        case .bottomRight: c = CGPoint(x:bounds.maxX,y:bounds.minY)
        }
        var t = AffineTransform(translationByX:-c.x,byY:-c.y)
        t.append(AffineTransform(scaleByX:k,byY:k)); t.append(AffineTransform(translationByX:c.x,byY:c.y))
        p.transform(using:t)
        return p
    }
    /// Rounded tips and a gently bowed inner side.
    func triangle(_ bounds:CGRect) -> NSBezierPath {
        let x = bounds.maxX-1,y = bounds.maxY-1
        let c:CGPoint,a:CGPoint,b:CGPoint
        switch self {
        case .bottomLeft: (c,a,b) = (CGPoint(x:1,y:1),CGPoint(x:x,y:1),CGPoint(x:1,y:y))
        case .upperRight: (c,a,b) = (CGPoint(x:x,y:y),CGPoint(x:x,y:1),CGPoint(x:1,y:y))
        case .bottomRight: (c,a,b) = (CGPoint(x:x,y:1),CGPoint(x:1,y:1),CGPoint(x:x,y:y))
        }
        func mix(_ p:CGPoint,_ q:CGPoint,_ t:CGFloat) -> CGPoint { CGPoint(x:p.x+(q.x-p.x)*t,y:p.y+(q.y-p.y)*t) }
        let bow = mix(c,mix(a,b,0.5),1.2), r = min(bounds.width,bounds.height)*0.085
        let p = CGMutablePath()
        p.move(to:c)
        p.addArc(tangent1End:a,tangent2End:bow,radius:r)
        p.addQuadCurve(to:mix(b,bow,0.3),control:bow)
        p.addArc(tangent1End:b,tangent2End:c,radius:r)
        p.closeSubpath()
        return NSBezierPath(cgPath:p)
    }
    static func fill(active:Bool) -> NSColor {
        active ? NSColor(srgbRed:0.36,green:0.21,blue:0.04,alpha:0.82) : NSColor(srgbRed:0.20,green:0.115,blue:0.02,alpha:0.55)
    }
}
final class FrameGrip: HoverGrip {
    var onMove: ((CGPoint,Bool)->Void)?
    var onEnd: ((Bool) -> Void)?
    var ratio: CGFloat = 16.0/9
    private var origin: CGPoint?
    private var moved = false
    var tracking: Bool { origin != nil }
    override var held: Bool { tracking }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var pointer: NSCursor { FramePointer.resize }
    override var corner: CornerStyle { .bottomRight }
    override func mouseDown(with event: NSEvent) {
        FramePointer.look?()
        origin = NSEvent.mouseLocation; moved = false; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let p = FramePointer.here(), d = CGPoint(x:p.x-origin.x,y:origin.y-p.y)
        guard moved || hypot(d.x,d.y)>=1 else { return }
        let first = !moved; moved = true
        onMove?(d,first)
    }
    override func mouseUp(with event: NSEvent) { mouseDragged(with:event); finishDrag(true) }
    func cancelDrag() { finishDrag(false) }
    private func finishDrag(_ commit:Bool) {
        guard origin != nil else { return }
        origin = nil; moved = false; letGo()
        needsDisplay = true; onEnd?(commit)
    }
    override func draw(_ dirtyRect:NSRect) {
        CornerStyle.fill(active:hovered || tracking).setFill()
        CornerStyle.bottomRight.smallTriangle(bounds).fill()
        let arrow = NSBezierPath(); arrow.lineWidth = 1.5
        arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
        let x = bounds.width*0.73, y = bounds.height*0.25
        let scale = max(0.4,bounds.width/32) * (hovered || tracking ? 1.22 : 1)
        arrow.lineWidth = 1.5*scale
        func p(_ a:CGFloat,_ b:CGFloat)->CGPoint { CGPoint(x:x+a*scale,y:y+b*scale) }
        arrow.move(to:p(-5,5)); arrow.line(to:p(5,-5))
        arrow.move(to:p(-5,1)); arrow.line(to:p(-5,5)); arrow.line(to:p(-1,5))
        arrow.move(to:p(1,-5)); arrow.line(to:p(5,-5)); arrow.line(to:p(5,-1))
        amber.setStroke(); arrow.stroke()
    }
}
final class MoveGrip: HoverGrip {
    var onDrag: ((CGPoint)->Void)?
    var onFinish: ((Bool)->Void)?
    var place: CornerStyle = .bottomLeft
    override var corner: CornerStyle { place }
    override var pointer: NSCursor { FramePointer.move }
    private var start: CGPoint?
    var tracking: Bool { start != nil }
    override var held: Bool { tracking }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func mouseDown(with event:NSEvent) {
        FramePointer.look?()
        start = NSEvent.mouseLocation
        onDrag?(.zero)
        needsDisplay = true
    }
    override func mouseDragged(with event:NSEvent) {
        guard let start else { return }
        let p = FramePointer.here()
        onDrag?(CGPoint(x:p.x-start.x,y:start.y-p.y))
    }
    override func mouseUp(with event:NSEvent) {
        guard tracking else { return }
        mouseDragged(with:event)
        start = nil; needsDisplay = true; letGo()
        onFinish?(true)
    }
    func cancel() {
        guard tracking else { return }
        start = nil; needsDisplay = true; letGo()
        onFinish?(false)
    }
    override func draw(_ dirtyRect:NSRect) {
        CornerStyle.fill(active:hovered || tracking).setFill()
        corner.smallTriangle(bounds).fill()
        amber.setFill()
        for x in 0...3 { for y in 0...2 where x+y<=4 {
            let k = bounds.width/32, a = k*(5+CGFloat(x)*3.3),b = k*(5+CGFloat(y)*3.3)
            let pt = corner == .upperRight ? CGPoint(x:bounds.maxX-a,y:bounds.maxY-b) : CGPoint(x:a,y:b)
            NSBezierPath(ovalIn:CGRect(x:pt.x-0.9*k,y:pt.y-0.9*k,width:1.8*k,height:1.8*k)).fill()
        }}
    }
}
final class FrameButton: NSButton {
    /// Kept here, not given to the system, which would show a second tip of its own.
    private var words: String?
    override var toolTip: String? { get { words } set { words = newValue } }
    private static var made = [String:NSImage]()
    /// Pictures in a colour that has changed.
    static func forget() { made = [:] }
    private static func once(_ name:String,_ make:()->NSImage) -> NSImage {
        let key = "\(name) \(App.uiScale)"
        if let i = made[key] { return i }
        let i = make(); made[key] = i
        return i
    }
    enum Rec { case ready, recording, paused }
    /// Two circles, one in the other. The inner one is white, and red while a recording runs. While it is paused two red
    /// bars stand in its place: the recording has not ended.
    static func rec(_ state:Rec) -> NSImage { once("rec \(state)") {
        let k = App.iconScale, d = 18*k
        return NSImage(size:NSSize(width:d,height:d),flipped:false) { r in
            let red = NSColor(srgbRed:1,green:0.20,blue:0.16,alpha:1), white = NSColor(white:0.97,alpha:1), line = 1.5*k
            let ring = NSBezierPath(ovalIn:r.insetBy(dx:line/2+0.5,dy:line/2+0.5)); ring.lineWidth = line
            white.setStroke(); ring.stroke()
            if state == .paused {
                red.setFill()
                let w = 2.4*k, h = 7.6*k, gap = 2.2*k
                for x in [r.midX-gap/2-w,r.midX+gap/2] { NSBezierPath(roundedRect:CGRect(x:x,y:r.midY-h/2,width:w,height:h),xRadius:0.7*k,yRadius:0.7*k).fill() }
                return true
            }
            (state == .recording ? red : white).setFill()
            let room = line+0.5+1.6*k
            NSBezierPath(ovalIn:r.insetBy(dx:room,dy:room)).fill()
            return true
        }
    } }
    /// The camera or microphone, crossed out with a red forward slash while it gives no signal.
    static func feed(_ symbol:String,color:NSColor,crossed:Bool) -> NSImage { once("\(symbol) \(crossed) \(color)") {
        let config = NSImage.SymbolConfiguration(pointSize:(15*App.uiScale).rounded(),weight:.regular).applying(.init(paletteColors:[color]))
        let icon = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?.withSymbolConfiguration(config)
        let s = icon?.size ?? NSSize(width:18,height:18), side = NSSize(width:s.width+2,height:max(s.height,16*App.uiScale)+2)
        let i = NSImage(size:side,flipped:false) { r in
            icon?.draw(in:CGRect(x:r.midX-s.width/2,y:r.midY-s.height/2,width:s.width,height:s.height))
            guard crossed else { return true }
            let line = NSBezierPath(), d = min(r.width,r.height)/2-1.5
            line.move(to:NSPoint(x:r.midX-d,y:r.midY-d)); line.line(to:NSPoint(x:r.midX+d,y:r.midY+d))
            line.lineCapStyle = .round
            NSColor(white:0.05,alpha:0.9).setStroke(); line.lineWidth = 4.5*App.uiScale; line.stroke()
            NSColor(srgbRed:1,green:0.22,blue:0.18,alpha:1).setStroke(); line.lineWidth = 2.3*App.uiScale; line.stroke()
            return true
        }
        return i
    } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// A button that is also a handle: a click is a click, a drag moves the frame like the corner handles do.
    var onDrag: ((CGPoint)->Void)?, onDrop: (()->Void)?
    static let dragFrom: CGFloat = 3
    private var pressed: CGPoint?
    private(set) var dragging = false
    override func mouseDown(with event:NSEvent) {
        guard onDrag != nil else { super.mouseDown(with:event); return }
        pressed = NSEvent.mouseLocation; dragging = false; highlight(true)
    }
    override func mouseDragged(with event:NSEvent) {
        guard onDrag != nil, let pressed else { super.mouseDragged(with:event); return }
        let p = FramePointer.here()
        drag(CGPoint(x:p.x-pressed.x,y:pressed.y-p.y))
    }
    func drag(_ d:CGPoint) {
        if !dragging {
            guard hypot(d.x,d.y) > Self.dragFrom else { return }
            dragging = true; onDrag?(.zero); FramePointer.look?()
        }
        onDrag?(d)
    }
    override func mouseUp(with event:NSEvent) {
        guard onDrag != nil, pressed != nil else { super.mouseUp(with:event); return }
        mouseDragged(with:event)
        pressed = nil; highlight(false)
        drop()
    }
    func drop() {
        if dragging { dragging = false; onDrop?(); FramePointer.look?() } else { sendAction(action,to:target) }
    }
}

extension App {
    func setupFrameControls() {
        let menu = frameMenu
        menu.image = NSImage(systemSymbolName:"line.3.horizontal",accessibilityDescription:"Controls")
        menu.title = menu.image == nil ? "☰" : ""; menu.imagePosition = menu.image == nil ? .noImage : .imageOnly
        menu.isBordered = false; menu.contentTintColor = NSColor(white:0.95,alpha:0.9)
        menu.target = self; menu.action = #selector(openFrameMenu(_:))
        menu.toolTip = "Controls"
        menu.setAccessibilityLabel("MangoFrame crop menu")
        frameRecord.target = self; frameRecord.action = #selector(frameRecordAction(_:))
        frameStop.target = self; frameStop.action = #selector(frameStopAction(_:))
        frameStop.image = NSImage(systemSymbolName:"stop.fill",accessibilityDescription:"Stop recording")
        frameStop.title = "Stop"; frameStop.imagePosition = frameStop.image == nil ? .noImage : .imageAbove
        frameStop.isBordered = false; frameStop.font = .systemFont(ofSize:9,weight:.semibold)
        frameStop.widthAnchor.constraint(equalToConstant:30).isActive = true; frameStop.heightAnchor.constraint(equalToConstant:33).isActive = true
        stopColumn.set([frameStop])
        frameStop.toolTip = "Stop and save"; frameStop.setAccessibilityLabel("Stop recording")
        frameStop.contentTintColor = NSColor(white:0.95,alpha:0.95)
        frameResolution.target = self; frameResolution.action = #selector(frameResolutionAction(_:))
        frameResolution.setAccessibilityLabel("Resolution")
        frameMove.image = NSImage(systemSymbolName:"arrow.up.and.down.and.arrow.left.and.right",accessibilityDescription:"Move and zoom the frame")
        frameMove.title = frameMove.image == nil ? "✥" : ""; frameMove.imagePosition = frameMove.image == nil ? .noImage : .imageOnly
        frameMove.contentTintColor = NSColor(white:0.95,alpha:0.9)
        frameMove.toolTip = "Arrows and zoom.\nDrag: move"
        frameMove.setAccessibilityLabel("Move and zoom the frame")
        frameMove.target = self; frameMove.action = #selector(frameMoveAction(_:))
        for (b,symbol,fallback,help,action) in [(frameFolder,"folder","▤","Where the recording is",#selector(frameFolderAction(_:))),
                                                (frameCamera,"video","◉","Camera on or off",#selector(frameCameraAction(_:))),
                                                (frameMic,"mic","♪","Microphone on or off",#selector(frameMicAction(_:))),
                                                (frameCurtain,"curtains.closed","▤","Curtain",#selector(curtainAction(_:))),
                                                (frameBoard,"rectangle","▭","Chalkboard",#selector(boardAction(_:))),
                                                (framePDF,"doc","PDF","Open PDF",#selector(pdfAction(_:))),
                                                (frameLens,"magnifyingglass","⌕","Magnifying glass",#selector(lensAction(_:))),
                                                (boardClear,"circle.lefthalf.filled","◐","See-through board",#selector(boardClearAction(_:))),
                                                (boardColor,"rectangle.fill","■","Black board",#selector(boardColorAction(_:)))] {
            b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:help)
            b.title = b.image == nil ? fallback : ""; b.imagePosition = b.image == nil ? .noImage : .imageOnly
            b.contentTintColor = NSColor(white:0.95,alpha:0.9)
            b.toolTip = help; b.setAccessibilityLabel(help)
            b.target = self; b.action = action
        }
        frameFolder.isHidden = true
        frameQuit.title = "✕"; frameQuit.target = NSApp; frameQuit.action = #selector(NSApplication.terminate(_:))
        frameQuit.toolTip = "Quit MangoFrame"; frameQuit.setAccessibilityLabel("Quit MangoFrame")
        frameQuit.isBordered = false; frameQuit.contentTintColor = NSColor(white:0.95,alpha:0.85)
        for (b,tip,action) in [(frameSmall,"Minimize. ▣ in the\nmenu bar brings\nit back",#selector(minimizeAction(_:))),(frameLarge,"Largest size, or back",#selector(largestAction(_:)))] {
            b.isBordered = false; b.title = ""; b.toolTip = tip; b.setAccessibilityLabel(tip.replacingOccurrences(of:"\n",with:" "))
            b.target = self; b.action = action
        }
        frameQuit.title = ""
        for b in [frameQuit,frameSmall,frameLarge] { b.imagePosition = .imageOnly; b.imageScaling = .scaleNone }
        syncLights()
        let row = NSStackView(views:[menu,lightsBox])
        row.detachesHiddenViews = true
        let recordRow = NSStackView()
        recordRow.orientation = .horizontal; recordRow.alignment = .centerY; recordRow.spacing = 5
        recordRow.edgeInsets = NSEdgeInsets(top:6,left:7,bottom:6,right:7)
        recordRow.detachesHiddenViews = true
        recordRow.wantsLayer = true
        recordRow.layer?.backgroundColor = Self.barShade.cgColor
        recordRow.layer?.cornerRadius = 7
        guide.recordRow = recordRow
        // The six navigation pads of the old preview, in a column above the move button: tap to step, hold to jump.
        // Two columns: left and right, up and down, plus and minus.
        for a in [Action.left,.right,.up,.down,.plus,.minus] {
            let b = LecturePad(frame:.zero)
            b.title = ""; b.isBordered = false
            b.target = self; b.action = #selector(actionButton(_:)); b.tag = a.rawValue
            let hold = a == .plus ? "hold for the closest" : a == .minus ? "hold for Fit" : "hold for the edge"
            b.toolTip = a.label+" • "+hold
            b.setAccessibilityLabel(a.label)
            b.widthAnchor.constraint(equalToConstant:26).isActive = true
            b.heightAnchor.constraint(equalToConstant:22).isActive = true
            barPads.append(b)
        }
        moveColumn.perRow = 2
        moveColumn.set(barPads)
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 2
        row.edgeInsets = NSEdgeInsets(top:1,left:2,bottom:1,right:2)
        row.wantsLayer = true
        row.layer?.backgroundColor = Self.barShade.cgColor
        row.layer?.cornerRadius = 10
        row.layer?.maskedCorners = [.layerMaxXMinYCorner,.layerMaxXMaxYCorner,.layerMinXMinYCorner,.layerMinXMaxYCorner]
        for (b,w) in [(menu,CGFloat(30)),(frameLaser,CGFloat(29)),(frameRecord,CGFloat(30)),(frameResolution,CGFloat(36)),(frameMove,CGFloat(27)),(frameFolder,CGFloat(25)),(frameCamera,CGFloat(27)),(frameMic,CGFloat(23)),(frameCurtain,CGFloat(25)),(frameBoard,CGFloat(26)),(framePDF,CGFloat(25)),(frameLens,CGFloat(24)),(boardClear,CGFloat(24)),(boardColor,CGFloat(24)),(frameQuit,CGFloat(17)),(frameSmall,CGFloat(17)),(frameLarge,CGFloat(19))] {
            b.font = .systemFont(ofSize:11,weight:.semibold)
            if [frameRecord,frameResolution,frameMove,frameFolder,frameCamera,frameMic,frameCurtain,frameBoard,framePDF,frameLens,boardClear,boardColor].contains(where:{ $0 === b }) {
                b.isBordered = false
                b.heightAnchor.constraint(equalToConstant:24).isActive = true
            }
            if b.isBordered { b.bezelStyle = .rounded }
            b.widthAnchor.constraint(equalToConstant:w).isActive = true
            b.heightAnchor.constraint(equalToConstant:24).isActive = true
        }
        boardColumn.set([boardClear,boardColor])
        guide.topRow = row
        setupLaserButton()
        let grip = FrameGrip(frame:.zero)
        grip.toolTip = "Resize"
        grip.setAccessibilityLabel("Resize crop")
        grip.setAccessibilityHelp("Drag to resize the frame. The output follows smoothly. Use either dotted grip to move it.")
        // The output follows the hand while dragging; on release it settles on the snapped size.
        var wasAuto = false, draft: CGRect?
        grip.onMove = { [weak self] delta,first in
            guard let self else { return }
            let now = CACurrentMediaTime()
            if first {
                self.dashboard.dismiss()
                self.framing.advance(now)
                self.guideSettle = nil
                wasAuto = self.framing.auto
                self.gripStart = self.framing.crop
            }
            if let base = self.gripStart {
                let next = self.framing.cornerCrop(from:base,delta:delta)
                draft = next
                self.framing.drag(to:next,at:now)
                self.sizeBadgeUntil = now+5
                self.dirty = true
            }
        }
        grip.onEnd = { [weak self] commit in
            guard let self, let base = self.gripStart else { return }
            let now = CACurrentMediaTime()
            if commit, let next = draft, next != base {
                if wasAuto { self.framing.director?.correct(next.width<base.width ? .plus : .minus,held:false,at:now) }
                let snapped = self.source.map { self.framing.snappedCorner(next,base:base,pixels:$0.pixels) } ?? next
                self.framing.release(to:snapped,cue:"Resize grip",at:now)
                self.sizeBadgeUntil = now+5
            } else if self.framing.following {
                self.framing.release(to:base,cue:"Resize grip",at:now)
            }
            self.updateStatus()
            self.gripStart = nil; draft = nil; self.dirty = true
        }
        guide.grip = grip
        func makeMove(_ corner:CornerStyle) -> MoveGrip {
        let move = MoveGrip(frame:.zero)
        move.place = corner
        move.toolTip = "Drag"
        move.setAccessibilityLabel("Move crop")
        var base: CGRect?, draft: CGRect?, wasAuto = false
        move.onDrag = { [weak self] delta in
            guard let self else { return }
            let now = CACurrentMediaTime()
            if base == nil {
                self.dashboard.dismiss()
                self.framing.advance(now)
                self.guideSettle = nil
                wasAuto = self.framing.auto
                base = self.framing.crop
            }
            guard let base, delta != .zero || draft != nil else { return }
            let next = self.framing.translated(base,delta:delta)
            draft = next
            self.framing.drag(to:next,at:now)
            self.dirty = true
        }
        move.onFinish = { [weak self] commit in
            guard let self, let start = base else { base = nil; draft = nil; return }
            let now = CACurrentMediaTime()
            if commit, let next = draft, next != start {
                if wasAuto {
                    let dx = next.midX-start.midX, dy = next.midY-start.midY
                    let step:Step = abs(dx)>abs(dy) ? (dx<0 ? .left:.right) : (dy<0 ? .up:.down)
                    if abs(dx)+abs(dy)>2 { self.framing.director?.correct(step,held:false,at:now) }
                }
                self.framing.release(to:next,cue:"Move grip",at:now)
            } else if self.framing.following {
                self.framing.release(to:start,cue:"Move grip",at:now)
            }
            self.updateStatus()
            base = nil; draft = nil; self.dirty = true
        }
        return move
        }
        if !synthetic { Self.allowBackgroundCursor() }
        guide.moveGrip = makeMove(.bottomLeft)
        let carry = makeMove(.bottomLeft)
        frameMove.onDrag = { [weak self] d in
            self?.moveColumn.close(); self?.guide.carried = true
            carry.onDrag?(d)
        }
        frameMove.onDrop = { [weak self] in carry.onFinish?(true); self?.guide.carried = false }
        guide.upperMoveGrip = makeMove(.upperRight)
        setupReader()
        syncFrameRecorder()
        setupCameraBar()
        syncTools()
        arrangeBar()
        enlargeControls()
        if !checking && !verifying { installColumnClicks() }
    }
    /// Every button of the bottom bar, group by group.
    var barButtons: [NSView] { [frameResolution,frameMove,frameClear,framePen,frameLaser,frameCurtain,frameBoard,frameLens,cameraSide,cameraZoom,cameraPlace,frameMic,frameRecord,frameCamera,frameFolder] }
    /// The groups from left to right, and from top to bottom beside an upright frame: writing; the camera's place and erasing;
    /// what can lie in the frame; the camera, the frame's own moves and the recording, with the record button in the corner.
    var barGroups: [[NSView]] { [[framePen,frameLaser],[cameraPlace,frameClear],[frameCurtain,frameBoard,frameLens],
                                 [frameFolder,cameraSide,cameraZoom,frameMove,frameCamera,micBox,frameResolution,frameRecord]] }
    /// The same buttons in two rows, group by group: writing; what can lie in the frame; the camera's picture; the frame itself,
    /// the microphone and the recording, with the record button in the corner beside the camera's and the microphone's.
    var barBlocks: [[[NSView]]] { [[[framePen,frameLaser],[frameClear,frameLens]],[[frameCurtain],[frameBoard]],
                                   [[cameraPlace,cameraSide],[cameraZoom,frameCamera]],[[frameFolder,frameMove,frameResolution],[micBox,frameRecord]]] }
    /// Beside an upright frame the same in two columns, writing at the top and the record button at the bottom.
    var barTall: [[[NSView]]] { [[[framePen,frameLaser],[frameLens,frameClear]],[[frameCurtain,frameBoard]],
                                 [[cameraPlace,cameraSide],[cameraZoom,frameCamera]],[[frameFolder,frameMove],[micBox,frameResolution],[frameRecord]]] }
    /// Two rows are the choice of 0.51; the one row of before is still there (More, Icon bar in one row).
    var barDouble: Bool { barTwoRows }
    @objc func barRowsAction(_ sender:Any?) {
        barTwoRows.toggle()
        if !isolated { UserDefaults.standard.set(!barTwoRows,forKey:"BarOneRow") }
        arrangeBar(); dirty = true
    }
    /// One row along the lower edge, or, in an upright frame, one column up its right edge.
    func arrangeBar() {
        guard let bar = guide.recordRow else { return }
        barUpright = frameUpright; BarColumn.upright = barUpright; guide.barUpright = barUpright
        if frameMic.superview !== micBox { micBox.hold(frameMic) }
        NSLayoutConstraint.deactivate(barLimits); barLimits = []
        for g in bar.arrangedSubviews { bar.removeArrangedSubview(g); g.removeFromSuperview() }
        bar.orientation = barUpright ? .vertical : .horizontal; bar.alignment = barUpright ? .centerX : .centerY
        if barDouble {
            for (n,rows) in (barUpright ? barTall : barBlocks).enumerated() {
                let g = n == 2 ? cameraGroup : NSStackView()
                for v in g.arrangedSubviews { g.removeArrangedSubview(v); v.removeFromSuperview() }
                g.orientation = .vertical; g.alignment = n == 3 ? .trailing : n == 2 ? .trailing : .leading; g.detachesHiddenViews = true
                g.wantsLayer = true; g.layer?.cornerRadius = 5; g.layer?.backgroundColor = NSColor(white:1,alpha:0.055).cgColor
                for r in rows {
                    let line = NSStackView(views:r); line.orientation = .horizontal; line.alignment = .centerY; line.detachesHiddenViews = true
                    line.setHuggingPriority(.required,for:.horizontal); line.setHuggingPriority(.required,for:.vertical)
                    // A shorter group keeps its buttons at the bottom, in line with the others.
                    if barUpright || rows.count > 1 { g.addArrangedSubview(line) } else { g.addView(line,in:.bottom) }
                }
                g.setHuggingPriority(.required,for:.horizontal)
                bar.addArrangedSubview(g)
            }
            // As wide, or as high, as the bar without its margins; aligned to one side they would lie on the bar's very edge.
            bar.alignment = barUpright ? .centerX : .height
        } else {
        for (n,views) in barGroups.enumerated() {
            let g = n == barGroups.count-1 ? cameraGroup : NSStackView()
            for v in g.arrangedSubviews { g.removeArrangedSubview(v); v.removeFromSuperview() }
            g.orientation = bar.orientation; g.alignment = bar.alignment; g.detachesHiddenViews = true
            g.wantsLayer = true; g.layer?.cornerRadius = 5
            g.layer?.backgroundColor = NSColor(white:1,alpha:0.055).cgColor
            views.forEach { g.addArrangedSubview($0) }
            g.setHuggingPriority(.required,for:barUpright ? .vertical : .horizontal); g.setHuggingPriority(.defaultLow,for:barUpright ? .horizontal : .vertical)
            bar.addArrangedSubview(g)
        }
        }
        let groups = bar.arrangedSubviews
        // Upright all groups are as wide as the widest button in any of them.
        if barUpright, let first = groups.first {
            if !barDouble { for (g,views) in zip(groups,barGroups) { barLimits += views.map { g.widthAnchor.constraint(greaterThanOrEqualTo:$0.widthAnchor,constant:2) } } }
            for g in groups.dropFirst() { barLimits.append(g.widthAnchor.constraint(equalTo:first.widthAnchor)) }
        }
        // A thin line between the groups, as long as they are high or wide.
        for (n,g) in groups.enumerated() where n > 0 {
            let line = BarLine(across:barUpright)
            bar.insertArrangedSubview(line,at:2*n-1)
            barLimits.append(barUpright ? line.widthAnchor.constraint(equalTo:g.widthAnchor) : line.heightAnchor.constraint(equalTo:groups[0].heightAnchor))
        }
        NSLayoutConstraint.activate(barLimits)
        slimBar(); scaleBar()
        columns.forEach { $0.close() }
        guide.refreshBar()
    }
    /// The column beside an upright frame is as narrow as the row is high: no button in it is wider than it is high.
    func slimBar() {
        let most = (24*Self.iconScale).rounded()
        for (c,base) in sizeBase where c.firstAttribute == .width && barButtons.contains(where:{ $0 === c.firstItem }) {
            let wide = (base*Self.iconScale).rounded(), want = barUpright ? min(wide,most) : wide
            if c.constant != want { c.constant = want }
        }
        syncFrameRecorder(); syncCameraBar()
    }
    /// Every button and handle on the frame is 25% larger than the first design.
    static var iconScale: CGFloat { 1.25*uiScale }
    func enlargeControls() {
        var views = [NSView]()
        views += barButtons
        views += [frameMenu]+lightsBox.row.arrangedSubviews
        for c in columns+[laserColorColumn,cameraChoiceColumn]+penColorRows { views += c.views }
        views += cameraLayoutButtons+[cameraPicker,cameraMirror,cameraSeeThroughButton]+barPads+penStyleButtons
        var seen = Set<ObjectIdentifier>()
        // Ink squares are made at their final size.
        for v in views where v.toolTip != "Ink" && seen.insert(ObjectIdentifier(v)).inserted {
            for c in v.constraints where c.secondItem == nil && (c.firstAttribute == .width || c.firstAttribute == .height) {
                sizeBase.append((c,c.constant))
                c.constant = (c.constant*Self.iconScale).rounded()
            }
            if let b = v as? NSButton {
                if b.image?.isTemplate == true || b.image?.name() == nil { symbolButtons.append(b); b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize:15,weight:.regular) }
                if let f = b.font { fontBase.append((b,f.pointSize)); b.font = NSFont.systemFont(ofSize:(f.pointSize*Self.iconScale).rounded(),weight:.semibold) }
            }
        }
        scaleBar()
        guide.refreshBar()
    }
    /// The room around the buttons grows with them.
    func scaleBar() {
        let s = Self.uiScale
        lightsBox.sync()
        guide.recordRow?.spacing = (4*s).rounded()
        guide.recordRow?.edgeInsets = barUpright ? NSEdgeInsets(top:7*s,left:6*s,bottom:7*s,right:6*s) : NSEdgeInsets(top:6*s,left:7*s,bottom:6*s,right:7*s)
        for case let g as NSStackView in guide.recordRow?.arrangedSubviews ?? [] {
            g.spacing = 2*s; for case let line as NSStackView in g.arrangedSubviews where line !== micBox { line.spacing = 2*s }
            g.edgeInsets = barUpright ? NSEdgeInsets(top:3*s,left:2*s,bottom:3*s,right:2*s) : NSEdgeInsets(top:2*s,left:3*s,bottom:2*s,right:3*s)
        }
    }
    /// Three small lights as on a Mac's window: quit, minimize, largest size.
    func syncLights() {
        for (b,color,sign) in [(frameQuit,0xFF5F57,"xmark"),(frameSmall,0xFEBC2E,"minus"),(frameLarge,0x28C840,"arrow.up.left.and.arrow.down.right")] { b.image = Self.light(color,sign) }
        frameSmall.isEnabled = !recorder.recording && countdown == nil
    }
    private static func light(_ rgb:Int,_ sign:String) -> NSImage {
        let d = (12.5*uiScale).rounded()
        return NSImage(size:NSSize(width:d,height:d),flipped:false) { r in
            func c(_ k:CGFloat) -> NSColor { NSColor(srgbRed:CGFloat(rgb>>16&255)/255*k,green:CGFloat(rgb>>8&255)/255*k,blue:CGFloat(rgb&255)/255*k,alpha:1) }
            c(1).setFill(); NSBezierPath(ovalIn:r.insetBy(dx:0.5,dy:0.5)).fill()
            c(0.78).setStroke(); let rim = NSBezierPath(ovalIn:r.insetBy(dx:0.75,dy:0.75)); rim.lineWidth = 0.6; rim.stroke()
            if let i = NSImage(systemSymbolName:sign,accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:d*0.52,weight:.heavy).applying(.init(paletteColors:[c(0.38)]))) {
                i.draw(in:CGRect(x:r.midX-i.size.width/2,y:r.midY-i.size.height/2,width:i.size.width,height:i.size.height))
            }
            return true
        }
    }
    @objc func minimizeAction(_ sender:Any?) { minimize(true) }
    /// On the screen macOS takes the frame into the Dock and out of it as a window; `quietly` it is only there or not.
    /// The frame and everything in it goes from this screen; what an external screen shows stays. The icon in the menu bar, or
    /// opening MangoFrame again, brings it back.
    func minimize(_ on:Bool,quietly:Bool = false) {
        guard on != minimized, !on || !recorder.recording && countdown == nil else { return }
        if !quietly, !isolated, !synthetic, !checking, !verifying, !frameCheck {
            if on { dashboard.dismiss(); goToDock() } else { comeFromDock() }
            return
        }
        if on { dashboard.dismiss(); laser.set(nil); if lens.on { setLens(false) }; videoPlayer.close(); dropOffer(); columns.forEach { $0.close() } }
        minimized = on; dirty = true
        drawGuide(CACurrentMediaTime()); updateStatus()
    }
    /// As the green light does: as large as the screen allows, and the next time back to the size before.
    @objc func largestAction(_ sender:Any?) {
        let now = CACurrentMediaTime(), whole = framing.wide
        dashboard.dismiss()
        // Made small for the browser: first back to the size before.
        if let w = wideBefore, framing.target.width <= smallest.width+1, abs(w.width/w.height-framing.format.ratio) < 0.01 {
            framing.release(to:framing.largeOrHalf(w),cue:"Zoom button",at:now)
        } else if framing.target.width >= whole.width-1 {
            let half = CGRect(x:framing.size.width/2-0.3*whole.width,y:framing.size.height/2-0.3*whole.height,width:0.6*whole.width,height:0.6*whole.height)
            framing.release(to:framing.largeOrHalf(zoomBack ?? half),cue:"Zoom button",at:now)
        } else { zoomBack = framing.target; framing.release(to:whole,cue:"Zoom button",at:now) }
        wideBefore = nil
        sizeBadgeUntil = now+5; dirty = true
    }
    /// The frame at its smallest, around its middle.
    var smallest: CGRect { framing.largeOrHalf(CGRect(x:framing.target.midX-0.5,y:framing.target.midY-0.5,width:1,height:1)) }
    /// Out of the way of another window, but still there; the green light brings back the size before.
    func makeRoom() {
        let small = smallest
        guard framing.target.width > small.width+1 else { return }
        wideBefore = framing.target; framing.release(to:small,cue:"YouTube",at:CACurrentMediaTime())
        sizeBadgeUntil = CACurrentMediaTime()+5; dirty = true; pace()
    }
    @objc func openFrameMenu(_ sender:NSButton) { dashboard.toggle(anchor:sender) }
    /// One button: it records (after 5, 4, 3, 2, 1), pauses, and goes on. Stop comes out of it while it is paused.
    @objc func frameRecordAction(_ sender:NSButton) {
        if countdown != nil { cancelCountdown() }
        else if recorder.recording { toggleClipPause() }
        else { beginCountdown() }
        syncFrameRecorder()
    }
    /// Stop stands above the record button for as long as the recording is paused.
    func syncStop(allowed:Bool = true) {
        let want = allowed && recorder.paused && !recorder.finishing && countdown == nil && guide.visible
        guard want != stopColumn.open else { return }
        if want { stopShownAt = CACurrentMediaTime(); stopColumn.toggle(isolated:isolated) } else { stopColumn.close() }
    }
    @objc func frameStopAction(_ sender:NSButton) {
        // It has just appeared where the record button was: the second half of a double click does not stop anything.
        guard isolated || CACurrentMediaTime()-stopShownAt > 0.7 else { return }
        endClip()
        syncFrameRecorder()
    }
    @objc func frameMoveAction(_ sender:NSButton) { moveColumn.toggle(isolated:isolated) }
    /// "3360 points, 6720 pixels" for each screen, for the check report.
    static func displayWidths() -> [(points:Int,pixels:Int)] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0,nil,&count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating:0,count:Int(count))
        guard CGGetActiveDisplayList(count,&ids,&count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            let mode = CGDisplayCopyDisplayMode(id)
            return (max(mode?.width ?? 0,CGDisplayPixelsWide(id)),max(mode?.pixelWidth ?? 0,mode?.width ?? 0))
        }
    }
    static func displayWidthNote() -> String {
        displayWidths().map { $0.points == $0.pixels ? "\($0.points) pixels" : "\($0.points) points, \($0.pixels) pixels" }.joined(separator:"; ")
    }
    /// "UHD": the U dim in HD. Amber when chosen, red while recording.
    func resolutionTitle() -> NSAttributedString {
        // White when not recording; while recording, the recorded letters turn red.
        let uhd = resolution == .uhd, live = recorder.recording
        let used = live || obsVisible
        let on = live ? NSColor(srgbRed:1,green:0.25,blue:0.2,alpha:1) : NSColor.white
        let size = ((barUpright ? 10 : 12)*Self.iconScale).rounded(), weight: NSFont.Weight = used ? .bold : .regular
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string:"U",attributes:[.font:NSFont.systemFont(ofSize:size,weight:uhd ? weight : .regular),
            .foregroundColor:uhd ? on : NSColor(white:0.95,alpha:0.45)]))
        out.append(NSAttributedString(string:"HD",attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:on]))
        return out
    }
    /// The colour behind the microphone: a dim gray-green in silence, bright green at a speaking voice, orange and then red
    /// when it is so loud that the sound may break.
    static func loud(_ level:CGFloat) -> NSColor {
        let stops: [(CGFloat,[CGFloat])] = [(0,[0.36,0.45,0.38]),(0.30,[0.20,0.68,0.32]),(0.60,[0.26,0.95,0.38]),(0.80,[0.50,0.95,0.30]),(0.90,[1,0.62,0.12]),(1,[1,0.20,0.12])]
        let v = min(1,max(0,level))
        guard let k = stops.indices.dropFirst().first(where:{ v <= stops[$0].0 }) else { return .red }
        let a = stops[k-1], b = stops[k], t = (v-a.0)/(b.0-a.0)
        func mix(_ i:Int) -> CGFloat { a.1[i]+(b.1[i]-a.1[i])*t }
        return NSColor(srgbRed:mix(0),green:mix(1),blue:mix(2),alpha:1)
    }
    /// In twelfths, so there are only a few pictures.
    var micStep: CGFloat { (CGFloat(micLevel)*12).rounded()/12 }
    /// White, and red while the voice is recorded; what follows the voice is behind it.
    var micImage: NSImage { FrameButton.feed("mic.fill",color:recorder.recording && !recorder.paused && recorder.hasSound ? MicBox.red : MicBox.white,crossed:false) }
    func showMicLevel() {
        guard micFeeding else { micShown = -1; return }
        let step = micStep
        guard step != micShown else { return }
        micShown = step
        micBox.glow(frameMic,step,Self.loud(step))
    }
    @objc func frameFolderAction(_ sender:NSButton) {
        guard let url = lastRecording else { return }
        let menu = NSMenu()
        func note(_ text:String) { let i = NSMenuItem(title:text,action:nil,keyEquivalent:""); i.isEnabled = false; menu.addItem(i) }
        let original = Compressor.original(of:url), copy1 = Compressor.small(for:original), fm = FileManager.default
        note(url.deletingLastPathComponent().path)
        if fm.fileExists(atPath:original.path) { note("Recording: \(original.lastPathComponent) · \(Compressor.size(original))") }
        if compressor.current == original { note("Small copy for uploading: \(Int(compressor.share*100)) %") }
        else if compressor.waiting.contains(original) { note("Small copy for uploading: waiting") }
        else if fm.fileExists(atPath:copy1.path) { note("For uploading: \(copy1.lastPathComponent) · \(Compressor.size(copy1))") }
        else if Compressor.tool != nil {
            let make = NSMenuItem(title:"Make a small copy for uploading",action:#selector(compressNow(_:)),keyEquivalent:""); make.target = self
            menu.addItem(make)
        }
        menu.addItem(.separator())
        let show = NSMenuItem(title:"Show in Finder",action:#selector(revealRecording(_:)),keyEquivalent:""); show.target = self
        let copy = NSMenuItem(title:"Copy path",action:#selector(copyRecordingPath(_:)),keyEquivalent:""); copy.target = self
        menu.addItem(show); menu.addItem(copy)
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height+4),in:sender)
    }
    @objc func revealRecording(_ sender:Any?) { if let u = lastRecording { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    @objc func copyRecordingPath(_ sender:Any?) {
        guard let u = lastRecording else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(u.path,forType:.string)
    }
    @objc func frameCameraAction(_ sender:NSButton) {
        setCamera(!cameraWanted)
        // Lay the bar out with the camera's buttons first, so the column opens above the button's final place.
        guide.refreshBar(); drawGuide(CACurrentMediaTime())
        if cameraWanted { if !cameraChoiceColumn.open { cameraChoiceColumn.toggle(isolated:isolated) } } else { cameraChoiceColumn.close() }
    }
    @objc func frameResolutionAction(_ sender:NSButton) { setResolution(resolution == .uhd ? .hd : .uhd) }
    func setResolution(_ choice:Resolution) {
        guard !recorder.recording, !recorder.finishing, countdown == nil else { return }
        resolution = choice
        sizeBadgeUntil = CACurrentMediaTime()+5
        syncFrameRecorder()
        dashboard.refresh()
    }
    func syncFrameRecorder() {
        guard guide.topRow != nil else { return }
        let counting = countdown != nil
        let allowed = synthetic || screenAllowed
        screenSeen = screenAllowed
        let title = counting ? "Cancel the countdown" : recorder.recording ? (recorder.paused ? "Resume recording" : "Pause recording") : allowed ? "Record video" : Self.allowScreen
        let state: FrameButton.Rec = !recorder.recording ? .ready : recorder.paused ? .paused : .recording
        frameRecord.image = (counting ? NSImage(systemSymbolName:"xmark",accessibilityDescription:title) : nil) ?? FrameButton.rec(state)
        breathe(state == .paused && !counting)
        frameRecord.title = ""
        frameRecord.imagePosition = .imageOnly
        guide.border = recorder.recording ? (recorder.paused ? .paused : .recording) : .normal
        frameRecord.contentTintColor = NSColor(white:0.95,alpha:1)
        syncPenTips()
        frameResolution.isHidden = false
        frameResolution.attributedTitle = resolutionTitle()
        let locked = recorder.recording || recorder.finishing || counting
        frameResolution.isEnabled = !locked
        frameResolution.setAccessibilityValue(resolution == .uhd ? "UHD" : "HD")
        let d = resolution.dimensions(framing.format)
        frameResolution.toolTip = "\(d.width) × \(d.height)"
        frameFolder.isHidden = recorder.recording || recorder.finishing || counting || lastRecording == nil
        if compressor.busy {
            frameFolder.toolTip = "Making a small copy for uploading"
            frameFolder.attributedTitle = NSAttributedString(string:"\(Int(compressor.share*100))%",attributes:[.foregroundColor:Self.accent,
                .font:NSFont.monospacedDigitSystemFont(ofSize:(10*Self.iconScale).rounded(),weight:.semibold)])
            frameFolder.imagePosition = .noImage
        } else {
            frameFolder.toolTip = lastRecording.map { $0.path } ?? "Where the recording is"
            if frameFolder.image != nil, frameFolder.imagePosition != .imageOnly { frameFolder.title = ""; frameFolder.imagePosition = .imageOnly }
        }
        // Amber while the signal comes in, red while it is recorded, crossed out while there is none.
        let amber = Self.accent, red = NSColor(srgbRed:1,green:0.25,blue:0.2,alpha:1), plain = NSColor(white:0.95,alpha:0.9)
        let seen = cameraFeeding, heard = micFeeding
        frameCamera.image = FrameButton.feed(seen ? "video.fill" : "video",color:!seen ? plain : recorder.recording ? red : amber,crossed:!seen)
        frameCamera.setAccessibilityValue(seen ? "On" : "Off")
        frameCamera.toolTip = cameraWanted ? "Turn off" : AVCaptureDevice.authorizationStatus(for:.video) == .denied ? "Allow camera for MangoFrame in System Settings" : "Turn on"
        frameMic.image = heard ? micImage : FrameButton.feed("mic",color:plain,crossed:true)
        if !heard { micBox.glow(frameMic,0,plain) }
        frameMic.setAccessibilityValue(heard ? "On" : "Off")
        frameMic.toolTip = micWanted ? (heard ? "Turn off" : micName.map { "No sound from "+$0 } ?? "Turn off") :
            AVCaptureDevice.authorizationStatus(for:.audio) == .denied ? "Allow microphone for MangoFrame in System Settings" : "Turn on"
        if !recorder.recording { autoStop.progress = nil; guide.progress = nil }
        guide.recordActive = recorder.recording
        // Buttons may have come or gone: lay the bar out again, or it would grow over the corner handle.
        if !frameFolder.isHidden != folderShown { folderShown = !frameFolder.isHidden; guide.refreshBar(); dirty = true }
        refreshRecordingHUD(CACurrentMediaTime())
        frameRecord.toolTip = counting ? "Cancel" : recorder.recording ? (recorder.paused ? "Resume ⌥P" : "Pause ⌥P") : title; frameRecord.setAccessibilityLabel(title)
        frameRecord.isEnabled = !recorder.finishing && (counting || recorder.recording || ((canRecord || canStartForRecording) && !framing.blank))
        frameStop.isEnabled = recorder.recording
        syncStop()
        if !recorder.recording { frameStop.toolTip = "Stop and save" }
        if dashboard.shown { dashboard.refresh() }
    }
    /// While paused the button breathes slowly: something is still going on.
    private func breathe(_ on:Bool) {
        frameRecord.wantsLayer = true
        guard let l = frameRecord.layer else { return }
        guard on, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { l.removeAnimation(forKey:"paused"); return }
        guard l.animation(forKey:"paused") == nil else { return }
        let a = CABasicAnimation(keyPath:"opacity")
        a.fromValue = 1; a.toValue = 0.45; a.duration = 0.9; a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut); a.isRemovedOnCompletion = false
        l.add(a,forKey:"paused")
    }
    /// A red bar grows along the frame's lower edge as the video does; at the right corner it is as long as it may get. The time
    /// and the file's size are in the stop button's tip.
    func refreshRecordingHUD(_ now:Double) {
        guard recorder.recording else { return }
        guard now-lastRecordingHUD >= 0.05 || autoStop.progress == nil else { return }
        lastRecordingHUD = now
        let elapsed = recorder.elapsed(at:now), time = Self.recordingTime(Int(elapsed))
        autoStop.progress = elapsed/60
        guide.progress = autoStop.share
        let words = "Stop and save\n\(time) recorded\n\(recorder.sizeLabel)"
        if frameStop.toolTip != words { frameStop.toolTip = words }
        frameStop.setAccessibilityValue("\(recorder.paused ? "Paused" : "Recording"), \(time), \(recorder.sizeLabel)")
    }
    static let fastPulse = 1.0
    /// Seconds for the first minute, then whole minutes.
    static func recordingTime(_ seconds:Int) -> String { seconds < 60 ? "\(max(0,seconds)) s" : "\(seconds/60) min" }
}
