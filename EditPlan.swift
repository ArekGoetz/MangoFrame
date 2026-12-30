import Foundation

/// What is to go from a recorded video, all in seconds. MangoFrame proposes pieces that a finished video would hardly have:
/// long silences, stretches where nothing moves, bursts of quick changes. Each is looked at and kept or cut; any other piece
/// can be cut by hand. The recording itself is never changed.
struct EditPlan: Equatable {
    typealias Span = SceneLog.Span
    enum Choice: Equatable { case open, keep, cut }
    struct Proposal: Equatable { var span: Span, why: String, choice = Choice.open }
    var length: Double
    private(set) var proposals: [Proposal]
    /// Pieces cut by hand.
    private(set) var own = [Span]()
    /// Around a proposal one sees this much, before it and after it.
    static let around = 5.0
    static let shortest = 0.2

    init(length:Double,proposals:[Proposal] = []) { self.length = length; self.proposals = proposals }
    /// Everything that goes, in order, without overlaps; crumbs between two cuts go with them.
    var cuts: [Span] {
        let all = (proposals.filter { $0.choice == .cut }.map(\.span)+own).map { Span(start:max(0,$0.start),end:min(length,$0.end)) }.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        return all.reduce(into:[]) { out,s in
            if let last = out.last, s.start <= last.end+Self.shortest { out[out.count-1].end = max(last.end,s.end) } else { out.append(s) }
        }
    }
    var kept: [Span] {
        var out = [Span](), at = 0.0
        for c in cuts { if c.start-at > 0.001 { out.append(Span(start:at,end:c.start)) }; at = c.end }
        if length-at > 0.001 { out.append(Span(start:at,end:length)) }
        return out
    }
    var saved: Double { cuts.reduce(0) { $0+$1.end-$1.start } }
    var changed: Bool { !cuts.isEmpty }
    /// Where playing goes on when it comes to a cut piece.
    func skip(_ t:Double) -> Double? { cuts.first { t >= $0.start-0.02 && t < $0.end-0.05 }?.end }
    mutating func choose(_ c:Choice,_ n:Int) { if proposals.indices.contains(n) { proposals[n].choice = c } }
    @discardableResult mutating func cut(_ s:Span) -> Bool {
        let s = Span(start:max(0,min(s.start,s.end)),end:min(length,max(s.start,s.end)))
        guard s.end-s.start >= Self.shortest else { return false }
        own.append(s); return true
    }
    /// Brings back whatever was cut at a moment.
    mutating func restore(at t:Double) {
        guard let c = cuts.first(where:{ t >= $0.start && t <= $0.end }) else { return }
        own.removeAll { $0.start < c.end && $0.end > c.start }
        for i in proposals.indices where proposals[i].choice == .cut && proposals[i].span.start < c.end && proposals[i].span.end > c.start { proposals[i].choice = .keep }
    }
    /// The next one nobody has decided on, after `n`, going round.
    func open(after n:Int) -> Int? {
        let all = proposals.indices.filter { proposals[$0].choice == .open }
        return all.first { $0 > n } ?? all.first
    }

    // MARK: all at once
    /// Silence in which nothing changes and nobody writes: what lasts longer than ten seconds is left with two.
    static var idle = 10.0, leave = 2.0
    static func silences(_ f:SceneLog.File) -> [Span] { f.sound ? f.audioPauses.filter { $0.end-$0.start > idle } : f.length > idle ? [Span(start:0,end:f.length)] : [] }
    /// The pieces that would go. `moved`: when the picture itself was seen to change.
    static func calm(_ f:SceneLog.File,moved:[Double] = []) -> [Span] {
        var busy = (f.writing ?? []).map { Span(start:$0.start-0.5,end:$0.end+0.5) }
        busy += (f.transitions.map(\.time)+(f.cameraMoves ?? []).map(\.time)+moved).map { Span(start:$0-0.5,end:$0+0.5) }
        if let still = f.still {
            var at = 0.0
            for s in still.sorted(by:{ $0.start < $1.start }) { if s.start > at { busy.append(Span(start:at,end:s.start)) }; at = max(at,s.end) }
            if at < f.length { busy.append(Span(start:at,end:f.length)) }
        }
        busy.sort { $0.start < $1.start }
        var out = [Span]()
        for p in silences(f) {
            var at = p.start
            func close(_ end:Double) { if end-at > idle { out.append(Span(start:at+leave/2,end:end-leave/2)) } }
            for b in busy where b.end > p.start && b.start < p.end { close(min(p.end,b.start)); at = max(at,b.end) }
            close(p.end)
        }
        return out
    }
    /// Cuts them all; about a proposal that lies there nobody needs to be asked any more.
    mutating func auto(_ spans:[Span]) {
        own += spans
        for i in proposals.indices where proposals[i].choice == .open && spans.contains(where:{ $0.start < proposals[i].span.end && $0.end > proposals[i].span.start }) { proposals[i].choice = .keep }
    }
    /// How much more would go.
    func gain(_ spans:[Span]) -> Double { var p = self; p.auto(spans); return p.saved-saved }

    // MARK: what is proposed
    static let silence = 2.5, whileWriting = 6.0, breath = 0.4, stillness = 8.0
    static func proposals(_ f:SceneLog.File) -> [Proposal] {
        let writing = f.writing ?? [], still = f.still ?? []
        func meet(_ a:Span,_ b:Span) -> Double { max(0,min(a.end,b.end)-max(a.start,b.start)) }
        var out = [Proposal]()
        for p in f.audioPauses {
            let first = p.start < 0.6, last = p.end > f.length-0.6
            let s = Span(start:first ? 0 : p.start+breath,end:last ? f.length : p.end-breath), long = p.end-p.start
            guard long >= silence || (first || last) && long >= 1.2 else { continue }
            let wrote = writing.reduce(0) { $0+meet($1,p) }
            // Writing in silence belongs to a lecture, unless it takes long.
            if wrote > 0.3, long < whileWriting { continue }
            let quiet = still.reduce(0) { $0+meet($1,p) } > 0.8*long, turned = f.transitions.contains { $0.time > p.start && $0.time < p.end }
            out.append(Proposal(span:s,why:first ? "Silence at the beginning" : last ? "Silence at the end" : wrote > 0.3 ? "Silence while you write" : turned ? "Silence, the screen changes" : quiet ? "Silence, nothing moves" : "Silence"))
        }
        // Without sound only the picture tells.
        if !f.sound {
            for s in still where s.end-s.start >= stillness && writing.reduce(0,{ $0+meet($1,s) }) < 0.3 {
                out.append(Proposal(span:Span(start:s.start < 0.6 ? 0 : s.start+1,end:s.end > f.length-0.6 ? f.length : s.end-1),why:"Nothing moves"))
            }
        }
        // Three or more abrupt changes, one soon after the other: windows are being looked for.
        var run = [Double]()
        func close() {
            if run.count >= 3, let a = run.first, let b = run.last, b-a <= 20 { out.append(Proposal(span:Span(start:max(0,a-0.3),end:min(f.length,b+0.5)),why:"Quick changes on the screen")) }
            run = []
        }
        for t in f.transitions.map(\.time) { if let l = run.last, t-l > 2.5 { close() }; run.append(t) }
        close()
        // Two that overlap are one.
        return out.sorted { $0.span.start < $1.span.start }.reduce(into:[]) { all,p in
            if let l = all.last, p.span.start < l.span.end {
                all[all.count-1].span.end = max(l.span.end,p.span.end)
                if !l.why.contains(p.why) { all[all.count-1].why = l.why+" · "+p.why.prefix(1).lowercased()+p.why.dropFirst() }
            } else { all.append(p) }
        }
    }
    /// 3:04 as it can stand in a file's name: 3m04s, and from an hour on 1h02m05s.
    static func span(_ s:Double) -> String {
        let t = max(0,Int(s.rounded()))
        return t >= 3600 ? String(format:"%dh%02dm%02ds",t/3600,t/60%60,t%60) : String(format:"%dm%02ds",t/60,t%60)
    }
    /// The name of the edited video: the recording's own with "_edited" and how long it is now, and a number where that is taken.
    static func name(for video:String,length:Double,taken:Set<String>) -> String {
        var stem = (video as NSString).deletingPathExtension
        for tail in ["_small"] where stem.hasSuffix(tail) { stem.removeLast(tail.count) }
        if let r = stem.range(of:"_edited([0-9]*|(_[0-9hms]+)?(_[0-9]+)?)$",options:.regularExpression) { stem.removeSubrange(r) }
        stem += "_edited_"+span(length)
        for n in 1...999 { let s = stem+(n == 1 ? "" : "_\(n)")+".mp4"; if !taken.contains(s) { return s } }
        return stem+".mp4"
    }
}
