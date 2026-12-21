import AppKit
import QuartzCore

// Keeps the output raster independent of whether an audience drawable exists.
struct OutputPlan {
    var wantsOBS = false
    // Preview-only starts with the virtual OBS viewport set by the source screen.
    // Once a target has been shown, preserve its exact raster even when unplugged.
    var viewport: CGSize = .zero
    static func initialViewport(visible:CGSize,scale:CGFloat) -> CGSize {
        let w = min(960,visible.width*0.48)
        return CGSize(width:(w*scale).rounded(),height:(w*scale*9/16).rounded())
    }
    enum Mode: Equatable { case previewOnly, obs, projector }
    func mode(projector: Bool) -> Mode {
        projector ? .projector : (wantsOBS ? .obs : .previewOnly)
    }
}

// Nonactivating, completely transparent except for an inside border.
// A tight panel moves the feather and its child controls together.
final class CropGuide {
    private(set) var window: NSPanel?
    private(set) var edge = CALayer()
    // Disjoint rounded outer rings make the corner fade as continuous as the sides.
    private(set) var rings = [CAShapeLayer]()
    private var edgeLine = CAShapeLayer()
    private var lastOutlineSize = CGSize.zero, lastOutlineScale: CGFloat = 0
    static let glow: CGFloat = 26
    private func makeRings() {
        for n in 0..<26 {
            let band = CAShapeLayer()
            band.fillRule = .evenOdd
            let alpha = 0.58*pow(1-Double(n)/26,1.7)
            band.fillColor = NSColor(srgbRed:1,green:0.69,blue:0.17,alpha:CGFloat(alpha)).cgColor
            edge.addSublayer(band)
            rings.append(band)
        }
        edgeLine.fillColor = NSColor.clear.cgColor
        edgeLine.strokeColor = NSColor(srgbRed:1,green:0.69,blue:0.17,alpha:1).cgColor
        edge.addSublayer(edgeLine)
    }
    private func placeRings(_ size:CGSize, scale:CGFloat) {
        guard size != lastOutlineSize || scale != lastOutlineScale else { return }
        lastOutlineSize = size; lastOutlineScale = scale
        let base = CGRect(origin:.zero,size:size)
        let padded = base.insetBy(dx:-Self.glow,dy:-Self.glow)
        let ringBase = base.offsetBy(dx:Self.glow,dy:Self.glow)
        for (n,ring) in rings.enumerated() {
            let d = CGFloat(n), outer = d+1
            let path = CGMutablePath()
            path.addRoundedRect(in:ringBase.insetBy(dx:-outer,dy:-outer),cornerWidth:outer,cornerHeight:outer)
            if d == 0 { path.addRect(ringBase) }
            else { path.addRoundedRect(in:ringBase.insetBy(dx:-d,dy:-d),cornerWidth:d,cornerHeight:d) }
            ring.frame = padded
            ring.contentsScale = scale
            ring.path = path
        }
        edgeLine.frame = base
        edgeLine.contentsScale = scale
        edgeLine.lineWidth = max(1,2/scale)
        edgeLine.path = CGPath(rect:base.insetBy(dx:edgeLine.lineWidth/2,dy:edgeLine.lineWidth/2),transform:nil)
    }
    var visible: Bool { window?.isVisible == true }
    var padWindow:NSPanel?
    private(set) var topPanel:NSPanel?
    private(set) var gripPanel:NSPanel?
    var topRow:NSStackView?
    var grip:FrameGrip?
    var moveGrip: MoveGrip?
    var upperMoveGrip: MoveGrip?
    var recordRow: NSStackView?
    var recordActive = false
    private var laidOutRecording = false
    private(set) var recordPanel: NSPanel?
    private(set) var sizePanel: NSPanel?
    private let sizeLabel = NSTextField(labelWithString:"")
    private(set) var movePanel: NSPanel?
    private(set) var upperMovePanel: NSPanel?
    private(set) var screenCrop: CGRect?
    var isResizing:Bool { grip?.tracking == true }
    var isDragging:Bool { isResizing || moveGrip?.tracking == true || upperMoveGrip?.tracking == true }
    func isOverControls(_ mouse:CGPoint) -> Bool {
        [padWindow,topPanel,gripPanel,movePanel,upperMovePanel,recordPanel].contains { $0?.isVisible == true && $0?.frame.contains(mouse) == true }
    }
    private func overlayPanel(_ title:String, view:NSView, frame:CGRect) -> NSPanel {
        let p = LecturePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.title = title; p.isOpaque = false; p.hasShadow = false; p.isMovable = false
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.backgroundColor = .clear
        p.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle,.fullScreenAuxiliary]
        p.level = .floating
        p.appearance = NSAppearance(named:.darkAqua)
        p.contentView = view
        return p
    }
    private func attach(_ panel:NSPanel) {
        if let window, panel.parent !== window { window.addChildWindow(panel,ordered:.above) }
    }
    static func gripSide(_ size:CGSize) -> CGFloat { min(64,size.width/3,size.height/3) }
    private func placeFrameControls(_ box:CGRect, screen:CGRect, isolated:Bool) {
        if let topRow {
            let width:CGFloat = 108, height:CGFloat = 28
            let x = screen.minX + min(max(0,box.minX+4), max(0,screen.width-width))
            let y = screen.minY + min(max(0,box.maxY-height+2), max(0,screen.height-height))
            let r = CGRect(x:x,y:y,width:width,height:height)
            if topPanel == nil { topPanel = overlayPanel("MangoFrame crop menu",view:topRow,frame:r) }
            if let p = topPanel { put(p,r,isolated:isolated) }
        }
        let side = Self.gripSide(box.size)
        if let moveGrip {
            let r = CGRect(x:screen.minX+box.minX,y:screen.minY+box.minY,width:side,height:side)
            if movePanel == nil { movePanel = overlayPanel("MangoFrame move grip",view:moveGrip,frame:r) }
            if let p = movePanel { put(p,r,isolated:isolated) }
        }
        if let upperMoveGrip {
            let r = CGRect(x:screen.minX+box.maxX-side,y:screen.minY+box.maxY-side,width:side,height:side)
            if upperMovePanel == nil { upperMovePanel = overlayPanel("MangoFrame upper move grip",view:upperMoveGrip,frame:r) }
            if let p = upperMovePanel { put(p,r,isolated:isolated) }
        }
        if let recordRow {
            let w = min(recordActive ? 210 : 29,max(25,box.width-side*2-6))
            let r = CGRect(x:screen.minX+box.maxX-side-w-4,y:screen.minY+box.minY+3,width:w,height:24)
            if recordPanel == nil { recordPanel = overlayPanel("MangoFrame recording controls",view:recordRow,frame:r) }
            if let p = recordPanel { put(p,r,isolated:isolated) }
        }
        if let grip {
            let width = side
            let x = screen.minX + min(max(0,box.maxX-width), max(0,screen.width-width))
            let y = screen.minY + min(max(0,box.minY), max(0,screen.height-width))
            let r = CGRect(x:x,y:y,width:width,height:width)
            if gripPanel == nil { gripPanel = overlayPanel("MangoFrame crop grip",view:grip,frame:r) }
            if let p = gripPanel { put(p,r,isolated:isolated) }
        }
    }
    private func put(_ panel:NSPanel,_ frame:CGRect,isolated:Bool) {
        attach(panel)
        if frame.size != panel.frame.size { panel.setFrame(frame,display:false) }
        else if frame.origin != panel.frame.origin { panel.setFrameOrigin(frame.origin) }
        if !panel.isVisible { present(panel,isolated:isolated) }
    }
    func showSize(_ text:String?,isolated:Bool) {
        guard let text, let r = screenCrop else {
            if sizePanel?.isVisible == true { sizePanel?.orderOut(nil) }
            return
        }
        let w:CGFloat = min(108,r.width-8)
        guard w>25,r.height>=60 else { sizePanel?.orderOut(nil); return }
        if sizeLabel.stringValue != text { sizeLabel.stringValue = text }
        sizeLabel.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
        sizeLabel.alignment = .center
        sizeLabel.textColor = NSColor(srgbRed:1,green:0.76,blue:0.4,alpha:0.98)
        let frame = CGRect(x:r.maxX-w-6,y:r.minY+min(Self.gripSide(r.size)+3,r.height-24),width:w,height:19)
        if sizePanel == nil {
            sizeLabel.wantsLayer = true
            sizeLabel.layer?.backgroundColor = NSColor(white:0.06,alpha:0.68).cgColor
            sizeLabel.layer?.cornerRadius = 5
            let p = overlayPanel("MangoFrame crop pixels",view:sizeLabel,frame:frame)
            p.ignoresMouseEvents = true
            sizePanel = p
        }
        if let p = sizePanel { put(p,frame,isolated:isolated) }
    }
    var row:NSStackView?
    var buttons:[LecturePad] { row?.arrangedSubviews.compactMap { $0 as? LecturePad } ?? [] }
    func hide() {
        if visible { window?.orderOut(nil) }
        topPanel?.orderOut(nil)
        grip?.cancelDrag()
        moveGrip?.cancel()
        upperMoveGrip?.cancel()
        movePanel?.orderOut(nil)
        upperMovePanel?.orderOut(nil)
        recordPanel?.orderOut(nil)
        sizePanel?.orderOut(nil)
        screenCrop = nil
        gripPanel?.orderOut(nil)
        if padWindow?.isVisible == true { buttons.forEach { $0.cancelPress() }; padWindow?.orderOut(nil) }
    }
    // Only this small dedicated panel intercepts clicks. The rest of the outline
    // is click-through. Keep its six targets together and away from the Dock.
    func arrange(_ box:CGRect,screen:CGRect,isolated:Bool) {
        guard let row else { return }
        let width = min(box.width,360)
        let height = min(46,box.height/3,width/6)
        let origin = CGRect(x:screen.minX+box.midX-width/2,y:screen.minY+box.minY+2,width:width,height:height)
        if padWindow == nil {
            let p = LecturePanel(contentRect:origin,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            p.isOpaque = false; p.hasShadow = false; p.isMovable = false; p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false; p.backgroundColor = .clear
            p.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle,.fullScreenAuxiliary]
            p.level = .floating
            let v = NSView(frame:CGRect(origin:.zero,size:origin.size))
            v.addSubview(row)
            NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo:v.leadingAnchor),row.topAnchor.constraint(equalTo:v.topAnchor),
                row.trailingAnchor.constraint(equalTo:v.trailingAnchor),row.bottomAnchor.constraint(equalTo:v.bottomAnchor)])
            p.contentView = v; padWindow = p
        }
        if let p = padWindow {
            if p.frame != origin && !buttons.contains(where: { $0.isTrackingPress }) { p.setFrame(origin,display:false) }
            if !p.isVisible { present(p,isolated:isolated) }
        }
    }

    static func eligible(requested:Bool, blank:Bool, mirror:Bool, active:Bool, excluded:Bool) -> Bool {
        requested && !blank && !mirror && active && excluded
    }
    static func localRect(_ crop:CGRect, screen:CGSize, pixels:CGSize) -> CGRect {
        let sx = pixels.width/screen.width, sy = pixels.height/screen.height
        let x0 = max(0,(crop.minX*sx).rounded()), x1 = min(pixels.width,(crop.maxX*sx).rounded())
        let y0 = max(0,(crop.minY*sy).rounded()), y1 = min(pixels.height,(crop.maxY*sy).rounded())
        return CGRect(x:x0/sx,y:(pixels.height-y1)/sy,width:(x1-x0)/sx,height:(y1-y0)/sy)
    }
    func show(_ crop:CGRect, on rect:CGRect, pixels:CGSize, isolated:Bool) {
        let box = Self.localRect(crop,screen:rect.size,pixels:pixels)
        let padded = box.offsetBy(dx:rect.minX,dy:rect.minY).insetBy(dx:-Self.glow,dy:-Self.glow)
        let layoutNeeded = screenCrop != box.offsetBy(dx:rect.minX,dy:rect.minY)
        if window == nil {
            let w = LecturePanel(contentRect:padded,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.title = "Local crop guide"
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.hidesOnDeactivate = false
            w.ignoresMouseEvents = true
            w.isMovable = false
            w.isReleasedWhenClosed = false
            w.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue-1)
            w.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle,.fullScreenAuxiliary]
            let v = NSView(frame:CGRect(origin:.zero,size:padded.size))
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor.clear.cgColor
            edge.backgroundColor = NSColor.clear.cgColor
            makeRings()
            v.layer?.addSublayer(edge)
            w.contentView = v
            window = w
        }
        guard let w = window else { return }
        if w.frame.size != padded.size { w.setFrame(padded,display:false) }
        else if w.frame.origin != padded.origin { w.setFrameOrigin(padded.origin) }
        let scale = w.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.contentsScale = scale
        edge.frame = CGRect(origin:CGPoint(x:Self.glow,y:Self.glow),size:box.size)
        screenCrop = box.offsetBy(dx:rect.minX,dy:rect.minY)
        placeRings(box.size,scale:scale)
        CATransaction.commit()
        if !w.isVisible { present(w,isolated:isolated) }
        guard layoutNeeded || recordActive != laidOutRecording else { return }
        laidOutRecording = recordActive
        arrange(box,screen:rect,isolated:isolated)
        placeFrameControls(box,screen:rect,isolated:isolated)
    }
}

// When another lecture app is running, test panels stay outside every visible
// desktop. Never depend on another process's ScreenCaptureKit exclusion list.
final class LecturePanel: NSPanel {
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
}
final class LectureWindow: NSWindow {
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?) -> NSRect {
        if !styleMask.contains(.resizable) || CommandLine.arguments.contains("--isolated") { return frameRect }
        return super.constrainFrameRect(frameRect,to:screen)
    }
}
func present(_ window:NSWindow,isolated:Bool) {
    if isolated && NSScreen.screens.contains(where:{ $0.frame.intersects(window.frame) }) {
        print("Isolation guard: test window not shown")
        return
    }
    window.orderFrontRegardless()
}
