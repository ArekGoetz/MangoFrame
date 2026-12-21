import AppKit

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
    private var hoverArea: NSTrackingArea?
    private(set) var hovered = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        hoverArea = area; addTrackingArea(area)
    }
    override func mouseEntered(with event:NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event:NSEvent) { hovered = false; needsDisplay = true }
}
private let amber = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:0.94)
enum CornerStyle {
    case bottomLeft, upperRight, bottomRight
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
        let bow = mix(c,mix(a,b,0.5),1.42), r = min(bounds.width,bounds.height)*0.085
        let p = CGMutablePath()
        p.move(to:c)
        p.addArc(tangent1End:a,tangent2End:bow,radius:r)
        p.addQuadCurve(to:mix(b,bow,0.3),control:bow)
        p.addArc(tangent1End:b,tangent2End:c,radius:r)
        p.closeSubpath()
        return NSBezierPath(cgPath:p)
    }
    static func fill(active:Bool) -> NSColor {
        active ? NSColor(srgbRed:0.36,green:0.21,blue:0.04,alpha:0.92) : NSColor(srgbRed:0.20,green:0.115,blue:0.02,alpha:0.82)
    }
}
final class FrameGrip: HoverGrip {
    var onMove: ((CGPoint,Bool)->Void)?
    var onEnd: ((Bool) -> Void)?
    var ratio: CGFloat = 16.0/9
    private var origin: CGPoint?
    private var moved = false
    var tracking: Bool { origin != nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.crosshair) }
    override func mouseDown(with event: NSEvent) {
        origin = NSEvent.mouseLocation; moved = false; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        let p = NSEvent.mouseLocation, d = CGPoint(x:p.x-origin.x,y:origin.y-p.y)
        guard moved || hypot(d.x,d.y)>=1 else { return }
        let first = !moved; moved = true
        onMove?(d,first)
    }
    override func mouseUp(with event: NSEvent) { mouseDragged(with:event); finishDrag(true) }
    func cancelDrag() { finishDrag(false) }
    private func finishDrag(_ commit:Bool) {
        guard origin != nil else { return }
        origin = nil; moved = false
        needsDisplay = true; onEnd?(commit)
    }
    override func draw(_ dirtyRect:NSRect) {
        CornerStyle.fill(active:hovered || tracking).setFill()
        CornerStyle.bottomRight.triangle(bounds).fill()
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
    var corner: CornerStyle = .bottomLeft
    private var start: CGPoint?
    var tracking: Bool { start != nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }
    override func mouseDown(with event:NSEvent) {
        start = NSEvent.mouseLocation
        onDrag?(.zero)
        needsDisplay = true
    }
    override func mouseDragged(with event:NSEvent) {
        guard let start else { return }
        let p = NSEvent.mouseLocation
        onDrag?(CGPoint(x:p.x-start.x,y:start.y-p.y))
    }
    override func mouseUp(with event:NSEvent) {
        guard tracking else { return }
        mouseDragged(with:event)
        start = nil; needsDisplay = true
        onFinish?(true)
    }
    func cancel() {
        guard tracking else { return }
        start = nil; needsDisplay = true
        onFinish?(false)
    }
    override func draw(_ dirtyRect:NSRect) {
        CornerStyle.fill(active:hovered || tracking).setFill()
        corner.triangle(bounds).fill()
        amber.setFill()
        for x in 0...3 { for y in 0...2 where x+y<=4 {
            let k = bounds.width/32, a = k*(5+CGFloat(x)*3.3),b = k*(5+CGFloat(y)*3.3)
            let pt = corner == .upperRight ? CGPoint(x:bounds.maxX-a,y:bounds.maxY-b) : CGPoint(x:a,y:b)
            NSBezierPath(ovalIn:CGRect(x:pt.x-0.9*k,y:pt.y-0.9*k,width:1.8*k,height:1.8*k)).fill()
        }}
    }
}
final class FrameButton: NSButton {
    static let dot: NSImage = {
        let i = NSImage(size:NSSize(width:9,height:9),flipped:false) { r in
            NSColor.black.setFill(); NSBezierPath(ovalIn:r).fill(); return true
        }
        i.isTemplate = true
        return i
    }()
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

extension App {
    func setupFrameControls() {
        let menu = frameMenu
        menu.title = "MangoFrame ▾"; menu.target = self; menu.action = #selector(openFrameMenu(_:))
        menu.toolTip = "Open controls below this edge"
        menu.setAccessibilityLabel("MangoFrame crop menu")
        frameRecord.target = self; frameRecord.action = #selector(frameRecordAction(_:))
        frameStop.target = self; frameStop.action = #selector(frameStopAction(_:))
        frameStop.title = "■"; frameStop.toolTip = "Stop recording"; frameStop.setAccessibilityLabel("Stop recording")
        frameQuit.title = "✕"; frameQuit.target = NSApp; frameQuit.action = #selector(NSApplication.terminate(_:))
        frameQuit.toolTip = "Quit MangoFrame"; frameQuit.setAccessibilityLabel("Quit MangoFrame")
        frameQuit.isBordered = false; frameQuit.contentTintColor = NSColor(white:0.95,alpha:0.85)
        let row = NSStackView(views:[menu,frameQuit])
        let recordRow = NSStackView(views:[frameRecord,frameStop,frameRecordHUD])
        recordRow.orientation = .horizontal; recordRow.alignment = .centerY; recordRow.spacing = 2
        recordRow.edgeInsets = NSEdgeInsets(top:0,left:3,bottom:0,right:3)
        recordRow.detachesHiddenViews = true
        recordRow.wantsLayer = true
        recordRow.layer?.backgroundColor = NSColor(white:0.10,alpha:0.57).cgColor
        recordRow.layer?.cornerRadius = 7
        frameRecordHUD.font = .monospacedDigitSystemFont(ofSize:10,weight:.medium)
        frameRecordHUD.textColor = NSColor(white:0.95,alpha:0.92)
        frameRecordHUD.lineBreakMode = .byTruncatingTail
        frameRecordHUD.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        guide.recordRow = recordRow
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 2
        row.edgeInsets = NSEdgeInsets(top:1,left:2,bottom:1,right:2)
        row.wantsLayer = true
        row.layer?.backgroundColor = NSColor(white:0.12,alpha:0.70).cgColor
        row.layer?.cornerRadius = 10
        for (b,w) in [(menu,CGFloat(101)),(frameRecord,CGFloat(29)),(frameStop,CGFloat(29)),(frameQuit,CGFloat(20))] {
            b.font = .systemFont(ofSize:11,weight:.semibold)
            if b.isBordered { b.bezelStyle = .rounded }
            b.widthAnchor.constraint(equalToConstant:w).isActive = true
            b.heightAnchor.constraint(equalToConstant:24).isActive = true
        }
        guide.topRow = row
        let grip = FrameGrip(frame:.zero)
        grip.toolTip = "Drag to resize. Output switches on release."
        grip.setAccessibilityLabel("Resize crop")
        grip.setAccessibilityHelp("Drag to resize the guide. Output switches on release. Use either dotted grip to move it.")
        grip.onMove = { [weak self] delta,first in
            guard let self else { return }
            let now = CACurrentMediaTime()
            if first {
                self.dashboard.dismiss()
                self.framing.advance(now)
                self.guideSettle = nil
                self.gripStart = self.framing.crop
                self.framing.holdPositionForDrag()
            }
            if let base = self.gripStart {
                self.manualDraft = self.framing.cornerCrop(from:base,delta:delta)
                self.sizeBadgeUntil = now+5
                self.drawGuide(now)
            }
        }
        grip.onEnd = { [weak self] commit in
            guard let self else { return }
            let now = CACurrentMediaTime()
            if commit, let next = self.manualDraft, let base = self.gripStart, next != base {
                if self.framing.auto {
                    self.framing.director?.correct(next.width<base.width ? .plus : .minus,held:false,at:now)
                }
                self.framing.setAuto(false)
                let snapped = self.source.map { self.framing.snappedCorner(next,base:base,pixels:$0.pixels) } ?? next
                self.framing.setCrop(snapped,cue:"Resize grip",at:now)
                if snapped != next, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    self.guideSettle = (next,snapped,now)
                }
                self.sizeBadgeUntil = now+5
                self.updateStatus()
            }
            self.gripStart = nil; self.manualDraft = nil; self.dirty = true
        }
        guide.grip = grip
        func makeMove(_ corner:CornerStyle) -> MoveGrip {
        let move = MoveGrip(frame:.zero)
        move.corner = corner
        move.toolTip = "Drag to move the crop. Output switches on release."
        move.setAccessibilityLabel("Move crop")
        var base: CGRect?
        move.onDrag = { [weak self] delta in
            guard let self else { return }
            if base == nil {
                self.dashboard.dismiss()
                self.framing.advance(CACurrentMediaTime())
                self.guideSettle = nil
                base = self.framing.crop
                self.framing.holdPositionForDrag()
            }
            if let base { self.manualDraft = self.framing.translated(base,delta:delta); self.drawGuide(CACurrentMediaTime()) }
        }
        move.onFinish = { [weak self] commit in
            guard let self else { return }
            if commit, let next = self.manualDraft, next != base {
                self.framing.finishMove(next,at:CACurrentMediaTime())
                self.updateStatus()
            }
            base = nil; self.manualDraft = nil; self.dirty = true
        }
        return move
        }
        guide.moveGrip = makeMove(.bottomLeft)
        guide.upperMoveGrip = makeMove(.upperRight)
        syncFrameRecorder()
    }
    @objc func openFrameMenu(_ sender:NSButton) { dashboard.toggle(anchor:sender) }
    @objc func frameRecordAction(_ sender:NSButton) {
        if recorder.recording { toggleClipPause() } else { startClip() }
        syncFrameRecorder()
    }
    @objc func frameStopAction(_ sender:NSButton) { endClip(); syncFrameRecorder() }
    func syncFrameRecorder() {
        guard guide.topRow != nil else { return }
        let title = recorder.recording ? (recorder.paused ? "Resume recording" : "Pause recording") : "Record video"
        frameRecord.title = recorder.recording ? (recorder.paused ? "▶" : "Ⅱ") : ""
        // A drawn dot sits exactly in the middle; the text glyph did not.
        frameRecord.image = recorder.recording ? nil : FrameButton.dot
        frameRecord.imagePosition = recorder.recording ? .noImage : .imageOnly
        guide.border = recorder.recording ? (recorder.paused ? .paused : .recording) : .normal
        frameRecord.contentTintColor = recorder.recording ? NSColor(white:0.94,alpha:1) : NSColor.systemRed.withAlphaComponent(0.85)
        frameStop.isHidden = !recorder.recording
        frameRecordHUD.isHidden = !recorder.recording
        if !recorder.recording, !frameRecordHUD.stringValue.isEmpty { frameRecordHUD.stringValue = "" }
        guide.recordActive = recorder.recording
        refreshRecordingHUD(CACurrentMediaTime())
        frameRecord.toolTip = title; frameRecord.setAccessibilityLabel(title)
        frameRecord.isEnabled = !recorder.finishing && (recorder.recording || (live && !framing.blank))
        frameStop.isEnabled = recorder.recording
        if dashboard.shown { dashboard.refresh() }
    }
    func refreshRecordingHUD(_ now:Double) {
        guard recorder.recording else { return }
        guard now-lastRecordingHUD >= 0.25 || frameRecordHUD.stringValue.isEmpty else { return }
        lastRecordingHUD = now
        let m = Int(recorder.elapsed(at:now)/60)
        let time = m == 0 ? "<1 min" : "\(m) min"
        let tag = recorder.paused ? "Paused" : "●"
        let line = NSMutableAttributedString(string:tag,attributes:[.foregroundColor: recorder.paused
            ? NSColor(white:0.87,alpha:0.78)
            : NSColor.systemRed.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.85 : 0.65+0.20*sin(now*Double.pi*0.8))])
        line.append(NSAttributedString(string:"  \(time) · \(recorder.sizeLabel)",attributes:[.foregroundColor:NSColor(white:0.95,alpha:0.94)]))
        frameRecordHUD.attributedStringValue = line
        frameRecordHUD.setAccessibilityLabel("\(recorder.paused ? "Paused" : "Recording"), \(time), \(recorder.sizeLabel)")
    }
}
