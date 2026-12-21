import AppKit
import AVFoundation

/// A local, on-screen camera picture beside the crop frame. It is one of the app's own
/// windows, so it is excluded from the capture, the projector output and the movie.
final class CameraFeed {
    final class View: NSView {
        init(_ session:AVCaptureSession) {
            super.init(frame:CGRect(x:0,y:0,width:320,height:180))
            let picture = AVCaptureVideoPreviewLayer(session:session)
            picture.videoGravity = .resizeAspectFill
            picture.backgroundColor = NSColor.black.cgColor
            layer = picture
            wantsLayer = true
        }
        required init?(coder:NSCoder) { fatalError() }
    }
    let device: AVCaptureDevice
    let view: NSView
    let size: CGSize
    private let session = AVCaptureSession()
    private let format: AVCaptureDevice.Format
    private let queue = DispatchQueue(label:"lecture.camera",qos:.userInitiated)

    /// Most pixels first, then the highest frame rate.
    static func best(_ modes:[(width:Int,height:Int,fps:Double)]) -> Int? {
        modes.indices.max { a,b in
            let x = modes[a], y = modes[b]
            return (x.width*x.height,x.fps) < (y.width*y.height,y.fps)
        }
    }
    init(_ device:AVCaptureDevice) throws {
        let modes = device.formats.map { f -> (width:Int,height:Int,fps:Double) in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return (Int(d.width),Int(d.height),f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
        }
        guard let i = Self.best(modes) else { throw Failure("This camera offers no video format.") }
        self.device = device
        format = device.formats[i]
        size = CGSize(width:modes[i].width,height:modes[i].height)
        let input = try AVCaptureDeviceInput(device:device)
        guard session.canAddInput(input) else { throw Failure("This camera is unavailable.") }
        session.addInput(input)
        view = View(session)
    }
    func start(_ failed:@escaping (Error)->Void) {
        queue.async { [self] in
            do {
                // Hold the lock through startRunning, or the session may replace the format.
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.activeFormat = format
                session.startRunning()
                guard session.isRunning else { throw Failure("The camera did not start.") }
            } catch { DispatchQueue.main.async { failed(error) } }
        }
    }
    func stop() { queue.async { [session] in session.stopRunning() } }

    /// Full crop height, left edge glued to the frame's right edge. A narrow gap shows the
    /// middle of the picture. With no usable gap, a portrait strip sits inside that edge.
    static func frame(crop:CGRect,screen:CGRect,aspect:CGFloat) -> CGRect {
        let full = crop.height*(aspect.isFinite && aspect > 0 ? aspect : 16.0/9)
        let room = max(0,screen.maxX-crop.maxX)
        if room >= min(full,crop.height*0.35) {
            return CGRect(x:crop.maxX,y:crop.minY,width:min(full,room),height:crop.height)
        }
        let width = min(full,crop.height*9/16,crop.width)
        return CGRect(x:crop.maxX-width,y:crop.minY,width:width,height:crop.height)
    }
}

extension App {
    func setCamera(_ on:Bool,note:String? = nil) {
        camera?.stop()
        camera = nil
        guide.setCamera(nil)
        cameraWanted = on
        cameraNote = note
        dirty = true
        defer { dashboard.refresh() }
        guard on else { return }
        guard let device = AVCaptureDevice.default(for:.video) else {
            cameraWanted = false; cameraNote = "No camera found. Connect one and try again."; return
        }
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized: openCamera(device)
        case .notDetermined:
            cameraNote = "Waiting for camera permission…"
            AVCaptureDevice.requestAccess(for:.video) { allowed in
                DispatchQueue.main.async {
                    guard self.cameraWanted, self.camera == nil else { return }
                    if allowed { self.openCamera(device); self.dashboard.refresh() }
                    else { self.setCamera(false,note:Self.cameraDenied) }
                }
            }
        default: cameraWanted = false; cameraNote = Self.cameraDenied
        }
    }
    static let cameraDenied = "Allow MangoFrame in System Settings → Privacy & Security → Camera."
    private func openCamera(_ device:AVCaptureDevice) {
        do {
            let feed = try CameraFeed(device)
            camera = feed
            guide.setCamera(feed.view,aspect:feed.size.width/feed.size.height)
            cameraNote = "Camera \(Int(feed.size.width)) × \(Int(feed.size.height)) · on this screen only, not in the output or recording"
            feed.start { [weak self,weak feed] error in
                guard let self, let feed, self.camera === feed else { return }
                self.setCamera(false,note:"Camera: "+error.localizedDescription)
            }
        } catch { cameraWanted = false; cameraNote = "Camera: "+error.localizedDescription }
        dirty = true
    }
    @objc func cameraLeft(_ n:Notification) {
        DispatchQueue.main.async {
            guard let gone = n.object as? AVCaptureDevice, self.camera?.device.uniqueID == gone.uniqueID else { return }
            self.setCamera(false,note:"Camera disconnected.")
        }
    }
}
