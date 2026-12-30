import AppKit
import ScreenCaptureKit

/// The three lights beside ☰. They show for the first half minute; then they slide to the left into it, and come out again
/// while the mouse is there.
final class LightsBox: NSView {
    let row: NSStackView
    private var wide: NSLayoutConstraint!
    /// How far they are out, from 0 to 1.
    var share: CGFloat = 1 { didSet { if share != oldValue { sync() } } }
    init(_ views:[NSView]) {
        row = NSStackView(views:views)
        super.init(frame:.zero)
        wantsLayer = true; layer?.masksToBounds = true
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false; translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        wide = widthAnchor.constraint(equalToConstant:0)
        NSLayoutConstraint.activate([row.trailingAnchor.constraint(equalTo:trailingAnchor),row.topAnchor.constraint(equalTo:topAnchor),row.bottomAnchor.constraint(equalTo:bottomAnchor),wide])
        sync()
    }
    required init?(coder:NSCoder) { nil }
    func sync() {
        let w = (row.fittingSize.width*share).rounded()
        if wide.constant != w { wide.constant = w }
        alphaValue = min(1,share*1.4)
        if isHidden != (share == 0) { isHidden = share == 0 }
    }
}

/// A thin light line between two groups of the icon bar.
final class BarLine: NSView {
    private let line = CALayer(), across: Bool
    /// `across`: lying, in an upright bar.
    init(across:Bool) {
        self.across = across
        super.init(frame:.zero)
        wantsLayer = true; line.backgroundColor = NSColor(white:0.86,alpha:0.38).cgColor; layer?.addSublayer(line)
        translatesAutoresizingMaskIntoConstraints = false
        (across ? heightAnchor : widthAnchor).constraint(equalToConstant:1).isActive = true
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        line.frame = across ? bounds.insetBy(dx:bounds.width*0.12,dy:0) : bounds.insetBy(dx:0,dy:bounds.height*0.12)
        CATransaction.commit()
    }
}

/// The frame as a picture in an ordinary window. macOS itself takes it into the Dock and out again, as it does every window.
final class DockWindow: NSWindow {
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    static func make(_ r:CGRect,_ picture:CGImage?) -> DockWindow {
        let w = DockWindow(contentRect:r,styleMask:[.titled,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.title = "MangoFrame"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
        for b in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.animationBehavior = .none; w.backgroundColor = NSColor(white:0.10,alpha:1)
        let v = NSView(frame:CGRect(origin:.zero,size:r.size)); v.wantsLayer = true
        v.layer?.contents = picture; v.layer?.contentsGravity = .resizeAspectFill
        v.layer?.borderWidth = 1; v.layer?.borderColor = App.accent.cgColor
        w.contentView = v; w.setFrame(r,display:true)
        return w
    }
}

/// One × for everything that can be closed: the same size everywhere.
extension App {
    static func closeMark() -> NSImage? {
        NSImage(systemSymbolName:"xmark",accessibilityDescription:"Close")?.withSymbolConfiguration(.init(pointSize:(9.5*uiScale).rounded(),weight:.semibold))
    }
    static func dressClose(_ b:NSButton) { b.title = ""; b.imagePosition = .imageOnly; b.image = closeMark(); b.contentTintColor = NSColor(white:1,alpha:0.92) }
}

extension App: NSWindowDelegate {
    // MARK: the three lights
    static let lightsTime = 0.42
    static var lightsFirst = 30.0
    func stepLights(_ now:Double,mouse:CGPoint) {
        guard guide.visible, let p = guide.topPanel else { return }
        if lights.since == nil { lights.since = now }
        if p.frame.insetBy(dx:-5,dy:-5).contains(mouse), !laser.drawing { lights.over = now }
        let want = now-(lights.since ?? now) < Self.lightsFirst || now-lights.over < 0.6
        if want != lights.want { lights.want = want; lights.from = lightsBox.share; lights.at = now }
        let u = CGFloat(min(1,max(0,(now-lights.at)/Self.lightsTime))), e = u*u*(3-2*u), share = lights.from+((lights.want ? 1 : 0)-lights.from)*e
        guard abs(share-lightsBox.share) > 1e-6 else { return }
        lightsBox.share = share; guide.refreshBar(); dirty = true; pace()
    }
    var lightsMove: Bool { lightsBox.share != (lights.want ? 1 : 0) }

    // MARK: into the Dock
    /// What is on the screen inside the frame, with everything of MangoFrame's own.
    private func frameAsSeen(_ crop:CGRect) async -> CGImage? {
        guard screenAllowed, let s = source, let content = try? await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true),
              let display = content.displays.first(where:{ $0.displayID == s.displayID }) else { return nil }
        let config = SCStreamConfiguration(), k = s.backingScaleFactor
        config.sourceRect = CGRect(x:crop.minX-s.frame.minX,y:s.frame.maxY-crop.maxY,width:crop.width,height:crop.height)
        config.width = Int(crop.width*k); config.height = Int(crop.height*k); config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(display:display,excludingWindows:[]),configuration:config)
    }
    func goToDock() {
        guard !docking, let crop = guide.screenCrop else { minimize(true,quietly:true); return }
        docking = true
        Task { @MainActor in
            let picture = await frameAsSeen(crop)
            docking = false
            guard !minimized, !recorder.recording, countdown == nil else { return }
            dockWindow?.orderOut(nil)
            let w = DockWindow.make(crop,picture); w.delegate = self; dockWindow = w
            w.orderFrontRegardless()
            minimize(true,quietly:true)
            try? await Task.sleep(nanoseconds:40_000_000)
            w.miniaturize(nil)
            // Where macOS does not take it, it must not stay in the way; the menu bar's icon is there in any case.
            try? await Task.sleep(nanoseconds:1_500_000_000)
            if dockWindow === w, minimized, !w.isMiniaturized { w.orderOut(nil) }
        }
    }
    func comeFromDock() {
        guard let w = dockWindow, w.isMiniaturized else { minimize(false,quietly:true); dockWindow?.orderOut(nil); dockWindow = nil; return }
        w.deminiaturize(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [weak self] in if let self, self.dockWindow === w { self.cameBack(w) } }
    }
    private func cameBack(_ w:DockWindow) {
        guard dockWindow === w else { return }
        dockWindow = nil
        minimize(false,quietly:true)
        // The frame is there again before its picture goes.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08) { w.orderOut(nil) }
    }
    func windowDidDeminiaturize(_ notification:Notification) { if let w = notification.object as? DockWindow { cameBack(w) } }
}
