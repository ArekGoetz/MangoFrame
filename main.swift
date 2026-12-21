import AppKit
import MetalKit
import ApplicationServices
import AVFoundation

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let checking = CommandLine.arguments.contains("--check-panel")
    let verifying = CommandLine.arguments.contains("--verify")
    let frameCheck = CommandLine.arguments.contains("--frame-check")
    var isolated: Bool { (checking || verifying || frameCheck) && CommandLine.arguments.contains("--isolated") }
    var plan = OutputPlan()
    let guide = CropGuide()
    let dashboard = Dashboard()
    let recorder = ClipWriter()
    var fps = 30
    var quitAfterSave = false
    var lastCapture:CVPixelBuffer?
    var clipNote = ""
    var camera: CameraFeed?
    var cameraWanted = false
    var cameraNote: String?
    let quitMenu = NSMenu()
    var syntheticGuideVerified = false
    var previousOBS: CGRect?
    var renderingOBS = false
    var obsVisible: Bool { renderingOBS && output?.isVisible == true }
    func position(_ rect:CGRect) -> CGRect {
        guard isolated else { return rect }
        let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        return rect.offsetBy(dx:right+1024-(source?.frame.minX ?? 0),dy:0)
    }
    let keys = Hotkeys()
    var gpu: Renderer!
    var output: NSWindow!
    var preview: NSPanel!
    var audience: Surface!
    var monitor: Surface!
    var controls: NSStackView!
    var previewMessage: NSTextField?
    var padHeight: NSLayoutConstraint!
    var lastInteraction = CACurrentMediaTime()
    var dimmed = false
    var status: NSStatusItem!
    var route: Route!
    var source: NSScreen? { NSScreen.screens.first { $0.identity == route.source } }
    var mirrors:Set<String> { Set(NSScreen.screens.filter { CGDisplayIsInMirrorSet($0.displayID) != 0 }.map(\.identity)) }
    var destination: NSScreen? { isolated ? nil : NSScreen.screens.first { $0.identity == route.activeProjector && $0.identity != route.source } }
    var matchDisplay: NSScreen? {
        if let destination { return destination }
        let mirrored = mirrors
        guard !isolated, !mirrored.contains(route.source) else { return nil }
        let external = NSScreen.screens.filter { $0.identity != route.source && !mirrored.contains($0.identity) }
        return external.first { $0.identity == route.projector || $0.identity == route.preferred } ?? external.first
    }
    var framing: Framing!
    var previewSize = PreviewSize.small
    var showPreview = false
    var resolution: Resolution = .hd
    var manualDraft: CGRect?
    var guideSettle: (from:CGRect, to:CGRect, start:Double)?
    var previewOnlySession = false
    var synthetic: Bool { checking || verifying || frameCheck }
    var sizeBadgeUntil: Double = 0
    var lastRecordingHUD = -1.0
    var gripStart: CGRect?
    let frameMenu = FrameButton()
    let frameRecord = FrameButton()
    let frameStop = FrameButton()
    let frameQuit = FrameButton()
    let frameRecordHUD = NSTextField(labelWithString: "")
    // A sleeping display ends the capture and the clip, so stay awake while capturing.
    var stream: Capture? { didSet { stayAwake(stream != nil) } }
    private(set) var awake: NSObjectProtocol?
    func stayAwake(_ on:Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleDisplaySleepDisabled],
                                                          reason:"Sharing or recording a lecture")
        } else if !on, let token = awake {
            ProcessInfo.processInfo.endActivity(token)
            awake = nil
        }
    }
    private var lastIdleTick = 0.0
    var resting: Bool {
        !synthetic && stream == nil && !dirty && !showPreview && !recorder.recording && !recorder.finishing &&
        guideSettle == nil && !guide.isDragging && !holdingPad && framing.crop == framing.target
    }
    var captureID: CGDirectDisplayID?
    var pixelSize = CGSize.zero
    var live = false
    var error: String?
    var typing = false
    var caretBusy = false
    var nextPoll = 0.0
    var caretState = "Off"
    var timer: Timer?
    var test: Verification?
    var patternFrame: Frame?
    var menuOpen = false
    var lastDrawable = CGSize.zero
    var lastState = ""
    var dirty = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { NSApp.terminate(nil); return }
        do { gpu = try Renderer() } catch {
            NSLog("Metal setup: %@",error.localizedDescription)
            NSApp.terminate(nil); return
        }
        route = Route(source:screen.identity,projector:nil,preferWindow:verifying || checking,
                      preferred:UserDefaults.standard.string(forKey:"ChosenProjector"))
        _ = route.reconcile(NSScreen.screens.map(\.identity),mirrored:mirrors)
        framing = Framing(screen.frame.size)
        setZoomSnap(screen)
        plan.viewport = OutputPlan.initialViewport(visible:screen.visibleFrame.size,scale:screen.backingScaleFactor)
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if isolated { status.isVisible = false }
        status.menu = NSMenu()
        status.menu?.delegate = self
        dashboard.owner = self
        if !checking && !verifying && !frameCheck {
            let prefs = UserDefaults.standard
            route.externalEnabled = prefs.object(forKey:"ExternalEnabled") as? Bool ?? true
            previewSize = prefs.bool(forKey:"LargePreview") ? .large:.small
            fps = prefs.integer(forKey:"FPS") == 60 ? 60:30
            framing.fine = prefs.bool(forKey:"Fine")
            framing.director = Director(prefs)
            if prefs.bool(forKey:"Cinema") { framing.change(.cinema) }
            resolution = Resolution(rawValue:prefs.integer(forKey:"OutputResolution")) ?? .hd
            framing.setCrop(resolution.crop(framing.format,source:screen.frame.size,pixels:screen.pixels,startup:true))
            quitMenu.delegate = self
            status.menu = quitMenu
        }
        if checking || verifying { showPreview = true }
        setupPreview()
        if !checking && !verifying { setupFrameControls(); sizeBadgeUntil = CACurrentMediaTime()+5 }
        layoutOutput()
        layoutPreview()
        setPattern()
        keys.callback = { [weak self] in self?.performAction($0) }
        if !checking && !verifying && !frameCheck {
            if CommandLine.arguments.contains("--reopen-setup") {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { self.keys.install(); self.revealMenu() }
            } else {
                keys.install()
            }
        }
        updateStatus()
        NotificationCenter.default.addObserver(self,selector:#selector(screensChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(cameraLeft),name:AVCaptureDevice.wasDisconnectedNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(resized),name:NSWindow.didResizeNotification,object:nil)
        if verifying {
            test = Verification()
            test?.begin(self)
        }
        if frameCheck {
            runFrameCheck()
            return
        }
        resetTimer()
        if !synthetic { recoverClips() }
        if checking {
            if #available(macOS 14.4, *) {
                Task { @MainActor in await PanelCheck(self).run() }
            } else { NSApp.terminate(nil) }
        }
    }
    static let zoomStep: CGFloat = 240
    func setZoomSnap(_ s:NSScreen) { framing.zoomSnap = Self.zoomStep*s.frame.width/s.pixels.width }
    // Moves run at the display's own rate; everything else at the chosen 30 or 60 fps.
    private(set) var tickRate = 0
    var moving: Bool { guideSettle != nil || (!framing.blank && framing.crop != framing.target) }
    static func rate(fps:Int,moving:Bool,display:Int) -> Int { moving ? max(fps,min(120,max(60,display))) : fps }
    func pace() {
        guard !synthetic, timer != nil else { return }
        if Self.rate(fps:fps,moving:moving,display:source?.maximumFramesPerSecond ?? 60) != tickRate { resetTimer() }
    }
    func resetTimer() {
        timer?.invalidate()
        tickRate = verifying || checking ? 60 : Self.rate(fps:fps,moving:moving,display:source?.maximumFramesPerSecond ?? 60)
        let t = Timer(timeInterval:1/Double(tickRate),repeats:true) { [weak self] _ in self?.tick() }
        timer = t
        RunLoop.main.add(t,forMode:.common)
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if recorder.recording || recorder.finishing {
            quitAfterSave = true
            endClip()
            return .terminateLater
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        guide.hide()
        camera?.stop()
        stream?.stop()
    }

    func setupPreview() {
        // A zero-sized initial NSPanel left the CAMetalLayer black even after resizing.
        preview = LecturePanel(contentRect:CGRect(x:0,y:0,width:480,height:270),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        preview.title = "Lecture Preview"
        preview.level = .floating
        preview.hidesOnDeactivate = false
        preview.isMovableByWindowBackground = true
        preview.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        preview.backgroundColor = .black
        preview.isReleasedWhenClosed = false
        monitor = Surface(gpu.device)
        preview.contentView = monitor
        if !synthetic {
            let msg = NSTextField(wrappingLabelWithString:"Start live preview")
            msg.textColor = .white
            msg.alignment = .center
            msg.translatesAutoresizingMaskIntoConstraints = false
            monitor.addSubview(msg)
            NSLayoutConstraint.activate([msg.centerYAnchor.constraint(equalTo:monitor.centerYAnchor),
                msg.leadingAnchor.constraint(equalTo:monitor.leadingAnchor,constant:12),
                msg.trailingAnchor.constraint(equalTo:monitor.trailingAnchor,constant:-12)])
            previewMessage = msg
        }
        controls = navigation()
        if checking || verifying { guide.row = navigation() }
        padHeight = controls.heightAnchor.constraint(equalToConstant:72)
        padHeight.isActive = true
        monitor.addSubview(controls,positioned:.above,relativeTo:nil)
        controls.layer?.zPosition = 10
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo:monitor.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo:monitor.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo:monitor.bottomAnchor)])
    }
    func navigation() -> NSStackView {
        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.spacing = 0
        controls.distribution = .fillEqually
        controls.alignment = .centerY
        controls.wantsLayer = true
        controls.translatesAutoresizingMaskIntoConstraints = false
        for a in [Action.left,.up,.down,.right,.minus,.plus] {
            let b = LecturePad(frame:.zero)
            b.title = ""
            b.target = self
            b.action = #selector(actionButton(_:))
            b.tag = a.rawValue
            b.isBordered = false
            let holdHint = a == .plus ? "hold for 3×" : a == .minus ? "hold for Fit" : "hold for the edge"
            b.toolTip = a.label + " • " + holdHint
            b.setAccessibilityHelp("Release after 450 ms to " + (a == .plus ? "zoom to 3×" : a == .minus ? "zoom to Fit" : "jump to the edge"))
            b.setAccessibilityLabel(a.label)
            controls.addArrangedSubview(b)
            b.heightAnchor.constraint(equalTo:controls.heightAnchor).isActive = true
        }
        return controls
    }
    var pads: [LecturePad] { controls.arrangedSubviews.compactMap { $0 as? LecturePad } }
    var holdingPad: Bool { (pads+guide.buttons).contains { $0.isTrackingPress } }
    func layoutPreview() {
        pads.forEach { $0.cancelPress() }
        guard let s = source, showPreview else { preview.orderOut(nil); return }
        let rect = previewSize.frame(in:s.visibleFrame,ratio:framing.format.ratio)
        placePanel(rect)
    }
    func placePanel(_ rect:CGRect) {
        outputLabel()
        let w = rect.width
        padHeight.constant = min(72,(w*0.15).rounded())
        preview.setFrame(position(rect),display:true)
        updateStatus()
        present(preview,isolated:isolated)
        lastInteraction = CACurrentMediaTime()
        dirty = true
    }
    func layoutOutput() {
        if obsVisible { previousOBS = output.frame }
        output?.orderOut(nil)
        output?.close()
        output = nil
        audience = nil
        renderingOBS = false
        dirty = true
        let full = destination
        if framing.format.isNative, !recorder.recording, !recorder.finishing,
           let matched = Format.native(pixels:matchDisplay?.pixels), matched != framing.format { framing.change(matched) }
        let mode = plan.mode(projector:full != nil)
        if let full { plan.viewport = full.pixels }
        guard mode != .previewOnly else { return }
        renderingOBS = mode == .obs
        let rect: CGRect
        if let full { rect = full.frame }
        else {
            guard let s = source ?? NSScreen.screens.first else { return }
            let work = s.visibleFrame
            let w = min(960,work.width*0.48), h = w*9/16
            if let old = previousOBS, !isolated && work.intersects(old) { rect = old }
            else { rect = position(CGRect(x:work.minX+24,y:work.maxY-h-24,width:w,height:h)) }
        }
        output = LectureWindow(contentRect:rect,styleMask:full == nil ? [.borderless,.resizable] : [.borderless],backing:.buffered,defer:false,screen:nil)
        output.title = "Lecture Output"
        output.backgroundColor = .black
        output.hasShadow = false
        output.isReleasedWhenClosed = false
        output.isMovableByWindowBackground = full == nil
        if full != nil {
            output.level = NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.mainMenuWindow))+2)
            output.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
            output.ignoresMouseEvents = true
        } else { output.minSize = CGSize(width:240,height:110) }
        audience = Surface(gpu.device)
        output.contentView = audience
        output.setFrame(rect,display:true)
        present(output,isolated:isolated)
        dirty = true
    }

    @objc func resized(_ n: Notification) { dirty = true }
    @objc func screensChanged() {
        guide.hide()
        guideSettle = nil
        let screens = NSScreen.screens
        let ok = route.reconcile(screens.map(\.identity),mirrored:mirrors)
        if !ok {
            stopSharing()
            framing.setBlank(true)
            route.projector = nil
            error = "Source disconnected. Select a source before restarting."
        } else if let s = source {
            if stream != nil && (captureID != s.displayID || pixelSize != s.pixels || CGDisplayIsInMirrorSet(s.displayID) != 0) {
                stopSharing()
                framing.setBlank(true)
                error = "Display configuration changed. Check source and restart."
            }
            if s.frame.size != framing.size { replaceSource(s) }
        }
        layoutOutput()
        layoutPreview()
        updateStatus()
        dashboard.refresh()
    }
    func replaceSource(_ s: NSScreen) {
        let blank = framing.blank, auto = framing.auto, zoom = framing.autoZoom
        let external = route.externalEnabled
        route = Route(source:s.identity,projector:route.projector,preferWindow:route.preferWindow,preferred:route.preferred)
        _ = route.reconcile(NSScreen.screens.map(\.identity),mirrored:mirrors)
        route.externalEnabled = external
        let fine = framing.fine, director = framing.director
        framing = Framing(s.frame.size,framing.format)
        framing.fine = fine; framing.director = director
        setZoomSnap(s)
        if !checking && !verifying {
            framing.setCrop(resolution.crop(framing.format,source:s.frame.size,pixels:s.pixels))
        }
        framing.setAuto(auto)
        framing.autoZoom = zoom
        framing.setBlank(blank)
        setPattern()
    }

    func setPattern() {
        guard let s = source else { return }
        patternFrame = synthetic ? pattern(s.pixels) : nil
        gpu.accept(patternFrame)
        live = false
        dirty = true
    }
    func stopSharing() {
        endClip()
        lastCapture = nil
        syntheticGuideVerified = false
        guide.hide()
        stream?.stop()
        stream = nil
        previewOnlySession = false
        outputLabel()
        typing = false
        caretState = "Off"
        gpu.accept(nil)
        live = false
        dirty = true
        framing.setAuto(framing.auto)
    }
    func report(_ message: String) {
        stopSharing()
        error = message
        outputLabel()
        setPattern()
        updateStatus()
    }
    @objc func toggleSharing() {
        if stream == nil { startSharing() }
        else if previewOnlySession { previewOnlySession = false; dirty = true }
        else { stopSharing(); setPattern() }
        updateStatus()
    }
    func startSharing(previewOnly:Bool = false) {
        guard let s = source, s.identity != route.activeProjector, !synthetic else { return }
        guard CGDisplayIsInMirrorSet(s.displayID) == 0 else { report("Switch to extended displays before sharing."); return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            report("Allow Screen Recording for MangoFrame in System Settings.")
            revealMenu()
            return
        }
        error = nil
        framing.setAuto(framing.auto)
        guide.hide()
        let next = Capture()
        captureID = s.displayID
        pixelSize = s.pixels
        stream = next
        previewOnlySession = previewOnly
        outputLabel()
        gpu.accept(nil)
        patternFrame = nil
        dirty = true
        next.errorHandler = { [weak self,weak next] reason in
            guard let self, self.stream === next, next != nil else { return }
            self.report(reason)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self,weak next] in
            guard let self, let next, self.stream === next, !self.live else { return }
            self.report("No video frames arrived. Check Screen Recording and the source display.")
            self.revealMenu()
        }
        let id = s.displayID, name = s.identity, pixels = s.pixels
        Task { @MainActor in
            do {
                try await next.begin(id:id,identity:name,size:pixels,fps:Int32(self.fps))
                if self.stream === next { self.dirty = true }
            }
            catch { if self.stream === next { self.report(error.localizedDescription); self.revealMenu() } }
        }
    }

    @objc func actionButton(_ sender: LecturePad) {
        if sender.isEnabled, let a = Action(rawValue:sender.tag) { performAction(a,held:sender.longRelease) }
    }
    func performAction(_ a: Action,held:Bool = false) {
        if guide.isDragging && a != .blank { return }
        switch a {
        case .left,.up,.down,.right,.minus,.plus:
            guard let step = a.step, framing.move(step,at:CACurrentMediaTime(),held:held) else { return }
            lastInteraction = CACurrentMediaTime()
        case .reset: framing.reset()
        case .auto: framing.setAuto(!framing.auto)
        case .preview:
            showPreview.toggle()
            layoutPreview()
            if !synthetic {
                if showPreview, stream == nil { startSharing(previewOnly:true) }
                else if !showPreview, previewOnlySession, !recorder.recording && !recorder.finishing { stopSharing() }
            }
        case .zoom: framing.autoZoom.toggle(); framing.setAuto(framing.auto)
        case .blank:
            framing.setBlank(!framing.blank)
            if stream != nil && framing.blank { gpu.accept(nil); lastCapture = nil; _ = stream?.take() }
        }
        dirty = true
        updateStatus()
        if a == .blank || (held && a.step?.isZoom == false) { draw(CACurrentMediaTime()) }
        pace()
    }
    func refreshControls() {
        for button in pads + guide.buttons {
            guard let step = Action(rawValue:button.tag)?.step else { continue }
            let allowed = framing.canMove(step)
            if button.isEnabled != allowed {
                if !allowed { button.cancelPress() }
                button.isEnabled = allowed
                button.needsDisplay = true
            }
        }
    }
    func updateStatus() {
        refreshControls()
        syncFrameRecorder()
        let words = Self.statusWords(recording:recorder.recording,paused:recorder.paused,saving:recorder.finishing,live:live,
                                     starting:stream != nil && !live,previewOnly:previewOnlySession,blank:framing.blank,problem:error != nil)
        let state = words+(framing.auto ? "A" : "M")
        if state != lastState {
            status.button?.title = "▣ "+words
            lastState = state
            dashboard.refresh()
        }
        status.button?.toolTip = error ?? "MangoFrame: "+words
    }
    static func statusWords(recording:Bool,paused:Bool,saving:Bool,live:Bool,starting:Bool,previewOnly:Bool,blank:Bool,problem:Bool) -> String {
        let words = recording ? (paused ? "Recording paused" : "Recording") : saving ? "Saving video…" :
            problem ? "Needs attention" : starting ? "Starting…" : live ? (previewOnly ? "Preview only" : "Sharing") : "Not sharing"
        return words+(blank ? ", screen blanked" : "")
    }

    func pollCaret(_ now: Double,_ s: NSScreen) {
        guard typing,live,framing.auto,!framing.blank,!caretBusy,now >= nextPoll else { return }
        nextPoll = now+0.10
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            caretState = "Allow Accessibility"; framing.caret(nil,at:now); return
        }
        caretBusy = true
        let display = s.quartzFrame, size = s.frame.size, session = stream
        DispatchQueue.global(qos:.userInitiated).async {
            let c = CaretReader.read(pid:pid,display:display,size:size,trusted:true)
            DispatchQueue.main.async {
                self.caretBusy = false
                guard self.typing, self.stream === session, self.live, !self.menuOpen, !self.holdingPad, !self.guide.isDragging,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.caretState = c == nil ? "No caret" : "Ready"
                self.framing.caret(c,at:CACurrentMediaTime())
            }
        }
    }
    func tick() {
        let now = CACurrentMediaTime()
        // Before sharing there is nothing to animate. Any action sets dirty and runs at once.
        if resting {
            guard now-lastIdleTick >= 0.2 else { return }
            lastIdleTick = now
        }
        if recorder.recording && now-lastRecordingHUD >= 0.25 { refreshRecordingHUD(now) }
        if guide.sizePanel?.isVisible == true && now > sizeBadgeUntil && !guide.isResizing { dirty = true }
        if showPreview {
            if preview.frame.contains(NSEvent.mouseLocation) { lastInteraction = now }
            let idle = now-lastInteraction > 2.6
            if idle != dimmed {
                dimmed = idle
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = idle ? 0.35 : 0.10
                    controls.animator().alphaValue = idle ? 0.54 : 1
                }
            }
        }
        if let panel = guide.padWindow, panel.isVisible {
            let opacity:CGFloat = panel.frame.contains(NSEvent.mouseLocation) || holdingPad ? 1:0.48
            if panel.alphaValue != opacity { panel.alphaValue = opacity }
        }
        if let next = stream?.take() {
            if CVPixelBufferGetWidth(next.buffer) != Int(pixelSize.width) || CVPixelBufferGetHeight(next.buffer) != Int(pixelSize.height) {
                report("Unexpected capture dimensions. Recheck the source.")
            } else {
                gpu.accept(next)
                lastCapture = next.buffer
                let first = !live
                live = true
                dirty = true
                if first { outputLabel(); updateStatus() }
            }
        }
        if !verifying, !checking, let s = source, !framing.blank {
            let m = NSEvent.mouseLocation
            let byGuide = guide.isOverControls(m) || guide.isDragging
            let ignore = byGuide || holdingPad || menuOpen || !s.frame.contains(m) || (showPreview && preview.frame.contains(m)) ||
                (live && obsVisible && output.frame.contains(m) && NSWindow.windowNumber(at:m,belowWindowWithWindowNumber:0) == output.windowNumber)
            framing.pointer(ignore ? nil : sourcePoint(m,screen:s.frame),at:now)
            if !menuOpen && !holdingPad && !byGuide {
                pollCaret(now,s)
                if framing.auto, let d = framing.director, now >= d.next {
                    let rows = live ? Director.windowRows():[]
                    let scene = live ? Director.scene(s,rows:rows):nil
                    let changed = d.changed(lastCapture,size:s.frame.size,region:scene?.box ?? framing.crop)
                    let point = ignore ? nil : sourcePoint(m,screen:s.frame)
                    let aimed = live ? point.flatMap { Director.pointerWindow(s,point:$0,rows:rows) } : nil
                    framing.decide(now,scene:scene,changed:changed,pointedWindow:aimed)
                }
            }
        }
        if let audience, output?.isVisible == true {
            audience.matchBackingSize(destination?.pixels)
            if audience.drawableSize != lastDrawable {
                lastDrawable = audience.drawableSize
                dirty = true
            }
        }
        if guide.visible && !guideAllowed { guide.hide() }
        if !guide.visible && guideAllowed { dirty = true }
        let before = framing.crop
        if !guide.isDragging { framing.advance(now) }
        if abs(before.width-framing.crop.width)>0.01 { sizeBadgeUntil = now+5 }
        if dirty || guideSettle != nil || before != framing.crop || (synthetic && !live && !framing.blank) { draw(now) }
        if recorder.recording {
            do { try recorder.append(gpu,framing,now) }
            catch { self.error = error.localizedDescription; endClip() }
        }
        test?.step(self,now)
        pace()
    }
    var guideAllowed: Bool {
        guard let s = source else { return false }
        let testOnly = (checking || verifying) && syntheticGuideVerified && stream == nil && patternFrame != nil
        let startupGuide = !checking && !verifying && stream == nil
        return CropGuide.eligible(blank:framing.blank,
            mirror:CGDisplayIsInMirrorSet(s.displayID) != 0,active:live || testOnly || startupGuide,
            excluded:startupGuide || testOnly || (stream?.filteredSource == s.displayID && s.pixels == pixelSize))
    }
    func drawGuide(_ now: Double) {
        guard guideAllowed, let s = source else { guide.hide(); return }
        var crop = manualDraft ?? framing.crop
        if manualDraft == nil, let settle = guideSettle {
            let p = min(1,max(0,(now-settle.start)/0.16))
            if p >= 1 || settle.to != framing.crop { guideSettle = nil }
            else {
                let eased = (1-cos(.pi*p))/2
                func mix(_ a:CGFloat,_ b:CGFloat) -> CGFloat { a+(b-a)*eased }
                crop = CGRect(x:mix(settle.from.minX,settle.to.minX),y:mix(settle.from.minY,settle.to.minY),
                              width:mix(settle.from.width,settle.to.width),height:mix(settle.from.height,settle.to.height))
            }
        }
        let pixels = s.pixels
        guide.show(crop,on:position(s.frame),pixels:pixels,isolated:isolated)
        let raw = pixelCrop(crop,source:s.frame.size,pixels:pixels)
        guide.showSize(now <= sizeBadgeUntil || guide.isResizing ? "\(Int(raw.width.rounded())) × \(Int(raw.height.rounded()))" : nil,isolated:isolated)
        dashboard.keepInsideGuide()
    }
    func outputLabel() {
        previewMessage?.stringValue = live ? "" : error ?? (stream == nil ? "Start live preview" : "Opening live preview…")
        previewMessage?.isHidden = live || synthetic
    }
    func draw(_ now: Double) {
        let visible = output?.isVisible == true && audience != nil
        if visible {
            audience.matchBackingSize(destination?.pixels)
            let pixels = destination?.pixels ?? audience.drawableSize
            if pixels.width>0 && pixels.height>0 { plan.viewport = pixels }
        }
        if showPreview { monitor.matchBackingSize() }
        if let s = source, !guide.isDragging { framing.align(sourcePixels:s.pixels,destination:plan.viewport) }
        drawGuide(now)
        refreshControls()
        let sent = !visible || gpu.render(audience,framing,now,audience:true,forceBlack:previewOnlySession)
        let shown = !showPreview || !preview.isVisible || gpu.render(monitor,framing,now,audience:false)
        dirty = !sent || !shown
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === quitMenu {
            // The controls live in the frame. Offer another way in only while it is hidden.
            if !guide.visible {
                let show = NSMenuItem(title:"Show controls…",action:#selector(showControls),keyEquivalent:"")
                show.target = self; menu.addItem(show); menu.addItem(.separator())
            }
            let quit = NSMenuItem(title:"Quit MangoFrame",action:#selector(command(_:)),keyEquivalent:"q")
            quit.target = self; quit.tag = 106; menu.addItem(quit)
            return
        }
        func item(_ title: String,_ tag: Int,_ check: Bool = false,_ obj: Any? = nil,_ parent: NSMenu? = nil) -> NSMenuItem {
            let i = NSMenuItem(title:title,action:#selector(command(_:)),keyEquivalent:"")
            i.target = self
            i.tag = tag
            i.representedObject = obj
            i.state = check ? .on : .off
            (parent ?? menu).addItem(i)
            return i
        }
        func heading(_ title: String) { menu.addItem(NSMenuItem.sectionHeader(title:title)) }
        func sub(_ title: String) -> NSMenu {
            let m = NSMenu()
            item(title,-1).submenu = m
            return m
        }
        let permission = PermissionState.current
        heading(live ? "LIVE  •  SELECTED DISPLAY" : stream == nil ? (synthetic ? "TEST  •  SAMPLE GRID" : "READY  •  NO CAPTURE") : "STARTING  •  WAITING FOR VIDEO")
        if let error { heading(error) }
        if let s = source {
            let start = (error == nil ? "Start sharing " : "Retry sharing ")+s.localizedName+" ["+String(s.displayID)+"]…"
            _ = item((stream == nil || previewOnlySession) ? start : "Stop sharing",100)
        }
        _ = item(framing.blank ? "Unblank output    ⌃⌥⌘B" : "Blank output    ⌃⌥⌘B",Action.blank.rawValue)
        _ = item(permission.screenText+"  •  Settings…",110)
        if !permission.screen { heading("Enable MangoFrame in Privacy & Security.") }
        if stream == nil { _ = item("Restart in Test…",113) }
        menu.addItem(.separator())
        let src = sub("Source   ·   "+(source?.localizedName ?? "Select display"))
        if matchDisplay != nil { _ = item("External screen",117,route.externalEnabled) }
        let dst = sub("Output   ·   "+(destination.map { $0.localizedName+" · "+$0.rasterLabel } ?? (obsVisible ? "OBS window" : "Preview only")))
        _ = item("Preview only",114,destination == nil && !obsVisible,nil,dst)
        _ = item("Show OBS window",115,obsVisible,nil,dst)
        for s in NSScreen.screens {
            if s.identity != route.activeProjector { _ = item(s.screenLabel,101,s.identity == route.source,s.identity,src) }
            if s.identity != route.source && !mirrors.contains(s.identity) && !mirrors.contains(route.source) { _ = item(s.screenLabel,102,s.identity == route.activeProjector,s.identity,dst) }
        }
        if obsVisible { _ = item("Bring OBS window forward",109) }
        menu.addItem(.separator())
        let shape = sub("Aspect   ·   "+framing.format.title)
        for f in Format.allCases { _ = item(f.title,103,framing.format == f,f.rawValue,shape) }
        if let n = Format.native(pixels:matchDisplay?.pixels) {
            _ = item(n.title,103,framing.format.isNative,Format.matchDisplayTag,shape)
        }
        let dimensions = resolution.dimensions(framing.format)
        let raster = sub("Resolution   ·   \(dimensions.width) × \(dimensions.height)")
        for r in Resolution.allCases {
            let d = r.dimensions(framing.format)
            let option = item("\(r.label)   ·   \(d.width) × \(d.height)",119,r == resolution,r.rawValue,raster)
            if recorder.recording || recorder.finishing { option.action = nil; option.isEnabled = false }
        }
        let scale = framing.oneToOne ? "1:1" : String(format:"%.2f×",framing.zoomFactor)+(framing.enlarging ? " • upscaled" : "")
        heading("CROP   "+scale)
        _ = item("Fit",107,!framing.oneToOne)
        _ = item("1:1 source pixels • pan only",108,framing.oneToOne)
        let sizes = sub("Preview size")
        for size in PreviewSize.allCases {
            _ = item(size.rawValue,104,previewSize == size,size.rawValue,sizes)
        }
        _ = item(permission.typingText+"  •  Settings…",111)
        let hint = !live ? "Start sharing first" : !framing.auto ? "Resume Auto to follow" : typing ? caretState : "Off"
        let follow = item("Follow typing   ·   "+hint,105,typing)
        if !live { follow.action = nil }
        menu.addItem(.separator())
        heading("GLOBAL SHORTCUTS")
        for a in Action.allCases where a != .blank {
            let on = (a == .auto && framing.auto) || (a == .blank && framing.blank) ||
                     (a == .preview && showPreview) || (a == .zoom && framing.autoZoom)
            let suffix = keys.failed.contains(a) ? "  (shortcut busy)" : "    ⌃⌥⌘"+a.symbol
            let command = item(a.label+suffix,a.rawValue,on)
            if let step = a.step, !framing.canMove(step) {
                command.action = nil
                command.isEnabled = false
            }
        }
        menu.addItem(.separator())
        _ = item("Forget manual corrections",118)
        _ = item("Quit MangoFrame",106)
        if menu.title == "More" {
            let advanced = NSMenu()
            for i in menu.items {
                guard i.action != nil || i.submenu != nil else { menu.removeItem(i); continue }
                if let a = Action(rawValue:i.tag), a != .preview {
                    menu.removeItem(i); advanced.addItem(i)
                } else if ![101,102,107,108,109,110,111,113,118,Action.preview.rawValue].contains(i.tag)
                    && !i.title.hasPrefix("Source") && !i.title.hasPrefix("Output") { menu.removeItem(i) }
            }
            item("Shortcuts",-1).submenu = advanced
        }
    }
    @objc func showControls() { DispatchQueue.main.async { self.showDashboard() } }
    @objc func command(_ sender: NSMenuItem) {
        if let a = Action(rawValue:sender.tag) { performAction(a); return }
        switch sender.tag {
        case 100: toggleSharing()
        case 101:
            guard let s = NSScreen.screens.first(where:{ $0.identity == sender.representedObject as? String }),
                  s.identity != route.activeProjector, s.identity != route.source else { return }
            stopSharing()
            error = nil
            replaceSource(s)
            layoutOutput()
            layoutPreview()
        case 102:
            route.externalEnabled = true
            plan.wantsOBS = false
            route.projector = sender.representedObject as? String
            if !checking && !verifying, let chosen = route.projector {
                route.preferred = chosen
                UserDefaults.standard.set(chosen,forKey:"ChosenProjector")
            }
            route.preferWindow = route.projector == nil
            _ = route.reconcile(NSScreen.screens.map(\.identity),mirrored:mirrors)
            layoutOutput()
        case 103:
            sizeBadgeUntil = CACurrentMediaTime()+5
            guard !recorder.recording, !recorder.finishing, let raw = sender.representedObject as? Int,
                  let format = raw == Format.matchDisplayTag ? Format.native(pixels:matchDisplay?.pixels) : Format(rawValue:raw) else { return }
            framing.change(format)
            layoutPreview()
        case 104:
            guard let raw = sender.representedObject as? String,let choice = PreviewSize(rawValue:raw) else { return }
            previewSize = choice
            layoutPreview()
        case 105:
            guard live else { return }
            typing.toggle()
            framing.caret(nil,at:0)
            if typing && !verifying && !checking {
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
                caretState = AXIsProcessTrustedWithOptions(options) ? "Waiting for caret" : "Allow Accessibility"
            }
        case 119:
            sizeBadgeUntil = CACurrentMediaTime()+5
            guard !recorder.recording, !recorder.finishing, let raw = sender.representedObject as? Int,
                  let choice = Resolution(rawValue:raw) else { return }
            resolution = choice
            dashboard.refresh()
            if !isolated { UserDefaults.standard.set(raw,forKey:"OutputResolution") }
        case 118: framing.director?.resetModel()
        case 106: NSApp.terminate(nil)
        case 107: framing.usePixels(false); framing.reset()
        case 108: framing.usePixels(true)
        case 109: if obsVisible { present(output,isolated:isolated) }
        case 114,115:
            plan.wantsOBS = sender.tag == 115
            route.externalEnabled = false
            layoutOutput()
        case 117:
            guard matchDisplay != nil else { return }
            let wasActive = route.activeProjector
            route.enableExternal(!route.externalEnabled,connected:NSScreen.screens.map(\.identity),mirrored:mirrors)
            if wasActive != route.activeProjector { layoutOutput() }
        case 110,111: openPrivacyPane(sender.tag)
        case 113: restartInTest()
        default: break
        }
        if !checking && !verifying {
            UserDefaults.standard.set(route.externalEnabled,forKey:"ExternalEnabled")
            UserDefaults.standard.set(previewSize == .large,forKey:"LargePreview")
            if !framing.format.isNative { UserDefaults.standard.set(framing.format == .cinema,forKey:"Cinema") }
        }
        dirty = true
        updateStatus()
    }
}

let app = NSApplication.shared
let controller = App()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
