import AppKit
import QuartzCore

/// At launch, the contours of the logo draw themselves once in the middle of the frame, then fade.
enum LogoIntro {
    static let size = CGSize(width:280,height:210)
    static let length = 2.4
    // Contour, start and duration of its stroke.
    static let steps: [(CGPath,Double,Double)] = [(Logo.body,0,1.65),(Logo.stem,1.275,0.45),(Logo.root,1.125,1.275)]

    static func panel(center:CGPoint,still:Bool) -> NSPanel {
        let frame = CGRect(x:(center.x-size.width/2).rounded(),y:(center.y-size.height/2).rounded(),width:size.width,height:size.height)
        let p = LecturePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.title = "MangoFrame logo"
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = true; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
        p.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+1)
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        let view = NSView(frame:CGRect(origin:.zero,size:size))
        view.wantsLayer = true
        // The logo's y axis points down; the view's points up.
        let k = size.width/Logo.size.width
        var place = CGAffineTransform(a:k,b:0,c:0,d:-k,tx:0,ty:size.height)
        let now = CACurrentMediaTime()
        for (dark,width) in [(true,CGFloat(5.5)),(false,CGFloat(2.6))] {
            for (path,start,duration) in steps {
                let line = CAShapeLayer()
                line.path = path.copy(using:&place)
                line.fillColor = nil
                line.strokeColor = dark ? Ink.outlineColor : Ink.coreColor
                line.lineWidth = width
                line.lineJoin = .round; line.lineCap = .round
                line.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
                if !still {
                    let a = CABasicAnimation(keyPath:"strokeEnd")
                    a.fromValue = 0; a.toValue = 1
                    a.beginTime = now+0.1+start; a.duration = duration
                    a.fillMode = .backwards
                    a.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
                    line.add(a,forKey:"draw")
                }
                view.layer?.addSublayer(line)
            }
        }
        p.contentView = view
        return p
    }
}

extension App {
    func playLogo(on screen:NSScreen? = nil) {
        guard let center = screen.map({ CGPoint(x:$0.frame.midX,y:$0.frame.midY) }) ?? source.map({ CGPoint(x:$0.frame.midX,y:$0.frame.midY) }) else { return }
        let p = LogoIntro.panel(center:center,still:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        logoPanel = p
        present(p,isolated:isolated)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1+LogoIntro.length+0.45) { [weak self] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; p.animator().alphaValue = 0 }) {
                p.orderOut(nil)
                self?.logoPanel = nil
            }
        }
    }
}
