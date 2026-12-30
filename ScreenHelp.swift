import AppKit
import ScreenCaptureKit

/// MangoFrame's own icon, to be dragged into the list in System Settings.
final class DragIcon: NSView, NSDraggingSource {
    private let image = NSWorkspace.shared.icon(forFile:Bundle.main.bundlePath)
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }
    override func draw(_ dirty:NSRect) { image.draw(in:bounds) }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext) -> NSDragOperation { [.copy,.link,.generic] }
    override func mouseDragged(with event:NSEvent) {
        let item = NSDraggingItem(pasteboardWriter:Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds,contents:image)
        beginDraggingSession(with:[item],event:event,source:self)
    }
}

/// A short guide beside System Settings for the one permission MangoFrame cannot do without. It stays in front while
/// the user is in Settings, and goes by itself once the permission is there.
final class ScreenHelp: NSObject {
    private(set) var panel: NSPanel?
    var shown: Bool { panel?.isVisible == true }
    private var settings: (()->Void)?, reopen: (()->Void)?
    /// `stale`: the switch is on, but it belongs to an earlier copy, so macOS refuses.
    static func steps(stale:Bool) -> [String] {
        stale ? ["In the list, select MangoFrame and click −. It belongs to an earlier copy.","Drag the icon above into the list and switch it on.","Click Reopen below."]
              : ["In the list, switch on MangoFrame.","Not in the list? Drag the icon above into it.","Click Reopen below."]
    }
    func show(on screen:NSScreen,stale:Bool,isolated:Bool,settings:@escaping ()->Void,reopen:@escaping ()->Void) {
        self.settings = settings; self.reopen = reopen
        panel?.orderOut(nil)
        let w: CGFloat = 330, h: CGFloat = 316
        let area = screen.visibleFrame
        let frame = CGRect(x:area.maxX-w-24,y:area.midY-h/2,width:w,height:h)
        let p = Laser.overlay(isolated ? frame.offsetBy(dx:20_000,dy:0) : frame,level:NSWindow.Level.floating.rawValue+3)
        p.title = "MangoFrame screen recording help"
        p.ignoresMouseEvents = false; p.isMovable = true; p.isMovableByWindowBackground = true
        p.appearance = NSAppearance(named:.darkAqua)
        let v = NSView(frame:CGRect(x:0,y:0,width:w,height:h))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white:0.08,alpha:0.97).cgColor; v.layer?.cornerRadius = 14
        v.layer?.borderColor = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:0.8).cgColor; v.layer?.borderWidth = 1.5
        func label(_ s:String,_ size:CGFloat,_ weight:NSFont.Weight,_ r:CGRect,center:Bool = false) {
            let l = NSTextField(wrappingLabelWithString:s)
            l.font = .systemFont(ofSize:size,weight:weight); l.textColor = NSColor(white:0.96,alpha:1)
            l.alignment = center ? .center : .left; l.frame = r; l.isSelectable = false
            v.addSubview(l)
        }
        label("Allow screen recording",17,.semibold,CGRect(x:16,y:h-42,width:w-32,height:24),center:true)
        label("MangoFrame needs it to show and record your screen. Once is enough.",12,.regular,CGRect(x:20,y:h-78,width:w-40,height:32),center:true)
        let icon = DragIcon(frame:CGRect(x:w/2-32,y:h-150,width:64,height:64))
        icon.toolTip = "Drag into the list"; icon.setAccessibilityLabel("MangoFrame, to drag into the list")
        v.addSubview(icon)
        for (i,s) in Self.steps(stale:stale).enumerated() {
            label("\(i+1).",13,.semibold,CGRect(x:20,y:h-190-CGFloat(i)*34,width:20,height:18))
            label(s,13,.regular,CGRect(x:40,y:h-206-CGFloat(i)*34,width:w-60,height:34))
        }
        let slot = (w-32)/3
        for (i,(title,action)) in [("Settings",#selector(openSettings)),("Reopen",#selector(openAgain)),("Later",#selector(later))].enumerated() {
            let b = NSButton(title:title,target:self,action:action)
            b.bezelStyle = .rounded; b.frame = CGRect(x:16+CGFloat(i)*slot,y:12,width:slot-4,height:30)
            v.addSubview(b)
        }
        p.contentView = v
        panel = p
        present(p,isolated:isolated)
    }
    func close() { panel?.orderOut(nil); panel = nil }
    @objc private func openSettings() { settings?() }
    @objc private func openAgain() { reopen?() }
    @objc private func later() { close() }
}

extension App {
    /// Asks macOS to list MangoFrame, then shows the guide; a click on Record or Share also opens the right page.
    func showScreenHelp(openSettings:Bool) {
        guard !synthetic, let screen = source ?? NSScreen.main else { return }
        let stale = screenDenied && CGPreflightScreenCaptureAccess()
        if !stale { _ = CGRequestScreenCaptureAccess() }
        if openSettings { openPrivacyPane(110) }
        screenHelp.show(on:screen,stale:stale,isolated:isolated,settings:{ [weak self] in self?.openPrivacyPane(110) },
                        reopen:{ [weak self] in self?.reopenApp() })
        updateStatus()
    }
    /// At the first start of a version without the permission; later only when it is needed.
    func offerScreenHelp() {
        guard !synthetic, !CGPreflightScreenCaptureAccess() else { return }
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        guard UserDefaults.standard.string(forKey:"ScreenHelpFor") != version else { return }
        UserDefaults.standard.set(version,forKey:"ScreenHelpFor")
        showScreenHelp(openSettings:false)
    }
    /// macOS gives the permission only to a freshly started copy.
    func reopenApp() {
        guard !synthetic, !recorder.recording, !recorder.finishing else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at:Bundle.main.bundleURL,configuration:config) { next,problem in
            DispatchQueue.main.async {
                if let next, next.processIdentifier != getpid() { self.quitAgreed = true; NSApp.terminate(nil) }
                else { self.report(problem?.localizedDescription ?? "Reopen MangoFrame from Finder.") }
            }
        }
    }
}
