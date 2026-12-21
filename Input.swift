import AppKit
import ScreenCaptureKit
import ApplicationServices
import CoreMedia

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value }
    // The UUID lookup is comparatively slow and used several times per tick.
    // Main thread only. Cleared whenever the display configuration changes.
    private static var identities = [CGDirectDisplayID:String]()
    static func forgetIdentities() { identities.removeAll() }
    var identity: String {
        let id = displayID
        if let known = Self.identities[id] { return known }
        let value = lookUpIdentity()
        Self.identities[id] = value
        return value
    }
    func lookUpIdentity() -> String {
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
    func take() -> Frame? {
        lock.lock(); defer { lock.unlock() }
        let f = pending
        pending = nil
        return f
    }
    @MainActor func begin(id: CGDirectDisplayID, identity: String, size: CGSize, fps: Int32) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
        guard !cancelled else { return }
        guard NSScreen.screens.contains(where: { $0.identity == identity && $0.displayID == id && $0.pixels == size }),
              let display = content.displays.first(where:{ $0.displayID == id }),
              CGDisplayIsInMirrorSet(id) == 0 else { throw Failure("Source changed or mirrored. Check Displays.") }
        let filter = try Self.filter(display,content)
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.captureResolution = .best
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value:1,timescale:fps)
        // The renderer, the pending slot and the GPU can each hold a frame.
        config.queueDepth = 5
        config.showsCursor = true
        config.capturesAudio = false
        let s = SCStream(filter:filter,configuration:config,delegate:self)
        try s.addStreamOutput(self,type:.screen,sampleHandlerQueue:queue)
        stream = s
        try await s.startCapture()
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
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.errorHandler?(error.localizedDescription) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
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
