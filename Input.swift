import AppKit
import ScreenCaptureKit
import ApplicationServices
import CoreMedia

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value }
    var identity: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "id-\(displayID)" }
        return CFUUIDCreateString(nil,uuid) as String
    }
    // Use the active macOS mode, not the Retina backing store or panel maximum.
    var pixels: CGSize {
        if let mode = CGDisplayCopyDisplayMode(displayID), mode.width > 0, mode.height > 0 {
            return CGSize(width:mode.width,height:mode.height)
        }
        return frame.size
    }
    /// All the pixels macOS draws in this mode: twice as many across on a Retina screen. This is what is captured.
    var retinaPixels: CGSize {
        guard let mode = CGDisplayCopyDisplayMode(displayID), mode.pixelWidth > mode.width, mode.pixelHeight > mode.height else { return pixels }
        return CGSize(width:mode.pixelWidth,height:mode.pixelHeight)
    }
    var rasterLabel: String { "\(Int(pixels.width)) × \(Int(pixels.height))" }
    var quartzFrame: CGRect { CGDisplayBounds(displayID) }
    var screenLabel: String { "\(localizedName)  ·  \(Int(pixels.width)) × \(Int(pixels.height))  [\(displayID)]" }
}

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSLock()
    private var pending: Frame?
    private var stream: SCStream?
    private var cancelled = false
    private(set) var filteredSource: CGDirectDisplayID?
    // Same fail-closed application filter for the live stream and metadata-only test.
    static func filter(_ display:SCDisplay, _ content:SCShareableContent) throws -> SCContentFilter {
        let excluded = content.applications.filter { $0.processID == getpid() || $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        guard excluded.contains(where:{ $0.processID == getpid() }) else { throw Failure("Cannot verify self-exclusion. Capture stopped.") }
        let filter = SCContentFilter(display:display,excludingApplications:excluded,exceptingWindows:[])
        if #available(macOS 15.2, *) {
            guard !filter.includedApplications.contains(where: { $0.processID == getpid() }),
                  !filter.includedWindows.contains(where: { $0.owningApplication?.processID == getpid() }) else {
                throw Failure("App windows still in filter. Capture stopped.")
            }
        }
        return filter
    }
    private let queue = DispatchQueue(label:"lecture.capture",qos:.userInteractive)
    var errorHandler: ((String)->Void)?
    /// What the Mac plays, without MangoFrame's own sound: mono at 48 kHz, with the host time of its first sample.
    var soundHandler: (([Float],Double)->Void)?
    private let soundQueue = DispatchQueue(label:"lecture.sound",qos:.userInitiated)
    func take() -> Frame? {
        lock.lock(); defer { lock.unlock() }
        let f = pending
        pending = nil
        return f
    }
    private var config: SCStreamConfiguration?, paced = 0
    /// More or fewer pictures a second from now on.
    func pace(_ fps:Int) {
        guard let stream, let config, paced != 0, fps != paced else { return }
        paced = fps; config.minimumFrameInterval = CMTime(value:1,timescale:Int32(fps))
        stream.updateConfiguration(config) { _ in }
    }
    @MainActor func begin(id: CGDirectDisplayID, identity: String, size: CGSize, fps: Int32) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
        guard !cancelled else { return }
        guard NSScreen.screens.contains(where: { $0.identity == identity && $0.displayID == id && $0.retinaPixels == size }),
              let display = content.displays.first(where:{ $0.displayID == id }),
              CGDisplayIsInMirrorSet(id) == 0 else { throw Failure("Source changed or mirrored. Check Displays.") }
        let filter = try Self.filter(display,content)
        let config = SCStreamConfiguration()
        self.config = config; paced = Int(fps)
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.captureResolution = .best
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value:1,timescale:fps)
        // The renderer, the pending slot and the GPU can each hold a frame.
        config.queueDepth = 5
        // The output draws an ordinary arrow itself, so the pointers for moving and resizing are never recorded.
        config.showsCursor = false
        config.capturesAudio = soundHandler != nil
        config.sampleRate = 48_000; config.channelCount = 2; config.excludesCurrentProcessAudio = true
        func open() async throws -> SCStream {
            let s = SCStream(filter:filter,configuration:config,delegate:self)
            try s.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)
            if config.capturesAudio { try s.addStreamOutput(self,type:.audio,sampleHandlerQueue:soundQueue) }
            stream = s
            try await s.startCapture()
            return s
        }
        let s: SCStream
        do { s = try await open() }
        catch {
            // The picture must not depend on the sound.
            guard config.capturesAudio, (error as? SCStreamError)?.code != .userDeclined, !cancelled else { throw error }
            NSLog("Capture with sound: %@",error.localizedDescription)
            config.capturesAudio = false
            s = try await open()
        }
        if cancelled { try? await s.stopCapture() } else { filteredSource = id }
    }
    func stop() {
        dispatchPrecondition(condition:.onQueue(.main))
        filteredSource = nil
        cancelled = true
        let old = stream
        stream = nil
        old?.stopCapture(completionHandler:{ _ in })
    }
    private func hear(_ b:CMSampleBuffer) {
        guard let soundHandler, b.isValid, let kind = b.formatDescription?.audioStreamBasicDescription,
              kind.mFormatID == kAudioFormatLinearPCM, kind.mFormatFlags & kAudioFormatFlagIsFloat != 0, kind.mBitsPerChannel == 32 else { return }
        let apart = kind.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0, n = b.numSamples, channels = max(1,Int(kind.mChannelsPerFrame))
        guard n > 0 else { return }
        var out = [Float](repeating:0,count:n)
        try? b.withAudioBufferList { list,_ in
            let k = 1/Float(channels)
            if apart {
                for c in list {
                    guard let p = c.mData?.assumingMemoryBound(to:Float.self) else { continue }
                    for i in 0..<min(n,Int(c.mDataByteSize)/4) { out[i] += p[i]*k }
                }
            } else if let c = list.first, let p = c.mData?.assumingMemoryBound(to:Float.self) {
                for i in 0..<min(n,Int(c.mDataByteSize)/4/channels) { for j in 0..<channels { out[i] += p[i*channels+j]*k } }
            }
        }
        soundHandler(out,b.presentationTimeStamp.seconds)
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.errorHandler?(error.localizedDescription) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { hear(sampleBuffer); return }
        guard type == .screen, sampleBuffer.isValid,
              let data = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let status = data.first?[.status] as? Int,
              let state = SCFrameStatus(rawValue:status) else { return }
        if state == .blank || state == .stopped || state == .suspended {
            DispatchQueue.main.async { [weak self] in
                self?.errorHandler?("Display stopped or went blank. Restart sharing when ready.")
            }
            return
        }
        guard state == .complete, let buffer = sampleBuffer.imageBuffer else { return }
        lock.lock()
        pending = Frame(buffer:buffer,time:CACurrentMediaTime(),pattern:false)
        lock.unlock()
    }
}
struct Failure: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

// No key events or editor text. The frontmost process is queried only when explicitly enabled.
enum CaretReader {
    /// Whether the focused element is a text that can be edited, or nil when it cannot be told.
    static func editing(pid: pid_t) -> Bool? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.1)
        var item: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXFocusedUIElementAttribute as CFString,&item) == .success, let item,
              CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        let e = item as! AXUIElement
        AXUIElementSetMessagingTimeout(e,0.1)
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,kAXRoleAttribute as CFString,&role) == .success, let name = role as? String else { return nil }
        guard [kAXTextAreaRole,kAXTextFieldRole,kAXComboBoxRole].contains(name) else { return false }
        var can = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(e,kAXValueAttribute as CFString,&can) != .success || can.boolValue
    }
    static func read(pid: pid_t, display: CGRect, size: CGSize, trusted: Bool) -> Caret? {
        guard trusted, pid != getpid() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.07)
        func attribute(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e,key as CFString,&result) == .success else { return nil }
            return result
        }
        guard let item = attribute(app,kAXFocusedUIElementAttribute),
              CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        let e = item as! AXUIElement
        AXUIElementSetMessagingTimeout(e,0.07)
        guard let role = attribute(e,kAXRoleAttribute) as? String,
              [kAXTextAreaRole,kAXTextFieldRole,kAXComboBoxRole].contains(role),
              attribute(e,kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let selected = attribute(e,kAXSelectedTextRangeAttribute), CFGetTypeID(selected) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(selected as! AXValue,.cfRange,&range),range.length == 0,range.location >= 0 else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(e,kAXBoundsForRangeParameterizedAttribute as CFString,selected,&result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(result as! AXValue,.cgRect,&rect), rect.height > 0, rect.height < 150,
              display.contains(CGPoint(x:rect.midX,y:rect.midY)) else { return nil }
        let relative = rect.offsetBy(dx:-display.minX,dy:-display.minY)
        return Caret(box:pixelCrop(relative,source:display.size,pixels:size),index:range.location,pid:pid)
    }
}
