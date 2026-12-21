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
        let year = try fm.contentsOfDirectory(at:folder.appendingPathComponent("MangoFrame"),includingPropertiesForKeys:nil)[0]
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
        print(String(format:"INFO  active display mode: %.4f ms · window list: %.3f ms",ms(1000) { _ = s.pixels },ms(50) { _ = Director.windowRows() }))
        setPattern()
    }
}
