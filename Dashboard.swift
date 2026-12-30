import AppKit
import QuartzCore

// Keep the dark neutral palette and give it a trace of the guide’s ember.
private func emberGray(_ value:CGFloat, _ alpha:CGFloat = 1) -> NSColor {
    NSColor(srgbRed:min(1,value+0.013),green:min(1,value+0.003),blue:max(0,value-0.012),alpha:alpha)
}

// Panel background: a dark warm gray, a little see-through.

// Preserve AppKit's keyboard, mouse and accessible segment selection; paint the
// selection with a quieter, independently animated thumb instead of the stock tint.
final class SlidingChoice: NSSegmentedControl {
    private let thumb = CALayer()
    private var thumbSelection = -1
    private func segmentRect(_ index:Int) -> CGRect {
        let part = bounds.width/CGFloat(max(1,segmentCount)), edge: CGFloat = segmentCount > 2 ? 2 : 3
        return CGRect(x:CGFloat(index)*part+edge,y:3,width:max(0,part-2*edge),height:max(0,bounds.height-6))
    }
    func updateSelection(_ index:Int) {
        if selectedSegment != index { selectedSegment = index }
        let animate = thumbSelection >= 0 && thumbSelection != index && window?.isVisible == true &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wantsLayer { wantsLayer = true }
        if thumb.superlayer == nil, let layer {
            thumb.cornerRadius = 7
            thumb.backgroundColor = emberGray(0.65,0.25).cgColor
            layer.addSublayer(thumb)
        }
        let start = thumb.presentation()?.position ?? thumb.position
        let target = segmentRect(index)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // Nothing chosen: no thumb.
        thumb.isHidden = index < 0
        if index >= 0 { thumb.frame = target }
        CATransaction.commit()
        if animate, index >= 0 {
            let a = CABasicAnimation(keyPath:"position")
            a.fromValue = NSValue(point:start)
            a.toValue = NSValue(point:thumb.position)
            a.duration = 0.19
            a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
            thumb.add(a,forKey:"slide")
        }
        thumbSelection = index
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        if thumbSelection >= 0 {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            thumb.frame = segmentRect(thumbSelection)
            CATransaction.commit()
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        let track = NSBezierPath(roundedRect:bounds.insetBy(dx:1,dy:1),xRadius:9,yRadius:9)
        emberGray(0.22).setFill(); track.fill()
        emberGray(0.34,0.66).setStroke(); track.lineWidth = 1; track.stroke()
        for i in 0..<segmentCount {
            guard let label = label(forSegment:i) else { continue }
            let attributes:[NSAttributedString.Key:Any] = [
                .font:NSFont.systemFont(ofSize:11,weight:i == selectedSegment ? .semibold:.medium),
                .foregroundColor:emberGray(i == selectedSegment ? 0.98:0.78,isEnabled && self.isEnabled(forSegment:i) ? 1:0.45)]
            let shape = tag == 2 && Format.allCases.indices.contains(i) ? Format.allCases[i] : nil
            let r = segmentRect(i)
            if let shape {
                let h: CGFloat = min(shape.upright ? 30 : 23,(r.width-2)/shape.ratio), w: CGFloat = h*shape.ratio
                let icon = NSBezierPath(roundedRect:CGRect(x:r.midX-w/2,y:r.midY-h/2,width:w,height:h),xRadius:2,yRadius:2)
                emberGray(0.80,i == selectedSegment ? 0.84:0.42).setStroke()
                icon.lineWidth = 0.8; icon.stroke()
            }
            // An upright shape is written as a fraction, 9 above 20.
            if let shape, shape.upright {
                var small = attributes
                small[.font] = NSFont.systemFont(ofSize:9,weight:i == selectedSegment ? .semibold:.medium)
                let up = isFlipped ? -1.0 : 1.0
                for (n,side) in [(shape.ratioUnits.width,up),(shape.ratioUnits.height,-up)] {
                    let t = NSAttributedString(string:"\(n)",attributes:small), s = t.size()
                    t.draw(at:CGPoint(x:r.midX-s.width/2,y:r.midY+side*5.5-s.height/2))
                }
                emberGray(i == selectedSegment ? 0.98:0.78).setFill()
                CGRect(x:r.midX-4.5,y:r.midY-0.4,width:9,height:0.8).fill()
                continue
            }
            let text = NSAttributedString(string:label,attributes:attributes)
            let size = text.size()
            text.draw(at:CGPoint(x:r.midX-size.width/2,y:r.midY-size.height/2))
        }
    }
}

/// The slider's knob keeps its light gray also while it is held; macOS turns it nearly black in a dark panel.
final class LightKnobCell: NSSliderCell {
    override func drawKnob(_ r:NSRect) {
        let side = min(r.width,r.height)-3, body = NSBezierPath(ovalIn:CGRect(x:r.midX-side/2,y:r.midY-side/2,width:side,height:side))
        emberGray(isEnabled ? 0.86 : 0.45).setFill(); body.fill()
        NSColor(white:0,alpha:0.35).setStroke(); body.lineWidth = 0.75; body.stroke()
    }
}
// The main controls are chosen pairs. The native menu remains as an optional
// escape hatch for uncommon display routing, permissions and shortcut help.
final class Dashboard:NSObject, NSPopoverDelegate {
    weak var owner:App?
    let pop = NSPopover()
    let panel = NSViewController()
    /// Video | PDF: neither is chosen until one of them is open. Below it everything else.
    private(set) var opener: SlidingChoice!, more: SlidingChoice!, quit: SlidingChoice!
    private var openLabel: NSTextField!
    private var pairs = [SlidingChoice]()
    private var rowLabels = [NSTextField]()
    private var foot:NSTextField!
    /// The sound of new recordings against the picture.
    let soundSlider: NSSlider = {
        let s = NSSlider()
        s.cell = LightKnobCell()
        s.minValue = -200; s.maxValue = 200; s.doubleValue = 0
        return s
    }()
    private var soundLabel:NSTextField!
    private(set) var soundValue:NSTextField!
    private(set) var inside: NSPanel?
    private var insideScroll: NSScrollView?
    private var outsideMonitor: Any?
    private var keyboardMonitor: Any?
    var shown: Bool { inside != nil || pop.isShown }
    private var controlsHeight: CGFloat = 0
    private var controlsWidth: CGFloat = 0
    private var twoColumns = true
    override init() {
        super.init()
        pop.behavior = .transient
        pop.delegate = self
        pop.animates = false
        pop.appearance = NSAppearance(named:.darkAqua)
        let v = NSView()
        v.appearance = NSAppearance(named:.darkAqua)
        v.wantsLayer = true
        func label(_ text:String,_ size:CGFloat,_ weight:NSFont.Weight = .medium) -> NSTextField {
            let l = NSTextField(labelWithString:text)
            l.font = .systemFont(ofSize:size,weight:weight)
            l.lineBreakMode = .byTruncatingTail
            l.textColor = emberGray(0.91)
            v.addSubview(l)
            return l
        }
        func choice(_ labels:[String],_ tag:Int,_ words:String,_ mode:NSSegmentedControl.SwitchTracking = .selectOne) -> SlidingChoice {
            let c = SlidingChoice(labels:labels,trackingMode:mode,target:self,action:#selector(change(_:)))
            c.tag = tag; c.controlSize = .regular; c.segmentStyle = .rounded
            for i in labels.indices { c.setWidth(130/CGFloat(labels.count),forSegment:i) }
            c.setAccessibilityLabel(words); v.addSubview(c)
            return c
        }
        openLabel = label("Open",11)
        opener = choice(["Video","PDF"],13,"Open"); more = choice(["More…"],14,"More",.momentary)
        opener.toolTip = "Play a video, or show slides from a PDF, in the frame"; more.toolTip = "Everything else"
        quit = choice(["Quit"],15,"Quit MangoFrame",.momentary); quit.toolTip = "Quit MangoFrame"
        let rows = [(9,"Preview","Hide","Show"),(0,"Framing","Manual","AI"),
                    (2,"Shape",Format.wide.title,Format.cinema.title),(11,"Resolution","HD","UHD"),
                    (1,"Zoom","Fixed","AI"),
                    (3,"Frame rate","30 fps","60 fps"),(5,"Preview size","Small","Large"),
                    (6,"Camera","Off","On"),(8,"Typing","Ignore","Follow"),
                    (7,"External screen","Off","On"),(12,"Classroom","Off","On")]
        for row in rows {
            rowLabels.append(label(row.1,11))
            let pair = SlidingChoice(labels:row.0 == 2 ? Format.allCases.map(\.title) : [row.2,row.3],trackingMode:.selectOne,target:self,action:#selector(change(_:)))
            pair.tag = row.0
            pair.controlSize = .regular
            pair.segmentStyle = .rounded
            for i in 0..<pair.segmentCount { pair.setWidth(130/CGFloat(pair.segmentCount),forSegment:i) }
            pair.setAccessibilityLabel(row.1)
            v.addSubview(pair); pairs.append(pair)
        }
        soundLabel = label("Sound timing",11); soundValue = label("0 ms",11)
        soundValue.alignment = .right
        soundSlider.target = self; soundSlider.action = #selector(moveSound(_:)); soundSlider.isContinuous = true
        soundSlider.controlSize = .small; soundSlider.setAccessibilityLabel("Sound timing")
        for t in [soundLabel,soundValue,soundSlider] as [NSView] { t.toolTip = "Moves the sound of new recordings. Right: later than the picture. Left: earlier." }
        v.addSubview(soundSlider)
        foot = label("",11)
        foot.maximumNumberOfLines = 2
        foot.cell?.wraps = true
        foot.textColor = emberGray(0.74)
        panel.view = v; pop.contentViewController = panel
        layoutControls(two:true)
    }
    static let wideThreshold: CGFloat = 490
    static func columnCount(_ width:CGFloat) -> Int { width >= wideThreshold ? 2:1 }
    private func layoutControls(two:Bool) {
        twoColumns = two
        controlsWidth = two ? 482:268
        let visible = pairs.indices.filter { !pairs[$0].isHidden && pairs[$0].tag != 7 }
        // Open comes first, the switches take the other places; More and, below it, Quit are the last ones.
        let rowCount = (visible.count+1+(two ? 1:0))/(two ? 2:1)
        let shift: CGFloat = -27
        controlsHeight = CGFloat((two ? 117 : 178)+rowCount*35)
        panel.view.setFrameSize(NSSize(width:controlsWidth,height:controlsHeight))
        func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) -> CGRect {
            CGRect(x:x,y:controlsHeight-y-h,width:w,height:h)
        }
        func put(_ slot:Int,_ name:NSView?,_ pair:NSView) {
            let x:CGFloat = two ? 10+CGFloat(slot%2)*234 : 13, y:CGFloat = 10+CGFloat(two ? slot/2:slot)*35
            name?.frame = rect(x,y+7,two ? 94:102,18)
            pair.frame = rect(x+(two ? 94:105),y,130,33)
        }
        put(0,openLabel,opener)
        for (j,i) in visible.enumerated() { put(j+1,rowLabels[i],pairs[i]) }
        let bottom:CGFloat = 12+CGFloat(rowCount)*35
        if let i = pairs.firstIndex(where:{$0.tag == 7}) {
            rowLabels[i].frame = rect(12,bottom+shift+33,101,17)
            pairs[i].frame = rect(115,bottom+shift+27,76,27)
            pairs[i].setWidth(38,forSegment:0); pairs[i].setWidth(38,forSegment:1)
        }
        let sx:CGFloat = two ? 244 : 12, sy = bottom+shift+(two ? 0 : 32)
        soundLabel.frame = rect(sx,sy+33,84,17); soundSlider.frame = rect(sx+84,sy+30,two ? 98 : 104,22); soundValue.frame = rect(sx+(two ? 182 : 188),sy+33,52,17)
        // Quit is the last one, at the lower right, and More just above it.
        more.frame = rect(two ? 338 : 118,bottom+shift+(two ? 57 : 60),130,33)
        quit.frame = rect(two ? 338 : 118,bottom+shift+(two ? 92 : 95),130,33)
        foot.frame = rect(12,bottom+shift+(two ? 70 : 130),two ? 318 : controlsWidth-24,35)
        if inside == nil { pop.contentSize = NSSize(width:controlsWidth,height:controlsHeight) }
    }
    @objc func moveSound(_ sender:NSSlider) {
        guard let a = owner else { return }
        a.setSoundShift(App.soundSteps(sender.doubleValue))
        soundSlider.doubleValue = Double(a.soundShift); soundValue.stringValue = App.soundWords(a.soundShift)
    }
    func refresh() {
        guard let a = owner else { return }
        soundSlider.doubleValue = Double(a.soundShift); soundValue.stringValue = App.soundWords(a.soundShift)
        soundSlider.isEnabled = !a.recorder.recording && !a.recorder.finishing
        let f = a.framing!
        opener.setEnabled(!a.recorder.recording && !a.recorder.finishing && !a.countingDown,forSegment:0)
        opener.updateSelection(a.videoPlayer.shown ? 0 : a.reader.shown ? 1 : -1)
        more.updateSelection(-1); quit.updateSelection(-1)
        let values: [Int:Bool] = [0:f.auto,1:f.autoZoom,3:a.fps == 60,5:a.previewSize == .large,
                                  6:a.cameraWanted,7:a.route.externalEnabled,8:a.typing,9:a.showPreview,
                                  11:a.resolution == .uhd,12:a.classroomOn]
        var layoutChanged = false
        for (i,p) in pairs.enumerated() {
            let hidden = p.isHidden
            p.updateSelection(p.tag == 2 ? Format.allCases.firstIndex(of:f.format) ?? Format.allCases.firstIndex(of:a.savedShape) ?? 0 : values[p.tag] == true ? 1:0)
            switch p.tag {
            case 2: p.isEnabled = !a.recorder.recording && !a.recorder.finishing && !f.format.isNative
            case 3: p.isEnabled = a.stream == nil && !a.recorder.recording; p.toolTip = "Changes while neither the external screen nor a recording is on."
            case 7:
                let ext = a.matchDisplay
                p.isEnabled = ext != nil
                p.alphaValue = ext == nil ? 0.58 : 1
                rowLabels[i].alphaValue = ext == nil ? 0.54 : 1
                rowLabels[i].stringValue = ext.map { screen in
                    switch (Int(screen.pixels.width),Int(screen.pixels.height)) {
                    case (3840,2160): return "External · 4K"
                    case (7680,4320): return "External · 8K"
                    default: return "External screen"
                    }
                } ?? "External screen"
                rowLabels[i].toolTip = ext.map { "External screen: "+$0.localizedName+" · "+$0.rasterLabel }
                p.toolTip = rowLabels[i].toolTip .map { $0+"\nOn shows the frame there." } ?? "Connect a second extended display to use this control."
            case 8: p.isEnabled = a.live
            case 5,9:
                // The preview window is gone; only the synthetic checks still use it.
                p.isHidden = !a.previewAvailable; rowLabels[i].isHidden = p.isHidden
            case 12: p.toolTip = "With an external screen: short notes for students — phones, questions, recording, handwriting."
            case 6: p.toolTip = "Shows your camera inside the frame. Position, side, zoom, mirror and see-through are in the frame's bottom bar."
            case 11:
                // HD | UHD is in the frame's bottom bar, next to the record button.
                p.isHidden = true; rowLabels[i].isHidden = true
                p.isEnabled = !a.recorder.recording && !a.recorder.finishing
                let hd = Resolution.hd.dimensions(f.format), uhd = Resolution.uhd.dimensions(f.format)
                p.toolTip = "HD \(hd.width) × \(hd.height) · UHD \(uhd.width) × \(uhd.height)"
            default: break
            }
            if hidden != p.isHidden { layoutChanged = true }
        }
        if layoutChanged { layoutControls(two:twoColumns); keepInsideGuide() }
        // No device or status line at the bottom; only errors.
        foot.stringValue = a.error ?? ""
        foot.isHidden = a.error == nil
        foot.toolTip = foot.stringValue
    }
    /// Directly below the MangoFrame bar, sharing its left edge. Both let as much through as the icon bar, so they do not overlap.
    static func containedFrame(_ crop:CGRect,height idealHeight:CGFloat = 726,bar:CGRect? = nil,scale:CGFloat = 1) -> CGRect {
        let left = bar?.minX ?? crop.minX, top = bar?.minY ?? crop.maxY-26
        let width = min(((columnCount(crop.width/scale)==2 ? 482:268)*scale).rounded(),max(0,crop.width-8))
        let height = min((idealHeight*scale).rounded(),max(0,top-crop.minY-4))
        return CGRect(x:left,y:top-height,width:width,height:height)
    }
    func keepInsideGuide() {
        guard let p = inside else { return }
        guard let a = owner, a.guide.visible, let crop = a.guide.screenCrop else { dismiss(); return }
        let desiredTwo = Self.columnCount(crop.width/App.uiScale) == 2
        if desiredTwo != twoColumns { layoutControls(two:desiredTwo) }
        let rect = Self.containedFrame(crop,height:controlsHeight,bar:a.guide.topPanel?.frame,scale:App.uiScale)
        if let s = insideScroll, abs(s.magnification-App.uiScale) > 0.001 { s.magnification = App.uiScale }
        if rect.width<50 || rect.height<60 { dismiss(); return }
        if rect != p.frame { p.setFrame(rect,display:true) }
    }
    func dismiss() {
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        if let m = keyboardMonitor { NSEvent.removeMonitor(m); keyboardMonitor = nil }
        if let p = inside {
            let scroll = insideScroll
            insideScroll = nil; inside = nil
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; p.animator().alphaValue = 0 }) { [weak self] in
                p.orderOut(nil)
                if let self, let scroll, scroll.documentView === self.panel.view { scroll.documentView = nil }
            }
        }
        if pop.isShown { pop.performClose(nil) }
        owner?.menuOpen = false
        joined(false)
    }
    /// Open, the bar and the panel are one piece: square where they meet.
    private func joined(_ on:Bool) {
        owner?.guide.topRow?.layer?.maskedCorners = on ? [.layerMinXMaxYCorner,.layerMaxXMaxYCorner] : [.layerMaxXMinYCorner,.layerMaxXMaxYCorner,.layerMinXMinYCorner,.layerMinXMaxYCorner]
    }
    func toggle(anchor: NSView? = nil) {
        guard let a = owner,let b = anchor ?? a.status.button else { return }
        if shown { dismiss(); return }
        a.menuOpen = true; refresh()
        if anchor != nil, let crop = a.guide.screenCrop {
            layoutControls(two:Self.columnCount(crop.width/App.uiScale) == 2)
            let frame = Self.containedFrame(crop,height:controlsHeight,bar:a.guide.topPanel?.frame,scale:App.uiScale)
            guard frame.height >= 60, frame.width >= 50 else { a.menuOpen = false; return }
            let p = LecturePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            p.title = "MangoFrame controls"
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.hasShadow = false
            p.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+1)
            p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
            p.appearance = NSAppearance(named:.darkAqua)
            p.isOpaque = false; p.backgroundColor = .clear
            let body = NSView(frame:CGRect(origin:.zero,size:frame.size))
            body.wantsLayer = true
            body.layer?.cornerRadius = 10; body.layer?.masksToBounds = true; body.layer?.backgroundColor = App.barShade.cgColor
            body.layer?.maskedCorners = [.layerMaxXMinYCorner,.layerMinXMinYCorner]
            let scroll = NSScrollView(frame:CGRect(origin:.zero,size:frame.size))
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
            scroll.autohidesScrollers = true
            panel.view.setFrameSize(NSSize(width:controlsWidth,height:controlsHeight))
            scroll.documentView = panel.view
            scroll.autoresizingMask = [.width,.height]
            body.addSubview(scroll)
            // The whole panel grows with the other controls.
            if App.uiScale > 1 { scroll.magnification = App.uiScale }
            p.contentView = body; insideScroll = scroll; inside = p; joined(true)
            scroll.contentView.scroll(to:CGPoint(x:0,y:max(0,controlsHeight-scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
            p.alphaValue = 0
            present(p,isolated:a.isolated)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.16; p.animator().alphaValue = 1 }
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, let panel = self.inside else { return }
                    let loc = NSEvent.mouseLocation
                    if !panel.frame.contains(loc) && self.owner?.guide.topPanel?.frame.contains(loc) != true { self.dismiss() }
                }
            }
            keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] e in
                if e.keyCode == 53 && self?.inside != nil { self?.dismiss(); return nil }
                return e
            }
        } else {
            layoutControls(two:true)
            pop.show(relativeTo:b.bounds,of:b,preferredEdge:.minY)
        }
    }
    func popoverDidClose(_ notification:Notification) { owner?.menuOpen = false }
    @objc func change(_ p:NSSegmentedControl) {
        guard let a = owner else { return }
        let on = p.selectedSegment == 1
        func execute(_ tag:Int,_ o:Any? = nil) {
            let command = NSMenuItem()
            command.tag = tag; command.representedObject = o
            a.command(command)
        }
        switch p.tag {
        case 0: if on != a.framing.auto { a.performAction(.auto) }
        case 1: if on != a.framing.autoZoom { a.performAction(.zoom) }
        case 2: if Format.allCases.indices.contains(p.selectedSegment) { execute(103,Format.allCases[p.selectedSegment].rawValue) }
        case 3:
            if a.stream == nil && !a.recorder.recording {
                a.fps = on ? 60:30; a.resetTimer()
                if !a.isolated { UserDefaults.standard.set(a.fps,forKey:"FPS") }
            }
        case 5: execute(104,on ? PreviewSize.large.rawValue:PreviewSize.small.rawValue)
        case 6: if on != a.cameraWanted { a.setCamera(on) }
        case 12:
            a.classroomOn = on
            if !a.isolated { UserDefaults.standard.set(on,forKey:"Classroom") }
            if on && a.obsVisible { a.classroom.externalShown(at:CACurrentMediaTime()) }
        case 7: if a.route.externalEnabled != on { execute(117) }
        case 8: if on != a.typing { execute(105) }
        case 9: if on != a.showPreview { a.performAction(.preview) }
        case 13:
            // The chosen side lights up while its menu is open.
            p.needsDisplay = true
            if on { dismiss(); a.pdfAction(a.framePDF) }
            else { opener.updateSelection(0); a.videoMenu().popUp(positioning:nil,at:CGPoint(x:0,y:p.isFlipped ? p.bounds.maxY+4 : -4),in:p) }
        case 14:
            let m = a.moreMenu()
            a.stay(m) { [weak a] in a?.moreMenu() ?? NSMenu() }
            // The panel stays where it is; the menu opens at its button.
            m.popUp(positioning:nil,at:CGPoint(x:0,y:p.isFlipped ? p.bounds.maxY+4 : -4),in:p)
            a.menuOpen = shown
        case 15: dismiss(); if !a.isolated, !a.synthetic { NSApp.terminate(nil) }
        case 11: execute(119,on ? Resolution.uhd.rawValue : Resolution.hd.rawValue)
        default: break
        }
        refresh()
    }
}
extension App {
    /// The shape last chosen; older versions remembered only whether it was cinema.
    var savedShape: Format {
        let prefs = UserDefaults.standard
        if prefs.object(forKey:"Shape") != nil { return Format(rawValue:prefs.integer(forKey:"Shape")) ?? .wide }
        return prefs.bool(forKey:"Cinema") ? .cinema : .wide
    }
    @objc func showDashboard() { dashboard.toggle() }
}
