import Foundation

/// A complex Fourier transform for one power of two.
final class Fourier {
    let n: Int
    private var turns: [(Float,Float)], order: [Int]
    init(_ n:Int) {
        self.n = n
        turns = (0..<n/2).map { let a = -2*Double.pi*Double($0)/Double(n); return (Float(cos(a)),Float(sin(a))) }
        let bits = n.trailingZeroBitCount
        order = (0..<n).map { i in (0..<bits).reduce(0) { $0 | ((i >> $1) & 1) << (bits-1-$1) } }
    }
    func run(_ re:inout [Float],_ im:inout [Float],back:Bool = false) {
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
            order.withUnsafeBufferPointer { o in turns.withUnsafeBufferPointer { w in
                for i in 0..<n where o[i] > i { r.swapAt(i,o[i]); m.swapAt(i,o[i]) }
                let s: Float = back ? -1 : 1
                var half = 1
                while half < n {
                    let step = n/(2*half)
                    var i = 0
                    while i < n {
                        for k in 0..<half {
                            let (c,d) = w[k*step], a = i+k, b = a+half, e = d*s
                            let x = r[b]*c-m[b]*e, y = r[b]*e+m[b]*c
                            r[b] = r[a]-x; m[b] = m[a]-y; r[a] += x; m[a] += y
                        }
                        i += 2*half
                    }
                    half *= 2
                }
                if back { let k = 1/Float(n); for i in 0..<n { r[i] *= k; m[i] *= k } }
            } }
        } }
    }
}

/// Takes what the loudspeakers play out of what the microphone hears, and leaves the voice.
///
/// The way from the loudspeaker to the microphone is learned as a long filter, block by block in the frequency domain,
/// with a Kalman step for each frequency (Enzner and Vary): it learns fast while only the media sounds and hardly at all
/// while somebody speaks over it. What the filter cannot reach (a small loudspeaker is not linear) is then lowered
/// frequency by frequency, only as far as it is expected to be there.
final class EchoCanceller {
    static let block = 512
    private let m = EchoCanceller.block, n = 2*EchoCanceller.block, bins = EchoCanceller.block+1, parts: Int, rows: Int
    /// What was learned is used this many blocks later: a recording can wait, and so its first second is clean too.
    let ahead: Int
    private let fft = Fourier(2*EchoCanceller.block)
    /// The media's last spectra, the filter, and how unsure each of its numbers still is: `parts` rows of `bins`.
    private let xr: UnsafeMutablePointer<Float>, xi: UnsafeMutablePointer<Float>, hr: UnsafeMutablePointer<Float>, hi: UnsafeMutablePointer<Float>, p: UnsafeMutablePointer<Float>
    private var newest = 0, next = 0, worse = 0, slot = 0
    private var held: [[Float]]
    private var xOld: [Float], noise: [Float]
    // The second stage, with overlapping windows.
    private var eOld: [Float], yOld: [Float], tail: [Float], gain: [Float], se: [Float], sy: [Float], leak: [Float]
    private let window: [Float]
    /// How loud the echo is that is being taken out.
    private(set) var echo: Float = 0
    /// Long enough for a room and for the way through a projector's loudspeakers.
    init(seconds:Double = 0.37,ahead:Int = 100,rate:Double = 48_000) {
        self.ahead = ahead
        parts = max(4,Int((seconds*rate/Double(EchoCanceller.block)).rounded(.up)))
        rows = parts+ahead
        func room(_ k:Int) -> UnsafeMutablePointer<Float> { let a = UnsafeMutablePointer<Float>.allocate(capacity:k); a.initialize(repeating:0,count:k); return a }
        xr = room(rows*bins); xi = room(rows*bins); hr = room(parts*bins); hi = room(parts*bins); p = room(parts*bins)
        held = [[Float]](repeating:[Float](repeating:0,count:m),count:max(1,ahead))
        xOld = [Float](repeating:0,count:m); noise = [Float](repeating:0,count:bins)
        eOld = xOld; yOld = xOld; tail = xOld
        gain = [Float](repeating:1,count:bins); se = noise; sy = noise; leak = [Float](repeating:0.3,count:bins)
        window = (0..<n).map { i in Float(sin(Double.pi*(Double(i)+0.5)/Double(2*EchoCanceller.block))) }
        forget()
    }
    deinit { for a in [xr,xi,hr,hi,p] { a.deallocate() } }
    /// Begins to learn again.
    func forget() {
        for i in 0..<parts*bins { hr[i] = 0; hi[i] = 0; p[i] = 0.05 }
        worse = 0
    }
    /// One block of the microphone and the same block of what is played. The answer is `ahead`+1 blocks older than the question.
    func run(mic d:[Float],media x:[Float]) -> [Float] {
        newest = (newest+rows-1)%rows
        var re = xOld+x, im = [Float](repeating:0,count:n)
        xOld = x
        fft.run(&re,&im)
        for f in 0..<bins { xr[newest*bins+f] = re[f]; xi[newest*bins+f] = im[f] }
        let now = expected(0)
        var e = d, before: Float = 0, after: Float = 0
        for i in 0..<m { e[i] -= now[i]; before += d[i]*d[i]; after += e[i]*e[i] }
        // A filter that adds more than it takes away has gone wrong.
        worse = before > 0 && after > 2*before && after > 1e-3 ? worse+1 : max(0,worse-1)
        if worse > 6 { forget() }
        // Learning. A microphone that is off (exactly silent) teaches nothing.
        else if before > 0 { learn(e) }
        guard ahead > 0 else { return finish(e,now) }
        // The block that is due, with what has been learned since.
        var due = held[slot]
        held[slot] = d; slot = (slot+1)%ahead
        let y = expected(ahead)
        for i in 0..<m { due[i] -= y[i] }
        return finish(due,y)
    }
    /// The echo as the filter expects it, in the block this many blocks ago.
    private func expected(_ ago:Int) -> [Float] {
        var yr = [Float](repeating:0,count:n), yi = yr
        yr.withUnsafeMutableBufferPointer { r in yi.withUnsafeMutableBufferPointer { i in
            for k in 0..<parts {
                let s = (newest+ago+k)%rows*bins, h = k*bins
                for f in 0..<bins {
                    r[f] += xr[s+f]*hr[h+f]-xi[s+f]*hi[h+f]; i[f] += xr[s+f]*hi[h+f]+xi[s+f]*hr[h+f]
                }
            }
        } }
        whole(&yr,&yi)
        fft.run(&yr,&yi,back:true)
        return Array(yr[m...])
    }
    /// The upper half of a real signal's spectrum mirrors the lower one.
    private func whole(_ r:inout [Float],_ i:inout [Float]) { for f in 1..<m { r[n-f] = r[f]; i[n-f] = -i[f] } }
    private func learn(_ e:[Float]) {
        var er = [Float](repeating:0,count:m)+e, ei = [Float](repeating:0,count:n), total = [Float](repeating:0,count:bins)
        fft.run(&er,&ei)
        for f in 0..<bins { noise[f] = 0.6*noise[f]+(1-0.6)*(er[f]*er[f]+ei[f]*ei[f]) }
        let keep: Float = 0.999
        total.withUnsafeMutableBufferPointer { t in er.withUnsafeBufferPointer { er in ei.withUnsafeBufferPointer { ei in
            for k in 0..<parts {
                let s = (newest+k)%rows*bins, h = k*bins
                for f in 0..<bins { t[f] += p[h+f]*(xr[s+f]*xr[s+f]+xi[s+f]*xi[s+f]) }
            }
            for f in 0..<bins { t[f] = 1/(t[f]*0.5+noise[f]+1e-6) }
            for k in 0..<parts {
                let s = (newest+k)%rows*bins, h = k*bins
                for f in 0..<bins {
                    let mu = p[h+f]*t[f], a = xr[s+f], b = xi[s+f]
                    hr[h+f] += mu*(a*er[f]+b*ei[f]); hi[h+f] += mu*(a*ei[f]-b*er[f])
                    let h2 = hr[h+f]*hr[h+f]+hi[h+f]*hi[h+f]
                    p[h+f] = max(1e-9,keep*(1-0.5*mu*(a*a+b*b))*p[h+f]+(1-keep)*(h2+1e-4))
                }
            }
        } } }
        // Each part of the filter is a piece of time, half a transform long: a few parts are put right each time.
        for _ in 0..<10 {
            next = (next+1)%parts
            var r = [Float](repeating:0,count:n), i = r
            for f in 0..<bins { r[f] = hr[next*bins+f]; i[f] = hi[next*bins+f] }
            whole(&r,&i); fft.run(&r,&i,back:true)
            for t in 0..<n { if t >= m { r[t] = 0 }; i[t] = 0 }
            fft.run(&r,&i)
            for f in 0..<bins { hr[next*bins+f] = r[f]; hi[next*bins+f] = i[f] }
        }
    }
    /// What is left of the echo goes down where it is stronger than the voice, at most by 24 dB.
    private func finish(_ e:[Float],_ y:[Float]) -> [Float] {
        var er = eOld+e, ei = [Float](repeating:0,count:n), yr = yOld+y, yi = ei
        eOld = e; yOld = y
        for i in 0..<n { er[i] *= window[i]; yr[i] *= window[i] }
        fft.run(&er,&ei); fft.run(&yr,&yi)
        var sum: Float = 0
        for f in 0..<bins {
            let a = er[f]*er[f]+ei[f]*ei[f], b = yr[f]*yr[f]+yi[f]*yi[f]
            se[f] = 0.65*se[f]+0.35*a; sy[f] = 0.65*sy[f]+0.35*b; sum += b
            if sy[f] > 1e-5 {
                // The least that was left of the echo lately: a voice only ever adds to it.
                let ratio = se[f]/sy[f]
                leak[f] = ratio < leak[f] ? 0.7*leak[f]+0.3*ratio : min(1,leak[f]*1.004+1e-6)
            }
            let share = 1-4*leak[f]*max(sy[f],b)/(max(se[f],a)+1e-9), want = max(0.063,max(0,share).squareRoot())
            gain[f] += (want-gain[f])*(want < gain[f] ? 0.6 : 0.4)
        }
        echo = (sum/Float(n*n)).squareRoot()
        for f in 0..<bins {
            // Smooth across neighbouring frequencies, so single tones do not come and go.
            let g = (gain[max(0,f-1)]+2*gain[f]+gain[min(m,f+1)])/4
            er[f] *= g; ei[f] *= g
        }
        whole(&er,&ei); fft.run(&er,&ei,back:true)
        var out = [Float](repeating:0,count:m)
        for i in 0..<m { out[i] = tail[i]+er[i]*window[i]; tail[i] = er[i+m]*window[i+m] }
        return out
    }
}

/// The microphone and what the Mac plays, brought onto one line of time and mixed, a little later than they come in.
///
/// Everything is counted in samples since `begin`, 48,000 a second on the Mac's own clock. The media goes in directly,
/// not through the air; the microphone after its echo has been taken out. While somebody speaks the media steps back.
final class SoundMixer {
    static let rate = 48_000.0
    /// How long to wait for a late buffer, and how much earlier than the microphone the media is given to the canceller.
    static let patience = 0.30, lead = 2048
    /// The media's share beside the voice: in general, and while somebody speaks.
    static let full: Float = 0.58, ducked: Float = 0.36
    /// Samples in the order of time; `start` is the first one's place.
    struct Line {
        private(set) var data = [Float](), start: Int64 = 0, drift = 0.0, begun = false
        var end: Int64 { start+Int64(data.count) }
        /// Puts a buffer at its place. Its time is only roughly even: small differences are smoothed away by making one
        /// buffer a sample longer or shorter, and only real holes and overlaps move the line.
        mutating func add(_ s:[Float],at place:Double) {
            guard !s.isEmpty else { return }
            if !begun || data.isEmpty { begun = true; start = Int64(place.rounded()); data = []; drift = 0 }
            let off = place-Double(end)
            var s = s
            if off > 2400 { data += [Float](repeating:0,count:Int(min(off,480_000))); drift = 0 }
            else if off < -2400 { let cut = Int(min(Double(s.count),-off)); s.removeFirst(cut); drift = 0; if s.isEmpty { return } }
            else {
                drift += (off-drift)*0.05
                if abs(drift) > 24, s.count > 64 { let more = drift > 0; s = Self.stretch(s,s.count+(more ? 1 : -1)); drift += more ? -1 : 1 }
            }
            data += s
        }
        static func stretch(_ s:[Float],_ n:Int) -> [Float] {
            let k = Double(s.count-1)/Double(n-1)
            return (0..<n).map { i in let x = Double(i)*k, a = min(s.count-2,Int(x)), t = Float(x-Double(a)); return s[a]+(s[a+1]-s[a])*t }
        }
        /// The samples of this stretch of time, silence where there are none; nil if there is nothing at all.
        func piece(_ from:Int64,_ n:Int) -> [Float]? {
            guard begun, from < end, from+Int64(n) > start else { return nil }
            return (0..<n).map { let i = from+Int64($0)-start; return i >= 0 && i < Int64(data.count) ? data[Int(i)] : 0 }
        }
        mutating func forget(before t:Int64) {
            let k = min(Int64(data.count),t-start)
            if k > 24_000 { data.removeFirst(Int(k)); start += k }
        }
    }
    private let queue = DispatchQueue(label:"MangoFrame sound",qos:.userInitiated), lock = NSLock()
    private var ready = [(time:Double,data:[Int16])]()
    private var mic = Line(), media = Line(), base = 0.0, next: Int64 = 0, blocks = 0
    private let canceller: EchoCanceller
    /// The media in its own strength for each block, waiting for the microphone's block to come out of the canceller.
    private var direct = [[Float]](), some = [Bool]()
    private var share: Float = SoundMixer.full, open: Float = 1, talk: Float = 0, lately: Float = 0, level: Float = 0, theirLevel: Float = 0, usual: Float = 0.4
    private(set) var running = false   // set before anything is queued, read by the app
    init(ahead:Int = 100) { canceller = EchoCanceller(ahead:ahead) }
    func begin(at host:Double) {
        queue.sync {
            mic = Line(); media = Line(); base = host; next = 0; blocks = 0; direct = []; some = []; share = Self.full; open = 1; talk = 0; lately = 0; level = 0; theirLevel = 0; usual = 0.4
            _ = canceller.run(mic:[Float](repeating:0,count:EchoCanceller.block),media:[Float](repeating:0,count:EchoCanceller.block))
            running = true
        }
        lock.lock(); ready = []; lock.unlock()
    }
    func addMic(_ s:[Float],at host:Double) { queue.async { [self] in if running { mic.add(s,at:(host-base)*Self.rate) } } }
    func addMedia(_ s:[Float],at host:Double) { queue.async { [self] in if running { media.add(s,at:(host-base)*Self.rate) } } }
    func stop() { queue.async { [self] in running = false; mic = Line(); media = Line() } }
    /// Mixes what is due by now.
    func advance(to host:Double) { queue.async { [self] in if running { work(until:Int64((host-base-Self.patience)*Self.rate)) } } }
    /// The recording ends: everything that has come in, at once.
    func finish(at host:Double) {
        queue.sync {
            guard running else { return }
            work(until:Int64((host-base)*Self.rate))
            // The canceller still holds the last blocks.
            for _ in 0...canceller.ahead { step(nil,nil) }
            running = false
        }
    }
    /// Mixed blocks in their order, each with the time of its first sample.
    func take() -> [(time:Double,data:[Int16])] { lock.lock(); defer { lock.unlock() }; let r = ready; ready = []; return r }
    private func work(until t:Int64) {
        let m = Int64(EchoCanceller.block)
        while next+m <= t {
            step(mic.piece(next,Int(m)),media.piece(next,Int(m)),later:media.piece(next+Int64(Self.lead),Int(m)))
        }
        mic.forget(before:next-4800); media.forget(before:next-4800)
    }
    private func step(_ voice:[Float]?,_ sound:[Float]?,later:[Float]? = nil) {
        let m = EchoCanceller.block, none = [Float](repeating:0,count:m)
        let clean = canceller.run(mic:voice ?? none,media:later ?? none)
        direct.append(sound ?? none); some.append(voice != nil || sound != nil)
        let place = next-Int64((canceller.ahead+1)*m)
        next += Int64(m)
        guard direct.count > canceller.ahead+1 else { return }
        let d = direct.removeFirst(), any = some.removeFirst()
        guard any else { return }
        func strength(_ v:[Float]) -> Float { (v.reduce(0) { $0+$1*$1 }/Float(m)).squareRoot() }
        let theirs = canceller.echo, now = strength(clean)
        // Over a tenth of a second, so the beginning of a note is not taken for a word.
        level += (now*now-level)*0.1; theirLevel += (theirs*theirs-theirLevel)*0.1
        let mine = level.squareRoot()
        lately = max(theirLevel.squareRoot(),lately*0.97)
        // How much of the echo is usually left; it falls fast and grows slowly, so a voice does not count as echo.
        if theirs > 0.002 { let r = min(1,mine/lately); usual = r < usual ? usual+0.05*(r-usual) : min(0.4,usual*1.0012) }
        // Somebody speaks: clearly above what may be left of the echo.
        let speaks = mine > 0.008 && mine > max(0.45,3*usual)*lately
        talk = speaks ? min(1,talk+0.1) : max(0,talk-0.02)
        let wantShare = talk > 0.3 ? Self.ducked : Self.full, wantOpen: Float = theirs > 0.002 && talk <= 0 ? 0.4 : 1
        let fromShare = share, fromOpen = open
        share += (wantShare-share)*(wantShare < share ? 0.12 : 0.02); open += (wantOpen-open)*(wantOpen > open ? 0.5 : 0.05)
        let out: [Int16] = (0..<m).map { i in
            let t = Float(i)/Float(m), v = clean[i]*(fromOpen+(open-fromOpen)*t)+d[i]*(fromShare+(share-fromShare)*t)
            // Loud moments of both together are rounded off, not cut.
            let a = abs(v), soft = a < 0.8 ? a : 0.8+0.19*tanh((a-0.8)/0.19)
            return Int16((v < 0 ? -soft : soft)*32767)
        }
        lock.lock(); ready.append((base+Double(place)/Self.rate,out)); lock.unlock()
    }
}
