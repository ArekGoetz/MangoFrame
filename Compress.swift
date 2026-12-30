import AppKit
import AVFoundation

/// Only if one wants it: a copy about a tenth of the size, in the same resolution and frame rate, made by the ffmpeg inside
/// the app (x265). It lies beside the recording as NAME_small.mp4. With "Compress recordings" this is done after every
/// recording, and once the copy has been checked it takes the recording's place and name, and the large file goes to the Trash.
/// It runs behind everything else, waits while a recording runs, and starts over at the next launch if it was cut short.
final class Compressor {
    /// Constant quality, not a fixed size: 22 keeps small text and handwriting like the original; on lecture recordings the
    /// result was 10 to 13 times smaller. Writing over a still screen gets smaller yet, a full-frame camera less.
    static var quality = 22
    static var tool: URL? { Bundle.main.url(forAuxiliaryExecutable:"ffmpeg") }
    static let mark = "_small"
    static func small(for video:URL) -> URL {
        video.deletingLastPathComponent().appendingPathComponent(video.deletingPathExtension().lastPathComponent+mark+".mp4")
    }
    static func isSmall(_ video:URL) -> Bool { video.deletingPathExtension().lastPathComponent.hasSuffix(mark) }
    /// The recording a small copy was made from.
    static func original(of video:URL) -> URL {
        guard isSmall(video) else { return video }
        return video.deletingLastPathComponent().appendingPathComponent(String(video.deletingPathExtension().lastPathComponent.dropLast(mark.count))+".mp4")
    }
    static func arguments(from:URL,to:URL) -> [String] {
        ["-nostdin","-hide_banner","-v","error","-progress","pipe:1","-y","-i",from.path,"-map","0:v:0","-map","0:a?",
         "-c:v","libx265","-preset","medium","-crf","\(quality)","-tag:v","hvc1","-x265-params","log-level=error:keyint=600",
         // Every picture at its own time, and the sound exactly as recorded.
         "-fps_mode","passthrough","-c:a","copy",
         // No edit list, which YouTube asks for. The list also skipped the two silent packets an AAC track begins with; they
         // are left out instead, so the sound stays in step (1 ms).
         "-use_editlist","0","-bsf:a","noise=drop=lt(n\\,2)","-movflags","+faststart+negative_cts_offsets","-f","mp4",to.path]
    }

    private(set) var waiting = [URL]()
    private(set) var current: URL?
    /// 0 to 1.
    private(set) var share = 0.0
    var busy: Bool { current != nil }
    var onChange: (()->Void)?
    /// The recording, and its small copy or what went wrong.
    var onDone: ((URL,Result<URL,Error>)->Void)?
    private var process: Process?, stopped = false, awake: NSObjectProtocol?
    /// Paused while a recording runs, so nothing is taken from it.
    var held = false { didSet {
        guard held != oldValue else { return }
        if let p = process, p.isRunning { _ = held ? p.suspend() : p.resume() }
        if !held { next() }
    } }
    func add(_ video:URL) {
        guard Self.tool != nil, video != current, !waiting.contains(video), !Self.isSmall(video) else { return }
        waiting.append(video); next()
    }
    /// At quit: what is left is remembered and done after the next launch.
    func stop() {
        stopped = true
        if let p = process, p.isRunning { p.resume(); p.terminate() }
    }
    private func next() {
        guard current == nil, !held, !stopped, let video = waiting.first, let tool = Self.tool else { return }
        waiting.removeFirst(); current = video; share = 0
        awake = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"Making a small copy of a recording")
        onChange?()
        Task { @MainActor in
            let result = await run(tool,video)
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil; process = nil
            guard !stopped else { return }
            current = nil; share = 0
            onDone?(video,result); onChange?(); next()
        }
    }
    @MainActor private func run(_ tool:URL,_ video:URL) async -> Result<URL,Error> {
        let fm = FileManager.default, folder = video.deletingLastPathComponent(), target = Self.small(for:video)
        // Unfinished copies of earlier times.
        for f in (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] where f.lastPathComponent.hasPrefix(".small-") { try? fm.removeItem(at:f) }
        let temp = folder.appendingPathComponent(".small-"+UUID().uuidString+".mp4")
        defer { try? fm.removeItem(at:temp) }
        do {
            guard fm.fileExists(atPath:video.path) else { throw Failure("The recording is no longer there.") }
            let length = max(0.1,try await AVURLAsset(url:video).load(.duration).seconds)
            // A recording may have started in the meantime.
            while held, !stopped { try await Task.sleep(nanoseconds:500_000_000) }
            guard !stopped else { throw Failure("Stopped.") }
            let p = Process(), out = Pipe(), errors = Pipe()
            p.executableURL = tool; p.arguments = Self.arguments(from:video,to:temp)
            p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = errors
            p.qualityOfService = .utility
            out.fileHandleForReading.readabilityHandler = { [weak self] h in
                let text = String(decoding:h.availableData,as:UTF8.self)
                guard let line = text.split(separator:"\n").last(where:{ $0.hasPrefix("out_time_us=") }), let us = Double(line.dropFirst(12)) else { return }
                DispatchQueue.main.async {
                    guard let self, self.current == video else { return }
                    let was = Int(self.share*100)
                    self.share = min(0.99,max(self.share,us/1e6/length))
                    if Int(self.share*100) != was { self.onChange?() }
                }
            }
            process = p
            let words: String = try await withCheckedThrowingContinuation { c in
                p.terminationHandler = { _ in
                    out.fileHandleForReading.readabilityHandler = nil
                    c.resume(returning:String(decoding:errors.fileHandleForReading.availableDataIfAny,as:UTF8.self))
                }
                do { try p.run() } catch { p.terminationHandler = nil; c.resume(throwing:error) }
            }
            guard p.terminationStatus == 0 else { throw Failure(words.split(separator:"\n").last.map(String.init) ?? "ffmpeg ended with \(p.terminationStatus).") }
            try await Self.compare(temp,with:video)
            try? fm.removeItem(at:target)
            try fm.moveItem(at:temp,to:target)
            return .success(target)
        } catch { return .failure(error) }
    }
    /// The copy must play, and have the same length, size of picture and sound as the recording.
    static func compare(_ copy:URL,with video:URL) async throws {
        let a = AVURLAsset(url:copy), b = AVURLAsset(url:video)
        let la = try await a.load(.duration).seconds, lb = try await b.load(.duration).seconds
        guard let va = try await a.loadTracks(withMediaType:.video).first, let vb = try await b.loadTracks(withMediaType:.video).first else { throw Failure("The small copy has no picture.") }
        let sa = try await va.load(.naturalSize), sb = try await vb.load(.naturalSize)
        let na = try await a.loadTracks(withMediaType:.audio).count, nb = try await b.loadTracks(withMediaType:.audio).count
        guard try await a.load(.isPlayable), abs(la-lb) < 0.5, sa == sb, na == nb else { throw Failure("The small copy did not match the recording.") }
        guard bytes(copy) < bytes(video) else { throw Failure("The recording is already as small as it gets.") }
    }
    /// The recording goes to the Trash, and its small copy, already checked, gets its name.
    static func replace(_ video:URL,with copy:URL,trash:Bool = true) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath:copy.path), copy != video else { throw Failure("There is no small copy.") }
        if trash { try fm.trashItem(at:video,resultingItemURL:nil) } else { try fm.removeItem(at:video) }
        try fm.moveItem(at:copy,to:video)
        return video
    }
    static func bytes(_ u:URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath:u.path)[.size]) as? NSNumber)?.int64Value ?? 0 }
    static func size(_ u:URL) -> String {
        let b = Double(bytes(u))
        return b >= 1e9 ? String(format:"%.1f GB",b/1e9) : b >= 1e7 ? "\(Int((b/1e6).rounded())) MB" : String(format:"%.1f MB",b/1e6)
    }
}
private extension FileHandle {
    /// All that is there once the writer is gone.
    var availableDataIfAny: Data { (try? readToEnd()) ?? Data() }
}

extension App {
    var compressWanted: Bool { UserDefaults.standard.object(forKey:"CompressRecordings") as? Bool ?? false }
    func setupCompressor() {
        guard !isolated, !synthetic else { return }
        compressor.onChange = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set((([self.compressor.current].compactMap { $0 })+self.compressor.waiting).map(\.path),forKey:"ToShrink")
            self.syncFrameRecorder(); self.dashboard.refresh()
        }
        compressor.onDone = { [weak self] video,result in
            guard let self else { return }
            switch result {
            case .success(let copy) where self.replaceAfter.contains(video):
                self.takePlace(copy,of:video)
            case .success(let copy):
                if self.lastRecording == nil || self.lastRecording == video { self.lastRecording = copy }
                self.clipNote = "\(copy.lastPathComponent) · \(Compressor.size(copy)), the recording has \(Compressor.size(video))"
            case .failure(let e):
                if self.replaceAfter.remove(video) != nil { self.noteReplace() }
                self.error = "No small copy of \(video.lastPathComponent): "+e.localizedDescription
            }
            self.updateStatus()
        }
        UserDefaults.standard.removeObject(forKey:"ToCompress")
        replaceAfter = Set((UserDefaults.standard.stringArray(forKey:"ToReplace") ?? []).map { URL(fileURLWithPath:$0) })
        // Cut short by quitting: done now.
        for path in UserDefaults.standard.stringArray(forKey:"ToShrink") ?? [] where FileManager.default.fileExists(atPath:path) {
            let u = URL(fileURLWithPath:path)
            if lastRecording == nil { lastRecording = u }
            compressor.add(u)
        }
    }
    /// A recording that is to be kept only as a small file.
    func compress(_ video:URL) {
        replaceAfter.insert(video); noteReplace(); compressor.add(video)
    }
    private func noteReplace() { UserDefaults.standard.set(replaceAfter.map(\.path),forKey:"ToReplace") }
    /// The small file takes the name of the large one, which goes to the Trash. Not while the player still shows that one.
    private func takePlace(_ copy:URL,of video:URL) {
        if videoPlayer.uses(video) { DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in self?.takePlace(copy,of:video) }; return }
        replaceAfter.remove(video); noteReplace()
        let large = Compressor.size(video)
        do {
            let made = try Compressor.replace(video,with:copy)
            if lastRecording == nil || lastRecording == video { lastRecording = made }
            clipNote = "\(made.lastPathComponent) · \(Compressor.size(made)); the large file with \(large) is in the Trash"
        } catch { self.error = "The large file of \(video.lastPathComponent) is still there: "+error.localizedDescription }
        syncFrameRecorder(); updateStatus()
    }
    @objc func toggleCompress(_ sender:Any?) { UserDefaults.standard.set(!compressWanted,forKey:"CompressRecordings") }
    @objc func compressNow(_ sender:Any?) { if let u = lastRecording { compressor.add(Compressor.original(of:u)) } }
}
