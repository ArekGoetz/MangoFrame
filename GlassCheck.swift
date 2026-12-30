import AppKit
import AVFoundation
import PDFKit

// Synthetic only: the chalkboard, the curtain, the PDF reader, the drag hints, the tap that changes the ink, and the movie's
// pictures while something moves.
extension App {
    func checkGlass(_ expect:(Bool,String)->Void) {
        let old = framing.crop, far = CGPoint(x:-9000,y:-9000)
        framing.change(.wide); fitCameraPlace()
        framing.setCrop(CGRect(x:0,y:0,width:640,height:360)); draw(CACurrentMediaTime())
        gpu.accept(Frame(buffer:pattern(CGSize(width:1920,height:1080)).buffer,time:0,pattern:false))
        laser.clear()
        func shot() -> [UInt8] { gpu.probe(framing,w:640,h:360) }
        func at(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { (0..<3).map { Int(b[4*(y*640+x)+$0]) } }
        func picture(_ name:String,_ b:[UInt8]) {
            guard let c = CGContext(data:nil,width:640,height:360,bitsPerComponent:8,bytesPerRow:2560,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                    bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let to = c.data else { return }
            b.withUnsafeBytes { to.copyMemory(from:$0.baseAddress!,byteCount:640*360*4) }
            if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE \(name) "+png.base64EncodedString()) }
        }
        func differ(_ a:[UInt8],_ b:[UInt8],_ r:CGRect) -> Int {
            var n = 0
            for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) where at(a,x,y) != at(b,x,y) { n += 1 } }
            return n
        }
        let clean = shot()

        // Where a drag leads, as the thin bars show it.
        let wide = cameraLadder()
        typealias W = DragHints.Way
        let middle = dragWays((.full,false),wide), small = dragWays((.small,false),wide), low = dragWays((.smallBelow,false),wide), slant = dragWays((.slant,false),wide)
        expect(middle == [.left,.right] && small == [.left,.down] && low == [.left,.up,.upLeft] && slant == [.left,.right,.downRight],"bars on the sides a drag can go to, and an arc for a diagonal: \(middle.count) \(small.count) \(low.count) \(slant.count)")
        let q = CameraLayout.small.quad(in:CGRect(x:0,y:0,width:640,height:360),aspect:16.0/9), bars = DragHints.path(q,small,scale:1).boundingBoxOfPath
        expect(!bars.isEmpty && q.bounds.insetBy(dx:2,dy:2).contains(bars) && DragHints.path(q,[],scale:1).isEmpty,"they stay inside the picture \(bars)")

        // Each edge moves the picture only the way that is natural there, the one across from it the same way.
        let sheet = Tilt.corners(CGRect(x:0,y:0,width:400,height:300)), sideways: Set<W> = [.left], corners: Set<W> = [.left,.up,.upLeft]
        func held(_ x:CGFloat,_ y:CGFloat,_ w:Set<W>) -> DragHints.Grip? { DragHints.grip(CGPoint(x:x,y:y),sheet,w,within:40) }
        let across: Bool = held(10,150,sideways) == .across && held(390,150,sideways) == .across && held(200,10,sideways) == nil && held(200,150,sideways) == nil && held(-3,150,sideways) == nil
        let corner: Bool = held(12,14,corners) == .falling && held(390,290,corners) == .falling && held(390,10,corners) != .falling && held(200,290,corners) == .upDown && held(10,150,corners) == .across
        let along: Bool = DragHints.Grip.across.along(CGPoint(x:-90,y:40)) == CGPoint(x:-90,y:0) && DragHints.Grip.falling.along(CGPoint(x:-90,y:-70)) == CGPoint(x:-80,y:-80) && DragHints.Grip.rising.along(CGPoint(x:90,y:-70)) == CGPoint(x:80,y:-80)
        expect(across && corner && along,"an edge moves a picture its own way, so does the opposite one, and a corner diagonally \(across) \(corner) \(along)")
        let marked = DragHints.path(q,[.left],scale:1).boundingBoxOfPath
        expect(marked.width > q.bounds.width*0.7,"and both have their mark \(marked)")

        let hint = DragHints(frame:CGRect(x:0,y:0,width:640,height:360))
        hint.show(CameraLayout.slant.quad(in:CGRect(x:0,y:0,width:640,height:360),aspect:16.0/9),slant); hint.fade(to:DragHints.near); snap("hints",hint,0.4)
        // The chalkboard: over the slide, with the camera's places, and what is written on it goes with it.
        boardLayout = .full; boardOnLeft = false
        setBoard(true); draw(CACurrentMediaTime())
        let plain = shot()
        func green(_ c:[Int]) -> Bool { c[1] > c[2]+10 && c[1] > c[0]+3 && c[1] > 26 && c[1] < 110 }
        let allGreen: Bool = green(at(plain,20,20)) && green(at(plain,320,180)) && green(at(plain,620,335))
        let window: Bool = board.panel?.isVisible == true && board.panel?.frame == guide.screenCrop
        expect(allGreen && window,"the chalkboard covers the frame, dark green \(at(plain,320,180))")
        // The ledge: gray metal along the lower edge.
        let metal = (374..<382).map { at(plain,$0,352) }, beside = [at(plain,60,352),at(plain,210,352),at(plain,430,352),at(plain,600,352)], gray: Bool = metal.allSatisfy { ($0.max() ?? 0)-($0.min() ?? 0) < 16 && $0[1] > 70 }
        expect(gray && beside.allSatisfy(green),"an aluminium ledge in the middle of its lower edge, and board beside it \(metal[0]) \(beside)")
        checkBoard(expect,plain)
        let t = CACurrentMediaTime()
        laser.set(.pen(.chalk))
        laser.begin(CGPoint(x:300,y:150),at:t,under:nil)
        for k in 1...20 { laser.extend(CGPoint(x:300+CGFloat(k)*4,y:150+CGFloat(k%5)*3),at:t+Double(k)*0.01) }
        let live = laser.marks.last
        laser.end(at:t+0.4); laser.tick(t+0.5,mouse:far)
        let mark = laser.marks.last, written = shot()
        let levels: Bool = live?.level == 2 && mark?.level == 2 && mark?.background == Chalkboard.light
        let home: Bool = laser.places == [Laser.Place.board(0)], seen = differ(written,plain,CGRect(x:295,y:140,width:90,height:30))
        expect(levels && home && seen > 60,"writing on it is on the board \(live?.level ?? -1)")
        picture("board",written)
        // Dragged two steps to the right: the slanted place, by the camera's own way.
        let step = Self.cameraGestureStep
        dragBoard(0,0); dragBoard(1,step); dragBoard(2,2*step)
        expect(boardLayout == .slant && !boardOnLeft && (board.glide != nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion),"the same drag as for the camera takes it to the side")
        if let g = board.glide { stepPaneGlide(board,g+Self.cameraGlideTime/2) }
        laser.follow(t+0.6); let carried = laser.marks.last
        if let g = board.glide { stepPaneGlide(board,g+1) }
        draw(CACurrentMediaTime())
        laser.tick(t+1.0,mouse:far); laser.tick(t+1.4,mouse:far)
        let place = panePlace(.board), landed = laser.marks.last, aside = shot()
        let onTheWay: Bool = carried?.revision == mark?.revision && carried?.warp != nil, arrived: Bool = landed?.warp == nil && landed?.clip == place?.box
        let toTheRight: Bool = (landed?.points.first?.x ?? 0) > 400
        expect(onTheWay && arrived && toTheRight,"what is written on it moves with it, and is drawn again where it lands")
        expect(at(aside,100,180) == at(clean,100,180) && green(at(aside,600,300)),"beside it the slide shows again")
        var trip = [String]()
        for (dx,dy) in [(CGFloat(1),CGFloat(0)),(0,1),(0,-1),(-6,0),(3,0)] {
            dragBoard(0,0); dragBoard(2,dx*step,dy*step)
            if let g = board.glide { stepPaneGlide(board,g+1) }
            trip.append("\(boardLayout)"+(boardLayout.centred ? "" : boardOnLeft ? " left" : " right"))
        }
        let again = trip.joined(separator:", ")
        // In cinema also the whole height at either edge, as a 16:9 picture; nothing on it is stretched there.
        framing.change(.cinema); fitCameraPlace(); draw(CACurrentMediaTime())
        let film = paneLadder().filter { $0.layout == .fullEdge }.count
        dragBoard(0,0); dragBoard(2,step); if let g = board.glide { stepPaneGlide(board,g+1) }
        let edgeQuad = gpu.paneQuad(.board,in:CGRect(x:0,y:0,width:2000,height:900)), eb = edgeQuad.bounds
        let filmed: Bool = boardLayout == .fullEdge && !boardOnLeft && abs(eb.width/eb.height-16.0/9) < 0.02 && abs(eb.maxX-2000) < 1
        let true1: Bool = abs(edgeQuad.crop.width*Renderer.boardAspect/edgeQuad.crop.height-eb.width/eb.height) < 0.03
        expect(film == 2 && filmed && true1,"in cinema the board also has the 16:9 places at the edges \(eb) \(edgeQuad.crop)")
        dragBoard(0,0); dragBoard(2,-step); if let g = board.glide { stepPaneGlide(board,g+1) }
        framing.change(.wide); fitCameraPlace(); framing.setCrop(CGRect(x:0,y:0,width:640,height:360)); draw(CACurrentMediaTime())
        // Its own shape is 20:9: in a 16:9 frame it stands whole at the lower edge, and a step up it stands at the upper one; two steps, and it fills the frame.
        let own = gpu.paneQuad(.board,in:CGRect(x:0,y:0,width:1920,height:1080)), ob = own.bounds
        let stands: Bool = boardLayout == .whole && abs(ob.width/ob.height-20.0/9) < 0.01 && ob.maxY == 1080 && own.crop == CGRect(x:0,y:0,width:1,height:1)
        dragBoard(0,0); dragBoard(2,0,-step); if let g = board.glide { stepPaneGlide(board,g+1) }
        let raised = boardLayout == .wholeTop && gpu.paneQuad(.board,in:CGRect(x:0,y:0,width:1920,height:1080)).bounds.minY == 0
        dragBoard(0,0); dragBoard(2,0,step); let lowered = boardLayout; dragBoard(0,0); dragBoard(2,0,-2*step); if let g = board.glide { stepPaneGlide(board,g+1) }
        expect(stands && raised && lowered == .whole && boardLayout == .full,"the board keeps its own shape, 20:9, at the lower or the upper edge, and can be made to fill the frame \(ob) \(raised) \(lowered) \(boardLayout)")
        expect(again == "small right, smallBelow right, small right, small left, whole","and to every place the camera has: "+again)
        // The camera lies over the board, and over what is written on it.
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil,64,36,kCVPixelFormatType_32BGRA,[kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
        if let made {
            CVPixelBufferLockBaseAddress(made,[]); memset(CVPixelBufferGetBaseAddress(made)!,0xF0,CVPixelBufferGetDataSize(made)); CVPixelBufferUnlockBaseAddress(made,[])
        }
        let kept = (gpu.cameraLayout,gpu.cameraOnLeft,gpu.cameraGap)
        laser.tick(t+2,mouse:far); laser.tick(t+2.4,mouse:far)
        gpu.cameraLayout = .full; gpu.cameraGap = false; _ = gpu.acceptCamera(made)
        let covered = shot(), white1: Bool = at(covered,340,153).allSatisfy { $0 > 230 }, white2: Bool = at(covered,20,20).allSatisfy { $0 > 230 }
        expect(white1 && white2,"the camera picture is in front of the board and its writing")

        // The board half see-through: the slide shines through, the writing stays as it is.
        _ = gpu.acceptCamera(nil)
        setBoardClear(true); let thin = shot(), under = at(clean,20,20), solidOne = at(plain,20,20), mixed = at(thin,20,20)
        func between2(_ m:[Int],_ a:[Int],_ b:[Int],_ share:Double) -> Bool {
            (0..<3).allSatisfy { i -> Bool in
                let want: Double = Double(a[i])*(1-share)+Double(b[i])*share
                return abs(Double(m[i])-want) < 4
            }
        }
        let blend = between2(mixed,under,solidOne,Double(Chalkboard.clear))
        setBoardClear(false)
        expect(blend && shot() == plain || blend && laser.count > 0,"the board can be half see-through \(under) \(solidOne) \(mixed)")
        // It comes and goes softly, and its writing in step with it.
        slowInTests = true; laser.tick(t+2.6,mouse:far)
        let f0 = CACurrentMediaTime(); setBoard(false)
        if let f = board.fade { stepPaneFade(board,f.start+Pane.fadeTime/2) }
        let half = gpu.pane(.board).shade, halfShot = shot(), halfMark = laser.marks.count
        if let f = board.fade { stepPaneFade(board,f.start+1) }
        let gone0 = gpu.pane(.board).shade == 0 && board.fade == nil
        slowInTests = false; setBoard(true)
        let mid = between2(at(halfShot,20,20),under,solidOne,0.5)
        expect(abs(half-0.5) < 0.01 && mid && halfMark == 1 && gone0 && f0 > 0,"it fades together with what is written on it \(half) \(at(halfShot,20,20))")

        // The curtain: everything below its edge has the background's colour for the audience; the board and the camera
        // picture hang in front of it.
        _ = gpu.acceptCamera(made)
        gpu.cameraLayout = .small; gpu.cameraOnLeft = true
        self.place(board,(.slant,false)); if let g = board.glide { stepPaneGlide(board,g+1) }
        gpu.curtainColor = SIMD3<Float>(0.2,0.4,0.6); gpu.curtain = 200
        let hung = shot(), cloth = at(hung,280,330)
        let above: Bool = at(hung,300,100) == at(clean,300,100), tinted: Bool = zip(cloth,[153,102,51]).allSatisfy { abs($0-$1) <= 1 }, face: Bool = at(hung,40,250).allSatisfy { $0 > 230 }, chalkboard: Bool = green(at(hung,600,300))
        expect(above && tinted && face && chalkboard,"below the edge only the curtain in its colour, the board and the camera picture \(cloth) \(above) \(face) \(chalkboard)")
        picture("curtain",hung)
        setBoard(false); _ = gpu.acceptCamera(nil)
        let solid = shot()
        gpu.accept(Frame(buffer:pattern(CGSize(width:960,height:540)).buffer,time:0,pattern:false))
        let other = shot()
        let same = differ(solid,other,CGRect(x:0,y:202,width:640,height:158)) == 0
        expect(same && solid != other,"nothing at all shows through it")
        gpu.accept(Frame(buffer:pattern(CGSize(width:1920,height:1080)).buffer,time:0,pattern:false))
        (gpu.cameraLayout,gpu.cameraOnLeft,gpu.cameraGap) = kept
        gpu.curtain = nil
        expect(laser.marks.isEmpty && laser.count == 1,"with the board its writing goes")
        board.layout = .full; setBoard(true); draw(CACurrentMediaTime()); laser.tick(t+3,mouse:far); laser.tick(t+3.4,mouse:far)
        laser.tick(t+6,mouse:far); laser.tick(t+8,mouse:far)
        let spread = laser.marks.first?.points.map(\.x) ?? [], span = (spread.max() ?? 0)-(spread.min() ?? 0)
        expect(laser.marks.count == 1 && span > 52 && span < 64,"and comes back with it, made smaller meanwhile like all writing: \(span)")
        // What is being written under the curtain does not show either.
        setBoard(false); laser.clear()
        curtain.open(at:360,to:200)
        curtain.stops = [CurtainStop(at:90,reach:24,main:true),CurtainStop(at:200,reach:24,main:true),CurtainStop(at:240,reach:5),CurtainStop(at:300,reach:24,main:true)]
        var clock = CACurrentMediaTime()
        func run(_ s:Double) { for _ in 0..<Int(s*60) { clock += 1.0/60; stepCurtain(clock,mouse:far) } }
        run(2)
        let hangs: Bool = curtain.y == 200 && gpu.curtain == 200 && laser.curtain == 200
        let there: Bool = hangs && curtain.panel?.isVisible == true && curtain.tab?.isVisible == true
        laser.begin(CGPoint(x:200,y:260),at:clock,under:nil); laser.extend(CGPoint(x:300,y:270),at:clock+0.1)
        let secret = laser.marks.last
        laser.end(at:clock+0.5); laser.clear()
        expect(there && (secret?.clip?.maxY ?? 999) <= 200.001 && !curtain.moving,"the curtain comes to its height, and writing under it stays hidden")
        snap("cloth",curtain.panel?.contentView,1); snap("grip",curtain.tab?.contentView)
        // The hand: free between the stops, drawn to one that is near; a click goes to the next.
        func pullTo(_ from:CGFloat,_ to:CGFloat,_ speed:CGFloat) -> CGFloat {
            curtain.take(at:from); let steps = max(1,Int(abs(to-from)/speed*60))
            for n in 1...steps { clock += 1.0/60; curtain.pull((to-from)*CGFloat(n)/CGFloat(steps),in:framing.crop,at:clock); stepCurtain(clock,mouse:far) }
            let g = curtain.goal; curtain.letGo(); return g
        }
        let between = pullTo(200,262,400), snagged = pullTo(200,108,400), exact = pullTo(200,108,30), top = pullTo(200,-700,900)
        run(2)
        let next = curtain.next(in:framing.crop), up = { self.curtain.send(to:200); return self.curtain.next(in:self.framing.crop,up:true) }(), down = curtain.next(in:framing.crop)
        expect(abs(between-262) < 0.01 && snagged == 90 && abs(exact-108) < 0.01 && top == 0,"a quick hand is drawn to a stop that is near, a slow one leaves the edge anywhere \(between) \(snagged) \(exact) \(top)")
        expect(next == 90 && up == 90 && down == 300,"a click, or Option with an arrow, goes to the next good place \(next) \(up) \(down)")
        // It trails the hand like the frame: never past it, without a jerk at the start.
        curtain.open(at:100,to:100); curtain.send(to:300,pace:Soft.hand); var way = [CGFloat]()
        for _ in 0..<90 { clock += 1.0/60; stepCurtain(clock,mouse:far); way.append(curtain.y) }
        let jumps = zip(way,way.dropFirst()).map { $1-$0 }
        expect((way.max() ?? 999) <= 300 && way[0]-100 < 4 && jumps.allSatisfy { $0 >= 0 } && (jumps.max() ?? 0) < 13 && curtain.y == 300,"it moves like something viscous \(way[0]) \(jumps.max() ?? 0)")
        // With the arrows' own key, and only while it hangs.
        navKey(.up,126); let byKey = curtain.goal; navKey(.down,125); let byKey2 = curtain.goal
        expect(byKey == 200 && byKey2 == 300 || byKey < 300 && byKey2 > byKey,"⌥↑ and ⌥↓ move the curtain while it hangs \(byKey) \(byKey2)")
        // The places come from the picture itself.
        framing.setCrop(CGRect(x:0,y:0,width:1920,height:1080)); draw(CACurrentMediaTime())
        lookForStops()
        let found = curtain.stops
        print("INFO  curtain stops on the test picture: \(found.map { "\(Int($0.at)):\(Int($0.reach))\($0.main ? "*" : "")" }) color \(curtain.color)")
        stepCurtain(clock+0.5,mouse:far); let paperish = gpu.curtainColor
        framing.setCrop(CGRect(x:0,y:0,width:640,height:360)); draw(CACurrentMediaTime())
        setCurtain(false); run(2)
        let away: Bool = !curtain.on && gpu.curtain == nil && curtain.panel?.isVisible != true && curtain.tab?.isVisible != true
        expect(away && !found.isEmpty && paperish.x > 0.9 && paperish.y > 0.9,"it takes the background's colour, and goes away below \(paperish)")
        // Rows of text: three paragraphs, the third with a wide gap before it.
        let text: [Range<Int>] = [20..<30,36..<46,52..<62,90..<100,106..<116,160..<170,176..<186]
        let paper = SIMD3<Int32>(250,250,250), print1 = SIMD3<Int32>(20,20,20)
        let rows = ScreenRows(width:100,height:240) { x,y -> SIMD3<Int32> in
            let letters: Bool = x > 10 && x < 80 && x%3 == 0
            return letters && text.contains { $0.contains(y) } ? print1 : paper
        }
        let stops = rows.stops().filter(\.main).map(\.at)
        let one: Bool = stops.contains { $0 >= 66 && $0 <= 86 }, two: Bool = stops.contains { $0 >= 120 && $0 <= 158 }, never: Bool = !stops.contains { y in text.contains { $0.contains(y) } }
        expect(one && two && never,"the natural places are the gaps between paragraphs \(stops)")

        // A tap away from writing changes the ink; beside writing it is a dot.
        laser.set(.pen(.ballpoint)); let ink = laser.color(.pen(.ballpoint))
        let t2 = CACurrentMediaTime()
        func tap(_ p:CGPoint,_ t:Double) { laser.begin(p,at:t,under:nil); laser.end(at:t+0.08) }
        tap(CGPoint(x:500,y:300),t2); let flipped = laser.color(.pen(.ballpoint)) != ink && laser.count == 0
        laser.begin(CGPoint(x:200,y:200),at:t2+1,under:nil); for k in 1...10 { laser.extend(CGPoint(x:200,y:200+CGFloat(k)*3),at:t2+1+Double(k)*0.02) }; laser.end(at:t2+1.4)
        let now = laser.color(.pen(.ballpoint))
        tap(CGPoint(x:201,y:188),t2+2); let dot = laser.count == 2 && laser.color(.pen(.ballpoint)) == now
        tap(CGPoint(x:560,y:60),t2+3); let back = laser.color(.pen(.ballpoint)) == ink && laser.count == 2
        laser.begin(CGPoint(x:560,y:60),at:t2+4,under:nil); laser.end(at:t2+4.6); let rest = laser.count == 3 && laser.color(.pen(.ballpoint)) == ink
        expect(flipped && dot && back && rest,"a quick tap away from writing changes the ink, beside it it is a dot \(flipped) \(dot) \(back) \(rest)")
        // Held down without moving, the tool changes its colour while the button is still down; going on draws in it.
        laser.clear(); let first = laser.color(.pen(.ballpoint)), t3 = CACurrentMediaTime()
        laser.begin(CGPoint(x:300,y:100),at:t3,under:nil); laser.tick(t3+0.3,mouse:far); let early = laser.color(.pen(.ballpoint))
        laser.tick(t3+0.7,mouse:far); let held = laser.color(.pen(.ballpoint)); laser.tick(t3+0.9,mouse:far); laser.end(at:t3+1); let none = laser.count
        laser.begin(CGPoint(x:300,y:100),at:t3+2,under:nil); laser.tick(t3+2.7,mouse:far); for k in 1...10 { laser.extend(CGPoint(x:300+CGFloat(k)*6,y:100),at:t3+2.7+Double(k)*0.02) }; laser.end(at:t3+3)
        let drawn = laser.marks.last?.color
        expect(early == first && held != first && none == 0 && laser.count == 1 && drawn == first && laser.color(.pen(.ballpoint)) == first,"a long press changes to the other colour and leaves no mark \(first) \(early) \(held) \(none) \(drawn ?? -1)")
        laser.clear(); laser.set(nil)

        checkReader(expect)
        checkPlaces(expect)
        checkLens(expect)
        framing.setCrop(old); draw(CACurrentMediaTime())
    }

    /// For looking at it.
    private func snap(_ name:String,_ view:NSView?,_ back:CGFloat = 0.55) {
        guard let v = view, v.bounds.width > 1 else { return }
        v.layoutSubtreeIfNeeded(); v.window?.displayIfNeeded(); CATransaction.flush()
        let s = v.bounds.size, k: CGFloat = 2
        guard let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds), let c = CGContext(data:nil,width:Int(s.width*k),height:Int(s.height*k),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.setFillColor(CGColor(gray:back,alpha:1)); c.fill(CGRect(x:0,y:0,width:s.width*k,height:s.height*k)); c.scaleBy(x:k,y:k)
        v.layer?.render(in:c)
        v.cacheDisplay(in:v.bounds,to:rep)
        if let i = rep.cgImage { c.draw(i,in:v.bounds) }
        if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE \(name) "+png.base64EncodedString()) }
    }
    private func checkReader(_ expect:(Bool,String)->Void) {
        let far = CGPoint(x:-9000,y:-9000)
        let typed: [(String,String?)] = [("example.org/a.pdf","https://example.org/a.pdf"),(" http://example.org/a.pdf\n","https://example.org/a.pdf"),("https://arxiv.org/abs/2101.00001","https://arxiv.org/pdf/2101.00001"),
                                         ("not an address",nil),("",nil),("/tmp/x.pdf","file:///tmp/x.pdf")]
        expect(typed.allSatisfy { Reader.address($0.0)?.absoluteString == $0.1 },"addresses: \(typed.map { Reader.address($0.0)?.absoluteString ?? "–" })")
        // Six slides, made here: each with a field of its own colour, one with something in every corner.
        let data = NSMutableData()
        var box = CGRect(x:0,y:0,width:640,height:360)
        guard let sink = CGDataConsumer(data:data), let c = CGContext(consumer:sink,mediaBox:&box,nil) else { expect(false,"a test PDF"); return }
        for n in 0..<6 {
            c.beginPDFPage(nil)
            c.setFillColor(CGColor(gray:1,alpha:1)); c.fill(box)
            c.setFillColor(CGColor(srgbRed:CGFloat(n)/6,green:0.3,blue:0.5,alpha:1)); c.fill(CGRect(x:260,y:200,width:200,height:60))
            if n == 2 { c.setFillColor(CGColor(gray:0.2,alpha:1)); c.fill(CGRect(x:30,y:20,width:60,height:40)); c.fill(CGRect(x:600,y:330,width:10,height:10)) }
            c.endPDFPage()
        }
        c.closePDF()
        guard let d = PDFDocument(data:data as Data) else { expect(false,"a test PDF opens"); return }
        framePDF.performClick(nil)
        expect(reader.asking && !reader.shown && overControls(CGPoint(x:reader.chooser?.frame.midX ?? 0,y:reader.chooser?.frame.midY ?? 0)),"the PDF button asks for a file or an address")
        snap("chooser",reader.chooser?.contentView)
        reader.show(d,name:"test.pdf",key:"/tmp/test.pdf")
        let t = CACurrentMediaTime()
        func ready(_ at:Double) { syncPane(pdf,at,mouse:far); preparePages(at); draw(CACurrentMediaTime()); laser.tick(at,mouse:far); laser.tick(at+0.4,mouse:far) }
        ready(t)
        func shot() -> [UInt8] { gpu.probe(framing,w:640,h:360) }
        func at(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { x >= 0 && y >= 0 && x < 640 && y < 360 ? (0..<3).map { Int(b[4*(y*640+x)+$0]) } : [-1,-1,-1] }
        func near(_ a:[Int],_ b:[Int],_ d:Int = 4) -> Bool { zip(a,b).allSatisfy { abs($0-$1) <= d } }
        /// The colour at a spot of a page, given in its own points from the upper left.
        func seen(_ b:[UInt8],_ n:Int,_ x:CGFloat,_ y:CGFloat) -> [Int] { panePlace(.page(reader.id,n)).map { let p = $0.screen(CGPoint(x:x/640,y:y/360)); return at(b,Int(p.x-framing.crop.minX),Int(p.y-framing.crop.minY)) } ?? [-2,-2,-2] }
        func field(_ n:Int) -> [Int] { [128,77,Int((CGFloat(n)*255/6).rounded())] }
        func role(_ n:Int) -> String { reader.deck.slots[n].map { "\($0.role)" } ?? "none" }
        let white = [255,255,255]
        let open: Bool = reader.shown && !reader.asking && pdf.on && pdf.panel?.isVisible == true && pdf.panel?.frame == guide.screenCrop && pdf.panel?.level == CropGuide.cameraLevel
        let one = shot(), cut = reader.cut
        let trimmed: Bool = abs(cut.minX-30.0/640*2/3) < 0.004 && abs(1-cut.maxX-30.0/640*2/3) < 0.004 && abs(cut.minY-20.0/360*2/3) < 0.006 && abs(1-cut.maxY-20.0/360*2/3) < 0.006
        expect(open && near(seen(one,0,300,130),field(0)) && near(seen(one,0,100,250),white) && reader.deck.slots.count == 1 && reader.counter.stringValue == "1 / 6","the first page is alone in the frame \(seen(one,0,300,130)) \(reader.counter.stringValue)")
        expect(trimmed,"a third of the margins that all pages have is left \(cut)")
        // Writing on it, then the next page: the first one goes into the lower left corner and takes its writing along.
        laser.set(.pen(.ballpoint))
        laser.begin(CGPoint(x:200,y:80),at:t,under:nil); for k in 1...10 { laser.extend(CGPoint(x:200+CGFloat(k)*8,y:80),at:t+Double(k)*0.02) }; laser.end(at:t+0.4)
        laser.tick(t+0.5,mouse:far)
        let ink = laser.marks.last, spot = panePlace(.page(reader.id,0))?.picture(ink?.points.first ?? .zero) ?? .zero
        func off(_ n:Int) -> CGFloat { guard let q = panePlace(.page(reader.id,n))?.screen(spot), let p = laser.marks.last?.points.first else { return 999 }; return hypot(q.x-p.x,q.y-p.y) }
        reader.on(nil); ready(t+1)
        let two = shot(), small = reader.deck.slots[0]?.box ?? .zero, mini = laser.marks.last
        let lower: Bool = small.minX < 0.02 && small.maxY > 0.54 && small.width < 0.3, both: Bool = near(seen(two,1,300,130),field(1)) && near(seen(two,0,300,130),field(0),12)
        expect(lower && both && role(0) == "corner" && role(1) == "main" && reader.counter.stringValue == "2 / 6","beside a page the one before it is in the lower left corner \(small) \(seen(two,1,300,130)) \(seen(two,0,300,130))")
        expect(mini?.level == 1 && mini?.page == 0 && off(0) < 0.6 && (mini?.width ?? 9) < (ink?.width ?? 0)*0.4,"with its writing, as small as it is \(off(0)) \(mini?.width ?? 0)")
        snapShot("slides",two)
        // Over an empty place its paper is see-through; over something it is not.
        let clear = reader.deck.slots[0]?.back.at ?? 9
        reader.on(nil); ready(t+2); let three = shot(), covers = reader.deck.slots[1]?.back.at ?? 0
        snapShot("slides3",three)
        expect(clear == 0 && covers > 0.9 && near(seen(three,2,300,130),field(2)),"its paper is see-through, except over something else \(clear) \(covers)")
        // For a moment the small one becomes the large one, which goes to the upper right; the next page ends that.
        reader.swap(); ready(t+3); let up = reader.deck.slots[2]?.box ?? .zero, swapped = role(1)+" "+role(2), four = shot(), seen4 = near(seen(four,1,300,130),field(1)) && near(seen(four,2,300,130),field(2),12)
        reader.on(nil); ready(t+4); let after = role(2)+" "+role(3)+" "+role(1)
        expect(swapped == "main aside" && up.maxX > 0.98 && up.minY < 0.02 && seen4 && after == "corner main none","they change places for a moment \(swapped) \(up) \(after) \(seen4)"); snapShot("swapped",four)
        // Pinned, it stays while one goes on. Its × takes the second page away.
        reader.pin(2); reader.on(nil); reader.on(nil); ready(t+5); let kept = role(2)+" "+role(5)+" "+role(4); reader.setSecond(false); let alone = reader.deck.slots.count; reader.secondAction(nil); let again = role(4)
        expect(kept == "corner main none" && alone == 1 && again == "corner","a pinned page stays \(kept) \(alone) \(again)")
        // Dragged by hand it grows on its way, and lets the other one shrink; let go too early it goes back.
        reader.drag(0,4,0,0); reader.drag(1,4,0.05,-0.02); reader.drag(2,4,0.05,-0.02); let back = role(4); reader.drag(0,4,0,0); reader.drag(1,4,0.32,-0.2); reader.drag(2,4,0.32,-0.2); let offered = role(4)+" "+role(5), pairs = reader.mains
        let one4 = reader.deck.slots[4]?.box ?? .zero, one5 = reader.deck.slots[5]?.box ?? .zero, order4 = reader.deck.order.last
        reader.drag(0,5,0,0); reader.drag(2,5,0.01,0); let order5 = reader.deck.order.last; ready(t+5.5); snapShot("offered",gpu.probe(framing,w:640,h:360))
        reader.drag(0,4,0,0); reader.drag(1,4,0.2,-0.12); reader.drag(2,4,0.2,-0.12); let moved = role(4)+" "+role(3)
        let halves: Bool = abs(one4.width-0.53) < 0.02 && abs(one5.width-0.53) < 0.02 && one4.midX < 0.35 && one4.midY > one5.midY && one5.midX > 0.65
        expect(back == "corner" && offered == "new old" && pairs == [4,5] && halves && moved == "main corner","dragged to the middle both are there half as large, dragged once more it stays alone \(back) \(offered) \(one4) \(one5) \(moved)")
        expect(order4 == 4 && order5 == 5,"the one last in the hand lies in front \(order4 ?? -1) \(order5 ?? -1)"); reader.go(0)
        // In motion: nothing jumps, and every page keeps its proportions.
        reader.slowly = true; reader.go(1); var clock = CACurrentMediaTime(), last = reader.deck.slots[0]?.box ?? .zero, worst: CGFloat = 0, bent: CGFloat = 0
        for _ in 0..<240 { clock += 1.0/60; reader.step(clock); if let b = reader.deck.slots[0]?.box { worst = max(worst,abs(b.midX-last.midX)+abs(b.width-last.width)); bent = max(bent,abs(b.width/b.height-reader.deck.aspects[0])); last = b } }
        reader.slowly = false
        expect(worst > 0.005 && worst < 0.09 && bent < 1e-9 && !reader.moving && role(0) == "corner","the page glides into its corner \(worst) \(bent) \(reader.moving) \(role(0))")
        // The next page comes in from the upper right corner while the one before goes to the lower left, and out of it.
        reader.go(2); reader.slowly = true; reader.go(3); clock = CACurrentMediaTime(); reader.step(clock)
        let comes = reader.deck.slots[3]?.box ?? .zero, goes0 = reader.deck.slots[1]?.leaving == true
        for _ in 0..<14 { clock += 1.0/60; reader.step(clock) }
        let half = reader.deck.slots[3]?.box ?? .zero, solid = reader.deck.slots.values.allSatisfy { $0.alpha.at == 1 }
        snapShot("turning",gpu.probe(framing,w:640,h:360))
        for _ in 0..<200 { clock += 1.0/60; reader.step(clock) }
        let rested = reader.deck.slots.keys.sorted() == [2,3], stage = reader.deck.slots[3]?.box ?? .zero
        reader.go(2); let away3 = reader.deck.slots[3].map { ($0.w.goal,$0.x.goal,$0.y.goal) } ?? (0,0,0), as2 = reader.deck.slots[1]?.w.goal ?? 0; reader.step(clock); for _ in 0..<8 { clock += 1.0/60; reader.step(clock) }; let returns = reader.deck.slots[1]?.box ?? .zero
        for _ in 0..<200 { clock += 1.0/60; reader.step(clock) }; reader.slowly = false
        expect(comes.minX > 0.95 && comes.maxY < 0.3 && goes0 && half.midX < comes.midX-0.1 && half.midY > comes.midY && half.width > comes.width && solid && rested && abs(stage.midX-0.5) < 0.2,"the next page moves in from the upper right corner, growing, and nothing fades \(comes) \(half) \(solid) \(rested)")
        expect(returns.minX < 0 && returns.maxY > reader.deck.ratio && reader.deck.slots.keys.sorted() == [1,2],"going back the one before comes in from the lower left \(returns)")
        expect(abs(away3.0-as2) < 0.01 && away3.1 > 1 && away3.2 < 0,"and the one that leaves by the upper right is as small there as the one in the lower left \(away3) \(as2)")
        reader.go(0); reader.go(1)
        // In cinema a 16:9 page leaves room beside it: nothing overlaps there. An upright page has the other beside it like in a book.
        let film = Deck.boxes(0.45,main:16.0/9,corner:16.0/9,above:16.0/9,aside:nil), book = Deck.boxes(9.0/16,main:0.77,corner:0.77,above:nil,aside:nil), tower = Deck.boxes(20.0/9,main:16.0/9,corner:16.0/9,above:nil,aside:nil)
        func apart(_ b:[Deck.Role:(box:CGRect,back:CGFloat)]) -> Bool { let all = b.values.map(\.box); return all.indices.allSatisfy { i in all.indices.allSatisfy { j in i >= j || all[i].intersection(all[j]).width*all[i].intersection(all[j]).height < 1e-9 } } }
        let mainFilm = film[.main]?.box ?? .zero, besideFilm = film[.corner]?.box ?? .zero, overlap = besideFilm.maxX-mainFilm.minX
        expect(film.count == 3 && besideFilm.width > 0.205 && overlap > 0 && overlap < 0.03 && film[.corner]?.back == 1,"in cinema the small page is a fifth larger and lies a little over the large one \(besideFilm) \(mainFilm)")
        expect(book.count == 2 && apart(book) && apart(tower) && (book[.corner]?.box.width ?? 0) > 0.3,"where there is room the pages lie beside each other")
        let pair = Deck.boxes(9.0/16,main:0.77,corner:0.77,above:nil,aside:nil), back2 = Deck.boxes(9.0/16,main:0.77,corner:nil,above:nil,aside:0.77), narrow = Deck.boxes(0.7,main:0.9,corner:0.8,above:nil,aside:nil)
        func twins(_ p:[Deck.Role:(box:CGRect,back:CGFloat)]) -> Bool {
            guard let m = p[.main]?.box, let c = p[.corner]?.box else { return false }
            let level: Bool = m.height == c.height && m.minY == c.minY, beside: Bool = c.minX >= 0 && c.maxX < m.minX && m.maxX <= 1
            return level && beside
        }
        let twin: Bool = twins(pair) && twins(narrow)
        expect(twin && pair[.main]?.box.height == 9.0/16 && back2[.main]?.box == pair[.main]?.box && back2[.aside]?.box == pair[.corner]?.box,"two upright pages in a lying frame are as large as each other \(pair) \(narrow)")
        // It moves like the board, also tilted, with its writing.
        let step = Self.cameraGestureStep
        dragPane(pdf,0,0); dragPane(pdf,2,-3*step); if let g = pdf.glide { stepPaneGlide(pdf,g+1) }
        reader.step(clock+1); ready(t+7)
        let tiny = shot(), quad = gpu.paneQuad(.pdf,in:CGRect(x:0,y:0,width:640,height:360)), paper = at(tiny,Int(quad.bounds.midX),Int(quad.bounds.minY)+16), beside = at(tiny,500,20)
        expect(pdf.layout == .small && pdf.left && near(paper,white,6) && !near(beside,white,2) && near(seen(tiny,1,300,130),field(1),14) && off(0) < 0.6,"it goes to the camera's places, also tilted, with its writing \(pdf.layout) \(paper) \(beside) \(seen(tiny,1,300,130)) \(off(0))")
        snapShot("pdfsmall",tiny)
        place(pdf,(.full,false)); if let g = pdf.glide { stepPaneGlide(pdf,g+1) }
        let there = framing.crop; framing.change(.cinema); fitCameraPlace(); framing.setCrop(CGRect(x:0,y:0,width:960,height:432)); ready(t+7.2); reader.step(clock+1.5); draw(CACurrentMediaTime())
        snapShot("cinema",gpu.probe(framing,w:960,h:432),960,432)
        framing.change(.wide); fitCameraPlace(); framing.setCrop(there); ready(t+7.4); reader.step(clock+1.7)
        place(pdf,(.full,false)); if let g = pdf.glide { stepPaneGlide(pdf,g+1) }; reader.step(clock+2); ready(t+8)
        if let r = paneScreenRect(.pdf) { reader.update(CACurrentMediaTime(),over:r,in:guide.screenCrop,mouse:CGPoint(x:r.midX,y:r.maxY-10),writing:false)
            let s = reader.strip?.frame ?? .zero
            expect(reader.strip?.isVisible == true && r.contains(s) && abs(s.midX-r.midX) <= 1 && r.maxY-s.maxY < 8,"the strip with the page buttons hangs in the middle of the upper edge \(s) in \(r)") }
        snap("strip",reader.strip?.contentView)
        let two2 = NSImageView(frame:CGRect(x:0,y:0,width:80,height:40)); two2.image = NSImage(size:NSSize(width:80,height:40),flipped:false) { _ in Self.sponge(on:true).draw(at:CGPoint(x:6,y:6),from:.zero,operation:.sourceOver,fraction:1); Self.sponge(on:false).draw(at:CGPoint(x:44,y:6),from:.zero,operation:.sourceOver,fraction:1); return true }; snap("sponge",two2,0.16)
        // The frame moves: the pages, their strip and the writing move with it.
        let stood = framing.crop; framing.setCrop(CGRect(x:200,y:150,width:640,height:360)); draw(CACurrentMediaTime()); ready(t+9)
        expect(pdf.panel?.frame == guide.screenCrop && off(0) < 0.6,"it moves with the frame \(off(0))"); framing.setCrop(stood); draw(CACurrentMediaTime()); ready(t+10)
        // The wheel turns one page for each push; enlarged, it moves the page first.
        let from = reader.deck.current
        reader.scroll(0,-0.02,pushing:true,100); reader.scroll(0,-0.02,pushing:true,100.02); reader.scroll(0,-0.05,pushing:true,100.04); let pushed = reader.deck.current
        reader.scroll(0,-0.05,pushing:true,101); let next = reader.deck.current
        reader.larger(nil); reader.scroll(0,-0.01,pushing:true,102); let stays = reader.deck.current; reader.smaller(nil)
        expect(pushed == from+1 && next == from+2 && stays == next && reader.deck.zoom == 1,"the wheel turns one page for each push \(from) \(pushed) \(next)")
        reader.go(1); checkThumbs(expect); reader.go(1); ready(t+11)
        framePDF.performClick(nil); laser.tick(t+12,mouse:far)
        let gone = laser.marks.isEmpty && !reader.shown && gpu.pane(.pdf).shade == 0 && pdf.panel?.isVisible != true
        framePDF.performClick(nil); ready(t+13)
        expect(gone && reader.shown && laser.count == 1 && laser.marks.count == 1,"hidden and shown again, the writing is still on its page")
        // A page that is turned, with a cut-off margin.
        if let turned = d.page(at:0)?.copy() as? PDFPage {
            let odd = PDFDocument(); turned.setBounds(CGRect(x:40,y:20,width:560,height:320),for:.cropBox); turned.rotation = 90; odd.insert(turned,at:0)
            laser.clear(); reader.show(odd,name:"odd.pdf",key:"/tmp/odd.pdf"); ready(t+15)
            // 320 wide and 560 high now. The field is 220…420 from the left and 180…240 from below in the margin; turned to the
            // right that is 180…240 from the left and 220…420 from the top.
            let s = shot(), v = panePlace(.page(reader.id,0))
            func look(_ x:CGFloat,_ y:CGFloat) -> [Int] { let p = v?.screen(CGPoint(x:x/320,y:y/560)) ?? .zero; return at(s,Int(p.x-framing.crop.minX),Int(p.y-framing.crop.minY)) }
            expect(abs((reader.shapes.first ?? 0)-320.0/560) < 1e-6 && near(look(210,320),field(0)) && near(look(150,320),white),"a turned page with its margin cut off lies right \(look(210,320)) \(look(150,320))")
        } else { expect(false,"a turned page") }
        reader.hide(); stepThumbs(CACurrentMediaTime(),far); laser.clear(); laser.set(nil)
    }
    /// The row of small pages: under the frame, or inside it where there is no room, and beside an upright one.
    private func checkThumbs(_ expect:(Bool,String)->Void) {
        let far = CGPoint(x:-9000,y:-9000), old = framing.crop
        guard let s = source else { return }
        let screen = position(s.frame)
        framing.setCrop(CGRect(x:300,y:100,width:960,height:540)); draw(CACurrentMediaTime())
        var clock = CACurrentMediaTime()
        func run(_ m:CGPoint,_ sec:Double) { for _ in 0..<Int(sec*60) { clock += 1.0/60; stepThumbs(clock,m) } }
        run(far,0.5)
        let crop = guide.screenCrop ?? .zero, p = thumbs.panel, v = thumbs.view, below = thumbPlace(crop,screen)
        expect(p?.isVisible == true && !below.inside && below.rest.maxY < crop.minY && below.rest.width < crop.width && below.rest.width > crop.width*0.8 && abs(below.rest.midX-crop.midX) < 1,"with room under the frame the small pages are there \(below.rest) \(crop)")
        // Over a page it grows, and the others make way; a click shows it.
        if let p, let v, v.mids.count == 6 {
            let start = p.frame.minX+Thumbs.pad+(below.rest.width-2*Thumbs.pad-(v.mids[5]+v.sizes[5]/2))/2, m = CGPoint(x:start+v.mids[4],y:p.frame.minY+20)
            run(m,1); let hit = v.page(at:CGPoint(x:m.x-p.frame.minX,y:20)), on = overThumbs(m), took = !p.ignoresMouseEvents
            snap("thumbs",v,0.35)
            run(far,1); let away = !overThumbs(CGPoint(x:m.x,y:p.frame.maxY-2)) && p.ignoresMouseEvents
            expect(hit == 4 && on && took && away,"the one under the mouse grows and can be taken \(hit ?? -1) \(on) \(took) \(away)")
            v.click?(4); let shown = reader.page
            run(far,0.6); let marked = v.current
            expect(shown == 4 && marked == 4,"a click shows it, and the bar marks it")
            // Dragged into the frame, and into the lower left corner of the pages.
            dragThumb(0,2,m); dragThumb(1,2,CGPoint(x:crop.midX,y:crop.midY)); let hand = thumbs.holding; dragThumb(2,2,CGPoint(x:crop.midX,y:crop.midY)); let first = reader.deck.coming, both = reader.mains; run(far,0.1); let framed = v.mains
            dragThumb(0,2,m); dragThumb(2,2,CGPoint(x:crop.midX,y:crop.midY)); let dropped = reader.page
            dragThumb(0,5,m); dragThumb(2,5,CGPoint(x:crop.minX+60,y:crop.minY+50)); let pinned = reader.deck.pinned
            dragThumb(0,0,m); dragThumb(2,0,CGPoint(x:crop.midX,y:crop.maxY+40)); let missed = reader.page
            expect(first == 2 && both == [2,4] && framed == both,"dragged into the frame it first lies beside the one that is shown \(first ?? -1) \(both) \(framed)")
            expect(hand && dropped == 2 && pinned == 5 && missed == 2 && !thumbs.holding,"dragged into the frame it is shown, dragged into the corner it is pinned \(dropped) \(pinned ?? -1) \(missed)")
            reader.pin(nil)
            // More pages than there is room for: at the ends arrows with their number push the row on.
            let long = Thumbs(frame:CGRect(x:0,y:0,width:600,height:170)), rim = CGPoint(x:590,y:30), begin = CGPoint(x:8,y:30)
            long.set([CGFloat](repeating:16.0/9,count:30),across:60,down:false); long.show(0)
            func steps(_ p:CGPoint?) { for _ in 0..<60 { clock += 1.0/60; long.look(p); long.step(clock) { [weak self] n in self?.reader.thumb(n%6,{}) } } }
            steps(nil); let quiet = long.endWords; steps(rim); let words = long.endWords, after = long.beyond.after, hitEnd = long.end(at:rim), none = long.end(at:begin)
            if let back = hitEnd { long.turn(back:back) }; steps(rim); let less = long.beyond; steps(begin); let both2 = long.endWords; snap("thumbsmore",long,0.35)
            expect(quiet == ["",""] && words == ["","\(after) more"] && after > 20 && hitEnd == false && none == nil && less.before > 2 && less.after < after && both2 == ["\(less.before) more",""],"at the ends of a long row arrows say how many pages there are beyond \(words) \(less) \(both2)")
        } else { expect(false,"six small pages") }
        // The next page peeps out of the upper right corner.
        reader.go(1)
        if let r = paneScreenRect(.pdf) {
            let at = CGPoint(x:r.maxX-50,y:r.maxY-28), m = CGPoint(x:r.midX,y:r.midY)
            // Not while a pen is in hand.
            let kind = laser.mode; stepPeel(clock,at); let penned = kind != nil && !peel.shown; laser.set(nil)
            stepPeel(clock+0.05,m); let hidden = penned && !peel.shown && nextPage(at:at) == nil; stepPeel(clock+0.1,at); let there = nextPage(at:at), mine = grip(.pdf,at) == nil, inside = r.width*peel.place.minX+r.minX < at.x
            if let view = pdf.surface { peel.view.displayIfNeeded(); _ = view }; snap("peel",peel.view,0.5)
            reader.pull(0,2,peel.place,0,0); reader.pull(1,2,peel.place,-0.3,0.1); reader.pull(2,2,peel.place,-0.3,0.1); let came = reader.page
            stepPeel(clock+0.2,m); let goes = nextPage(at:at) == nil; laser.set(kind)
            expect(hidden && there == 2 && mine && inside && came == 2 && goes,"the next page peeps out of the upper right corner and can be pulled in \(hidden) \(there ?? -1) \(mine) \(inside) \(came) \(goes)")
        }
        framing.setCrop(CGRect(x:0,y:0,width:s.frame.width,height:s.frame.width*9/16)); draw(CACurrentMediaTime()); run(far,0.3)
        let big = guide.screenCrop ?? .zero, within = thumbPlace(big,CGRect(x:big.minX,y:big.minY,width:big.width,height:big.height))
        expect(within.inside && big.contains(within.rest),"without room they are inside the frame, at its lower edge \(within.rest) \(big)")
        framing.change(.portrait); fitCameraPlace(); framing.setCrop(CGRect(x:700,y:60,width:432,height:960)); draw(CACurrentMediaTime()); run(far,0.3)
        let tall = guide.screenCrop ?? .zero, left = thumbPlace(tall,screen), a = Self.thumbSize(tall), b = Self.thumbSize(crop)
        expect(!left.inside && left.rest.maxX < tall.minX && thumbs.view?.down == true && a <= 98 && b <= 98 && a >= 44,"beside an upright frame they run down its left side \(left.rest) \(a) \(b)")
        if let v = thumbs.view { snap("thumbsdown",v,0.35) }
        framing.change(.wide); fitCameraPlace(); framing.setCrop(old); draw(CACurrentMediaTime()); run(far,0.2)
    }
    /// The nine boards.
    private func checkWall(_ expect:(Bool,String)->Void) {
        let far = CGPoint(x:-9000,y:-9000), t = CACurrentMediaTime()
        func write(_ y:CGFloat) { laser.set(.pen(.chalk)); laser.begin(CGPoint(x:200,y:y),at:t,under:nil); for k in 1...20 { laser.extend(CGPoint(x:200+CGFloat(k)*8,y:y+CGFloat(k%3)),at:t+Double(k)*0.02) }; laser.end(at:t+0.5); laser.set(nil); laser.tick(t+0.6,mouse:far) }
        laser.clear(); write(90); let first = laser.marks.last?.points.first ?? .zero
        showBoard(1); laser.tick(t+1,mouse:far); let empty = laser.marks.isEmpty && laser.count == 1; write(200); let two = laser.marks.count
        showBoard(0); laser.tick(t+2,mouse:far); laser.tick(t+3,mouse:far); let back = laser.marks.first?.points.first ?? .zero
        expect(empty && two == 1 && laser.marks.count == 1 && laser.boardsWritten == [0,1] && hypot(back.x-first.x,back.y-first.y) < 0.5,"every board keeps its own writing \(empty) \(two) \(laser.boardsWritten) \(back) \(first)")
        // Asked for, the one that hangs high comes down in front, and the other goes up, both without a jump.
        slowInTests = true; showBoard(2); var clock = CACurrentMediaTime(); stepWall(clock); var worst: CGFloat = 0, last = wall.at(2), crossed = false, steps = 0
        while wall.moving, steps < 400 {
            clock += 1.0/60; steps += 1; stepWall(clock)
            let a = wall.at(2), b = wall.at(0); worst = max(worst,abs(a.y-last.y)); last = a
            if abs(a.y+b.y+1) > 1e-6 || a.x != 0 { worst = 9 }
            if !crossed, a.y > -0.45 {
                crossed = true
                expect(gpu.wall.map(\.number) == [0,2],"the one that comes is in front"); laser.follow(CACurrentMediaTime()); laser.redraw()
                snapShot("wall",gpu.probe(framing,w:1280,h:720),1280,720)
            }
        }
        expect(crossed && worst < 0.06 && steps > 50 && steps < 200 && gpu.wall == [Renderer.BoardSeen(number:2,at:.zero)],"boards pass each other like in a classroom \(worst) \(steps)")
        // To the other pair the view goes sideways.
        showBoard(3); clock = CACurrentMediaTime(); stepWall(clock); for _ in 0..<18 { clock += 1.0/60; stepWall(clock) }
        let seen = gpu.wall; snapShot("wallside",gpu.probe(framing,w:1280,h:720),1280,720)
        for _ in 0..<300 { clock += 1.0/60; stepWall(clock) }
        slowInTests = false
        expect(seen.count >= 2 && wall.current == 3 && !wall.moving,"and sideways to the other pair \(seen)")
        stepBoardNumbers(clock,mouse:far); let buttons = numberButtons
        // 1 to 3 hang on the left, 4 to 6 on the right; 3 is down now, 1 waits at its place, 4 to 6 are at home.
        let f = buttons.map(\.frame), columns: Bool = f.count == 9 && f[6].minX == f[7].minX && f[6].minX == f[8].minX && f[5].maxX < f[6].minX && f[6].maxY < f[7].minY && f[0].minX == f[1].minX && f[0].minX == f[2].minX && f[3].minX == f[4].minX && f[3].minX == f[5].minX && f[0].maxX < f[3].minX
        let lies: Bool = columns && f[2].maxY < f[1].minY && f[1].maxY < f[0].minY && f[3].maxY < f[4].minY && f[4].maxY < f[5].minY && f[2].minY == f[3].minY
        expect(lies,"the numbers lie as the boards hang \(f)")
        let place = paneScreenRect(.board) ?? .zero, box = boardNumbers?.frame ?? .zero
        let top: Bool = place.contains(box) && abs(box.midX-Self.numberGap-Self.numberSize.width/2-place.midX) <= 1.5 && place.maxY-box.maxY < 40
        let single = buttons.filter { !$0.isHidden }.map(\.tag), empty2 = overControls(CGPoint(x:box.midX,y:box.midY)), outline = numberOutline?.number ?? -1, faint = numberOutline?.alphaValue ?? 0
        snap("outline",boardNumbers?.contentView,0.12)
        stepBoardNumbers(clock,mouse:CGPoint(x:box.midX,y:box.minY-10)); let beside = numbersOpen
        stepBoardNumbers(clock,mouse:CGPoint(x:box.midX,y:box.midY)); let six = buttons.filter { !$0.isHidden }.count, none = numberOutline?.alphaValue ?? 1
        stepBoardNumbers(clock,mouse:CGPoint(x:box.midX,y:box.minY-10)); let stays = numbersOpen
        expect(single.isEmpty && !empty2 && outline == 3 && faint == 1 && !beside && six == 9 && none == 0 && stays,"an outline of the number of the board one sees; the mouse on it turns it into the small numbers of all \(single) \(empty2) \(outline) \(faint) \(beside) \(six) \(none) \(stays)")
        expect(top && boardNumbers?.isVisible == true && overControls(CGPoint(x:box.midX,y:box.midY)),"nine small numbers in the middle of its upper edge \(box) \(place)")
        snap("numbers",boardNumbers?.contentView,0.12)
        buttons.first?.performClick(nil); let home = numberButtons.map(\.frame.minY)
        expect(wall.current == 0 && home.count == 9 && home[0] < home[1] && home[1] < home[2] && home[0] == home[3],"a click on one brings its board, and all are at home again \(home)")
        // The other colour of the board: black slate.
        let greens = gpu.probe(framing,w:640,h:360), spot0 = 4*(120*640+300); setSlate(true); let slates = gpu.probe(framing,w:640,h:360); snapShot("slate",slates); setSlate(false)
        let g0 = (0..<3).map { Int(greens[spot0+$0]) }, s0 = (0..<3).map { Int(slates[spot0+$0]) }
        expect(g0[1] > g0[2]+10 && (s0.max() ?? 0)-(s0.min() ?? 0) < 12 && (s0.max() ?? 0) < 70 && gpu.slate == false,"the board can be black \(g0) \(s0)")
        // Writing on a board shrinks after a while like anywhere else.
        laser.clear(); write(150); let w0 = laser.marks.last?.points.map(\.x) ?? [], t9 = t+0.5
        laser.tick(t9+laser.shrinkDelay+0.1,mouse:far); laser.tick(t9+laser.shrinkDelay+0.2+Laser.shrinkTime,mouse:far); let w1 = laser.marks.last?.points.map(\.x) ?? []
        let wide0 = (w0.max() ?? 0)-(w0.min() ?? 0), wide1 = (w1.max() ?? 0)-(w1.min() ?? 0)
        expect(wide0 > 100 && abs(wide1-wide0*Laser.shrinkTo) < 2,"writing on a board shrinks too \(wide0) \(wide1)")
        laser.clear(); write(90); showBoard(1); write(200); showBoard(0)
        laser.erase([.board(1)]); laser.tick(CACurrentMediaTime()+2,mouse:far); expect(laser.boardsWritten == [0],"one board is wiped, the others stay")
        laser.clear()
    }
    /// The chalk and the eraser in the hand, the edges by which pictures are moved, and the arrows there.
    private func checkHands(_ expect:(Bool,String)->Void) {
        func near(_ a:[Int],_ b:[Int],_ d:Int) -> Bool { zip(a,b).allSatisfy { abs($0-$1) <= d } }
        func at(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { (0..<3).map { Int(b[4*(y*1280+x)+$0]) } }
        let far0 = CGPoint(x:-9000,y:-9000)
        // The hand leans the stick against its way, and it stands a little steeper off the board.
        var hand = ChalkHand(); hand.take(nil); var clock = 100.0
        for k in 0..<60 { clock += 1.0/120; hand.move(CGPoint(x:CGFloat(k)*8,y:0),clock,writing:true,width:1920) }
        let right = hand.turn.at; for k in 0..<60 { clock += 1.0/120; hand.move(CGPoint(x:480-CGFloat(k)*8,y:0),clock,writing:true,width:1920) }
        let left = hand.turn.at; for _ in 0..<120 { clock += 1.0/120; hand.move(.zero,clock,writing:false,width:1920) }
        expect(right < ChalkHand.slant-0.08 && left > ChalkHand.slant+0.08 && hand.turn.at > ChalkHand.slant+0.1 && hand.tip == .zero,"the chalk leans as it is drawn along \(right) \(left) \(hand.turn.at)")
        hand.take(CGPoint(x:-40,y:10)); hand.move(CGPoint(x:300,y:300),clock+0.01,writing:false,width:1920)
        expect(abs(hand.tip.x-262) < 6 && hand.turn.at < 0.2,"and is lifted from where it lay \(hand.tip) \(hand.turn.at)")
        gpu.pen = PenMark(at:CGPoint(x:framing.crop.midX,y:framing.crop.midY),size:18,color:"chalk",tip:CGColor(gray:1,alpha:1),stick:PenMark.Stick(rose:true,turn:ChalkHand.slant,unit:0.6))
        let b = gpu.probe(framing,w:1280,h:720), k = CGFloat(1280)/framing.crop.width, m = BoardPicture.length*0.5*0.6*k
        let body = at(b,640+Int(cos(ChalkHand.slant)*m),360-Int(sin(ChalkHand.slant)*m)); gpu.pen = nil
        snapShot("chalk",b,1280,720)
        expect(body[2] > 150 && body[2] > body[1]+30,"the audience sees the same stick, its tip where it writes \(body)")
        // The eraser is taken along, stays a moment where it is let go, and goes back by itself.
        let r = shelfBox(.eraser) ?? .zero, rest = CGPoint(x:r.midX,y:r.midY)
        if let s = source, let p = boardSpot(rest), let q = boardSpot(CGPoint(x:0.3,y:0.4)) {
            let screen = position(s.frame); func on(_ p:CGPoint) -> CGPoint { CGPoint(x:screen.minX+p.x,y:screen.maxY-p.y) }
            wipe(1,on(p)); var t = CACurrentMediaTime(); for _ in 0..<60 { t += 1.0/60; wipe(1,on(q)); stepLedge(t) }
            let there = gpu.loose[.eraser]?.at ?? .zero; wipe(2,on(q)); let stays = gpu.loose[.eraser]?.at ?? .zero
            t = CACurrentMediaTime(); for _ in 0..<30 { t += 1.0/60; stepLedge(t) }; let still = gpu.loose[.eraser]?.at ?? .zero
            var worst: CGFloat = 0, last = still, n = 0; while !ledge.isEmpty, n < 600 { n += 1; t += 1.0/60; stepLedge(t); if let a = gpu.loose[.eraser]?.at { worst = max(worst,hypot(a.x-last.x,a.y-last.y)); last = a } }
            expect(hypot(there.x-0.3,there.y-0.4) < 0.01 && hypot(stays.x-0.3,stays.y-0.4) < 0.02 && still == stays,"the eraser follows the hand and stays where it is let go \(there) \(stays) \(still)")
            expect(gpu.loose.isEmpty && worst < 0.03 && hypot(last.x-rest.x,last.y-rest.y) < 0.01 && wiping == nil,"then it goes back to the ledge \(worst) \(last) \(rest)")
        }
        // Only the edges move a picture.
        if let q = paneScreenRect(.board) {
            let band = edgeBand, inside = onEdge(.board,CGPoint(x:q.midX,y:q.midY)), edge = onEdge(.board,CGPoint(x:q.minX+band-3,y:q.midY)), beyond = onEdge(.board,CGPoint(x:q.minX+band+3,y:q.midY)), out = onEdge(.board,CGPoint(x:q.minX-3,y:q.midY))
            let item = shelfBox(.cream).flatMap { boardSpot(CGPoint(x:$0.midX,y:$0.midY)) }.flatMap { p in source.map { s in let r = position(s.frame); return onEdge(.board,CGPoint(x:r.minX+p.x,y:r.maxY-p.y)) } }
            expect(!inside && edge && !beyond && !out && item == false && band > 30 && band < 60,"a picture is moved by its edges, as broad as the bar, not by its middle and not by its chalk \(band) \(inside) \(edge) \(beyond) \(out) \(item as Any)")
        }
        // The pen that belongs to the board gives way to the hand over the camera picture, until a pen is chosen in the menu.
        let wasPlace = (cameraLayout,cameraOnLeft), wantedCamera = cameraWanted
        cameraWanted = true; cameraStandsIn = true; placeCamera((.small,false)); cameraGlide = nil; gpu.cameraMorph = nil
        laser.set(.pen(.chalk)); penForBoard = true
        if let r = screenRect(.camera) {
            let m = CGPoint(x:r.midX,y:r.midY); lookForBars(1,m); let hand = barHold == .slab(.camera)
            lookForBars(1,CGPoint(x:r.minX-200,y:r.midY)); let board = barHold == nil
            laser.set(nil); penForBoard = true; penAction(NSButton()); let chosen = !penForBoard && laser.mode?.isPen == true
            lookForBars(1,m); let writes = barHold == nil; penColumn.close()
            expect(hand && board && chosen && writes,"with the board's chalk the camera picture is moved, with a pen from the menu written on \(hand) \(board) \(chosen) \(writes)")
        } else { expect(false,"the camera picture is there") }
        laser.set(nil); lookForBars(1,far0); cameraStandsIn = false; penForBoard = false; placeCamera(wasPlace); cameraWanted = wantedCamera; cameraGlide = nil; gpu.cameraMorph = nil
        // At the pointer one arrow after the other comes and goes, once around; dragged there is only the one for its way.
        let ways: Set<DragHints.Way> = [.left,.right,.up], seen = (0..<60).map { DragHints.showing(ways,at:Double($0)/10) }
        let order = [DragHints.Way](seen.compactMap { $0.max { $0.alpha < $1.alpha }?.way }.reduce(into:[]) { if $0.last != $1 { $0.append($1) } })
        let most = seen.flatMap { $0 }.map(\.alpha).max() ?? 0, ended = seen.suffix(8).allSatisfy(\.isEmpty), begins = seen[0].isEmpty
        let box = DragHints.arrow(.right,10).boundingBoxOfPath, down = DragHints.arrow(.down,10).boundingBoxOfPath
        let points: Bool = abs(box.maxX-10) < 0.01 && abs(box.minX+9.2) < 0.01 && abs(box.midY) < 0.01 && abs(down.minY+10) < 0.01 && abs(down.midX) < 0.01
        let quiet: Bool = DragHints.cursor([]) === NSCursor.arrow && DragHints.cursor(ways,at:9) !== NSCursor.openHand && DragHints.cursor(ways,at:9) !== NSCursor.arrow
        expect(order == [.up,.right] && DragHints.arrows(ways).map(\.both) == [false,true] && most > 0.99 && begins && ended && points && quiet,"the arrows come once, one after the other \(order) \(most) \(begins) \(ended) \(quiet)")
        // Between two things that could be done there is a narrow seam where nothing is.
        if let q = paneScreenRect(.board), let r = shelfBox(.eraser), let p = boardSpot(CGPoint(x:r.minX,y:r.midY)), let s = source {
            let at = position(s.frame), rim = CGPoint(x:at.minX+p.x,y:at.maxY-p.y), y = min(rim.y,q.maxY-4)
            let steps = stride(from:CGFloat(-14),through:6,by:0.5).map { d -> Int in let m = CGPoint(x:rim.x+d,y:y); return shelfItem(at:m) != nil ? 2 : onEdge(.board,m) ? 1 : 0 }
            let seam = steps.filter { $0 == 0 }.count
            expect(steps.first == 1 && steps.last == 2 && seam >= 6 && seam <= 16 && steps == steps.sorted { ($0 == 1 ? 0 : $0 == 0 ? 1 : 2) < ($1 == 1 ? 0 : $1 == 0 ? 1 : 2) },"a narrow dead seam lies between two things to take hold of \(steps)")
        }
        let surface = CameraSurface(gpu.device)
        surface.hints.show(CameraQuad(corners:Tilt.corners(CGRect(x:0,y:0,width:300,height:200)),crop:CGRect(x:0,y:0,width:1,height:1)),ways)
        surface.steer(CGPoint(x:3,y:0)); let early = surface.heading; surface.steer(CGPoint(x:12,y:2)); let right2 = surface.heading; surface.steer(CGPoint(x:12,y:30)); let same = surface.heading; surface.steer(CGPoint(x:-9,y:31)); let left2 = surface.heading; surface.letGo()
        expect(early == nil && right2 == .right && same == .right && left2 == .left && surface.heading == nil,"dragged, only the arrow of its way is left")
        // Dragged, the arrow stays on the edge it was taken by, wherever that goes.
        let host = DragHints(frame:CGRect(x:0,y:0,width:640,height:360)), start0 = CameraLayout.portrait.quad(in:host.bounds,aspect:16.0/9), end0 = CameraLayout.small.quad(in:host.bounds,aspect:16.0/9,left:true)
        host.show(start0,ways); host.take(at:CGPoint(x:start0.bounds.minX+12,y:180),DragHints.cursor(ways,at:99)); let began = host.signAt
        host.show(end0,ways); let went = host.signAt; host.letGo(); let stays2 = host.signShown; let now0 = CACurrentMediaTime(); for k in 0..<30 { host.step(now0+0.8+Double(k)/20) }
        let glued: Bool = abs(began.x-start0.bounds.minX-12) < 0.5 && went.x > end0.bounds.minX && went.x < end0.bounds.minX+14 && went.y > end0.bounds.minY && went.y < end0.bounds.maxY
        expect(glued && stays2 && !host.signShown,"the arrow goes with the edge it was taken by, and then fades \(began) \(went) \(stays2)")
        let signs = NSImageView(frame:CGRect(x:0,y:0,width:460,height:50))
        signs.image = NSImage(size:NSSize(width:460,height:50),flipped:false) { _ in
            for n in 0..<9 { let c = DragHints.cursor(n > 6 ? [.up,.down] : [.left,.right,.up],at:Double(n)*3.2/6); c.image.draw(at:CGPoint(x:CGFloat(n)*50+2,y:2),from:.zero,operation:.sourceOver,fraction:1) }
            return true
        }
        snap("signs",signs,0.6)
        let icons = NSImageView(frame:CGRect(x:0,y:0,width:360,height:20))
        icons.image = NSImage(size:NSSize(width:360,height:20),flipped:false) { _ in for (k,n) in InkShape.directionChoices.enumerated() { Self.directionIcon(n).draw(in:CGRect(x:CGFloat(k)*20+1,y:1,width:18,height:18)) }; return true }
        snap("directions",icons,0.95)
        // The sound: silent at rest, louder the quicker, and a knock for every new line.
        var voice = ChalkVoice(rate:48_000), out = [Float](repeating:0,count:9600)
        func loud(_ v:Float,_ k:Int) -> Float { out.withUnsafeMutableBufferPointer { voice.fill($0.baseAddress!,9600,speed:v,knocks:k) }; return (out.suffix(4800).map { $0*$0 }.reduce(0,+)/4800).squareRoot() }
        let quick = loud(1,1), slow = loud(0.25,0); _ = loud(0,0); let silent = loud(0,0)
        func rub(_ v:Float) -> Float { out.withUnsafeMutableBufferPointer { voice.fill($0.baseAddress!,9600,speed:0,knocks:0,felt:v) }; return (out.suffix(4800).map { $0*$0 }.reduce(0,+)/4800).squareRoot() }
        let felt = rub(0.8); _ = rub(0); let still = rub(0); expect(felt > 0.0015 && felt < quick && still < 0.0005,"the eraser rustles softly while it moves \(felt) \(still)")
        expect(quick > slow*1.4 && slow > 0.002 && quick < 0.03 && silent < 0.001 && out.allSatisfy { $0.isFinite },"chalk sounds when it moves \(quick) \(slow) \(silent)")
    }
    /// The board's frame, its ledge and what lies there.
    private func checkBoard(_ expect:(Bool,String)->Void,_ plain:[UInt8]) {
        func at(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { (0..<3).map { Int(b[4*(y*640+x)+$0]) } }
        func metal(_ c:[Int]) -> Bool { (c.max() ?? 0)-(c.min() ?? 0) < 26 && c[1] > 60 }
        let edges = [at(plain,1,180),at(plain,638,180),at(plain,320,1)]
        expect(edges.allSatisfy(metal),"a thin aluminium frame all around it \(edges)")
        // Whatever its size, nothing on it is stretched.
        let slide = CGRect(x:0,y:0,width:1920,height:1080), tall = CGRect(x:0,y:0,width:864,height:1920)
        let sizes = [(slide,slide),(CGRect(x:0,y:0,width:243,height:540),slide),(tall,tall),(CGRect(x:0,y:0,width:864,height:389),tall)].map { Renderer.boardSize($0.0,in:$0.1) }
        let shapes = sizes.map { s,trim -> CGFloat in let b = Renderer.itemBox(.cream,s,trim); return b.width*s.width/(b.height*s.height) }
        let halves = sizes.map { Renderer.shelfHalf($0.size,$0.trim)/$0.size.height }, native = Renderer.shelfHalf(CGSize(width:1920,height:864),1)*2/864
        expect(abs(native-0.45) < 0.01 && halves.allSatisfy { $0 > 0.2 },"the ledge is as long as 9:20 of the board's height \(native) \(halves)")
        let whole = sizes.allSatisfy { s,trim in BoardPicture.Item.allCases.allSatisfy { let b = Renderer.itemBox($0,s,trim); return b.minX > 0 && b.maxX < 1 && b.maxY < 1 } }
        expect(whole && shapes.allSatisfy { abs($0-shapes[0]) < 1e-6 },"chalk and eraser lie on its ledge and keep their shape in every size \(shapes)")
        // The chalk is taken with a click and put back with another.
        let was = laser.color(.pen(.chalk))
        useShelf(.rose); syncShelf(); let rose = laser.mode == .pen(.chalk) && laser.color(.pen(.chalk)) == 1 && gpu.taken == [.rose]
        useShelf(.cream); syncShelf(); let cream = laser.color(.pen(.chalk)) == 0 && gpu.taken == [.cream]
        useShelf(.cream); syncShelf(); let put = laser.mode == nil && gpu.taken.isEmpty
        expect(rose && cream && put,"the two sticks of chalk can be used \(rose) \(cream) \(put)")
        // The eraser takes away what it touches, and only that; a click on it wipes everything, the next brings it back.
        laser.set(.pen(.chalk)); let t = CACurrentMediaTime(), far = CGPoint(x:-9000,y:-9000)
        laser.begin(CGPoint(x:200,y:150),at:t,under:nil); for k in 1...40 { laser.extend(CGPoint(x:200+CGFloat(k)*5,y:150+CGFloat(k%2)),at:t+Double(k)*0.01) }; laser.end(at:t+0.5); laser.tick(t+0.6,mouse:far)
        laser.set(nil)
        let before = laser.count; laser.wipe(CGPoint(x:300,y:120),CGPoint(x:300,y:180),20)
        let parts = laser.marks.map { m in (m.points.map(\.x).min() ?? 0,m.points.map(\.x).max() ?? 0) }.sorted { $0.0 < $1.0 }
        let split: Bool = before == 1 && parts.count == 2 && parts[0].0 < 203 && abs(parts[0].1-280) < 5 && abs(parts[1].0-320) < 5 && parts[1].1 > 395
        // Held down it wipes the board; a click brings it back.
        eraserDown = CACurrentMediaTime(); stepEraser(CACurrentMediaTime()+0.6); laser.tick(CACurrentMediaTime()+1,mouse:far); let still = laser.count
        stepEraser(CACurrentMediaTime()+1.05); laser.tick(CACurrentMediaTime()+1,mouse:far); let wiped = laser.count, held = eraserDone; ledge[.eraser] = nil; useShelf(.eraser); let backAgain = laser.count
        expect(split && still == 2 && wiped == 0 && held && backAgain == 2,"the eraser wipes where it goes \(parts) \(wiped) \(backAgain)")
        laser.clear(); laser.choose(was,for:.pen(.chalk)); laser.set(nil); syncShelf()
        checkWall(expect); checkHands(expect); checkLasso(expect)
        func look(_ name:String,_ l:CameraLayout,_ w:Int,_ h:Int) {
            place(board,(l,false)); if let g = board.glide { stepPaneGlide(board,g+1) }; draw(CACurrentMediaTime())
            snapShot(name,gpu.probe(framing,w:w,h:h),w,h)
        }
        let kept = framing.crop, stood = boardLayout
        look("boardown",.whole,1280,720); look("boardsmall",.slant,1280,720)
        framing.change(.portrait); fitCameraPlace(); framing.setCrop(CGRect(x:0,y:0,width:432,height:960))
        look("boardtall",.full,432,960); look("boardtallown",.whole,432,960); look("boardhalf",.half,432,960)
        framing.change(.wide); fitCameraPlace(); framing.setCrop(kept); place(board,(stood,false)); if let g = board.glide { stepPaneGlide(board,g+1) }
        draw(CACurrentMediaTime())
    }
    /// The lasso, all six boards at once, the glass by its button, and one pointer for one place.
    private func checkLasso(_ expect:(Bool,String)->Void) {
        laser.clear(); laser.set(.pen(.chalk)); let far = CGPoint(x:-9000,y:-9000); var t = CACurrentMediaTime()
        func line(_ x:CGFloat,_ y:CGFloat) { laser.begin(CGPoint(x:x,y:y),at:t,under:nil); for k in 1...12 { laser.extend(CGPoint(x:x+CGFloat(k)*4,y:y+CGFloat(k%3)),at:t+Double(k)*0.01) }; laser.end(at:t+0.2); laser.tick(t+0.25,mouse:far); t += 1 }
        guard let p = panePlace(.board) else { expect(false,"the board is there"); return }
        let a = CGPoint(x:p.box.minX+p.box.width*0.2,y:p.box.minY+p.box.height*0.3), b = CGPoint(x:p.box.minX+p.box.width*0.7,y:p.box.minY+p.box.height*0.6)
        line(a.x,a.y); line(a.x,a.y+90); line(b.x,b.y)
        useShelf(.lasso); syncShelf(); let on = laser.lasso && gpu.taken == [.lasso] && laser.on && framePen.accessibilityValue() as? String == "Off"
        func rope(_ r:CGRect) { let c = [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.minX,y:r.maxY)]
            laser.begin(c[0],at:t,under:nil); for k in 1...40 { let i = (k-1)/10, u = CGFloat((k-1)%10+1)/10, q = c[i], w = c[(i+1)%4]; laser.extend(CGPoint(x:q.x+(w.x-q.x)*u,y:q.y+(w.y-q.y)*u),at:t+Double(k)*0.01) }; laser.end(at:t+0.5) }
        let n = laser.count; rope(CGRect(x:a.x-20,y:a.y-20,width:90,height:140)); let got = laser.roped.map(laser.objectSize) ?? 0, box = laser.roped.flatMap(laser.objectBox) ?? .zero
        laser.begin(CGPoint(x:box.midX,y:box.midY),at:t,under:nil); laser.extend(CGPoint(x:box.midX+30,y:box.midY+10),at:t+0.1); laser.end(at:t+0.2)
        let moved = laser.roped.flatMap(laser.objectBox) ?? .zero
        rope(CGRect(x:b.x+300,y:b.y+200,width:20,height:20)); let none = laser.roped == nil
        useShelf(.lasso); syncShelf(); let off = !laser.lasso && !laser.on && gpu.taken.isEmpty
        expect(on && n == laser.count && got == 2 && abs(moved.minX-box.minX-30) < 1 && abs(moved.minY-box.minY-10) < 1 && none && off,"the lasso makes one group of what lies in its loop, and moves it \(on) \(got) \(box) \(moved) \(none) \(off)")
        // All six at once; what is written is there too, smaller.
        let wide = laser.marks.first.map { $0.points.map(\.x) } ?? [], w0 = (wide.max() ?? 0)-(wide.min() ?? 0)
        seeWall(true); laser.follow(CACurrentMediaTime()); laser.tick(CACurrentMediaTime()+2,mouse:far); laser.tick(CACurrentMediaTime()+3,mouse:far); stepWallView(CACurrentMediaTime()); draw(CACurrentMediaTime())
        let all = gpu.wall.count, cells = wallView?.cells ?? [], inside = cells.count == 9 && cells[3].midX < cells[6].midX && cells.allSatisfy { $0.width > 20 } && cells[0].midY < cells[1].midY && cells[1].midY < cells[2].midY && cells[0].midX < cells[3].midX
        let less = laser.marks.first.map { $0.points.map(\.x) } ?? [], w1 = (less.max() ?? 0)-(less.min() ?? 0)
        snapShot("sixboards",gpu.probe(framing,w:1280,h:720),1280,720); snap("wallview",wallView,0.3)
        wallView?.onPick?(4); let there = wall.current == 4 && !wall.overview && gpu.wall.count == 1; showBoard(0); laser.tick(CACurrentMediaTime()+4,mouse:far); laser.tick(CACurrentMediaTime()+5,mouse:far)
        let back = laser.marks.first.map { $0.points.map(\.x) } ?? [], w2 = (back.max() ?? 0)-(back.min() ?? 0)
        expect(all == 9 && inside && abs(w1-w0*BoardWall.small) < 1.5 && there && abs(w2-w0) < 0.5,"all nine boards are seen at once, and one is chosen \(all) \(inside) \(w0) \(w1) \(w2) \(there)")
        // Much writing on several boards: drawing it does not hold up the step back, neither here nor in the movie.
        do {
            laser.clear(); laser.set(.pen(.chalk))
            for n in [3,1,0] { showBoard(n); for i in 0..<30 { laser.set(.pen(.chalk)); line(p.box.minX+p.box.width*(0.05+0.15*CGFloat(i%6)),p.box.minY+p.box.height*(0.1+0.15*CGFloat(i/6))) } }
            laser.patient = true; gpu.patient = true
            laser.redraw(); let t0 = CACurrentMediaTime(); _ = gpu.probe(framing,w:1920,h:1080); let first = CACurrentMediaTime()-t0
            var longest = 0.0, went = CACurrentMediaTime(); slowInTests = true; seeWall(true)
            for _ in 0..<90 { let q = CACurrentMediaTime(); stepWall(q); laser.follow(q); _ = gpu.probe(framing,w:1920,h:1080); let d = CACurrentMediaTime(); longest = max(longest,d-q); if d-went > 3 { break }; if d-q < 1.0/60 { RunLoop.main.run(until:Date(timeIntervalSinceNow:1.0/60-(d-q))) } }
            went = CACurrentMediaTime()-went
            let until = Date(timeIntervalSinceNow:6); while gpu.stock.waiting > 0, Date() < until { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)) }
            let made = gpu.stock
            print(String(format:"INFO  90 lines on three boards: first picture %.0f ms, longest while stepping back %.0f ms, %d ready",first*1000,longest*1000,made.made))
            expect(longest < 0.1 && made.waiting == 0 && made.made >= 90,"stepping back to all boards goes on evenly with much writing \(longest) \(made)")
            snapShot("sixfull",gpu.probe(framing,w:1280,h:720),1280,720)
            slowInTests = false; seeWall(false,pick:0); wall.overview(false,now:true); laser.patient = false; gpu.patient = false; showBoard(0)
        }
        laser.clear(); laser.set(nil); syncShelf()
        // The glass stops close to its button.
        if let h = lensHome(), let crop = guide.screenCrop, let bar = guide.recordPanel?.frame {
            let s = Lens.share(crop), low = crop.maxY-(h.at.y+s.height/2)*crop.height
            expect(low >= bar.maxY && low < bar.maxY+30*Self.uiScale && h.at.x <= h.from.x+0.01,"the glass comes out of its button and stops just above the bar \(h) \(low) \(bar)")
        } else { expect(false,"the glass has a place to come from") }
        // Trembling where two things meet, the pointer stays what it is.
        pointerIs = 0; _ = settlePointer(.edge(.board),at:CGPoint(x:100,y:100),1); var kinds = Set<Int>()
        for k in 0..<20 { _ = settlePointer(k%2 == 0 ? .plain : .edge(.board),at:CGPoint(x:100+CGFloat(k%2),y:100),1+Double(k)*0.016); kinds.insert(pointerIs) }
        _ = settlePointer(.plain,at:CGPoint(x:104,y:100),2); let gone = pointerIs == App.PointerKind.plain.number
        expect(kinds == [App.PointerKind.edge(.board).number] && gone,"where two things meet the pointer does not flicker \(kinds) \(gone)")
        pointerIs = 0; edgeSeen = .none
    }
    private func snapShot(_ name:String,_ b:[UInt8],_ w:Int = 640,_ h:Int = 360) {
        guard let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let to = c.data else { return }
        b.withUnsafeBytes { to.copyMemory(from:$0.baseAddress!,byteCount:min(b.count,w*h*4)) }
        if let i = c.makeImage(), let png = NSBitmapImageRep(cgImage:i).representation(using:.png,properties:[:]) { print("PICTURE \(name) "+png.base64EncodedString()) }
    }
    /// Two pictures never take the same place, everything lies in its order, and a pen can take hold of the bars.
    private func checkPlaces(_ expect:(Bool,String)->Void) {
        func say(_ s:Spot) -> String { "\(s.layout)"+(s.layout.centred ? "" : s.left ? " left" : " right") }
        let R: Spot = (.small,false), F: Spot = (.full,false)
        // The camera small at the right, the board over the whole frame: the board is dragged onto the camera and stops one size above it.
        func both(_ s:Slab,_ to:Spot,_ base:[Slab:Spot]) -> String { let all = apart(s,to:to,base:base); return Slab.allCases.compactMap { x in all[x].map { "\(x) \(say($0))" } }.joined(separator:", ") }
        let cases = [both(.board,R,[.camera:R,.board:F]),both(.camera,(.slant,false),[.camera:R,.board:(.slant,false)]),both(.camera,F,[.camera:R,.board:F]),
                     both(.camera,(.small,true),[.camera:R,.board:(.small,true)]),both(.pdf,R,[.camera:R,.board:(.slant,false),.pdf:F])]
        expect(cases == ["board slant right, camera small right","board portrait right, camera slant right","board full, camera portrait right",
                         "board small left, camera slant left","pdf portrait right, board slant right, camera small right"],"of two in one place the larger one stays larger: \(cases)")
        // A drag through a place that is taken leaves nothing behind.
        cameraWanted = true; placeCamera((.slant,false)); cameraGlide = nil; gpu.cameraMorph = nil; guide.cameraMorphing = false
        board.layout = .small; board.left = false; setBoard(true)
        let step = Self.cameraGestureStep
        dragBoard(0,0); dragBoard(1,-step); let pushed = say(spot(.camera)), here = say(spot(.board))
        dragBoard(1,-2*step); let backAgain = say(spot(.camera)); dragBoard(2,-2*step)
        expect(pushed == "portrait right" && here == "slant right" && backAgain == "slant right","passing by it makes room and comes back \(here) \(pushed) \(backAgain)")
        // The board comes over the whole frame where the camera is: the camera steps aside, and returns.
        setBoard(false); placeCamera(F); board.layout = .full; setBoard(true); let aside = say(spot(.camera)); setBoard(false); let home = say(spot(.camera))
        expect(aside == "small right" && home == "full","opened over the camera picture it sends it to the side, and back when it goes \(aside) \(home)")
        checkBeside(expect,say)
        // The order of the windows, also after something has lifted one of them.
        guide.setCamera(CameraStandIn(frame:.zero),aspect:16.0/9); setBoard(true); curtain.open(at:300,to:300); stepCurtain(CACurrentMediaTime(),mouse:.zero); draw(CACurrentMediaTime())
        stackGlass(always:true)
        board.panel?.orderFrontRegardless(); stackGlass(always:true)
        let wanted = [curtain.panel,board.panel,guide.cameraPanel].compactMap { $0?.windowNumber }
        let real = Array((NSWindow.windowNumbers(options:[]) ?? []).map(\.intValue).filter(wanted.contains).reversed())
        expect(wanted.count == 3 && (real == wanted || real.isEmpty),"the camera picture always lies over the board, and the curtain under both \(real) \(wanted)")
        curtain.leave(to:300); stepCurtain(CACurrentMediaTime()+1,mouse:.zero); guide.setCamera(nil); cameraWanted = false; placeCamera(F); cameraGlide = nil; gpu.cameraMorph = nil; guide.cameraMorphing = false
        // With the pen in hand: away from the bars it writes, near one it takes hold.
        board.layout = .full; draw(CACurrentMediaTime()); syncPane(board,CACurrentMediaTime(),mouse:.zero); showPane(board)
        if let crop = guide.screenCrop, let s = board.surface {
            s.hints.show(gpu.paneQuad(.board,in:s.bounds),dragWays((.full,false)) { self.dragged(.board,$0,$1,$2) })
            laser.set(.pen(.chalk)); laser.tick(CACurrentMediaTime(),mouse:.zero)
            let bar = CGPoint(x:crop.minX+DragHints.inset+6,y:crop.midY), inside = CGPoint(x:crop.midX,y:crop.midY)
            func look(_ m:CGPoint) -> (Bool,Bool,Bool) { lookForBars(1,m); giveMouse(m); return (barHold != nil,laser.inputWindow?.ignoresMouseEvents ?? false,board.panel?.ignoresMouseEvents ?? false) }
            let a = look(inside), b = look(bar), bright = s.hints.shown, c = look(inside)
            expect(a == (false,false,true) && b == (true,true,false) && c == (false,false,true) && bright == 1,"near a bar the pen lets go and the board can be dragged \(a) \(b) \(c) \(bright)")
            laser.set(nil); lookForBars(1,inside); giveMouse(inside)
            // The × in its corner removes it.
            syncPane(board,2,mouse:CGPoint(x:crop.midX,y:crop.midY)); let x = board.close.panel
            expect(board.close.shown && x.map { crop.contains($0.frame) && $0.frame.midX > crop.midX && $0.frame.midY > crop.midY } == true,"the board has a × in its upper right corner")
            (x?.contentView as? NSButton)?.performClick(nil); expect(!board.on,"which removes it")
        }
        setBoard(false)
    }
    /// A camera picture that has three edges in common with the frame leaves the rest to the PDF, all the way; taken in its
    /// middle it goes only where it stays as large.
    private func checkBeside(_ expect:(Bool,String)->Void,_ say:(Spot)->String) {
        let r = CGRect(x:0,y:0,width:1920,height:1080), step = Self.cameraGestureStep
        func paper() -> CGRect { gpu.paneQuad(.pdf,in:r).bounds }
        func film() -> CGRect { gpu.cameraQuad(in:r,aspect:cameraAspect).bounds }
        func arrive() { let end = CACurrentMediaTime()+2; stepCameraZoom(end); stepCameraGlide(end); stepPaneGlide(pdf,end); stepPaneGlide(board,end) }
        cameraWanted = true; placeCamera((.small,false)); pdf.layout = .full; setPane(pdf,true); arrive()
        let whole = paper(); placeCamera((.slant,false)); arrive(); let one = (paper(),film())
        // From one such place to the next the PDF's edge goes along with the camera picture's.
        placeCamera((.portrait,false)); var seam: CGFloat = 0
        if let g = cameraGlide { for k in 1..<20 { let t = g+Self.cameraGlideTime*Double(k)/20; stepCameraGlide(t); stepPaneGlide(pdf,t); seam = max(seam,abs(paper().maxX-film().minX)) } }
        arrive(); let two = (paper(),film()); placeCamera((.portrait,true)); arrive(); let three = (paper(),film())
        placeCamera((.full,false)); arrive(); let covered = (paper(),pdf.beside == nil); placeCamera((.small,true)); arrive(); let back = paper()
        let fits: Bool = one.0 == CGRect(x:0,y:0,width:one.1.minX,height:1080) && two.0 == CGRect(x:0,y:0,width:two.1.minX,height:1080) && three.0 == CGRect(x:three.1.maxX,y:0,width:1920-three.1.maxX,height:1080)
        expect(whole == r && fits && seam < 1.5 && covered.0 == r && covered.1 && back == r,"beside a camera picture at an edge the PDF fills the rest and moves with it \(one) \(two) \(three) \(seam)")
        // It is dragged towards the camera picture: whole with a small camera, then on the other side.
        placeCamera((.portrait,true)); arrive(); let ways = slabWays(.pdf)
        dragPane(pdf,0,0); dragPane(pdf,1,-step); let mid = (say(spot(.camera)),pdf.beside == nil); dragPane(pdf,1,0); let again = say(spot(.camera)); dragPane(pdf,1,-2*step); dragPane(pdf,2,-2*step); arrive(); let far = (say(spot(.camera)),paper().minX)
        expect(ways == [.left] && mid == ("small left",true) && again == "portrait left" && far == ("portrait right",0),"dragged, the PDF takes the frame and then changes sides with the camera \(ways) \(mid) \(again) \(far)")
        // Held in its middle.
        let a = say(carried((.portrait,false),-100,0)), b = say(carried((.portrait,false),-200,20)), c = say(carried((.small,false),10,170)), d = say(carried((.small,false),-220,170)), e = carries((.slant,true)).map { say($0.spot) }
        placeCamera((.small,false)); arrive(); let inner = cameraCarries.ways
        expect(a == "portrait right" && b == "portrait left" && c == "smallBelow right" && d == "smallBelow left" && e == ["slant right"] && inner == [.left,.down,.downLeft],"in its middle the camera picture is moved without changing its size \(a) \(b) \(c) \(d) \(e) \(inner)")
        setPane(pdf,false); stepPaneFade(pdf,CACurrentMediaTime()+1)
        // A line is as wide on a small board as on the large one, when written and after the board has changed.
        board.layout = .whole; setBoard(true); arrive(); let large = inkScale(panePlace(.board)); place(board,(.small,true)); arrive(); let tiny = inkScale(panePlace(.board))
        do {
            let away = CGPoint(x:-9000,y:-9000), t = CACurrentMediaTime(); laser.clear()
            func put() -> CGFloat { guard let b = boardPlace(wall.current)?.box else { return 0 }; laser.set(.pen(.chalk)); laser.begin(CGPoint(x:b.midX,y:b.midY),at:t,under:nil); for k in 1...12 { laser.extend(CGPoint(x:b.midX+CGFloat(k)*4,y:b.midY+CGFloat(k%3)),at:t+Double(k)*0.02) }; laser.end(at:t+0.4); return laser.marks.last?.width ?? 0 }
            let small = put(); place(board,(.whole,true)); arrive(); laser.tick(t+3,mouse:away); laser.tick(t+4,mouse:away); let grown = laser.marks.last?.width ?? 0, big = put()
            place(board,(.small,true)); arrive(); laser.tick(t+6,mouse:away); laser.tick(t+7,mouse:away); let again = laser.marks.map(\.width)
            expect(large == 1 && tiny == 1 && small > 1 && abs(grown-small) < 0.01 && abs(big-small) < 0.01 && again.count == 2 && again.allSatisfy { abs($0-small) < 0.01 },"chalk is as thick on a board of any size \(small) \(grown) \(big) \(again)")
            // The whole frame made smaller: the line gets thinner with it, so against the board it stays what it was.
            let was = framing.crop, wide0 = laser.marks.last?.width ?? 0, board0 = boardPlace(wall.current)?.box.width ?? 1
            framing.setCrop(CGRect(x:was.minX,y:was.minY,width:was.width*0.6,height:was.height*0.6)); draw(t+7.5); laser.tick(t+8,mouse:away); laser.tick(t+9,mouse:away)
            let wide1 = laser.marks.last?.width ?? 0, board1 = boardPlace(wall.current)?.box.width ?? 1, fresh = put()
            framing.setCrop(was); draw(t+9.5); laser.tick(t+10,mouse:away); laser.tick(t+11,mouse:away); let wide2 = laser.marks.first?.width ?? 0
            expect(board1 < board0*0.7 && abs(wide1/board1-wide0/board0) < 0.02*wide0/board0 && abs(fresh-wide1) < 0.02 && abs(wide2-wide0) < 0.02,"chalk keeps its width against the frame when that gets smaller or larger \(wide0) \(wide1) \(fresh) \(wide2) boards \(board0) \(board1)")
            // A quick line that leaves the board ends at its edge; one that begins just beside it shows only on it.
            place(board,(.whole,true)); arrive(); laser.clear(); penForBoard = true
            let b = boardPlace(wall.current)?.box ?? .zero, e = boardEdge(VideoPlace(box:b,pane:.slate(wall.current)))
            func dash(_ p:[CGPoint]) { laser.set(.pen(.chalk)); laser.begin(p[0],at:t,under:nil); for (k,q) in p.dropFirst().enumerated() { laser.extend(q,at:t+0.01*Double(k+1)) }; laser.end(at:t+0.3) }
            dash([CGPoint(x:b.maxX-90,y:b.midY),CGPoint(x:b.maxX-50,y:b.midY+4),CGPoint(x:b.maxX+40,y:b.midY+30),CGPoint(x:b.maxX+80,y:b.midY+60),CGPoint(x:b.maxX+30,y:b.midY+90),CGPoint(x:b.maxX-60,y:b.midY+110),CGPoint(x:b.maxX-95,y:b.midY+116)])
            let two = laser.marks, free = b.insetBy(dx:e,dy:e)
            dash([CGPoint(x:b.minX-20,y:b.midY),CGPoint(x:b.minX+30,y:b.midY+3),CGPoint(x:b.minX+90,y:b.midY+4),CGPoint(x:b.minX+140,y:b.midY+9)])
            let three = laser.marks, all = three.allSatisfy { m in m.board && m.points.allSatisfy { free.insetBy(dx:-0.5,dy:-0.5).contains($0) } && m.clip.map { free.insetBy(dx:-0.5,dy:-0.5).contains($0) } == true }
            dash([CGPoint(x:b.minX-50,y:b.midY),CGPoint(x:b.minX-30,y:b.midY+3),CGPoint(x:b.minX-20,y:b.midY+4)])
            expect(two.count == 2 && three.count == 3 && all && e > 3 && laser.marks.count == 3,"nothing written on a board shows beside it \(two.count) \(three.count) \(all) \(e) \(laser.marks.count)")
            // The curtain's grip goes out of the board's way.
            func run(_ s:Double) { let c = CACurrentMediaTime(); for n in 0..<Int(s*60) { stepCurtain(c+Double(n)/60,mouse:away) } }
            setCurtain(true); curtain.open(at:framing.crop.midY,to:framing.crop.midY); run(0.5); let covered = curtain.tab?.isVisible == true && (curtain.tab?.frame.intersects(paneScreenRect(.board) ?? .zero) ?? false)
            setBoard(false); stepPaneFade(board,CACurrentMediaTime()+1); run(0.2); let shows = curtain.tab?.isVisible == true; setCurtain(false); run(2)
            expect(!covered && shows,"the curtain's grip does not show on the board \(covered) \(shows)")
            // A screenshot becomes a thing on the board.
            place(board,(.whole,true)); setBoard(true); arrive(); laser.clear()
            let clip = NSPasteboard(name:.init("MangoFrameCheck")); clip.clearContents()
            let shot = NSImage(size:NSSize(width:300,height:200),flipped:false) { r in NSColor.white.setFill(); r.fill(); NSColor.red.setFill(); CGRect(x:0,y:100,width:150,height:100).fill(); return true }
            clip.writeObjects([shot])
            let o = pastePicture(from:clip), r = o.flatMap(laser.objectBox) ?? .zero, held = laser.roped == o && o != nil
            laser.begin(CGPoint(x:r.midX,y:r.midY),at:t,under:nil); laser.extend(CGPoint(x:r.midX+60,y:r.midY-20),at:t+0.1); laser.end(at:t+0.2); let moved = o.flatMap(laser.objectBox) ?? .zero
            if let o { laser.beginResize(o,from:CGPoint(x:moved.maxX,y:moved.maxY)); laser.resizeObject(by:CGPoint(x:moved.width/2,y:moved.height/2)); laser.endResize() }; let large2 = o.flatMap(laser.objectBox) ?? .zero
            let twin = o.flatMap { laser.copyObject($0) }, both = laser.count; if let twin { laser.eraseObject(twin) }; laser.tick(CACurrentMediaTime()+2,mouse:away)
            draw(CACurrentMediaTime()); let seen = gpu.probe(framing,w:1280,h:720); snapShot("pasted",seen,1280,720)
            let k = 1280/framing.crop.width; func at(_ x:CGFloat,_ y:CGFloat) -> [Int] { let i = 4*(Int((y-framing.crop.minY)*k)*1280+Int((x-framing.crop.minX)*k)); return i >= 0 && i+2 < seen.count ? (0..<3).map { Int(seen[i+$0]) } : [] }
            let corner = at(large2.minX+large2.width*0.2,large2.minY+large2.height*0.2), other = at(large2.minX+large2.width*0.8,large2.minY+large2.height*0.8)
            expect(held && abs(r.width/r.height-1.5) < 0.02 && abs(moved.minX-r.minX-60) < 1 && abs(large2.width/moved.width-1.5) < 0.05 && both == 2 && laser.count == 1 && corner.count == 3 && corner[2] > 180 && corner[0] < 90 && (other.min() ?? 0) > 200,"a pasted picture is moved, made larger, copied and taken away \(r) \(moved) \(large2) \(both) \(laser.count) \(corner) \(other)")
            clip.releaseGlobally(); laser.clear(); laser.set(nil); penForBoard = false; place(board,(.small,true)); arrive()
        }
        setBoard(false); stepPaneFade(board,CACurrentMediaTime()+1); board.layout = .full; board.left = false
        placeCamera((.full,false)); arrive()
    }
    /// The magnifying glass: larger inside, centred where it fits, and one can write in it.
    private func checkLens(_ expect:(Bool,String)->Void) {
        let crop = framing.crop, far = CGPoint(x:-9000,y:-9000)
        func shot() -> [UInt8] { gpu.probe(framing,w:1280,h:720) }
        func at(_ b:[UInt8],_ x:Int,_ y:Int) -> [Int] { (0..<3).map { Int(b[4*(y*1280+x)+$0]) } }
        // Fields of one colour each, 32 points wide.
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil,1920,1080,kCVPixelFormatType_32BGRA,[kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
        guard let made else { return }
        CVPixelBufferLockBaseAddress(made,[])
        if let p = CVPixelBufferGetBaseAddress(made)?.assumingMemoryBound(to:UInt8.self) { let row = CVPixelBufferGetBytesPerRow(made)
            for y in 0..<1080 { for x in 0..<1920 { let i = y*row+x*4; p[i] = UInt8(x/32*4%256); p[i+1] = UInt8(y/32*7%256); p[i+2] = 90; p[i+3] = 255 } } }
        CVPixelBufferUnlockBaseAddress(made,[])
        gpu.accept(Frame(buffer:made,time:0,pattern:false)); draw(CACurrentMediaTime())
        let plain = shot()
        setLens(true); draw(CACurrentMediaTime())
        guard let v = gpu.lens else { expect(false,"the glass opens"); return }
        let k = 1920/(source?.frame.width ?? 1920), ky = 1080/(source?.frame.height ?? 1080), shotLens = shot()
        func field(_ q:CGPoint) -> [Int] { [Int(q.x*k)/32*4%256,Int(q.y*ky)/32*7%256,90] }
        var right = 0, all = 0
        for i in 1..<12 { for j in 1..<8 {
            let q = CGPoint(x:v.to.minX+v.to.width*CGFloat(i)/12+0.3,y:v.to.minY+v.to.height*CGFloat(j)/8+0.3)
            let from = CGPoint(x:v.from.minX+(q.x-v.to.minX)/2,y:v.from.minY+(q.y-v.to.minY)/2)
            // Not where two fields meet.
            if min((from.x*k).truncatingRemainder(dividingBy:32),(from.y*ky).truncatingRemainder(dividingBy:32)) < 3 || max((from.x*k).truncatingRemainder(dividingBy:32),(from.y*ky).truncatingRemainder(dividingBy:32)) > 29 { continue }
            all += 1
            if zip(at(shotLens,Int((q.x-crop.minX)*2),Int((q.y-crop.minY)*2)),field(from)).allSatisfy({ abs($0-$1) <= 2 }) { right += 1 }
        } }
        let middle: Bool = abs(v.to.midX-v.from.midX) < 0.01 && abs(v.to.midY-v.from.midY) < 0.01 && abs(v.to.width/v.from.width-2) < 1e-6
        expect(all > 20 && right == all && middle && at(shotLens,20,700) == at(plain,20,700),"everything in the glass is twice as large, around the same middle \(right) of \(all)")
        snapShot("lens",gpu.probe(framing,w:640,h:360))
        // Into the corner: what it magnifies goes there, the glass stays inside the frame.
        lens.drag(0,0,0,crop); lens.drag(1,2,2,crop); lens.drag(2,2,2,crop); lens.settle(); stepLens(CACurrentMediaTime(),mouse:far)
        let w = gpu.lens ?? v
        let inCorner: Bool = abs(w.from.maxX-crop.maxX) < 0.01 && abs(w.from.maxY-crop.maxY) < 0.01, kept: Bool = abs(w.to.maxX-crop.maxX) < 0.01 && w.to.minX > crop.minX && w.to.contains(w.from.insetBy(dx:0.01,dy:0.01))
        expect(inCorner && kept,"at the frame's corner it is off its middle but whole \(w)")
        lens.power(9); lens.settle(); let most = lens.power; lens.power(0.1); lens.settle(); stepLens(CACurrentMediaTime(),mouse:far)
        let least = gpu.lens.map { $0.to.width/$0.from.width } ?? 0
        expect(most == 2 && abs(least-1.2) < 1e-6,"from 1.2 to 2 times")
        // Writing in it lands on what is seen there, as fine as it looks.
        lens.power(2); lens.settle(); stepLens(CACurrentMediaTime(),mouse:far)
        let panelOn = lens.panel?.isVisible == true
        laser.set(.pen(.ballpoint)); stepLens(CACurrentMediaTime(),mouse:far); let away = !lens.on && gpu.lens == nil && laser.mode != nil
        setLens(true); lens.settle(); stepLens(CACurrentMediaTime(),mouse:far)
        expect(away && lens.on && laser.mode == nil,"it goes when a tool is taken, and a tool when it comes \(away) \(panelOn)")
        // An edge in it is steep: within about two of the source's pixels, whatever the size.
        let steep = CGSize(width:1920,height:1080), middleX = Int((crop.midX*k).rounded()), edged = pattern(steep).buffer
        CVPixelBufferLockBaseAddress(edged,[])
        if let p = CVPixelBufferGetBaseAddress(edged)?.assumingMemoryBound(to:UInt8.self) { let row = CVPixelBufferGetBytesPerRow(edged); for y in 0..<1080 { for x in 0..<1920 { let v: UInt8 = x < middleX ? 20 : 235; for n in 0..<3 { p[y*row+x*4+n] = v } } } }
        CVPixelBufferUnlockBaseAddress(edged,[])
        gpu.accept(Frame(buffer:edged,time:0,pattern:false)); setLens(false); setLens(true); lens.power(2); lens.settle(); stepLens(CACurrentMediaTime(),mouse:far)
        let line = gpu.probe(framing,w:640,h:360)[(4*151*640)..<(4*152*640)].enumerated().filter { $0.offset%4 == 1 }.map { Int($0.element) }[260..<380], soft = line.filter { $0 > 40 && $0 < 215 }.count
        expect(line.contains { $0 <= 40 } && line.contains { $0 >= 215 } && soft <= 3,"what it enlarges stays crisp: \(soft) of 120 pixels are neither dark nor light")
        gpu.accept(Frame(buffer:made,time:0,pattern:false))
        let panel = lens.panel?.isVisible == true && lens.close.panel != nil || lens.panel != nil
        setLens(false); stepLens(CACurrentMediaTime(),mouse:far)
        expect(panel && gpu.lens == nil && lens.panel?.isVisible != true && shot() == plain,"put away, everything is as before")
        // Forgotten, it goes by itself after half a minute; with the mouse moving on it it stays.
        setLens(true); let t0 = CACurrentMediaTime(), on = CGPoint(x:lens.frame?.midX ?? 0,y:lens.frame?.midY ?? 0)
        for k in 0..<50 { stepLens(t0+Double(k),mouse:CGPoint(x:on.x+CGFloat(k%2)*4,y:on.y)) }; let stays = lens.on
        for k in 50..<78 { stepLens(t0+Double(k),mouse:far) }; let still = lens.on; stepLens(t0+80,mouse:far)
        expect(stays && still && !lens.on && lens.panel?.frame == guide.screenCrop,"the glass goes when it has not been used for 30 seconds \(stays) \(still) \(lens.on)")
        gpu.accept(Frame(buffer:pattern(CGSize(width:1920,height:1080)).buffer,time:0,pattern:false))
    }

    /// While something moves a movie of 30 pictures a second gets 60, and nothing on the main thread waits for them.
    @MainActor func checkMotionInMovie(_ expect:(Bool,String)->Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let w = ClipWriter(), url = folder.appendingPathComponent("move.mp4")
        var f = Framing(CGSize(width:1920,height:1080))
        gpu.accept(Frame(buffer:pattern(CGSize(width:1920,height:1080)).buffer,time:0,pattern:false))
        try w.begin(url,.wide,fps:30,at:0,resolution:.uhd,fragments:false)
        var waited = [Double](), taken = 0
        func add(_ t:Double,_ often:Bool) async throws {
            f.setCrop(CGRect(x:t*300,y:0,width:960,height:540))
            for _ in 0..<200 {
                let a = CACurrentMediaTime(), ok = try w.append(gpu,f,t,often:often)
                waited.append(CACurrentMediaTime()-a)
                if ok { taken += 1; return }
                try await Task.sleep(nanoseconds:4_000_000)
            }
        }
        // Half a second still, half a second moving, a quarter still again.
        for i in 0..<15 { try await add(Double(i)/30,false) }
        for i in 30..<60 { try await add(Double(i)/60,true) }
        for i in 30..<38 { try await add(Double(i)/30,false) }
        let next = w.pictureTime(38.2/30), fine = w.pictureTime(75.1/60,often:true)
        let done:Result<URL,Error> = await withCheckedContinuation { c in w.finish { c.resume(returning:$0) } }
        let asset = AVURLAsset(url:try done.get()), track = try await asset.loadTracks(withMediaType:.video)[0], reader = try AVAssetReader(asset:asset)
        let out = AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        reader.add(out); reader.startReading()
        var times = [Double]()
        while let s = out.copyNextSampleBuffer() { if s.numSamples > 0 { times.append(s.presentationTimeStamp.seconds) } }
        times.sort()
        let length = try await asset.load(.duration).seconds
        let gaps: [Double] = zip(times,times.dropFirst()).map { $1-$0 }
        let many = gaps.filter { abs($0-1.0/60) < 0.002 }.count, few = gaps.filter { abs($0-1.0/30) < 0.002 }.count
        let counts: Bool = taken == 53 && times.count == 53 && many+few == 52, right: Bool = many >= 29 && few >= 21 && abs(length-38.0/30) < 0.02
        expect(counts && right,"60 pictures a second while something moves, 30 otherwise: \(times.count) pictures, \(many) and \(few), \(String(format:"%.3f",length)) s")
        expect(abs((next ?? 0)-38.0/30) < 1e-9 && abs((fine ?? 0)-75.0/60) < 1e-9,"each at an even time")
        let usual = waited.sorted()[waited.count/2]
        print(String(format:"INFO  the main thread spends %.2f ms on a UHD picture of the movie",usual*1000))
        setPattern()
    }
}
