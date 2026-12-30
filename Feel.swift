import AppKit

/// Something that can be tuned: where it is kept, and what it is unless somebody changes it.
struct Knob {
    let key: String, name: String, tip: String, range: ClosedRange<Double>, step: Double, unit: String
    let get: ()->Double, set: (Double)->Void, usual: Double
    init(_ key:String,_ name:String,_ range:ClosedRange<Double>,_ step:Double,_ unit:String,_ tip:String = "",_ get:@escaping ()->Double,_ set:@escaping (Double)->Void) {
        self.key = key; self.name = name; self.tip = tip; self.range = range; self.step = step; self.unit = unit; self.get = get; self.set = set; usual = get()
    }
    /// A whole number of steps, inside the range.
    func round(_ v:Double) -> Double { min(range.upperBound,max(range.lowerBound,(v/step).rounded()*step)) }
    var changed: Bool { abs(get()-usual) > step/100 }
    func words(_ v:Double) -> String {
        if unit == "%" { return "\(Int((v*100).rounded())) %" }
        let digits = step >= 1 ? 0 : step >= 0.1 ? 1 : step >= 0.01 ? 2 : 3
        return String(format:"%.\(digits)f",v)+(unit.isEmpty ? "" : unit == "°" || unit == "×" ? unit : " "+unit)
    }
}
/// The same for a colour: red, green, blue from 0 to 1.
struct Tint {
    let key: String, name: String, get: ()->[CGFloat], set: ([CGFloat])->Void, usual: [CGFloat]
    init(_ key:String,_ name:String,_ get:@escaping ()->[CGFloat],_ set:@escaping ([CGFloat])->Void) {
        self.key = key; self.name = name; self.get = get; self.set = set; usual = get()
    }
    var changed: Bool { zip(get(),usual).contains { abs($0-$1) > 0.002 } }
}

/// Nearly everything about how MangoFrame feels, how quick it is and what colours it has, in one place. Only what differs from
/// the usual is kept between launches, so that a new version can bring a better usual.
enum Feel {
    /// Inks somebody has changed, by tool, number and background.
    static var inks = [String:[CGFloat]]()
    static func inkKey(_ k:InkKind,_ i:Int,_ bright:Bool) -> String {
        let tool: String
        switch k { case .laser: tool = "laser"; case .pen(.ballpoint): tool = "ballpoint"; case .pen(.fountain): tool = "fountain"; case .pen(.chalk): tool = "chalk" }
        return "\(tool) \(i) \(bright ? "bright" : "dark")"
    }
    static let groups: [(name:String,knobs:[Knob])] = {
        var g = [(name:String,knobs:[Knob])]()
        g.append(("Pens and chalk",[
            Knob("chalk","Chalk width",0.4...2.5,0.05,"×","How wide the line is, against the usual",{ Ink.broad.chalk },{ Ink.broad.chalk = $0 }),
            Knob("ballpoint","Ballpoint width",0.4...2.5,0.05,"×","",{ Ink.broad.ballpoint },{ Ink.broad.ballpoint = $0 }),
            Knob("fountain","Fountain pen width",0.4...2.5,0.05,"×","",{ Ink.broad.fountain },{ Ink.broad.fountain = $0 }),
            Knob("quick","Pen speed on the trackpad",0.4...1.6,0.05,"×","How far the pen goes for the same movement of the hand",{ PenPath.quick },{ PenPath.quick = $0 }),
            Knob("steady","Sharpness, slow hand",1...12,0.5,"","Lower: smoother, but the line trails the hand",{ OneEuro.steady },{ OneEuro.steady = $0 }),
            Knob("sharp","Sharpness, quick hand",0.005...0.15,0.005,"","Lower: smoother, but the line trails the hand",{ OneEuro.quick },{ OneEuro.quick = $0 }),
            Knob("idle","Pen puts itself away after",10...600,5,"s","So long without writing",{ Ink.idleOff },{ Ink.idleOff = $0 })]))
        g.append(("Straight lines and figures",[
            Knob("snap","Hold for a figure",0.3...2,0.05,"s","Rest at the end of a line so long and it becomes straight",{ InkShape.holdSnap },{ InkShape.holdSnap = $0 }),
            Knob("arrow","Then for an arrow",0.3...3,0.1,"s","",{ InkShape.holdArrow },{ InkShape.holdArrow = $0 }),
            Knob("likely","Hold for the likeliest",1...6,0.25,"s","A wider tolerance from here on",{ InkShape.holdLikely },{ InkShape.holdLikely = $0 }),
            Knob("obvious","Hold for the plainest",2...10,0.25,"s","A segment, a circle or a level rectangle",{ InkShape.holdObvious },{ InkShape.holdObvious = $0 }),
            Knob("angle","Turned onto a direction within",0...20,0.5,"°","",{ (InkShape.snapMost*180/CGFloat.pi*10).rounded()/10 },{ InkShape.snapMost = CGFloat($0)*CGFloat.pi/180 }),
            Knob("press","Press to take hold",0.2...1.5,0.05,"s","A press so long on writing takes hold of it",{ Laser.pressTime },{ Laser.pressTime = $0 }),
            Knob("shrinkto","Writing shrinks to",0.4...1,0.05,"%","When shrinking is on under More",{ Laser.shrinkTo },{ Laser.shrinkTo = $0 }),
            Knob("shrinktime","Shrinking takes",0.1...2,0.1,"s","",{ Laser.shrinkTime },{ Laser.shrinkTime = $0 })]))
        g.append(("Laser and eraser",[
            Knob("yellow","Yellow laser width",0.4...2.5,0.05,"×","",{ Ink.broad.yellow },{ Ink.broad.yellow = $0 }),
            Knob("cyan","Cyan laser width",0.4...2.5,0.05,"×","",{ Ink.broad.cyan },{ Ink.broad.cyan = $0 }),
            Knob("yellowshows","Yellow opacity",0.2...1,0.05,"%","",{ Ink.yellowShows },{ Ink.yellowShows = $0 }),
            Knob("cyanshows","Cyan opacity",0.2...1,0.05,"%","",{ Ink.cyanShows },{ Ink.cyanShows = $0 }),
            Knob("stay","Yellow stays",0.5...15,0.5,"s","Then it vanishes in the same time",{ Ink.stay },{ Ink.stay = $0 }),
            Knob("long","Cyan fades over",5...180,5,"s","",{ Ink.long },{ Ink.long = $0 }),
            Knob("erase","Erased writing fades",0.1...3,0.1,"s","",{ Laser.eraseFade },{ Laser.eraseFade = $0 }),
            Knob("undo","Erasing can be undone for",5...180,5,"s","",{ Laser.undoTime },{ Laser.undoTime = $0 })]))
        g.append(("Chalkboards",[
            Knob("glass","See-through board",0.2...0.95,0.05,"%","How solid the board is when one sees through it",{ Chalkboard.clear },{ Chalkboard.clear = $0 }),
            Knob("number","Board number",0...1,0.02,"%","How much of its outline shows",{ NumberOutline.shows },{ NumberOutline.shows = $0 }),
            Knob("boards","Speed of the boards",0.3...3,0.1,"×","When another one comes",{ BoardWall.quick },{ BoardWall.quick = $0 }),
            Knob("sponge","Eraser passes in",0.3...3,0.1,"s","",{ App.eraserTime },{ App.eraserTime = $0 }),
            Knob("sound","Chalk and eraser sound",0...1,0.05,"%","",{ Double(ChalkSound.loud) },{ ChalkSound.loud = Float($0) })]))
        g.append(("Movement",[
            Knob("glide","Camera, board, PDF move",0.2...3,0.05,"s","From one place to another",{ App.cameraGlideTime },{ App.cameraGlideTime = $0 }),
            Knob("camzoom","Camera zoom",0.2...3,0.05,"s","",{ App.cameraZoomTime },{ App.cameraZoomTime = $0 }),
            Knob("fade","Board and PDF appear",0.05...2,0.05,"s","",{ Pane.fadeTime },{ Pane.fadeTime = $0 }),
            Knob("step","Frame step",0.2...3,0.05,"s","",{ Framing.duration },{ Framing.duration = $0 }),
            Knob("out","Frame zooms out",0.2...3,0.05,"s","",{ Framing.zoomOutDuration },{ Framing.zoomOutDuration = $0 }),
            Knob("auto","AI zoom",0.5...5,0.1,"s","",{ Framing.automaticZoomDuration },{ Framing.automaticZoomDuration = $0 }),
            Knob("lag","Frame trails the hand",0...0.6,0.01,"s","While it is dragged",{ Framing.followLag },{ Framing.followLag = $0 })]))
        g.append(("Icons, menus and arrows",[
            Knob("bar","Menu background",0.3...1,0.02,"%","How solid it is",{ App.barShade.alphaComponent },{ App.barShade = App.barShade.withAlphaComponent($0) }),
            Knob("faint","Icon bar at rest",0.1...1,0.02,"%","How much of it shows after a while without the mouse",{ App.stripFaint },{ App.stripFaint = $0 }),
            Knob("rest","Icon bar rests after",5...600,5,"s","",{ App.stripTime },{ App.stripTime = $0 }),
            Knob("lights","Three lights show for",0...120,5,"s","After the start",{ App.lightsFirst },{ App.lightsFirst = $0 }),
            Knob("linger","Columns wait for the mouse",0.05...2,0.05,"s","",{ BarColumn.linger },{ BarColumn.linger = $0 }),
            Knob("click","Columns stay after a click",0.5...15,0.5,"s","",{ BarColumn.afterClick },{ BarColumn.afterClick = $0 }),
            Knob("tips","Tips appear after",0.1...3,0.1,"s","",{ HoverTip.delay },{ HoverTip.delay = $0 }),
            Knob("arrows","Arrows: size",3...12,0.2,"","The arrows that show where a picture can go",{ DragHints.size },{ DragHints.size = $0; DragHints.forget() }),
            Knob("arrowshow","Arrows: opacity",0.1...1,0.02,"%","",{ DragHints.solid },{ DragHints.solid = $0; DragHints.forget() }),
            Knob("arrowtime","Arrows: each shows for",0.6...4,0.05,"s","",{ DragHints.stay },{ DragHints.stay = $0; DragHints.forget() })]))
        g.append(("Recording and editing",[
            Knob("count","Countdown",1...9,1,"s","",{ App.countdownLength },{ App.countdownLength = $0 }),
            Knob("logo","Logo opacity",0...1,0.05,"%","",{ Renderer.logoAlpha },{ Renderer.logoAlpha = $0 }),
            Knob("logofirst","Logo shows at first for",0...120,5,"s","",{ App.watermarkFirst },{ App.watermarkFirst = $0 }),
            Knob("logoevery","Logo comes back about every",60...1800,30,"s","",{ App.watermarkEvery },{ App.watermarkEvery = $0 }),
            Knob("logoshow","And shows for",2...30,1,"s","",{ App.watermarkShow },{ App.watermarkShow = $0 }),
            Knob("cutfrom","Auto cut: silence from",3...60,1,"s","Silence in which nothing changes",{ EditPlan.idle },{ EditPlan.idle = $0 }),
            Knob("cutto","Auto cut: leaves",0.2...2.9,0.1,"s","",{ EditPlan.leave },{ EditPlan.leave = $0 }),
            Knob("small","Compression",16...32,1,"","Higher: smaller files, less sharp",{ Double(Compressor.quality) },{ Compressor.quality = Int($0) })]))
        return g
    }()
    static let tints: [(name:String,tints:[Tint])] = {
        func ink(_ name:String,_ k:InkKind,_ i:Int) -> (String,[Tint]) {
            (name,[true,false].map { bright in
                let key = inkKey(k,i,bright)
                return Tint(key,name+(bright ? ", on dark" : ", on light"),{ let p = Ink.pairs(k)[i]; return bright ? p.bright : p.dark },{ inks[key] = $0 })
            })
        }
        func plain(_ key:String,_ name:String,_ get:@escaping ()->NSColor,_ set:@escaping (NSColor)->Void) -> (String,[Tint]) {
            (name,[Tint(key,name,{ let c = get().usingColorSpace(.sRGB) ?? .black; return [c.redComponent,c.greenComponent,c.blueComponent] },{ set(NSColor(srgbRed:$0[0],green:$0[1],blue:$0[2],alpha:1)) })])
        }
        return [ink("Chalk",.pen(.chalk),0),ink("Rose chalk",.pen(.chalk),1),ink("Ballpoint",.pen(.ballpoint),0),ink("Ballpoint 2",.pen(.ballpoint),1),
                ink("Fountain pen",.pen(.fountain),0),ink("Fountain pen 2",.pen(.fountain),1),ink("Quick laser",.laser,0),ink("Slow laser",.laser,1),
                plain("frame","Frame",{ let c = CropGuide.amber; return NSColor(srgbRed:c.0,green:c.1,blue:c.2,alpha:1) },{ CropGuide.amber = (Double($0.redComponent),Double($0.greenComponent),Double($0.blueComponent)) }),
                plain("menu","Menu background",{ App.barShade },{ App.barShade = $0.withAlphaComponent(App.barShade.alphaComponent) }),
                plain("accent","What is chosen",{ App.accent },{ App.accent = $0 })]
    }()
    static var knobs: [Knob] { groups.flatMap(\.knobs) }
    static var allTints: [Tint] { tints.flatMap(\.tints) }
    static var changed: Bool { knobs.contains { $0.changed } || allTints.contains { $0.changed } }

    /// What somebody has changed earlier. What makes no sense is left as usual.
    static func load(_ numbers:[String:Any]? = UserDefaults.standard.dictionary(forKey:"Feel"),_ colors:[String:Any]? = UserDefaults.standard.dictionary(forKey:"FeelColors")) {
        for k in knobs { if let v = numbers?[k.key] as? Double, v.isFinite { k.set(k.round(v)) } }
        for t in allTints { if let c = colors?[t.key] as? [Double], c.count == 3, c.allSatisfy({ $0 >= 0 && $0 <= 1 }) { t.set(c.map { CGFloat($0) }) } }
    }
    static var kept: (numbers:[String:Double],colors:[String:[Double]]) {
        (Dictionary(uniqueKeysWithValues:knobs.filter(\.changed).map { ($0.key,$0.get()) }),
         Dictionary(uniqueKeysWithValues:allTints.filter(\.changed).map { ($0.key,$0.get().map { Double($0) }) }))
    }
    static func save() {
        let k = kept
        UserDefaults.standard.set(k.numbers,forKey:"Feel"); UserDefaults.standard.set(k.colors,forKey:"FeelColors")
    }
    static func reset() { knobs.forEach { $0.set($0.usual) }; inks = [:]; for t in allTints where t.changed { t.set(t.usual) } }
}

// MARK: - the panel

/// A button with a word or a sign on it, for this panel.
private func smallButton(_ title:String,_ symbol:String?,_ tip:String,_ target:AnyObject,_ action:Selector) -> NSButton {
    let b = FrameButton(frame:.zero)
    b.isBordered = false; b.title = symbol == nil ? title : ""; b.toolTip = tip; b.setAccessibilityLabel(tip); b.target = target; b.action = action
    if let symbol { b.imagePosition = .imageOnly; b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:tip)?.withSymbolConfiguration(.init(pointSize:10,weight:.semibold)); b.contentTintColor = App.accent }
    return b
}
private func words(_ s:String,_ size:CGFloat,_ weight:NSFont.Weight,_ white:CGFloat) -> NSTextField {
    let l = NSTextField(labelWithString:s); l.font = .systemFont(ofSize:size,weight:weight); l.textColor = NSColor(white:white,alpha:1); l.lineBreakMode = .byTruncatingTail
    return l
}

/// One line: its name, a slider, the value, and a small arrow back to the usual while it is not that.
final class KnobRow: NSView {
    static let size = CGSize(width:396,height:25)
    let slider = NSSlider(), value = words("",11,.medium,0.88)
    private(set) var back: NSButton!
    let knob: Knob
    var onChange: (()->Void)?
    override var isFlipped: Bool { true }
    init(_ k:Knob) {
        knob = k
        super.init(frame:CGRect(origin:.zero,size:Self.size))
        let name = words(k.name,11.5,.regular,0.86)
        name.frame = CGRect(x:0,y:4,width:176,height:17)
        slider.frame = CGRect(x:182,y:2,width:126,height:20); slider.controlSize = .small
        slider.minValue = k.range.lowerBound; slider.maxValue = k.range.upperBound; slider.isContinuous = true
        slider.target = self; slider.action = #selector(move(_:)); slider.setAccessibilityLabel(k.name)
        value.frame = CGRect(x:310,y:4,width:58,height:17); value.alignment = .right
        value.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
        back = smallButton("","arrow.uturn.backward","Back to "+k.words(k.usual),self,#selector(home(_:)))
        back.frame = CGRect(x:373,y:3,width:20,height:19)
        [name,slider,value,back].forEach { addSubview($0) }
        toolTip = (k.tip.isEmpty ? "" : k.tip+"\n")+"Usual: "+k.words(k.usual)
        refresh()
    }
    required init?(coder:NSCoder) { nil }
    func refresh() { let v = knob.get(); slider.doubleValue = v; value.stringValue = knob.words(v); back.isHidden = !knob.changed }
    func put(_ v:Double) { knob.set(knob.round(v)); value.stringValue = knob.words(knob.get()); back.isHidden = !knob.changed; onChange?() }
    @objc func move(_ s:NSSlider) { put(s.doubleValue) }
    @objc func home(_ s:Any?) { knob.set(knob.usual); refresh(); onChange?() }
}

/// The colours: small fields to choose one, and three sliders for the chosen one.
final class TintBox: NSView {
    private(set) var fields = [NSButton](), sliders = [NSSlider](), back: NSButton!
    private let name = words("",11.5,.semibold,0.92), all = Feel.allTints
    private(set) var chosen = 0
    var onChange: (()->Void)?
    override var isFlipped: Bool { true }
    init(width:CGFloat) {
        super.init(frame:CGRect(x:0,y:0,width:width,height:10))
        let half = (width-20)/2
        var n = 0
        for (i,g) in Feel.tints.enumerated() {
            let x = i%2 == 0 ? 0 : half+20, y = CGFloat(i/2)*27, l = words(g.name,11.5,.regular,0.86)
            l.frame = CGRect(x:x,y:y+4,width:half-80,height:17); addSubview(l)
            for (j,t) in g.tints.enumerated() {
                let b = FrameButton(frame:CGRect(x:x+half-CGFloat(g.tints.count-j)*36,y:y+2,width:31,height:20))
                b.isBordered = false; b.title = ""; b.wantsLayer = true; b.layer?.cornerRadius = 5; b.toolTip = t.name; b.setAccessibilityLabel(t.name)
                b.tag = n; b.target = self; b.action = #selector(choose(_:)); n += 1
                fields.append(b); addSubview(b)
            }
        }
        var y = CGFloat((Feel.tints.count+1)/2)*27+8
        name.frame = CGRect(x:0,y:y,width:width-30,height:17); addSubview(name)
        back = smallButton("","arrow.uturn.backward","Back to the usual colour",self,#selector(home(_:)))
        back.frame = CGRect(x:373,y:y-1,width:20,height:19); addSubview(back)
        y += 21
        for w in ["Hue","Strength","Brightness"] {
            let l = words(w,11.5,.regular,0.86), s = NSSlider(value:0,minValue:0,maxValue:1,target:self,action:#selector(move(_:)))
            l.frame = CGRect(x:0,y:y+3,width:90,height:17); s.frame = CGRect(x:96,y:y+1,width:width-126,height:20); s.controlSize = .small; s.isContinuous = true; s.setAccessibilityLabel(w)
            addSubview(l); addSubview(s); sliders.append(s); y += 25
        }
        setFrameSize(CGSize(width:width,height:y))
        refresh()
    }
    required init?(coder:NSCoder) { nil }
    private func color(_ c:[CGFloat]) -> NSColor { NSColor(srgbRed:c[0],green:c[1],blue:c[2],alpha:1) }
    func refresh(sliders move:Bool = true) {
        for b in fields {
            let on = b.tag == chosen
            b.layer?.backgroundColor = color(all[b.tag].get()).cgColor
            b.layer?.borderWidth = on ? 2.5 : 1; b.layer?.borderColor = on ? NSColor.white.cgColor : NSColor(white:1,alpha:0.28).cgColor
        }
        let t = all[chosen]
        name.stringValue = t.name; back.isHidden = !t.changed
        guard move else { return }
        let c = color(t.get())
        // A gray has no hue of its own: the slider stays where it is.
        if c.saturationComponent > 0.004 { sliders[0].doubleValue = Double(c.hueComponent) }
        sliders[1].doubleValue = Double(c.saturationComponent); sliders[2].doubleValue = Double(c.brightnessComponent)
    }
    @objc func choose(_ b:NSButton) { chosen = b.tag; refresh() }
    @objc func move(_ s:NSSlider) {
        let p = sliders.map { CGFloat($0.doubleValue) }, c = NSColor(colorSpace:.sRGB,hue:p[0],saturation:p[1],brightness:p[2],alpha:1)
        all[chosen].set([c.redComponent,c.greenComponent,c.blueComponent]); refresh(sliders:false); onChange?()
    }
    @objc func home(_ s:Any?) { all[chosen].set(all[chosen].usual); refresh(); onChange?() }
}

/// All of it on one sheet, in two columns.
final class FeelView: NSView {
    private(set) var rows = [KnobRow](), colors: TintBox!, compress: NSButton!
    var compressBack: (()->Bool)?
    static let head: CGFloat = 46
    let sheet = FlatView()
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true; layer?.cornerRadius = 12; layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(srgbRed:0.135,green:0.130,blue:0.124,alpha:0.97).cgColor
        layer?.borderWidth = 1; layer?.borderColor = NSColor(white:1,alpha:0.16).cgColor
    }
    required init?(coder:NSCoder) { nil }
    static let width: CGFloat = KnobRow.size.width*2+3*22
    /// Puts everything in its place and says how high it all is.
    func fill() -> CGFloat {
        colors = TintBox(width:KnobRow.size.width-3)
        var blocks: [(name:String,views:[NSView],height:CGFloat)] = Feel.groups.map { g in
            let r = g.knobs.map(KnobRow.init); rows += r
            return (g.name,r,CGFloat(r.count)*KnobRow.size.height)
        }
        blocks.insert(("Colours",[colors],colors.frame.height),at:4)
        // The first ones on the left until half of it is there.
        let whole = blocks.map { $0.height+42 }.reduce(0,+)
        var y: [CGFloat] = [6,6], column = 0
        for b in blocks {
            if column == 0, y[0]+b.height/2 > whole/2 { column = 1 }
            let x = 22+CGFloat(column)*(KnobRow.size.width+22), l = words(b.name,12.5,.semibold,1)
            l.textColor = App.accent; l.frame = CGRect(x:x,y:y[column],width:300,height:18); sheet.addSubview(l); y[column] += 24
            for v in b.views { v.setFrameOrigin(CGPoint(x:x,y:y[column])); sheet.addSubview(v); y[column] += v.frame.height }
            y[column] += 18
        }
        return max(y[0],y[1])
    }
    func refresh() { rows.forEach { $0.refresh() }; colors.refresh(); if let on = compressBack?() { compress.state = on ? .on : .off } }
    func dress(_ app:App) {
        let w = bounds.width, top = bounds.height
        func put(_ v:NSView,_ x:CGFloat,_ width:CGFloat,_ h:CGFloat) { v.frame = CGRect(x:x,y:top-Self.head/2-h/2,width:width,height:h); v.autoresizingMask = [.minYMargin]; addSubview(v) }
        put(words("Advanced",15,.semibold,0.96),22,110,20)
        compress = NSButton(checkboxWithTitle:"Compress recordings",target:app,action:#selector(App.toggleCompress(_:)))
        compress.toolTip = "After a recording it is converted to about a tenth of its size; then the large file goes to the Trash."
        compress.contentTintColor = App.accent
        put(compress,140,180,20)
        let usual = smallButton("Everything as usual",nil,"Every slider and colour here back to the usual",app,#selector(App.feelReset(_:)))
        usual.font = .systemFont(ofSize:11.5,weight:.medium); usual.wantsLayer = true; usual.layer?.cornerRadius = 6; usual.layer?.backgroundColor = NSColor(white:1,alpha:0.10).cgColor
        put(usual,w-196,142,24)
        let x = FrameButton(frame:.zero); x.isBordered = false; App.dressClose(x); x.toolTip = "Close"; x.setAccessibilityLabel("Close"); x.target = app; x.action = #selector(App.showFeel(_:))
        put(x,w-44,26,26)
    }
}
final class FlatView: NSView { override var isFlipped: Bool { true } }

extension App {
    /// The panel with everything that can be tuned; again, and it goes.
    @objc func showFeel(_ sender:Any?) {
        if let p = feelPanel { p.orderOut(nil); feelPanel = nil; return }
        dashboard.dismiss(); _ = Self.paintedShade
        guard let s = source ?? NSScreen.main else { return }
        let v = FeelView(frame:.zero), high = v.fill(), room = synthetic ? CGRect(x:0,y:0,width:1728,height:4000) : s.visibleFrame
        let size = CGSize(width:min(FeelView.width,room.width-20),height:min(high+FeelView.head+8,room.height-30))
        v.frame = CGRect(origin:.zero,size:size)
        v.sheet.frame = CGRect(x:0,y:0,width:FeelView.width,height:high)
        let scroll = NSScrollView(frame:CGRect(x:0,y:8,width:size.width,height:size.height-FeelView.head-8))
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.documentView = v.sheet; scroll.autoresizingMask = [.width,.height]
        v.addSubview(scroll); v.dress(self)
        v.compressBack = { [weak self] in self?.compressWanted ?? false }
        for r in v.rows { r.onChange = { [weak self] in self?.feelChanged() } }
        v.colors.onChange = { [weak self] in self?.feelChanged(colors:true) }
        v.refresh()
        let at = position(s.frame), here = synthetic ? CGPoint(x:-20000,y:-20000) : CGPoint(x:at.minX+(room.midX-s.frame.minX)-size.width/2,y:at.minY+(room.midY-s.frame.minY)-size.height/2)
        let p = LecturePanel(contentRect:CGRect(origin:here,size:size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.title = "MangoFrame advanced"; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.isMovable = true; p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        // Above the frame's own controls and the sheet a pen writes on: one can write and tune by turns.
        p.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+2)
        p.appearance = NSAppearance(named:.darkAqua); p.contentView = v
        feelPanel = p
        scroll.contentView.scroll(to:.zero)
        present(p,isolated:isolated)
    }
    /// The colours everything was last painted in.
    private static var paintedShade = (barShade.cgColor,accent.cgColor)
    func overFeel(_ m:CGPoint) -> Bool { feelPanel?.isVisible == true && feelPanel?.frame.contains(m) == true }
    @objc func feelReset(_ sender:Any?) { Feel.reset(); (feelPanel?.contentView as? FeelView)?.refresh(); feelChanged(colors:true) }
    /// Everything takes it at once.
    func feelChanged(colors:Bool = false) {
        repaintFeel()
        if colors { FrameButton.forget(); applyControlScale(Self.uiScale); laser.recolor(); syncBoardNumbers(); guide.repaint() } else { laser.redraw() }
        if board.on { gpu.change(.board) { $0.solid = self.board.clear ? Chalkboard.clear : 1 } }
        numberOutline?.needsDisplay = true
        chalkSound.sync()
        dirty = true
        if !isolated, !synthetic { Feel.save() }
    }
    /// The menus' background and the colour of what is chosen, wherever they have been painted.
    func repaintFeel() {
        let was = Self.paintedShade, now = (Self.barShade.cgColor,Self.accent.cgColor)
        guard was.0 != now.0 || was.1 != now.1 else { return }
        Self.paintedShade = now
        func paint(_ l:CALayer) {
            if l.backgroundColor == was.0 { l.backgroundColor = now.0 }
            if l.backgroundColor == was.1 { l.backgroundColor = now.1 }
            if l.borderColor == was.1 { l.borderColor = now.1 }
            l.sublayers?.forEach(paint)
        }
        func walk(_ v:NSView) { if let l = v.layer { paint(l) }; v.subviews.forEach { if $0.layer == nil { walk($0) } }; v.needsDisplay = true }
        for w in NSApp.windows where w !== feelPanel { if let v = w.contentView { walk(v) } }
        for c in columns+[laserColorColumn,cameraChoiceColumn]+penColorRows { walk(c.box) }
    }
}
