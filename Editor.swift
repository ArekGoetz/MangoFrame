import AppKit
import AVFoundation

/// A close look at the part of a video around the moment that plays: what is cut, what is proposed, and a piece one marks by
/// dragging. A click goes to that moment, or takes the proposal or the cut that lies there.
final class DetailLane: NSView {
    var plan: EditPlan? { didSet { if plan != oldValue { needsDisplay = true } } }
    var picked: Int? { didSet { if picked != oldValue { needsDisplay = true } } }
    var marked: EditPlan.Span? { didSet { if marked != oldValue { needsDisplay = true } } }
    var now = 0.0 { didSet { if now != oldValue { needsDisplay = true } } }
    /// The seconds from its left end to its right end.
    private(set) var view = EditPlan.Span(start:0,end:60)
    static let wide = 60.0
    var onMark: ((EditPlan.Span?)->Void)?, onSeek: ((Double)->Void)?, onPick: ((Int)->Void)?
    private var from: Double?, moved = false, edge: Int?
    var held: Bool { from != nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    private var track: CGRect { CGRect(x:8,y:12,width:max(1,bounds.width-16),height:max(1,bounds.height-14)) }
    func x(_ t:Double) -> CGFloat { track.minX+track.width*CGFloat((t-view.start)/max(0.001,view.end-view.start)) }
    func time(_ x:CGFloat) -> Double { view.start+Double((x-track.minX)/track.width)*(view.end-view.start) }
    /// Follows the moment that plays; a proposal stands still in the middle with what is around it.
    func follow() {
        guard let p = plan, !held else { return }
        var s: EditPlan.Span
        if let n = picked, p.proposals.indices.contains(n) {
            let a = p.proposals[n].span, wide = max(Self.wide*0.4,(a.end-a.start)*1.3+2*EditPlan.around+2), mid = (a.start+a.end)/2
            s = EditPlan.Span(start:mid-wide/2,end:mid+wide/2)
        } else {
            guard now < view.start+0.1*(view.end-view.start) || now > view.start+0.8*(view.end-view.start) || abs(view.end-view.start-min(Self.wide,p.length)) > 0.01 else { return }
            s = EditPlan.Span(start:now-0.3*Self.wide,end:now+0.7*Self.wide)
        }
        let wide = min(p.length,s.end-s.start), a = min(max(0,s.start),max(0,p.length-wide)); s = EditPlan.Span(start:a,end:a+wide)
        if s != view { view = s; needsDisplay = true }
    }
    override func draw(_ dirty:NSRect) {
        guard let p = plan else { return }
        let t = track, body = NSBezierPath(roundedRect:t,xRadius:4,yRadius:4)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        // Its seconds.
        let span = view.end-view.start, step = [1.0,2,5,10,15,30,60,120,300].first { span/$0 <= 12 } ?? 600
        for k in Int((view.start/step).rounded(.up))...max(Int((view.start/step).rounded(.up)),Int(view.end/step)) {
            let s = Double(k)*step, at = x(s)
            guard at >= t.minX-0.5, at <= t.maxX+0.5 else { continue }
            NSColor(white:1,alpha:0.4).setFill(); CGRect(x:at-0.5,y:t.minY-3,width:1,height:3).fill()
            let w = NSAttributedString(string:VideoPlayer.clock(s),attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:8.5,weight:.regular),.foregroundColor:NSColor(white:1,alpha:0.65)])
            w.draw(at:CGPoint(x:min(t.maxX-w.size().width,max(t.minX,at-w.size().width/2)),y:-1))
        }
        body.addClip()
        NSColor(white:1,alpha:0.20).setFill(); t.fill()
        func box(_ s:EditPlan.Span) -> CGRect { CGRect(x:x(s.start),y:t.minY,width:max(2,x(s.end)-x(s.start)),height:t.height) }
        for c in p.cuts where c.end > view.start && c.start < view.end {
            let r = box(c)
            NSColor(srgbRed:0.80,green:0.16,blue:0.12,alpha:0.62).setFill(); r.fill()
            let hatch = NSBezierPath(); hatch.lineWidth = 1
            for k in stride(from:r.minX-r.height,to:r.maxX,by:7) { hatch.move(to:CGPoint(x:k,y:r.minY)); hatch.line(to:CGPoint(x:k+r.height,y:r.maxY)) }
            NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect:r).addClip(); NSColor(white:0,alpha:0.28).setStroke(); hatch.stroke(); NSGraphicsContext.restoreGraphicsState()
        }
        for (n,q) in p.proposals.enumerated() where q.span.end > view.start && q.span.start < view.end {
            let r = box(q.span).insetBy(dx:1,dy:1), line = NSBezierPath(roundedRect:r,xRadius:3,yRadius:3)
            line.lineWidth = n == picked ? 2.5 : 1.2
            if q.choice != .cut { App.accent.withAlphaComponent(q.choice == .keep ? 0.06 : 0.22).setFill(); line.fill() }
            App.accent.withAlphaComponent(q.choice == .keep ? 0.35 : 1).setStroke(); line.stroke()
        }
        if let m = marked {
            let r = box(m)
            NSColor(srgbRed:0.30,green:0.66,blue:1,alpha:0.38).setFill(); r.fill()
            NSColor(srgbRed:0.55,green:0.80,blue:1,alpha:1).setFill()
            for e in [r.minX,r.maxX] { NSBezierPath(roundedRect:CGRect(x:e-2,y:t.minY,width:4,height:t.height),xRadius:2,yRadius:2).fill() }
        }
        NSColor.white.setFill(); CGRect(x:x(now)-0.75,y:t.minY,width:1.5,height:t.height).fill()
    }
    override func mouseDown(with e:NSEvent) { press(convert(e.locationInWindow,from:nil).x) }
    override func mouseDragged(with e:NSEvent) { drag(convert(e.locationInWindow,from:nil).x) }
    override func mouseUp(with e:NSEvent) { lift(convert(e.locationInWindow,from:nil).x) }
    func press(_ at:CGFloat) {
        moved = false; edge = nil; from = time(at)
        if let m = marked { if abs(x(m.start)-at) < 7 { edge = 0; from = m.end } else if abs(x(m.end)-at) < 7 { edge = 1; from = m.start } }
    }
    func drag(_ at:CGFloat) {
        guard let from, let p = plan else { return }
        let t = min(p.length,max(0,time(at)))
        if !moved, edge == nil, abs(x(from)-at) < 4 { return }
        moved = true
        marked = EditPlan.Span(start:min(from,t),end:max(from,t)); onMark?(marked); onSeek?(t)
    }
    func lift(_ at:CGFloat) {
        defer { from = nil; edge = nil }
        guard let p = plan, from != nil, !moved, edge == nil else { return }
        let t = min(p.length,max(0,time(at)))
        if let n = p.proposals.firstIndex(where:{ t >= $0.span.start && t <= $0.span.end }) { onPick?(n); return }
        marked = nil; onMark?(nil); onSeek?(t)
    }
}

/// Writes a new video without the pieces that were cut, in the same size and coding. The recording is only read.
final class CutExport {
    private var session: AVAssetExportSession?, watch: Timer?
    var running: Bool { session != nil }
    func cancel() { session?.cancelExport() }
    static let fade = 0.012
    static func compose(_ video:URL,_ kept:[EditPlan.Span]) async throws -> (AVMutableComposition,AVMutableAudioMix) {
        let from = AVURLAsset(url:video,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true]), out = AVMutableComposition(), mix = AVMutableAudioMix()
        guard let v = try await from.loadTracks(withMediaType:.video).first, let to = out.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw Failure("This video has no picture.") }
        to.preferredTransform = try await v.load(.preferredTransform)
        let whole = try await v.load(.timeRange)
        var sounds = [(AVAssetTrack,AVMutableCompositionTrack,CMTimeRange,AVMutableAudioMixInputParameters)]()
        for a in try await from.loadTracks(withMediaType:.audio) {
            guard let t = out.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else { continue }
            sounds.append((a,t,try await a.load(.timeRange),AVMutableAudioMixInputParameters(track:t)))
        }
        func time(_ s:Double) -> CMTime { CMTime(seconds:s,preferredTimescale:48_000) }
        var at = CMTime.zero
        for (n,k) in kept.enumerated() {
            let r = CMTimeRange(start:time(k.start),end:time(k.end)), mine = r.intersection(whole)
            guard mine.duration > .zero else { continue }
            try to.insertTimeRange(mine,of:v,at:at)
            for (a,t,all,p) in sounds {
                let s = r.intersection(all)
                guard s.duration > .zero else { continue }
                try t.insertTimeRange(s,of:a,at:at+(s.start-mine.start))
                // No click where two pieces meet.
                let f = time(Self.fade), end = at+mine.duration
                if n > 0 { p.setVolumeRamp(fromStartVolume:0,toEndVolume:1,timeRange:CMTimeRange(start:at,duration:f)) }
                if n < kept.count-1 { p.setVolumeRamp(fromStartVolume:1,toEndVolume:0,timeRange:CMTimeRange(start:end-f,duration:f)) }
            }
            at = at+mine.duration
        }
        mix.inputParameters = sounds.map(\.3)
        return (out,mix)
    }
    @MainActor func write(_ video:URL,_ kept:[EditPlan.Span],to target:URL,progress:@escaping (Double)->Void) async throws {
        let fm = FileManager.default
        guard !running, target.standardizedFileURL != video.standardizedFileURL else { throw Failure("The recording itself is never written over. Choose another name.") }
        let (movie,mix) = try await Self.compose(video,kept)
        guard let s = AVAssetExportSession(asset:movie,presetName:AVAssetExportPresetHEVCHighestQuality) else { throw Failure("This Mac cannot write this video.") }
        let temp = target.deletingLastPathComponent().appendingPathComponent(".edit-"+UUID().uuidString+".mp4")
        defer { try? fm.removeItem(at:temp) }
        s.outputURL = temp; s.outputFileType = .mp4; s.audioMix = mix; s.shouldOptimizeForNetworkUse = true
        session = s
        let awake = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"Saving an edited video")
        nonisolated(unsafe) let job = s
        let t = Timer(timeInterval:0.25,repeats:true) { _ in progress(Double(job.progress)) }
        RunLoop.main.add(t,forMode:.common); watch = t
        defer { t.invalidate(); watch = nil; session = nil; ProcessInfo.processInfo.endActivity(awake) }
        await withCheckedContinuation { (c:CheckedContinuation<Void,Never>) in s.exportAsynchronously { c.resume() } }
        guard s.status == .completed else { throw s.error ?? Failure(s.status == .cancelled ? "Stopped." : "The video could not be written.") }
        // It must play, and be as long as what was kept.
        let made = AVURLAsset(url:temp), long = try await made.load(.duration).seconds, want = kept.reduce(0) { $0+$1.end-$1.start }
        guard try await made.load(.isPlayable), abs(long-want) < 0.5 else { throw Failure("The edited video came out wrong and was not kept.") }
        if fm.fileExists(atPath:target.path) { _ = try fm.replaceItemAt(target,withItemAt:temp) } else { try fm.moveItem(at:temp,to:target) }
    }
}

extension SceneLog {
    /// For a video without a scene file: its silences, from its sound alone.
    /// When the picture changes in these stretches: looked at once a second, small and in gray. `much`: how much of it must change.
    static func moves(in video:URL,_ spans:[Span],much:Double) async -> [Double] {
        let g = AVAssetImageGenerator(asset:AVURLAsset(url:video))
        g.maximumSize = CGSize(width:192,height:192); g.requestedTimeToleranceBefore = CMTime(value:1,timescale:4); g.requestedTimeToleranceAfter = CMTime(value:1,timescale:4)
        var out = [Double]()
        for s in spans {
            var last: [UInt8]?
            for t in stride(from:s.start+0.1,to:s.end,by:1) {
                guard !Task.isCancelled, let i = try? await g.image(at:CMTime(seconds:t,preferredTimescale:600)).image else { continue }
                var now = [UInt8](repeating:0,count:48*27)
                let drawn = now.withUnsafeMutableBytes { b -> Bool in
                    guard let c = CGContext(data:b.baseAddress,width:48,height:27,bitsPerComponent:8,bytesPerRow:48,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return false }
                    c.interpolationQuality = .medium; c.draw(i,in:CGRect(x:0,y:0,width:48,height:27)); return true
                }
                guard drawn else { continue }
                if let last, Double(zip(last,now).reduce(0) { $0+(abs(Int($1.0)-Int($1.1)) > 16 ? 1 : 0) })/Double(now.count) > much { out.append(t-0.5) }
                last = now
            }
        }
        return out
    }
    static func listen(to video:URL) async -> File? {
        let asset = AVURLAsset(url:video)
        guard let length = try? await asset.load(.duration).seconds, length > 0 else { return nil }
        var log = SceneLog()
        if let track = try? await asset.loadTracks(withMediaType:.audio).first, let reader = try? AVAssetReader(asset:asset) {
            let out = AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,
                                                                          AVLinearPCMIsNonInterleaved:false,AVNumberOfChannelsKey:1,AVSampleRateKey:16_000])
            reader.add(out)
            if reader.startReading() {
                while let b = out.copyNextSampleBuffer() {
                    let at = CMSampleBufferGetPresentationTimeStamp(b).seconds
                    guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
                    var data = [Int16](repeating:0,count:CMBlockBufferGetDataLength(d)/2)
                    let size = data.count*2
                    guard size > 0, data.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(d,atOffset:0,dataLength:size,destination:$0.baseAddress!) }) == kCMBlockBufferNoErr else { continue }
                    // In twentieths of a second.
                    for k in stride(from:0,to:data.count,by:800) { log.hear(Array(data[k..<min(data.count,k+800)]),at:at+Double(k)/16_000) }
                }
            }
        }
        return log.file(video:video.lastPathComponent,length:length)
    }
}

extension App {
    /// After a recording: look at it now? Only on this screen, and it goes by itself.
    func offerVideo(_ video:URL,length:Double) {
        guard let crop = guide.screenCrop, guide.visible else { return }
        let k = Self.uiScale, size = CGSize(width:min(crop.width-16,(430*k).rounded()),height:(44*k).rounded())
        let bar = guide.recordPanel?.frame, y = max(crop.minY+0.10*crop.height,(bar.map { barUpright ? crop.minY : $0.maxY } ?? crop.minY)+12*k)
        let at = CGRect(x:(crop.midX-size.width/2).rounded(),y:y.rounded(),width:size.width,height:size.height)
        dropOffer()
        let p = Laser.overlay(at,level:NSWindow.Level.floating.rawValue+1)
        p.title = "MangoFrame recording saved"; p.ignoresMouseEvents = false; p.appearance = NSAppearance(named:.darkAqua)
        let v = NSView(frame:CGRect(origin:.zero,size:size)); v.wantsLayer = true
        v.layer?.backgroundColor = Self.barShade.cgColor; v.layer?.cornerRadius = 9*k
        let words = NSTextField(labelWithString:"Saved · "+VideoPlayer.clock(length))
        words.font = .monospacedDigitSystemFont(ofSize:(12*k).rounded(),weight:.semibold); words.textColor = NSColor(white:0.96,alpha:1)
        let see = EditButton("Watch and cut…",self,#selector(offerTaken(_:)),icon:"scissors"), send = EditButton("YouTube…",self,#selector(offerSent(_:)),icon:"play.rectangle"), no = EditButton("",self,#selector(offerRefused(_:)),tip:"Close",icon:"xmark")
        see.strong = true
        let row = NSStackView(views:[words,see,send,no]); row.orientation = .horizontal; row.spacing = 8*k; row.alignment = .centerY
        for b in [see,send,no] { b.scale(k) }
        // As wide as what is in it.
        row.setHuggingPriority(.required,for:.horizontal)
        let wide = min(crop.width-16,(row.fittingSize.width+24*k).rounded(.up))
        p.setFrame(CGRect(x:(crop.midX-wide/2).rounded(),y:at.minY,width:wide,height:at.height),display:false)
        v.frame = CGRect(x:0,y:0,width:wide,height:at.height); row.frame = v.bounds.insetBy(dx:12*k,dy:6*k)
        v.addSubview(row); p.contentView = v
        offer = (p,video,CACurrentMediaTime()+30)
        present(p,isolated:isolated)
    }
    func dropOffer() { offer?.panel.orderOut(nil); offer = nil }
    func stepOffer(_ now:Double,mouse:CGPoint) {
        guard let o = offer else { return }
        if o.panel.frame.contains(mouse) { offer?.until = max(o.until,now+6) }
        if now > o.until || recorder.recording || countdown != nil || !guide.visible { dropOffer() }
    }
    @objc func offerTaken(_ sender:Any?) { guard let u = offer?.video else { return }; dropOffer(); playVideo(u,editing:true) }
    @objc func offerSent(_ sender:Any?) { guard let u = offer?.video else { return }; dropOffer(); sendToYouTube(u) }
    @objc func offerRefused(_ sender:Any?) { dropOffer() }
    /// YouTube takes a file only by hand, or from programs registered with Google. So its upload page opens in the browser, and
    /// the file is selected in Finder, ready to be dragged there; its path is on the clipboard too.
    func sendToYouTube(_ video:URL) {
        let original = Compressor.original(of:video), small = Compressor.small(for:original)
        let file = FileManager.default.fileExists(atPath:small.path) ? small : video
        // The browser needs the room; the frame stays, as small as it can be.
        makeRoom()
        guard !isolated, !synthetic else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(file.path,forType:.string)
        if let page = URL(string:"https://www.youtube.com/upload") { NSWorkspace.shared.open(page) }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }
}

/// A button with words, for the player.
final class EditButton: NSButton {
    var strong = false { didSet { needsDisplay = true } }
    private var over = false
    override var mouseDownCanMoveWindow: Bool { false }
    private var words: String?
    override var toolTip: String? { get { words } set { words = newValue } }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    /// A sign before the words: an SF symbol, or "from" and "to", a bracket with the way it cuts.
    private var icon = ""
    /// Only the sign, where there is no room for words; the words are in the tip.
    var brief = false { didSet { if brief != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }
    /// A thin line around it: this can still be done.
    var ring = false { didSet { if ring != oldValue { needsDisplay = true } } }
    convenience init(_ title:String,_ target:AnyObject?,_ action:Selector,tip:String? = nil,icon:String = "") {
        self.init(frame:.zero)
        self.icon = icon
        self.title = title; self.target = target; self.action = action; toolTip = tip
        isBordered = false; setAccessibilityLabel(tip ?? title); scale(1)
    }
    private var k: CGFloat = 1
    func scale(_ k:CGFloat) { self.k = k; font = .systemFont(ofSize:(11.5*k).rounded(),weight:.semibold); invalidateIntrinsicContentSize() }
    private var shown: String { brief && !icon.isEmpty ? "" : title }
    private func sign(_ c:NSColor) -> NSImage? {
        guard !icon.isEmpty else { return nil }
        if icon == "from" || icon == "to" {
            let k = self.k, left = icon == "from"
            return NSImage(size:NSSize(width:11*k,height:13*k),flipped:false) { r in
                func x(_ v:CGFloat) -> CGFloat { left ? v*k : r.width-v*k }
                c.set()
                let b = NSBezierPath(); b.lineWidth = 1.7*k
                b.move(to:CGPoint(x:x(4.6),y:1.2*k)); b.line(to:CGPoint(x:x(1.4),y:1.2*k)); b.line(to:CGPoint(x:x(1.4),y:11.8*k)); b.line(to:CGPoint(x:x(4.6),y:11.8*k)); b.stroke()
                let t = NSBezierPath(); t.move(to:CGPoint(x:x(5.4),y:3.4*k)); t.line(to:CGPoint(x:x(10.4),y:6.5*k)); t.line(to:CGPoint(x:x(5.4),y:9.6*k)); t.close(); t.fill()
                return true
            }
        }
        return NSImage(systemSymbolName:icon,accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:((icon == "xmark" ? 9.5 : 11.5)*k).rounded(),weight:.semibold).applying(.init(paletteColors:[c])))
    }
    override var intrinsicContentSize: NSSize {
        let s = (shown as NSString).size(withAttributes:[.font:font ?? .systemFont(ofSize:11)]), i = sign(.white)?.size.width ?? 0
        return NSSize(width:((shown.isEmpty ? 0 : s.width)+i+(i > 0 && !shown.isEmpty ? 5*k : 0)+(shown.isEmpty ? 14 : 18)*k).rounded(.up),height:(24*k).rounded())
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
    }
    override func mouseEntered(with event:NSEvent) { over = true; needsDisplay = true }
    override func mouseExited(with event:NSEvent) { over = false; needsDisplay = true }
    override func draw(_ dirty:NSRect) {
        let r = bounds.insetBy(dx:0.5,dy:0.5), body = NSBezierPath(roundedRect:r,xRadius:6*k,yRadius:6*k), on = isEnabled
        (strong ? App.accent.withAlphaComponent(on ? (over ? 1 : 0.88) : 0.3) : NSColor(white:1,alpha:on ? (over ? 0.30 : 0.17) : 0.07)).setFill(); body.fill()
        if ring, !strong { App.accent.withAlphaComponent(on ? 0.95 : 0.4).setStroke(); body.lineWidth = 1.3*k; body.stroke() }
        let c = strong ? NSColor(white:0.08,alpha:on ? 1 : 0.6) : NSColor(white:1,alpha:on ? 0.96 : 0.35)
        let t = NSAttributedString(string:shown,attributes:[.font:font ?? .systemFont(ofSize:11),.foregroundColor:c]), s = shown.isEmpty ? .zero : t.size(), i = sign(c), w = i?.size.width ?? 0, gap = w > 0 && s.width > 0 ? 5*k : 0
        let x = bounds.midX-(w+gap+s.width)/2
        if let i { i.draw(in:CGRect(x:x,y:bounds.midY-i.size.height/2,width:i.size.width,height:i.size.height),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil) }
        t.draw(at:CGPoint(x:x+w+gap,y:bounds.midY-s.height/2))
    }
}
