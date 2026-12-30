import AppKit
import AVFoundation
import MetalKit

/// Video only. Metal supplies the same clean, blank-aware crop as the projector.
/// Pausing the recorder does not change sharing, projection, or privacy blank.
final class ClipWriter {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    /// The microphone's sound, when one is recorded.
    private var sound: AVAssetWriterInput?
    private var pixels: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime = 0.0, last = -1
    private var pauseStart: Double?
    private var pausedTotal = 0.0
    /// The pauses in host time: sound arrives over a second late, also around a pause.
    private var pauses = [(from:Double,to:Double)]()
    private var finalStem: String?, finalDay = ""
    /// Pauses and screen changes, noted for later editing.
    private(set) var scenes = SceneLog()
    private(set) var length = 0.0
    private var fps: Int32 = 30
    // A still slide produces identical frames. Send the encoder the same finished
    // buffer again rather than rendering it and waiting for the GPU.
    private struct Picture: Equatable {
        let revision:Int, crop:CGRect, size:CGSize, format:Format, blank:Bool
    }
    private var latest: (picture:Picture,buffer:CVPixelBuffer)?
    private(set) var rendered = 0, repeated = 0
    private(set) var finishing = false
    // Drawing a picture takes the graphics chip a few milliseconds, at UHD more. The app never waits for that: this queue
    // does, and hands the finished pictures to the encoder in their order. Waiting for them on the main thread is what
    // made the camera picture jump on this screen while a recording ran.
    private let writing = DispatchQueue(label:"lecture.movie",qos:.userInitiated)
    private let gate = NSLock()
    private var underway = 0, trouble: Error?
    static let most = 6
    /// Times in the movie are counted in sixtieths also at 30 pictures a second, so there can be twice as many while something moves.
    static let clock: Int32 = 60
    var recording: Bool { writer != nil && !finishing }
    var paused: Bool { recording && pauseStart != nil }
    /// Where the finished movie will be, and how its name starts.
    var destination: (folder:URL,stem:String)? {
        guard recording, let url = writer?.outputURL, let stem = finalStem else { return nil }
        return (url.deletingLastPathComponent(),stem)
    }

    func beginNamed(in movies: URL, _ format: Format, fps: Int, at now: Double, resolution: Resolution = .hd,
                    date: Date = Date(), ratio: CGFloat? = nil, audio: Bool = false) throws {
        guard writer == nil else { throw Failure("Movie writer unavailable.") }
        let df = DateFormatter()
        df.locale = Locale(identifier:"en_US_POSIX")
        df.calendar = Calendar(identifier:.gregorian)
        df.timeZone = .current
        _ = df
        let folder = movies.appendingPathComponent(Self.folderName,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let temp = folder.appendingPathComponent(".recording-"+UUID().uuidString+".mp4")
        try begin(temp,format,fps:fps,at:now,ratio:ratio,resolution:resolution,audio:audio)
        finalStem = Self.stem(for:date); finalDay = Self.weekday(date)
    }

    func begin(_ url:URL,_ format:Format, fps:Int,at now:Double,ratio:CGFloat? = nil,resolution:Resolution = .hd,fragments:Bool = true,audio:Bool = false) throws {
        guard writer == nil, fps == 30 || fps == 60, now.isFinite else { throw Failure("Movie writer unavailable.") }
        let aspect = ratio ?? format.ratio
        guard aspect.isFinite, aspect >= 0.125, aspect <= 8 else { throw Failure("Unsupported recording aspect.") }
        let dims: (width:Int,height:Int)
        if ratio == nil { dims = resolution.dimensions(format) }
        else if abs(aspect-16.0/9) < 0.000001 { dims = (1920,1080) }
        else if abs(aspect-11.0/5) < 0.000001 { dims = (1914,870) }
        else {
            let rect = fit(CGSize(width:1920,height:1080),aspect)
            dims = (max(2,Int((rect.width/2).rounded())*2),max(2,Int((rect.height/2).rounded())*2))
        }
        let (w,h) = dims
        let file = try AVAssetWriter(outputURL:url,fileType:.mp4)
        // Write the index as we go, so a crash or power cut costs seconds, not the lecture.
        if fragments { file.movieFragmentInterval = CMTime(value:5,timescale:1) }
        // HEVC at a generous rate, so small screen text stays crisp.
        let track = AVAssetWriterInput(mediaType:.video,outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.hevc, AVVideoWidthKey:w,AVVideoHeightKey:h,
            AVVideoCompressionPropertiesKey:[AVVideoExpectedSourceFrameRateKey:fps,
                                             AVVideoAverageBitRateKey:Self.bitRate(width:w,height:h,fps:fps),
                                             AVVideoMaxKeyFrameIntervalKey:fps*2,
                                             AVVideoQualityKey:0.9]])
        track.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:track,sourcePixelBufferAttributes:[
            kCVPixelBufferWidthKey as String:w,kCVPixelBufferHeightKey as String:h,
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String:true,kCVPixelBufferIOSurfacePropertiesKey as String:[:]])
        guard file.canAdd(track) else { throw Failure("HEVC encoder unavailable.") }
        file.add(track)
        var mic: AVAssetWriterInput?
        if audio {
            let a = AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:48_000,
                                                                         AVNumberOfChannelsKey:1,AVEncoderBitRateKey:128_000])
            a.expectsMediaDataInRealTime = true
            if file.canAdd(a) { file.add(a); mic = a }
        }
        guard file.startWriting() else { throw file.error ?? Failure("Could not open movie.") }
        file.startSession(atSourceTime:.zero)
        self.fps = Int32(fps); startTime = now; last = -1; underway = 0; trouble = nil
        pauseStart = nil; pausedTotal = 0; pauses = []; finalStem = nil; scenes = SceneLog(); length = 0
        latest = nil; rendered = 0; repeated = 0
        writer = file; input = track; pixels = adaptor; sound = mic
        waiting = []; written = 0; soundPeak = 0
    }
    static let folderName = "videos"
    /// About 0.09 bits per pixel per frame: twice what H.264 used, so text keeps its edges.
    static func bitRate(width:Int,height:Int,fps:Int) -> Int { Int(Double(width*height*fps)*0.09) }
    var hasSound: Bool { sound != nil }
    // The sound is one unbroken line of samples from the start of the movie. Buffers wait here until the writer takes
    // them, and every hole (no microphone yet, another one, a late buffer) is filled with silence, so nothing is lost
    // and picture and voice stay together.
    static let soundRate = 48_000
    private var waiting = [Int16](), written: Int64 = 0
    /// The loudest sample so far: 0 means the microphone gave nothing at all.
    private(set) var soundPeak = 0
    /// Seconds by which the sound is moved against the picture: later when positive.
    var soundShift = 0.0
    /// The next picture's time in sixtieths, or nil if none is due. `often`: 60 a second also in a movie of 30.
    private func due(_ now:Double,often:Bool) -> Int? {
        let step = often ? 1 : Int(Self.clock/fps), tick = Int(((now-startTime-pausedTotal)*Double(fps)*(often ? Double(Self.clock/fps) : 1)).rounded())*step
        return tick >= 0 && tick > last ? tick : nil
    }
    /// The time of the picture that `append` would write now, or nil if none is due.
    func pictureTime(_ now:Double,often:Bool = false) -> Double? {
        guard recording, !paused, now.isFinite else { return nil }
        return due(now,often:often).map { startTime+pausedTotal+Double($0)/Double(Self.clock) }
    }
    private func fillSound(to end:Int64) {
        let have = written+Int64(waiting.count)
        if end > have { waiting.append(contentsOf:[Int16](repeating:0,count:Int(min(end-have,Int64(Self.soundRate)*3600)))) }
    }
    /// Where a moment is in the movie; nil while it was paused.
    func movieTime(_ host:Double) -> Double? {
        var out = 0.0
        for p in pauses {
            if host < p.from { break }
            if host < p.to { return nil }
            out += p.to-p.from
        }
        if let from = pauseStart, host >= from { return nil }
        return host-startTime-out
    }
    func appendAudio(_ buffer:CMSampleBuffer) {
        guard let data = Self.samples(buffer) else { return }
        appendAudio(data,at:CMSampleBufferGetOutputPresentationTimeStamp(buffer).seconds)
    }
    /// Sound in host time (mono, 48 kHz, 16 bits), placed on the movie's timeline; dropped where the recording was paused.
    func appendAudio(_ samples:[Int16],at host:Double) {
        guard recording, sound != nil, !samples.isEmpty, host.isFinite, let at = movieTime(host) else { return }
        var data = samples
        let t = at+soundShift
        guard t > -1, t < 360_000 else { return }
        for v in data { soundPeak = max(soundPeak,abs(Int(v))) }
        scenes.hear(data,at:max(0,t))
        let start = Int64((t*Double(Self.soundRate)).rounded()), have = written+Int64(waiting.count)
        // What lies before the movie's beginning is left out exactly.
        if have == 0, start < 0 {
            data.removeFirst(Int(min(Int64(data.count),-start)))
            if data.isEmpty { return }
        }
        // Up to 40 ms of unevenness between two buffers is only the clock; more is a hole or an overlap.
        if start > have+1920 { fillSound(to:start) }
        else if have > 0, start < have-1920 { data.removeFirst(Int(min(Int64(data.count),have-start))) }
        waiting.append(contentsOf:data)
        pumpSound()
    }
    static func samples(_ buffer:CMSampleBuffer) -> [Int16]? {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return nil }
        var data = [Int16](repeating:0,count:CMBlockBufferGetDataLength(block)/2)
        guard !data.isEmpty, data.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:$0.count,destination:$0.baseAddress!) }) == noErr else { return nil }
        return data
    }
    /// Mono 16-bit samples as a buffer that starts at `time`.
    static func sound(_ data:ArraySlice<Int16>,at time:CMTime) -> CMSampleBuffer? {
        var kind = AudioStreamBasicDescription(mSampleRate:Double(soundRate),mFormatID:kAudioFormatLinearPCM,
            mFormatFlags:kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,mBytesPerPacket:2,mFramesPerPacket:1,
            mBytesPerFrame:2,mChannelsPerFrame:1,mBitsPerChannel:16,mReserved:0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, out: CMSampleBuffer?
        let bytes = data.count*2
        guard bytes > 0,
              CMAudioFormatDescriptionCreate(allocator:nil,asbd:&kind,layoutSize:0,layout:nil,magicCookieSize:0,magicCookie:nil,extensions:nil,formatDescriptionOut:&format) == noErr,
              CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:bytes,blockAllocator:nil,customBlockSource:nil,offsetToData:0,
                                                 dataLength:bytes,flags:kCMBlockBufferAssureMemoryNowFlag,blockBufferOut:&block) == noErr,
              let block, let format,
              data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block,offsetIntoDestination:0,dataLength:bytes) }) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:nil,dataBuffer:block,formatDescription:format,sampleCount:data.count,
                                                                  presentationTimeStamp:time,packetDescriptions:nil,sampleBufferOut:&out) == noErr else { return nil }
        return out
    }
    private func pumpSound(all:Bool = false) {
        guard let writer, writer.status == .writing, let sound else { return }
        var from = 0
        while waiting.count-from >= (all ? 1 : 1024), sound.isReadyForMoreMediaData {
            let n = min(4800,waiting.count-from)
            guard let b = Self.sound(waiting[from..<from+n],at:CMTime(value:written,timescale:CMTimeScale(Self.soundRate))), sound.append(b) else { break }
            from += n; written += Int64(n)
        }
        if from > 0 { waiting.removeFirst(from) }
    }

    func elapsed(at now:Double) -> TimeInterval {
        guard recording else { return 0 }
        return max(0,(pauseStart ?? now)-startTime-pausedTotal)
    }
    static func sizeLabel(bytes:Int64?) -> String {
        guard let bytes, bytes >= 0 else { return "Size —" }
        let tenths = bytes/100_000_000
        return "\(tenths/10).\(tenths%10) GB"
    }
    var sizeLabel: String {
        guard let url = writer?.outputURL else { return "Size —" }
        let size = (try? FileManager.default.attributesOfItem(atPath:url.path)[.size] as? NSNumber)?.int64Value
        return Self.sizeLabel(bytes:size)
    }

    func setPaused(_ value:Bool, at now:Double) {
        guard recording, now.isFinite else { return }
        if value {
            if pauseStart == nil { pauseStart = max(now,startTime) }
        } else if let from = pauseStart {
            pausedTotal += max(0,now-from); pauses.append((from,max(now,from)))
            pauseStart = nil
            scenes.resume(at:elapsed(at:now))
        }
    }
    func cameraMoved(_ place:String,at now:Double) {
        guard recording else { return }
        scenes.moved(to:place,at:elapsed(at:now))
    }
    func wrote(at now:Double) { if recording, !paused { scenes.wrote(at:elapsed(at:now)) } }
    func look(_ screen:CVPixelBuffer?,crop:CGRect,size:CGSize,at now:Double) {
        guard recording, !paused else { return }
        scenes.see(screen,crop:crop,size:size,at:elapsed(at:now))
    }

    @discardableResult func append(_ gpu:Renderer,_ f:Framing,_ now:Double,often:Bool = false) throws -> Bool {
        guard recording,!paused,now.isFinite,let writer,let input,let pixels else { return false }
        if writer.status == .failed { throw writer.error ?? Failure("Encoding failed.") }
        gate.lock(); let failed = trouble, busy = underway; gate.unlock()
        if let failed { throw failed }
        guard let tick = due(now,often:often),busy < Self.most,input.isReadyForMoreMediaData,let pool = pixels.pixelBufferPool else { return false }
        let picture = Picture(revision:gpu.revision,crop:f.crop,size:f.size,format:f.format,blank:f.blank)
        let buffer:CVPixelBuffer
        var drawn:(()->Bool)?
        if let latest, latest.picture == picture, f.blank || !gpu.animated {
            buffer = latest.buffer
            repeated += 1
        } else {
            var raw:CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&raw) == kCVReturnSuccess,
                  let fresh = raw,let work = gpu.startExport(f,fresh,now) else { throw Failure("Could not render movie frame.") }
            buffer = fresh; drawn = work
            latest = (picture,fresh)
            rendered += 1
        }
        gate.lock(); underway += 1; gate.unlock()
        let time = CMTime(value:Int64(tick),timescale:Self.clock)
        writing.async { [self] in
            var problem: Error?
            if let drawn, !drawn() { problem = Failure("Could not render movie frame.") }
            for _ in 0..<250 where !input.isReadyForMoreMediaData && writer.status == .writing { usleep(2000) }
            // An encoder that stays busy for half a second loses this picture, not the recording.
            if problem == nil, input.isReadyForMoreMediaData, !pixels.append(buffer,withPresentationTime:time) {
                problem = writer.error ?? Failure("Cannot append movie frame.")
            }
            gate.lock(); underway -= 1; if trouble == nil { trouble = problem }; gate.unlock()
        }
        last = tick
        // Without any sound the track goes on in silence, so far behind the picture that nothing can still arrive.
        if sound != nil {
            let t = Double(tick)/Double(Self.clock)
            fillSound(to:Int64((t-2.5)*Double(Self.soundRate)))
            pumpSound()
        }
        return true
    }

    private func clear() {
        writer = nil; input = nil; pixels = nil; sound = nil; finishing = false; waiting = []
        pauseStart = nil; pausedTotal = 0; pauses = []; finalStem = nil; latest = nil
    }

    /// A failed recording keeps whatever reached the disk. Never delete a lecture.
    static func salvage(_ url:URL,stem:String?,_ reason:Error?) -> Error {
        let why = reason?.localizedDescription ?? "Movie did not finish."
        let size = (try? FileManager.default.attributesOfItem(atPath:url.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard let stem, size > 0 else {
            try? FileManager.default.removeItem(at:url)
            return reason ?? Failure(why)
        }
        let folder = url.deletingLastPathComponent()
        for index in 1...1000 {
            let target = folder.appendingPathComponent(stem+"_recovered"+(index == 1 ? "":"_"+String(index))+".mp4")
            do {
                try FileManager.default.moveItem(at:url,to:target)
                return Failure("Recording stopped: "+why+" The part already saved is "+target.lastPathComponent)
            } catch let err as NSError where err.domain == NSCocoaErrorDomain && err.code == NSFileWriteFileExistsError {
                continue
            } catch { break }
        }
        return Failure("Recording stopped: "+why+" The part already saved is "+url.path)
    }

    /// M T W R F S U: R is Thursday, U Sunday.
    static func weekday(_ date:Date) -> String {
        var cal = Calendar(identifier:.gregorian); cal.timeZone = .current
        return ["U","M","T","W","R","F","S"][(cal.component(.weekday,from:date)+6)%7]
    }
    /// Month, day and the time to the minute: 12_22_14_05. The length and the weekday follow at the end.
    static func stem(for date:Date) -> String {
        let cal = Calendar(identifier:.gregorian)
        let df = DateFormatter()
        df.locale = Locale(identifier:"en_US_POSIX"); df.calendar = cal; df.timeZone = .current
        df.dateFormat = "MM_dd_HH_mm"
        return df.string(from:date)
    }
    /// Give a visible name to playable recordings left hidden by a crash. Nothing is deleted.
    static func recoverAbandoned(in movies:URL,before launch:Date) async -> [URL] {
        let fm = FileManager.default
        var found = [URL]()
        // The videos folder, and the MangoFrame and year folders older versions made.
        var places = [URL]()
        for name in [folderName,"MangoFrame"] {
            let root = movies.appendingPathComponent(name,isDirectory:true)
            places += [root]+((try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.isDirectoryKey])) ?? []).filter { $0.hasDirectoryPath }
        }
        for year in places {
            for file in (try? fm.contentsOfDirectory(at:year,includingPropertiesForKeys:[.creationDateKey])) ?? []
            where file.lastPathComponent.hasPrefix(".recording-") && file.pathExtension == "mp4" {
                // A clip started since launch belongs to this session.
                let made = (try? file.resourceValues(forKeys:[.creationDateKey]).creationDate) ?? launch
                guard made < launch else { continue }
                guard (try? await AVURLAsset(url:file).load(.isPlayable)) == true else { continue }
                let stem = Self.stem(for:made)+"_recovered"
                var target = year.appendingPathComponent(stem+".mp4")
                if fm.fileExists(atPath:target.path) { target = year.appendingPathComponent(stem+"_"+UUID().uuidString+".mp4") }
                if (try? fm.moveItem(at:file,to:target)) != nil { found.append(target) }
            }
        }
        return found
    }

    func finish(_ callback:@escaping (Result<URL,Error>)->Void) {
        guard recording,let file = writer else { return }
        finishing = true
        // The last few pictures are still on their way.
        writing.sync {}
        guard last >= 0 else {
            let err = file.error ?? Failure("No video frames were recorded.")
            if file.status == .writing { file.cancelWriting() }
            try? FileManager.default.removeItem(at:file.outputURL)
            clear()
            DispatchQueue.main.async { callback(.failure(err)) }
            return
        }
        let end = CMTime(value:Int64(last)+Int64(Self.clock/fps),timescale:Self.clock)
        let stem = finalStem, day = finalDay
        length = end.seconds
        if file.status == .failed || file.status == .cancelled {
            let err = Self.salvage(file.outputURL,stem:stem,file.error)
            clear()
            DispatchQueue.main.async { callback(.failure(err)) }
            return
        }
        if sound != nil {
            // The last of the voice, and silence up to the last picture.
            fillSound(to:Int64(end.seconds*Double(Self.soundRate)))
            for _ in 0..<200 { pumpSound(all:true); if waiting.isEmpty || file.status != .writing { break }; usleep(5000) }
        }
        input?.markAsFinished(); sound?.markAsFinished()
        if file.status == .writing { file.endSession(atSourceTime:end) }
        file.finishWriting {
            let result: Result<URL,Error>
            if file.status != .completed {
                result = .failure(Self.salvage(file.outputURL,stem:stem,file.error))
            } else if let stem {
                do { result = .success(try Self.finalizeName(file.outputURL,stem:stem,day:day,seconds:end.seconds)) }
                catch {
                    let recovered = file.outputURL.deletingLastPathComponent()
                        .appendingPathComponent(stem+"_recovered_"+UUID().uuidString+".mp4")
                    if (try? FileManager.default.moveItem(at:file.outputURL,to:recovered)) != nil {
                        result = .success(recovered)
                    } else {
                        result = .failure(Failure("Video saved, but renaming failed. Temporary file: "+file.outputURL.path))
                    }
                }
            } else { result = .success(file.outputURL) }
            DispatchQueue.main.async {
                self.clear()
                callback(result)
            }
        }
    }

    private static func finalizeName(_ source:URL,stem:String,day:String,seconds:Double) throws -> URL {
        let total = max(0,Int(seconds.rounded()))
        // The length in whole minutes (at least 1), then the weekday: 12_22_14_05_47T.mp4
        let duration = String(format:"%02d",max(1,(total+30)/60))
        let folder = source.deletingLastPathComponent()
        for index in 1...1000 {
            let seq = index == 1 ? "" : "_"+String(index)
            let target = folder.appendingPathComponent(stem+"_"+duration+seq+day+".mp4")
            do {
                try FileManager.default.moveItem(at:source,to:target)
                return target
            } catch let err as NSError where err.domain == NSCocoaErrorDomain && err.code == NSFileWriteFileExistsError {
                continue
            }
        }
        throw Failure("Could not choose a unique movie name.")
    }
}

extension App {
    func recoverClips() {
        // Another running copy may still be writing its own hidden file.
        let mine = getpid()
        guard let id = Bundle.main.bundleIdentifier,
              !NSRunningApplication.runningApplications(withBundleIdentifier:id).contains(where:{ $0.processIdentifier != mine }),
              FileManager.default.fileExists(atPath:videosBase.appendingPathComponent(ClipWriter.folderName).path) else { return }
        let movies = videosBase
        let launch = Date()
        Task { @MainActor in
            let files = await ClipWriter.recoverAbandoned(in:movies,before:launch)
            guard let last = files.last else { return }
            self.clipNote = "Recovered an unfinished recording: "+last.lastPathComponent
            self.dashboard.refresh()
        }
    }
    func startClip() {
        guard canRecord,!framing.blank,!checking,!verifying,!recorder.recording,!recorder.finishing else { return }
        do {
            let movies = recordFolder ?? videosBase
            let now = CACurrentMediaTime()
            if !synthetic, !mixer.running { mixer.begin(at:now) }
            // Every recording has a sound track; the microphone can come, go or change while it runs.
            try recorder.beginNamed(in:movies,framing.format,fps:fps,at:now,resolution:resolution,audio:recordFolder == nil)
            try recorder.append(gpu,framing,now)
            clipNote = "Recording to videos"
            error = nil
        } catch { self.error = error.localizedDescription; endClip() }
        updateStatus()
    }
    func toggleClipPause() {
        guard recorder.recording else { return }
        recorder.setPaused(!recorder.paused,at:CACurrentMediaTime())
        clipNote = recorder.paused ? "Recording paused · live output unchanged" : "Recording to videos"
        updateStatus()
    }
    func endClip() {
        guard recorder.recording else { return }
        // The last second of the sound is still on its way through the echo canceller.
        if mixer.running { mixer.finish(at:CACurrentMediaTime()); passSound() }
        // Muted during the recording: now it can really go off.
        if micMuted { setMic(false,force:true) }
        var scenes = recorder.scenes
        let silent = recorder.hasSound && recorder.soundPeak <= 1
        scenes.microphone = micName; scenes.loudest = Double(recorder.soundPeak)/32768
        recorder.finish { result in
            switch result {
            case .success(let url):
                self.clipNote = "videos / "+url.lastPathComponent
                self.lastRecording = url
                if silent { self.error = "This video has no sound: "+(self.micName.map { "“\($0)” gave only silence." } ?? self.micProblem) }
                do { try scenes.save(beside:url,length:self.recorder.length) } catch { NSLog("Scene file: %@",error.localizedDescription) }
                if !self.quitAfterSave { self.offerVideo(url,length:self.recorder.length) }
                if self.compressWanted, !self.isolated, !self.synthetic { self.compress(url) }
            case .failure(let err): self.error = err.localizedDescription
            }
            if self.framing.format.isNative, let newShape = Format.native(pixels:self.matchDisplay?.pixels), newShape != self.framing.format {
                self.framing.change(newShape)
                self.layoutPreview()
                self.dirty = true
            }
            self.updateStatus()
            if self.previewOnlySession, !self.showPreview, !self.quitAfterSave { self.stopSharing() }
            self.stopCaptureIfUnused()
            if self.quitAfterSave { NSApp.reply(toApplicationShouldTerminate:true) }
        }
        updateStatus()
    }
}
