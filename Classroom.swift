import AppKit

/// Classroom mode: short, large notes that fade in and out on the external screen, for students.
/// Never in recordings: MangoFrame's own windows are not captured.
enum ClassNote: CaseIterable {
    case phones, questions, microphones, handwriting
    var text: String {
        switch self {
        case .phones: return "Phones on Do Not Disturb: vibrate only, screen down."
        case .questions: return "Interruptions and questions are welcome."
        case .microphones: return "We are recording. It's unlikely, but your voice might be picked up by the microphones."
        case .handwriting: return "Write it by hand. I'll handwrite what's not obvious, plus summaries and key words, so you can take notes along with me."
        }
    }
}

final class Classroom {
    static let firstDelay = 7.0, showFor = 20.0, fade = 0.9
    private(set) var queue = [ClassNote]()
    private(set) var showing: (note:ClassNote,start:Double)?
    private var panel: NSPanel?
    private var wroteOnce = false
    private var dueAt: Double?

    /// The external screen just started showing the frame: phones and questions, a few seconds later.
    func externalShown(at now:Double) { dueAt = now+Self.firstDelay; queue = [.phones,.questions] }
    func externalHidden() { queue = []; dueAt = nil; hide() }
    func recordingStarts() { add(.microphones) }
    /// The first writing of the session.
    func wrote() { guard !wroteOnce else { return }; wroteOnce = true; add(.handwriting) }
    func add(_ n:ClassNote) { if !queue.contains(n) && showing?.note != n { queue.append(n) } }

    /// Every tick while classroom mode is on and an external screen shows the frame.
    func step(_ now:Double,on screen:NSScreen?,isolated:Bool) {
        if let s = showing {
            let t = now-s.start
            if t >= Self.showFor { hide(); return }
            let a = min(1,t/Self.fade,(Self.showFor-t)/Self.fade)
            panel?.alphaValue = CGFloat(max(0,a))
            return
        }
        if let d = dueAt, now < d { return }
        dueAt = nil
        guard !queue.isEmpty, let screen else { return }
        let n = queue.removeFirst()
        show(n,on:screen,at:now,isolated:isolated)
    }
    func hide() { showing = nil; panel?.orderOut(nil) }

    private func show(_ n:ClassNote,on screen:NSScreen,at now:Double,isolated:Bool) {
        let f = screen.frame
        let w = (f.width*0.74).rounded(), h = (f.height*0.24).rounded()
        let frame = CGRect(x:(f.midX-w/2).rounded(),y:(f.minY+f.height*0.12).rounded(),width:w,height:h)
        let p = panel ?? Laser.overlay(frame,level:NSWindow.Level.floating.rawValue+3)
        p.title = "MangoFrame classroom note"
        p.setFrame(frame,display:false)
        let v = NSView(frame:CGRect(origin:.zero,size:frame.size))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(srgbRed:0.10,green:0.07,blue:0.03,alpha:0.86).cgColor
        v.layer?.cornerRadius = h*0.14
        v.layer?.borderColor = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:0.7).cgColor
        v.layer?.borderWidth = 2
        let icon = CGRect(x:h*0.15,y:h*0.15,width:h*0.7,height:h*0.7)
        Self.drawIcon(n,in:icon,on:v.layer!)
        let label = NSTextField(wrappingLabelWithString:n.text)
        label.font = .systemFont(ofSize:(h*0.15).rounded(),weight:.semibold)
        label.textColor = NSColor(white:0.98,alpha:1)
        label.frame = CGRect(x:icon.maxX+h*0.15,y:h*0.1,width:w-icon.maxX-h*0.3,height:h*0.8)
        label.alignment = .left
        let cell = label.cell; cell?.wraps = true
        v.addSubview(label)
        // Centre the text vertically.
        let fit = label.sizeThatFits(CGSize(width:label.frame.width,height:.greatestFiniteMagnitude))
        label.frame.origin.y = ((h-fit.height)/2).rounded(); label.frame.size.height = fit.height
        p.contentView = v
        p.alphaValue = 0
        panel = p
        showing = (n,now)
        present(p,isolated:isolated)
    }

    /// A small animated picture for each note.
    static func drawIcon(_ n:ClassNote,in r:CGRect,on layer:CALayer) {
        let amber = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:1)
        func symbol(_ name:String,_ box:CGRect,_ color:NSColor) -> CALayer {
            let l = CALayer()
            l.frame = box
            let config = NSImage.SymbolConfiguration(pointSize:box.height*0.8,weight:.regular)
            if let img = NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(config) {
                let tinted = NSImage(size:img.size,flipped:false) { rect in
                    img.draw(in:rect); color.set(); rect.fill(using:.sourceAtop); return true
                }
                l.contents = tinted
                l.contentsGravity = .resizeAspect
            }
            layer.addSublayer(l)
            return l
        }
        switch n {
        case .phones:
            let phone = symbol("iphone.radiowaves.left.and.right",r.insetBy(dx:r.width*0.05,dy:r.height*0.12),amber)
            // Vibrating, not ringing.
            let shake = CABasicAnimation(keyPath:"position.x")
            shake.fromValue = phone.position.x-3; shake.toValue = phone.position.x+3
            shake.duration = 0.06; shake.autoreverses = true; shake.repeatCount = 8
            let group = CAAnimationGroup(); group.animations = [shake]; group.duration = 2.2; group.repeatCount = .infinity
            phone.add(group,forKey:"vibrate")
            _ = symbol("moon.fill",CGRect(x:r.maxX-r.width*0.3,y:r.maxY-r.height*0.3,width:r.width*0.3,height:r.height*0.3),NSColor(srgbRed:0.7,green:0.6,blue:1,alpha:1))
        case .questions:
            let hand = symbol("hand.raised.fill",r.insetBy(dx:r.width*0.1,dy:r.height*0.1),amber)
            let pulse = CABasicAnimation(keyPath:"transform.scale")
            pulse.fromValue = 0.92; pulse.toValue = 1.06; pulse.duration = 0.9; pulse.autoreverses = true; pulse.repeatCount = .infinity
            hand.add(pulse,forKey:"pulse")
        case .microphones:
            let mic = symbol("mic.fill",r.insetBy(dx:r.width*0.15,dy:r.height*0.1),amber)
            let pulse = CABasicAnimation(keyPath:"opacity")
            pulse.fromValue = 1; pulse.toValue = 0.45; pulse.duration = 1; pulse.autoreverses = true; pulse.repeatCount = .infinity
            mic.add(pulse,forKey:"pulse")
        case .handwriting:
            // A sheet of paper, a line of writing appearing on it, and the pen at its tip.
            let paper = CALayer()
            paper.frame = r.insetBy(dx:r.width*0.08,dy:r.height*0.12)
            paper.backgroundColor = NSColor(white:0.97,alpha:1).cgColor
            paper.cornerRadius = 6
            layer.addSublayer(paper)
            let line = CGMutablePath(), b = paper.bounds.insetBy(dx:paper.bounds.width*0.12,dy:paper.bounds.height*0.3)
            line.move(to:CGPoint(x:b.minX,y:b.midY))
            for i in 1...6 {
                let x = b.minX+b.width*CGFloat(i)/6
                line.addCurve(to:CGPoint(x:x,y:b.midY),control1:CGPoint(x:x-b.width/9,y:b.maxY),control2:CGPoint(x:x-b.width/18,y:b.minY))
            }
            let ink = CAShapeLayer()
            ink.frame = paper.bounds; ink.path = line
            ink.strokeColor = NSColor(srgbRed:0.02,green:0.20,blue:0.66,alpha:1).cgColor
            ink.fillColor = nil; ink.lineWidth = 3; ink.lineCap = .round
            paper.addSublayer(ink)
            let write = CABasicAnimation(keyPath:"strokeEnd")
            write.fromValue = 0; write.toValue = 1; write.duration = 2.6; write.repeatCount = .infinity
            ink.add(write,forKey:"write")
            let pen = symbol("pencil",CGRect(x:0,y:0,width:r.width*0.34,height:r.width*0.34),amber)
            pen.removeFromSuperlayer(); paper.addSublayer(pen)
            pen.anchorPoint = CGPoint(x:0.1,y:0.1)
            let move = CAKeyframeAnimation(keyPath:"position")
            move.path = line; move.duration = 2.6; move.repeatCount = .infinity; move.calculationMode = .paced
            pen.add(move,forKey:"move")
        }
    }
}

/// The longest video, in minutes; pauses do not count. Chosen under ☰, More…, and kept.
final class AutoStop {
    static let choices = [10,20,30,50,60,70,75,90,99], usual = 70, most = 99
    private(set) var minutes = AutoStop.usual
    /// Minutes recorded; nil before the recording runs.
    var progress: Double?
    var share: Double { min(1,max(0,(progress ?? 0)/Double(minutes))) }
    func set(_ m:Int) { minutes = max(1,min(Self.most,m)) }
}
extension App {
    /// The sound of new recordings against their picture, in milliseconds; later when positive. Whole tens, and 0 near it.
    static let soundShiftMost = 200
    static func soundSteps(_ ms:Double) -> Int { abs(ms) < 12 ? 0 : max(-soundShiftMost,min(soundShiftMost,Int((ms/10).rounded())*10)) }
    static func soundWords(_ ms:Int) -> String { ms == 0 ? "0 ms" : "\(ms > 0 ? "+" : "−")\(abs(ms)) ms" }
    var soundShift: Int { Int((recorder.soundShift*1000).rounded()) }
    func setSoundShift(_ ms:Int) {
        guard !recorder.recording, !recorder.finishing else { return }
        recorder.soundShift = Double(Self.soundSteps(Double(ms)))/1000
        if !isolated, !checking, !verifying { UserDefaults.standard.set(soundShift,forKey:"SoundShift") }
    }
    @objc func longestVideo(_ item:NSMenuItem) {
        guard let m = item.representedObject as? Int else { return }
        autoStop.set(m)
        if !isolated { UserDefaults.standard.set(autoStop.minutes,forKey:"LongestVideo") }
        refreshRecordingHUD(CACurrentMediaTime()+1)
        dashboard.refresh()
    }
}

/// The microphone's button with an upright bar behind it that rises and falls with the voice.
final class MicBox: NSView {
    static let red = NSColor(srgbRed:1,green:0.25,blue:0.2,alpha:1), white = NSColor(white:0.96,alpha:1)
    private let track = CALayer(), bar = CALayer()
    /// 0 to 1, or nil while the microphone gives nothing.
    var level: CGFloat? { didSet { if level != oldValue { place() } } }
    private(set) var barHeight: CGFloat = 0
    func hold(_ button:NSView) {
        wantsLayer = true
        for l in [track,bar] { layer?.addSublayer(l) }
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        for (a,b) in [(leadingAnchor,button.leadingAnchor),(trailingAnchor,button.trailingAnchor)] { a.constraint(equalTo:b).isActive = true }
        for (a,b) in [(topAnchor,button.topAnchor),(bottomAnchor,button.bottomAnchor)] { a.constraint(equalTo:b).isActive = true }
    }
    /// Light around the microphone itself, as strong as the voice.
    func glow(_ button:NSView,_ level:CGFloat,_ color:NSColor) {
        button.wantsLayer = true
        guard let l = button.layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.masksToBounds = false
        l.shadowColor = color.cgColor; l.shadowOffset = .zero; l.shadowRadius = 1.5+3*level; l.shadowOpacity = Float(min(1,max(0,level)))
        CATransaction.commit()
    }
    override func layout() { super.layout(); place() }
    private func place() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let r = bounds.insetBy(dx:(bounds.width*0.2).rounded(),dy:1), on = level != nil
        track.isHidden = !on; bar.isHidden = !on
        let color = App.loud(level ?? 0)
        track.backgroundColor = color.withAlphaComponent(0.13).cgColor; bar.backgroundColor = color.withAlphaComponent(0.42).cgColor
        track.cornerRadius = 3; bar.cornerRadius = 3
        barHeight = on ? max(3,r.height*min(1,max(0,level ?? 0))) : 0
        track.frame = r
        bar.frame = CGRect(x:r.minX,y:r.minY,width:r.width,height:barHeight)
    }
}
