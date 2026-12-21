import AppKit
import CoreVideo

// Legal actions and 7 coarse signals. No content, app identifiers or coordinates
// are persisted. The action head learns only when corrected within four seconds.
final class Director {
    enum Move:Int, CaseIterable {
        case hold,left,up,down,right,farLeft,farUp,farDown,farRight,out,inward,fit,close
        init(_ step:Step,_ held:Bool) {
            switch step {
            case .up: self = held ? .farUp:.up
            case .down: self = held ? .farDown:.down
            case .left: self = held ? .farLeft:.left
            case .right: self = held ? .farRight:.right
            case .plus: self = held ? .close:.inward
            case .minus: self = held ? .fit:.out
            }
        }
    }
    let defaults:UserDefaults?
    static let key = "FramingModel.1"
    var weights = Array(repeating:Double(0),count:13*7)
    var pending:(CGRect,String,Double)?
    var committing = false
    var lastMotion = -1.0, writingStart = -1.0, lastWrite = -100.0, next = 0.0
    var line = CGRect.zero
    var lastAction: (Move,[Double],Double)?
    var samples = 0
    // Ephemeral aggression budget: decay recent moves on a rolling 20-second horizon.
    private var moves: [(Double,Double)] = []
    private var confirmation: (String,CGRect,UInt32?,Double,Int)?
    private var pointer: CGPoint?
    private var pointerMoved = -100.0
    func pointerMotion(_ now:Double) { pointerMoved = now; motion(now) }
    private var dwell: (id:UInt32, origin:CGPoint, start:Double, last:Double, count:Int)?
    func stablePointer(window:UInt32?,at now:Double) -> CGPoint? {
        guard let window, let p = pointer else { dwell = nil; return nil }
        if let d = dwell, d.id == window, (0.75...1.55).contains(now-d.last),
           hypot(d.origin.x-p.x,d.origin.y-p.y) <= 24 {
            dwell = (window,d.origin,d.start,now,d.count+1)
            return d.count+1 >= 3 && now-d.start >= 3 && pointerMoved >= d.start-1.5 ? p : nil
        }
        dwell = (window,p,now,now,1)
        return nil
    }
    static func pointerWindow(_ display:NSScreen,point:CGPoint) -> UInt32? {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return nil }
        let original = pixelCrop(CGRect(origin:point,size:.zero),source:display.frame.size,pixels:display.quartzFrame.size)
        let global = CGPoint(x:display.quartzFrame.minX+original.minX,y:display.quartzFrame.minY+original.minY)
        for r in rows {
            guard let pid = r[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let layer = r[kCGWindowLayer as String] as? Int, (0...12).contains(layer),
                  (r[kCGWindowAlpha as String] as? Double ?? 1) >= 0.85,
                  let b = r[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation:b as CFDictionary),
                  rect.contains(global), rect.width >= 100, rect.height >= 55
            else { continue }
            return r[kCGWindowNumber as String] as? UInt32
        }
        return nil
    }
    func observe(_ p:CGPoint?) { pointer = p }
    func resetConfirmation() { confirmation = nil }
    func confirms(_ cue:String,_ box:CGRect,scene:UInt32?,at now:Double) -> Bool {
        let old = confirmation
        let continuous = old.map { key,prior,id,t,_ in
            key == cue && id == scene && (0.75...1.55).contains(now-t) &&
            hypot(prior.midX-box.midX,prior.midY-box.midY) <= max(42,box.width*0.13)
        } ?? false
        let count = continuous ? min(3,(old?.4 ?? 0)+1) : 1
        confirmation = (cue,box,scene,now,count)
        return count >= 3
    }
    func persistentPointer(_ crop: CGRect) -> Bool {
        guard let pointer else { return false }
        // A solitary twitch is not a new framing target; wait for a stable nearby focus.
        return crop.insetBy(dx:-18,dy:-18).contains(pointer)
    }
    var previous: Scene?
    var activity:Double = -100
    var newScene:Double = -100
    var gray:[UInt8] = []
    init(_ store:UserDefaults? = nil) {
        defaults = store
        if let w = store?.array(forKey:Self.key) as? [Double], w.count == weights.count,
           w.allSatisfy({$0.isFinite && abs($0)<=2}) { weights = w }
    }
    func discard() {
        pending = nil; lastMotion = -1; lastWrite = -100; writingStart = -1
        previous = nil; gray = []; lastAction = nil; activity = -100; newScene = -100
        confirmation = nil; pointer = nil; dwell = nil; pointerMoved = -100
    }
    func resetModel() {
        weights = Array(repeating:0,count:weights.count); defaults?.removeObject(forKey:Self.key)
        lastAction = nil
    }
    func motion(_ t:Double) { lastMotion = t }
    func writing(_ box:CGRect,at t:Double) {
        if t-lastWrite > 1.15 { writingStart = t }
        line = box; lastWrite = t; lastMotion = t
    }
    func offer(_ crop:CGRect,cue:String,at t:Double) {
        if let prior = pending, prior.1 == "Typing" && cue != "Typing" && t-prior.2 < 1 { return }
        pending = (crop,cue,t)
    }
    func correct(_ step:Step,held:Bool,at t:Double) {
        guard let (predicted,x,when) = lastAction, (0...4).contains(t-when) else { return }
        let chosen = Move(step,held)
        guard predicted != chosen else { return }
        for (a,rate) in [(predicted,-0.13),(chosen,0.07)] {
            for j in 0..<7 {
                let i = a.rawValue*7+j
                weights[i] = min(2,max(-2,weights[i]+rate*x[j]))
            }
        }
        defaults?.set(weights,forKey:Self.key)
        lastAction = nil
    }
    func choose(_ candidate:Move, cue:String, at t:Double, magnitude:Double? = nil) -> Move {
        // Single linear layer, masked to legal proposals. Hold is always legal.
        // Learned penalties can veto a move but cannot invent a crop.
        let cues = ["Dwell","Gesture","Typing","Window","Dialog","Idle"]
        var x = [0.25]+cues.map { $0 == cue ? 1.0 : 0.0 }
        if let i = cues.firstIndex(of:cue) { x[i+1] = 1 }
        func score(_ m:Move) -> Double {
            var s = 0.0
            for j in 0..<7 { s += x[j]*weights[7*m.rawValue+j] }
            return s
        }
        let prior = cue == "Typing" ? 0.74 : 0.48
        var penalty = 0.0, bonus = 0.0
        if let magnitude, cue != "Idle" {
            guard magnitude >= 0.045 else { return .hold }
            moves.removeAll { t-$0.0 >= 20 || t < $0.0 }
            let spent = moves.reduce(0.0) { $0 + (1-(t-$1.0)/20)*$1.1 }
            penalty = min(0.9,spent*0.32)
            bonus = min(0.9,max(0,magnitude-0.12)*1.45)
        }
        // Always restore context on prolonged inactivity when the active window fits.
        guard candidate != .hold, cue == "Idle" || prior+score(candidate)+bonus > score(.hold)+penalty else { return .hold }
        if let magnitude { moves.append((t,min(1,max(0.42,magnitude)))) }
        lastAction = (candidate,x,t)
        return candidate
    }
    struct Scene {
        var id: UInt32
        var box: CGRect
        var popup: CGRect?
    }
    // Look at visible bounds only, not titles, document names or accessibility text.
    static func scene(_ display:NSScreen) -> Scene? {
        guard let id = NSWorkspace.shared.frontmostApplication?.processIdentifier, id != getpid(),
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return nil }
        var visible:[(UInt32,CGRect)] = []
        for r in rows where r[kCGWindowOwnerPID as String] as? pid_t == id {
            guard let layer = r[kCGWindowLayer as String] as? Int, (0...12).contains(layer),
                  let b = r[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation:b as CFDictionary),
                  let n = r[kCGWindowNumber as String] as? UInt32 else { continue }
            let clipped = rect.intersection(display.quartzFrame)
            guard !clipped.isNull,clipped.width >= 100,clipped.height >= 55 else { continue }
            visible.append((n,pixelCrop(clipped.offsetBy(dx:-display.quartzFrame.minX,dy:-display.quartzFrame.minY),source:display.quartzFrame.size,pixels:display.frame.size)))
            if visible.count == 2 { break }
        }
        guard let front = visible.first else { return nil }
        if visible.count == 2 {
            let owner = visible[1].1
            if owner.intersects(front.1), front.1.width*front.1.height < owner.width*owner.height*0.6 {
                return Scene(id:front.0,box:owner,popup:front.1)
            }
        }
        return Scene(id:front.0,box:front.1,popup:nil)
    }
    // Ephemeral 64x36 luma grid for broad local edits. Never written to disk.
    func changed(_ buffer:CVPixelBuffer?,size:CGSize,region:CGRect) -> Bool {
        guard let b = buffer, CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(b,.readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(b,.readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to:UInt8.self) else { return false }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var changes = 0, total = 0
        var grid:[UInt8] = []
        grid.reserveCapacity(2304)
        for j in 0..<36 {
            for i in 0..<64 {
                let x = (2*i+1)*w/128, y = (2*j+1)*h/72
                let offset = y*row+x*4
                let v = (Int(p[offset])+2*Int(p[offset+1])+Int(p[offset+2]))/4
                if !gray.isEmpty && region.contains(CGPoint(x:CGFloat(x)*size.width/CGFloat(w),y:CGFloat(y)*size.height/CGFloat(h))) {
                    total += 1
                    if abs(Int(gray[grid.count])-v)>35 { changes += 1 }
                }
                grid.append(UInt8(v))
            }
        }
        gray = grid
        return changes >= max(4,total/35)
    }
}
