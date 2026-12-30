import AppKit
import AVFoundation

/// 5, 4, 3, 2, 1 across the frame before a recording starts, then REC as it starts.
/// Only on this screen: MangoFrame's own windows never reach the output or the movie.
extension App {
    static let recLength = 0.8
    static var countdownLength = 5.0
    var countingDown: Bool { countdown != nil }
    var canRecord: Bool { (live && stream != nil) || recordFolder != nil }
    /// Not sharing yet: Record starts sharing first and counts down once the screen arrives.
    var canStartForRecording: Bool { !synthetic && source != nil && (stream == nil || previewOnlySession) }

    static let allowScreen = "Allow screen recording for MangoFrame in System Settings"
    /// Without the permission nothing starts and the frame stays as it is; System Settings opens at the right place with a short guide beside it.
    func askForScreenRecording() -> Bool {
        if !screenDenied, CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() { return true }
        error = Self.allowScreen+"."
        showScreenHelp(openSettings:true)
        updateStatus()
        return false
    }

    func beginCountdown(at now:Double = CACurrentMediaTime()) {
        guard !recorder.recording, !recorder.finishing, !framing.blank, countdown == nil else { return }
        startMicIfWanted()
        if !canRecord {
            guard canStartForRecording else { return }
            guard askForScreenRecording() else { return }
            recordWhenLive = true
            if previewOnlySession { previewOnlySession = false } else { startSharing() }
            if live && stream != nil { recordWhenLive = false } else { syncFrameRecorder(); return }
        }
        guard canRecord else { return }
        dashboard.dismiss(); videoPlayer.close()
        countdown = now
        // The echo canceller may learn the room already while the numbers count.
        if !synthetic { mixer.begin(at:now) }
        if classroomOn && obsVisible { classroom.recordingStarts() }
        stepCountdown(now)
        syncFrameRecorder()
    }
    func cancelCountdown() {
        countdown = nil; recUntil = 0; recordWhenLive = false
        countdownPanel?.orderOut(nil)
        stopCaptureIfUnused()
        syncFrameRecorder()
    }
    /// Every tick while counting or showing REC.
    func stepCountdown(_ now:Double) {
        guard let start = countdown else {
            if recUntil > 0 {
                if now >= recUntil { recUntil = 0; countdownPanel?.orderOut(nil) }
                else { showCountdown("REC",fraction:1-(recUntil-now)/Self.recLength,red:true) }
            }
            return
        }
        let t = now-start
        if t >= Self.countdownLength {
            countdown = nil
            startClip()
            if recorder.recording { recordStartedAt = now; recUntil = now+Self.recLength; showCountdown("REC",fraction:0,red:true) }
            else { countdownPanel?.orderOut(nil) }
            syncFrameRecorder()
            return
        }
        let n = Int(Self.countdownLength-t.rounded(.down))
        showCountdown("\(n)",fraction:t-t.rounded(.down),red:false)
    }
    /// What would be missing from the recording, said during the countdown while there is time to stop or switch it on.
    var countdownWarning: String {
        let status = AVCaptureDevice.authorizationStatus(for:.audio)
        let refused = status == .denied || status == .restricted
        let quiet = micWanted && !micMuted ? "Microphone is silent" : refused ? "Microphone is off (allow it in System Settings)" : "Microphone is off"
        let off: [String] = (cameraFeeding ? [] : ["Camera is off"])+(micFeeding ? [] : [quiet])
        return off.isEmpty ? "" : off.joined(separator:"  ·  ")+"\nPress ✕ to stop, or switch it on now"
    }
    private func showCountdown(_ text:String,fraction:Double,red:Bool) {
        guard let crop = guide.screenCrop else { countdownPanel?.orderOut(nil); return }
        if countdownPanel == nil {
            let p = Laser.overlay(crop,level:NSWindow.Level.floating.rawValue)
            p.title = "MangoFrame countdown"
            let v = NSView(frame:CGRect(origin:.zero,size:crop.size))
            v.wantsLayer = true
            let l = CATextLayer()
            l.alignmentMode = .center
            l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.55; l.shadowRadius = 10; l.shadowOffset = .zero
            v.layer?.addSublayer(l)
            let note = CATextLayer()
            note.alignmentMode = .center; note.isWrapped = true
            note.shadowColor = NSColor.black.cgColor; note.shadowOpacity = 0.9; note.shadowRadius = 5; note.shadowOffset = .zero
            v.layer?.addSublayer(note)
            countdownNote = note
            p.contentView = v
            countdownPanel = p
            countdownText = l
        }
        guard let p = countdownPanel, let l = countdownText else { return }
        if p.frame != crop { p.setFrame(crop,display:false) }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let size = min(crop.height*(red ? 0.24 : 0.42),crop.width*(red ? 0.36 : 0.8)).rounded()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.contentsScale = p.backingScaleFactor
        l.string = text
        l.font = NSFont.systemFont(ofSize:size,weight:.heavy)
        l.fontSize = size
        l.foregroundColor = (red ? NSColor(srgbRed:1,green:0.23,blue:0.18,alpha:1) : NSColor(srgbRed:1,green:0.78,blue:0.30,alpha:1)).cgColor
        l.transform = CATransform3DIdentity
        l.anchorPoint = CGPoint(x:0.5,y:0.5)
        l.bounds = CGRect(x:0,y:0,width:crop.width,height:size*1.25)
        l.position = CGPoint(x:crop.width/2,y:crop.height/2)
        // Each number arrives a little large and settles, then fades before the next.
        let f = CGFloat(min(1,max(0,fraction)))
        let scale = still ? 1 : 1+0.18*(1-f)*(1-f)
        l.transform = CATransform3DMakeScale(scale,scale,1)
        if let note = countdownNote {
            let words = red ? "" : countdownWarning, high = min(crop.height*0.052,crop.width*0.062).rounded()
            note.contentsScale = p.backingScaleFactor
            note.string = words; note.isHidden = words.isEmpty
            note.font = NSFont.systemFont(ofSize:high,weight:.bold); note.fontSize = high
            note.foregroundColor = NSColor(srgbRed:1,green:0.36,blue:0.30,alpha:1).cgColor
            note.frame = CGRect(x:0,y:crop.height*0.13,width:crop.width,height:high*2.6)
        }
        l.opacity = Float(red ? (f < 0.7 ? 1 : (1-f)/0.3) : (f < 0.75 ? 0.92 : 0.92*(1-f)/0.25))
        CATransaction.commit()
        if !p.isVisible { present(p,isolated:isolated) }
    }
}
