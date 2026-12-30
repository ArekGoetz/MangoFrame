import AppKit
import AVFoundation

/// What is noticed while a video is recorded, for later editing: long pauses in the sound, abrupt changes of the
/// screen, and the moments that follow from both as natural places for a cut. Saved beside the video as
/// NAME.scenes.json. All times are seconds on the video's own timeline. No picture, sound or text is kept in it.
struct SceneLog {
    struct Span: Codable, Equatable { var start: Double, end: Double }
    struct Change: Codable, Equatable { var time: Double, strength: Double }
    struct Cut: Codable, Equatable { var time: Double, score: Double, why: String }
    /// The camera picture went to another place in the frame.
    struct Move: Codable, Equatable { var time: Double, to: String }
    struct File: Codable {
        var version = 3
        var video: String, length: Double, sound: Bool
        var audioPauses: [Span], transitions: [Change], recordingPauses: [Double], cuts: [Cut], removable: [Span]
        /// Missing in files written before 0.29.
        var cameraMoves: [Move]?
        /// The microphone, and its loudest moment from 0 to 1.
        var microphone: String?, loudest: Double?
        /// From 0.51: when nothing moved on the screen, and when something was written.
        var still: [Span]?, writing: [Span]?
    }
    static let slot = 0.1, look = 0.25, pauseLength = 1.2, removableLength = 2.5
    private var power = [Double](), samples = [Int]()
    private var deltas = [(time:Double,share:Double)]()
    private var grid = [Float](), gridCrop = CGRect.zero, looked = -1e9
    private(set) var resumed = [Double](), moves = [Move]()
    private var lastStep = -1e9
    var microphone: String?, loudest: Double?
    /// The steps of one drag, less than a second apart, count as one move to where it ends.
    mutating func moved(to place:String,at t:Double) {
        defer { lastStep = t }
        if let last = moves.last, t-lastStep < 1 { moves[moves.count-1] = Move(time:last.time,to:place) }
        else if moves.last?.to != place { moves.append(Move(time:t,to:place)) }
    }

    // MARK: sound
    /// The sound's energy in tenths of a second.
    mutating func hear(sum:Double,count:Int,at t:Double) {
        guard t >= 0, t < 360_000, count > 0 else { return }
        let k = Int(t/Self.slot+1e-6)
        while power.count <= k { power.append(0); samples.append(0) }
        power[k] += sum; samples[k] += count
    }
    mutating func hear(_ data:[Int16],at t:Double) {
        var sum = 0.0
        for v in data { let x = Double(v)/32768; sum += x*x }
        hear(sum:sum,count:data.count,at:t)
    }
    /// Stretches of at least 1.2 s clearly quieter than the speech around them; clicks up to 0.2 s do not end one.
    var pauses: [Span] {
        let level = zip(power,samples).map { p,n in n > 0 ? max(-90,10*log10(p/Double(n)+1e-12)) : nil as Double? }
        let known = level.compactMap { $0 }.sorted()
        guard known.count >= 10 else { return [] }
        let floor = known[known.count/10], loud = known[known.count*85/100]
        // The same loudness all the time: either silence throughout or no pause at all.
        let limit = loud-floor < 8 ? -50 : floor+max(6,0.35*(loud-floor))
        var out = [Span](), start: Int?, noisy = 0
        func close(_ end:Int) {
            if let s = start, Double(end-s)*Self.slot >= Self.pauseLength-1e-9 { out.append(Span(start:Double(s)*Self.slot,end:Double(end)*Self.slot)) }
            start = nil; noisy = 0
        }
        for (i,l) in level.enumerated() {
            guard let l else { close(i-noisy); continue }
            if l < limit { if start == nil { start = i }; noisy = 0 }
            else if start != nil { noisy += 1; if noisy > 2 { close(i-noisy+1) } }
        }
        close(level.count-noisy)
        return out
    }

    // MARK: picture
    /// Compares a coarse grid of the recorded part of the screen four times a second. A moving frame is not a change.
    mutating func see(_ buffer:CVPixelBuffer?,crop:CGRect,size:CGSize,at t:Double) {
        guard t-looked >= Self.look, let buffer, size.width > 0 else { return }
        looked = t
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let row = CVPixelBufferGetBytesPerRow(buffer), kx = CGFloat(w)/size.width, ky = CGFloat(h)/size.height
        var next = [Float](); next.reserveCapacity(48*27)
        for j in 0..<27 { for i in 0..<48 {
            let x = min(w-1,max(0,Int((crop.minX+crop.width*(CGFloat(i)+0.5)/48)*kx)))
            let y = min(h-1,max(0,Int((crop.minY+crop.height*(CGFloat(j)+0.5)/27)*ky)))
            let p = base.advanced(by:y*row+x*4).assumingMemoryBound(to:UInt8.self)
            next.append((0.11*Float(p[0])+0.59*Float(p[1])+0.30*Float(p[2]))/255)
        } }
        see(next,crop:crop,at:t)
    }
    mutating func see(_ next:[Float],crop:CGRect,at t:Double) {
        if grid.count == next.count, crop == gridCrop {
            let moved = zip(grid,next).reduce(0) { $0+(abs($1.0-$1.1) > 0.08 ? 1 : 0) }
            deltas.append((t,Double(moved)/Double(next.count)))
        }
        grid = next; gridCrop = crop
    }
    /// Jumps far above what the picture was doing in the seconds around them, so scrolling and video do not count.
    var transitions: [Change] {
        var out = [Change]()
        for (i,d) in deltas.enumerated() where d.share >= 0.08 {
            let around = deltas[max(0,i-12)...min(deltas.count-1,i+12)].map(\.share).sorted()
            guard d.share >= 5*around[around.count/2] else { continue }
            let strength = min(1,d.share/0.5)
            if let last = out.last, d.time-last.time < 1 { if strength > last.strength { out[out.count-1] = Change(time:d.time,strength:strength) } }
            else { out.append(Change(time:d.time,strength:strength)) }
        }
        return out
    }
    /// At least four seconds in which next to nothing moved.
    var still: [Span] {
        var out = [Span](), start: Double?, last = 0.0
        func close() { if let s = start, last-s >= 4 { out.append(Span(start:s,end:last)) }; start = nil }
        for d in deltas {
            if start != nil, d.time-last > 1 { close() }
            if d.share < 0.004 { if start == nil { start = max(0,d.time-Self.look) }; last = d.time } else { close() }
        }
        close()
        return out
    }
    /// Something is being written. Moments less than two seconds apart are one stretch.
    private(set) var writing = [Span]()
    mutating func wrote(at t:Double) {
        if let l = writing.last, t-l.end < 2 { writing[writing.count-1].end = max(l.end,t) } else { writing.append(Span(start:t,end:t)) }
    }
    mutating func resume(at t:Double) { resumed.append(t); grid = [] }

    // MARK: cuts
    static func cuts(_ pauses:[Span],_ changes:[Change],_ resumed:[Double]) -> [Cut] {
        var out = resumed.map { Cut(time:$0,score:0.9,why:"recording was paused here") }, used = Set<Int>()
        for c in changes {
            if let k = pauses.firstIndex(where:{ c.time >= $0.start-0.7 && c.time <= $0.end+0.7 }) {
                used.insert(k)
                out.append(Cut(time:c.time,score:min(1,0.7+0.3*c.strength),why:"screen change during a pause"))
            } else { out.append(Cut(time:c.time,score:0.1+0.5*c.strength,why:"screen change")) }
        }
        for (k,p) in pauses.enumerated() where !used.contains(k) {
            out.append(Cut(time:(p.start+p.end)/2,score:min(0.65,0.25+0.1*(p.end-p.start)),why:"pause in the sound"))
        }
        return out.sorted { $0.time < $1.time }
    }
    func file(video:String,length:Double) -> File {
        func r(_ x:Double) -> Double { (x*100).rounded()/100 }
        let p = pauses.map { Span(start:r($0.start),end:r(min($0.end,length))) }, c = transitions.map { Change(time:r($0.time),strength:r($0.strength)) }
        return File(video:video,length:r(length),sound:!power.isEmpty,audioPauses:p,transitions:c,recordingPauses:resumed.map(r),
                    cuts:Self.cuts(p,c,resumed).map { Cut(time:r($0.time),score:r($0.score),why:$0.why) },
                    removable:p.filter { $0.end-$0.start >= Self.removableLength }.map { Span(start:r($0.start+0.4),end:r($0.end-0.4)) },
                    cameraMoves:moves.map { Move(time:r($0.time),to:$0.to) },microphone:microphone,loudest:loudest,
                    still:still.map { Span(start:r($0.start),end:r($0.end)) },writing:writing.map { Span(start:r($0.start),end:r($0.end)) })
    }
    /// The places worth jumping to while watching: changes of the screen, the end of long pauses (just before the sound
    /// comes back), and where the recording was paused. Two within a second are one.
    struct Stop: Equatable { var time: Double, change: Bool }
    static func stops(_ f:File) -> [Stop] {
        let long = f.audioPauses.filter { $0.end-$0.start >= removableLength }
        var all = long.map { p in Stop(time:max(p.start,p.end-0.4),change:f.transitions.contains { $0.time >= p.start-0.7 && $0.time <= p.end+0.7 }) }
        all += f.transitions.filter { c in !long.contains { c.time >= $0.start-0.7 && c.time <= $0.end+0.7 } }.map { Stop(time:$0.time,change:true) }
        all += f.recordingPauses.map { Stop(time:$0,change:true) }
        return all.sorted { $0.time < $1.time }.reduce(into:[]) { out,s in
            if let last = out.last, s.time-last.time < 1 { out[out.count-1].change = last.change || s.change } else { out.append(s) }
        }
    }
    static func read(beside video:URL) -> File? {
        (try? Data(contentsOf:place(for:video))).flatMap { try? JSONDecoder().decode(File.self,from:$0) }
    }
    static func place(for video:URL) -> URL { Compressor.original(of:video).deletingPathExtension().appendingPathExtension("scenes.json") }
    func save(beside video:URL,length:Double) throws {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted,.sortedKeys]
        try e.encode(file(video:video.lastPathComponent,length:length)).write(to:Self.place(for:video),options:.atomic)
    }
}
