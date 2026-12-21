import AppKit
import QuartzCore

// Keep the dark neutral palette and give it a trace of the guide’s ember.
private func emberGray(_ value:CGFloat, _ alpha:CGFloat = 1) -> NSColor {
    NSColor(srgbRed:min(1,value+0.013),green:min(1,value+0.003),blue:max(0,value-0.012),alpha:alpha)
}

// Preserve AppKit's keyboard, mouse and accessible segment selection; paint the
// selection with a quieter, independently animated thumb instead of the stock tint.
final class SlidingChoice: NSSegmentedControl {
    private let thumb = CALayer()
    private var thumbSelection = -1
    private func segmentRect(_ index:Int) -> CGRect {
        let half = bounds.width/2
        return CGRect(x:CGFloat(index)*half+3,y:3,width:max(0,half-6),height:max(0,bounds.height-6))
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
        thumb.frame = target; CATransaction.commit()
        if animate {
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
        for i in 0..<2 {
            guard let label = label(forSegment:i) else { continue }
            let attributes:[NSAttributedString.Key:Any] = [
                .font:NSFont.systemFont(ofSize:11,weight:i == selectedSegment ? .semibold:.medium),
                .foregroundColor:emberGray(i == selectedSegment ? 0.98:0.78,isEnabled ? 1:0.45)]
            let text = NSAttributedString(string:label,attributes:attributes)
            let size = text.size(); let r = segmentRect(i)
            if tag == 2 {
                let ratio:CGFloat = i == 0 ? 16/9 : 20/9
                let h:CGFloat = 23
                let icon = NSBezierPath(roundedRect:CGRect(x:r.midX-h*ratio/2,y:r.midY-h/2,width:h*ratio,height:h),xRadius:2,yRadius:2)
                emberGray(0.80,i == selectedSegment ? 0.84:0.42).setStroke()
                icon.lineWidth = 0.8; icon.stroke()
            }
            text.draw(at:CGPoint(x:r.midX-size.width/2,y:r.midY-size.height/2))
        }
    }
}

// The main controls are chosen pairs. The native menu remains as an optional
// escape hatch for uncommon display routing, permissions and shortcut help.
final class Dashboard:NSObject, NSPopoverDelegate {
    weak var owner:App?
    let pop = NSPopover()
    let panel = NSViewController()
    private var heading:NSTextField!
    private var detail:NSTextField!
    private var primary = [NSButton]()
    private var pairs = [SlidingChoice]()
    private var rowLabels = [NSTextField]()
    private var foot:NSTextField!
    private var inside: NSPanel?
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
        v.wantsLayer = true
        v.layer?.backgroundColor = emberGray(0.105).cgColor
        func label(_ text:String,_ size:CGFloat,_ weight:NSFont.Weight = .medium) -> NSTextField {
            let l = NSTextField(labelWithString:text)
            l.font = .systemFont(ofSize:size,weight:weight)
            l.lineBreakMode = .byTruncatingTail
            l.textColor = emberGray(0.91)
            v.addSubview(l)
            return l
        }
        heading = label("MangoFrame",17,.semibold)
        detail = label("",11)
        detail.textColor = emberGray(0.72)
        func button(_ title:String,_ tag:Int) {
            let b = NSButton(title:title,target:self,action:#selector(tap(_:)))
            b.tag = tag
            b.bezelStyle = .rounded
            b.controlSize = .regular
            b.font = .systemFont(ofSize:12,weight:.semibold)
            b.contentTintColor = emberGray(0.95)
            v.addSubview(b)
            primary.append(b)
        }
        button("Start sharing",0)
        button("● Record",1)
        button("Blank output",2)
        button("More…",3)
        button("Quit",4)
        button("Stop",5)
        primary[5].isHidden = true
        let rows = [(9,"Preview","Hide","Show"),(0,"Framing","Manual","AI"),
                    (2,"Shape","16:9","2.22:1"),(11,"Resolution","HD","UHD"),
                    (1,"Zoom","Fixed","AI"),
                    (3,"Frame rate","30 fps","60 fps"),(5,"Preview size","Small","Large"),
                    (6,"Crop guide","Hide","Show"),(8,"Typing","Ignore","Follow"),
                    (4,"Steps","3","6"),(10,"Display aspect","Preset","Match"),
                    (7,"External screen","Off","On")]
        for row in rows {
            rowLabels.append(label(row.1,11))
            let pair = SlidingChoice(labels:[row.2,row.3],trackingMode:.selectOne,target:self,action:#selector(change(_:)))
            pair.tag = row.0
            pair.controlSize = .regular
            pair.segmentStyle = .rounded
            pair.setWidth(65,forSegment:0); pair.setWidth(65,forSegment:1)
            pair.setAccessibilityLabel(row.1)
            v.addSubview(pair); pairs.append(pair)
        }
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
        let rowCount = (visible.count+(two ? 1:0))/(two ? 2:1)
        controlsHeight = CGFloat(185+rowCount*35)
        panel.view.setFrameSize(NSSize(width:controlsWidth,height:controlsHeight))
        func rect(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) -> CGRect {
            CGRect(x:x,y:controlsHeight-y-h,width:w,height:h)
        }
        heading.frame = rect(12,10,controlsWidth-24,24)
        detail.frame = rect(12,35,controlsWidth-24,16)
        let slot = (controlsWidth-26)/3
        for (j,i) in [0,1,5].enumerated() { primary[i].frame = rect(10+CGFloat(j)*slot,55,slot-3,30) }
        for (j,i) in visible.enumerated() {
            let x:CGFloat = two ? 10+CGFloat(j%2)*234 : 13
            let y:CGFloat = 92+CGFloat(two ? j/2:j)*35
            rowLabels[i].frame = rect(x,y+7,two ? 94:102,18)
            pairs[i].frame = rect(x+(two ? 94:105),y,130,33)
        }
        let bottom:CGFloat = 94+CGFloat(rowCount)*35
        for j in 0..<3 { primary[j+2].frame = rect(10+CGFloat(j)*slot,bottom,slot-3,25) }
        if let i = pairs.firstIndex(where:{$0.tag == 7}) {
            rowLabels[i].frame = rect(12,bottom+33,101,17)
            pairs[i].frame = rect(115,bottom+27,76,27)
            pairs[i].setWidth(38,forSegment:0); pairs[i].setWidth(38,forSegment:1)
        }
        foot.frame = rect(12,bottom+54,controlsWidth-24,35)
        if inside == nil { pop.contentSize = NSSize(width:controlsWidth,height:controlsHeight) }
    }
    func refresh() {
        guard let a = owner else { return }
        let f = a.framing!
        let z = f.oneToOne ? "1:1" : String(format:"%.2f×",f.zoomFactor)
        heading.stringValue = "MangoFrame   ·   "+(a.live ? (a.previewOnlySession ? "Preview" : "Live") : a.stream != nil ? "Starting" : "Ready")+"   "+z
        let raster = a.resolution.dimensions(f.format)
        detail.stringValue = "\(a.resolution.label)  \(raster.width) × \(raster.height)   ·   "+(a.source?.localizedName ?? "Choose source")
        detail.toolTip = a.source.map { $0.localizedName+" · macOS mode "+$0.rasterLabel }
        primary[0].title = (a.stream == nil || a.previewOnlySession) ? "Start sharing" : "Stop sharing"
        primary[0].isEnabled = a.stream != nil || a.source != nil
        primary[1].title = a.recorder.finishing ? "Saving…" : a.recorder.recording ? (a.recorder.paused ? "Resume" : "Pause") : "● Record"
        primary[5].isEnabled = a.recorder.recording
        primary[5].isHidden = !a.recorder.recording
        primary[1].contentTintColor = a.recorder.recording ? emberGray(0.95) : .systemRed
        primary[1].isEnabled = !a.recorder.finishing && (a.recorder.recording || (a.live && !f.blank))
        primary[2].title = f.blank ? "Unblank":"Blank output"
        let values = [f.auto,f.autoZoom,f.format == .cinema,a.fps == 60,f.fine,a.previewSize == .large,a.guideRequested,a.route.externalEnabled,a.typing,a.showPreview,f.format.isNative,a.resolution == .uhd]
        var layoutChanged = false
        for (i,p) in pairs.enumerated() {
            let hidden = p.isHidden
            p.updateSelection(values[p.tag] ? 1:0)
            switch p.tag {
            case 2: p.isEnabled = !a.recorder.recording && !a.recorder.finishing && !f.format.isNative
            case 3: p.isEnabled = a.stream == nil && !a.recorder.recording; p.toolTip = "Set before sharing."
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
                p.toolTip = rowLabels[i].toolTip ?? "Connect a second extended display to use this control."
            case 8: p.isEnabled = a.live
            case 10:
                p.isHidden = a.matchDisplay == nil; rowLabels[i].isHidden = p.isHidden
                p.isEnabled = a.matchDisplay != nil && !a.recorder.recording && !a.recorder.finishing
            case 11:
                p.isEnabled = !a.recorder.recording && !a.recorder.finishing
                let hd = Resolution.hd.dimensions(f.format), uhd = Resolution.uhd.dimensions(f.format)
                p.toolTip = "HD \(hd.width) × \(hd.height) · UHD \(uhd.width) × \(uhd.height)"
            default: break
            }
            if hidden != p.isHidden { layoutChanged = true }
        }
        if layoutChanged { layoutControls(two:twoColumns); keepInsideGuide() }
        primary[1].toolTip = "Save a silent MP4 in Movies. No audio is captured."
        let note = a.live ? (a.typing ? "Typing: "+a.caretState+" · ":"")+"Video only · MP4 in Movies. Stop sharing to change fps." :
            "Show preview for a private live view. Start sharing sends the crop to the selected output."
        foot.stringValue = a.error ?? (a.clipNote.isEmpty ? note:a.clipNote)
        foot.toolTip = foot.stringValue
    }
    static func containedFrame(_ crop:CGRect,height idealHeight:CGFloat = 726) -> CGRect {
        let width = min(columnCount(crop.width)==2 ? 482:268,max(0,crop.width-8))
        let height = min(idealHeight,max(0,crop.height-35))
        return CGRect(x:crop.minX+4,y:crop.maxY-31-height,width:width,height:height)
    }
    func keepInsideGuide() {
        guard let p = inside else { return }
        guard let a = owner, a.guide.visible, let crop = a.guide.screenCrop else { dismiss(); return }
        let desiredTwo = Self.columnCount(crop.width) == 2
        if desiredTwo != twoColumns { layoutControls(two:desiredTwo) }
        let rect = Self.containedFrame(crop,height:controlsHeight)
        if rect.width<50 || rect.height<60 { dismiss(); return }
        if rect != p.frame { p.setFrame(rect,display:true) }
    }
    func dismiss() {
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        if let m = keyboardMonitor { NSEvent.removeMonitor(m); keyboardMonitor = nil }
        if let p = inside {
            (p.contentView as? NSScrollView)?.documentView = nil
            p.orderOut(nil); inside = nil
            primary[3].isHidden = false
        }
        if pop.isShown { pop.performClose(nil) }
        owner?.menuOpen = false
    }
    func toggle(anchor: NSView? = nil) {
        guard let a = owner,let b = anchor ?? a.status.button else { return }
        if shown { dismiss(); return }
        a.menuOpen = true; refresh()
        if anchor != nil, let crop = a.guide.screenCrop {
            layoutControls(two:Self.columnCount(crop.width) == 2)
            let frame = Self.containedFrame(crop,height:controlsHeight)
            guard frame.height >= 60, frame.width >= 50 else { a.menuOpen = false; return }
            let p = LecturePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            p.title = "MangoFrame controls"
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.hasShadow = false
            p.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+1)
            p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
            p.appearance = NSAppearance(named:.darkAqua)
            let scroll = NSScrollView(frame:CGRect(origin:.zero,size:frame.size))
            scroll.drawsBackground = true; scroll.backgroundColor = emberGray(0.105)
            scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
            scroll.autohidesScrollers = true
            panel.view.setFrameSize(NSSize(width:controlsWidth,height:controlsHeight))
            scroll.documentView = panel.view
            // Advanced native controls stay available in the system menu-bar menu.
            // Opening them here would allow a native menu to leave the crop.
            primary[3].isHidden = true
            p.contentView = scroll; inside = p
            scroll.contentView.scroll(to:CGPoint(x:0,y:max(0,controlsHeight-scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
            present(p,isolated:a.isolated)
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
    @objc func tap(_ b:NSButton) {
        guard let a = owner else { return }
        switch b.tag {
        case 0: dismiss(); a.toggleSharing()
        case 1: dismiss(); if a.recorder.recording { a.toggleClipPause() } else { a.startClip() }
        case 2: a.performAction(.blank)
        case 3:
            let anchor = pop.positioningRect
            let fromFrame = a.guide.topPanel?.isVisible == true
            pop.performClose(nil)
            let m = NSMenu(title:"More")
            m.delegate = a
            a.menuNeedsUpdate(m)
            if fromFrame, let row = a.guide.topRow { m.popUp(positioning:nil,at:NSPoint(x:anchor.minX,y:0),in:row) }
            else if let status = a.status.button { m.popUp(positioning:nil,at:.zero,in:status) }
        case 4: NSApp.terminate(nil)
        case 5: dismiss(); a.endClip()
        default: break
        }
        refresh()
    }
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
        case 2: execute(103,on ? Format.cinema.rawValue:Format.wide.rawValue)
        case 3:
            if a.stream == nil && !a.recorder.recording {
                a.fps = on ? 60:30; a.resetTimer()
                if !a.isolated { UserDefaults.standard.set(a.fps,forKey:"FPS") }
            }
        case 4:
            a.framing.fine = on
            if !a.isolated { UserDefaults.standard.set(on,forKey:"Fine") }
            a.updateStatus()
        case 5: execute(104,on ? PreviewSize.large.rawValue:PreviewSize.small.rawValue)
        case 6: a.guideRequested = on; a.dirty = true
        case 7: if a.route.externalEnabled != on { execute(117) }
        case 8: if on != a.typing { execute(105) }
        case 9: if on != a.showPreview { a.performAction(.preview) }
        case 10:
            execute(103,on ? Format.matchDisplayTag : (UserDefaults.standard.bool(forKey:"Cinema") ? Format.cinema.rawValue : Format.wide.rawValue))
        case 11: execute(119,on ? Resolution.uhd.rawValue : Resolution.hd.rawValue)
        default: break
        }
        refresh()
    }
}
extension App {
    @objc func showDashboard() { dashboard.toggle() }
}
