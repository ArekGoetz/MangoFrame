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
    // One small stretchable picture per colour. Resizing the frame moves layer edges
    // instead of rebuilding paths, and the recording pulse runs outside the app.
    static let glow: CGFloat = 26
    private static let core: CGFloat = 8
    enum Border { case normal, recording, paused }
    private(set) var glowLayer = CALayer()
    private(set) var pulseLayer = CALayer()
    private var glowScale: CGFloat = 0
    var border = Border.normal { didSet { if border != oldValue { paintBorder() } } }
    static let amber = (1.0,0.69,0.17), yellow = (1.0,0.83,0.24), darkAmber = (0.86,0.50,0.07)

    /// Opacity at a point of the small picture: solid line inside, soft fade outside.
    static func glowAlpha(_ x:CGFloat,_ y:CGFloat,line:CGFloat) -> CGFloat {
        let far = glow+core
        let dx = max(glow-x,x-far,0), dy = max(glow-y,y-far,0), d = hypot(dx,dy)
        if d > 0 { return d >= glow ? 0 : 0.58*pow(1-d/glow,1.7) }
        return min(x-glow,far-x,y-glow,far-y) < line ? 1 : 0
    }
    static func glowImage(_ c:(Double,Double,Double),scale:CGFloat) -> CGImage? {
        let n = Int(((2*glow+core)*scale).rounded())
        guard n > 0, let ctx = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
            let p = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        for j in 0..<n { for i in 0..<n {
            let a = Double(glowAlpha((CGFloat(i)+0.5)/scale,(CGFloat(j)+0.5)/scale,line:max(1,2/scale)))
            let k = 4*(j*n+i)
            p[k] = UInt8(c.0*a*255); p[k+1] = UInt8(c.1*a*255); p[k+2] = UInt8(c.2*a*255); p[k+3] = UInt8(a*255)
        }}
        return ctx.makeImage()
    }
    private func placeGlow(_ size:CGSize,scale:CGFloat) {
        let padded = CGRect(origin:.zero,size:size).insetBy(dx:-Self.glow,dy:-Self.glow)
        for l in [glowLayer,pulseLayer] {
            if l.superlayer == nil {
                let whole = 2*Self.glow+Self.core
                l.contentsCenter = CGRect(x:(whole/2-1)/whole,y:(whole/2-1)/whole,width:2/whole,height:2/whole)
                edge.addSublayer(l)
            }
            if l.frame != padded { l.frame = padded }
        }
        if scale != glowScale { glowScale = scale; paintBorder() }
        else if border == .recording && pulseLayer.animation(forKey:"pulse") == nil { paintBorder() }
    }
    private func paintBorder() {
        guard glowScale > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for l in [glowLayer,pulseLayer] { l.contentsScale = glowScale; l.removeAllAnimations() }
        glowLayer.contents = Self.glowImage(border == .recording ? Self.yellow : Self.amber,scale:glowScale)
        pulseLayer.contents = Self.glowImage(Self.darkAmber,scale:glowScale)
        glowLayer.opacity = 1
        pulseLayer.opacity = 0
        guard border == .recording, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (l,from,to) in [(glowLayer,1.0,0.0),(pulseLayer,0.0,1.0)] {
            let a = CABasicAnimation(keyPath:"opacity")
            a.fromValue = from; a.toValue = to
            a.duration = 1.6; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
            a.isRemovedOnCompletion = false
            l.add(a,forKey:"pulse")
        }
    }
    // The camera sits below the outline and its handles, and ignores the mouse.
    private var cameraView: NSView?
    private var cameraAspect: CGFloat = 16.0/9
    private(set) var cameraPanel: NSPanel?
    private var cameraChanged = false
    func setCamera(_ view:NSView?,aspect:CGFloat = 16.0/9) {
        if let old = cameraPanel { old.parent?.removeChildWindow(old); old.orderOut(nil); cameraPanel = nil }
        cameraView = view; cameraAspect = aspect; cameraChanged = true
    }
    private func placeCamera(_ box:CGRect,screen:CGRect,isolated:Bool) {
        guard let cameraView, let window else { return }
        let r = CameraFeed.frame(crop:box.offsetBy(dx:screen.minX,dy:screen.minY),screen:screen,aspect:cameraAspect)
        if cameraPanel == nil {
            let p = overlayPanel("MangoFrame camera",view:cameraView,frame:r)
            p.level = window.level
            p.ignoresMouseEvents = true
            window.addChildWindow(p,ordered:.below)
            cameraPanel = p
        }
        if let p = cameraPanel, p.frame != r { p.setFrame(r,display:true) }
        if let p = cameraPanel, !p.isVisible {
            if p.parent == nil { window.addChildWindow(p,ordered:.below) }
            present(p,isolated:isolated)
            p.order(.below,relativeTo:window.windowNumber)
        }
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
    static func gripSide(_ size:CGSize) -> CGFloat { min(48,size.width/4,size.height/4) }
    private func placeFrameControls(_ box:CGRect, screen:CGRect, isolated:Bool) {
        if let topRow {
            let width:CGFloat = 130, height:CGFloat = 28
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
            let w = min(recordActive ? 214 : 35,max(25,box.width-side*2-6))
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
        cameraPanel?.orderOut(nil)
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

    static func eligible(blank:Bool, mirror:Bool, active:Bool, excluded:Bool) -> Bool {
        !blank && !mirror && active && excluded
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
        placeGlow(box.size,scale:scale)
        CATransaction.commit()
        if !w.isVisible { present(w,isolated:isolated) }
        guard layoutNeeded || cameraChanged || recordActive != laidOutRecording else { return }
        cameraChanged = false
        laidOutRecording = recordActive
        arrange(box,screen:rect,isolated:isolated)
        placeFrameControls(box,screen:rect,isolated:isolated)
        placeCamera(box,screen:rect,isolated:isolated)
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
