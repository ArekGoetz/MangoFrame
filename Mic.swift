import AppKit
import AVFoundation

/// The microphone, switched on and off by its own button. While on, its sound is recorded with the video.
final class MicFeed: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label:"MangoFrame microphone")
    var deliver: ((CMSampleBuffer)->Void)?
    let device: AVCaptureDevice
    init(_ device:AVCaptureDevice) throws {
        self.device = device
        super.init()
        let input = try AVCaptureDeviceInput(device:device)
        guard session.canAddInput(input) else { throw Failure("This microphone cannot be used.") }
        session.addInput(input)
        let out = AVCaptureAudioDataOutput()
        // One plain format, so the sound can also be measured for the scene file.
        out.audioSettings = [AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48_000,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,
                             AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false]
        out.setSampleBufferDelegate(self,queue:queue)
        guard session.canAddOutput(out) else { throw Failure("This microphone gives no sound.") }
        session.addOutput(out)
    }
    func start() { queue.async { self.session.startRunning() } }
    func stop() { queue.async { self.session.stopRunning() } }
    func captureOutput(_ output:AVCaptureOutput,didOutput buffer:CMSampleBuffer,from connection:AVCaptureConnection) {
        // The movie runs on the Mac's own clock; a microphone may have another.
        if let from = session.synchronizationClock {
            let host = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(buffer),from:from,to:CMClockGetHostTimeClock())
            // A clock that does not translate is not believed: the buffer has just been recorded.
            let now = CACurrentMediaTime(), sane = host.isValid && abs(host.seconds-now) < 2
            CMSampleBufferSetOutputPresentationTimeStamp(buffer,newValue:sane ? host : CMTime(seconds:now-CMSampleBufferGetDuration(buffer).seconds,preferredTimescale:48_000))
        }
        let deliver = self.deliver
        DispatchQueue.main.async { deliver?(buffer) }
    }

    /// Microphones in the order MangoFrame prefers them: USB first, then the camera's own, then others, then the Mac's.
    /// Sound programs' pretend microphones (Zoom, Teams, BlackHole) come last: they are silent on their own.
    static func rank(transport:Int32,name:String,camera:String?) -> Int {
        switch transport {
        case 0x76697274, 0x67727570, 0x66677270: return 5   // 'virt', 'grup', 'fgrp'
        case 0x75736220: return 0                            // 'usb '
        default: break
        }
        if let c = camera?.lowercased(), !c.isEmpty, name.lowercased().contains(c) || c.contains(name.lowercased()) { return 1 }
        switch transport {
        case 0x626c746e: return 3                            // 'bltn'
        case 0x63637764, 0x6363776c: return 4                // a nearby iPhone, by cable or not
        default: return 2
        }
    }
    static func ranked(camera:String?) -> [AVCaptureDevice] {
        let all = AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone],mediaType:.audio,position:.unspecified).devices
        func rank(_ d:AVCaptureDevice) -> Int { Self.rank(transport:d.transportType,name:d.localizedName,camera:camera) }
        return all.sorted { (rank($0),$0.localizedName) < (rank($1),$1.localizedName) }
    }
}

extension App {
    /// Videos go in a folder called "videos" beside MangoFrame.app.
    var videosBase: URL { Bundle.main.bundleURL.deletingLastPathComponent() }
    /// Sound is really coming in and would be recorded.
    var micFeeding: Bool { mic != nil && !micMuted && micAlive && CACurrentMediaTime()-micHeard < 1.5 }
    var micName: String? { mic?.device.localizedName }
    /// Why there is no sound, in the words for the countdown and for a video that came out silent.
    var micProblem: String {
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .denied, .restricted: return "allow the microphone for MangoFrame in System Settings"
        default: return mic != nil && !micMuted ? "the microphone gives only silence" : "no microphone was on"
        }
    }
    /// A real microphone is never exactly silent. One that gives only zeros, or nothing at all, is replaced by the next.
    static let micPatience = 2.0, micSilent = "No microphone gives any sound."
    func checkMic(_ now:Double) {
        guard let mic else { return }
        // Unplugged, or it stopped by itself: look for another.
        if micAlive, now-micHeard > 3 { micAlive = false; micOpened = now-Self.micPatience; micTried = [] }
        guard !micAlive, now-micOpened >= Self.micPatience else { return }
        micTried.insert(mic.device.uniqueID)
        let ranked = MicFeed.ranked(camera:camera?.device.localizedName)
        if let next = ranked.first(where:{ !micTried.contains($0.uniqueID) }) {
            NSLog("Microphone %@ is silent; next: %@",mic.device.localizedName,next.localizedName)
            openMic(next)
        } else {
            // None of them gives anything: macOS holds the sound back, or they are all muted. Listen to the first from now on.
            openMic()
            micOpened = .infinity
            error = Self.micSilent+" In System Settings, Privacy & Security, Microphone, switch MangoFrame off and on."
            updateStatus()
        }
        syncFrameRecorder()
    }
    /// With every recording the microphone comes on by itself, unless it was switched off by hand.
    func startMicIfWanted() {
        guard !synthetic, !isolated, !micWanted, !micRefused else { return }
        setMic(true,asking:false)
    }
    var micChoice: AVCaptureDevice? {
        let ranked = MicFeed.ranked(camera:camera?.device.localizedName)
        if let id = UserDefaults.standard.string(forKey:"Microphone"), let d = ranked.first(where:{ $0.uniqueID == id }) { return d }
        return ranked.first
    }
    /// On asks for the permission, and which microphone when there is a real choice. While a recording has sound,
    /// off only mutes it, so it can come back.
    func setMic(_ on:Bool,force:Bool = false,asking:Bool = true) {
        defer { syncFrameRecorder() }
        guard !synthetic else { return }
        guard on else {
            micWanted = false
            if recorder.recording, recorder.hasSound, !force { micMuted = true; return }
            micMuted = false; mic?.stop(); mic = nil
            return
        }
        micMuted = false
        if mic != nil { micWanted = true; return }
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .notDetermined: AVCaptureDevice.requestAccess(for:.audio) { ok in DispatchQueue.main.async { if ok { self.setMic(true,asking:asking) } else { self.syncFrameRecorder() } } }
        case .authorized: if asking { askMic() }; micTried = []; openMic()
        default: if asking { openPrivacy("Privacy_Microphone") }
        }
    }
    @objc func frameMicAction(_ sender:NSButton) { micRefused = micWanted; setMic(!micWanted) }
    func openPrivacy(_ pane:String) {
        guard !synthetic, let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?"+pane) else { return }
        NSWorkspace.shared.open(url)
    }
    @objc func micItem(_ item:NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        UserDefaults.standard.set(id,forKey:"Microphone")
        // Change over at once, also in the middle of a recording.
        micRefused = false; micTried = []
        if micWanted { openMic() }
    }
    private func askMic() {
        let ranked = MicFeed.ranked(camera:camera?.device.localizedName)
        let ids = ranked.map(\.uniqueID).joined(separator:"|")
        guard ranked.count > 1, UserDefaults.standard.string(forKey:"MicrophonesAsked") != ids else { return }
        UserDefaults.standard.set(ids,forKey:"MicrophonesAsked")
        NSApp.activate(ignoringOtherApps:true)
        let a = NSAlert()
        a.messageText = "Which microphone should MangoFrame record?"
        a.informativeText = "Its sound is recorded with the video while the microphone button is on."
        let pick = NSPopUpButton(frame:CGRect(x:0,y:0,width:300,height:26),pullsDown:false)
        pick.addItems(withTitles:ranked.map(\.localizedName))
        if let current = micChoice, let i = ranked.firstIndex(of:current) { pick.selectItem(at:i) }
        a.accessoryView = pick
        a.addButton(withTitle:"Use This One"); a.addButton(withTitle:"Cancel")
        if a.runModal() == .alertFirstButtonReturn, pick.indexOfSelectedItem >= 0 {
            UserDefaults.standard.set(ranked[pick.indexOfSelectedItem].uniqueID,forKey:"Microphone")
        }
    }
    private func openMic(_ other:AVCaptureDevice? = nil) {
        mic?.stop()
        guard let device = other ?? micChoice else { mic = nil; micWanted = false; error = "No microphone found."; return }
        do {
            let feed = try MicFeed(device)
            feed.deliver = { [weak self,weak feed] b in
                guard let self, let feed, self.mic === feed else { return }
                self.micHeard = CACurrentMediaTime()
                var peak = 0
                let samples = ClipWriter.samples(b) ?? []
                for v in samples { peak = max(peak,abs(Int(v))) }
                if peak > 1, !self.micAlive {
                    self.micAlive = true
                    if self.error?.hasPrefix(Self.micSilent) == true { self.error = nil }
                    self.syncFrameRecorder()
                }
                // About -50 dB to -3 dB, falling slowly, for the colour of the button: a speaking voice is in the middle.
                self.micLevel = max(self.micLevel*0.9,min(1,max(0,(20*log10(max(1e-5,Double(peak)/32768))+50)/47)))
                if self.mixer.running {
                    let quiet = self.micMuted
                    self.mixer.addMic(samples.map { quiet ? 0 : Float($0)/32768 },at:CMSampleBufferGetOutputPresentationTimeStamp(b).seconds)
                }
            }
            feed.start()
            mic = feed; micWanted = true
            micAlive = false; micOpened = CACurrentMediaTime(); micLevel = 0
        } catch {
            micTried.insert(device.uniqueID)
            if let next = MicFeed.ranked(camera:camera?.device.localizedName).first(where:{ !micTried.contains($0.uniqueID) }) { openMic(next); return }
            mic = nil; micWanted = false; self.error = "Microphone: "+error.localizedDescription
        }
    }

    /// What the mixer has ready goes into the movie; it knows each block's own time.
    func passSound() { for b in mixer.take() { recorder.appendAudio(b.data,at:b.time) } }
    func stepSound(_ now:Double) {
        guard mixer.running else { return }
        guard countdown != nil || recorder.recording else { mixer.stop(); return }
        mixer.advance(to:now); passSound()
    }
    @objc func mediaSoundAction(_ item:NSMenuItem) {
        mediaSound.toggle()
        if !isolated { UserDefaults.standard.set(mediaSound,forKey:"MediaSound") }
    }
    /// At start: videos older than a week and over 100 MB can go to the Trash.
    func offerCleanup() {
        guard !isolated, !synthetic else { return }
        let folder = videosBase.appendingPathComponent(ClipWriter.folderName,isDirectory:true)
        let keys: [URLResourceKey] = [.fileSizeKey,.contentModificationDateKey,.isRegularFileKey]
        let week = Date().addingTimeInterval(-7*24*3600)
        let old = ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:keys)) ?? []).filter { u in
            guard u.pathExtension.lowercased() == "mp4", !u.lastPathComponent.hasPrefix("."), !Compressor.isSmall(u), u != compressor.current, !compressor.waiting.contains(u),
                  let v = try? u.resourceValues(forKeys:Set(keys)), v.isRegularFile == true else { return false }
            return (v.fileSize ?? 0) > 100_000_000 && (v.contentModificationDate ?? Date()) < week
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !old.isEmpty else { return }
        let size = old.compactMap { (try? $0.resourceValues(forKeys:[.fileSizeKey]))?.fileSize }.reduce(0,+)
        NSApp.activate(ignoringOtherApps:true)
        let a = NSAlert()
        a.messageText = "Move \(old.count) old video\(old.count == 1 ? "" : "s") to the Trash?"
        let list = old.prefix(12).map(\.lastPathComponent).joined(separator:"\n")+(old.count > 12 ? "\n…" : "")
        a.informativeText = "Older than a week and over 100 MB, \(String(format:"%.1f",Double(size)/1e9)) GB in all:\n\n"+list+"\n\nThey can be restored from the Trash. Small copies stay."
        a.addButton(withTitle:"Move to Trash"); a.addButton(withTitle:"Keep")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        for u in old {
            try? FileManager.default.trashItem(at:u,resultingItemURL:nil)
            // The scene file goes on serving the small copy.
            if FileManager.default.fileExists(atPath:Compressor.small(for:u).path) { continue }
            let scenes = SceneLog.place(for:u)
            if FileManager.default.fileExists(atPath:scenes.path) { try? FileManager.default.trashItem(at:scenes,resultingItemURL:nil) }
        }
    }

    static var watermarkFirst = 30.0, watermarkShow = 5.0, watermarkEvery = 300.0
    /// Watermark visibility at recording time t; `next` is when it shows again, drawn at random about every 5 minutes.
    static func watermark(at t:Double,next:inout Double) -> CGFloat {
        if t < watermarkFirst { return CGFloat(min(1,(watermarkFirst-t)/1.2)) }
        if next < watermarkFirst { next = watermarkFirst+watermarkEvery*Double.random(in:0.6...1.4) }
        if t >= next+watermarkShow {
            let u = Double.random(in:0.05...1)
            next = t+min(3*watermarkEvery,max(watermarkEvery/5,-log(u)*watermarkEvery))
        }
        let s = t-next
        guard s >= 0, s < watermarkShow else { return 0 }
        return CGFloat(min(1,s/1.2,(watermarkShow-s)/1.2))
    }
    @objc func keyColorAction(_ item:NSMenuItem) {
        guard let raw = item.representedObject as? Int, let k = CameraKeyColor(rawValue:raw) else { return }
        gpu.cameraKeyColor = k
        setCameraSeeThrough(true)
        if !isolated { UserDefaults.standard.set(raw,forKey:"CameraKeyColor") }
    }
    @objc func shrinkDelayAction(_ item:NSMenuItem) {
        guard let d = item.representedObject as? Double else { return }
        laser.shrinkDelay = d
        if !isolated { UserDefaults.standard.set(d,forKey:"ShrinkDelay") }
    }
}
