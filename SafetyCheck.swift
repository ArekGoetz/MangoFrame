import AppKit
import AVFoundation

// Synthetic only: no desktop capture. Covers unchanged-frame reuse, crash recovery and staying awake.
extension App {
    @MainActor func checkRecordingSafety(_ expect:(Bool,String)->Void) async throws {
        guard isolated, stream == nil else { throw Failure("Unsafe test context") }
        func ms(_ n:Int,_ body:()->Void) -> Double {
            let start = CACurrentMediaTime()
            for _ in 0..<n { body() }
            return (CACurrentMediaTime()-start)*1000/Double(n)
        }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? fm.removeItem(at:folder) }
        // A still slide: the same picture until the crop, source or blank state changes.
        let slide = Frame(buffer:pattern(CGSize(width:1920,height:1080)).buffer,time:0,pattern:false)
        gpu.accept(slide)
        var f = Framing(CGSize(width:1920,height:1080))
        let writer = ClipWriter()
        try writer.beginNamed(in:folder,.wide,fps:30,at:0)
        func add(_ i:Int) async throws {
            for _ in 0..<300 {
                if try writer.append(gpu,f,Double(i)/30) { return }
                try await Task.sleep(nanoseconds:5_000_000)
            }
            throw Failure("Frame \(i) not accepted")
        }
        for i in 0..<360 { try await add(i) }
        expect(writer.rendered == 1 && writer.repeated == 359,"still slide renders once for 360 movie frames")

        // Copy the half-written movie, as a crash would leave it, then recover it.
        try await Task.sleep(nanoseconds:1_000_000_000)
        let year = folder.appendingPathComponent(ClipWriter.folderName,isDirectory:true)
        let partial = try fm.contentsOfDirectory(at:year,includingPropertiesForKeys:nil).first { $0.lastPathComponent.hasPrefix(".recording-") }
        let crash = folder.appendingPathComponent("crash/MangoFrame/2026",isDirectory:true)
        try fm.createDirectory(at:crash,withIntermediateDirectories:true)
        if let partial { try fm.copyItem(at:partial,to:crash.appendingPathComponent(".recording-test.mp4")) }
        try Data("junk".utf8).write(to:crash.appendingPathComponent(".recording-junk.mp4"))
        let movies = folder.appendingPathComponent("crash")
        let early = await ClipWriter.recoverAbandoned(in:movies,before:.distantPast)
        expect(early.isEmpty,"recovery leaves files from this session alone")
        let saved = await ClipWriter.recoverAbandoned(in:movies,before:.distantFuture)
        var seconds = 0.0
        if let url = saved.first { seconds = (try? await AVURLAsset(url:url).load(.duration).seconds) ?? 0 }
        expect(saved.count == 1 && seconds >= 5 && seconds <= 12.1,"interrupted 12 s recording recovers with \(String(format:"%.1f",seconds)) s")
        expect(fm.fileExists(atPath:crash.appendingPathComponent(".recording-junk.mp4").path),"unplayable leftovers are not deleted")

        f.setCrop(CGRect(x:0,y:0,width:960,height:540)); try await add(360)
        f.setBlank(true); try await add(361); try await add(362)
        f.setBlank(false); try await add(363)
        gpu.accept(slide); try await add(364)
        expect(writer.rendered == 5 && writer.repeated == 360,"crop, blank, unblank and new source frames each render again")
        let done:Result<URL,Error> = await withCheckedContinuation { c in writer.finish { c.resume(returning:$0) } }
        let url = try done.get()
        let asset = AVURLAsset(url:url)
        let track = try await asset.loadTracks(withMediaType:.video)[0]
        let reader = try AVAssetReader(asset:asset)
        let out = AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(out)
        guard reader.startReading() else { throw Failure("Cannot decode") }
        var dark = [Int](), n = 0
        while let sample = out.copyNextSampleBuffer(), let b = sample.imageBuffer {
            CVPixelBufferLockBaseAddress(b,.readOnly)
            let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to:UInt8.self)
            if p[CVPixelBufferGetBytesPerRow(b)*18+4*26] < 20 { dark.append(n) }
            CVPixelBufferUnlockBaseAddress(b,.readOnly)
            n += 1
        }
        expect(n == 365 && dark == [361,362],"all 365 frames decode and only the blanked ones are black")

        try await checkSound(folder,expect)
        checkPen(expect)

        // Control: the same interruption without periodic indexing leaves nothing playable.
        let plain = folder.appendingPathComponent("plain.mp4"), cut = folder.appendingPathComponent("cut.mp4")
        let control = ClipWriter()
        try control.begin(plain,.wide,fps:30,at:0,fragments:false)
        for i in 0..<360 {
            for _ in 0..<300 {
                if try control.append(gpu,f,Double(i)/30) { break }
                try await Task.sleep(nanoseconds:5_000_000)
            }
        }
        try await Task.sleep(nanoseconds:1_000_000_000)
        try fm.copyItem(at:plain,to:cut)
        let cutPlays = (try? await AVURLAsset(url:cut).load(.isPlayable)) ?? false
        expect(!cutPlays,"control: without periodic indexing the interrupted movie is unplayable")
        let _: Result<URL,Error> = await withCheckedContinuation { c in control.finish { c.resume(returning:$0) } }

        // A failed movie is kept, and never overwrites an earlier one.
        for text in ["one","two"] {
            let temp = folder.appendingPathComponent(".recording-x.mp4")
            try Data(text.utf8).write(to:temp)
            _ = ClipWriter.salvage(temp,stem:"clip",nil)
        }
        let kept = ["clip_recovered.mp4","clip_recovered_2.mp4"].map { try? String(contentsOf:folder.appendingPathComponent($0),encoding:.utf8) }
        expect(kept == ["one","two"],"failed recordings are kept without overwriting")

        func holdsDisplay() throws -> Bool {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath:"/usr/bin/pmset"); p.arguments = ["-g","assertions"]; p.standardOutput = pipe
            try p.run()
            let text = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            p.waitUntilExit()
            return text.split(separator:"\n").contains { $0.contains("pid \(getpid())(") && $0.contains("PreventUserIdleDisplaySleep") }
        }
        let before = try holdsDisplay()
        stream = Capture()
        let during = try holdsDisplay()
        stream = nil
        let after = try holdsDisplay()
        expect(!before && during && !after,"display stays awake only while a capture exists")

        let s = NSScreen.screens[0]
        for r in [Resolution.hd,.uhd] {
            let d = r.dimensions(.wide)
            var b:CVPixelBuffer?
            CVPixelBufferCreate(nil,d.width,d.height,kCVPixelFormatType_32BGRA,[kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&b)
            let target = b!
            print(String(format:"INFO  %@ render and GPU wait avoided per still frame: %.3f ms",r.label,ms(100) { _ = gpu.exportFrame(f,target,0) }))
        }
        // What capturing every pixel of a Retina screen costs the renderer.
        for (name,size) in [("capture at \(Int(s.pixels.width))",s.pixels),("full capture at \(Int(s.retinaPixels.width))",s.retinaPixels)] {
            var b:CVPixelBuffer?
            CVPixelBufferCreate(nil,1920,1080,kCVPixelFormatType_32BGRA,[kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&b)
            gpu.accept(Frame(buffer:pattern(size).buffer,time:0,pattern:false))
            let wide = Framing(size)
            print(String(format:"INFO  %@: %.3f ms per HD picture",name,ms(100) { _ = gpu.exportFrame(wide,b!,0) }))
        }
        print(String(format:"INFO  active display mode: %.4f ms · window list: %.3f ms",ms(1000) { _ = s.pixels },ms(50) { _ = Director.windowRows() }))
        setPattern()
    }
}

extension App {
    /// A made-up voice goes through the same writer as the microphone's: every moment must be there, at its own time.
    @MainActor func checkSound(_ folder:URL,_ expect:(Bool,String)->Void) async throws {
        let rate = ClipWriter.soundRate, start = 1000.0, length = 8.0
        let writer = ClipWriter(), url = folder.appendingPathComponent("voice.mp4")
        try writer.begin(url,.portrait,fps:30,at:start,audio:true)
        // No microphone for a second; a voice; it drops out from 3 to 4 (another microphone); a voice; off from 6 on.
        func speaks(_ t:Double) -> Bool { t >= 1 && t < 3 || t >= 4 && t < 6 }
        let piece = 480, still = Framing(CGSize(width:1920,height:1080),.portrait)
        for i in 0..<Int(length*30) {
            let now = start+Double(i)/30
            let from = Int(Double(i)/30*100), to = Int(Double(i+1)/30*100)
            for n in from..<to where speaks(Double(n)/100+0.001) {
                let data = (0..<piece).map { Int16(9000*sin(Double(n*piece+$0)*2*Double.pi*440/Double(rate))) }
                if let b = ClipWriter.sound(data[...],at:CMTime(seconds:start+Double(n)/100,preferredTimescale:CMTimeScale(rate))) { writer.appendAudio(b) }
            }
            for _ in 0..<300 {
                if try writer.append(gpu,still,now) { break }
                try await Task.sleep(nanoseconds:5_000_000)
            }
        }
        expect(writer.hasSound && writer.soundPeak > 8900,"the voice reached the writer: peak \(writer.soundPeak)")
        let done:Result<URL,Error> = await withCheckedContinuation { c in writer.finish { c.resume(returning:$0) } }
        let asset = AVURLAsset(url:try done.get())
        let video = try await asset.loadTracks(withMediaType:.video), sound = try await asset.loadTracks(withMediaType:.audio)
        guard let track = sound.first, let picture = video.first else { expect(false,"a video track and a sound track"); return }
        let long = try await track.load(.timeRange).duration.seconds, size = try await picture.load(.naturalSize)
        expect(size == CGSize(width:864,height:1920),"portrait video, 864 × 1920")
        expect(abs(long-length) < 0.15,"the sound is as long as the video: "+String(format:"%.2f of %.2f s",long,length))
        let reader = try AVAssetReader(asset:asset)
        let out = AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:1,
            AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        reader.add(out)
        guard reader.startReading() else { expect(false,"the sound decodes"); return }
        var heard = [Int16]()
        while let b = out.copyNextSampleBuffer() { heard += ClipWriter.samples(b) ?? [] }
        func loud(_ a:Double,_ b:Double) -> Double {
            let part = heard[min(heard.count,Int(a*Double(rate)))..<min(heard.count,Int(b*Double(rate)))]
            var sum = 0.0
            for v in part { sum += Double(v)*Double(v) }
            return part.isEmpty ? -1 : (sum/Double(part.count)).squareRoot()
        }
        let voice = [loud(1.1,2.9),loud(4.1,5.9)], quiet = [loud(0.1,0.9),loud(3.1,3.9),loud(6.1,7.8)]
        expect(voice.allSatisfy { $0 > 5000 } && quiet.allSatisfy { $0 >= 0 && $0 < 60 },"every part of the voice is at its own time, with silence between: \(voice.map { Int($0) }) \(quiet.map { Int($0) })")
        // The mixer: a voice, the Mac's sound directly, and the same sound again from the loudspeaker in the microphone.
        do {
            func tone(_ i:Int) -> Float {
                let t = Double(i)/48_000, beat = t.truncatingRemainder(dividingBy:0.25), key = (Int(t*4)*7)%19
                let f: Double = 220*pow(2,Double(key)/12)
                var sum = 0.0
                for h in 1...12 { let q: Double = 2*Double.pi*f*Double(h)*t; sum += sin(q)/Double(h) }
                return Float(0.25*exp(-6*beat)*sum)
            }
            func speech(_ i:Int) -> Float {
                let t = Double(i)/48_000
                guard t > 6 else { return 0 }
                var sum = 0.0
                for h in 1...9 { let q: Double = 2*Double.pi*137*Double(h)*t+Double(h); sum += sin(q)/Double(h) }
                let swell: Double = max(0,sin(2*Double.pi*3*t))
                return Float(0.12*swell*sum)
            }
            let total = 10*48_000, music = (0..<total).map(tone), voice = (0..<total).map(speech)
            var room = [Float](repeating:0,count:total)
            for (delay,gain) in [(1500,Float(0.5)),(2310,0.2),(4100,-0.15),(6203,0.1)] { for i in delay..<total { room[i] += music[i-delay]*gain } }
            let mix = SoundMixer(), from = 7000.0
            mix.begin(at:from)
            var got = [Float](repeating:0,count:total+48_000), last = from, whole = true
            func collect() {
                for b in mix.take() {
                    if abs(b.time-last) > 1e-6 { whole = false }
                    last = b.time+Double(b.data.count)/48_000
                    let p = Int(((b.time-from)*48_000).rounded())
                    for (k,v) in b.data.enumerated() where p+k < got.count { got[p+k] = Float(v)/32767 }
                }
            }
            let begun = CACurrentMediaTime()
            for i in stride(from:0,to:total,by:480) {
                mix.addMedia(Array(music[i..<i+480]),at:from+Double(i)/48_000)
                mix.addMic((i..<i+480).map { room[$0]+voice[$0] },at:from+Double(i)/48_000)
                if i % 4800 == 0 { mix.advance(to:from+Double(i)/48_000); collect() }
            }
            mix.finish(at:from+10); collect()
            let cost = (CACurrentMediaTime()-begun)/10
            func level(_ a:Double,_ b:Double,_ v:(Int)->Float) -> Double {
                var sum = 0.0, n = 0.0
                for i in Int(a*48_000)..<Int(b*48_000) { let x = Double(v(i)); sum += x*x; n += 1 }
                return (sum/n).squareRoot()
            }
            // How much of the direct sound is in the mix, and what else.
            func rest(_ a:Double,_ b:Double) -> (share:Double,other:Double) {
                var mm = 0.0, gm = 0.0
                for i in Int(a*48_000)..<Int(b*48_000) { gm += Double((got[i]-voice[i])*music[i]); mm += Double(music[i]*music[i]) }
                let k = Float(gm/max(1e-9,mm)); return (Double(k),level(a,b) { got[$0]-voice[$0]-k*music[$0] })
            }
            let alone = rest(3,5.8), over = rest(7,9.8), echo = level(3,5.8) { room[$0] }, talk = level(7,9.8) { voice[$0] }
            func dB(_ x:Double) -> Double { 20*log10(max(1e-9,x)) }
            expect(whole && abs(last-from-10) < 0.02 && alone.share > 0.5 && dB(alone.other/echo) < -12,String(format:"the Mac's sound goes in directly, and its echo in the microphone is %.0f dB weaker; whole %@, end %.3f, share %.2f",-dB(alone.other/echo),whole ? "yes" : "no",last-from,alone.share))
            expect(over.share > 0.25 && over.share < 0.45 && dB(talk/over.other) > 8,String(format:"talking over it, the sound steps back to %.0f%% and the voice is %.0f dB above what is left of the echo",over.share*100,dB(talk/over.other)))
            print(String(format:"INFO  sound mixer: %.1f%% of one processor core",cost*100))
        }
        // The same beep, moved against the picture by the sound timing: earlier, not at all, later. The length stays.
        var begins = [Double](), ends = [Double]()
        for shift in [-0.2,0,0.2] {
            let w = ClipWriter(); w.soundShift = shift
            try w.begin(folder.appendingPathComponent("beep\(Int(shift*1000)).mp4"),.wide,fps:30,at:start,audio:true)
            for i in 0..<90 {
                for n in Int(Double(i)/30*100)..<Int(Double(i+1)/30*100) {
                    let on = n >= 100 && n < 200
                    let data = (0..<piece).map { on ? Int16(9000*sin(Double(n*piece+$0)*2*Double.pi*440/Double(rate))) : 0 }
                    if let b = ClipWriter.sound(data[...],at:CMTime(seconds:start+Double(n)/100,preferredTimescale:CMTimeScale(rate))) { w.appendAudio(b) }
                }
                for _ in 0..<300 { if try w.append(gpu,still,start+Double(i)/30) { break }; try await Task.sleep(nanoseconds:5_000_000) }
            }
            let result:Result<URL,Error> = await withCheckedContinuation { c in w.finish { c.resume(returning:$0) } }
            let movie = AVURLAsset(url:try result.get())
            guard let t = try await movie.loadTracks(withMediaType:.audio).first else { continue }
            let r = try AVAssetReader(asset:movie)
            let o = AVAssetReaderTrackOutput(track:t,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:1,
                AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
            r.add(o); _ = r.startReading()
            var all = [Int16]()
            while let b = o.copyNextSampleBuffer() { all += ClipWriter.samples(b) ?? [] }
            begins.append(Double(all.firstIndex { abs(Int($0)) > 4000 } ?? 0)/Double(rate)); ends.append(Double(all.count)/Double(rate))
        }
        expect(begins.count == 3 && abs(begins[1]-1) < 0.03 && abs(begins[0]-0.8) < 0.03 && abs(begins[2]-1.2) < 0.03 && ends.allSatisfy { abs($0-3) < 0.15 },"the sound timing moves a beep at 1 s to 0.8 and 1.2 s: \(begins.map { Int($0*1000) }) ms")
        // The small copy: made by the ffmpeg inside the app, checked against the recording, which stays as it is.
        if Compressor.tool != nil {
            let was = Compressor.bytes(asset.url), c = Compressor(), begun = CACurrentMediaTime()
            let made: Result<URL,Error> = await withCheckedContinuation { k in c.onDone = { _,r in k.resume(returning:r) }; c.add(asset.url) }
            let took = CACurrentMediaTime()-begun
            switch made {
            case .success(let copy):
                let small = AVURLAsset(url:copy)
                let v = try await small.loadTracks(withMediaType:.video).first, s = try await small.loadTracks(withMediaType:.audio)
                let shape = try await v?.load(.naturalSize), kind = try await v?.load(.formatDescriptions).first.map { CMFormatDescriptionGetMediaSubType($0) }
                expect(copy.lastPathComponent == "voice_small.mp4" && shape == size && s.count == 1 && kind == kCMVideoCodecType_HEVC && Compressor.bytes(asset.url) == was,"the small copy is HEVC in the same resolution with its sound, and the recording is untouched")
                let list = (try? Data(contentsOf:copy))?.range(of:Data("elst".utf8)) == nil
                let voiceIn = try await s.first?.load(.timeRange).start.seconds ?? 9
                expect(list && abs(voiceIn) < 0.01,"it has no edit list, and its sound begins with the picture")
                expect(Compressor.original(of:copy).lastPathComponent == "voice.mp4" && VideoPlayer.videos(in:folder).allSatisfy { !Compressor.isSmall($0) },"and is not listed as a second video")
                print(String(format:"INFO  small copy: %.0f KB from %.0f KB, %.1f s for %.0f s of video",Double(Compressor.bytes(copy))/1000,Double(was)/1000,took,length))
            case .failure(let e): expect(false,"small copy: "+e.localizedDescription)
            }
        } else { print("INFO  no ffmpeg in this build: no small copies") }
        // Which microphone: a real one before the pretend ones of sound programs.
        let order: [Int] = [(0x75736220,"USB Mic"),(0x75736220,"Logitech BRIO"),(0x626c746e,"MacBook Pro Microphone"),(0x76697274,"Microsoft Teams Audio")]
            .map { MicFeed.rank(transport:Int32($0.0),name:$0.1,camera:"Logitech BRIO") }
        expect(order[0] < order[2] && order[1] < order[2] && order[2] < order[3] && MicFeed.rank(transport:0x63637764,name:"iPhone",camera:nil) < order[3],"real microphones come before the silent ones of sound programs")
    }
    /// The pen pointer is part of the picture the audience and the movie get.
    @MainActor func checkPen(_ expect:(Bool,String)->Void) {
        let f = Framing(CGSize(width:1920,height:1080))
        gpu.pen = nil
        let plain = gpu.probe(f,w:960,h:540), before = gpu.revision
        gpu.pen = PenMark(at:CGPoint(x:1000,y:500),size:40,color:"check",tip:CGColor(srgbRed:1,green:0,blue:0,alpha:1))
        let with = gpu.probe(f,w:960,h:540)
        var box = (x0:9999,x1:-1,y0:9999,y1:-1)
        for y in 0..<540 { for x in 0..<960 {
            let i = 4*(y*960+x)
            if abs(Int(plain[i])-Int(with[i]))+abs(Int(plain[i+1])-Int(with[i+1]))+abs(Int(plain[i+2])-Int(with[i+2])) > 40 {
                box = (min(box.x0,x),max(box.x1,x),min(box.y0,y),max(box.y1,y))
            }
        } }
        // The nib's point is at (500, 250); the pen, 20 pixels large, leans up and to the left of it.
        expect(gpu.revision > before && abs(box.x1-500) <= 2 && abs(box.y1-250) <= 2 && box.x1-box.x0 > 8 && box.x1-box.x0 < 22 && box.y1-box.y0 > 8,"the pen is in the output and in the movie, its point on the ink \(box)")
        gpu.pen = nil
        expect(gpu.probe(f,w:960,h:540) == plain,"and gone when it is put away")
    }
}
