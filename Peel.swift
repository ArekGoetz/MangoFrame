import AppKit

/// The next page peeps out of the upper right corner of the PDF when the mouse comes near, where only one page is large. A
/// click brings it, a drag pulls it in. Only on this screen: the audience sees the page when it comes.
final class Peel {
    let view = PeelView(frame:.zero), page = CALayer()
    fileprivate var out = Soft(0,pace:9), stepped = -1e9, number = -1
    /// The page as it lies there, in widths of the pane, y down.
    fileprivate(set) var place = CGRect.zero
    /// Where it was taken, and the page a click brings.
    var box = CGRect.zero, pressed: Int?
    var moving: Bool { out.moving }
    var shown: Bool { out.at > 0.5 }
    init() {
        view.wantsLayer = true; view.layer?.masksToBounds = true
        page.contentsGravity = .resize; page.minificationFilter = .trilinear; page.backgroundColor = CGColor(gray:0.95,alpha:1)
        page.borderColor = CGColor(gray:0.45,alpha:0.9); page.borderWidth = 1
        page.shadowColor = .black; page.shadowOpacity = 0.45; page.shadowRadius = 9; page.shadowOffset = CGSize(width:-3,height:-4)
        view.layer?.addSublayer(page)
    }
}
/// Takes no clicks: the pane under it does.
final class PeelView: NSView { override func hitTest(_ p:NSPoint) -> NSView? { nil } }

extension App {
    /// The page that peeps out at a point.
    func nextPage(at m:CGPoint) -> Int? {
        guard peel.shown, !laser.on, reader.shown, slab(at:m) == .pdf, let p = unitPoint(m) else { return nil }
        return peel.place.insetBy(dx:-0.01,dy:-0.01).contains(CGPoint(x:p.x,y:p.y*reader.deck.ratio)) ? peel.number : nil
    }
    func stepPeel(_ now:Double,_ mouse:CGPoint) {
        let dt = min(0.05,max(0,now-peel.stepped)), d = reader.deck, n = d.current+1; peel.stepped = now
        var want = false
        if reader.shown, pdf.on, pdf.glide == nil, !laser.on, dragging == nil, !guide.isDragging, reader.shapes.indices.contains(n), d.coming == nil, d.holding == nil, !d.swapped, d.zoom <= 1.0001, reader.mains.count == 1,
           let r = paneScreenRect(.pdf), slab(at:mouse) == .pdf, !overControls(mouse) || peel.shown {
            let near = min(peel.shown ? 200 : 130*Self.uiScale,0.3*r.width), high = min(near,0.42*r.height)
            want = CGRect(x:r.maxX-near,y:r.maxY-high,width:near,height:high).contains(mouse)
        }
        peel.out.goal = want ? 1 : 0
        if synthetic && !slowInTests { peel.out.put(peel.out.goal) } else { peel.out.step(dt,fine:0.003) }
        guard peel.out.at > 0.002, let host = pdf.surface, let r = paneScreenRect(.pdf), let crop = guide.screenCrop, reader.shapes.indices.contains(n) else {
            if !peel.view.isHidden { peel.view.isHidden = true }
            return
        }
        if peel.view.superview !== host { host.addSubview(peel.view) }
        if peel.number != n { peel.number = n; peel.page.contents = nil }
        // As large as the small page in the other corner, a good part of it in sight.
        let w = min(0.30,max(0.15,130*Self.uiScale/r.width)), a = d.aspects[n], h = w/a, o = peel.out.at, e = o*o*(3-2*o)
        let seenX = 0.62*w*e, seenY = min(0.62*h,0.35*d.ratio)*e
        peel.place = CGRect(x:1-seenX,y:seenY-h,width:w,height:h)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        peel.view.isHidden = false
        peel.view.frame = CGRect(x:r.minX-crop.minX,y:r.minY-crop.minY,width:r.width,height:r.height)
        if peel.page.contents == nil, let i = reader.thumb(n,{}) { peel.page.contents = i }
        peel.page.bounds = CGRect(x:0,y:0,width:w*r.width,height:h*r.width)
        peel.page.position = CGPoint(x:peel.place.midX*r.width,y:r.height-peel.place.midY*r.width)
        peel.page.transform = CATransform3DMakeRotation(-0.05*(1-e)-0.035,0,0,1)
        CATransaction.commit()
    }
}
