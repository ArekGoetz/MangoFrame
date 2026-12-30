import Foundation

enum Format: Equatable, CaseIterable {
    case wide, cinema, portrait, tall
    case matched(width: Int, height: Int)

    // The matched option requires a live display mode, so it is not a static preset.
    static let allCases: [Format] = [.wide, .cinema, .portrait, .tall]
    static let matchDisplayTag = 2
    init?(rawValue: Int) {
        switch rawValue {
        case 0: self = .wide
        case 1: self = .cinema
        case 3: self = .portrait
        case 4: self = .tall
        default: return nil
        }
    }
    var rawValue: Int {
        switch self {
        case .wide: return 0
        case .cinema: return 1
        case .portrait: return 3
        case .tall: return 4
        case .matched: return Self.matchDisplayTag
        }
    }
    static func native(pixels: CGSize?) -> Format? {
        guard let pixels, pixels.width.isFinite, pixels.height.isFinite,
              (2...32768).contains(pixels.width), (2...32768).contains(pixels.height) else { return nil }
        return .matched(width: Int(pixels.width.rounded()), height: Int(pixels.height.rounded()))
    }
    /// Higher than wide: sizes go by the height, and the camera has places of its own.
    var upright: Bool { ratio < 1 }
    var isNative: Bool { if case .matched = self { return true }; return false }
    var ratio: CGFloat {
        switch self {
        case .wide: return 16.0/9
        case .cinema: return 20.0/9
        case .portrait: return 9.0/20
        case .tall: return 9.0/16
        case let .matched(width, height): return CGFloat(width)/CGFloat(height)
        }
    }
    var ratioUnits: (width: Int, height: Int) {
        switch self {
        case .wide: return (16,9)
        case .cinema: return (20,9)
        case .portrait: return (9,20)
        case .tall: return (9,16)
        case let .matched(width, height):
            var a = width, b = height
            while b != 0 { (a,b) = (b,a%b) }
            return (width/a,height/a)
        }
    }
    var title: String {
        switch self {
        case .wide: return "16:9"
        case .cinema: return "20:9"
        case .portrait: return "9:20"
        case .tall: return "9:16"
        case .matched:
            let (w,h) = ratioUnits
            return w == 8 && h == 5 ? "External display (16:10)" : "External display (\(w):\(h))"
        }
    }
    var videoDimensions: (width: Int, height: Int) {
        switch self {
        case .wide: return (1920,1080)
        case .cinema: return (1920,864)
        case .portrait: return (864,1920)
        case .tall: return (1080,1920)
        case let .matched(width, height):
            // Use the display's shape, not its pixel count. Bound encoding cost
            // to HD and round both dimensions to encoder-safe even pixels.
            let s = min(1920/Double(width),1080/Double(height))
            func even(_ x: Double) -> Int { max(2,Int((x/2).rounded())*2) }
            return (even(Double(width)*s),even(Double(height)*s))
        }
    }
}

enum Resolution: Int, CaseIterable {
    case hd, uhd
    var multiplier: Int { self == .hd ? 1 : 2 }
    var label: String { self == .hd ? "HD" : "UHD" }
    func dimensions(_ format: Format) -> (width:Int,height:Int) {
        let d = format.videoDimensions
        return (d.width*multiplier,d.height*multiplier)
    }
}

func fit(_ size: CGSize, _ ratio: CGFloat) -> CGRect {
    let w = min(size.width, size.height * ratio), h = w / ratio
    return CGRect(x: (size.width-w)/2, y: (size.height-h)/2, width: w, height: h)
}

func pixelCrop(_ rect: CGRect, source: CGSize, pixels: CGSize) -> CGRect {
    rect.applying(.init(scaleX: pixels.width/source.width, y: pixels.height/source.height))
}

func sourcePoint(_ mouse: CGPoint, screen: CGRect) -> CGPoint {
    CGPoint(x: mouse.x-screen.minX, y: screen.maxY-mouse.y)
}

// Physical screen identities, never list indices. Losing the source never selects a replacement.
struct Route {
    var source: String
    var projector: String?
    var preferWindow = false
    // Routing continues to track hot-plugs while projection is muted.
    // This switch changes the sink, never the source or stream.
    var externalEnabled = true
    var activeProjector: String? { externalEnabled ? projector : nil }
    mutating func enableExternal(_ on:Bool,connected:[String],mirrored:Set<String> = []) {
        externalEnabled = on
        if on {
            preferWindow = false
            // A menu command can arrive before the screen-change notification.
            if projector == nil { lastEligible.removeAll() }
            _ = reconcile(connected,mirrored:mirrored)
        }
    }
    var preferred: String?
    private(set) var sourceLost = false
    private var lastEligible: Set<String> = []
    init(source:String,projector:String?,preferWindow:Bool = false,preferred:String? = nil) {
        self.source = source
        self.projector = projector
        self.preferWindow = preferWindow
        self.preferred = preferred
    }
    mutating func reconcile(_ connected: [String], mirrored:Set<String> = []) -> Bool {
        var eligible = Set(connected).subtracting(mirrored).subtracting([source])
        if mirrored.contains(source) { eligible.removeAll() }
        let attached = eligible.subtracting(lastEligible)
        defer { lastEligible = eligible }
        let lost = projector.map { !eligible.contains($0) } ?? false
        if lost { projector = nil }
        guard connected.contains(source) else {
            sourceLost = true
            projector = nil
            return false
        }
        if !preferWindow && !sourceLost && projector == nil && !lost && !attached.isEmpty {
            if eligible.count == 1 { projector = eligible.first }
            else if let preferred, eligible.contains(preferred) { projector = preferred }
        }
        return true
    }
}

struct Caret: Equatable {
    var box: CGRect
    var index: Int
    var pid: Int32
}

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x-b.x, a.y-b.y) }

enum Step: CaseIterable {
    case left, up, down, right, minus, plus
    var isZoom:Bool { self == .plus || self == .minus }
    var pan:CGPoint {
        switch self {
        case .left: return CGPoint(x:-1.0,y:0)
        case .right: return CGPoint(x:1.0,y:0)
        case .up: return CGPoint(x:0,y:-1)
        case .down: return CGPoint(x:0,y:1)
        case .minus,.plus: return .zero
        }
    }
}

// All geometry is in top-left source points. Only the renderer converts to backing pixels.
struct Framing {
    let size: CGSize
    private(set) var format: Format
    private(set) var crop: CGRect
    private(set) var target: CGRect
    private(set) var auto = true
    var autoZoom = true
    // Source pixels per point, so that zoom stages are real pixel widths.
    var sourceScale: CGFloat = 1
    static let hdWidth: CGFloat = 1920
    /// Crop widths for + and −, in source pixels, narrowest first: half HD, a step between,
    /// HD, a step between, and the widest crop. The app starts on the third. A source hardly
    /// wider than HD has one or no stage above it; a narrower one starts at its full width.
    static func stageWidths(widest:CGFloat) -> [CGFloat] {
        let hd = widest < hdWidth+48 ? widest : hdWidth
        let half = widest < 1280 ? widest/2 : hdWidth/2
        func between(_ a:CGFloat,_ b:CGFloat) -> CGFloat {
            // An equal step on both sides, rounded to a multiple of 240 where that fits.
            let middle = (a*b).squareRoot(), round = (middle/240).rounded()*240
            return round > a*1.05 && round < b/1.05 ? round : middle
        }
        let lower = [half,between(half,hd),hd]
        if hd == widest { return lower }
        return widest < hdWidth*1.2 ? lower+[widest] : lower+[between(hd,widest),widest]
    }
    /// The same for an upright frame, by its height: multiples of 120, starting at 1080 or the largest that fits.
    static let heightStep: CGFloat = 120, startHeight: CGFloat = 1080
    static func stageHeights(tallest:CGFloat) -> [CGFloat] {
        let k = heightStep
        guard tallest >= 4*k else { return [tallest/2,tallest*0.75,tallest] }
        let start = min(startHeight,(tallest/k+1e-9).rounded(.down)*k), low = max(k,(start/2/k).rounded(.up)*k)
        let lower = [low,((low+start)/2/k).rounded()*k,start]
        if tallest-start < 0.5 { return lower }
        guard tallest > start*1.2 else { return lower+[tallest] }
        return lower+[((start*tallest).squareRoot()/k).rounded()*k,tallest]
    }
    /// The same stages in source points.
    var stages: [CGFloat] {
        if format.upright {
            var s = Self.stageHeights(tallest:wide.height*sourceScale).map { $0/sourceScale*format.ratio }
            s[s.count-1] = wide.width
            return s
        }
        var s = Self.stageWidths(widest:wide.width*sourceScale).map { $0/sourceScale }
        s[s.count-1] = wide.width
        return s
    }
    mutating func startAtHD() { setCrop(centered(stages[2],on:wide),cue:"Start") }
    private var narrowest: CGFloat { min(wide.width/3,stages[0]) }
    var director: Director?
    var travel: CGSize {
        CGSize(width:(size.width-base.width)/3, height:(size.height-base.height)/3)
    }
    var zoomFactor: CGFloat { wide.width/crop.width }
    var enlarging: Bool { !oneToOne && crop.width+0.01 < parityWidth }
    private var parityWidth: CGFloat = 0
    private(set) var oneToOne = false
    mutating func usePixels(_ enabled: Bool) {
        oneToOne = enabled
        clearIntent()
    }
    mutating func align(sourcePixels: CGSize, destination: CGSize) {
        parityWidth = fit(destination,format.ratio).width*size.width/sourcePixels.width
        guard oneToOne else { return }
        pixelStep = CGSize(width:size.width/sourcePixels.width,height:size.height/sourcePixels.height)
        let (u,v) = format.ratioUnits
        let num = CGFloat(u), den = CGFloat(v)
        let available = CGSize(width:min(sourcePixels.width,destination.width),height:min(sourcePixels.height,destination.height))
        let n = floor(min(available.width/num,available.height/den))
        let approx = fit(available,format.ratio)
        let w = n >= 1 ? num*n : floor(approx.width)
        let h = n >= 1 ? den*n : floor(approx.height)
        guard w >= 1 && h >= 1 else { return }
        let raw = pixelCrop(crop,source:size,pixels:sourcePixels)
        let box = CGRect(x:min(sourcePixels.width-w,max(0,(raw.midX-w/2).rounded())),
                         y:min(sourcePixels.height-h,max(0,(raw.midY-h/2).rounded())),width:w,height:h)
        // Do not restart an in-flight pan unless the drawable size changed.
        let corrected = pixelCrop(box,source:sourcePixels,pixels:size)
        if abs(corrected.width-crop.width) > 0.00001 || target == crop {
            crop = corrected
            target = corrected
        }
    }
    private(set) var blank = false
    private(set) var decisions = 0
    private(set) var lastCue = "Wide"
    private var trace: [(TimeInterval,CGPoint)] = []
    private var previous: CGPoint?
    private var armed = false
    private var focused: CGPoint?
    private var coolUntil = 0.0
    private var oldCaret: Caret?
    private var lastEdit = -100.0
    private var typingUntil = -100.0
    private var typingFrame = false
    private var from: CGRect
    private var start = 0.0
    var wide: CGRect { fit(size, format.ratio) }

    init(_ size: CGSize, _ format: Format = .wide) {
        self.size = size
        self.format = format
        let full = fit(size, format.ratio)
        crop = full
        target = full
        from = full
    }

    private func frame(_ p: CGPoint, width: CGFloat, anchor: CGFloat = 0.5) -> CGRect {
        let w = min(wide.width, oneToOne ? width : max(min(wide.width/3,crop.width),width)), h = w/format.ratio
        return CGRect(x: min(size.width-w, max(0,p.x-w/2)),
                      y: min(max(0,size.height-h), max(0,p.y-anchor*h)), width:w, height:h)
    }
    private mutating func forgetPointer() {
        trace.removeAll(keepingCapacity:true)
        previous = nil
        armed = false
    }
    private mutating func clearIntent() {
        director?.discard()
        forgetPointer()
        oldCaret = nil
        lastEdit = -100
        typingUntil = -100
        typingFrame = false
        focused = nil
        coolUntil = 0
        follow = nil
        target = crop
    }
    mutating func setBlank(_ value: Bool) { blank = value; clearIntent() }
    mutating func setAuto(_ value: Bool) { auto = value; clearIntent() }
    mutating func reset() {
        oneToOne = false
        setAuto(false)
        crop = wide
        target = crop
        lastCue = "Wide"
    }
    mutating func setCrop(_ rect: CGRect, cue: String = "Resolution", at now: Double = 0) {
        clearIntent()
        oneToOne = false
        crop = rect; target = rect; from = rect; start = now; initialSlope = 0
        lastCue = cue
    }
    mutating func holdPositionForDrag() { target = crop; from = crop; initialSlope = 0 }

    // A hand drag moves the output at once. The crop trails the hand through a light average
    // of its velocity, so jerky mouse motion still gives a smooth picture. Critically damped, as if the frame moved
    // through a thick liquid: it follows a moment later and comes to rest softly.
    static let followSmoothing = 0.055
    static var followLag = 0.23
    /// Within this many points the trailing speeds up; within the second it lands exactly.
    static let briskWithin = 24.0, landWithin: CGFloat = 0.35
    private var follow: (goal:CGRect, velocity:SIMD3<Double>, last:Double, cue:String?)?
    var following: Bool { follow != nil }
    mutating func drag(to goal:CGRect, at now:Double) {
        if follow == nil {
            setAuto(false)
            oneToOne = false
            follow = (goal:goal,velocity:SIMD3<Double>(),last:now,cue:nil)
        }
        follow?.goal = goal; follow?.cue = nil
        target = goal
        lastCue = "Grip"
    }
    /// The hand let go: glide on to `goal` with the same motion, then settle exactly on it.
    mutating func release(to goal:CGRect, cue:String, at now:Double) {
        if follow == nil { drag(to:goal,at:now) }
        follow?.goal = goal; follow?.cue = cue
        target = goal
        decisions += 1
    }
    private mutating func trail(_ t:Double) {
        guard var f = follow else { return }
        let dt = max(0,min(0.05,t-f.last))
        f.last = t
        func state(_ r:CGRect) -> SIMD3<Double> { SIMD3(Double(r.midX),Double(r.midY),log(Double(r.width))) }
        let s = state(crop), g = state(f.goal)
        // Close to the goal the lag shortens, so the last pixels settle briskly instead of creeping.
        let gap = max(abs(g.x-s.x),abs(g.y-s.y),abs(g.z-s.z)*Double(crop.width))
        let lag = Self.followLag*min(1,max(0.6,gap/Self.briskWithin))
        let a = 1-exp(-dt/Self.followSmoothing)
        f.velocity += ((g-s)/lag-f.velocity)*a
        let n = s+f.velocity*dt
        let w = min(wide.width,max(min(smallestHand,f.goal.width),CGFloat(exp(n.z)))), h = w/format.ratio
        let next = CGRect(x:min(max(0,size.width-w),max(0,CGFloat(n.x)-w/2)),
                          y:min(max(0,size.height-h),max(0,CGFloat(n.y)-h/2)),width:w,height:h)
        let left = max(abs(next.minX-f.goal.minX),abs(next.minY-f.goal.minY),abs(next.width-f.goal.width))
        let still = abs(f.velocity.x)+abs(f.velocity.y)+abs(f.velocity.z)*Double(w) < 12
        if left < Self.landWithin && still {
            crop = f.goal; target = f.goal; from = f.goal; start = t; initialSlope = 0
            if let cue = f.cue { lastCue = cue; follow = nil; return }
            f.velocity = .zero
        } else { crop = next }
        follow = f
    }
    func translated(_ base:CGRect, delta:CGPoint) -> CGRect {
        CGRect(x:min(max(0,size.width-base.width),max(0,base.minX+delta.x)),
               y:min(max(0,size.height-base.height),max(0,base.minY+delta.y)),
               width:base.width,height:base.height)
    }
    mutating func finishMove(_ next:CGRect, at now:Double) {
        if auto {
            let dx = next.midX-crop.midX, dy = next.midY-crop.midY
            if abs(dx)+abs(dy)>2 {
                let step:Step = abs(dx)>abs(dy) ? (dx<0 ? .left:.right) : (dy<0 ? .up:.down)
                director?.correct(step,held:false,at:now)
            }
        }
        setAuto(false)
        setCrop(next,cue:"Move grip",at:now)
    }
    mutating func change(_ newFormat: Format) {
        let zoom = zoomFactor, high = crop.height, was = format.upright
        // Every new shape lands in the middle of the screen.
        let center = CGPoint(x:size.width/2,y:size.height/2)
        format = newFormat
        // Between wide and upright: the size it starts with. From one upright shape to the other the height stays.
        let want = format.upright != was ? stages[2] : was ? high*format.ratio : wide.width/zoom
        let w = min(wide.width,want), h = w/format.ratio
        let resized = CGRect(x:center.x-w/2,y:center.y-h/2,width:w,height:h)
        setCrop(translated(resized,delta:.zero),cue:"Shape")
    }
    // The same projected endpoint drives button state, shortcuts and actual movement.
    // Repeated presses accumulate against the pending manual endpoint, not a stale frame.
    private var base: CGRect { auto ? crop : target }
    // As slow as the frame follows a hand on its handles, so arrows, zoom and dragging feel alike.
    static var duration = 0.95
    static var zoomOutDuration = 1.25
    static func duration(_ step:Step) -> Double { step == .minus ? zoomOutDuration : duration }
    static var automaticZoomDuration = 1.8
    private var glideDuration = Self.duration
    private var initialSlope: CGFloat = 0
    private var pixelStep: CGSize = .zero

    private func endpoint(x: CGFloat, y: CGFloat, zoom: CGFloat) -> CGRect? {
        guard !blank, zoom > 0 else { return nil }
        let b = base
        let w = zoom == 1 ? b.width : min(wide.width,max(wide.width/3,b.width/zoom))
        // In 1:1 a small output can exceed the Fit cap. Never reverse a + into a zoom out.
        if zoom > 1 && w >= b.width-1e-9 || zoom < 1 && w <= b.width+1e-9 { return nil }
        let h = zoom == 1 ? b.height : w/format.ratio
        func origin(_ v: CGFloat, _ limit: CGFloat, _ unit: CGFloat) -> CGFloat {
            let q = oneToOne && zoom == 1 && unit > 0 ? (v/unit).rounded()*unit : v
            return q < 1e-9 ? 0 : q > limit-1e-9 ? max(0,limit) : q
        }
        let ox = origin(b.midX+x*b.width-w/2,size.width-w,pixelStep.width)
        let oy = origin(b.midY+y*b.height-h/2,size.height-h,pixelStep.height)
        if zoom == 1 && abs(ox-b.minX) < 1e-9 && abs(oy-b.minY) < 1e-9 { return nil }
        return CGRect(x:ox,y:oy,width:w,height:h)
    }
    private func manualEndpoint(_ step:Step, held:Bool) -> CGRect? {
        guard !blank else { return nil }
        if step.isZoom {
            // Stages are absolute widths, so revisiting one never accumulates drift.
            let b = base.width, all = stages
            let next = step == .plus
                ? (held ? [all[0]] : all).last { $0 < b-1e-7 }
                : (held ? [all[all.count-1]] : all).first { $0 > b+1e-7 }
            guard let w = next else { return nil }
            let h = w/format.ratio
            return CGRect(x:min(max(0,size.width-w),max(0,base.midX-w/2)),
                          y:min(max(0,size.height-h),max(0,base.midY-h/2)),width:w,height:h)
        }
        let delta = step.pan
        guard let tap = endpoint(x:delta.x*travel.width/base.width,y:delta.y*travel.height/base.height,zoom:1) else { return nil }
        guard held else { return tap }
        // From the actual displayed frame, even during an earlier glide.
        var cut = crop
        if delta.x != 0 { cut.origin.x = delta.x < 0 ? 0 : max(0,size.width-crop.width) }
        if delta.y != 0 { cut.origin.y = delta.y < 0 ? 0 : max(0,size.height-crop.height) }
        return cut
    }
    func canMove(_ step: Step) -> Bool { manualEndpoint(step,held:false) != nil }
    @discardableResult
    mutating func move(_ step: Step, at t: Double, held:Bool = false) -> Bool {
        advance(t)
        guard let next = manualEndpoint(step,held:held) else { return false }
        let time = Self.duration(step)
        let slope = min(CGFloat(Self.thickness),continuingSlope(toward:next,at:t)*CGFloat(time/glideDuration))
        if auto { director?.correct(step, held:held, at:t) }
        setAuto(false)
        if step.isZoom { oneToOne = false }
        // Held arrows glide to the edge the same way.
        glide(next,held && !step.isZoom ? "Edge" : "Manual",t,slope:slope,lasting:time)
        return true
    }
    @discardableResult
    mutating func move(x: CGFloat = 0, y: CGFloat = 0, zoom: CGFloat = 1, at t: Double = 0) -> Bool {
        advance(t)
        guard let next = endpoint(x:x,y:y,zoom:zoom) else { return false }
        let slope = continuingSlope(toward:next,at:t)
        if zoom != 1 { oneToOne = false }
        setAuto(false)
        glide(next,"Manual",t,slope:slope)
        return true
    }

    private func continuingSlope(toward next: CGRect,at t: Double) -> CGFloat {
        guard crop != target else { return 0 }
        let u = min(1,max(0,(t-start)/glideDuration))
        let speed = CGFloat(Self.viscous(u,from:Double(initialSlope)).speed)
        let oldScale = log(target.width/from.width), newScale = log(next.width/crop.width)
        var slope: CGFloat = 0
        if abs(oldScale)>1e-10 && abs(newScale)>1e-10 {
            slope = speed*oldScale/newScale
        } else if oldScale == 0 && newScale == 0 {
            let dx = next.midX-crop.midX, dy = next.midY-crop.midY
            let vx = target.midX-from.midX, vy = target.midY-from.midY
            if abs(dx*vy-dy*vx)<1e-6 && dx*dx+dy*dy>1e-12 {
                slope = speed*(vx*dx+vy*dy)/(dx*dx+dy*dy)
            }
        }
        // Reversals start at rest. Bound inherited velocity to keep the curve monotone.
        return max(0,min(CGFloat(Self.thickness),slope))
    }
    private mutating func glide(_ next: CGRect, _ cue: String, _ t: Double, slope: CGFloat = 0, lasting: Double = Self.duration) {
        if auto, let director, !director.committing {
            director.offer(next,cue:cue,at:t)
            return
        }
        guard next != target else { return }
        from = crop
        start = t
        glideDuration = auto && abs(next.width-crop.width)>1 ? Self.automaticZoomDuration : lasting
        target = next
        initialSlope = slope
        lastCue = cue
        decisions += 1
        coolUntil = t + 1.15
    }
    mutating func advance(_ t: Double) {
        if follow != nil { trail(t); return }
        guard !blank, crop != target else { return }
        let u = (t-start)/glideDuration
        if u >= 1-1e-10 { crop = target; return }
        guard u > 0 else { crop = from; return }
        let p = CGFloat(Self.viscous(u,from:Double(initialSlope)).place)
        // Log scale gives equal perceptual steps. Interpolate position with the same
        // width fraction so a fixed zoom pivot and an edge-aligned crop stay fixed.
        let dw = target.width-from.width
        let a = abs(dw)<1e-9 ? p : expm1(p*log1p(dw/from.width))*from.width/dw
        crop = CGRect(x:from.minX+(target.minX-from.minX)*a, y:from.minY+(target.minY-from.minY)*a,
                      width:from.width+dw*a, height:from.height+(target.height-from.height)*a)
    }

    mutating func pointer(_ point: CGPoint?, at t: Double) {
        director?.observe(point)
        if let director {
            guard auto, !blank, let p = point else { forgetPointer(); return }
            if let last = previous, distance(last,p)>1 { director.pointerMotion(t) }
            previous = p
            return
        }
        guard auto, !blank, t >= typingUntil, let p = point else { forgetPointer(); return }
        defer { previous = p }
        if let last = previous {
            let d = distance(last,p)
            if d > 1 { armed = true; director?.motion(t) }
            if let s = trace.last, t-s.0 > 0.14 || d > max(13,900*(t-s.0)) { trace.removeAll() }
        }
        trace.append((t,p))
        trace.removeAll { t - $0.0 > 1.6 }
        guard armed, t >= coolUntil, let first = trace.first, t-first.0 >= 0.60 else { return }
        // A stationary pause can pan. A longer dwell or compact reversal/loop can also zoom.
        var lo = p, hi = p, path: CGFloat = 0, last = p, elapsed = 0.0
        let limit = min(200, max(84, size.height*0.16))
        for (time,q) in trace.reversed() {
            if max(abs(q.x-p.x),abs(q.y-p.y)) > limit { break }
            lo.x = min(lo.x,q.x); lo.y = min(lo.y,q.y)
            hi.x = max(hi.x,q.x); hi.y = max(hi.y,q.y)
            path += distance(last,q); last = q; elapsed = t-time
            if elapsed >= 0.86 && path > 55 { break }
        }
        let dx = hi.x-lo.x, dy = hi.y-lo.y, extent = max(dx,dy)
        guard extent <= limit else { return }
        let loop = elapsed >= 0.60 && extent >= 9 && path > 2.35*extent && distance(last,p) < 0.80*extent
        let dwell = elapsed >= 1.33 && extent <= 9
        guard loop || dwell || (elapsed >= 0.72 && extent <= 6) else { return }
        let center = CGPoint(x:(lo.x+hi.x)/2,y:(lo.y+hi.y)/2)
        let inset = target.insetBy(dx:target.width*0.16,dy:target.height*0.19)
        let inside = inset.contains(center)
        let same = focused.map { distance($0,center) < max(45,target.width*0.14) } ?? false
        let zoom = autoZoom && !oneToOne && (loop || dwell) && !same
        if loop || dwell { armed = false }
        guard zoom || !inside else { return }
        // Context is absolute, not a multiplier on the previous zoom.
        let desired = max((dx+155)*2.2,(dy+90)*2.1*format.ratio)
        let minWidth = loop ? max(wide.width/2.65,parityWidth*0.72) : max(wide.width/2,parityWidth)
        let width = zoom ? min(wide.width/(loop ? 1.15 : 1),max(minWidth,min(desired,wide.width/1.40))) : target.width
        if zoom {
            focused = center
            if inside && abs(width-target.width) < target.width*0.10 { return }
        }
        typingFrame = false
        glide(frame(center,width:width),loop ? "Gesture" : "Dwell",t)
    }

    mutating func caret(_ value: Caret?, at t: Double) {
        guard auto, !blank, let c = value else { oldCaret = nil; lastEdit = -100; return }
        defer { oldCaret = c }
        guard let old = oldCaret, old.pid == c.pid else { lastEdit = -100; return }
        let delta = abs(c.index-old.index)
        guard delta > 0 else { return }
        let line = max(9, min(80, c.box.height))
        // Reject large selection/navigation jumps. Two nearby caret steps arm writing mode.
        guard delta <= 8, abs(c.box.midY-old.box.midY) < 4.5*line else { lastEdit = -100; return }
        defer { lastEdit = t }
        guard t-lastEdit < 0.95 else { return }
        typingUntil = t+1.05
        director?.writing(c.box, at:t)
        forgetPointer()
        focused = nil
        let p = CGPoint(x:c.box.midX,y:c.box.midY)
        let x = (p.x-target.minX)/target.width, y = (p.y-target.minY)/target.height
        if typingFrame && x > 0.12 && x < 0.88 && y > 0.57 && y < 0.90 { return }
        guard !typingFrame || t >= coolUntil else { return }
        let width = autoZoom && !oneToOne ? min(wide.width/1.15,max(wide.width/2.5,parityWidth,line*17*format.ratio)) : target.width
        glide(frame(p,width:width,anchor:0.775),"Typing",t)
        typingFrame = true
    }
}

extension Framing {
    mutating func decide(_ now:Double, scene:Director.Scene?, changed:Bool, pointedWindow:UInt32? = nil) {
        guard let d = director,auto,!blank,now >= d.next else { return }
        d.next = now+1; d.samples += 1
        if d.lastMotion < 0 { d.lastMotion = now }
        let switched = scene?.id != d.previous?.id
        if switched { d.newScene = now; d.lastMotion = now; d.activity = -100 }
        if changed && !switched { d.activity = now }
        defer { d.previous = scene; if let p = d.pending, now-p.2 > 4.3 { d.pending = nil } }
        if switched { d.resetConfirmation(); d.pending = nil }
        let quiet = now-max(d.lastMotion,d.activity)
        let scale = autoZoom && !oneToOne
        let writing = now-d.lastWrite < 1.1
        var cue = "Idle", next = crop
        if writing {
            cue = "Typing"
            let width = scale ? min(crop.width,wide.width/3) : crop.width
            let p = CGPoint(x:d.line.midX,y:d.line.midY)
            if abs(width-crop.width)<1, crop.insetBy(dx:crop.width*0.12,dy:0).contains(p),
               (0.60...0.88).contains((p.y-crop.minY)/crop.height) { next = crop }
            else { next = frame(p,width:width,anchor:0.775) }
        } else if let focus = d.stablePointer(window:pointedWindow,at:now) {
            cue = "Dwell"
            // A pointer pan leaves scale alone. Use the smallest move into the center band.
            guard crop == target else { return }
            next = pointerPan(focus)
        } else if let sc = scene, quiet >= 60, !switched, scale {
            cue = "Idle"
            // Use only the stable front window (not its popup union or the entire display).
            // If the chosen aspect physically cannot include it, leave the crop unchanged.
            let window = sc.box
            let width = max(window.width,window.height*format.ratio)
            guard width <= wide.width+0.001 else { d.resetConfirmation(); return }
            next = frame(CGPoint(x:window.midX,y:window.midY),width:width)
            guard next.insetBy(dx:-0.001,dy:-0.001).contains(window) else { return }
        } else { d.resetConfirmation(); return }
        if cue != "Idle" && cue != "Dwell" && !d.confirms(cue,cue == "Typing" ? d.line : next,scene:scene?.id,at:now) { return }
        let dx = next.midX-crop.midX, dy = next.midY-crop.midY
        guard abs(dx)>2 || abs(dy)>2 || abs(next.width-crop.width)>2 else { return }
        let action: Director.Move
        if next.width < crop.width-1 { action = next.width <= wide.width/3+1 ? .close : .inward }
        else if next.width > crop.width+1 { action = next.width >= wide.width-1 ? .fit : .out }
        else if abs(dx) > abs(dy) { action = dx<0 ? (next.minX<1 ? .farLeft:.left) : (next.maxX>size.width-1 ? .farRight:.right) }
        else { action = dy<0 ? (next.minY<1 ? .farUp:.up) : (next.maxY>size.height-1 ? .farDown:.down) }
        let magnitude = max(hypot(dx/crop.width,dy/crop.height),abs(log(next.width/crop.width)))
        guard d.choose(action,cue:cue,at:now,magnitude:Double(magnitude)) != .hold else { return }
        if cue != "Typing" { d.pending = nil; d.resetConfirmation() }
        d.committing = true
        defer { d.committing = false }
        glide(next,cue,now)
    }
}


extension Framing {
    func pointerPan(_ point:CGPoint) -> CGRect {
        func origin(_ old:CGFloat,_ p:CGFloat,_ w:CGFloat,_ span:CGFloat) -> CGFloat {
            let low = max(0,p-5*w/6), high = min(span-w,p-w/6)
            if low > high { return p < w/6 ? 0 : max(0,span-w) }
            return min(high,max(low,old))
        }
        return CGRect(x:origin(crop.minX,point.x,crop.width,size.width),
                      y:origin(crop.minY,point.y,crop.height,size.height),
                      width:crop.width,height:crop.height)
    }
    static let cornerSnap: CGFloat = 48
    /// The width of one step of the corner handle: 48 pixels, or 120 pixels of height in an upright frame.
    var snapStep: CGFloat { format.upright ? Self.heightStep*format.ratio : Self.cornerSnap }
    static let hdPull: CGFloat = 96
    // Keep the frame's centre until an edge of the screen stops it, then grow one-sided.
    private func centered(_ width:CGFloat,on base:CGRect) -> CGRect {
        let h = width/format.ratio
        return CGRect(x:min(max(0,size.width-width),max(0,base.midX-width/2)),
                      y:min(max(0,size.height-h),max(0,base.midY-h/2)),width:width,height:h)
    }
    /// A frame of this shape about as wide as one of another shape was.
    func largeOrHalf(_ r:CGRect) -> CGRect { centered(min(wide.width,max(smallestHand,min(r.width,r.height*format.ratio))),on:r) }
    func snappedCorner(_ draft:CGRect, base:CGRect, pixels:CGSize) -> CGRect {
        guard pixels.width>0, size.width>0 else { return draft }
        let step = snapStep, scale = pixels.width/size.width
        // A drag to the limit means Fit, which need not be a multiple of the step.
        if draft.width >= wide.width-1e-6 { return draft }
        // Near HD, land on it exactly. A source narrower than HD uses its full width.
        let widest = wide.width*scale, hd = Self.stageWidths(widest:widest)[2]
        if !format.upright, abs(draft.width*scale-hd) <= Self.hdPull { return centered(hd == widest ? wide.width : hd/scale,on:base) }
        let low = ceil(min(base.width,smallestHand)*scale/step-1e-9), high = floor(wide.width*scale/step+1e-9)
        guard low <= high else { return draft }
        let n = min(high,max(low,(draft.width*scale/step).rounded(.toNearestOrAwayFromZero)))
        return centered(n*step/scale,on:base)
    }

    // Lower-right corner drag. The corner follows the pointer while the frame is centred;
    // once the left side meets the screen edge, only the right side moves.
    func cornerCrop(from base:CGRect, delta:CGPoint) -> CGRect {
        let r = format.ratio
        let pull = (delta.x+delta.y/r)/(1+1/(r*r))
        var w = base.width+2*pull
        if w > 2*base.midX { w = base.maxX+pull }
        return centered(min(wide.width,max(min(base.width,smallestHand),w)),on:base)
    }
    /// The narrowest frame a hand resize reaches, already on a snap step, so release never jumps out.
    var smallestHand: CGFloat {
        let scale = max(sourceScale,1e-6), step = snapStep
        let snapped = (narrowest*scale/step-1e-9).rounded(.up)*step/scale
        return min(wide.width,max(narrowest,snapped))
    }
    /// A body pulled to its place through a thick liquid: it starts gently, or with the speed it still has, is fastest
    /// early and comes to rest slowly, never beyond its place. Time and way run from 0 to 1.
    static let thickness = 6.5
    static func viscous(_ u:Double,from speed:Double = 0) -> (place:Double,speed:Double) {
        let k = thickness, end = exp(-k), t = min(1,max(0,u)), e = exp(-k*t)
        // The speed counts for the way actually covered by the end, a little less than what is left at an infinite time.
        let v = min(k,max(0,speed)*(1-(1+k)*end)/(1-min(k,max(0,speed))*end)), whole = 1-(1+k-v)*end
        return ((1-(1+(k-v)*t)*e)/whole,(v+k*(k-v)*t)*e/whole)
    }
    static func ease(_ u:Double) -> Double { viscous(u).place }
    mutating func resizeCorner(from base:CGRect,delta:CGPoint,at now:Double) {
        let next = cornerCrop(from:base,delta:delta)
        oneToOne = false
        crop = next; target = next; from = next; start = now; initialSlope = 0
        lastCue = "Resize grip"
    }
    mutating func grip(_ mode:GripMotion, from base:CGRect, delta:CGPoint, at now:Double) {
        guard !blank else { return }
        let next: CGRect
        switch mode {
        case .horizontal, .vertical:
            let w = base.width, h = base.height
            let x = min(max(0,size.width-w),max(0,base.minX+(mode == .horizontal ? delta.x : 0)))
            let y = min(max(0,size.height-h),max(0,base.minY+(mode == .vertical ? delta.y : 0)))
            next = CGRect(x:x,y:y,width:w,height:h)
        case .zoom:
            let r = format.ratio, divisor = 1 + 1/(r*r)
            let widthDelta = 2*(delta.x+delta.y/r)/divisor
            oneToOne = false
            next = frame(CGPoint(x:base.midX,y:base.midY),width:base.width+widthDelta)
        }
        crop = next; target = next; from = next; start = now; initialSlope = 0
        lastCue = "Grip"
    }
}
