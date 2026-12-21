import AppKit
import AVFoundation

@MainActor func verifyClip(app:App,rate:Int) async throws {
    guard app.checking,app.isolated,app.stream == nil,let src = app.patternFrame,src.pattern else { throw Failure("Unsafe test context") }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    defer { try? FileManager.default.removeItem(at:folder) }
    let date = Date(timeIntervalSince1970:1_797_463_728)
    let df = DateFormatter()
    df.locale = Locale(identifier:"en_US_POSIX")
    df.calendar = Calendar(identifier:.gregorian)
    df.timeZone = .current
    df.dateFormat = "yyyy"
    let year = df.string(from:date)
    df.dateFormat = "MM-dd_HH-mm-ss"
    let stem = df.string(from:date)
    let name = stem + (rate == 30 ? "_00m01s":"_00m00s")
    let dest = folder.appendingPathComponent("MangoFrame",isDirectory:true).appendingPathComponent(year,isDirectory:true)
    try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
    let occupied = dest.appendingPathComponent(name+".mp4")
    let marker = Data("do not overwrite".utf8)
    try marker.write(to:occupied)
    let format:Format = rate == 30 ? .wide:.cinema
    let writer = ClipWriter()
    var f = Framing(CGSize(width:1920,height:1080),format)
    app.gpu.accept(src)
    let resolution: Resolution = rate == 30 ? .uhd : .hd
    try writer.beginNamed(in:folder,format,fps:rate,at:0,resolution:resolution,date:date)
    let pauseAt = 6.0/Double(rate), pauseLength = 7.0
    for i in 0..<18 {
        if i == 6 {
            writer.setPaused(true,at:pauseAt)
            guard writer.recording,writer.paused,abs(writer.elapsed(at:pauseAt+6.5)-pauseAt)<0.001 else {
                throw Failure("Pause lost active recording or advanced its elapsed time")
            }
            for t in [0.0,2.0,6.9] {
                f.setBlank(false)
                let accepted = try writer.append(app.gpu,f,pauseAt+t)
                guard !accepted else { throw Failure("Paused frame accepted") }
            }
            writer.setPaused(false,at:pauseAt+pauseLength)
            guard !writer.paused else { throw Failure("Resume left writer paused") }
        }
        f.setBlank(i>=6 && i<12)
        var accepted = false
        for _ in 0..<100 {
            accepted = try writer.append(app.gpu,f,Double(i)/Double(rate)+(i>=6 ? pauseLength:0))
            if accepted { break }
            try await Task.sleep(nanoseconds:10_000_000)
        }
        if !accepted { throw Failure("Synthetic frame not accepted") }
    }
    // Stop while paused, after confirming a separate privacy-blank interval.
    writer.setPaused(true,at:pauseLength+18.0/Double(rate))
    let saved:Result<URL,Error> = await withCheckedContinuation { continuation in
        writer.finish { result in continuation.resume(returning:result) }
    }
    let finished = try saved.get()
    guard finished.lastPathComponent == name+"_2.mp4",finished.deletingLastPathComponent().lastPathComponent == year,
          try Data(contentsOf:occupied) == marker else { throw Failure("Naming or collision protection failed") }
    let asset = AVURLAsset(url:finished)
    let duration = try await asset.load(.duration)
    guard abs(duration.seconds-18.0/Double(rate)) <= 1/Double(rate) else { throw Failure("Pause not removed: "+String(duration.seconds)) }
    let tracks = try await asset.loadTracks(withMediaType:.video)
    let audio = try await asset.loadTracks(withMediaType:.audio)
    guard tracks.count == 1,let track = tracks.first,audio.isEmpty else { throw Failure("Unexpected track count") }
    let fps = try await track.load(.nominalFrameRate)
    let dim = try await track.load(.naturalSize)
    let expected = resolution.dimensions(format)
    guard abs(fps-Float(rate)) < 0.02, dim.width == CGFloat(expected.width), dim.height == CGFloat(expected.height) else { throw Failure("Wrong fps / aspect \(fps) \(dim)") }
    let reader = try AVAssetReader(asset:asset)
    let out = AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
    reader.add(out)
    guard reader.startReading() else { throw Failure("Cannot decode") }
    var n = 0
    while let sample = out.copyNextSampleBuffer(), let b = sample.imageBuffer {
        CVPixelBufferLockBaseAddress(b,.readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b,.readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to:UInt8.self) else { throw Failure("Decode failed") }
        let lum = Int(bytes[CVPixelBufferGetBytesPerRow(b)*18+4*26])
        if (6..<12).contains(n) ? lum>12 : lum<100 { throw Failure("Unexpected blank frame at \(n): \(lum)") }
        n += 1
    }
    guard n == 18,reader.status == .completed else { throw Failure("Bad decoded count") }
    print("PASS",rate,"fps H.264",dim,"18 decoded frames • active/blank/active • 7-second pause removed • timestamped, collision-safe filename • video only")
}
