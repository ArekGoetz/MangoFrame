import AppKit

// Synthetic only: strokes come from formulas, never from the mouse or a real window.
extension App {
    func checkInk(_ expect:(Bool,String)->Void) {
        // A hand that wavers a little: slow drift plus fine jitter, always the same.
        func drawn(_ v:[CGPoint],wobble:CGFloat = 1,gap:Int = 0) -> [CGPoint] {
            let p = InkShape.resample(v,160)
            return p.indices.dropLast(gap).map { i in
                let t = CGFloat(i)
                return CGPoint(x:p[i].x+wobble*(sin(t*0.13)+0.35*sin(t*2.1)),y:p[i].y+wobble*(cos(t*0.11)+0.35*cos(t*2.7)))
            }
        }
        func oval(_ a:CGFloat,_ b:CGFloat) -> [CGPoint] {
            (0...80).map { let t = CGFloat($0)/80*2*CGFloat.pi; return CGPoint(x:400+a*cos(t),y:300+b*sin(t)) }
        }
        func corners(_ n:Int,_ r:CGFloat) -> [CGPoint] {
            (0...n).map { let t = 0.4+CGFloat($0)/CGFloat(n)*2*CGFloat.pi; return CGPoint(x:400+r*cos(t),y:300+r*sin(t)) }
        }
        func name(_ s:InkShape?) -> String {
            switch s {
            case .line?: return "line"
            case .arrow?: return "arrow"
            case .circle?: return "circle"
            case .rectangle?: return "rectangle"
            case .polygon(let v)?: return "polygon \(v.count)"
            case .closed?: return "closed"
            case nil: return "freehand"
            }
        }
        let box = [CGPoint(x:200,y:200),CGPoint(x:440,y:200),CGPoint(x:440,y:320),CGPoint(x:200,y:320),CGPoint(x:200,y:200)]
        let cases: [(String,[CGPoint],String)] = [
            ("straight line",[CGPoint(x:100,y:100),CGPoint(x:400,y:190)],"line"),
            ("circle",oval(110,110),"circle"),("rectangle",box,"rectangle"),
            ("triangle",corners(3,130),"polygon 3"),("pentagon",corners(5,130),"polygon 5"),("hexagon",corners(6,130),"polygon 6"),
            ("ellipse",oval(150,75),"closed"),
            ("arc",(0...40).map { let t = CGFloat($0)/10; return CGPoint(x:300+90*cos(t),y:300+90*sin(t)) },"freehand"),
            ("wave",(0...60).map { let t = CGFloat($0); return CGPoint(x:100+5*t,y:300+40*sin(t/8)) },"freehand"),
            ("check mark",[CGPoint(x:100,y:300),CGPoint(x:140,y:360),CGPoint(x:240,y:220)],"freehand"),
            ("figure eight",(0...80).map { let t = CGFloat($0)/80*2*CGFloat.pi; return CGPoint(x:300+110*sin(t),y:300+80*sin(2*t)) },"freehand"),
            ("small letter",oval(9,11),"freehand")]
        for (label,points,want) in cases {
            let got = name(InkShape.recognize(drawn(points)))
            expect(got == want,"\(label) becomes \(want)"+(got == want ? "" : ", got "+got))
        }
        expect(InkShape.recognize(drawn(oval(110,110),gap:40)) == nil,"a circle left open stays freehand")
        if case let .line(a,b)? = InkShape.recognize(drawn([CGPoint(x:100,y:100),CGPoint(x:400,y:105)],wobble:0.5)) {
            expect(a.y == b.y,"a nearly level line becomes level")
        } else { expect(false,"nearly level line recognized") }
        if case let .rectangle(v)? = InkShape.recognize(drawn(box)) {
            let far = drawn(box).map { p in (0..<4).map { InkShape.distance(p,v[$0],v[($0+1)%4]) }.min()! }.max()!
            expect(far <= 0.04*hypot(250,130),"the correction stays within 4%")
        } else { expect(false,"rectangle recognized") }

        // Look and timing.
        expect(abs(Ink.width(windowHeight:1200)-6.75) < 1e-9 && abs(Ink.width(windowHeight:300)-4.5) < 1e-9 && abs(Ink.width(windowHeight:1200,kind:.pen(.ballpoint))-3.375) < 1e-9 &&
               abs(Ink.width(windowHeight:1200,color:0)-2.25*6.75) < 1e-9 && Ink.opacity(.laser,0) == 0.60 &&
               Ink.opacity(.laser) == 0.70 && Ink.opacity(.pen(.chalk)) == 1,"yellow 2.25 times as wide and 40% transparent; laser 1.5/400 of the window height and 30% transparent; pen half as wide, solid")
        let when = [0,0.25,0.5,0.75,1.0], begun = Ink.vanish(0,at:when), middle = Ink.vanish(0.5,at:when), last = Ink.vanish(1,at:when)
        expect(Ink.life(0) == 6 && Ink.stay == 3 && begun.allSatisfy { $0 == 1 } && last.allSatisfy { $0 == 0 } && middle[0] == 0 && middle[4] == 1 && middle[2] > 0.2 && middle[2] < 0.8,"yellow stays 3 seconds and vanishes within the next 3, from its beginning on and softly")
        expect(Ink.life(1) == 30 && Ink.fade(age:0) == 1 && Ink.fade(age:15) > 0.8 && Ink.fade(age:27) < 0.35 && Ink.fade(age:30) == 0,"cyan fades as a whole within 30 seconds")
        func zigzag(_ n:Int,_ x:CGFloat,_ y:CGFloat) -> [CGPoint] { (0...n*10).map { i in CGPoint(x:x+60*sin(CGFloat(i)/10*CGFloat.pi),y:y+CGFloat(i)*0.4) } }
        expect(InkShape.scribble(zigzag(4,300,300)) != nil && InkShape.scribble(zigzag(3,300,300)) == nil &&
               InkShape.scribble((0...60).map { CGPoint(x:CGFloat($0)*5,y:300+30*abs(CGFloat($0%8)-4)) }) == nil,"five quick back-and-forth passes, not a zigzag line, mean erase")
        let steady = (0..<8).map { CGPoint(x:CGFloat($0)*8,y:0) }, times = (0..<8).map { Double($0)*0.008 }
        let tips = Ink.predict(steady,times)
        expect(tips.count == 2 && tips[0].x > 56 && tips[1].x > tips[0].x && tips[1].x <= 56+18.001 && tips.allSatisfy { abs($0.y) < 1e-9 },"two predicted samples ahead, straight on")
        let arc = (0..<10).map { CGPoint(x:100*cos(CGFloat($0)*0.08),y:100*sin(CGFloat($0)*0.08)) }, arcTimes = (0..<10).map { Double($0)*0.008 }
        let bent = Ink.predict(arc,arcTimes)
        expect(bent.count == 2 && hypot(bent[1].x,bent[1].y) < 101.5,"a curving stroke is predicted along its curve")
        expect(Ink.predict([CGPoint(x:5,y:5),CGPoint(x:5,y:5),CGPoint(x:5,y:5),CGPoint(x:5,y:5)],[0,0.02,0.04,0.06]).isEmpty,"no prediction while the pen rests")
        // Figures go level and plumb; looping handwriting stays as written.
        if case let .line(u,v)? = InkShape.recognize((0...40).map { CGPoint(x:CGFloat($0)*5,y:CGFloat($0)*5*0.03) }) {
            expect(abs(u.y-v.y) < 1e-9 && u == CGPoint(x:0,y:0),"a line within 4° of level becomes level, turned about its start")
        } else { expect(false,"a line within 4° of level becomes level") }
        if case let .line(u,v)? = InkShape.recognize((0...40).map { CGPoint(x:CGFloat($0)*5*cos(0.55),y:CGFloat($0)*5*sin(0.55)) }) {
            expect(abs(atan2(v.y-u.y,v.x-u.x)-CGFloat.pi/6) < 1e-6,"a line within 4° of a clock direction (30°) snaps to it")
        } else { expect(false,"a line near 30° snaps to the clock direction") }
        let ring = (0...96).map { i -> CGPoint in let t = CGFloat(i)/96*2*CGFloat.pi*0.97; return CGPoint(x:300+80*cos(t),y:300+80*sin(t)) }
        if case let .circle(c,r)? = InkShape.recognize(ring,slowStart:true) {
            expect(abs(hypot(ring[0].x-c.x,ring[0].y-c.y)-r) < 1e-6 && abs(hypot(ring[96].x-c.x,ring[96].y-c.y)-r) < 1e-6,"a nearly closed loop becomes a circle through its start and end")
            expect(Ink.path(.circle(c,r)).boundingBoxOfPath.contains(c),"with a dot at its centre")
        } else { expect(false,"a nearly closed loop becomes a circle") }
        // A loop whose ends lie at different distances from its middle: the circle stays on the drawing.
        var worst: CGFloat = 0
        for k in 0..<24 {
            let drift = CGFloat(k%6)*0.05-0.125, short = CGFloat(k%4)*0.12-0.12, turn = CGFloat(k)*0.7
            let loop = (0...96).map { i -> CGPoint in
                let u = CGFloat(i)/96, t = turn+u*(2*CGFloat.pi-short), r = 100*(1+drift*u+0.03*cos(2*t))
                return CGPoint(x:300+r*cos(t),y:300+r*sin(t))
            }
            let f = InkShape.circleFit(loop)
            worst = max(worst,loop.map { abs(hypot($0.x-f.centre.x,$0.y-f.centre.y)-f.radius) }.reduce(0,+)/97)
        }
        expect(worst < 9,"the circle stays close to the drawn loop: \(String(format:"%.1f",worst)) of 100 points away on average at worst")
        let quad = InkShape.resample([CGPoint(x:0,y:0),CGPoint(x:200,y:7),CGPoint(x:195,y:127),CGPoint(x:-5,y:120),CGPoint(x:0,y:0)],120)
        if case let .rectangle(v)? = InkShape.recognize(quad,hold:3) { expect(abs(v[0].y-v[1].y) < 0.5 || abs(v[0].x-v[1].x) < 0.5,"held 3 s, a rectangle leaning 2° is set level") }
        else { expect(false,"held 3 s, a rectangle leaning 2° is set level") }
        let unheld = InkShape.recognize(quad)
        expect(unheld.map { s -> Bool in if case let .rectangle(v) = s { return abs(v[0].y-v[1].y) > 0.5 && abs(v[0].x-v[1].x) > 0.5 }; return true } ?? true,"without a hold a polygon keeps its own slant")
        // Held 5 s: the obvious figure. A rough loop that fills its box becomes a level rectangle through the held end.
        let rough = InkShape.resample([CGPoint(x:0,y:0),CGPoint(x:160,y:10),CGPoint(x:150,y:110),CGPoint(x:-10,y:100),CGPoint(x:4,y:30)],120)
        if case let .rectangle(v)? = InkShape.recognize(rough,hold:6) {
            expect(abs(v[0].y-v[1].y) < 1e-9 && abs(v[0].x-v[3].x) < 1e-9 && (abs(v[0].x-4) < 1e-6 || abs(v[1].x-4) < 1e-6),"held 5 s, a rough loop becomes a level rectangle whose edge passes the held point")
        } else { expect(false,"held 5 s, a rough loop becomes a rectangle") }
        let wobble = (0...60).map { i -> CGPoint in let x = CGFloat(i)*5; return CGPoint(x:x,y:x*0.55+12*sin(CGFloat(i)/3)) }
        if case let .line(u,_)? = InkShape.recognize(wobble,hold:6) { expect(u == wobble[0],"held 5 s, a wobbly stroke becomes a straight segment from its start") }
        else { expect(false,"held 5 s, a wobbly stroke becomes a straight segment") }
        let curly = (0...240).map { i -> CGPoint in let t = CGFloat(i)/240*2*CGFloat.pi; return CGPoint(x:60*cos(t)+9*cos(9*t),y:60*sin(t)+9*sin(9*t)) }
        expect(InkShape.recognize(curly) == nil,"a loop full of curls is handwriting, not a figure")

        // A stroke over a pretend window, in the output and on this screen.
        let look = laser.locate, old = framing.crop, now = CACurrentMediaTime()
        var window: CGRect? = CGRect(x:50,y:50,width:500,height:800)
        laser.locate = { _ in window }
        defer { laser.locate = look; laser.clear(); framing.setCrop(old); setPattern(); draw(CACurrentMediaTime()) }
        gpu.accept(Frame(buffer:pattern(CGSize(width:960,height:540)).buffer,time:0,pattern:false))
        framing.setCrop(CGRect(x:0,y:0,width:640,height:360))
        let far = CGPoint(x:-9000,y:-9000)
        let clean = gpu.probe(framing,w:640,h:360)
        func pixel(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { (0..<3).map { Int(b[4*(y*640+x)+$0]) } }
        // Yellow at 60% over the light picture behind it (BGR).
        func amber(_ p:[Int]) -> Bool { p[2] > 140 && p[2]-p[0] > 90 && p[1] > 150 }
        laser.begin(CGPoint(x:100,y:100),at:now,under:Laser.Under(id:7,box:window!))
        for i in 1...40 { laser.extend(CGPoint(x:100+CGFloat(i)*5,y:100),at:now+Double(i)*0.01) }
        laser.tick(now+0.4,mouse:far)
        expect(laser.drawing && amber(pixel(gpu.probe(framing,w:640,h:360),200,100)),"a stroke reaches the output while it is drawn")
        laser.end(at:now+0.41)
        laser.tick(now+0.45,mouse:far)
        expect(name(laser.lastShape) == "line" && !laser.drawing,"release turns it into a line")
        window = CGRect(x:80,y:110,width:500,height:800)
        laser.tick(now+0.6,mouse:far)
        let moved = gpu.probe(framing,w:640,h:360)
        expect(amber(pixel(moved,230,160)) && pixel(moved,200,100) == pixel(clean,200,100),"the stroke follows its window")
        expect(laser.stroke(near:CGPoint(x:230,y:165)) != nil && laser.stroke(near:CGPoint(x:230,y:200)) == nil,"the mouse finds a stroke only when close")
        if let s = source {
            let at = position(s.frame)
            laser.tick(now+0.7,mouse:CGPoint(x:at.minX+230,y:at.maxY-160))
            expect(laser.held == nil && laser.tools?.isVisible != true,"a laser stroke has no × or other handle: it disappears by itself")
            laser.tick(now+1.5,mouse:far)
        }
        window = nil
        laser.tick(now+1.7,mouse:far)
        expect(gpu.probe(framing,w:640,h:360) == clean && laser.count == 1,"a stroke hides with its window")
        window = CGRect(x:80,y:110,width:500,height:800)
        laser.tick(now+3.3,mouse:far)
        let unfaded = laser.marks.first?.shows.isEmpty == true && amber(pixel(gpu.probe(framing,w:640,h:360),230,160))
        expect(unfaded,"for 3 seconds after release a yellow line stays whole")
        laser.tick(now+4.91,mouse:far)
        let half = pixel(gpu.probe(framing,w:640,h:360),230,160)
        expect(!amber(half) && half != pixel(clean,230,160),"it fades instead of vanishing")
        laser.tick(now+6.5,mouse:far)
        expect(laser.count == 0 && gpu.probe(framing,w:640,h:360) == clean,"and is gone after that")
        // A freehand laser line fades from its start, like a tail following the pen.
        laser.begin(CGPoint(x:100,y:300),at:now,under:nil)
        for k in 1...60 { laser.extend(CGPoint(x:100+CGFloat(k)*6,y:300+50*sin(CGFloat(k)/4)),at:now+Double(k)*0.02) }
        laser.end(at:now+1.25)
        laser.tick(now+1.3,mouse:far)
        laser.tick(now+1.25+4.5,mouse:far)
        let tail = laser.marks.first?.shows ?? []
        if let m = laser.marks.first, let c = CGContext(data:nil,width:Int(m.box.width*2),height:Int(m.box.height*2),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) {
            c.setFillColor(CGColor(gray:1,alpha:1)); c.fill(CGRect(x:0,y:0,width:m.box.width*2,height:m.box.height*2))
            c.translateBy(x:0,y:m.box.height*2); c.scaleBy(x:2,y:-2); c.translateBy(x:-m.box.minX,y:-m.box.minY)
            m.render(c)
            if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE vanish "+png.base64EncodedString()) }
        }
        let ordered = zip(tail,tail.dropFirst()).allSatisfy { $0 <= $1 }
        expect(laser.count == 1 && tail.count == laser.marks.first?.points.count && tail.first == 0 && tail.last == 1 && ordered && tail.contains { $0 > 0.1 && $0 < 0.9 },"a yellow line vanishes in the order it was drawn, with a soft end")
        laser.tick(now+1.25+6.05,mouse:far)
        expect(laser.count == 0,"and is gone 6 seconds after release")
        laser.begin(CGPoint(x:300,y:200),at:now,under:nil); laser.extend(CGPoint(x:340,y:260),at:now+0.1); laser.end(at:now+0.2)
        laser.tick(now+0.3,mouse:far)
        if let id = laser.stroke(near:CGPoint(x:320,y:230)) { laser.erase(id) }
        laser.tick(now+0.4,mouse:far)
        expect(laser.count == 0 && gpu.ink.isEmpty,"a stroke on the desktop can be erased early")
        // Scribbling over strokes erases them, and the scribble.
        laser.begin(CGPoint(x:200,y:420),at:now,under:nil); laser.extend(CGPoint(x:420,y:420),at:now+0.1); laser.end(at:now+0.2)
        laser.begin(CGPoint(x:600,y:420),at:now,under:nil); laser.extend(CGPoint(x:700,y:420),at:now+0.1); laser.end(at:now+0.2)
        let scrub = zigzag(6,300,400)
        laser.begin(scrub[0],at:now+1,under:nil)
        for (k,q) in scrub.enumerated().dropFirst() { laser.extend(q,at:now+1+Double(k)*0.005) }
        laser.end(at:now+1.4)
        laser.tick(now+1.5,mouse:far)
        expect(laser.count == 1 && laser.erasedByScribble == 1,"a scribble erases only the stroke under it, and itself")
        laser.begin(scrub[0],at:now+2,under:nil)
        for (k,q) in scrub.enumerated().dropFirst() { laser.extend(CGPoint(x:q.x,y:q.y-250),at:now+2+Double(k)*0.005) }
        laser.end(at:now+2.4)
        expect(laser.count == 2,"a scribble over nothing stays as drawing")
        laser.clear()
        laser.choose(1,for:.laser)
        laser.begin(CGPoint(x:100,y:100),at:now,under:nil); laser.extend(CGPoint(x:200,y:100),at:now+0.1); laser.end(at:now+0.2)
        laser.tick(now+20.2,mouse:far)
        let whole = laser.marks.first
        expect(laser.count == 1 && whole?.shows.isEmpty == true && (whole?.alpha ?? 0) < 0.6 && (whole?.alpha ?? 0) > 0.3,"a cyan line is still whole after 20 seconds, and fainter")
        laser.tick(now+30.3,mouse:far)
        expect(laser.count == 0,"and gone after 30")
        laser.choose(0,for:.laser)
        // Resting with the button down: the figure is there before the release, and the simpler the longer.
        laser.clear()
        do {
        let hoop = drawn(oval(80,80)), h0 = CACurrentMediaTime()
        func trace(_ p:[CGPoint],_ t:Double) { laser.begin(p[0],at:t,under:nil); for (k,q) in p.dropFirst().enumerated() { laser.extend(q,at:t+0.01*Double(k+1)) } }
        trace(hoop,h0)
        let up = h0+0.01*Double(hoop.count)
        laser.tick(up+0.3,mouse:far); let early = laser.marks.first?.shaped == true
        laser.tick(up+0.8,mouse:far); let resting = laser.marks.first?.shaped == true && laser.drawing
        let tail = hoop.last ?? .zero
        laser.extend(CGPoint(x:tail.x+3,y:tail.y+2),at:up+0.9); let trembling = laser.marks.first?.shaped == true
        laser.extend(CGPoint(x:tail.x+60,y:tail.y+50),at:up+1.0); let on = laser.marks.first?.shaped == false && laser.drawing
        laser.clear()
        expect(!early && resting && trembling && on,"a figure appears while the button is still held, stands a trembling hand, and gives way when the stroke goes on \(early) \(resting) \(trembling) \(on)")
        trace(hoop,h0); laser.tick(up+0.8,mouse:far); laser.extend(CGPoint(x:tail.x+6,y:tail.y+5),at:up+0.9); laser.end(at:up+0.95)
        expect(name(laser.lastShape) == "circle","letting go keeps the figure that was shown: \(name(laser.lastShape))")
        laser.clear()
        let lean: [CGPoint] = (0...40).map { CGPoint(x:100+CGFloat($0)*5*cos(0.65),y:100+CGFloat($0)*5*sin(0.65)) }
        func leaning(_ hold:Double) -> CGFloat { if case let .line(u,v)? = InkShape.recognize(lean,hold:hold) { return atan2(v.y-u.y,v.x-u.x) }; return 9 }
        expect(abs(leaning(0)-0.65) < 1e-6 && abs(leaning(3.1)-CGFloat.pi/6) < 1e-6,"a line 7° off a clock direction keeps its slant, and is turned onto it after a 3 second rest")
        // The chosen number of directions, and always level and plumb. Any other direction stays possible.
        func aimed(_ degrees:CGFloat,_ hold:Double = 0) -> CGFloat? { InkShape.aim(degrees * .pi/180,hold).map { ($0*180 / .pi*1000).rounded()/1000 } }
        let twelve = [aimed(26),aimed(-94),aimed(155),aimed(45),aimed(38)]
        InkShape.directions = 5; let five = [aimed(70),aimed(-108),aimed(38),aimed(2),aimed(88),aimed(54)], many = InkShape.lines(5).count
        InkShape.directions = 20; let twenty = [aimed(20),aimed(27)]; InkShape.directions = 12
        expect(twelve == [30,-90,150,nil,nil] && five == [72,-108,36,0,90,nil] && many == 6 && twenty == [18,nil],"lines take the preferred directions easily, and others exactly \(twelve) \(five) \(many) \(twenty)")
        expect(InkShape.lines(12).count == 6 && InkShape.lines(3).count == 4 && InkShape.lines(7).count == 8,"level and plumb always count \(InkShape.lines(3))")
        // Handwriting is made a little clearer: nearer to the letter it is, with no point far from where it was drawn; what is no
        // letter is left as it is, but for its tremble.
        if let two = Tidy.shapes.first(where:{ $0.name == "2" })?.points {
            var tidy = Tidy()
            let clean = Tidy.resample(two,70).map { CGPoint(x:300+$0.x*46-$0.y*6,y:200+$0.y*60) }
            let rough = clean.enumerated().map { n,p in CGPoint(x:p.x+2.6*sin(CGFloat(n)*0.21)+(n%2 == 0 ? 0.5 : -0.5),y:p.y+2.4*cos(CGFloat(n)*0.17)+(n%3 == 0 ? 0.6 : -0.3)) }
            let better = tidy.mend(rough), name2 = tidy.last?.name ?? "none", before = Tidy.apart(rough,clean), after = Tidy.apart(better,clean), far = zip(rough,better).map { hypot($0.x-$1.x,$0.y-$1.y) }.max() ?? 99
            let odd = (0..<80).map { n -> CGPoint in let u = CGFloat(n)/12; return CGPoint(x:300+20*u*cos(u*2.3),y:300+14*u*sin(u*3.1)) }, left = tidy.mend(odd), moved = zip(odd,left).map { hypot($0.x-$1.x,$0.y-$1.y) }.max() ?? 99
            expect(name2 == "2" && after < before*0.85 && far < 7 && better.count == rough.count,"a wobbly 2 is drawn a little more like one \(name2) \(before) \(after) \(far)")
            expect(tidy.last == nil && moved < 3,"what is no letter stays as it is \(moved)")
            laser.clear(); laser.tidies = true; laser.set(.pen(.ballpoint)); let t2 = CACurrentMediaTime()
            laser.begin(rough[0],at:t2,under:nil); for (n,p) in rough.dropFirst().enumerated() { laser.extend(p,at:t2+0.012*Double(n+1)) }; laser.end(at:t2+0.9); laser.tick(t2+1.2,mouse:CGPoint(x:-9000,y:-9000))
            let written = laser.marks.last?.points ?? []; laser.tidies = false
            expect(written.count > 20 && Tidy.apart(Tidy.resample(written,48),Tidy.resample(clean,48)) < Tidy.apart(Tidy.resample(rough,48),Tidy.resample(clean,48)),"and so it is when it is written"); laser.clear(); laser.set(nil)
        }
        // A hand that brakes aims at a point: then the line ends there. Level and plumb still count a little longer.
        func pulled(_ share:(Double)->Double) -> CGFloat {
            let t = (0...60).map { Double($0)/60 }, p = t.map { CGPoint(x:400*CGFloat(share($0)),y:0) }
            return Ink.braking(p,t)
        }
        let even = pulled { $0 }, careful = pulled { 1-pow(1-$0,3.2) }
        let natural = pulled { u -> Double in let c: Double = u*u*u; return c*(10-15*u+6*u*u) }
        func braked(_ degrees:CGFloat,_ b:CGFloat) -> Bool { InkShape.aim(degrees * .pi/180,braking:b) != nil }
        let swept: Bool = braked(35,0) && braked(33,0.5), aimedAt: Bool = !braked(35,0.5) && !braked(31,1), plumb: Bool = braked(2,0.7) && !braked(2,1)
        let softly = swept && aimedAt && plumb, odds: [CGFloat] = [CGFloat(0),3,6,9].map { (d:CGFloat) -> CGFloat in InkShape.meant(d * .pi/180,room:.pi/6) }
        let falls: Bool = odds == odds.sorted(by:>) && odds[0] > 0.95 && odds[3] > 0.05
        expect(even == 0 && natural < 0.05 && careful > 0.4 && softly && falls,"a stroke that slows down towards its end keeps its direction \(even) \(natural) \(careful) \(softly) \(odds)")
        // A pen that goes on resting on a segment puts a head at its end.
        let far2 = CGPoint(x:-9000,y:-9000), a0 = CACurrentMediaTime(); laser.clear()
        laser.begin(CGPoint(x:100,y:100),at:a0,under:nil); for k in 1...40 { laser.extend(CGPoint(x:100+CGFloat(k)*5,y:100),at:a0+Double(k)*0.01) }
        laser.tick(a0+1.3,mouse:far2); let segment = name(laser.lastShape); laser.tick(a0+1.9,mouse:far2); let soon = name(laser.lastShape)
        laser.tick(a0+2.5,mouse:far2); let headed = name(laser.lastShape); laser.tick(a0+3.6,mouse:far2); laser.end(at:a0+3.7); let stays = name(laser.lastShape), trace2 = laser.marks.last?.points ?? []
        let tip = trace2.count == 5 && trace2[1] == trace2[3] && abs(trace2[1].x-300) < 5 && trace2[2].x < 290 && trace2[4].x < 290 && trace2[2].y*1 != trace2[4].y
        expect(segment == "line" && soon == "line" && headed == "arrow" && stays == "arrow" && tip,"held on, a segment gets an arrowhead where the pen rests \(segment) \(soon) \(headed) \(stays) \(trace2)")
        laser.clear()
        expect(InkShape.eager(0) == 1 && InkShape.eager(3) == 2 && InkShape.eager(1.85) > 1.4 && InkShape.eager(1.85) < 1.6,"the longer the rest, the more readily")
        }
        // The azure pen: every style draws into the output, and its writing never fades.
        laser.clear()
        let penStart = CACurrentMediaTime()
        for style in PenStyle.allCases {
            laser.penStyle = style
            laser.togglePen()
            expect(laser.mode == .pen(style) && laser.on,"\(style.label) pen turns on")
            laser.begin(CGPoint(x:300,y:300),at:penStart,under:nil)
            for k in 1...30 { laser.extend(CGPoint(x:300+CGFloat(k)*8,y:300+CGFloat(k%5)*3),at:penStart+Double(k)*0.004*Double(1+k%3)) }
            laser.end(at:penStart+0.4)
            laser.tick(penStart+0.5,mouse:far)
            let mark = laser.marks.first
            expect(mark?.kind == .pen(style) && mark?.alpha == 1 && gpu.probe(framing,w:640,h:360) != clean,"\(style.label) writing shows in the output")
            if style == .fountain { expect(Set(mark?.widths.map { Int($0*10) } ?? []).count > 3,"a fountain pen's line changes width") }
            laser.tick(penStart+600,mouse:far)
            expect(laser.count == 1 && laser.marks.first?.alpha == 1,"\(style.label) writing does not fade")
            expect(!laser.on,"after 45 s without writing the pen turns itself off")
            laser.clear()
        }
        laser.toggle(); laser.togglePen()
        expect(laser.mode == .pen(laser.penStyle),"the pen replaces the laser")
        // Writing lines while the pen is on.
        let lineBox = CGRect(x:100,y:100,width:640,height:360)
        penGrid.update(crop:lineBox,on:true,isolated:isolated)
        expect(penGrid.shown && PenGrid.rows(height:360).first == 48 && PenGrid.rows(height:360).count == 7 && PenGrid.phase == 45 &&
               PenGrid.dash == 42 && PenGrid.gap == 6,"dashed writing lines every 48 points: 42 on, 6 off, gaps centred on multiples of 48")
        penGrid.update(crop:lineBox,on:false,isolated:isolated)
        expect(!penGrid.shown,"they go when the pen goes")
        // The folder button appeared after the recording above: the bar makes room to the left, off the corner handle.
        draw(CACurrentMediaTime())
        if let g = guide.gripPanel?.frame, let bar = guide.recordPanel?.frame { expect(bar.maxX <= g.minX,"the bar never lies over the corner handle") }
        // Only the filled half of a corner handle counts; in the empty half the pen stays the pen.
        if let g = guide.gripPanel?.frame, let u = guide.upperMovePanel?.frame, let l = guide.movePanel?.frame, guide.visible {
            let filled: [CGPoint] = [CGPoint(x:g.maxX-3,y:g.minY+3),CGPoint(x:u.maxX-3,y:u.maxY-3),CGPoint(x:l.minX+3,y:l.minY+3)]
            let empty: [CGPoint] = [CGPoint(x:g.minX+2,y:g.maxY-2),CGPoint(x:u.minX+2,y:u.minY+2),CGPoint(x:l.maxX-2,y:l.maxY-2)]
            let on = filled.allSatisfy { guide.isOverControls($0) }, off = !empty.contains { guide.isOverControls($0) }
            if !(on && off) { print("INFO  corners \(filled.map { guide.isOverControls($0) }) \(empty.map { guide.isOverControls($0) }) dragging \(guide.isDragging) \(g) \(u) \(l) bar \(guide.recordPanel?.frame ?? .zero) top \(guide.topPanel?.frame ?? .zero) visible \([guide.gripPanel,guide.upperMovePanel,guide.movePanel].map { $0?.isVisible == true })") }
            expect(on && off,"the pen and the arrow never take turns in a corner")
        } else { expect(false,"corner handles are shown") }
        laser.set(nil)
        performAction(.laser); draw(CACurrentMediaTime())
        let was = laser.on
        performAction(.laser)
        expect(was && !laser.on,"the pen turns on and off")
        expect(frameLaser.window === guide.recordPanel && !frameLaser.isBordered,"the pen and the laser are in the bottom bar")
        // Inks: the first is chalk white, the last used first; the laser's inks rise above it; pen styles open on a click.
        laser.choose(1,for:.laser)
        expect(laser.colors(.laser) == [1,0] && laser.color(.laser) == 1,"two inks per tool, the last used first")
        syncLaserButton()
        expect(laserColorColumn.views.map(\.tag) == [1,0] && penColorRows.count == 3 && zip(penColorRows,PenStyle.allCases).allSatisfy { $0.views.count == Ink.pairs(.pen($1)).count && $0.sideways } && PenStyle.allCases.allSatisfy { Ink.pairs(.pen($0)).count == 2 } && Ink.pairs(.laser).count == 2,"ink squares for the laser and for each pen style")
        // Inks follow the background: darker over light, brighter over dark; edges are gray.
        func light(_ c:CGColor) -> CGFloat { let v = c.components ?? [0,0,0]; return 0.3*v[0]+0.59*v[1]+0.11*v[2] }
        func cream(_ k:InkKind,_ i:Int) -> Bool { k == .pen(.chalk) && i == 0 }
        func shade(_ k:InkKind,_ i:Int,_ background:CGFloat) -> CGFloat { light(Ink.ink(k,i,background:background)) }
        let laserFollows = [0,1].allSatisfy { shade(.laser,$0,0) > shade(.laser,$0,1)+0.12 }
        var pensFollow = shade(.pen(.ballpoint),0,1) < shade(.pen(.ballpoint),0,0)-0.25
        for s in PenStyle.allCases { for i in Ink.pairs(.pen(s)).indices where !cream(.pen(s),i) {
            if shade(.pen(s),i,1) >= 0.45 || shade(.pen(s),i,0) <= 0.6 { pensFollow = false; print("INFO  ink \(s) \(i): \(shade(.pen(s),i,1)) \(shade(.pen(s),i,0))") }
        } }
        expect(laserFollows && pensFollow && Ink.rimColor.components?.first == 0.5,"inks darken over light backgrounds and brighten over dark ones, the laser within its own hue; gray edges")
        let chalk = Ink.ink(.pen(.chalk),0,background:0).components ?? [0,0,0], onWhite = Ink.ink(.pen(.chalk),0,background:1).components ?? [0,0,0]
        let creamy = chalk[0] > 0.95 && chalk[2] > 0.85 && chalk[0] > chalk[2]
        expect(creamy && onWhite[2] < 0.8,"chalk is a creamy white that still shows on white")
        // Eight inks, none like another, over light and over dark.
        let kinds: [InkKind] = [.laser]+PenStyle.allCases.map { .pen($0) }
        for background in [CGFloat(0),1] {
            var all = [[CGFloat]]()
            for k in kinds { for i in 0..<2 { all.append(Array((Ink.ink(k,i,background:background).components ?? []).prefix(3))) } }
            var nearest: CGFloat = 9
            for a in all.indices { for b in all.indices where b > a { nearest = min(nearest,abs(all[a][0]-all[b][0])+abs(all[a][1]-all[b][1])+abs(all[a][2]-all[b][2])) } }
            expect(all.count == 8 && nearest > 0.25,"no two inks look alike: \(nearest)")
        }
        // The ink of a finished stroke really changes with what is behind it.
        let lookBehind = (laser.sampleBackground,laser.sampleAlong)
        var paper: CGFloat = 1
        laser.sampleBackground = { _ in paper }; laser.sampleAlong = { _ in paper }
        laser.clear(); laser.set(.pen(.ballpoint))
        let b0 = CACurrentMediaTime()
        laser.begin(CGPoint(x:200,y:200),at:b0,under:nil); laser.extend(CGPoint(x:260,y:205),at:b0+0.1); laser.end(at:b0+0.2)
        laser.tick(b0+0.3,mouse:far)
        let overLight = laser.marks.first?.background
        paper = 0.05; laser.lookAgain(); laser.tick(b0+0.4,mouse:far)
        expect(overLight == 1 && laser.marks.first?.background == 0.05,"writing changes its ink when the background turns dark")
        (laser.sampleBackground,laser.sampleAlong) = lookBehind
        laser.clear(); laser.set(nil)
        let shades = CGContext(data:nil,width:40,height:20,bitsPerComponent:16,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        shades?.setFillColor(CGColor(gray:1,alpha:1)); shades?.fill(CGRect(x:0,y:10,width:40,height:10))
        let map = shades?.makeImage().flatMap(LightMap.init)
        let above: CGFloat = map?.lightness([CGPoint(x:0.5,y:0.2)]) ?? 0, below: CGFloat = map?.lightness([CGPoint(x:0.5,y:0.8)]) ?? 1
        expect(above > 0.95 && below < 0.05,"a picture of the screen in any pixel format is read, top and bottom the right way round")
        laser.choose(0,for:.laser); syncLaserButton()
        expect(!penColumn.opensOnHover && penColumn.views.count == 3 && penColumn.views.last === penStyleButtons.first && laser.smoothing == 1,"only the pen styles in the pen column, which opens on a click")
        checkPad(expect)
        framePen.performClick(nil)
        expect(penColumn.open && laser.mode?.isPen == true,"clicking the pen turns it on and opens its styles")
        framePen.performClick(nil)
        expect(!penColumn.open && !laser.on,"clicking again closes them and turns it off")
        // A pen group written before a 10-second rest shrinks to 70% toward the middle of its left edge.
        laser.clear(); laser.set(.pen(.ballpoint))
        let g0 = CACurrentMediaTime()
        laser.begin(CGPoint(x:200,y:200),at:g0,under:nil)
        for k in 1...20 { laser.extend(CGPoint(x:200+CGFloat(k)*10,y:200+CGFloat(k)*6),at:g0+Double(k)*0.01) }
        laser.end(at:g0+0.3)
        laser.tick(g0+2.1,mouse:far)
        expect(laser.marks.first.map { abs($0.points.map(\.x).max()!-$0.points.map(\.x).min()!-200) < 3 } == true,"no shrinking before 2 seconds")
        laser.tick(g0+2.4,mouse:far)
        laser.tick(g0+2.4+Laser.shrinkTime+0.1,mouse:far)
        let shrunk = laser.marks.first?.points ?? []
        let gx = shrunk.map(\.x), gy = shrunk.map(\.y)
        expect(!shrunk.isEmpty && abs((gx.min() ?? 0)-(gx.max() ?? 0)-(-140)) < 3 && abs((gy.min() ?? 0)-(gy.max() ?? 0)-(-84)) < 3 &&
               abs((gx.min() ?? 0)-200) < 2 && abs((gy.min() ?? 0)-218) < 2,"2 s after writing, the group shrinks to 70% around the middle of its left edge")
        // Added to an object that is already small: it keeps its size, and so does the object. A new object shrinks.
        let tipAt = shrunk.last ?? .zero, g1 = g0+4.2
        laser.begin(CGPoint(x:tipAt.x-3,y:tipAt.y-3),at:g1,under:nil)
        for k in 1...10 { laser.extend(CGPoint(x:tipAt.x-3+CGFloat(k)*5,y:tipAt.y-3-CGFloat(k%3)*4),at:g1+Double(k)*0.01) }
        laser.end(at:g1+0.2)
        laser.begin(CGPoint(x:200,y:600),at:g1+0.4,under:nil)
        for k in 1...10 { laser.extend(CGPoint(x:200+CGFloat(k)*10,y:600+CGFloat(k%3)*4),at:g1+0.4+Double(k)*0.01) }
        laser.end(at:g1+0.6)
        func across(_ i:Int) -> CGFloat { let x = laser.marks[i].points.map(\.x); return (x.max() ?? 0)-(x.min() ?? 0) }
        let sizes = (0..<3).map(across), together = laser.objects.count
        laser.tick(g1+3.2,mouse:far); laser.tick(g1+3.3+Laser.shrinkTime,mouse:far)
        let kept = abs(across(0)-sizes[0]) < 0.01 && abs(across(1)-sizes[1]) < 0.01, less = abs(across(2)-sizes[2]*Laser.shrinkTo) < 0.5
        expect(together == 2 && kept && less,
               "writing added to a small object keeps its size; a new object shrinks (\(together) objects, \((0..<3).map { Int(across($0)) }) from \(sizes.map { Int($0) }))")
        laser.clear()
        // Writing on the live camera moves with the picture and has a glass sheen; other writing is kept behind the camera.
        let keepVideo = laser.videoPlace
        var picture = VideoPlace(box:CGRect(x:100,y:100,width:200,height:100))
        laser.videoPlace = { picture }
        laser.begin(CGPoint(x:150,y:150),at:g0+20,under:nil); laser.extend(CGPoint(x:170,y:160),at:g0+20.05); laser.end(at:g0+20.1)
        laser.begin(CGPoint(x:400,y:400),at:g0+21,under:nil); laser.extend(CGPoint(x:420,y:410),at:g0+21.05); laser.end(at:g0+21.1)
        picture = VideoPlace(box:CGRect(x:300,y:100,width:400,height:200))
        // While it moves the drawing is carried along unchanged; it is drawn again where it lands.
        let still = laser.marks.first
        picture.moving = true
        laser.tick(g0+21.15,mouse:far)
        let carried = laser.marks.first
        expect(carried?.revision == still?.revision && carried?.warp != nil && carried?.clip == picture.box && carried.map { m in
            let q = VideoPlace.apply(m.warp!,m.points[0]); return abs(q.x/q.w-400) < 0.5 && abs(q.y/q.w-200) < 0.5 } == true,"writing on the camera stays visible and moves with it, without being drawn again")
        picture.moving = false
        laser.tick(g0+21.18,mouse:far)
        expect(laser.marks.first?.warp != nil && laser.marks.first?.revision == still?.revision,"a pause in the move draws nothing again")
        laser.tick(g0+21.45,mouse:far)
        expect(laser.marks.first?.warp == nil && laser.marks.first?.revision != still?.revision,"and it is drawn sharply once the picture has been still for a moment")
        let onVideo = laser.marks.first, behind = laser.marks.last
        expect(onVideo?.glass == true && onVideo.map { abs($0.points[0].x-400) < 0.5 && abs($0.points[0].y-200) < 0.5 } == true,"writing on the camera follows its picture")
        let through = laser.stroke(near:CGPoint(x:410,y:405)) != nil
        let mine = picture; picture = VideoPlace(box:CGRect(x:350,y:350,width:200,height:100))
        let hiddenByVideo = laser.stroke(near:CGPoint(x:410,y:405)) == nil
        picture = mine
        expect(through && hiddenByVideo,"writing under the camera picture cannot be touched through it \(through) \(hiddenByVideo)")
        expect(behind?.glass == false && behind?.front == false && onVideo?.front == true && behind?.clip == nil,"other writing stays behind the camera")
        // Cropping the picture without resizing it keeps the writing's shape and spot on the picture.
        let before = laser.marks.first?.points ?? []
        picture = VideoPlace(box:CGRect(x:400,y:100,width:200,height:200),crop:CGRect(x:0.25,y:0,width:0.5,height:1))
        laser.tick(g0+21.5,mouse:far)
        laser.tick(g0+21.77,mouse:far)
        let after = laser.marks.first?.points ?? []
        expect(before.count == after.count && before.count > 1 && abs((after[1].x-after[0].x)-(before[1].x-before[0].x)) < 0.01 &&
               abs((after[1].y-after[0].y)-(before[1].y-before[0].y)) < 0.01 && abs(after[0].x-before[0].x) < 0.5,
               "cropping keeps the writing's size, on the same spot of the picture")
        expect(laser.marks.first?.clip == picture.box,"writing on the camera is cut to the picture")
        // Resizing the frame: the line stays as wide as it was, whatever size the picture has.
        let wide = laser.marks.first { $0.glass }?.width ?? 0
        let keep = picture
        picture = VideoPlace(box:CGRect(x:400,y:100,width:100,height:100),crop:CGRect(x:0.25,y:0,width:0.5,height:1))
        laser.tick(g0+21.8,mouse:far); laser.tick(g0+22.07,mouse:far)
        expect(wide > 0 && abs((laser.marks.first { $0.glass }?.width ?? 0)-wide) < 0.01,"half the picture, the same line's width")
        picture = keep
        laser.tick(g0+22.1,mouse:far); laser.tick(g0+22.37,mouse:far)
        expect(abs((laser.marks.first { $0.glass }?.width ?? 0)-wide) < 0.01,"and back")
        // The eraser: by place, fading out, and a second click brings it back.
        expect(Set(laser.places) == [.video,.desktop],"writing on the video and on the desktop are two places")
        laser.erase([.video],at:g0+22.4)
        expect(laser.count == 1 && laser.canUndoErase,"erasing only the video's writing")
        laser.tick(g0+22.4+Laser.eraseFade/2,mouse:far)
        let halfway = laser.marks.first { $0.glass }?.alpha ?? 0
        laser.tick(g0+22.4+Laser.eraseFade+0.1,mouse:far)
        expect(halfway > 0.2 && halfway < 0.8 && !laser.marks.contains { $0.glass },"it fades out in under a second")
        laser.undoErase()
        expect(laser.count == 2 && laser.marks.contains { $0.glass } && !laser.canUndoErase,"a second click brings it back")
        laser.videoPlace = { nil }
        // Objects: strokes near each other in place and time belong together.
        laser.clear()
        let o0 = CACurrentMediaTime()
        func pen(_ p:[CGPoint],_ t:Double) { laser.begin(p[0],at:o0+t,under:nil); for (k,q) in p.dropFirst().enumerated() { laser.extend(q,at:o0+t+0.02*Double(k+1)) }; laser.end(at:o0+t+0.3) }
        pen([CGPoint(x:100,y:300),CGPoint(x:200,y:290),CGPoint(x:300,y:300)],0)
        pen([CGPoint(x:285,y:285),CGPoint(x:302,y:300),CGPoint(x:286,y:314)],4)
        expect(laser.objects.count == 1,"an arrowhead drawn 4 s later belongs to its line")
        pen([CGPoint(x:200,y:200),CGPoint(x:203,y:290),CGPoint(x:200,y:400)],150)
        expect(laser.objects.count == 2,"a line crossing it minutes later does not")
        pen([CGPoint(x:500,y:100),CGPoint(x:520,y:120),CGPoint(x:560,y:100)],151)
        expect(laser.objects.count == 3,"nor does one far away")
        if let arrow = laser.object(near:CGPoint(x:110,y:299)), let was = laser.objectBox(arrow) {
            laser.moveObject(arrow,by:CGPoint(x:30,y:-20))
            expect(laser.objectBox(arrow).map { abs($0.minX-was.minX-30) < 0.01 && abs($0.minY-was.minY+20) < 0.01 } == true,"an object moves as one")
            let n = laser.count
            if let copy = laser.copyObject(arrow) {
                laser.moveObject(copy,by:CGPoint(x:0,y:100)); laser.dropObject(copy)
                expect(laser.count == n+2 && laser.objects.count == 4 && laser.objectBox(copy).map { abs($0.minY-was.minY-80) < 0.01 } == true,"C copies the whole object")
                laser.eraseObject(copy,at:o0+160); laser.tick(o0+160.1,mouse:far); laser.tick(o0+161,mouse:far)
                expect(laser.count == n && laser.canUndoErase,"its × erases the whole object, and the eraser brings it back")
            } else { expect(false,"C copies the whole object") }
            if let s = source {
                let at = position(s.frame)
                laser.set(nil)
                // By now the writing has shrunk: point at the line's first point where it is.
                laser.tick(o0+162,mouse:far)
                let m = laser.marks.first, q = m?.points.first ?? .zero
                let over = CGPoint(x:at.minX+q.x+(m?.offset.x ?? 0),y:at.maxY-q.y-(m?.offset.y ?? 0))
                laser.tick(o0+162.1,mouse:over)
                expect(laser.held == arrow && laser.tools?.isVisible == true && laser.toolViews?.copy.letter == "C","× , drag and C appear beside it")
                if let v = laser.toolViews, let w = laser.tools?.frame { expect(w.width == w.height && v.erase.frame.minX == v.size.frame.minX && v.drag.frame.minY == v.erase.frame.minY && v.copy.frame.maxY <= v.drag.frame.minY,"two and two") }
                if let was = laser.tools?.frame {
                    laser.moveObject(arrow,by:CGPoint(x:40,y:30))
                    laser.tick(o0+162.2,mouse:CGPoint(x:was.midX+40,y:was.midY-30))
                    expect(laser.tools.map { abs($0.frame.minX-was.minX-40) <= 1 && abs($0.frame.minY-was.minY+30) <= 1 } == true,"and stay with it when it moves")
                }
                // The resize handle: twice as far from the opposite corner, twice as large, and it stays that size.
                if let b = laser.objectBox(arrow), let width = laser.marks.first?.width {
                    let hand = CGPoint(x:b.maxX,y:b.maxY)
                    laser.beginResize(arrow,from:hand); laser.resizeObject(by:CGPoint(x:b.width,y:b.height))
                    let twice = laser.objectBox(arrow) ?? .zero
                    laser.resizeObject(by:CGPoint(x:-1.5*b.width,y:-1.5*b.height)); let half = laser.objectBox(arrow) ?? .zero
                    laser.resizeObject(by:CGPoint(x:-9*b.width,y:-9*b.height)); let least = laser.objectBox(arrow) ?? .zero
                    laser.resizeObject(by:CGPoint(x:9.5*b.width,y:9.5*b.height)); laser.endResize()
                    let back = laser.objectBox(arrow) ?? .zero
                    func like(_ r:CGRect,_ f:CGFloat) -> Bool { abs(r.minX-b.minX) < 0.6 && abs(r.minY-b.minY) < 0.6 && abs(r.width-b.width*f) < 0.6 && abs(r.height-b.height*f) < 0.6 }
                    laser.tick(o0+190,mouse:far); laser.tick(o0+192,mouse:far)
                    expect(like(twice,2) && like(half,0.5) && max(least.width,least.height) < 14 && least.width > 0 && like(back,1) && like(laser.objectBox(arrow) ?? .zero,1) && laser.marks.first?.width == width,"the fourth handle makes a group larger and smaller around the opposite corner; the line's width stays \(twice) \(half) \(least) \(back)")
                    expect(laser.toolViews?.size.toolTip == "Resize","and has a tip")
                }
                laser.tick(o0+195,mouse:far)
                expect(laser.held == nil && laser.tools?.isVisible != true,"and leave")
            }
        } else { expect(false,"the arrow is found") }
        let clock = CACurrentMediaTime()
        laser.clear()
        laser.set(.pen(.ballpoint))
        for k in 0..<200 { pen((0..<30).map { CGPoint(x:100+CGFloat(k%20)*22+CGFloat($0)*0.6,y:100+CGFloat(k/20)*30+8*sin(CGFloat($0)/3)) },Double(k)*0.5) }
        print("INFO  200 grouped strokes in \(Int((CACurrentMediaTime()-clock)*1000)) ms")
        // The scene file: a pause with a slide change inside it is the best cut.
        var log = SceneLog()
        for k in 0..<200 { let t = Double(k)*0.1, quiet = t >= 8 && t < 11; log.hear(sum:quiet ? 1e-6 : 0.01*(1+0.5*sin(t*9)),count:1,at:t) }
        for k in 0..<80 { let t = Double(k)*0.25; log.see((0..<100).map { _ in t < 9.4 ? 0.9 : 0.2 },crop:.zero,at:t) }
        let scenes = log.file(video:"x.mp4",length:20)
        expect(scenes.audioPauses.count == 1 && abs((scenes.audioPauses.first?.start ?? 0)-8) < 0.11 && abs((scenes.audioPauses.first?.end ?? 0)-11) < 0.11 &&
               scenes.transitions.count == 1 && abs((scenes.transitions.first?.time ?? 0)-9.5) < 0.26 && scenes.cuts.count == 1 && (scenes.cuts.first?.score ?? 0) > 0.9 && scenes.removable.count == 1,
               "pauses, screen changes and the cut they suggest")
        log.moved(to:"slanted, left",at:3); log.moved(to:"portrait, left",at:3.7); log.moved(to:"whole, centred",at:4.4); log.moved(to:"small, right",at:12)
        expect(log.file(video:"x.mp4",length:20).cameraMoves == [SceneLog.Move(time:3,to:"whole, centred"),SceneLog.Move(time:12,to:"small, right")],"and every move of the camera picture, one per drag")
        let stops = SceneLog.stops(scenes)
        expect(stops.count == 1 && stops.first?.change == true && abs((stops.first?.time ?? 0)-10.6) < 0.15,"one place to jump to: just before the sound comes back")
        let place = stops.first?.time ?? -1
        let ahead: [Double] = [2,15].map { VideoPlayer.skip(from:$0,stops,length:20,forward:true) }
        let back: [Double] = [15,5].map { VideoPlayer.skip(from:$0,stops,length:20,forward:false) }
        expect(ahead == [place,20] && back == [place,0] && VideoPlayer.skip(from:5,[],length:20,forward:true) == 15,"skipping goes to the next or previous place; 10 s without a scene file")
        laser.videoPlace = keepVideo
        laser.clear(); laser.set(nil)
        expect(frameMenu.title.isEmpty || frameMenu.title == "☰","the menu button is three lines, no name")

        // Classroom notes: phones and questions a few seconds after the external screen shows the frame, 20 s each.
        let room = Classroom()
        room.externalShown(at:100)
        room.step(101,on:NSScreen.main,isolated:isolated)
        expect(room.showing == nil,"nothing in the first seconds")
        room.step(100+Classroom.firstDelay+0.1,on:NSScreen.main,isolated:isolated)
        expect(room.showing?.note == .phones,"then the phones note")
        room.step(100+Classroom.firstDelay+0.2+Classroom.showFor,on:NSScreen.main,isolated:isolated)
        room.step(100+Classroom.firstDelay+0.3+Classroom.showFor,on:NSScreen.main,isolated:isolated)
        expect(room.showing?.note == .questions,"then questions are welcome")
        room.wrote(); room.wrote()
        expect(room.queue == [.handwriting],"the handwriting note once, at the first writing")
        room.externalHidden()
        expect(room.showing == nil && room.queue.isEmpty,"nothing when the external screen goes")

        // The logo.
        expect(Logo.size.width*3 == Logo.size.height*4 && [Logo.body,Logo.stem,Logo.root].allSatisfy { CGRect(origin:.zero,size:Logo.size).contains($0.boundingBoxOfPath) },"logo is 4:3 and complete")
        let marked = gpu.probe(framing,w:640,h:360,logo:true)
        let area = Renderer.logoBox(in:CGRect(x:0,y:0,width:640,height:360))
        var inside = 0, outside = 0
        for y in 0..<360 { for x in 0..<640 where pixel(marked,x,y) != pixel(clean,x,y) {
            if area.contains(CGPoint(x:CGFloat(x)+0.5,y:CGFloat(y)+0.5)) { inside += 1 } else { outside += 1 }
        }}
        expect(inside > 300 && outside == 0 && area.maxX < 640 && area.maxY < 360 && area.minX > 560,"small logo in the lower right corner")
        framing.setBlank(true)
        expect(gpu.probe(framing,w:64,h:36,logo:true).enumerated().allSatisfy { $0.offset%4 == 3 || $0.element == 0 },"a blanked recording stays black")
        framing.setBlank(false)
        let intro = LogoIntro.panel(center:CGPoint(x:500,y:400),still:false)
        expect(intro.frame.width*3 == intro.frame.height*4 && intro.ignoresMouseEvents && intro.contentView?.layer?.sublayers?.count == 6 &&
               LogoIntro.steps.allSatisfy { $0.1+$0.2 <= LogoIntro.length },"contours draw themselves at launch without blocking the mouse")

        // Quitting during a recording.
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/MangoFrame/2026")
        let running = Self.quitWords(paused:false,destination:(folder,"12-21_10-40-08")), paused = Self.quitWords(paused:true,destination:(folder,"12-21_10-40-08"))
        expect(running.text.contains("still running") && paused.text.contains("paused") &&
               [running,paused].allSatisfy { $0.text.contains("~/Movies/MangoFrame/2026") && $0.text.contains("12-21_10-40-08") },"quitting names the state and place of the recording")
    }
}

extension App {
    /// The trackpad's feel, from made-up movements: the same hand movement gives the same travel at any speed.
    func checkPad(_ expect:(Bool,String)->Void) {
        // A made-up macOS: 0.3 points per count when slow, up to three times that when fast.
        func system(_ v:Double) -> Double { v < 800 ? 0.3 : 0.3*min(3,1+2*(v-800)/9000) }
        struct Hand { var t = 1.0, pointer = CGPoint(x:500,y:500), due: (n:Int,to:CGPoint)?, n = 0 }
        var h = Hand(), pen = PenPath(), late = 0
        /// One report at `v` counts a second; the pointer moves as macOS wants.
        func next(_ v:Double) -> (CGPoint,CGPoint) {
            h.t += 0.008; h.n += 1
            if let d = h.due, h.n >= d.n { h.pointer = d.to; h.due = nil }
            h.pointer.x += CGFloat(v*0.008*system(v))
            return (h.pointer,CGPoint(x:v*0.008,y:0))
        }
        func lift() { if let p = pen.end(h.t) { h.due = (h.n+1+late,p) } }
        var same = true
        for n in 0..<400 { let (p,c) = next([200,700,3000,9000][n/100]); if pen.hover(p,c,h.t) != p { same = false } }
        expect(same && pen.at == nil,"while nothing is drawn the pen is the system pointer, at every speed: nothing holds it back")
        // Drawing slowly, then in a fast sweep.
        for late0 in [0,2] {
            late = late0
            var worst: CGFloat = 0, share = [Double](), ends = true
            for v in [500.0,1000,4000,9000] {
                let (p0,_) = next(0)
                var at = pen.begin(p0,h.t); let from = at
                var way = 0.0
                for _ in 0..<60 { let (p,c) = next(v); at = pen.draw(p,c,h.t); way += v*0.008 }
                share.append(Double(at.x-from.x)/way)
                lift()
                // Back to the mouse: goes on from the line's end without a jump.
                var was = at
                for n in 0..<30 { let (p,c) = next(400); let q = pen.hover(p,c,h.t); worst = max(worst,abs(q.x-was.x-CGFloat(400*0.008*0.3))); was = q; if n > 6, q != p { ends = false } }
            }
            expect(worst < 0.05+CGFloat(late0)*0.96 && ends,"after each line the mouse goes on from its end, without a jump and without a hold, also when macOS is \(late0) events late: \(worst)")
            expect(abs(share[0]-0.3) < 0.001 && share[2] < 0.36 && share[3] < 0.36 && share[3] > 0.29,String(format:"points per count while drawing: %.3f slow, %.3f, %.3f, %.3f in a fast sweep where macOS gives %.2f",share[0],share[1],share[2],share[3],system(9000)))
        }
        pen.acceleration = true; same = true
        _ = pen.begin(h.pointer,h.t)
        for _ in 0..<50 { let (p,c) = next(9000); if pen.draw(p,c,h.t) != p { same = false } }
        expect(same && pen.end(h.t) == nil,"with acceleration switched on, drawing is the system pointer too")
        // At the screen's edge the pointer stands and the hand goes on.
        pen.acceleration = false
        _ = pen.begin(h.pointer,h.t); h.t += 0.008
        let y = pen.draw(h.pointer,CGPoint(x:0,y:4),h.t,edge:CGPoint(x:0,y:1)).y
        expect(y > h.pointer.y,"a line reaches the edge of the screen")
        // Keys: the letters alone while a tool is on, and never in the middle of somebody's typing.
        expect(Self.typed(ago:0.2,now:10,own:5) && !Self.typed(ago:0.2,now:10,own:9.8) && !Self.typed(ago:3,now:10,own:5),"typing in another app gives the letters back to it")
        var watch = KeyGuard()
        watch.typed(at:CGPoint(x:100,y:100)); watch.moved(to:CGPoint(x:110,y:110)); let kept = watch.text
        watch.moved(to:CGPoint(x:140,y:110))
        expect(kept && !watch.text,"after typing or a click in another app the letters are ours again once the mouse has moved")
        chooseTool(.pen); let one = laser.mode?.isPen == true, ink = laser.color(.pen(laser.penStyle))
        chooseTool(.pen); let flipped = laser.mode?.isPen == true && laser.color(.pen(laser.penStyle)) == 1-ink && (framePen.toolTip ?? "").contains("mouse: M")
        chooseTool(.pen); let back = laser.color(.pen(laser.penStyle)) == ink
        chooseTool(.laser); let two = laser.mode == .laser, light = laser.color(.laser)
        chooseTool(.laser); let other = laser.color(.laser) == 1-light
        chooseTool(.laser)
        chooseTool(.mouse)
        expect(one && two && !laser.on && inputGone && (framePen.toolTip ?? "").contains("Key: P"),"P, L and M: pen, laser, mouse")
        expect(flipped && back && other,"the same letter again changes to the tool's other color")
        let since = CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.keyDown), press = CGEventSource.secondsSinceLastEventType(.combinedSessionState,eventType:.leftMouseDown)
        print(String(format:"INFO  keys: last key %.1f s ago, last click %.1f s ago, Accessibility %@",since,press,AXIsProcessTrusted() ? "allowed" : "not allowed"))
        checkMotion(expect)
        expect(laser.pen.at == nil && laser.penPointer == nil && !keys.lettersOn,"the checks never move the real pointer or take a key")
    }
    private var inputGone: Bool { laser.inputWindow?.isVisible != true }
    /// A hand that writes, reported unevenly and a little late, on a display of 120 pictures a second.
    func checkMotion(_ expect:(Bool,String)->Void) {
        func hand(_ t:Double) -> CGPoint { CGPoint(x:60*sin(1.7*t)+18*sin(5.1*t),y:30*cos(2.3*t)+9*sin(7.7*t)) }
        var motion = PenMotion(), raw = [CGPoint](), even = [CGPoint](), next = 0.0, k = 0, last = hand(0), worst: CGFloat = 0
        func bump(_ n:Int) -> Double { 0.002+0.005*abs(sin(Double(n)*12.9898)) }
        for i in 1...1200 {
            let t = Double(i)/120
            while next+bump(k) <= t { last = hand(next); motion.add(last,at:next,arrived:next+bump(k)); next += 1/90.0; k += 1 }
            raw.append(last); let p = motion.place(at:t) ?? last; even.append(p)
            if i > 60 { let q = hand(t-motion.behind); worst = max(worst,hypot(p.x-q.x,p.y-q.y)) }
        }
        func uneven(_ p:[CGPoint]) -> Double {
            var sum = 0.0
            for i in 62..<p.count { let x = Double(p[i].x-2*p[i-1].x+p[i-2].x), y = Double(p[i].y-2*p[i-1].y+p[i-2].y); sum += x*x+y*y }
            return (sum/Double(p.count-62)).squareRoot()
        }
        let before = uneven(raw), now = uneven(even)
        expect(now < before/6 && worst < 1.5 && motion.behind < 0.03,String(format:"the pen moves evenly between the hand's reports: %.2f instead of %.2f points of jitter, %.0f ms behind the hand, at most %.1f points off its way",now,before,motion.behind*1000,Double(worst)))
        let end = motion.last ?? .zero, rest = motion.place(at:20)
        expect(rest == end && !motion.moving(at:20),"and rests exactly where the hand stopped")
        // Ink ends at the nib while it is written, and is complete afterwards.
        laser.clear(); laser.set(.pen(.ballpoint))
        let t0 = CACurrentMediaTime()
        laser.begin(CGPoint(x:100,y:300),at:t0,under:nil)
        laser.show(tip:CGPoint(x:100,y:300),at:t0)
        for n in 1...10 { laser.extend(CGPoint(x:100+CGFloat(n)*10,y:300),at:t0+Double(n)*0.01) }
        laser.show(tip:CGPoint(x:155,y:300),at:t0+0.055)
        let half = laser.marks.first?.points ?? []
        laser.end(at:t0+0.11)
        let whole = laser.marks.first?.points ?? []
        expect(half.last == CGPoint(x:155,y:300) && half.allSatisfy { $0.x <= 155 } && abs((whole.map(\.x).max() ?? 0)-200) < 0.5,"what is written ends exactly at the nib, and is whole when the pen lifts")
        laser.clear(); laser.set(nil)
    }
}
