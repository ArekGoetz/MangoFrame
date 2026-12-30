import AppKit

/// Writing lines inside the frame while the pen is on: faint blue dashes every 32 points,
/// 28 on and 4 off, each row starting with half a gap so every gap's middle sits on a multiple of 32.
/// On this screen only; MangoFrame's windows never reach the output or the movie.
final class PenGrid {
    static let spacing: CGFloat = 48, dash: CGFloat = 42, gap: CGFloat = 6, fade = 0.35
    private(set) var panel: NSPanel?
    private let lines = CAShapeLayer(), under = CAShapeLayer(), ends = CAShapeLayer()
    private(set) var shown = false
    private var box = CGRect.zero

    /// The rows, in the frame's own points with y pointing down from its top edge.
    static func rows(height:CGFloat) -> [CGFloat] { stride(from:spacing,to:height,by:spacing).map { $0 } }
    /// The dash pattern begins with this much of a gap, so gaps are centred on multiples of 32.
    static let phase: CGFloat = dash+gap/2

    func update(crop:CGRect?,on:Bool,isolated:Bool) {
        let want = on && crop != nil
        if want, let crop, crop != box { place(crop,isolated:isolated) }
        guard want != shown else { return }
        shown = want
        guard let p = panel else { return }
        if want { present(p,isolated:isolated) }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = still ? 0 : Self.fade
            p.animator().alphaValue = want ? 1 : 0
        }) { [weak self] in if self?.shown == false { p.orderOut(nil) } }
    }
    private func place(_ crop:CGRect,isolated:Bool) {
        box = crop
        if panel == nil {
            let p = Laser.overlay(crop,level:NSWindow.Level.floating.rawValue-1)
            p.title = "MangoFrame writing lines"
            p.alphaValue = 0
            let v = NSView(frame:CGRect(origin:.zero,size:crop.size))
            v.wantsLayer = true
            // White underneath shows in the gaps on dark backgrounds; the blue dashes sit on it,
            // with one slightly darker point at each end.
            under.strokeColor = NSColor(white:1,alpha:1).cgColor
            lines.strokeColor = NSColor(srgbRed:0.53,green:0.42,blue:0.24,alpha:1).cgColor
            lines.lineDashPattern = [NSNumber(value:Double(Self.dash)),NSNumber(value:Double(Self.gap))]
            lines.lineDashPhase = Self.phase
            ends.strokeColor = NSColor(srgbRed:0.35,green:0.27,blue:0.15,alpha:1).cgColor
            ends.lineDashPattern = [1,NSNumber(value:Double(Self.dash-2)),1,NSNumber(value:Double(Self.gap))]
            ends.lineDashPhase = Self.phase
            for l in [under,lines,ends] { l.fillColor = nil; l.lineWidth = 1; v.layer?.addSublayer(l) }
            p.contentView = v
            panel = p
        }
        guard let p = panel else { return }
        p.setFrame(crop,display:false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [under,lines,ends] { l.frame = CGRect(origin:.zero,size:crop.size); l.contentsScale = p.backingScaleFactor }
        let path = CGMutablePath()
        for y in Self.rows(height:crop.height) {
            // Half a point in, so a 1-point line stays crisp.
            let up = (crop.height-y).rounded()+0.5
            path.move(to:CGPoint(x:0,y:up)); path.addLine(to:CGPoint(x:crop.width,y:up))
        }
        for l in [under,lines,ends] { l.path = path }
        CATransaction.commit()
    }
}

/// Short tips for the frame's own buttons and handles. Their panels never become active,
/// so macOS would not show the usual tooltips; this shows the same words after a short rest.
final class HoverTip {
    static var delay = 0.6
    private var panel: NSPanel?
    private let label = NSTextField(labelWithString:"")
    private var over: (view:NSView,since:Double)?
    private(set) var text: String?

    func update(_ now:Double,mouse:CGPoint,avoid:[CGRect] = [],isolated:Bool) {
        let view = Self.tipped(at:mouse)
        if view !== over?.view { over = view.map { ($0,now) }; hide() }
        guard let over, let tip = over.view.toolTip, !tip.isEmpty, now-over.since >= Self.delay,
              let w = over.view.window, w.isVisible else { return }
        if text != tip || panel?.isVisible != true {
            show(tip,beside:w.convertToScreen(over.view.convert(over.view.bounds,to:nil)),panel:w.frame,avoid:avoid,isolated:isolated)
        }
    }
    /// The MangoFrame view under the mouse that has a tip, if any.
    static func tipped(at p:CGPoint) -> NSView? {
        let number = NSWindow.windowNumber(at:p,belowWindowWithWindowNumber:0)
        guard let w = NSApp.window(withWindowNumber:number), !w.ignoresMouseEvents, let content = w.contentView else { return nil }
        let local = content.convert(w.convertPoint(fromScreen:p),from:nil)
        var v = content.hitTest(local)
        while let x = v {
            if let t = x.toolTip, !t.isEmpty { return x }
            v = x.superview
        }
        return nil
    }
    func hide() {
        text = nil
        panel?.orderOut(nil)
    }
    /// At most three words on a line.
    static func lines(_ tip:String) -> String {
        // Lines that are already broken stay as they are.
        if tip.contains("\n") { return tip }
        let w = tip.split(separator:" ")
        return stride(from:0,to:w.count,by:3).map { w[$0..<min(w.count,$0+3)].joined(separator:" ") }.joined(separator:"\n")
    }
    /// Straight above the button, or below it, just off its bar. Where an open column is in the way, the nearest free
    /// place beside it.
    static func place(_ size:CGSize,beside r:CGRect,panel w:CGRect,avoid:[CGRect],screen:CGRect) -> CGPoint {
        let g: CGFloat = 4, taken = [w]+avoid
        func inX(_ x:CGFloat) -> CGFloat { min(max(x,screen.minX+2),screen.maxX-size.width-2) }
        var xs = [inX(r.midX-size.width/2)], ys = [CGFloat]()
        for a in [r]+taken {
            xs.append(a.maxX+g); xs.append(a.minX-g-size.width)
            ys.append(a.maxY+g); ys.append(a.minY-g-size.height)
        }
        ys.append(r.midY-size.height/2)
        var best: (p:CGPoint,d:CGFloat)?
        for y in ys { for x in xs {
            let b = CGRect(x:x,y:y,width:size.width,height:size.height)
            guard screen.contains(b), !taken.contains(where:{ $0.intersects(b) }), !b.intersects(r) else { continue }
            // The gap to the button, and a little for not being in line with it.
            let dx = max(0,b.minX-r.maxX,r.minX-b.maxX), dy = max(0,b.minY-r.maxY,r.minY-b.maxY)
            let d = hypot(dx,dy)+0.2*min(abs(b.midX-r.midX),abs(b.midY-r.midY)+size.width/2)
            if best == nil || d < best!.d-0.5 { best = (b.origin,d) }
        } }
        let p = best?.p ?? CGPoint(x:inX(r.midX-size.width/2),y:min(max(w.maxY+g,screen.minY+2),screen.maxY-size.height-2))
        return CGPoint(x:p.x.rounded(),y:p.y.rounded())
    }
    private func show(_ tip:String,beside r:CGRect,panel w:CGRect,avoid:[CGRect],isolated:Bool) {
        if panel == nil {
            let p = Laser.overlay(.zero,level:NSWindow.Level.floating.rawValue+2)
            p.title = "MangoFrame tip"
            let v = NSView()
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor(white:0.08,alpha:0.76).cgColor
            v.layer?.cornerRadius = 5
            label.maximumNumberOfLines = 0; label.alignment = .center
            label.textColor = NSColor(white:0.96,alpha:1)
            v.addSubview(label)
            p.contentView = v
            panel = p
        }
        guard let p = panel else { return }
        text = tip
        label.font = .systemFont(ofSize:(11*App.uiScale).rounded(),weight:.medium)
        label.stringValue = Self.lines(tip)
        label.sizeToFit()
        let size = CGSize(width:ceil(label.frame.width)+14,height:ceil(label.frame.height)+6)
        label.frame.origin = CGPoint(x:7,y:3)
        let screen = NSScreen.screens.first { $0.frame.intersects(r) }?.visibleFrame ?? r
        p.setFrame(CGRect(origin:Self.place(size,beside:r,panel:w,avoid:avoid,screen:screen),size:size),display:true)
        present(p,isolated:isolated)
    }
}
