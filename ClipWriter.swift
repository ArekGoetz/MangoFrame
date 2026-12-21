import AppKit
import AVFoundation
import MetalKit

/// Video only. Metal supplies the same clean, blank-aware crop as the projector.
/// Pausing the recorder does not change sharing, projection, or privacy blank.
final class ClipWriter {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var pixels: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime = 0.0, last = -1
    private var pauseStart: Double?
    private var pausedTotal = 0.0
    private var finalStem: String?
    private var fps: Int32 = 30
    // A still slide produces identical frames. Send the encoder the same finished
    // buffer again rather than rendering it and waiting for the GPU.
    private struct Picture: Equatable {
        let revision:Int, crop:CGRect, size:CGSize, format:Format, blank:Bool
    }
    private var latest: (picture:Picture,buffer:CVPixelBuffer)?
    private(set) var rendered = 0, repeated = 0
    private(set) var finishing = false
    var recording: Bool { writer != nil && !finishing }
    var paused: Bool { recording && pauseStart != nil }

    func beginNamed(in movies: URL, _ format: Format, fps: Int, at now: Double, resolution: Resolution = .hd,
                    date: Date = Date(), ratio: CGFloat? = nil) throws {
        guard writer == nil else { throw Failure("Movie writer unavailable.") }
        let df = DateFormatter()
        df.locale = Locale(identifier:"en_US_POSIX")
        df.calendar = Calendar(identifier:.gregorian)
        df.timeZone = .current
        df.dateFormat = "yyyy"
        let folder = movies.appendingPathComponent("MangoFrame",isDirectory:true)
            .appendingPathComponent(df.string(from:date),isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        df.dateFormat = "MM-dd_HH-mm-ss"
        let temp = folder.appendingPathComponent(".recording-"+UUID().uuidString+".mp4")
        try begin(temp,format,fps:fps,at:now,ratio:ratio,resolution:resolution)
        finalStem = df.string(from:date)
    }

    func begin(_ url:URL,_ format:Format, fps:Int,at now:Double,ratio:CGFloat? = nil,resolution:Resolution = .hd,fragments:Bool = true) throws {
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
        let track = AVAssetWriterInput(mediaType:.video,outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:w,AVVideoHeightKey:h,
            AVVideoCompressionPropertiesKey:[AVVideoExpectedSourceFrameRateKey:fps,AVVideoAverageBitRateKey:fps*240_000*(resolution == .uhd ? 3:1),AVVideoMaxKeyFrameIntervalKey:fps*2]])
        track.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:track,sourcePixelBufferAttributes:[
            kCVPixelBufferWidthKey as String:w,kCVPixelBufferHeightKey as String:h,
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String:true,kCVPixelBufferIOSurfacePropertiesKey as String:[:]])
        guard file.canAdd(track) else { throw Failure("H.264 encoder unavailable.") }
        file.add(track)
        guard file.startWriting() else { throw file.error ?? Failure("Could not open movie.") }
        file.startSession(atSourceTime:.zero)
        self.fps = Int32(fps); startTime = now; last = -1
        pauseStart = nil; pausedTotal = 0; finalStem = nil
        latest = nil; rendered = 0; repeated = 0
        writer = file; input = track; pixels = adaptor
    }

    func elapsed(at now:Double) -> TimeInterval {
        guard recording else { return 0 }
        return max(0,(pauseStart ?? now)-startTime-pausedTotal)
    }
    static func sizeLabel(bytes:Int64?) -> String {
        guard let bytes, bytes >= 0 else { return "Size —" }
        let tenths = bytes/100_000_000
        return tenths < 1 ? "<0.1 GB" : "\(tenths/10).\(tenths%10) GB"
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
            pausedTotal += max(0,now-from)
            pauseStart = nil
        }
    }

    @discardableResult func append(_ gpu:Renderer,_ f:Framing,_ now:Double) throws -> Bool {
        guard recording,!paused,now.isFinite,let writer,let input,let pixels else { return false }
        if writer.status == .failed { throw writer.error ?? Failure("Encoding failed.") }
        let tick = Int(((now-startTime-pausedTotal)*Double(fps)).rounded())
        guard tick >= 0,tick > last,input.isReadyForMoreMediaData,let pool = pixels.pixelBufferPool else { return false }
        let picture = Picture(revision:gpu.revision,crop:f.crop,size:f.size,format:f.format,blank:f.blank)
        let buffer:CVPixelBuffer
        if let latest, latest.picture == picture, f.blank || !gpu.animated {
            buffer = latest.buffer
            repeated += 1
        } else {
            var raw:CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&raw) == kCVReturnSuccess,
                  let fresh = raw,gpu.exportFrame(f,fresh,now) else { throw Failure("Could not render movie frame.") }
            buffer = fresh
            latest = (picture,fresh)
            rendered += 1
        }
        guard pixels.append(buffer,withPresentationTime:CMTime(value:Int64(tick),timescale:fps)) else {
            throw writer.error ?? Failure("Cannot append movie frame.")
        }
        last = tick
        return true
    }

    private func clear() {
        writer = nil; input = nil; pixels = nil; finishing = false
        pauseStart = nil; pausedTotal = 0; finalStem = nil; latest = nil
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

    /// Give a visible name to playable recordings left hidden by a crash. Nothing is deleted.
    static func recoverAbandoned(in movies:URL,before launch:Date) async -> [URL] {
        let fm = FileManager.default
        let root = movies.appendingPathComponent("MangoFrame",isDirectory:true)
        var found = [URL]()
        for year in (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(at:year,includingPropertiesForKeys:[.creationDateKey])) ?? []
            where file.lastPathComponent.hasPrefix(".recording-") && file.pathExtension == "mp4" {
                // A clip started since launch belongs to this session.
                let made = (try? file.resourceValues(forKeys:[.creationDateKey]).creationDate) ?? launch
                guard made < launch else { continue }
                guard (try? await AVURLAsset(url:file).load(.isPlayable)) == true else { continue }
                let df = DateFormatter()
                df.locale = Locale(identifier:"en_US_POSIX")
                df.calendar = Calendar(identifier:.gregorian)
                df.dateFormat = "MM-dd_HH-mm-ss"
                let stem = df.string(from:made)+"_recovered"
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
        guard last >= 0 else {
            let err = file.error ?? Failure("No video frames were recorded.")
            if file.status == .writing { file.cancelWriting() }
            try? FileManager.default.removeItem(at:file.outputURL)
            clear()
            DispatchQueue.main.async { callback(.failure(err)) }
            return
        }
        let end = CMTime(value:Int64(last+1),timescale:fps)
        let stem = finalStem
        if file.status == .failed || file.status == .cancelled {
            let err = Self.salvage(file.outputURL,stem:stem,file.error)
            clear()
            DispatchQueue.main.async { callback(.failure(err)) }
            return
        }
        input?.markAsFinished()
        if file.status == .writing { file.endSession(atSourceTime:end) }
        file.finishWriting {
            let result: Result<URL,Error>
            if file.status != .completed {
                result = .failure(Self.salvage(file.outputURL,stem:stem,file.error))
            } else if let stem {
                do { result = .success(try Self.finalizeName(file.outputURL,stem:stem,seconds:end.seconds)) }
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

    private static func finalizeName(_ source:URL,stem:String,seconds:Double) throws -> URL {
        let total = max(0,Int(seconds.rounded()))
        let duration = String(format:"%02dm%02ds",total/60,total%60)
        let folder = source.deletingLastPathComponent()
        for index in 1...1000 {
            let seq = index == 1 ? "" : "_"+String(index)
            let target = folder.appendingPathComponent(stem+"_"+duration+seq+".mp4")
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
              let movies = FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask).first,
              FileManager.default.fileExists(atPath:movies.appendingPathComponent("MangoFrame").path) else { return }
        let launch = Date()
        Task { @MainActor in
            let files = await ClipWriter.recoverAbandoned(in:movies,before:launch)
            guard let last = files.last else { return }
            self.clipNote = "Recovered an unfinished recording: "+last.lastPathComponent
            self.dashboard.refresh()
        }
    }
    func startClip() {
        guard live,stream != nil,!framing.blank,!checking,!verifying,!recorder.recording,!recorder.finishing else { return }
        do {
            let movies = try FileManager.default.url(for:.moviesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            let now = CACurrentMediaTime()
            try recorder.beginNamed(in:movies,framing.format,fps:fps,at:now,resolution:resolution)
            try recorder.append(gpu,framing,now)
            clipNote = "Recording to Movies · video only"
            error = nil
        } catch { self.error = error.localizedDescription; endClip() }
        updateStatus()
    }
    func toggleClipPause() {
        guard recorder.recording else { return }
        recorder.setPaused(!recorder.paused,at:CACurrentMediaTime())
        clipNote = recorder.paused ? "Recording paused · live output unchanged" : "Recording to Movies · video only"
        updateStatus()
    }
    func endClip() {
        guard recorder.recording else { return }
        recorder.finish { result in
            switch result {
            case .success(let url): self.clipNote = "Movies / MangoFrame / "+url.deletingLastPathComponent().lastPathComponent+" / "+url.lastPathComponent
            case .failure(let err): self.error = err.localizedDescription
            }
            if self.framing.format.isNative, let newShape = Format.native(pixels:self.matchDisplay?.pixels), newShape != self.framing.format {
                self.framing.change(newShape)
                self.layoutPreview()
                self.dirty = true
            }
            self.updateStatus()
            if self.previewOnlySession, !self.showPreview, !self.quitAfterSave { self.stopSharing() }
            if self.quitAfterSave { NSApp.reply(toApplicationShouldTerminate:true) }
        }
        updateStatus()
    }
}
