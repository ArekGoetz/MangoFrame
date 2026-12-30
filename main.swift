import AppKit
import MetalKit
import ScreenCaptureKit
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
    var cameraID: String?
    var cameraMirrored = false
    let cameraMirror = FrameButton()
    let cameraPicker = FrameButton()
    let laser = Laser()
    var cameraLayout = CameraLayout.full
    var cameraZoomed = false
    var cameraLayoutButtons = [FrameButton]()
    let cameraZoom = FrameButton()
    let cameraPlace = FrameButton()
    let cameraSide = FrameButton()
    var cameraOnLeft = false
    var cameraZoomMotion: (from:CGFloat,to:CGFloat,start:Double)?
    lazy var cameraColumn = BarColumn(trigger:cameraPlace,title:"MangoFrame camera options")
    /// Off, then the colours the transparency button can make see-through, beside that button.
    lazy var keyColorRow = BarColumn(trigger:cameraSeeThroughButton,title:"MangoFrame transparent color",sideways:true)
    /// Stop, which comes out of the record button while a recording is paused.
    lazy var stopColumn = BarColumn(trigger:frameRecord,title:"MangoFrame stop")
    lazy var moveColumn = BarColumn(trigger:frameMove,title:"MangoFrame move and zoom")
    lazy var penColumn = BarColumn(trigger:framePen,title:"MangoFrame pen styles")
    var columns: [BarColumn] { [stopColumn,penColumn,moveColumn,cameraColumn,keyColorRow,laserColorColumn,cameraChoiceColumn,boardColumn]+penColorRows }
    let cameraSeeThroughButton = FrameButton()
    var screenLooked = 0.0
    var keyColorButtons = [FrameButton]()
    var cameraSeeThrough = false
    let framePen = FrameButton()
    let frameMove = FrameButton()
    let frameResolution = FrameButton()
    var penStyleButtons = [FrameButton]()
    // The 3, 2, 1 before recording.
    var countdown: Double?
    var recUntil = 0.0
    var micShown: CGFloat = -1
    var countdownPanel: NSPanel?
    var countdownText: CATextLayer?
    /// Only for the checks: record into this folder instead of Movies, without a screen stream.
    var recordFolder: URL?
    var recordWhenLive = false
    var lastRecording: URL?
    let compressor = Compressor()
    var replaceAfter = Set<URL>()
    let frameFolder = FrameButton()
    let frameCamera = FrameButton()
    let penGrid = PenGrid()
    var previousCamera: (layout:CameraLayout,left:Bool)?
    var cameraGestureStart: (layout:CameraLayout,left:Bool)?
    let hoverTip = HoverTip()
    // 0.20
    let frameClear = FrameButton()
    /// Controls grow with the screen's width: 1 up to HD, 1.5 at Ultra HD.
    static var uiScale: CGFloat = 1
    var sizeBase = [(NSLayoutConstraint,CGFloat)](), fontBase = [(NSButton,CGFloat)](), symbolButtons = [NSButton]()
    /// A small picture of the screen for the ink's lightness while nothing is shared yet.
    var smallCapture: LightMap?, smallCaptureAt = -1e9, lookingAtScreen = false
    var lookFilter: (id:CGDirectDisplayID,filter:SCContentFilter,at:Double)?
    var nibLight: CGFloat = 0.5, nibLooked = 0.0, nibImages = [String:NSImage]()
    var penColorRows = [BarColumn]()
    lazy var laserColorColumn = BarColumn(trigger:frameLaser,title:"MangoFrame laser inks")
    lazy var cameraChoiceColumn = BarColumn(trigger:frameCamera,title:"MangoFrame camera")
    let cameraInfo = NSTextField(labelWithString:"")
    var cameraNative = ""
    var cameraGlide: Double?, cameraStepped = 0.0, cameraPush: Renderer.CameraPush?, cameraLink: CADisplayLink?
    /// When one of the pen's own keys was last pressed, and when somebody last typed elsewhere.
    /// The × on the camera picture.
    let cameraCloseBox = CloseBox()
    var ownKeyAt = -1e9, typedAt = -1e9, clickedAt = -1e9, switchedAt = -1e9
    var keyGuard = KeyGuard(), keyWatch: Timer?, textFocus: Bool?, textLooked = -1e9, textBusy = false
    var penSprite: NSPanel?, penLayer = CALayer(), penLink: CADisplayLink?, penLinkScreen: CGDirectDisplayID = 0
    /// When the pen pointer last moved: it moves at the display's own rate, here and in the output.
    var penMoved = -1e9
    var penRelease: Any?
    // 0.24
    var classroomOn = false
    let classroom = Classroom()
    let autoStop = AutoStop()
    lazy var lightsBox = LightsBox([frameQuit,frameSmall,frameLarge])
    let micBox = MicBox(), cameraGroup = NSStackView()
    var recordStartedAt: Double?
    // 0.30
    let screenHelp = ScreenHelp()
    // 0.29
    /// The bottom bar and what grows out of it: near black, a little see-through.
    /// What is switched on: amber with some green in it.
    static var accent = NSColor(srgbRed:0.835,green:0.762,blue:0.294,alpha:1)
    static var barShade = NSColor(srgbRed:0.185,green:0.178,blue:0.168,alpha:0.82)
    /// The camera as last drawn on this screen, so it is drawn again only when something about it changed.
    struct CameraDrawing: Equatable { let revision: Int, area: CGRect, size: CGSize }
    var cameraDrawing: CameraDrawing?
    var cameraCame = CameraPace(), cameraSeen = CameraPace(), paceKey = ""
    var audienceDrawn = -1e9, frameSizedAt = -1e9
    /// The drag through the middle in cinema filled the frame; leaving the middle takes that back.
    var filledByDrag = false
    /// Which of the bar's coming and going buttons it was last laid out with.
    var folderShown = false
    // 0.42
    let frameCurtain = FrameButton(), frameBoard = FrameButton(), framePDF = FrameButton()
    let curtain = Curtain(), reader = Reader()
    /// What else can lie in the frame, each with its place and its window; where all were when a drag began; and what the
    /// pen has hold of while it is near a bar.
    let board = Pane(.board), pdf = Pane(.pdf), lens = Lens(), peel = Peel()
    /// The PDF's pages in small, the buttons on its second page, and where the board's eraser last was while it wipes.
    let thumbs = ThumbRow(), pageClose = CloseBox(), pagePin = CloseBox()
    var wiping: CGPoint?, wipeNext = 0.0, ledge = [BoardPicture.Item:LedgeThing](), ledgeStepped = -1e9
    /// The strip with the buttons: when it was last wanted, and how long it stays after that.
    var stripUsed = CACurrentMediaTime(), stripStays = App.stripTime, stripEdge: Double?, stripAt = -1e9
    var wall = BoardWall(), boardNumbers: NSPanel?, numbersOpen = false, numbersAt: Double?, feelPanel: LecturePanel?, chalkHand = ChalkHand()
    let chalkSound = ChalkSound()
    var dragBase = [Slab:Spot](), besideBusy = false, eraserDown: Double?, eraserDone = false, wallView: WallView?, wallPanel: NSPanel?, pointerIs = 0, pointerNext = 0, pointerAt = -1e9, pointerSeen = (at:CGPoint.zero,time:-1e9), pointerShown: NSCursor?, minimized = false, docking = false, dockWindow: DockWindow?, zoomBack: CGRect?, wideBefore: CGRect?, lights = (since:Double?.none,over:-1e9,want:true,from:CGFloat(1),at:-1e9), offer: (panel:NSPanel,video:URL,until:Double)?, carrySeen: (key:CarryKey,ways:Set<DragHints.Way>)?, barHold: Hold?, edgeSeen = Edge.none
    /// The pen was taken from the board's ledge, or has last written on a board: over the camera picture it gives way to the hand.
    var penForBoard = false
    /// In the checks, where there is no camera, its picture is there all the same.
    var cameraStandsIn = false
    var waysSeen = [Slab:(key:WayKey,ways:Set<DragHints.Way>)]()
    var glassOrder = [[Int](),[Int]()], glassLooked = [-1e9,-1e9], barUpright = false, barLimits = [NSLayoutConstraint]()
    let frameLens = FrameButton(), boardClear = FrameButton(), boardColor = FrameButton()
    lazy var boardColumn = BarColumn(trigger:frameBoard,title:"MangoFrame chalkboard options")
    /// The checks see everything come and go at once, except where they look at just that.
    var slowInTests = false
    /// The longest the main thread was held up by one of these steps since the last note on the camera's pace.
    var slowest = [String:Double]()
    func timed(_ name:String,_ work:()->Void) {
        let t = CACurrentMediaTime(); work(); slowest[name] = max(slowest[name] ?? 0,CACurrentMediaTime()-t)
    }
    // 0.41
    /// The voice and what the Mac plays, mixed for the movie.
    let mixer = SoundMixer()
    var mediaSound = true
    // 0.28
    /// The microphone is its own switch, apart from the camera.
    var micWanted = false, micMuted = false, micHeard = -1e9
    /// It has given at least one sample that is not zero; those that did not; and whether the user switched it off.
    var micAlive = false, micOpened = 0.0, micTried = Set<String>(), micRefused = false, micLevel = 0.0
    let frameMic = FrameButton()
    var countdownNote: CATextLayer?
    var feedsSeen = [Bool]()
    var stopShownAt = -1e9
    let videoPlayer = VideoPlayer()
    // 0.27
    /// macOS refused the capture although it reported the permission as given (after an update, for example).
    var screenDenied = false
    var screenAllowed: Bool { CGPreflightScreenCaptureAccess() && !screenDenied }
    var screenSeen = true
    /// The camera's first picture after it is switched on, and how many have been drawn since.
    var cameraFirst: Double?, cameraDrawn = 0, cameraLast = -1e9
    // 0.25
    var mic: MicFeed?
    var columnClicks: Any?
    /// When, in recording time, the watermark next fades in for a few seconds.
    var watermarkNext = 0.0
    var pointerHidden = false
    private var shownOnScreen = false
    var barPads = [LecturePad]()
    /// The preview window exists only for the synthetic checks, never for users.
    var previewAvailable: Bool { checking || verifying }
    var cameraSurface: CameraSurface?
    let frameLaser = FrameButton()
    var logoPanel: NSPanel?
    private var askingToQuit = false
    /// The app opens itself again: nothing to ask.
    var quitAgreed = false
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
    let frameQuit = FrameButton(), frameSmall = FrameButton(), frameLarge = FrameButton()
    /// The bar in two rows; a test and an upright frame have one.
    var barTwoRows = false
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
        !synthetic && stream == nil && !dirty && !laser.busy && camera == nil && !boardOn && !panesMoving && !curtain.on && !reader.shown && !lens.on && !framing.following && !showPreview && !recorder.recording && !recorder.finishing &&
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
        // MangoFrame shows its own tips; the system's would come on top of them.
        UserDefaults.standard.register(defaults:["NSInitialToolTipDelay":10_000_000])
        do { gpu = try Renderer() } catch {
            NSLog("Metal setup: %@",error.localizedDescription)
            NSApp.terminate(nil); return
        }
        route = Route(source:screen.identity,projector:nil,preferWindow:verifying || checking,
                      preferred:UserDefaults.standard.string(forKey:"ChosenProjector"))
        _ = route.reconcile(NSScreen.screens.map(\.identity),mirrored:mirrors)
        framing = Framing(screen.frame.size)
        setSourceScale(screen)
        plan.viewport = OutputPlan.initialViewport(visible:screen.visibleFrame.size,scale:screen.backingScaleFactor)
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        if isolated { status.isVisible = false }
        status.menu = NSMenu()
        status.menu?.delegate = self
        dashboard.owner = self
        laser.app = self
        laser.boardEdge = { [weak self] v in self?.boardEdge(v) ?? 0 }
        gpu.arrived = { [weak self] in self?.dirty = true }
        keys.escape = { [weak self] in
            self?.ownKeyAt = CACurrentMediaTime()
            self?.laser.set(false)
        }
        keys.paste = { [weak self] in self?.pastePicture() }
        keys.pause = { [weak self] in self?.pauseKey() }
        keys.nav = { [weak self] in self?.navKey($0,$1) }
        keys.page = { [weak self] d in
            guard let self, self.reader.shown else { return }
            self.ownKeyAt = CACurrentMediaTime(); self.reader.turn(d)
        }
        FramePointer.home = { [weak self] in self?.pointerHome($0) ?? $0 }
        FramePointer.look = { [weak self] in self?.showPointer() }
        keys.tool = { [weak self] in self?.chooseTool($0) }
        if !checking && !verifying && !frameCheck {
            let prefs = UserDefaults.standard
            Feel.load()
            // Off at every start: connecting a projector must not show the screen to the class by itself.
            route.externalEnabled = false
            mediaSound = prefs.object(forKey:"MediaSound") as? Bool ?? true
            chalkSound.on = prefs.object(forKey:"ChalkSound") as? Bool ?? true
            if let n = prefs.object(forKey:"Directions") as? Int, InkShape.directionChoices.contains(n) { InkShape.directions = n }
            previewSize = prefs.bool(forKey:"LargePreview") ? .large:.small
            fps = prefs.integer(forKey:"FPS") == 60 ? 60:30
            cameraID = prefs.string(forKey:"Camera")
            cameraMirrored = prefs.bool(forKey:"CameraMirror")
            // The camera always starts in the middle, not zoomed unless the frame is wider, and the output in HD.
            classroomOn = prefs.bool(forKey:"Classroom")
            if prefs.object(forKey:"CameraKeyColor") != nil, let k = CameraKeyColor(rawValue:prefs.integer(forKey:"CameraKeyColor")) { gpu.cameraKeyColor = k }
            barTwoRows = !prefs.bool(forKey:"BarOneRow")
            laser.patient = true; gpu.patient = true
            // From 0.50 writing keeps its size unless somebody wants it otherwise.
            if !prefs.bool(forKey:"ShrinkOff50") { prefs.set(true,forKey:"ShrinkOff50"); prefs.set(0.0,forKey:"ShrinkDelay") }
            laser.shrinkDelay = prefs.object(forKey:"ShrinkDelay") != nil ? prefs.double(forKey:"ShrinkDelay") : 0
            board.layout = .whole
            board.clear = prefs.bool(forKey:"BoardClear")
            gpu.change(.board) { $0.solid = self.board.clear ? Chalkboard.clear : 1 }
            gpu.slate = prefs.bool(forKey:"BoardSlate")
            laser.tidies = prefs.object(forKey:"Tidy") as? Bool ?? true
            gpu.readyBoard(now:false)
            gpu.cameraGap = true
            laser.pen.acceleration = prefs.bool(forKey:"WritingAcceleration")
            setSoundShift(prefs.integer(forKey:"SoundShift"))
            if prefs.object(forKey:"LongestVideo") != nil { autoStop.set(prefs.integer(forKey:"LongestVideo")) }
            laser.penStyle = PenStyle(rawValue:prefs.integer(forKey:"PenStyle")) ?? .ballpoint
            // Two inks per tool from 0.37 on; what had been chosen among the earlier ones means nothing any more.
            laser.colorOrder = prefs.dictionary(forKey:"TwoInks") as? [String:[Int]] ?? [:]
            prefs.removeObject(forKey:"InkColors")
            framing.director = Director(prefs)
            if savedShape != .wide { framing.change(savedShape) }
            framing.startAtHD()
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
            let skip: Set<Action> = previewAvailable ? [] : [.preview]
            if CommandLine.arguments.contains("--reopen-setup") {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { self.keys.install(except:skip); self.revealMenu() }
            } else {
                keys.install(except:skip)
            }
            startKeyWatch()
        }
        updateStatus()
        NotificationCenter.default.addObserver(self,selector:#selector(screensChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(cameraLeft),name:AVCaptureDevice.wasDisconnectedNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(cameraJoined),name:AVCaptureDevice.wasConnectedNotification,object:nil)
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
        if !synthetic {
            recoverClips()
            setupCompressor()
            if !CommandLine.arguments.contains("--reopen-setup") { playLogo() }
            DispatchQueue.main.asyncAfter(deadline:.now()+LogoIntro.length+1.5) { [weak self] in self?.offerCleanup(); self?.offerScreenHelp() }
        }
        if checking {
            if #available(macOS 14.4, *) {
                Task { @MainActor in await PanelCheck(self).run() }
            } else { NSApp.terminate(nil) }
        }
    }
    func setSourceScale(_ s:NSScreen) { framing.sourceScale = s.pixels.width/s.frame.width }
    // Moves run at the display's own rate; everything else at the chosen 30 or 60 fps.
    private(set) var tickRate = 0
    var moving: Bool { laser.drawing || lightsMove || laser.animating || CACurrentMediaTime()-penMoved < 0.3 || framing.following || cameraZoomMotion != nil || cameraGlide != nil || panesMoving || arrowsTurn || chalkInHand != nil && chalkHand.moving || curtain.moving || reader.moving || thumbs.moving || wiping != nil || lens.lively(CACurrentMediaTime()) || peel.moving || laser.shrinkingGroup || countdown != nil || recUntil > 0 || guideSettle != nil || (!framing.blank && framing.crop != framing.target) }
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
        if !synthetic, !checking, !verifying, !frameCheck, !quitAgreed {
            // A second request while the question is open changes nothing.
            guard !askingToQuit else { return .terminateCancel }
            // The Mac shuts down, or an update replaces the app: only a recording is worth a question then.
            guard recorder.recording || !Self.quitFromOutside else { return .terminateNow }
            askingToQuit = true
            defer { askingToQuit = false }
            let words = recorder.recording ? Self.quitWords(paused:recorder.paused,destination:recorder.destination)
                : (title:"Quit MangoFrame?",text:laser.count > 0 ? "What you have written will be gone." : "")
            let alert = NSAlert()
            alert.alertStyle = recorder.recording ? .warning : .informational
            alert.messageText = words.title
            alert.informativeText = words.text
            alert.addButton(withTitle:recorder.recording ? "Save and Quit" : "Quit")
            alert.addButton(withTitle:recorder.recording ? "Keep Recording" : "Cancel").keyEquivalent = "\u{1b}"
            NSApp.activate(ignoringOtherApps:true)
            alert.window.level = .modalPanel
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        if recorder.recording || recorder.finishing {
            quitAfterSave = true
            endClip()
            return .terminateLater
        }
        return .terminateNow
    }
    /// Asked to quit by the system or by the update, not in MangoFrame itself.
    static var quitFromOutside: Bool {
        if let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == AEEventID(kAEQuitApplication) { return true }
        let build = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("build-history/running.pid")
        return FileManager.default.fileExists(atPath:build.path)
    }
    static func quitWords(paused:Bool,destination:(folder:URL,stem:String)?) -> (title:String,text:String) {
        let state = paused ? "Your recording is paused, not finished." : "A recording is still running."
        let place = destination.map { "\n\nIt will be saved in\n"+($0.folder.path as NSString).abbreviatingWithTildeInPath+"\nwith a name starting with "+$0.stem+"." } ?? ""
        return ("Save the recording and quit MangoFrame?",state+" Quitting ends it here."+place)
    }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        guide.hide()
        compressor.stop(); laser.notePad(); notePace()
        camera?.stop(); mic?.stop(); chalkSound.stop()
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
            let holdHint = a == .plus ? "hold for the closest" : a == .minus ? "hold for Fit" : "hold for the edge"
            b.toolTip = a.label + " • " + holdHint
            b.setAccessibilityHelp("Release after 450 ms to " + (a == .plus ? "zoom to the closest stage" : a == .minus ? "zoom to Fit" : "jump to the edge"))
            b.setAccessibilityLabel(a.label)
            controls.addArrangedSubview(b)
            b.heightAnchor.constraint(equalTo:controls.heightAnchor).isActive = true
        }
        return controls
    }
    var pads: [LecturePad] { controls.arrangedSubviews.compactMap { $0 as? LecturePad } }
    var holdingPad: Bool { (pads+guide.buttons+barPads).contains { $0.isTrackingPress } }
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
           let matched = Format.native(pixels:matchDisplay?.pixels), matched != framing.format { framing.change(matched); fitCameraPlace() }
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
            if stream != nil && (captureID != s.displayID || pixelSize != s.retinaPixels || CGDisplayIsInMirrorSet(s.displayID) != 0) {
                stopSharing()
                if synthetic { framing.setBlank(true) } else { route.externalEnabled = false }
                error = "Display configuration changed. Check the source and switch the external screen on again."
            }
            if s.frame.size != framing.size { replaceSource(s) }
            // The projector is gone: the next one is switched on by hand again.
            if !synthetic, matchDisplay == nil, route.externalEnabled { route.externalEnabled = false; stopCaptureIfUnused() }
        }
        layoutOutput()
        layoutPreview()
        updateStatus()
        syncFrameRecorder()
        dashboard.refresh()
    }
    func replaceSource(_ s: NSScreen) {
        let blank = framing.blank, auto = framing.auto, zoom = framing.autoZoom
        let external = route.externalEnabled
        route = Route(source:s.identity,projector:route.projector,preferWindow:route.preferWindow,preferred:route.preferred)
        _ = route.reconcile(NSScreen.screens.map(\.identity),mirrored:mirrors)
        route.externalEnabled = external
        let director = framing.director
        framing = Framing(s.frame.size,framing.format)
        framing.director = director
        setSourceScale(s)
        if !checking && !verifying { framing.startAtHD() }
        framing.setAuto(auto)
        framing.autoZoom = zoom
        framing.setBlank(blank)
        laser.clear()
        setPattern()
    }

    func setPattern() {
        guard let s = source else { return }
        patternFrame = synthetic ? pattern(s.pixels) : nil
        gpu.accept(patternFrame)
        live = false
        dirty = true
    }
    /// `frame`: only the capture ends, the frame stays as it is on the screen.
    func stopSharing(frame stays:Bool = false) {
        endClip()
        if lens.on { dropLens() }
        lastCapture = nil
        syntheticGuideVerified = false
        if !stays { guide.hide() }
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
        recordWhenLive = false
        stopSharing()
        if !synthetic, route.externalEnabled { route.externalEnabled = false; layoutOutput() }
        error = message
        outputLabel()
        setPattern()
        updateStatus()
    }
    /// The external screen's switch is all there is to sharing: on shows the frame there, off ends it. A recording starts
    /// and ends the capture of the screen by itself.
    func setExternal(_ on:Bool) {
        let was = route.activeProjector
        if on, route.projector == nil, let only = matchDisplay { route.projector = only.identity }
        route.enableExternal(on,connected:NSScreen.screens.map(\.identity),mirrored:mirrors)
        if was != route.activeProjector { layoutOutput() }
        if on {
            if stream == nil, !synthetic { startSharing(); if stream == nil { route.externalEnabled = false; layoutOutput() } }
        } else { stopCaptureIfUnused() }
        dirty = true
        updateStatus()
    }
    /// Nothing looks at the screen any more: neither a projector nor a recording.
    func stopCaptureIfUnused() {
        guard !synthetic, !lens.on, stream != nil, !recorder.recording, !recorder.finishing, countdown == nil, !recordWhenLive, route.activeProjector == nil else { return }
        // The frame is not touched, so that it does not blink.
        stopSharing(frame:true); setPattern()
        // In the same moment, too.
        draw(CACurrentMediaTime())
        updateStatus()
    }
    func startSharing(previewOnly:Bool = false) {
        guard let s = source, s.identity != route.activeProjector, !synthetic else { return }
        guard CGDisplayIsInMirrorSet(s.displayID) == 0 else { report("Switch to extended displays before sharing."); return }
        guard askForScreenRecording() else { return }
        error = nil
        framing.setAuto(framing.auto)
        let next = Capture()
        captureID = s.displayID
        pixelSize = s.retinaPixels
        stream = next
        previewOnlySession = previewOnly
        outputLabel()
        gpu.accept(nil)
        patternFrame = nil
        dirty = true
        // The sound of the Mac comes with the picture and is used only by a recording.
        next.soundHandler = { [weak self] s,t in if let self, self.mediaSound { self.mixer.addMedia(s,at:t) } }
        next.errorHandler = { [weak self,weak next] reason in
            guard let self, self.stream === next, next != nil else { return }
            self.report(reason)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self,weak next] in
            guard let self, let next, self.stream === next, !self.live else { return }
            self.report("No video frames arrived. Check Screen Recording and the source display.")
            self.revealMenu()
        }
        let id = s.displayID, name = s.identity, pixels = pixelSize
        Task { @MainActor in
            do {
                try await next.begin(id:id,identity:name,size:pixels,fps:Int32(self.fps))
                if self.stream === next { self.dirty = true }
            }
            catch {
                guard self.stream === next else { return }
                if (error as? SCStreamError)?.code == .userDeclined {
                    self.screenDenied = true
                    self.report(Self.allowScreen+".")
                    self.showScreenHelp(openSettings:true)
                } else { self.report(error.localizedDescription); self.revealMenu() }
            }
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
            guard previewAvailable else { return }
            showPreview.toggle()
            layoutPreview()
            if !synthetic {
                if showPreview, stream == nil { startSharing(previewOnly:true) }
                else if !showPreview, previewOnlySession, !recorder.recording && !recorder.finishing { stopSharing() }
            }
        case .zoom: framing.autoZoom.toggle(); framing.setAuto(framing.auto)
        case .laser: laser.toggle()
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
        for button in pads + guide.buttons + barPads {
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
                screenDenied = false
                dirty = true
                if first {
                    outputLabel(); updateStatus()
                    if recordWhenLive { recordWhenLive = false; DispatchQueue.main.async { self.beginCountdown() } }
                }
            }
        }
        // The camera first, so writing on it is placed with this frame's picture.
        stepCameraZoom(now)
        stepCameraGlide(now)
        stepPanes(now)
        laser.watchButton(now)
        let penAt = laser.penPointer
        lookAtBackground(now)
        if laser.busy { laser.tick(now,mouse:penAt ?? NSEvent.mouseLocation) }
        stepCountdown(now)
        checkMic(now)
        let recordingNow = recorder.recording || recorder.finishing || countdown != nil
        if compressor.held != recordingNow { compressor.held = recordingNow }
        showMicLevel()
        timed("sound") { stepSound(now) }
        // In steps of a fortieth, so silence draws nothing.
        let voice: CGFloat? = micFeeding ? (CGFloat(micLevel)*40).rounded()/40 : nil
        if micBox.level != voice { micBox.level = voice }
        let mouse = penAt ?? NSEvent.mouseLocation
        if dragPointer != nil { _ = pointerHome(NSEvent.mouseLocation) }
        syncOutputArrow(mouse)
        lookForBars(now,mouse)
        updateCameraClose(now,mouse:mouse)
        panes.forEach { syncPane($0,now,mouse:mouse) }
        stepCurtain(now,mouse:mouse)
        stepReader(now,mouse:mouse)
        syncShelf(); stepChalk(now); stepEraser(now); keepPointerHome(mouse)
        stepBoardNumbers(now,mouse:mouse); stepWallView(now)
        stepStrip(now,mouse:mouse)
        stepLens(now,mouse:mouse)
        penGrid.update(crop:guide.visible ? guide.screenCrop : nil,on:laser.mode?.isPen == true && !laser.lasso,isolated:isolated)
        hoverTip.update(now,mouse:mouse,avoid:columns.filter(\.open).map(\.targetFrame),isolated:isolated)
        stepOffer(now,mouse:mouse); stepLights(now,mouse:mouse)
        if recorder.recording, laser.drawing { recorder.wrote(at:now) }
        if videoPlayer.shown { if let crop = guide.screenCrop { videoPlayer.place(crop) } else { videoPlayer.close() } }
        // The camera or microphone starts or stops giving a signal.
        let feeds = [cameraFeeding,micFeeding]
        if feeds != feedsSeen { feedsSeen = feeds; syncFrameRecorder() }
        // The windows of the pictures cover the frame; each takes the mouse only over its picture, or while it is dragged.
        giveMouse(mouse)
        showPointer()
        stackGlass()
        let barShown = guide.visible
        // No columns while the camera picture is being dragged.
        let columnsOK = barShown && !guide.stripHidden && dragging == nil && lens.grab == nil
        cameraColumn.update(now,mouse:mouse,allowed:columnsOK && (cameraWanted || camera != nil),isolated:isolated)
        keyColorRow.update(now,mouse:mouse,allowed:columnsOK && cameraColumn.open,isolated:isolated)
        // A resolution change in System Settings can come without a screen change notice.
        if now-screenLooked > 2 || now < screenLooked {
            screenLooked = now; syncControlScale(); syncPenLink()
            if screenAllowed != screenSeen { syncFrameRecorder() }
            if screenHelp.shown, screenAllowed { screenHelp.close() }
        }
        cameraChoiceColumn.update(now,mouse:mouse,allowed:columnsOK,isolated:isolated)
        moveColumn.update(now,mouse:mouse,allowed:columnsOK,isolated:isolated)
        boardColumn.update(now,mouse:mouse,allowed:columnsOK && board.on,isolated:isolated)
        stopColumn.update(now,mouse:mouse,allowed:columnsOK && recorder.paused,isolated:isolated)
        syncStop(allowed:columnsOK)
        penColumn.update(now,mouse:mouse,allowed:columnsOK,isolated:isolated)
        for row in penColorRows { row.update(now,mouse:mouse,allowed:columnsOK && penColumn.open,isolated:isolated) }
        laserColorColumn.update(now,mouse:mouse,allowed:columnsOK,isolated:isolated)
        syncClearButton()
        if obsVisible != shownOnScreen {
            shownOnScreen = obsVisible; syncFrameRecorder()
            if obsVisible { classroom.externalShown(at:now) } else { classroom.externalHidden() }
            // The opening animation on the projected screen, for the first seconds.
            if obsVisible, !isolated, !synthetic, let screen = output?.screen { playLogo(on:screen) }
        }
        if classroomOn && obsVisible { classroom.step(now,on:output?.screen,isolated:isolated) } else if classroom.showing != nil { classroom.hide() }
        // The watermark: the first 30 s of a recording, then about every 5 minutes for 5 s, fading in and out.
        let mark: CGFloat
        if recorder.recording {
            let t = recorder.elapsed(at:now)
            mark = Self.watermark(at:t,next:&watermarkNext)
        } else { mark = 1; watermarkNext = 0 }
        if gpu.watermark != mark { gpu.watermark = mark }
        // Auto stop when the video is that long; pauses do not count.
        if recorder.recording, !recorder.finishing, recordStartedAt != nil, recorder.elapsed(at:now) >= Double(autoStop.minutes)*60 {
            recordStartedAt = nil
            endClip(); syncFrameRecorder()
        }
        // The pen pointer follows the mouse while drawing is on, and leaves over the controls or off the screen.
        if laser.on {
            // On the way, the display link moves it.
            if penLink == nil || !laser.motion.moving(at:now) { movePenSprite(to:penShows(mouse) ? mouse : nil) }
        }
        takeCamera(now)
        if !verifying, !checking, let s = source, !framing.blank {
            let m = NSEvent.mouseLocation
            let byGuide = guide.isOverControls(m) || guide.isDragging || columns.contains { $0.contains(m) }
            let ignore = laser.on || byGuide || holdingPad || menuOpen || !s.frame.contains(m) || (showPreview && preview.frame.contains(m)) ||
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
        framing.advance(now)
        if abs(before.width-framing.crop.width)>0.01 { sizeBadgeUntil = now+5; frameSizedAt = now }
        let stretch = now-frameSizedAt < 0.3 && now >= frameSizedAt && !synthetic
        if gpu.stretchInk != stretch { gpu.stretchInk = stretch; dirty = true }
        if dirty || guideSettle != nil || before != framing.crop || (synthetic && !live && !framing.blank) { timed("draw") { draw(now) } }
        if recorder.recording {
            timed("look") { recorder.look(framing.blank ? nil : lastCapture,crop:framing.crop,size:framing.size,at:now) }
            timed("movie") {
                placeCameraForMovie(now)
                do { try recorder.append(gpu,framing,now,often:moving) }
                catch { self.error = error.localizedDescription; endClip() }
            }
        }
        test?.step(self,now)
        pace()
    }
    var guideAllowed: Bool {
        guard !minimized, let s = source else { return false }
        let testOnly = (checking || verifying) && syntheticGuideVerified && stream == nil && patternFrame != nil
        // The frame stays while the capture starts, until its first picture is there too; a capture that includes MangoFrame's
        // own windows never starts.
        let startupGuide = !checking && !verifying && (stream == nil || stream?.filteredSource == nil || !live && stream?.filteredSource == s.displayID)
        return CropGuide.eligible(blank:framing.blank,
            mirror:!synthetic && CGDisplayIsInMirrorSet(s.displayID) != 0,active:live || testOnly || startupGuide,
            excluded:startupGuide || testOnly || (stream?.filteredSource == s.displayID && s.retinaPixels == pixelSize))
    }
    func drawGuide(_ now: Double) {
        guard guideAllowed, let s = source else { guide.hide(); return }
        // The bar stands upright beside an upright frame, however the frame got its shape.
        if guide.recordRow != nil, frameUpright != barUpright { arrangeBar() }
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
        if let s = source, !guide.isDragging { framing.align(sourcePixels:live && stream != nil ? pixelSize : s.pixels,destination:plan.viewport) }
        gpu.frameWidth = (manualDraft ?? framing.crop).width
        drawGuide(now)
        // The frame has moved: the writing on the camera goes with it now, and into the same output picture.
        laser.follow(now)
        // On its way the display link draws it.
        if cameraLink == nil { showCamera(); showPanes() }
        showLens(now)
        refreshControls()
        // While writing, this runs faster than a projector shows pictures; the output keeps to 60 a second.
        let due = tickRate <= 60 || now-audienceDrawn >= 1.0/61 || now < audienceDrawn
        if visible && due { audienceDrawn = now }
        let sent = !visible || due && gpu.render(audience,framing,now,audience:true,forceBlack:previewOnlySession)
        let shown = !showPreview || !preview.isVisible || gpu.render(monitor,framing,now,audience:false)
        dirty = !sent || !shown
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }
    func menuNeedsUpdate(_ menu: NSMenu) {
        // The menu bar's icon brings a minimized frame back at once.
        if minimized, menu === quitMenu || menu === status?.menu { minimize(false) }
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
        var toolItems = [NSMenuItem]()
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
            heading("Shown when the external screen is on: "+s.localizedName)
        }
        _ = item(permission.screenText+"  •  Settings…",110)
        if !permission.screen { heading("Enable MangoFrame in Privacy & Security.") }
        if stream == nil { _ = item("Restart in Test…",113) }
        menu.addItem(.separator())
        let src = sub("Source   ·   "+(source?.localizedName ?? "Select display"))
        if matchDisplay != nil { _ = item("External screen",117,route.externalEnabled) }
        let dst = sub("Output   ·   "+(destination.map { $0.localizedName+" · "+$0.rasterLabel } ?? "Preview only"))
        _ = item("Preview only",114,destination == nil && !obsVisible,nil,dst)
        for s in NSScreen.screens {
            if s.identity != route.activeProjector { _ = item(s.screenLabel,101,s.identity == route.source,s.identity,src) }
            if s.identity != route.source && !mirrors.contains(s.identity) && !mirrors.contains(route.source) { _ = item(s.screenLabel,102,s.identity == route.activeProjector,s.identity,dst) }
        }
        if Self.cameras.count > 1 { fillCameraMenu(sub("Camera   ·   "+((camera?.device ?? chosenCamera)?.localizedName ?? "Choose"))) }
        let mics = MicFeed.ranked(camera:camera?.device.localizedName)
        if mics.count > 1 {
            let micMenu = sub("Microphone   ·   "+(micChoice?.localizedName ?? "Choose"))
            for d in mics {
                let it = NSMenuItem(title:d.localizedName,action:#selector(micItem(_:)),keyEquivalent:"")
                it.target = self; it.representedObject = d.uniqueID; it.state = micChoice?.uniqueID == d.uniqueID ? .on : .off
                micMenu.addItem(it)
            }
        }
        menu.addItem(.separator())
        let shape = sub("Aspect   ·   "+framing.format.title)
        for f in Format.allCases { _ = item(f.title,103,framing.format == f,f.rawValue,shape) }
        let scale = framing.oneToOne ? "1:1" : String(format:"%.2f×",framing.zoomFactor)+(framing.enlarging ? " • upscaled" : "")
        heading("CROP   "+scale)
        _ = item("1:1 source pixels • pan only",framing.oneToOne ? 107 : 108,framing.oneToOne,"one")
        // Letters are smoothed and drawn a little towards what they are meant to be.
        let clear = NSMenuItem(title:"Clearer handwriting",action:#selector(tidyAction(_:)),keyEquivalent:"")
        clear.target = self; clear.tag = -1; clear.state = laser.tidies ? .on : .off
        menu.addItem(clear)
        // How long pen writing rests before it shrinks.
        let shrinkMenu = sub("Shrink writing after")
        for (title,delay) in [("1 second",1.0),("2 seconds",2.0),("3.5 seconds",3.5),("6 seconds",6.0),("Never",0.0)] {
            let it = NSMenuItem(title:title,action:#selector(shrinkDelayAction(_:)),keyEquivalent:"")
            it.target = self; it.representedObject = delay; it.state = laser.shrinkDelay == delay ? .on : .off
            shrinkMenu.addItem(it)
        }
        let row = NSMenuItem(title:"Icon bar in one row",action:#selector(barRowsAction(_:)),keyEquivalent:"")
        row.target = self; row.tag = -1; row.state = barTwoRows ? .off : .on
        menu.addItem(row)
        let fast = NSMenuItem(title:"Pen acceleration while drawing",action:#selector(writingAcceleration(_:)),keyEquivalent:"")
        fast.target = self; fast.tag = -1; fast.state = laser.pen.acceleration ? .on : .off
        menu.addItem(fast)
        // Everything that can be tuned, in a panel of its own.
        let special = NSMenuItem(title:"Advanced…",action:#selector(showFeel(_:)),keyEquivalent:"")
        special.target = self; special.tag = 122; menu.addItem(special)
        if board.on {
            let paste = NSMenuItem(title:"Paste a picture on the board    ⌥V",action:#selector(pasteAction(_:)),keyEquivalent:"")
            paste.target = self; paste.tag = 121; menu.addItem(paste)
        }
        let media = NSMenuItem(title:"Record what the Mac plays",action:#selector(mediaSoundAction(_:)),keyEquivalent:"")
        media.target = self; media.tag = -1; media.state = mediaSound ? .on : .off
        menu.addItem(media)
        let chalk = NSMenuItem(title:"Chalk sound",action:#selector(chalkSoundAction(_:)),keyEquivalent:"")
        chalk.target = self; chalk.tag = -1; chalk.state = chalkSound.on ? .on : .off
        menu.addItem(chalk)
        // The directions a straight line easily takes, each choice with a picture of them.
        let ways = sub("Preferable directions   ·   \(InkShape.directions)")
        menu.items.last?.image = Self.directionIcon(InkShape.directions)
        for n in InkShape.directionChoices {
            let it = NSMenuItem(title:"\(n)",action:#selector(directionsAction(_:)),keyEquivalent:"")
            it.target = self; it.representedObject = n; it.image = Self.directionIcon(n); it.state = InkShape.directions == n ? .on : .off
            ways.addItem(it)
        }
        let longest = sub("Longest video   ·   \(autoStop.minutes) min")
        for n in AutoStop.choices {
            let it = NSMenuItem(title:"\(n) minutes",action:#selector(longestVideo(_:)),keyEquivalent:"")
            it.target = self; it.representedObject = n; it.state = autoStop.minutes == n ? .on : .off
            longest.addItem(it)
        }
        // Which camera colour the transparency button makes see-through.
        let keyMenu = sub("Transparent color   ·   "+gpu.cameraKeyColor.title)
        for k in CameraKeyColor.shown {
            let it = NSMenuItem(title:k.title,action:#selector(keyColorAction(_:)),keyEquivalent:"")
            it.target = self; it.representedObject = k.rawValue; it.state = gpu.cameraKeyColor == k ? .on : .off
            keyMenu.addItem(it)
        }
        if previewAvailable {
            let sizes = sub("Preview size")
            for size in PreviewSize.allCases {
                _ = item(size.rawValue,104,previewSize == size,size.rawValue,sizes)
            }
        }
        _ = item(permission.typingText+"  •  Settings…",111)
        let hint = !live ? "Switch the external screen on first" : !framing.auto ? "Resume Auto to follow" : typing ? caretState : "Off"
        let follow = item("Follow typing   ·   "+hint,105,typing)
        if !live { follow.action = nil }
        menu.addItem(.separator())
        heading("GLOBAL SHORTCUTS")
        // Only what would do something right now.
        for t in Hotkeys.Tool.allCases where !keys.toolsFailed.contains(t) && (t != .mouse || laser.on) {
            let it = NSMenuItem(title:t.label+"    "+t.letter,action:#selector(toolAction(_:)),keyEquivalent:"")
            it.target = self; it.representedObject = t.rawValue
            it.state = (t == .pen ? laser.mode?.isPen == true : t == .laser ? laser.mode == .laser : !laser.on) ? .on : .off
            menu.addItem(it); toolItems.append(it)
        }
        let arrows = curtain.on ? ["Move the frame    ⌥← ⌥→","Move the curtain    ⌥↑ ⌥↓"] : ["Move the frame    ⌥← ⌥→ ⌥↑ ⌥↓"]
        for words in (recorder.recording ? ["Pause or go on recording    ⌥P"] : [])+(guide.visible ? arrows+["Resize the frame    ⌥+ ⌥−"] : [])+(reader.shown && reader.shapes.count > 1 ? ["Turn the page    Page Up, Page Down"] : [])+(laser.on ? ["Put the tool away    Esc"] : []) {
            let it = NSMenuItem(title:words,action:nil,keyEquivalent:"")
            menu.addItem(it); toolItems.append(it)
        }
        for a in Action.allCases where a != .blank && (a != .preview || previewAvailable) && !keys.failed.contains(a) && a.step.map(framing.canMove) != false {
            let on = (a == .auto && framing.auto) || (a == .blank && framing.blank) ||
                     (a == .preview && showPreview) || (a == .zoom && framing.autoZoom) || (a == .laser && laser.on)
            _ = item(a.label+"    ⌃⌥⌘"+a.symbol,a.rawValue,on)
        }
        menu.addItem(.separator())
        _ = item("Forget manual corrections",118)
        _ = item("Quit MangoFrame",106)
        if menu.title == "More" {
            let advanced = NSMenu()
            for i in toolItems { menu.removeItem(i); advanced.addItem(i) }
            for i in menu.items {
                guard i.action != nil || i.submenu != nil else { menu.removeItem(i); continue }
                if let a = Action(rawValue:i.tag), a != .preview {
                    menu.removeItem(i); advanced.addItem(i)
                } else if ![101,102,106,107,108,109,110,111,113,118,121,122,Action.preview.rawValue].contains(i.tag)
                    && !i.title.hasPrefix("Source") && !i.title.hasPrefix("Output") && !i.title.hasPrefix("Camera")
                    && !i.title.hasPrefix("Microphone") && !i.title.hasPrefix("Shrink") && !i.title.hasPrefix("Longest") && !i.title.hasPrefix("Pen acceleration") && !i.title.hasPrefix("Record what") && !i.title.hasPrefix("Chalk sound") && !i.title.hasPrefix("Preferable directions") && !i.title.hasPrefix("Clearer handwriting") && !i.title.hasPrefix("Paste a picture") { menu.removeItem(i) }
            }
            item("Shortcuts",-1).submenu = advanced
            // Quit is the last one, and just above it what can be tuned.
            if let special = menu.items.first(where:{ $0.tag == 122 }), let quit = menu.items.first(where:{ $0.tag == 106 }) {
                menu.removeItem(special); menu.removeItem(quit); menu.addItem(.separator()); menu.addItem(special); menu.addItem(quit)
            }
        }
    }
    @objc func showControls() { DispatchQueue.main.async { self.showDashboard() } }
    @objc func command(_ sender: NSMenuItem) {
        if let a = Action(rawValue:sender.tag) { performAction(a); return }
        switch sender.tag {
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
            if stream == nil, !synthetic { setExternal(true) }
        case 103:
            sizeBadgeUntil = CACurrentMediaTime()+5
            guard !recorder.recording, !recorder.finishing, let raw = sender.representedObject as? Int,
                  let format = raw == Format.matchDisplayTag ? Format.native(pixels:matchDisplay?.pixels) : Format(rawValue:raw) else { return }
            framing.change(format)
            fitCameraPlace()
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
            setResolution(choice)
        case 118: framing.director?.resetModel()
        case 120: if let id = sender.representedObject as? String { chooseCamera(id) }
        case 106: NSApp.terminate(nil)
        case 107: framing.usePixels(false); framing.reset()
        case 108: framing.usePixels(true)
        case 109: if obsVisible { present(output,isolated:isolated) }
        case 114,115:
            // The separate output window is only for the synthetic checks; users have the projector.
            guard sender.tag == 114 || synthetic else { return }
            plan.wantsOBS = sender.tag == 115
            route.externalEnabled = false
            layoutOutput(); stopCaptureIfUnused()
        case 117:
            guard matchDisplay != nil else { return }
            setExternal(!route.externalEnabled)
        case 110: showScreenHelp(openSettings:true)
        case 111: openPrivacyPane(sender.tag)
        case 113: restartInTest()
        default: break
        }
        if !checking && !verifying {
            UserDefaults.standard.set(previewSize == .large,forKey:"LargePreview")
            if !framing.format.isNative { UserDefaults.standard.set(framing.format.rawValue,forKey:"Shape") }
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
