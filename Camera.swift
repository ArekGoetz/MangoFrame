import AppKit
import AVFoundation
import MetalKit

/// Where the camera picture goes inside the frame. The screen and the output share it.
enum CameraLayout: Int, CaseIterable {
    case full, portrait, slant, small, fullEdge
    /// In an upright frame only: the lower or upper half over the full width, and an upright 9:16 picture in a corner, as
    /// high as a 16:9 picture over the full width would be.
    /// Or the whole camera picture, as wide as the frame and not cut, at the bottom or at the top.
    case half, corner, halfTop, cornerTop, whole, wholeTop
    /// In a wide frame: the small slanted picture moved down to the corner.
    case smallBelow
    static let upright: [CameraLayout] = [.full,.wholeTop,.halfTop,.half,.whole,.cornerTop,.corner], across: [CameraLayout] = [.full,.portrait,.slant,.small,.smallBelow,.fullEdge]
    /// Neither left nor right.
    var centred: Bool { [.full,.half,.halfTop,.whole,.wholeTop].contains(self) }
    var isUpright: Bool { self != .full && Self.upright.contains(self) }
    var isCorner: Bool { self == .corner || self == .cornerTop }
    /// In an upright frame: -1 above, 1 below, 0 all of it, 2 further for the whole picture.
    var row: Int {
        switch self {
        case .half, .corner: return 1
        case .halfTop, .cornerTop: return -1
        case .whole: return 2
        case .wholeTop: return -2
        default: return 0
        }
    }
    static let slantRatio: CGFloat = 2.22, slantNarrow: CGFloat = 0.82
    /// The camera zoom button's step.
    static let zoomStep: CGFloat = 1.25
    var help: String {
        ["Whole picture, centred, full height","Portrait at the right edge","Tilted panel at the right edge","Small tilted panel at the right","Whole picture at the right edge","Lower half","Lower corner","Upper half","Upper corner","Whole picture below","Whole picture above","Small tilted panel in the lower corner"][rawValue]
    }
    static let words = ["whole, centred","portrait","slanted","small","whole, at the edge","lower half","lower corner","upper half","upper corner","whole, below","whole, above","small, below"]
    var isWhole: Bool { self == .full || self == .fullEdge }
    /// Corners (top left, top right, bottom right, bottom left) inside `r`, with y pointing down,
    /// and the middle part of the camera picture they show, as fractions of it.
    func quad(in r:CGRect,aspect:CGFloat,zoom:CGFloat = 1,left:Bool = false) -> CameraQuad {
        let a = aspect.isFinite && aspect > 0 ? aspect : 16.0/9
        var h = r.height, y = r.minY, w: CGFloat, narrow: CGFloat = 1
        // A camera narrower than the frame: zooming widens it to fill the frame, side bars included.
        let narrower = h*a < r.width-0.5
        let fill = narrower && isWhole ? min(1,max(0,(zoom-1)/(Self.zoomStep-1))) : 0
        switch self {
        case .full, .fullEdge: w = min(r.width,h*a); w += (r.width-w)*fill
        case .portrait: w = min(r.width,h*9/16)
        case .slant: w = min(r.width,h/Self.slantRatio); narrow = Self.slantNarrow
        case .small, .smallBelow: h = r.height/2; y = self == .small ? r.midY-h/2 : r.maxY-h; w = min(r.width,h/Self.slantRatio); narrow = Self.slantNarrow
        case .half: h = r.height/2; y = r.maxY-h; w = r.width
        case .corner: h = min(r.height,(r.width*9/16).rounded()); y = r.maxY-h; w = h*9/16
        case .halfTop: h = r.height/2; w = r.width
        case .cornerTop: h = min(r.height,(r.width*9/16).rounded()); w = h*9/16
        case .whole: h = min(r.height,(r.width/a).rounded()); y = r.maxY-h; w = r.width
        case .wholeTop: h = min(r.height,(r.width/a).rounded()); w = r.width
        }
        w = max(1,w.rounded())
        let x = centred ? (r.midX-w/2).rounded() : r.maxX-w
        // The tilted panel keeps its full height on the right; the far, left side is shorter.
        let inset = h*(1-narrow)/2
        var corners = [CGPoint(x:x,y:y+inset),CGPoint(x:x+w,y:y),CGPoint(x:x+w,y:y+h),CGPoint(x:x,y:y+h-inset)]
        // On the left edge: the mirror image of the same panel, still listed top left first.
        if left && !centred {
            let flip = { (p:CGPoint) in CGPoint(x:r.minX+r.maxX-p.x,y:p.y) }
            corners = [flip(corners[1]),flip(corners[0]),flip(corners[3]),flip(corners[2])]
        }
        // Cut the picture symmetrically to the flat panel's shape, then zoom into its middle.
        var seen = fit(CGSize(width:a,height:1),w/max(1,h))
        let z = fill > 0 || (narrower && isWhole) ? 1 : max(1,zoom)
        seen = CGRect(x:seen.midX-seen.width/z/2,y:seen.midY-seen.height/z/2,width:seen.width/z,height:seen.height/z)
        return CameraQuad(corners:corners,crop:CGRect(x:seen.minX/a,y:seen.minY,width:seen.width/a,height:seen.height))
    }
}
struct CameraQuad: Equatable {
    var corners: [CGPoint]
    var crop: CGRect
    /// 0 to 1: round corners and a fine line around the picture, where it stands off the frame's edges.
    var edged: CGFloat = 0
    var bounds: CGRect {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!)
    }
}

/// The camera on this screen: the renderer draws it here exactly as in the output,
/// on a clear background, and the panel makes it partly transparent.
class CameraSurface: Surface {
    /// A drag on the camera picture: 0 begins, 1 moves, 2 ends, with the distance so far (y down).
    var onGesture: ((Int,CGPoint)->Void)?
    /// In a portrait frame the picture also goes up, down and across.
    var allWays = false { didSet { if allWays != oldValue { window?.invalidateCursorRects(for:self) } } }
    static let cross: NSCursor = {
        guard let i = NSImage(systemSymbolName:"arrow.up.and.down.and.arrow.left.and.right",accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:17,weight:.semibold).applying(.init(paletteColors:[.white]))) else { return .openHand }
        let s = NSSize(width:i.size.width+4,height:i.size.height+4)
        let shown = NSImage(size:s,flipped:false) { r in
            let shade = NSShadow(); shade.shadowColor = NSColor(white:0,alpha:0.9); shade.shadowBlurRadius = 2; shade.set()
            i.draw(in:r.insetBy(dx:2,dy:2)); return true
        }
        return NSCursor(image:shown,hotSpot:NSPoint(x:s.width/2,y:s.height/2))
    }()
    /// Where a drag can take the picture.
    let hints = DragHints(frame:.zero)
    /// The pointer over an edge: arrows to wherever the picture can go, one after the other. While the picture is dragged the
    /// arrow stays on its edge, and there is no other pointer. The glass has a cross: it goes anywhere.
    var hand: NSCursor { fixedHand ?? (hints.holding ? DragHints.nothing : arrows) }
    private var arrows: NSCursor { DragHints.cursor(hints.open(grip),at:CACurrentMediaTime()-since,only:heading) }
    /// Where it is held, or would be: only the ways that are natural there count.
    var grip = DragHints.Grip.any { didSet { if grip != oldValue { since = CACurrentMediaTime() } } }
    var fixedHand: NSCursor?
    private(set) var heading: DragHints.Way?
    private var turned = CGPoint.zero, since = 0.0, looked = -1e9
    /// The mouse has just come to an edge: the arrows begin anew.
    func arrive() { let now = CACurrentMediaTime(); if now-looked > 0.3 { since = now }; looked = now }
    /// The drag has gone on to here.
    func steer(_ d:CGPoint) {
        let step = CGPoint(x:d.x-turned.x,y:d.y-turned.y)
        guard hypot(step.x,step.y) > 6 else { return }
        turned = d
        if let w = DragHints.way(step,among:hints.open(grip)) { heading = w }
        if hints.holding { hints.look(arrows) }
    }
    func letGo() { heading = nil; turned = .zero; hints.letGo() }
    var overEdge: ((CGPoint)->Bool)?
    private func shape() { FramePointer.look?() }
    private var start: CGPoint?, at = CGPoint.zero, moved = false
    /// The button went down and up in one place.
    func clicked() {}
    // A click would lift this window over those that belong in front of it.
    override func shouldDelayWindowOrdering(for event:NSEvent) -> Bool { true }
    private func way(_ s:CGPoint) -> CGPoint { let p = FramePointer.here(); return CGPoint(x:p.x-s.x,y:s.y-p.y) }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.arrow) }
    override func mouseDown(with event:NSEvent) { NSApp.preventWindowOrdering(); start = NSEvent.mouseLocation; moved = false; letGo()
        let held = fixedHand == nil && (overEdge?(NSEvent.mouseLocation) == true || taken?() == true)
        onGesture?(0,.zero)
        let p = convert(event.locationInWindow,from:nil)
        at = CGPoint(x:p.x,y:bounds.height-p.y)
        if held { hints.take(at:at,DragHints.cursor(hints.open(grip),at:1e4)) }
        shape()
    }
    /// With a pen in hand: the picture is held here, though the mouse is not at an edge.
    var taken: (()->Bool)?
    override func mouseDragged(with event:NSEvent) {
        guard let start else { return }
        let d = way(start)
        if hypot(d.x,d.y) > 3 { moved = true
            // Taken in the middle: the arrows come with the first move, a mere click shows none.
            if grip == .inside, !hints.holding { hints.take(at:at,DragHints.cursor(hints.open(grip),at:1e4)) }
        }
        steer(d)
        onGesture?(1,d)
    }
    override func mouseUp(with event:NSEvent) {
        guard let start else { return }
        self.start = nil
        onGesture?(2,way(start))
        letGo(); shape()
        if !moved { clicked() }
    }
    override init(_ gpu:MTLDevice) {
        super.init(gpu)
        clearColor = MTLClearColorMake(0,0,0,0)
        layer?.isOpaque = false
        hints.frame = bounds; hints.autoresizingMask = [.width,.height]
        addSubview(hints)
        // A third picture in hand, so the pen never waits for the display to give one back.
        (layer as? CAMetalLayer)?.maximumDrawableCount = 3
    }
    required init(coder:NSCoder) { fatalError() }
}

/// The camera inside the frame. On this screen it is one of the app's own windows,
/// partly transparent and excluded from the capture. The renderer draws the same picture,
/// solid, into the projector output, the preview and the movie.
final class CameraFeed {
    /// Keeps only the newest picture for the renderer.
    private final class Tap: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        private let lock = NSLock()
        private var pending: CVPixelBuffer?
        /// When the camera took it, and who wants to know at once.
        private(set) var time = 0.0
        var arrived: (()->Void)?
        func captureOutput(_ output:AVCaptureOutput,didOutput sampleBuffer:CMSampleBuffer,from connection:AVCaptureConnection) {
            guard let picture = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let taken = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            lock.lock(); pending = picture; time = taken; lock.unlock()
            arrived?()
        }
        func take() -> CVPixelBuffer? {
            lock.lock(); defer { lock.unlock() }
            let picture = pending
            pending = nil
            return picture
        }
    }
    private let tap = Tap()
    func take() -> CVPixelBuffer? { tap.take() }
    var taken: Double { tap.time }
    /// Called for every picture, from the camera's own queue.
    func onPicture(_ f:@escaping ()->Void) { tap.arrived = f }
    let device: AVCaptureDevice
    let size: CGSize
    private let session = AVCaptureSession()
    private let format: AVCaptureDevice.Format
    // Shared, so a camera switched off and on again has stopped before it starts.
    private static let queue = DispatchQueue(label:"lecture.camera",qos:.userInitiated)

    /// The widest picture first, so a landscape camera gives its full wide view (a square or 4:3
    /// format can have more pixels), then the most pixels, then the highest frame rate.
    static func best(_ modes:[(width:Int,height:Int,fps:Double)]) -> Int? {
        modes.indices.max { a,b in
            let x = modes[a], y = modes[b]
            return (x.width,x.width*x.height,x.fps) < (y.width,y.width*y.height,y.fps)
        }
    }
    init(_ device:AVCaptureDevice) throws {
        let modes = device.formats.map { f -> (width:Int,height:Int,fps:Double) in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return (Int(d.width),Int(d.height),f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
        }
        guard let i = Self.best(modes) else { throw Failure("This camera offers no video format.") }
        self.device = device
        format = device.formats[i]
        size = CGSize(width:modes[i].width,height:modes[i].height)
        let input = try AVCaptureDeviceInput(device:device)
        guard session.canAddInput(input) else { throw Failure("This camera is unavailable.") }
        session.addInput(input)
        let pictures = AVCaptureVideoDataOutput()
        // Ask for every pixel of the chosen format, not a reduced picture.
        pictures.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
                                  kCVPixelBufferWidthKey as String:modes[i].width,
                                  kCVPixelBufferHeightKey as String:modes[i].height]
        pictures.alwaysDiscardsLateVideoFrames = true
        pictures.setSampleBufferDelegate(tap,queue:DispatchQueue(label:"lecture.camera.pictures",qos:.userInitiated))
        guard session.canAddOutput(pictures) else { throw Failure("This camera cannot be added to the output.") }
        session.addOutput(pictures)
    }
    /// Reports the size the camera really runs at, or why it did not start.
    func start(_ done:@escaping (Result<CGSize,Error>)->Void) {
        Self.queue.async { [self] in
            do {
                // Hold the lock through startRunning, or the session may replace the format.
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.activeFormat = format
                session.startRunning()
                guard session.isRunning else { throw Failure("The camera did not start.") }
                let d = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                DispatchQueue.main.async { done(.success(CGSize(width:Int(d.width),height:Int(d.height)))) }
            } catch { DispatchQueue.main.async { done(.failure(error)) } }
        }
    }
    func stop() { Self.queue.async { [session] in session.stopRunning() } }

    /// On this screen only, when see-through is on; solid otherwise.
    static let seeThroughOpacity: CGFloat = 0.75
}

extension App {
    static var cameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.external,.deskViewCamera],
                                         mediaType:.video,position:.unspecified).devices
    }
    /// The chosen camera while it is connected, otherwise the one macOS prefers.
    var chosenCamera: AVCaptureDevice? {
        let all = Self.cameras
        return all.first { $0.uniqueID == cameraID } ?? AVCaptureDevice.default(for:.video) ?? all.first
    }
    func chooseCamera(_ id:String) {
        cameraID = id
        if !isolated { UserDefaults.standard.set(id,forKey:"Camera") }
        // Never switches the camera on by itself; the audience would see it.
        if cameraWanted, camera?.device.uniqueID != id { setCamera(true) }
        dashboard.refresh()
    }
    func fillCameraMenu(_ menu:NSMenu) {
        let current = camera?.device.uniqueID ?? chosenCamera?.uniqueID
        for device in Self.cameras {
            let item = NSMenuItem(title:device.localizedName,action:#selector(command(_:)),keyEquivalent:"")
            item.target = self; item.tag = 120; item.representedObject = device.uniqueID
            item.state = device.uniqueID == current ? .on : .off
            menu.addItem(item)
        }
    }
    func setCameraMirror(_ on:Bool) {
        cameraMirrored = on
        if !isolated { UserDefaults.standard.set(on,forKey:"CameraMirror") }
        gpu.mirrorCamera = on
        syncCameraBar()
        dirty = true
    }
    /// A small drawing of each layout for its button, on the chosen side.
    static func layoutIcon(_ l:CameraLayout,left:Bool,narrow:Bool = false,tall:Bool = false) -> NSImage {
        let i = NSImage(size:NSSize(width:18*App.iconScale,height:14*App.iconScale),flipped:true) { r in
            // The places of a portrait frame are drawn in one.
            let r = l.isUpright || tall ? CGRect(x:r.midX-r.height*0.31,y:r.minY,width:r.height*0.62,height:r.height) : r
            let frame = NSBezierPath(rect:r.insetBy(dx:0.75,dy:0.75))
            frame.lineWidth = 1; NSColor.black.withAlphaComponent(0.55).setStroke(); frame.stroke()
            // Where the picture can sit in the middle or at an edge, the two drawings must differ.
            let q = l.quad(in:r.insetBy(dx:2,dy:2),aspect:narrow && l.isWhole ? 0.95 : 16.0/9,left:left)
            let shape = NSBezierPath()
            shape.move(to:q.corners[0]); q.corners.dropFirst().forEach { shape.line(to:$0) }; shape.close()
            NSColor.black.setFill(); shape.fill()
            return true
        }
        i.isTemplate = true
        return i
    }
    static let cameraZoomStep: CGFloat = CameraLayout.zoomStep
    static var cameraZoomTime = 0.85, cameraGlideTime = 0.85
    /// Glide from where the camera is now drawn (a glide in progress starts from its current place).
    var cameraAspect: CGFloat { camera.map { $0.size.width/max(1,$0.size.height) } ?? 16.0/9 }
    /// Before the place or the zoom changes: what follows starts from the picture as it is now.
    func glideCamera() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        // Place and size move together, from what shows now: a zoom on the way becomes part of the same motion.
        let ratio = framing.format.ratio, seen = gpu.cameraNow(ratio:ratio,aspect:cameraAspect)
        // Place and zoom often change one after the other: the speed measured first counts for both.
        if cameraPush == nil, cameraGlide != nil || cameraZoomMotion != nil {
            // On the way already: how fast, so that the new move goes on from there.
            let dt = 0.004, at = cameraStepped+dt
            stepCameraZoom(at); stepCameraGlide(at)
            cameraPush = Renderer.CameraPush(seen,gpu.cameraNow(ratio:ratio,aspect:cameraAspect),per:CGFloat(Self.cameraGlideTime/dt))
        }
        cameraGlide = CACurrentMediaTime()
        gpu.cameraMorph = Renderer.CameraMorph(from:seen)
        cameraZoomMotion = nil; gpu.cameraZoom = cameraZoomed ? Self.cameraZoomStep : 1
        guide.cameraMorphing = true
        startCameraLink()
    }
    /// A quintic from rest to rest, and the one that starts at a speed of 1 and ends at rest in the same place.
    static func glideShape(_ u:Double) -> (t:CGFloat,h:CGFloat) {
        (CGFloat(u*u*u*(u*(6*u-15)+10)),CGFloat(u*(1+u*u*(-6+u*(8-3*u)))))
    }
    /// The speed is kept as far as the picture then stays inside the frame and the window inside the picture.
    private func settlePush() {
        guard let push = cameraPush, let m = gpu.cameraMorph else { return }
        cameraPush = nil
        let ratio = framing.format.ratio
        func fits(_ k:CGFloat) -> Bool {
            for n in 0...24 {
                let s = Self.glideShape(Double(n)/24)
                gpu.cameraMorph = Renderer.CameraMorph(from:m.from,t:s.t,h:s.h,push:push.scaled(k))
                let q = gpu.cameraNow(ratio:ratio,aspect:cameraAspect), b = q.bounds, c = q.crop, e: CGFloat = 0.0015
                if b.minX < -e || b.minY < -e || b.maxX > 1+e || b.maxY > 1+e || b.width < 0.05 || b.height < 0.05 { return false }
                if c.minX < -e || c.minY < -e || c.maxX > 1+e || c.maxY > 1+e { return false }
            }
            return true
        }
        let k = [CGFloat(1),0.8,0.6,0.4,0.2].first(where:fits)
        gpu.cameraMorph = Renderer.CameraMorph(from:m.from,t:0,h:0,push:k.map(push.scaled))
    }
    /// While the camera picture is on its way the display itself asks for each picture, up to 120 a second, and gets the
    /// place for the moment at which it will show. A timer's pictures came a little early or late, which looked uneven.
    func startCameraLink() {
        guard cameraLink == nil, !synthetic, !isolated, let screen = source, cameraSurface != nil || panes.contains(where:{ $0.panel?.isVisible == true }) else { return }
        let link = screen.displayLink(target:self,selector:#selector(cameraFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum:60,maximum:120,preferred:120)
        link.add(to:.main,forMode:.common)
        cameraLink = link
    }
    @objc func cameraFrame(_ link:CADisplayLink) {
        let t = link.targetTimestamp
        stepCameraZoom(t); stepCameraGlide(t); stepPanes(t)
        let done = cameraGlide == nil && cameraZoomMotion == nil && !panesMoving
        if done { cameraLink?.invalidate(); cameraLink = nil }
        laser.follow(CACurrentMediaTime())
        showCamera(); showPanes()
    }
    /// The movie's pictures stand at even times; the camera is put where it belongs at that time, not a little later.
    func placeCameraForMovie(_ now:Double) {
        guard cameraGlide != nil || cameraZoomMotion != nil || panesMoving, let at = recorder.pictureTime(now,often:moving) else { return }
        stepCameraZoom(at); stepCameraGlide(at); stepPanes(at)
        laser.follow(now)
    }
    func stepCameraGlide(_ now:Double) {
        guard let g = cameraGlide else { return }
        settlePush(); cameraStepped = now
        let u = min(1,max(0,(now-g)/Self.cameraGlideTime)), s = Self.glideShape(u)
        if u >= 1 { cameraGlide = nil; gpu.cameraMorph = nil; guide.cameraMorphing = false }
        else if let m = gpu.cameraMorph { gpu.cameraMorph = Renderer.CameraMorph(from:m.from,t:s.t,h:s.h,push:m.push) }
        dirty = true
    }
    func setupCameraBar() {
        cameraColumn.perRow = 2
        cameraColumn.children = [keyColorRow]
        // Off, then green (the usual backdrop), blue, white and black.
        let off = FrameButton()
        off.image = NSImage(systemSymbolName:"circle.slash",accessibilityDescription:"No transparency")
        off.title = off.image == nil ? "Off" : ""; off.imagePosition = off.image == nil ? .noImage : .imageOnly
        off.isBordered = false; off.tag = -1
        off.toolTip = "Solid"; off.setAccessibilityLabel("Solid")
        off.target = self; off.action = #selector(keyColorPick(_:))
        off.widthAnchor.constraint(equalToConstant:22).isActive = true
        off.heightAnchor.constraint(equalToConstant:22).isActive = true
        keyColorButtons = [off]+CameraKeyColor.shown.map { k in
            let b = swatch(k.swatch,tag:k.rawValue,action:#selector(keyColorPick(_:)))
            b.toolTip = k.title+" see-through"; b.setAccessibilityLabel(k.title)
            if k == .all { b.title = "A"; b.font = .systemFont(ofSize:11,weight:.bold); b.contentTintColor = NSColor(white:0.96,alpha:1) }
            return b
        }
        keyColorRow.set(keyColorButtons)
        func icon(_ b:FrameButton,_ image:NSImage?,_ fallback:String,_ help:String,_ action:Selector,width:CGFloat = 27) {
            b.image = image
            b.title = image == nil ? fallback : ""
            b.imagePosition = image == nil ? .noImage : .imageOnly
            b.isBordered = false
            b.font = .systemFont(ofSize:14,weight:.semibold)
            b.toolTip = help; b.setAccessibilityLabel(help)
            b.target = self; b.action = action
            b.widthAnchor.constraint(equalToConstant:width).isActive = true
            b.heightAnchor.constraint(equalToConstant:24).isActive = true
        }
        icon(cameraMirror,NSImage(systemSymbolName:"arrow.left.and.right.righttriangle.left.righttriangle.right",accessibilityDescription:nil),"⇋","Mirror",#selector(mirrorAction(_:)),width:23)
        icon(cameraSeeThroughButton,NSImage(systemSymbolName:"circle.lefthalf.filled",accessibilityDescription:nil),"◐","Transparency",#selector(cameraSeeThroughAction(_:)),width:23)
        cameraInfo.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
        cameraInfo.textColor = NSColor(white:0.95,alpha:0.95)
        cameraInfo.alignment = .center
        for l in CameraLayout.allCases {
            let b = FrameButton()
            b.tag = l.rawValue
            icon(b,Self.layoutIcon(l,left:false),"\(l.rawValue+1)",l.help,#selector(cameraLayoutAction(_:)),width:23)
            cameraLayoutButtons.append(b)
        }
        icon(cameraPlace,Self.layoutIcon(cameraLayout,left:cameraOnLeft),"▣","Position",#selector(cameraPlaceAction(_:)),width:23)
        icon(cameraSide,nil,"R|L","Left or right edge",#selector(cameraSideAction(_:)),width:32)
        icon(cameraZoom,nil,"+","Zoom 1.25×",#selector(cameraZoomAction(_:)),width:22)
        icon(cameraPicker,NSImage(systemSymbolName:"arrow.triangle.2.circlepath.camera",accessibilityDescription:nil),"▾","Choose",#selector(pickCameraAction(_:)),width:23)
        syncCameraBar()
    }
    /// The camera panel stays solid; see-through only makes the key colour (green by default) 75% transparent.
    var cameraScreenOpacity: CGFloat { 1 }
    func syncCameraBar() {
        let on = cameraWanted || camera != nil
        let amber = Self.accent, plain = NSColor(white:0.95,alpha:0.92)
        cameraMirror.contentTintColor = cameraMirrored ? amber : plain
        cameraMirror.setAccessibilityValue(cameraMirrored ? "On" : "Off")
        cameraSeeThroughButton.contentTintColor = cameraSeeThrough ? amber : plain
        cameraSeeThroughButton.toolTip = "Transparency"
        cameraSeeThroughButton.setAccessibilityValue(cameraSeeThrough ? gpu.cameraKeyColor.title+(gpu.cameraKeyColor == .all ? " 50% transparent" : " 75% transparent") : "Solid")
        // The chosen colour has a bright border; Off is amber while the camera is solid.
        for b in keyColorButtons {
            let chosen = b.tag < 0 ? !cameraSeeThrough : cameraSeeThrough && b.tag == gpu.cameraKeyColor.rawValue
            if b.tag < 0 { b.contentTintColor = chosen ? amber : plain }
            else { b.layer?.borderWidth = chosen ? 2 : 1; b.layer?.borderColor = chosen ? amber.cgColor : NSColor(white:1,alpha:0.5).cgColor }
            b.setAccessibilityValue(chosen ? "Chosen" : "")
        }
        gpu.cameraKeyStrength = cameraSeeThrough ? 0.75 : 0
        cameraInfo.stringValue = cameraNative.isEmpty ? "Starting…" : cameraNative
        cameraChoiceColumn.set((on ? [cameraInfo] : [])+(cameraPicker.isHidden ? [] : [cameraPicker]))
        for b in cameraLayoutButtons {
            b.image = CameraLayout(rawValue:b.tag).map { Self.layoutIcon($0,left:cameraOnLeft,narrow:cameraNarrower,tall:frameUpright) }
            b.contentTintColor = NSColor(white:0.95,alpha:0.8)
        }
        cameraPlace.image = Self.layoutIcon(cameraLayout,left:cameraOnLeft,narrow:cameraNarrower,tall:frameUpright)
        cameraPlace.contentTintColor = amber
        cameraPlace.setAccessibilityValue(cameraLayout.help)
        // L R, without a bar; greyed out while the camera is centred.
        cameraSide.attributedTitle = Self.pairTitle("L","R",second:!cameraOnLeft,bar:false,off:cameraLayout.centred)
        cameraSide.isEnabled = !cameraLayout.centred
        cameraSide.setAccessibilityValue(cameraOnLeft ? "Left" : "Right")
        cameraZoom.title = cameraZoomed ? "−" : "+"
        cameraZoom.toolTip = cameraZoomed ? "Whole picture" : cameraNarrower ? "Fill" : "Zoom 1.25×"
        cameraZoom.setAccessibilityLabel(cameraZoom.toolTip ?? "")
        cameraZoom.contentTintColor = cameraZoomed ? amber : plain
        cameraPicker.contentTintColor = plain
        for b in [cameraPlace,cameraSide,cameraZoom] { b.isHidden = !on }
        // Top to bottom: mirror and see-through (whose colours open right beside it), then the other positions.
        // The edge-glued whole picture only when the camera is narrower than the frame.
        cameraColumn.set([cameraMirror,cameraSeeThroughButton]+cameraPlaces.filter { $0 != cameraLayout && cameraLayoutButtons.indices.contains($0.rawValue) }.map { cameraLayoutButtons[$0.rawValue] })
        if !on { cameraColumn.close() }
        cameraSurface?.allWays = frameUpright || cameraLayout == .small || cameraLayout == .smallBelow
        guide.cameraLayout = cameraLayout
        guide.cameraOnLeft = cameraOnLeft
        guide.cameraOpacity = cameraScreenOpacity
        guide.refreshBar()
        syncFrameRecorder()
        // The PDF goes along, beside it.
        syncBeside()
        dirty = true
    }
    /// "R|L" or "HD|UHD", the chosen side bold and amber.
    static func pairTitle(_ a:String,_ b:String,second:Bool,bar:Bool = true,off:Bool = false) -> NSAttributedString {
        let amber = off ? NSColor(white:0.95,alpha:0.25) : accent
        let out = NSMutableAttributedString()
        for (word,chosen) in [(a,!second)]+(bar ? [("|",false)] : [(" ",false)])+[(b,second)] {
            out.append(NSAttributedString(string:word,attributes:[.font:NSFont.systemFont(ofSize:(14*uiScale).rounded(),weight:chosen ? .bold : .regular),
                .foregroundColor:chosen ? amber : NSColor(white:0.95,alpha:word == "|" ? 0.35 : 0.55)]))
        }
        return out
    }
    /// Off at every start; on, it also applies to the external screen and to recordings.
    func setCameraSeeThrough(_ on:Bool) {
        cameraSeeThrough = on
        syncCameraBar()
    }
    /// The transparency button shows the colour choices beside it.
    @objc func cameraSeeThroughAction(_ sender:NSButton) { keyColorRow.toggle(isolated:isolated) }
    @objc func keyColorPick(_ sender:NSButton) {
        if let k = CameraKeyColor(rawValue:sender.tag) {
            gpu.cameraKeyColor = k
            if !isolated { UserDefaults.standard.set(k.rawValue,forKey:"CameraKeyColor") }
            setCameraSeeThrough(true)
        } else { setCameraSeeThrough(false) }
    }
    /// The camera is narrower than the frame (a 16:9 camera in cinema): it can sit at either edge or in the middle.
    var cameraNarrower: Bool {
        let a = camera.map { $0.size.width/max(1,$0.size.height) } ?? 16.0/9
        return a < framing.format.ratio*0.98
    }
    /// From the left edge to the right: small, slanted, portrait on the left; whole picture at the left,
    /// centred and at the right (the edges only for a narrower camera); portrait, slanted, small on the right.
    func cameraLadder() -> [(layout:CameraLayout,left:Bool)] {
        let edges: [(layout:CameraLayout,left:Bool)] = cameraNarrower ? [(.fullEdge,true)] : []
        let right: [(layout:CameraLayout,left:Bool)] = cameraNarrower ? [(.fullEdge,false)] : []
        return [(.small,true),(.slant,true),(.portrait,true)]+edges+[(.full,false)]+right+[(.portrait,false),(.slant,false),(.small,false)]
    }
    func cameraIndex(_ l:CameraLayout,left:Bool,in ladder:[(layout:CameraLayout,left:Bool)]) -> Int {
        let l = l == .smallBelow ? .small : l
        if let i = ladder.firstIndex(where:{ $0.layout == l && ($0.layout == .full || $0.left == left) }) { return i }
        return ladder.firstIndex { $0.layout == .full } ?? 0
    }
    /// In the middle of a wider frame a camera starts filling it, with no bars at the sides. The whole picture is one click
    /// away, and in a frame of its own shape or narrower nothing is zoomed.
    func fillMiddle(now:Bool = false) {
        if cameraLayout == .full, cameraNarrower, !cameraZoomed { setCameraZoom(true); filledByDrag = true }
        else if filledByDrag, !cameraNarrower { setCameraZoom(false) }
        if now { cameraZoomMotion = nil; gpu.cameraZoom = cameraZoomed ? Self.cameraZoomStep : 1 }
    }
    static let cameraGestureStep: CGFloat = 110
    /// A portrait frame has its own places for the camera, none of them slanted.
    var frameUpright: Bool { framing.format.upright }
    var cameraPlaces: [CameraLayout] { frameUpright ? CameraLayout.upright : CameraLayout.across.filter { $0 != .fullEdge || cameraNarrower } }
    /// After the frame has changed shape: the nearest place that this shape has.
    func fitCameraPlace() {
        if guide.recordRow != nil, frameUpright != barUpright { arrangeBar() }
        panes.forEach(fitPanePlace)
        if !cameraPlaces.contains(cameraLayout) {
            let to: CameraLayout = frameUpright ? ([.small,.smallBelow].contains(cameraLayout) ? .corner : .full) : (cameraLayout == .corner ? .smallBelow : cameraLayout.isCorner ? .small : .full)
            cameraLayout = to; gpu.cameraLayout = to
            cameraGlide = nil; gpu.cameraMorph = nil; guide.cameraMorphing = false
            previousCamera = nil; cameraGestureStart = nil
            leaveFill()
        }
        if cameraWanted { fillMiddle() }
        syncCameraBar()
        // Whatever now shares a place is moved apart.
        for s in Slab.allCases where isOn(s) && !(s == .pdf && pdf.beside != nil) { relocate(s,to:spot(s)) }
    }
    /// In an upright frame: the whole frame in the middle of a small map, the halves above and below it, the corners
    /// beside those, and beyond the halves the whole picture, not cut. A drag moves over the map by as many steps as it is long, so a diagonal one goes from the whole frame
    /// straight to a corner, and back. A corner dragged up or down goes to the other corner on its side.
    func uprightPlace(_ from:(layout:CameraLayout,left:Bool),_ dx:CGFloat,_ dy:CGFloat) -> (layout:CameraLayout,left:Bool) {
        let step = Self.cameraGestureStep, right = Int((dx/step).rounded()), down = Int((dy/step).rounded())
        let x = from.layout.isCorner ? (from.left ? -1 : 1) : 0, y = from.layout.row
        let across = max(-1,min(1,x+right))
        var level = max(-2,min(2,y+down))
        if x != 0, across == x { level = down*y < 0 ? -y : y }
        if level == 0 { return (.full,false) }
        if across != 0 { return (level > 0 ? .corner : .cornerTop,across < 0) }
        return ([-2:.wholeTop,-1:.halfTop,1:.half,2:.whole][level] ?? .full,false)
    }
    func cameraGesture(_ phase:Int,_ dx:CGFloat,_ dy:CGFloat = 0) {
        if phase == 0 { cameraGestureStart = (cameraLayout,cameraOnLeft); dragBase = spots(); return }
        guard let from = cameraGestureStart else { return }
        relocate(.camera,to:cameraSurface?.grip == .inside ? carried(from,dx,dy) : dragged(from,dx,dy,cameraLadder()))
        if phase == 2 {
            if cameraLayout != from.layout || cameraOnLeft != from.left { previousCamera = from }
            cameraGestureStart = nil; dragBase = [:]
        }
    }
    /// The places where the camera picture is as large as at this one, without this one, and how far away each is, in points
    /// with y down. The middle of the frame does not count: there the picture may be enlarged.
    func carries(_ from:Spot) -> [(spot:Spot,way:CGPoint)] {
        guard from.layout != .full, let crop = guide.screenCrop else { return [] }
        let frame = CGRect(origin:.zero,size:crop.size)
        func box(_ s:Spot) -> CGRect { s.layout.quad(in:frame,aspect:cameraAspect,left:s.left).bounds }
        let here = box(from), all: [CameraLayout] = frameUpright ? CameraLayout.upright : CameraLayout.across
        return all.filter { $0 != .full && cameraPlaces.contains($0) }.flatMap { l -> [Spot] in l.centred ? [(l,false)] : [(l,true),(l,false)] }.compactMap { s in
            let b = box(s)
            guard !Self.same(s,from), abs(b.width-here.width) < 1.5, abs(b.height-here.height) < 1.5 else { return nil }
            return (s,CGPoint(x:b.midX-here.midX,y:b.midY-here.midY))
        }
    }
    /// The ways it can go like that from where it is.
    var cameraCarries: (isEmpty:Bool,ways:Set<DragHints.Way>) {
        let at = spot(.camera)
        guard isOn(.camera), let crop = guide.screenCrop else { return (true,[]) }
        let key = CarryKey(layout:at.layout,left:at.left,size:crop.size,aspect:cameraAspect)
        if let old = carrySeen, old.key == key { return (old.ways.isEmpty,old.ways) }
        func sign(_ v:CGFloat) -> CGFloat { abs(v) < 2 ? 0 : v < 0 ? -1 : 1 }
        let to = carries(at), ways = Set(DragHints.Way.allCases.filter { w in to.contains { sign($0.way.x) == w.step.x && sign($0.way.y) == w.step.y } })
        carrySeen = (key,ways)
        return (ways.isEmpty,ways)
    }
    struct CarryKey: Equatable { let layout: CameraLayout, left: Bool, size: CGSize, aspect: CGFloat }
    /// Taken in its middle it goes to the nearest of those places. A far one need not be reached: a drag of a step and a half
    /// is enough.
    func carried(_ from:Spot,_ dx:CGFloat,_ dy:CGFloat) -> Spot {
        let most = 3*Self.cameraGestureStep
        func near(_ v:CGFloat) -> CGFloat { min(most,max(-most,v)) }
        return ([(from,CGPoint.zero)]+carries(from).map { ($0.spot,CGPoint(x:near($0.way.x),y:near($0.way.y))) }).min { hypot($0.1.x-dx,$0.1.y-dy) < hypot($1.1.x-dx,$1.1.y-dy) }?.0 ?? from
    }
    /// The camera picture's place on the screen, as drawn now.
    func cameraScreenRect() -> CGRect? {
        guard let crop = guide.screenCrop else { return nil }
        let a = camera.map { $0.size.width/max(1,$0.size.height) } ?? 16.0/9
        let b = gpu.cameraQuad(in:CGRect(origin:.zero,size:crop.size),aspect:a).bounds
        return CGRect(x:crop.minX+b.minX,y:crop.maxY-b.maxY,width:b.width,height:b.height)
    }
    /// Layout and side together; remembers where the camera was, for the position button.
    func placeCamera(_ to:(layout:CameraLayout,left:Bool),remember:Bool = true) {
        if remember, to.layout != cameraLayout || to.left != cameraOnLeft { previousCamera = (cameraLayout,cameraOnLeft) }
        glideCamera()
        cameraLayout = to.layout; gpu.cameraLayout = to.layout
        cameraOnLeft = to.left; gpu.cameraOnLeft = to.left
        leaveFill(); noteCameraMove()
        syncCameraBar()
    }
    func setCameraLayout(_ l:CameraLayout) {
        // Another picture may be there already.
        if !isOn(.camera) || !Slab.allCases.contains(where:{ $0 != .camera && isOn($0) }) { layOutCamera(l); return }
        let all = apart(.camera,to:(l,cameraOnLeft),base:spots()), mine = all[.camera] ?? (l,cameraOnLeft)
        if mine.left != cameraOnLeft, !mine.layout.centred { placeCamera(mine) } else { layOutCamera(mine.layout) }
        moveOthers(.camera,all)
    }
    private func layOutCamera(_ l:CameraLayout) {
        if l != cameraLayout { previousCamera = (cameraLayout,cameraOnLeft); glideCamera() }
        cameraLayout = l
        gpu.cameraLayout = l
        leaveFill(); noteCameraMove()
        syncCameraBar()
    }
    /// The filled middle of a drag was only for the middle.
    private func leaveFill() {
        guard filledByDrag, cameraLayout != .full else { return }
        setCameraZoom(false)
    }
    /// For the scene file of a running recording: when the camera picture went where.
    private func noteCameraMove() {
        guard cameraWanted else { return }
        recorder.cameraMoved(CameraLayout.words[cameraLayout.rawValue]+(cameraLayout.centred ? "" : cameraOnLeft ? ", left" : ", right")+(cameraZoomed ? ", zoomed" : ""),at:CACurrentMediaTime())
    }
    func setCameraSide(left:Bool) {
        if left != cameraOnLeft, !cameraLayout.centred { previousCamera = (cameraLayout,cameraOnLeft); glideCamera() }
        cameraOnLeft = left
        gpu.cameraOnLeft = left
        noteCameraMove()
        syncCameraBar()
        if isOn(.camera) { relocate(.camera,to:(cameraLayout,left)) }
    }
    /// Toggles 1× and 1.25×, gliding between them.
    func setCameraZoom(_ on:Bool,remember:Bool = true) {
        // On the way to another place: one motion, to the new place at the new size.
        let gliding = cameraGlide != nil
        cameraZoomed = on
        filledByDrag = false
        let to: CGFloat = on ? Self.cameraZoomStep : 1
        if gliding { glideCamera(); noteCameraMove(); syncCameraBar(); return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { gpu.cameraZoom = to; cameraZoomMotion = nil }
        else { cameraZoomMotion = (gpu.cameraZoom,to,CACurrentMediaTime()); cameraStepped = CACurrentMediaTime(); startCameraLink() }
        noteCameraMove()
        syncCameraBar()
    }
    func stepCameraZoom(_ now:Double) {
        guard let m = cameraZoomMotion else { return }
        cameraStepped = now
        let p = min(1,max(0,(now-m.start)/Self.cameraZoomTime)), eased = Self.glideShape(p).t
        gpu.cameraZoom = m.from+(m.to-m.from)*eased
        dirty = true
        if p >= 1 { cameraZoomMotion = nil }
    }

    /// Each click swaps between the last two positions; with no earlier one it opens the column.
    @objc func cameraPlaceAction(_ sender:NSButton) { cameraColumn.toggle(isolated:isolated) }
    @objc func cameraSideAction(_ sender:NSButton) { setCameraSide(left:!cameraOnLeft) }
    @objc func cameraLayoutAction(_ sender:NSButton) { if let l = CameraLayout(rawValue:sender.tag) { setCameraLayout(l) } }
    @objc func cameraZoomAction(_ sender:NSButton) { setCameraZoom(!cameraZoomed) }
    @objc func mirrorAction(_ sender:NSButton) { setCameraMirror(!cameraMirrored) }
    @objc func pickCameraAction(_ sender:NSButton) {
        let menu = NSMenu(title:"Camera")
        fillCameraMenu(menu)
        menuOpen = true
        menu.popUp(positioning:nil,at:CGPoint(x:0,y:sender.bounds.maxY),in:sender)
        menuOpen = false
    }
    @objc func cameraJoined(_ n:Notification) {
        DispatchQueue.main.async { self.syncCameraBar(); self.dirty = true }
    }
    /// Seconds of a camera's first pictures that are not shown.
    static let cameraSettle = 0.3
    func setCamera(_ on:Bool,note:String? = nil) {
        notePace()
        camera?.stop()
        camera = nil
        cameraFirst = nil; cameraDrawn = 0; cameraNative = ""
        guide.setCamera(nil)
        _ = gpu?.acceptCamera(nil)
        cameraWanted = on
        cameraNote = note
        dirty = true
        defer { syncCameraBar(); dashboard.refresh() }
        guard on else { return }
        guard let device = chosenCamera else {
            cameraWanted = false; cameraNote = "No camera found. Connect one and try again."; return
        }
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized: openCamera(device)
        case .notDetermined:
            cameraNote = "Waiting for camera permission…"
            AVCaptureDevice.requestAccess(for:.video) { allowed in
                DispatchQueue.main.async {
                    guard self.cameraWanted, self.camera == nil else { return }
                    if allowed { self.openCamera(device); self.dashboard.refresh() }
                    else { self.setCamera(false,note:Self.cameraDenied) }
                }
            }
        default: cameraWanted = false; cameraNote = Self.cameraDenied; openPrivacy("Privacy_Camera")
        }
    }
    /// A signal is really coming in, not only asked for.
    var cameraFeeding: Bool { camera != nil && cameraDrawn > 0 && CACurrentMediaTime()-cameraLast < 2 }
    static let cameraDenied = "Allow MangoFrame in System Settings → Privacy & Security → Camera."
    private func openCamera(_ device:AVCaptureDevice) {
        do {
            let feed = try CameraFeed(device)
            camera = feed
            gpu.mirrorCamera = cameraMirrored
            gpu.cameraLayout = cameraLayout
            gpu.cameraZoom = cameraZoomed ? Self.cameraZoomStep : 1
            gpu.cameraOnLeft = cameraOnLeft
            cameraZoomMotion = nil
            let surface = cameraSurface ?? CameraSurface(gpu.device)
            cameraSurface = surface
            surface.onGesture = byEdge(.camera) { [weak self] phase,d in self?.cameraGesture(phase,d.x,d.y) }
            surface.allWays = frameUpright
            surface.overEdge = { [weak self] m in self?.onEdge(.camera,m) == true }
            surface.taken = { [weak self] in self?.barHold == .slab(.camera) }
            // The board or a PDF is there already: the camera picture comes beside it, not over all of it.
            stepAside()
            guide.setCamera(surface,aspect:feed.size.width/feed.size.height,ready:false)
            fillMiddle(now:true)
            syncCameraBar()
            cameraNote = "Starting "+device.localizedName+"…"
            // Each picture is shown as it comes, not at the app's next look: two clocks of 30 a second beat against each
            // other, so that now and then a picture was shown twice and the next one never.
            feed.onPicture { [weak self,weak feed] in
                DispatchQueue.main.async {
                    guard let self, let feed, self.camera === feed else { return }
                    self.takeCamera(CACurrentMediaTime()); if self.cameraLink == nil { self.showCamera() }
                }
            }
            feed.start { [weak self,weak feed] result in
                guard let self, let feed, self.camera === feed else { return }
                switch result {
                case .success(let size):
                    if self.filledByDrag || !self.cameraZoomed { self.fillMiddle(now:true) }
                    let fps = feed.device.activeFormat.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
                    self.cameraNative = "\(Int(size.width)) × \(Int(size.height))"+(fps > 0 ? " · \(Int(fps.rounded())) fps" : "")
                    self.syncCameraBar()
                    self.cameraNote = "\(feed.device.localizedName) \(Int(size.width)) × \(Int(size.height)) · the same here, in the output and in the recording"
                    self.dashboard.refresh()
                case .failure(let error): self.setCamera(false,note:"Camera: "+error.localizedDescription)
                }
            }
        } catch { cameraWanted = false; cameraNote = "Camera: "+error.localizedDescription }
        dirty = true
    }
    private func stepAside() {
        guard Slab.allCases.contains(where:{ $0 != .camera && isOn($0) && Self.same(spot($0),spot(.camera)) }) else { return }
        let choice: [Spot] = frameUpright ? [(.corner,false),(.corner,true),(.cornerTop,false)] : [(.small,false),(.small,true),(.smallBelow,false)]
        guard let to = choice.first(where:{ c in !Slab.allCases.contains { $0 != .camera && isOn($0) && Self.same(spot($0),c) } }) else { return }
        cameraLayout = to.layout; gpu.cameraLayout = to.layout; cameraOnLeft = to.left; gpu.cameraOnLeft = to.left
        leaveFill()
    }
    @objc func cameraLeft(_ n:Notification) {
        DispatchQueue.main.async {
            self.syncCameraBar(); self.dirty = true
            guard let gone = n.object as? AVCaptureDevice, self.camera?.device.uniqueID == gone.uniqueID else { return }
            self.setCamera(false,note:"Camera disconnected.")
        }
    }
}

/// How evenly the camera's pictures come and appear: the times between two of them.
struct CameraPace {
    private(set) var gaps = [Double]()
    private var last: Double?
    static let most = 1800
    mutating func add(_ t:Double) {
        // A pause of a second or more is a stop, not an uneven picture.
        if let l = last, t > l, t-l < 1, gaps.count < Self.most { gaps.append(t-l) }
        last = t
    }
    mutating func clear() { gaps = []; last = nil }
    /// The usual time between two pictures, how many took more than half as long again, and the longest.
    var result: (usual:Double,late:Int,longest:Double) {
        let s = gaps.sorted()
        guard let longest = s.last else { return (0,0,0) }
        let usual = s[s.count/2]
        return (usual,gaps.filter { $0 > usual*1.5 }.count,longest)
    }
    var words: String {
        let r = result
        return String(format:"%.1f ms each, %d of %d late, longest %.0f ms",r.usual*1000,r.late,gaps.count,r.longest*1000)
    }
}
extension App {
    /// The newest camera picture, if there is one, into the renderer.
    func takeCamera(_ now:Double) {
        if let camera, let picture = camera.take() {
            if cameraFirst == nil { cameraFirst = now }
            cameraLast = now
            // A camera's first pictures jump in brightness; leave them out, here and in the output.
            if now-(cameraFirst ?? now) >= Self.cameraSettle {
                cameraDrawn += 1
                if !gpu.acceptCamera(picture) { setCamera(false,note:"The camera picture could not be added to the output.") }
                // By now an earlier picture has been drawn, so nothing old or empty can show.
                else if cameraDrawn == 3 { guide.revealCamera() }
                dirty = true
                pace(taken:camera.taken)
            }
        }
    }
    /// The camera on this screen. Waiting for the display to take a camera picture held up the pen, so only a changed one is drawn.
    func showCamera() {
        guard let surface = cameraSurface, guide.cameraPanel?.isVisible == true, guide.cameraPanel?.contentView === surface else { cameraDrawing = nil; return }
        surface.matchBackingSize()
        let next = CameraDrawing(revision:gpu.cameraRevision,area:guide.cameraArea,size:surface.drawableSize)
        if next != cameraDrawing, gpu.renderCamera(surface,area:guide.cameraArea) {
            cameraDrawing = next
            surface.hints.show(gpu.cameraQuad(in:guide.cameraArea,aspect:cameraAspect),slabWays(.camera))
        }
    }
    /// About once a minute, and at each change of place, one line in build/camera-pace.txt beside the app.
    private func pace(taken:Double) {
        guard !synthetic, !isolated else { return }
        let key = "\(framing.format.title) \(CameraLayout.words[cameraLayout.rawValue]) \(Int(framing.crop.width.rounded())) × \(Int(framing.crop.height.rounded()))"
        if key != paceKey || cameraCame.gaps.count >= CameraPace.most { notePace(); paceKey = key }
        if gpu.cameraPresented == nil {
            gpu.cameraPresented = { [weak self] t in if t > 0 { self?.cameraSeen.add(t) } }
        }
        cameraCame.add(taken)
    }
    func notePace() {
        if cameraCame.gaps.count >= 150 {
            let steps = slowest.sorted { $0.value > $1.value }.map { String(format:"%@ %.0f ms",$0.key,$0.value*1000) }.joined(separator:", ")
            Self.note("camera-pace.txt","\(paceKey): camera \(cameraCame.words); on the screen \(cameraSeen.words)"+(recorder.recording ? "; recording" : "")+(output?.isVisible == true ? "; projecting" : "")+"; slowest "+steps)
        }
        cameraCame.clear(); cameraSeen.clear(); slowest = [:]
    }
    /// One line with the time into a file in the build folder beside the app, if there is such a folder.
    static func note(_ name:String,_ line:String) {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("build",isDirectory:true)
        guard FileManager.default.fileExists(atPath:folder.path) else { return }
        let file = folder.appendingPathComponent(name)
        let old = ((try? String(contentsOf:file,encoding:.utf8)) ?? "").split(separator:"\n").suffix(200).map(String.init)
        try? ((old+[ISO8601DateFormatter().string(from:Date())+"  "+line]).joined(separator:"\n")+"\n").write(to:file,atomically:true,encoding:.utf8)
    }
}

// MARK: the × on the camera picture
extension App {
    static let closeSide: CGFloat = 18, closeInset: CGFloat = 34
    func cameraCloseFrame() -> CGRect? {
        guard let crop = guide.screenCrop else { return nil }
        return closeFrame(gpu.cameraQuad(in:CGRect(origin:.zero,size:crop.size),aspect:cameraAspect))
    }
    /// It switches the camera off.
    func updateCameraClose(_ now:Double,mouse:CGPoint) {
        let place = camera != nil && cameraDrawn > 0 && guide.visible && cameraGestureStart == nil && cameraGlide == nil && !guide.isDragging ? cameraCloseFrame() : nil
        updateClose(cameraCloseBox,at:place,over:cameraScreenRect()?.contains(mouse) == true,now,mouse,tip:"Turn the camera off",#selector(closeCamera(_:)))
    }
    @objc func closeCamera(_ sender:NSButton) { hideClose(cameraCloseBox); setCamera(false) }

    // MARK: the pointer, here and for the audience
    /// While something is dragged the pointer keeps the shape of what it does, wherever it is.
    var dragPointer: NSCursor? {
        if guide.isResizing { return FramePointer.resize }
        if guide.isDragging || frameMove.dragging { return FramePointer.move }
        if curtain.grab != nil { return .resizeUpDown }
        if wiping != nil { return .closedHand }
        if lens.grab != nil { return .closedHand }
        if let p = panes.first(where:{ $0.gesture != nil }) { return p.surface?.hand }
        return cameraGestureStart != nil ? cameraSurface?.hand : nil
    }
    /// While the frame or the camera picture is dragged the pointer stays on the frame's own screen: pushed over to the
    /// projector it is set back at once.
    func pointerHome(_ p:CGPoint) -> CGPoint {
        guard !synthetic, !isolated, NSScreen.screens.count > 1, let s = source?.frame, !s.contains(p), let main = NSScreen.screens.first else { return p }
        let q = Self.inside(p,s)
        CGWarpMouseCursorPosition(CGPoint(x:q.x,y:main.frame.maxY-q.y))
        CGAssociateMouseAndMouseCursorPosition(1)
        return q
    }
    /// On the projector's screen there is nothing to click: the pointer does not go there while the frame is shown on it.
    func keepPointerHome(_ m:CGPoint) {
        guard !synthetic, !isolated, obsVisible, dragPointer == nil, let s = source, output.screen?.identity != s.identity,
              !s.frame.contains(m), output.frame.contains(m), guide.screenCrop?.intersects(output.frame) != true else { return }
        _ = pointerHome(m)
    }
    static func inside(_ p:CGPoint,_ s:CGRect) -> CGPoint { CGPoint(x:min(max(p.x,s.minX+1),s.maxX-2),y:min(max(p.y,s.minY+2),s.maxY-1)) }
    /// The audience and the movie see an ordinary arrow or the pen, never the pointers for moving and resizing: the
    /// capture leaves the system's pointer out, and the arrow is drawn into the output here, in source points.
    func outputArrow(_ m:CGPoint,typedAgo:Double,movedAgo:Double) -> CGPoint? {
        // Nor over MangoFrame's own bars, columns and panels, which the audience does not see either.
        guard let s = source, position(s.frame).contains(m), dragPointer == nil, !overControls(m) else { return nil }
        if dashboard.shown ? dashboard.inside?.frame.contains(m) == true : menuOpen { return nil }
        if laser.on, penShows(m) { return nil }
        // Nor at an edge where it has turned into arrows.
        if !laser.on, Slab.allCases.contains(where:{ onEdge($0,m) }) { return nil }
        // As macOS does while somebody types: gone until the mouse moves again.
        if typedAgo < movedAgo { return nil }
        return sourcePoint(m,screen:position(s.frame))
    }
    func syncOutputArrow(_ mouse:CGPoint) {
        guard !synthetic, !isolated, live else { if gpu.arrow != nil { gpu.arrow = nil }; return }
        func ago(_ t:CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:t) }
        let at = outputArrow(mouse,typedAgo:ago(.keyDown),movedAgo:min(ago(.mouseMoved),ago(.leftMouseDragged),ago(.leftMouseDown)))
        if gpu.arrow != at { gpu.arrow = at; if output?.isVisible == true || showPreview { dirty = true } }
    }
}
