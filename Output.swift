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
    // instead of rebuilding paths, and the flashing during a recording runs outside the app.
    static let glow: CGFloat = 26
    private static let core: CGFloat = 8
    enum Border { case normal, recording, paused }
    private(set) var glowLayer = CALayer()
    /// The recording so far, as a share of the longest video: a red bar just above the lower line, from the left corner.
    /// What is left of it, up to the right corner, flashes green while the recording runs, and is still while it is paused.
    let progressLayer = CALayer(), restLayer = CALayer()
    static let barHeight: CGFloat = 2
    var progress: Double? { didSet { if progress != oldValue { placeProgress() } } }
    private func placeProgress() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let progress, edge.bounds.height > 0 else { for l in [progressLayer,restLayer] { l.isHidden = true }; return }
        if progressLayer.superlayer == nil {
            progressLayer.backgroundColor = CGColor(srgbRed:1,green:0.13,blue:0.10,alpha:1)
            restLayer.backgroundColor = CGColor(srgbRed:0.16,green:0.92,blue:0.34,alpha:1)
            for l in [progressLayer,restLayer] { l.zPosition = 5; edge.addSublayer(l) }
        }
        let line = Self.line(glowScale), whole = edge.bounds.width-2*line, red = whole*CGFloat(min(1,max(0,progress)))
        progressLayer.isHidden = false; restLayer.isHidden = false
        progressLayer.frame = CGRect(x:line,y:line,width:red,height:Self.barHeight)
        restLayer.frame = CGRect(x:line+red,y:line,width:whole-red,height:Self.barHeight)
        let flash = border == .recording && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        restLayer.opacity = border == .recording ? 1 : 0.35
        if !flash { restLayer.removeAnimation(forKey:"flash") }
        else if restLayer.animation(forKey:"flash") == nil {
            let a = CABasicAnimation(keyPath:"opacity")
            a.fromValue = 1; a.toValue = 0.2; a.duration = App.fastPulse/2; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut); a.isRemovedOnCompletion = false
            restLayer.add(a,forKey:"flash")
        }
    }
    /// How thick the sharp line of the frame is.
    static func line(_ scale:CGFloat) -> CGFloat { max(1,2/max(1,scale)) }
    private var glowScale: CGFloat = 0
    var border = Border.normal { didSet { if border != oldValue { placeProgress() } } }
    static var amber = (1.0,0.69,0.17)
    /// In another colour.
    func repaint() { paintBorder() }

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
            let a = Double(glowAlpha((CGFloat(i)+0.5)/scale,(CGFloat(j)+0.5)/scale,line:line(scale)))
            let k = 4*(j*n+i)
            p[k] = UInt8(c.0*a*255); p[k+1] = UInt8(c.1*a*255); p[k+2] = UInt8(c.2*a*255); p[k+3] = UInt8(a*255)
        }}
        return ctx.makeImage()
    }
    private func placeGlow(_ size:CGSize,scale:CGFloat) {
        let padded = CGRect(origin:.zero,size:size).insetBy(dx:-Self.glow,dy:-Self.glow)
        for l in [glowLayer] {
            if l.superlayer == nil {
                let whole = 2*Self.glow+Self.core
                l.contentsCenter = CGRect(x:(whole/2-1)/whole,y:(whole/2-1)/whole,width:2/whole,height:2/whole)
                edge.addSublayer(l)
            }
            if l.frame != padded { l.frame = padded }
        }
        if scale != glowScale { glowScale = scale; paintBorder() }
    }
    private func paintBorder() {
        guard glowScale > 0 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        glowLayer.contentsScale = glowScale
        glowLayer.contents = Self.glowImage(Self.amber,scale:glowScale)
        glowLayer.opacity = 1
    }
    // The camera sits below the outline and its handles, and ignores the mouse.
    private var cameraView: NSView?
    private var cameraAspect: CGFloat = 16.0/9
    private(set) var cameraPanel: NSPanel?
    private var cameraChanged = false
    /// False from switching the camera on until its picture is ready; its window is clear until then.
    private var cameraReady = true
    static let cameraFade = 0.2
    func setCamera(_ view:NSView?,aspect:CGFloat = 16.0/9,ready:Bool = true) {
        if let old = cameraPanel {
            cameraPanel = nil
            if old.isVisible {
                NSAnimationContext.runAnimationGroup({ c in
                    c.duration = Self.cameraFade
                    old.animator().alphaValue = 0
                }) { old.orderOut(nil) }
            } else { old.orderOut(nil) }
        }
        cameraView = view; cameraAspect = aspect; cameraReady = ready; cameraChanged = true
    }
    /// The first good picture has been drawn: fade the camera in.
    func revealCamera() {
        guard !cameraReady else { return }
        cameraReady = true
        guard let p = cameraPanel else { return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Self.cameraFade
            p.animator().alphaValue = cameraOpacity
        }
    }
    var cameraLayout = CameraLayout.full { didSet { if cameraLayout != oldValue { cameraChanged = true } } }
    var cameraOnLeft = false { didSet { if cameraOnLeft != oldValue { cameraChanged = true } } }
    /// While the camera glides between positions its panel covers the whole frame.
    var cameraMorphing = false { didSet { if cameraMorphing != oldValue { cameraChanged = true } } }
    var cameraOpacity: CGFloat = 1 { didSet { if cameraOpacity != oldValue, cameraReady { cameraPanel?.alphaValue = cameraOpacity } } }
    /// Above other apps' windows, below every MangoFrame window: the frame, its bars, strokes and the controls.
    static let cameraLevel = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue-2)
    /// The frame's box in the camera panel's own points, with y pointing down, for drawing the picture.
    private(set) var cameraArea = CGRect.zero
    /// Lay out the bottom bar again, after a button was shown or hidden.
    func refreshBar() { cameraChanged = true }
    private func placeCamera(_ box:CGRect,screen:CGRect,isolated:Bool) {
        guard let cameraView else { return }
        // Always the whole frame: resizing the panel while the camera moves made it flash.
        let b = CGRect(origin:.zero,size:box.size)
        let r = CGRect(x:screen.minX+box.minX+b.minX,y:screen.minY+box.maxY-b.maxY,width:b.width,height:b.height)
        cameraArea = CGRect(x:-b.minX,y:-b.minY,width:box.width,height:box.height)
        if cameraPanel == nil {
            let p = overlayPanel("MangoFrame camera",view:cameraView,frame:r)
            // Not a child of the frame window, which would lift it to the frame's level.
            p.level = Self.cameraLevel
            p.ignoresMouseEvents = true
            // Only here: the output and the movie get their own solid picture.
            p.alphaValue = cameraReady ? cameraOpacity : 0
            cameraPanel = p
        }
        if let p = cameraPanel, p.frame != r { p.setFrame(r,display:true) }
        if let p = cameraPanel, !p.isVisible { present(p,isolated:isolated) }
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
    /// The bar is a column at the right edge, above the corner handle.
    var barUpright = false
    var recordActive = false
    private var laidOutRecording = false
    /// The strip has faded out until the mouse asks for it.
    var stripHidden = false
    private(set) var recordPanel: NSPanel?
    private(set) var sizePanel: NSPanel?
    private let sizeLabel = NSTextField(labelWithString:"")
    private(set) var movePanel: NSPanel?
    private(set) var upperMovePanel: NSPanel?
    private(set) var screenCrop: CGRect?
    var isResizing:Bool { grip?.tracking == true }
    /// The arrows button is being used as a handle.
    var carried = false
    var isDragging:Bool { isResizing || carried || moveGrip?.tracking == true || upperMoveGrip?.tracking == true }
    /// Over the visible part of a corner handle. It is a triangle: the empty half of its window lets the mouse through.
    func isOverCorner(_ mouse:CGPoint) -> Bool {
        func corner(_ p:NSPanel?,_ c:CornerStyle) -> Bool {
            guard let p, p.isVisible, p.frame.contains(mouse) else { return false }
            return isDragging || c.smallTriangle(CGRect(origin:.zero,size:p.frame.size)).contains(CGPoint(x:mouse.x-p.frame.minX,y:mouse.y-p.frame.minY))
        }
        return corner(gripPanel,.bottomRight) || corner(movePanel,.bottomLeft) || corner(upperMovePanel,.upperRight)
    }
    func isOverControls(_ mouse:CGPoint) -> Bool {
        [padWindow,topPanel,stripHidden ? nil : recordPanel].contains { $0?.isVisible == true && $0?.frame.contains(mouse) == true } || isOverCorner(mouse)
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
    // Graphics tools first (the laser pen), then recording, then the camera's buttons.
    static let gripMax: CGFloat = 31
    static func gripSide(_ size:CGSize) -> CGFloat { min((gripMax*App.uiScale).rounded(),size.width/4,size.height/4) }
    /// The bars and the corner handles stand 4 points off the sharp amber line, which is 1 point wide. The handles' own
    /// drawing begins 1 point inside their panel.
    static let margin: CGFloat = 5, gripMargin: CGFloat = 4
    /// In a lying frame the bar with the buttons lies at the lower edge. Only where it is so wide that it would cover the
    /// chalkboard's ledge in the middle it stands just above that, also where there is no board: it does not jump when one comes.
    static func barLift(_ frame:CGSize,bar:CGFloat) -> CGFloat {
        let unit = max(frame.width,frame.height)/1920, ledge = max(0.225*frame.width/Renderer.boardAspect,240*unit), side = gripSide(frame)
        guard frame.width-margin-side-4-bar < frame.width/2+ledge+6 else { return 0 }
        return max(0,CGFloat(BoardPicture.ledge)*unit+4-margin).rounded()
    }
    /// Above the handles' margin line: nearer to the edge by itself, higher above the ledge.
    static func barRise(_ frame:CGSize,bar:CGFloat) -> CGFloat { let l = barLift(frame,bar:bar); return l > 0 ? l : -2 }
    private func placeFrameControls(_ frame:CGRect, screen:CGRect, isolated:Bool) {
        let box = frame.insetBy(dx:Self.margin,dy:Self.margin), rim = frame.insetBy(dx:Self.gripMargin,dy:Self.gripMargin)
        if let topRow {
            // Exactly the size of its contents: a smaller panel would be stretched by AppKit, past the frame's edge.
            topRow.layoutSubtreeIfNeeded()
            let fit = topRow.fittingSize, width = fit.width.rounded(.up), height = fit.height.rounded(.up)
            let x = screen.minX + min(max(0,box.minX), max(0,screen.width-width))
            let y = screen.minY + min(max(0,box.maxY-height), max(0,screen.height-height))
            let r = CGRect(x:x,y:y,width:width,height:height)
            if topPanel == nil { topPanel = overlayPanel("MangoFrame crop menu",view:topRow,frame:r) }
            if let p = topPanel { put(p,r,isolated:isolated) }
        }
        let side = Self.gripSide(frame.size)
        recordRow?.layoutSubtreeIfNeeded()
        let barWide = (recordRow?.fittingSize.width ?? 0).rounded(.up)
        if let moveGrip, barUpright || box.maxX-side-barWide-4 >= box.minX+side {
            let r = CGRect(x:screen.minX+rim.minX,y:screen.minY+rim.minY,width:side,height:side)
            if movePanel == nil { movePanel = overlayPanel("MangoFrame move grip",view:moveGrip,frame:r) }
            if let p = movePanel { put(p,r,isolated:isolated) }
        }
        if let upperMoveGrip {
            let r = CGRect(x:screen.minX+rim.maxX-side,y:screen.minY+rim.maxY-side,width:side,height:side)
            if upperMovePanel == nil { upperMovePanel = overlayPanel("MangoFrame upper move grip",view:upperMoveGrip,frame:r) }
            if let p = upperMovePanel { put(p,r,isolated:isolated) }
        }
        if let recordRow {
            recordRow.layoutSubtreeIfNeeded()
            let fit = recordRow.fittingSize
            if barUpright {
                // Never squeezed: in a low frame it reaches out past the upper edge, as far as the screen goes.
                let w = fit.width.rounded(.up), h = fit.height.rounded(.up), y = max(0,min(box.minY+side+4,screen.height-h))
                if y+h > box.maxY-side, upperMovePanel?.isVisible == true { upperMovePanel?.orderOut(nil) }
                let r = CGRect(x:screen.minX+max(0,box.maxX-w),y:screen.minY+y,width:w,height:h)
                if recordPanel == nil { recordPanel = overlayPanel("MangoFrame recording controls",view:recordRow,frame:r) }
                if let p = recordPanel { put(p,r,isolated:isolated) }
            } else {
            // Never squeezed: in a narrow frame it reaches out past the left edge, as far as the screen goes.
            let w = fit.width.rounded(.up), x = max(0,box.maxX-side-w-4)
            // The lower left handle would lie under it there; the upper right one does the same.
            if x < box.minX+side, movePanel?.isVisible == true { movePanel?.orderOut(nil) }
            let r = CGRect(x:screen.minX+x,y:screen.minY+box.minY+Self.barRise(frame.size,bar:w),width:w,height:fit.height.rounded(.up))
            if recordPanel == nil { recordPanel = overlayPanel("MangoFrame recording controls",view:recordRow,frame:r) }
            if let p = recordPanel { put(p,r,isolated:isolated) }
            }
        }
        if let grip {
            let width = side
            let x = screen.minX + min(max(0,rim.maxX-width), max(0,screen.width-width))
            let y = screen.minY + min(max(0,rim.minY), max(0,screen.height-width))
            let r = CGRect(x:x,y:y,width:width,height:width)
            if gripPanel == nil { gripPanel = overlayPanel("MangoFrame crop grip",view:grip,frame:r) }
            if let p = gripPanel { put(p,r,isolated:isolated) }
        }
    }
    // The ☰ and ✕ bar keeps its size; the controls open below it.
    var barWidth: CGFloat { topRow?.fittingSize.width.rounded(.up) ?? 0 }
    static let barColor = NSColor(white:0.12,alpha:0.70)
    private func put(_ panel:NSPanel,_ frame:CGRect,isolated:Bool) {
        attach(panel)
        if frame.size != panel.frame.size { panel.setFrame(frame,display:panel.isVisible) }
        else if frame.origin != panel.frame.origin { panel.setFrameOrigin(frame.origin) }
        if !panel.isVisible { present(panel,isolated:isolated) }
    }
    func showSize(_ text:String?,isolated:Bool) {
        guard let text, let r = screenCrop else {
            if sizePanel?.isVisible == true { sizePanel?.orderOut(nil) }
            return
        }
        let w:CGFloat = min((108*App.uiScale).rounded(),r.width-8)
        guard w>25,r.height>=60 else { sizePanel?.orderOut(nil); return }
        if sizeLabel.stringValue != text { sizeLabel.stringValue = text }
        sizeLabel.font = .monospacedDigitSystemFont(ofSize:(11*App.uiScale).rounded(),weight:.medium)
        sizeLabel.alignment = .center
        sizeLabel.textColor = NSColor(srgbRed:1,green:0.76,blue:0.4,alpha:0.98)
        let bar = recordPanel?.frame.size ?? .zero, above = barUpright ? Self.gripSide(r.size) : max(Self.gripSide(r.size),bar.height+Self.barLift(r.size,bar:bar.width))
        let frame = CGRect(x:r.maxX-w-6-(barUpright ? bar.width : 0),y:r.minY+min(above+3,r.height-24),width:w,height:(19*App.uiScale).rounded())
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
        placeProgress()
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
