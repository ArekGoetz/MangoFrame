import AVFoundation
import os

/// Plays what chalk on the chalkboard sounds like (ChalkVoice), on this Mac's own loudspeaker. The movie takes it only through
/// the microphone: MangoFrame's own sound is left out of what it records.
final class ChalkSound {
    var on = true { didSet { if !on { stop() } } }
    private struct Hand { var speed: Float = 0, knocks = 0, felt: Float = 0 }
    private let hand = OSAllocatedUnfairLock(initialState:Hand())
    private var engine: AVAudioEngine?, starting = false, touching = false, used = -1e9
    private let work = DispatchQueue(label:"lecture.chalk",qos:.userInitiated)
    private(set) var knocked = 0
    /// How loud it is, from 0 to 1.
    static var loud: Float = 0.45
    func sync() { engine?.mainMixerNode.outputVolume = Self.loud }
    /// Somebody has taken the chalk: the sound takes a moment to get ready.
    func ready(_ now:Double) {
        used = now
        guard on, !starting, engine?.isRunning != true else { return }
        starting = true
        let hand = self.hand
        work.async { [weak self] in
            let e = AVAudioEngine(), rate = max(22050,e.outputNode.outputFormat(forBus:0).sampleRate)
            guard let f = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1) else { return }
            var voice = ChalkVoice(rate:rate)
            let source = AVAudioSourceNode(format:f) { _,_,frames,list -> OSStatus in
                let h = hand.withLock { h -> Hand in let was = h; h.knocks = 0; return was }
                let buffers = UnsafeMutableAudioBufferListPointer(list)
                guard let first = buffers.first?.mData?.assumingMemoryBound(to:Float.self) else { return noErr }
                voice.fill(first,Int(frames),speed:h.speed,knocks:h.knocks,felt:h.felt)
                for b in buffers.dropFirst() { b.mData?.copyMemory(from:first,byteCount:Int(frames)*4) }
                return noErr
            }
            e.attach(source); e.connect(source,to:e.mainMixerNode,format:f)
            e.mainMixerNode.outputVolume = Self.loud
            let ok = (try? e.start()) != nil
            DispatchQueue.main.async {
                guard let self else { e.stop(); return }
                self.starting = false
                if ok, self.on { self.engine = e } else { e.stop() }
            }
        }
    }
    /// Every tick: whether the chalk is on the board, and how quick, in frame widths a second.
    func hear(_ now:Double,on board:Bool,_ widths:CGFloat) {
        let speed = board && on ? ChalkVoice.speed(widths) : 0, knock = board && !touching
        touching = board
        if knock { knocked += 1 }
        if board { used = now }
        hand.withLock { $0.speed = speed; if knock { $0.knocks += 1 } }
        if engine != nil, now-used > 30 { stop() }
    }
    /// The same for the eraser.
    func rub(_ now:Double,on:Bool,_ widths:CGFloat) {
        let felt = on && self.on ? min(1.5,Float(widths)/0.9) : 0
        if on { used = now }
        hand.withLock { $0.felt = felt }
    }
    func stop() {
        guard let e = engine else { return }
        engine = nil
        work.async { e.stop() }
    }
}
