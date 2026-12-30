import AppKit
import AVFoundation

/// A plain time bar: click or drag to a moment of the video. Long pauses are shaded, places to jump to are ticks.
final class SeekBar: NSView {
    var share: CGFloat = 0 { didSet { if abs(share-oldValue) > 1e-5 { needsDisplay = true } } }
    /// As shares of the video's length.
    var ticks = [(at:CGFloat,change:Bool)]() { didSet { needsDisplay = true } }
    var quiet = [ClosedRange<CGFloat>]() { didSet { needsDisplay = true } }
    /// What is cut out.
    var gone = [ClosedRange<CGFloat>]() { didSet { needsDisplay = true } }
    var seek: ((CGFloat)->Void)?
    private(set) var held = false
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    private var track: CGRect { CGRect(x:8,y:bounds.midY-2.5,width:max(1,bounds.width-16),height:5) }
    override func draw(_ dirty:NSRect) {
        let amber = NSColor(srgbRed:1,green:0.72,blue:0.24,alpha:1), t = track, x = t.minX+t.width*min(1,max(0,share))
        NSColor(white:1,alpha:0.25).setFill(); NSBezierPath(roundedRect:t,xRadius:2.5,yRadius:2.5).fill()
        amber.setFill(); NSBezierPath(roundedRect:CGRect(x:t.minX,y:t.minY,width:x-t.minX,height:t.height),xRadius:2.5,yRadius:2.5).fill()
        NSColor(white:0,alpha:0.45).setFill()
        for q in quiet { NSBezierPath(rect:CGRect(x:t.minX+t.width*q.lowerBound,y:t.minY,width:max(1,t.width*(q.upperBound-q.lowerBound)),height:t.height)).fill() }
        NSColor(srgbRed:0.95,green:0.22,blue:0.16,alpha:1).setFill()
        for q in gone { NSBezierPath(rect:CGRect(x:t.minX+t.width*q.lowerBound,y:t.minY-1,width:max(1.5,t.width*(q.upperBound-q.lowerBound)),height:t.height+2)).fill() }
        // Tall and white for a change of the screen, short for the end of a pause.
        for k in ticks {
            let tall: CGFloat = k.change ? 15 : 9
            NSColor(white:1,alpha:k.change ? 0.95 : 0.7).setFill()
            NSBezierPath(rect:CGRect(x:(t.minX+t.width*k.at-0.75).rounded(),y:t.midY-tall/2,width:1.5,height:tall)).fill()
        }
        NSColor.white.setFill(); NSBezierPath(ovalIn:CGRect(x:x-7,y:t.midY-7,width:14,height:14)).fill()
    }
    private func pick(_ e:NSEvent) { share = min(1,max(0,(convert(e.locationInWindow,from:nil).x-track.minX)/track.width)); seek?(share) }
    override func mouseDown(with e:NSEvent) { held = true; pick(e) }
    override func mouseDragged(with e:NSEvent) { pick(e) }
    override func mouseUp(with e:NSEvent) { pick(e); held = false }
}

/// Plays a recorded video inside the frame, on this screen only, with MangoFrame's own simple controls.
final class VideoPlayer: NSObject {
    private(set) var panel: NSPanel?
    private let player = AVPlayer()
    private let picture = AVPlayerLayer()
    private let bar = NSView(), time = NSTextField(labelWithString:""), name = NSTextField(labelWithString:"")
    let seekBar = SeekBar()
    private(set) var buttons = [FrameButton]()
    private var files = [URL](), at = 0, watcher: Any?
    private(set) var shown = false
    /// Where the skip buttons go, from the scene file beside the video; empty without one.
    private(set) var stops = [SceneLog.Stop]()
    private var quiet = [SceneLog.Span](), marked = 0.0
    // MARK: cutting
    /// What is to go from the videos looked at so far; nothing is lost when the player is closed.
    private var plans = [URL:EditPlan]()
    private(set) var editing = false
    /// The proposal that is looked at.
    private(set) var picked: Int?
    let lane = DetailLane(), export = CutExport()
    private let desk = NSView(), words = NSTextField(labelWithString:"")
    private(set) var keys = [EditButton]()
    /// Playing stops here.
    private var until: Double?
    /// On the way to another moment: until then the player still tells the old one.
    private var seeking = 0
    private var saved: URL?, busyWords: String?
    /// The cut made last in each video: until the next one it can be brought back, wherever one is by then.
    private struct Last { var span: EditPlan.Span, proposal: Int?, much: Double, before: EditPlan? }
    private var lastCuts = [URL:Last]()
    /// What Auto cut would take out of each video, as soon as it is known.
    private(set) var calm = [URL:[EditPlan.Span]]()
    private let note = NSView(), noteWords = NSTextField(labelWithString:"")
    private var noteUntil = -1e9
    static let noteTime = 4.5
    var noteView: NSView { note }
    var said: String? { note.isHidden ? nil : noteWords.stringValue }
    /// The folder, and what to do with a video that has been written; the upload page.
    var onSaved: ((URL)->Void)?, onSend: ((URL)->Void)?
    private(set) var plan: EditPlan? {
        get { current.flatMap { plans[$0] } }
        set { if let u = current { plans[u] = newValue; if newValue?.cuts != nil { saved = nil } } }
    }
    var current: URL? { files.indices.contains(at) ? files[at] : nil }

    static func clock(_ s:Double) -> String {
        let t = s.isFinite ? max(0,Int(s)) : 0
        return t >= 3600 ? String(format:"%d:%02d:%02d",t/3600,t/60%60,t%60) : String(format:"%d:%02d",t/60,t%60)
    }
    /// Newest first.
    static func videos(in folder:URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey])) ?? []
        func date(_ u:URL) -> Date { (try? u.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        // A small copy counts only once its recording is gone.
        let names = Set(all.map(\.lastPathComponent))
        return all.filter { $0.pathExtension.lowercased() == "mp4" && !$0.lastPathComponent.hasPrefix(".") &&
            (!Compressor.isSmall($0) || !names.contains(Compressor.original(of:$0).lastPathComponent)) }.map { ($0,date($0)) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }
    func open(_ list:[URL],at n:Int = 0,over crop:CGRect,isolated:Bool,play:Bool = true) {
        guard !list.isEmpty else { return }
        files = list; at = max(0,min(list.count-1,n))
        if panel == nil { build(crop) }
        guard let p = panel else { return }
        shown = true
        place(crop)
        load(play:play)
        present(p,isolated:isolated)
    }
    func close() {
        guard shown else { return }
        shown = false; editing = false; desk.isHidden = true; note.isHidden = true; until = nil; seekBar.gone = []
        if buttons.count > 6 { buttons[6].contentTintColor = NSColor(white:0.96,alpha:0.95) }
        player.pause(); player.replaceCurrentItem(with:nil)
        panel?.orderOut(nil)
    }
    private func build(_ crop:CGRect) {
        let p = Laser.overlay(crop,level:NSWindow.Level.floating.rawValue+1)
        p.title = "MangoFrame video"; p.ignoresMouseEvents = false; p.appearance = NSAppearance(named:.darkAqua)
        let v = NSView(frame:CGRect(origin:.zero,size:crop.size))
        v.wantsLayer = true; v.layer?.backgroundColor = NSColor.black.cgColor
        picture.player = player; picture.videoGravity = .resizeAspect
        v.layer?.addSublayer(picture)
        bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(white:0.08,alpha:0.78).cgColor; bar.layer?.cornerRadius = 9
        v.addSubview(bar)
        desk.wantsLayer = true; desk.layer?.backgroundColor = NSColor(white:0.12,alpha:0.86).cgColor; desk.layer?.cornerRadius = 9; desk.isHidden = true
        v.addSubview(desk); desk.addSubview(lane)
        words.textColor = NSColor(white:0.96,alpha:0.96); words.lineBreakMode = .byTruncatingTail; desk.addSubview(words)
        for (title,tip,action,icon) in [("","Proposal before",#selector(before),"chevron.left"),("","Next proposal",#selector(after),"chevron.right"),("Again","See it again, with 5 seconds around it",#selector(again),"arrow.counterclockwise"),
                                        ("Keep","Leave this in the video",#selector(keepIt),"checkmark"),("Cut","Take this out of the video",#selector(cutIt),"scissors"),
                                        ("From here","The piece to cut begins at this moment",#selector(fromHere),"from"),("To here","It ends at this moment",#selector(toHere),"to"),
                                        ("Bring back","Undo the last cut, or the one at this moment",#selector(bringBack),"arrow.uturn.backward"),("Save as…","A new video without the cut pieces",#selector(save),"square.and.arrow.down"),("YouTube…","Open YouTube's upload page",#selector(send),"play.rectangle"),
                                        ("Auto cut","Shorten every silence longer than 10 seconds in which nothing changes to 2 seconds",#selector(autoCut),"wand.and.stars")] {
            let b = EditButton(title,self,action,tip:tip,icon:icon)
            keys.append(b); desk.addSubview(b)
        }
        lane.onSeek = { [weak self] t in self?.until = nil; self?.jump(to:t) }
        lane.onPick = { [weak self] n in self?.pick(n) }
        lane.onMark = { [weak self] m in if m != nil { self?.picked = nil; self?.lane.picked = nil; self?.until = nil; self?.player.pause() }; self?.refresh() }
        for (symbol,tip,action) in [("backward.end.fill","Older video",#selector(older)),("gobackward.10","Back 10 seconds",#selector(back)),
                                    ("pause.fill","Play or pause",#selector(playPause)),("goforward.10","Forward 10 seconds",#selector(forward)),
                                    ("forward.end.fill","Newer video",#selector(newer)),("xmark","Close",#selector(shut)),("scissors","Cut…",#selector(toggleEdit))] {
            let b = FrameButton()
            b.isBordered = false; b.title = ""; b.imagePosition = .imageOnly
            b.contentTintColor = NSColor(white:0.96,alpha:0.95)
            b.image = NSImage(systemSymbolName:symbol,accessibilityDescription:tip)
            b.toolTip = tip; b.setAccessibilityLabel(tip)
            b.target = self; b.action = action
            buttons.append(b); bar.addSubview(b)
        }
        seekBar.seek = { [weak self] share in
            guard let self, let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 else { return }
            self.until = nil; self.picked = nil; self.lane.picked = nil
            self.jump(to:d*Double(share))
        }
        bar.addSubview(seekBar)
        for l in [time,name] { l.textColor = NSColor(white:0.95,alpha:0.95); l.lineBreakMode = .byTruncatingMiddle; bar.addSubview(l) }
        watcher = player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:20),queue:.main) { [weak self] _ in self?.refresh() }
        note.wantsLayer = true; note.layer?.backgroundColor = App.accent.cgColor; note.isHidden = true
        noteWords.textColor = NSColor(white:0.08,alpha:1); noteWords.alignment = .center; note.addSubview(noteWords); v.addSubview(note)
        p.contentView = v
        panel = p
    }
    /// Follows the frame.
    func place(_ crop:CGRect) {
        guard shown, let p = panel, p.frame != crop || bar.frame.isEmpty else { return }
        p.setFrame(crop,display:true)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        picture.frame = CGRect(origin:.zero,size:crop.size)
        CATransaction.commit()
        let k = App.uiScale, w = min(crop.width-16,900*k), h = 62*k, side = 30*k
        bar.frame = CGRect(x:((crop.width-w)/2).rounded(),y:14*k,width:w,height:h)
        seekBar.frame = CGRect(x:6*k,y:h-26*k,width:w-12*k,height:22*k)
        let gap = 6*k, five = 5*side+4*gap
        for (i,b) in buttons.enumerated() {
            b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize:((i == 5 ? 9.5 : 15)*k).rounded(),weight:.semibold)
            b.frame = CGRect(x:i < 5 ? (w-five)/2+CGFloat(i)*(side+gap) : w-CGFloat(i-4)*(side+4*k)-6*k,y:4*k,width:side,height:side)
        }
        for l in [time,name] { l.font = .monospacedDigitSystemFont(ofSize:(11*k).rounded(),weight:.medium) }
        let room = max(0,(w-five)/2-20*k)
        time.frame = CGRect(x:12*k,y:10*k,width:room,height:16*k)
        name.frame = CGRect(x:(w+five)/2+8*k,y:10*k,width:max(0,room-2*side-12*k),height:16*k)
        // The desk stands on the bar: what is looked at, the close view, and the buttons.
        let dh = 104*k
        desk.frame = CGRect(x:bar.frame.minX,y:bar.frame.maxY+6*k,width:w,height:dh)
        words.font = .monospacedDigitSystemFont(ofSize:(11.5*k).rounded(),weight:.semibold)
        words.frame = CGRect(x:12*k,y:dh-23*k,width:w-24*k,height:17*k)
        lane.frame = CGRect(x:6*k,y:34*k,width:w-12*k,height:44*k)
        layKeys()
    }
    /// In a narrow frame the buttons come closer, and smaller if they must; where even that is not enough only their signs stay.
    private func layKeys() {
        let k = App.uiScale, w = desk.frame.width
        func need() -> CGFloat { keys.reduce(0) { $0+$1.intrinsicContentSize.width }+4*k*CGFloat(keys.count-1)+34*k }
        for b in keys { b.scale(k); b.brief = false }
        if need()*0.8 > w-12*k { for b in keys { b.brief = true } }
        let need = need(), small = min(1,(w-12*k)/need)
        var x = 6*k
        // Auto cut stands beside Cut.
        for n in Self.order where keys.indices.contains(n) {
            let b = keys[n]
            b.scale(k*small); let s = b.intrinsicContentSize
            if n == 5 || n == 8 { x += (n == 8 ? max(14*k,w-12*k-need) : 14*k)*small }
            b.frame = CGRect(x:x,y:5*k,width:s.width,height:s.height); x += s.width+4*k*small
        }
    }
    static let order = [0,1,2,3,4,10,5,6,7,8,9]
    /// Whether this file must stay where it is for now.
    func uses(_ u:URL) -> Bool { shown && (current?.standardizedFileURL == u.standardizedFileURL || export.running) }
    private func load(play:Bool) {
        guard let url = current else { return }
        player.replaceCurrentItem(with:AVPlayerItem(url:url))
        name.stringValue = url.lastPathComponent
        let scenes = SceneLog.read(beside:url)
        stops = scenes.map(SceneLog.stops) ?? []
        quiet = scenes?.audioPauses.filter { $0.end-$0.start >= SceneLog.removableLength } ?? []
        marked = 0; mark(scenes?.length ?? 0)
        let jumps = !stops.isEmpty
        for (i,symbol,tip) in [(1,jumps ? "arrow.left.to.line" : "gobackward.10",jumps ? "Previous scene" : "Back 10 seconds"),
                               (3,jumps ? "arrow.right.to.line" : "goforward.10",jumps ? "Next scene" : "Forward 10 seconds")] {
            buttons[i].image = NSImage(systemSymbolName:symbol,accessibilityDescription:tip)
            buttons[i].toolTip = tip; buttons[i].setAccessibilityLabel(tip)
        }
        buttons[0].isEnabled = at < files.count-1; buttons[4].isEnabled = at > 0
        until = nil; picked = nil; saved = nil; busyWords = nil; lane.marked = nil; lane.picked = nil; lane.now = 0
        if editing { prepare(scenes) }
        if play { player.play() }
        refresh()
    }
    /// Puts the marks on the bar, for a video this long.
    private func mark(_ length:Double) {
        guard length.isFinite, length > 0, abs(length-marked) > 0.05 else { if length <= 0 { seekBar.ticks = []; seekBar.quiet = [] }; return }
        marked = length
        func share(_ t:Double) -> CGFloat { CGFloat(min(1,max(0,t/length))) }
        seekBar.ticks = stops.map { (share($0.time),$0.change) }
        seekBar.quiet = quiet.filter { $0.end > $0.start }.map { share($0.start)...share($0.end) }
    }
    private func refresh() {
        guard shown else { return }
        let now = player.currentTime().seconds, all = player.currentItem?.duration.seconds ?? 0
        if all.isFinite, all > 0 { mark(all) }
        if player.rate > 0, seeking == 0 {
            if let end = until, now >= end { until = nil; player.pause() }
            // What is cut is left out, except while one decides about it.
            else if editing, until == nil, let next = plan?.skip(now) { if all.isFinite, next >= all-0.1 { player.pause() } else { jump(to:next) } }
        }
        if editing { showDesk(now) }
        if !seekBar.held { seekBar.share = all.isFinite && all > 0 ? CGFloat(now/all) : 0 }
        time.stringValue = Self.clock(now)+" / "+Self.clock(all)
        buttons[2].image = NSImage(systemSymbolName:player.rate > 0 ? "pause.fill" : "play.fill",accessibilityDescription:"Play or pause")
    }
    private func jump(to s:Double) {
        seeking += 1
        player.seek(to:CMTime(seconds:max(0,s),preferredTimescale:600),toleranceBefore:CMTime(value:1,timescale:30),toleranceAfter:CMTime(value:1,timescale:30)) { [weak self] _ in
            DispatchQueue.main.async { self?.seeking -= 1 }
        }
        DispatchQueue.main.async { self.refresh() }
    }
    /// Where a skip lands: the next or the previous place, however far; past the last one the end, before the first the start.
    static func skip(from now:Double,_ stops:[SceneLog.Stop],length:Double,forward:Bool) -> Double {
        guard !stops.isEmpty else { return forward ? min(length,now+10) : max(0,now-10) }
        return forward ? stops.first { $0.time > now+0.3 }?.time ?? length : stops.last { $0.time < now-1.5 }?.time ?? 0
    }
    private func skip(_ forward:Bool) {
        let all = player.currentItem?.duration.seconds ?? 0
        jump(to:Self.skip(from:player.currentTime().seconds,stops,length:all.isFinite ? all : 0,forward:forward))
    }
    @objc private func back() { skip(false) }
    @objc private func forward() { skip(true) }
    @objc private func playPause() {
        if player.rate > 0 { player.pause() }
        else {
            let all = player.currentItem?.duration.seconds ?? 0
            if all.isFinite, all > 0, player.currentTime().seconds > all-0.2 { jump(to:0) }
            player.play()
        }
        refresh()
    }
    @objc private func older() { if at < files.count-1 { at += 1; load(play:true) } }
    @objc private func newer() { if at > 0 { at -= 1; load(play:true) } }
    @objc private func shut() { close() }

    // MARK: cutting
    @objc private func toggleEdit() { edit(!editing) }
    func edit(_ on:Bool) {
        guard shown, on != editing else { return }
        editing = on; desk.isHidden = !on; note.isHidden = true
        buttons[6].contentTintColor = on ? App.accent : NSColor(white:0.96,alpha:0.95)
        until = nil; picked = nil; lane.picked = nil; lane.marked = nil
        if on, let u = current { prepare(SceneLog.read(beside:u)) } else { seekBar.gone = [] }
        refresh()
    }
    /// The proposals: from the scene file, or, without one, from the sound, which takes a moment.
    private func prepare(_ scenes:SceneLog.File?) {
        guard let u = current else { return }
        if plans[u] != nil { begin(); return }
        func look(_ f:SceneLog.File) {
            // What MangoFrame itself moved, a page or a board, is not in the scene file: the video is looked at, too.
            let quiet = EditPlan.silences(f), much = f.still == nil ? 0.015 : 0.12
            guard calm[u] == nil, !quiet.isEmpty else { return }
            Task { @MainActor in
                let moved = await Task.detached(priority:.userInitiated) { await SceneLog.moves(in:u,quiet,much:much) }.value
                calm[u] = EditPlan.calm(f,moved:moved); refresh()
            }
        }
        func start(_ f:SceneLog.File) { look(f); plans[u] = EditPlan(length:f.length,proposals:EditPlan.proposals(f)); if current == u, editing { busyWords = nil; begin() } }
        // An edited copy has no scene file of its own, and must not take its original's.
        if let scenes, scenes.length > 0, Compressor.original(of:u).lastPathComponent == scenes.video || scenes.video == u.lastPathComponent { start(scenes); return }
        busyWords = "Listening for silences…"
        Task { @MainActor in
            let f = await Task.detached(priority:.userInitiated) { await SceneLog.listen(to:u) }.value
            if let f { start(f) } else if current == u { busyWords = "This video cannot be read." }
            refresh()
        }
    }
    private func begin() { lane.plan = plan; if let n = plan?.open(after:-1) { pick(n) }; refresh() }
    /// For the checks: a plan as if the video had led to it.
    func adopt(_ p:EditPlan,calm c:[EditPlan.Span] = []) { if let u = current { plans[u] = p; lane.plan = p; busyWords = nil; calm[u] = c } }
    var deskView: NSView { desk }
    /// Goes to a proposal and plays it with five seconds before it and after it.
    func pick(_ n:Int) {
        guard let p = plan, p.proposals.indices.contains(n) else { return }
        picked = n; lane.picked = n; lane.marked = nil
        let s = p.proposals[n].span
        jump(to:max(0,s.start-EditPlan.around)); until = min(p.length-0.05,s.end+EditPlan.around)
        player.play(); refresh()
    }
    private func step(_ d:Int) {
        guard let p = plan, !p.proposals.isEmpty else { return }
        let count = p.proposals.count
        pick(((picked ?? (d > 0 ? -1 : 0))+d+count)%count)
    }
    @objc private func before() { step(-1) }
    @objc private func after() { step(1) }
    @objc private func again() { if let n = picked { pick(n) } else if let m = lane.marked, let p = plan { jump(to:max(0,m.start-EditPlan.around)); until = min(p.length-0.05,m.end+EditPlan.around); player.play() } }
    private func decide(_ c:EditPlan.Choice) {
        guard var p = plan, let n = picked else { return }
        let had = p.saved
        p.choose(c,n); plan = p; lane.plan = p
        if c == .cut { didCut(p.proposals[n].span,n,p.saved-had) }
        if let next = p.open(after:n) { pick(next) } else { picked = nil; lane.picked = nil; until = nil; player.pause(); refresh() }
    }
    @objc private func keepIt() { if picked != nil { decide(.keep) } else { lane.marked = nil; refresh() } }
    @objc private func cutIt() {
        if picked != nil { decide(.cut); return }
        guard let m = lane.marked, var p = plan else { return }
        let had = p.saved
        guard p.cut(m) else { return }
        plan = p; lane.plan = p; lane.marked = nil
        didCut(m,nil,p.saved-had)
        // The place where it is gone, as it will be.
        until = nil; jump(to:max(0,m.start-3)); player.play(); refresh()
    }
    /// Every long silence in which nothing changes goes down to two seconds.
    @objc private func autoCut() {
        guard let u = current, var p = plan, let c = calm[u], p.gain(c) > 0.5, let first = c.first else { return }
        let was = p, much = p.gain(c)
        p.auto(c); plan = p; lane.plan = p; lane.marked = nil; picked = nil; lane.picked = nil; until = nil
        didCut(first,nil,much,before:was,places:c.count)
        player.pause(); jump(to:max(0,first.start-3))
        if let n = p.open(after:-1) { pick(n) } else { refresh() }
    }
    private func didCut(_ s:EditPlan.Span,_ n:Int?,_ much:Double,before:EditPlan? = nil,places:Int = 1) {
        guard let u = current, let p = plan else { return }
        lastCuts[u] = Last(span:s,proposal:n,much:much,before:before)
        say(String(format:"− %.1f s",much)+(places > 1 ? " in \(places) places" : "")+"   "+Self.clock(p.length)+" → "+Self.clock(p.length-p.saved))
    }
    /// A few words above the buttons, for some seconds.
    private func say(_ t:String) {
        noteWords.stringValue = t; noteUntil = CACurrentMediaTime()+Self.noteTime
        let k = App.uiScale
        noteWords.font = .monospacedDigitSystemFont(ofSize:(14*k).rounded(),weight:.bold)
        let s = noteWords.intrinsicContentSize, over = keys.count > 4 ? desk.frame.minX+keys[4].frame.midX : desk.frame.midX, w = s.width+24*k, h = s.height+12*k
        note.frame = CGRect(x:min(max(desk.frame.minX,over-w/2),desk.frame.maxX-w).rounded(),y:(desk.frame.maxY+8*k).rounded(),width:w.rounded(.up),height:h.rounded(.up))
        noteWords.frame = CGRect(x:0,y:6*k,width:note.frame.width,height:s.height)
        note.layer?.cornerRadius = 8*k; note.isHidden = false
        DispatchQueue.main.asyncAfter(deadline:.now()+Self.noteTime+0.1) { [weak self] in self?.refresh() }
    }
    /// What Bring back would bring back now: the proposal one looks at, the cut one stands in, or else the last one made.
    private func undoable(_ now:Double) -> (span:EditPlan.Span,proposal:Int?,last:Bool,much:Double)? {
        guard let p = plan else { return nil }
        if let n = picked, p.proposals.indices.contains(n), p.proposals[n].choice == .cut { let s = p.proposals[n].span; return (s,n,false,s.end-s.start) }
        let last = current.flatMap { lastCuts[$0] }.flatMap { l -> (span:EditPlan.Span,proposal:Int?,last:Bool,much:Double)? in
            let middle = (l.span.start+l.span.end)/2
            return p.cuts.contains { middle >= $0.start && middle <= $0.end } ? (l.span,l.proposal,true,l.before == nil ? l.span.end-l.span.start : l.much) : nil
        }
        if player.rate == 0, let c = p.cuts.first(where:{ now >= $0.start && now <= $0.end }), last.map({ $0.span.start >= c.start-0.01 && $0.span.end <= c.end+0.01 }) != true { return (c,nil,false,c.end-c.start) }
        return last
    }
    private var moment: Double { player.currentTime().seconds }
    private func mark(_ s:Double,_ e:Double) { picked = nil; lane.picked = nil; until = nil; lane.marked = EditPlan.Span(start:min(s,e),end:max(s,e)); refresh() }
    @objc private func fromHere() { let t = moment, e = lane.marked?.end ?? t; mark(t,e > t ? e : min(plan?.length ?? t,t+0.01)) }
    @objc private func toHere() { let t = moment, s = lane.marked?.start ?? max(0,t-5); player.pause(); mark(s < t ? s : max(0,t-5),t) }
    @objc private func bringBack() {
        guard var p = plan, let b = undoable(moment) else { return }
        let had = p.saved
        if b.last, let u = current, let was = lastCuts[u]?.before {
            // All that Auto cut had taken out.
            p = was; plan = p; lane.plan = p; lastCuts[u] = nil
            say(String(format:"+ %.1f s",had-p.saved)+"   "+Self.clock(p.length-p.saved)); refresh(); return
        }
        if let n = b.proposal { p.choose(b.last ? .open : .keep,n) } else { p.restore(at:(b.span.start+b.span.end)/2) }
        plan = p; lane.plan = p
        if let u = current, b.last { lastCuts[u] = nil }
        say(String(format:"+ %.1f s",had-p.saved)+"   "+Self.clock(p.length-p.saved))
        // The last cut is there again to be decided on: its proposal, or the piece as it was marked.
        if b.last { if let n = b.proposal { pick(n) } else { until = nil; jump(to:max(0,b.span.start-2)); mark(b.span.start,b.span.end) } }
        refresh()
    }
    /// What the desk says and which of its buttons do something.
    private func showDesk(_ now:Double) {
        let p = plan
        lane.now = now; lane.follow()
        if let p, p.length > 0 { let l = p.length; let gone = p.cuts.map { CGFloat($0.start/l)...CGFloat($0.end/l) }; if seekBar.gone != gone { seekBar.gone = gone } }
        func span(_ s:EditPlan.Span) -> String { Self.clock(s.start)+"–"+Self.clock(s.end)+String(format:" (%.1f s)",s.end-s.start) }
        var text = ""
        if let b = busyWords { text = b }
        else if let p {
            let left = p.proposals.filter { $0.choice == .open }.count
            if let n = picked, p.proposals.indices.contains(n) {
                let q = p.proposals[n]
                text = "\(n+1) of \(p.proposals.count) · \(q.why) · \(span(q.span)) · "+(q.choice == .open ? "keep or cut?" : q.choice == .cut ? "cut" : "kept")
            } else if let m = lane.marked { text = "Marked \(span(m)) · Cut takes it out" }
            else if let s = saved { text = "Saved as "+s.lastPathComponent }
            else { text = p.changed ? "\(p.cuts.count) cut\(p.cuts.count == 1 ? "" : "s"), \(Self.clock(p.length)) becomes \(Self.clock(p.length-p.saved))"+(left > 0 ? " · \(left) proposals left" : "") : p.proposals.isEmpty ? "Nothing to propose. Drag over a piece to mark it." : left > 0 ? "\(left) proposals. Or drag over a piece to mark it." : "Nothing is cut." }
        }
        if words.stringValue != text { words.stringValue = text }
        let some = p?.proposals.isEmpty == false, back = undoable(now), here = back != nil, busy = busyWords != nil
        // It says how much it would bring back.
        let name = back.map { String(format:"Bring back %.1f s",$0.much) } ?? "Bring back"
        if keys[7].title != name { keys[7].title = name; layKeys() }
        if keys[7].ring != here { keys[7].ring = here }
        let more = current.flatMap { calm[$0] }.flatMap { c in p.map { $0.gain(c) } } ?? 0, offer = more > 0.5
        let auto = offer ? String(format:"Auto cut %.0f s",more) : "Auto cut"
        if keys[10].title != auto { keys[10].title = auto; layKeys() }
        if keys[10].ring != offer { keys[10].ring = offer }
        if !note.isHidden, CACurrentMediaTime() > noteUntil { note.isHidden = true }
        let on = [some,some,picked != nil || lane.marked != nil,picked != nil || lane.marked != nil,picked != nil || lane.marked != nil,p != nil,p != nil,here,p?.changed == true && !busy,!busy,offer && !busy]
        for (b,o) in zip(keys,on) where b.isEnabled != o { b.isEnabled = o; b.needsDisplay = true }
        let ready = p?.changed == true && p?.open(after:-1) == nil && saved == nil
        if keys[8].strong != ready { keys[8].strong = ready }
        if keys[4].strong != (picked != nil || lane.marked != nil) { keys[4].strong = picked != nil || lane.marked != nil }
    }
    @objc private func save() {
        guard let u = current, let p = plan, p.changed, !export.running else { return }
        player.pause(); until = nil
        let folder = u.deletingLastPathComponent(), taken = Set((try? FileManager.default.contentsOfDirectory(atPath:folder.path)) ?? [])
        NSApp.activate(ignoringOtherApps:true)
        let o = NSSavePanel(); o.allowedContentTypes = [.mpeg4Movie]; o.directoryURL = folder; o.nameFieldStringValue = EditPlan.name(for:u.lastPathComponent,length:p.length-p.saved,taken:taken); o.level = .modalPanel
        guard o.runModal() == .OK, let to = o.url else { return }
        write(u,p,to:to)
    }
    func write(_ u:URL,_ p:EditPlan,to target:URL,done:((Error?)->Void)? = nil) {
        busyWords = "Saving…"; refresh()
        Task { @MainActor in
            var wrong: Error?
            // The small copy is for uploading; the cuts are made in the recording, if it is still there.
            let original = Compressor.original(of:u), from = FileManager.default.fileExists(atPath:original.path) ? original : u
            do {
                try await export.write(from,p.kept,to:target) { [self] s in busyWords = "Saving… \(Int(s*100)) %"; refresh() }
                if current == u { saved = target; busyWords = nil }
                onSaved?(target)
            } catch { wrong = error; if current == u { busyWords = "Not saved: "+error.localizedDescription } }
            refresh(); done?(wrong)
        }
    }
    @objc private func send() {
        guard let u = saved ?? current else { return }
        player.pause(); let f = onSend; close(); f?(u)
    }
}

extension App {
    var videosFolder: URL { videosBase.appendingPathComponent(ClipWriter.folderName,isDirectory:true) }
    /// The last video, inside the frame. Older ones are one click away.
    func openLastVideo() {
        guard !recorder.recording, !recorder.finishing, countdown == nil, let crop = guide.screenCrop else { return }
        let list = VideoPlayer.videos(in:videosFolder)
        guard !list.isEmpty else { error = "No videos yet."; dashboard.refresh(); return }
        laser.set(nil)
        videoPlayer.open(list,over:crop,isolated:isolated)
    }
    /// One of the videos of this app, with the older and newer ones a click away, or any other by itself.
    func playVideo(_ u:URL,editing:Bool = false) {
        guard !recorder.recording, !recorder.finishing, countdown == nil, let crop = guide.screenCrop else { return }
        let list = VideoPlayer.videos(in:videosFolder), n = list.firstIndex { $0.standardizedFileURL == u.standardizedFileURL }
        laser.set(nil)
        videoPlayer.onSaved = { [weak self] made in
            guard let self else { return }
            self.lastRecording = made
            if self.compressWanted, !self.isolated, !self.synthetic { self.compress(made) }
            self.syncFrameRecorder()
        }
        videoPlayer.onSend = { [weak self] in self?.sendToYouTube($0) }
        videoPlayer.open(n != nil ? list : [u],at:n ?? 0,over:crop,isolated:isolated,play:!editing)
        if editing { videoPlayer.edit(true) }
    }
}
