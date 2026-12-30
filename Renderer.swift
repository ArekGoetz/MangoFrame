import AppKit
import MetalKit
import CoreVideo

struct Frame {
    let buffer: CVPixelBuffer
    let time: Double
    let pattern: Bool
}

class Surface: MTKView {
    override var mouseDownCanMoveWindow: Bool { true }
    init(_ gpu: MTLDevice) {
        super.init(frame:.init(x:0,y:0,width:320,height:180),device:gpu)
        if CommandLine.arguments.contains("--check-panel") { framebufferOnly = false }
        isPaused = true
        enableSetNeedsDisplay = false
        autoResizeDrawable = false
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColorMake(0,0,0,1)
        autoresizingMask = [.width,.height]
        (layer as? CAMetalLayer)?.maximumDrawableCount = 2
    }
    func matchBackingSize(_ preferred:CGSize? = nil) {
        let extent = preferred ?? convertToBacking(bounds).size
        let pixels = CGSize(width:extent.width.rounded(),height:extent.height.rounded())
        guard pixels.width >= 1, pixels.height >= 1 else { return }
        if drawableSize != pixels { drawableSize = pixels }
        if let metal = layer as? CAMetalLayer, metal.drawableSize != pixels { metal.drawableSize = pixels }
    }
    required init(coder: NSCoder) { fatalError() }
}

/// The pen pointer: the nib's point in source points (y down), the icon's side in points and the ink on the nib.
struct PenMark: Equatable {
    var at: CGPoint, size: CGFloat, color: String, tip: CGColor
    /// A stick of chalk instead of a pen: which one, how far it is turned up from lying flat, and how large its unit is.
    struct Stick: Equatable { var rose: Bool, turn: CGFloat, unit: CGFloat }
    var stick: Stick?
    static func == (a:Self,b:Self) -> Bool { a.at == b.at && a.size == b.size && a.color == b.color && a.stick == b.stick }
}
final class Renderer {
    let device = MTLCreateSystemDefaultDevice()!
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let overlay: MTLRenderPipelineState
    private let movingOverlay: MTLRenderPipelineState
    private let plain: MTLRenderPipelineState, pagePipeline: MTLRenderPipelineState, boardPipeline: MTLRenderPipelineState
    private let quadPipeline: MTLRenderPipelineState, keyedPipeline: MTLRenderPipelineState
    private var cache: CVMetalTextureCache!
    private var texture: CVMetalTexture?
    private var image: Frame?
    // Changes with every accepted frame, so the recorder can tell when nothing moved.
    private(set) var revision = 0
    private var camera: CVMetalTexture?
    /// Changes only with the camera's picture, place or look, so this screen's camera is not drawn again for each bit of ink.
    private(set) var cameraRevision = 0
    private func cameraChanged() { cameraRevision &+= 1; revision &+= 1 }
    var mirrorCamera = false { didSet { if mirrorCamera != oldValue { cameraChanged() } } }
    var cameraLayout = CameraLayout.full { didSet { if cameraLayout != oldValue { cameraChanged() } } }
    var cameraZoom: CGFloat = 1 { didSet { if cameraZoom != oldValue { cameraChanged() } } }
    var cameraOnLeft = false { didSet { if cameraOnLeft != oldValue { cameraChanged() } } }
    /// The key colour becomes this transparent, on this screen, in the output and in recordings alike.
    var cameraKeyStrength: Float = 0 { didSet { if cameraKeyStrength != oldValue { cameraChanged() } } }
    /// Which colour is see-through: green by default, blue, or black.
    var cameraKeyColor = CameraKeyColor.green { didSet { if cameraKeyColor != oldValue { cameraChanged() } } }
    /// Gliding from what showed before: its corners as shares of the frame, and how far along (0 to 1, already eased).
    /// `push` is how fast it was already moving, and `h` how much of that still shows: a new move goes on from the old one
    /// without a jerk.
    struct CameraMorph {
        var from: CameraQuad, t: CGFloat = 0, h: CGFloat = 0, push: CameraPush? = nil
    }
    /// The change per move time of the corners, the window and the whole picture behind it, as shares of the frame.
    struct CameraPush {
        var corners: [CGPoint], window: CGRect, picture: CGRect
        func scaled(_ k:CGFloat) -> CameraPush {
            func s(_ r:CGRect) -> CGRect { CGRect(x:r.origin.x*k,y:r.origin.y*k,width:r.size.width*k,height:r.size.height*k) }
            return CameraPush(corners:corners.map { CGPoint(x:$0.x*k,y:$0.y*k) },window:s(window),picture:s(picture))
        }
        /// From one moment to a little later one, both as shares of the frame.
        init(_ a:CameraQuad,_ b:CameraQuad,per k:CGFloat) {
            func d(_ p:CGRect,_ q:CGRect) -> CGRect { CGRect(x:(q.minX-p.minX)*k,y:(q.minY-p.minY)*k,width:(q.size.width-p.size.width)*k,height:(q.size.height-p.size.height)*k) }
            corners = zip(a.corners,b.corners).map { CGPoint(x:($1.x-$0.x)*k,y:($1.y-$0.y)*k) }
            window = d(a.bounds,b.bounds); picture = d(Renderer.whole(a.bounds,a.crop),Renderer.whole(b.bounds,b.crop))
        }
        init(corners:[CGPoint],window:CGRect,picture:CGRect) { self.corners = corners; self.window = window; self.picture = picture }
    }
    /// The whole camera picture behind the window that shows a part of it.
    static func whole(_ b:CGRect,_ c:CGRect) -> CGRect {
        CGRect(x:b.minX-c.minX*b.width/c.width,y:b.minY-c.minY*b.height/c.height,width:b.width/c.width,height:b.height/c.height)
    }
    var cameraMorph: CameraMorph? { didSet { cameraChanged() } }
    func cameraQuad(in r:CGRect,aspect:CGFloat) -> CameraQuad { quad(cameraLayout,zoom:cameraZoom,left:cameraOnLeft,cameraMorph,in:r,aspect:aspect) }
    // The chalkboard and the PDF lie under the camera picture and have the same places.
    /// The board's shape is the widest frame's, so in every other frame it is cut like a camera picture and nothing written
    /// on it is ever stretched. The PDF has no shape of its own: its pages are laid out anew in whatever place it has.
    static let boardAspect: CGFloat = 20.0/9
    /// One of the two in the renderer: where it is, on its way or not, and how much of it shows.
    struct PaneView {
        var layout = CameraLayout.full, left = false, morph: CameraMorph?
        /// It has all the room that a camera picture at an edge leaves, whatever its own place is.
        var beside: Beside?
        /// Coming and going (0 to 1), and how solid it is once it is there.
        var shade: CGFloat = 0, solid: CGFloat = 1
        var alpha: CGFloat { shade*solid }
    }
    private(set) var panes = [PaneView(),PaneView()], paneRevision = [0,0]
    func pane(_ k:PaneKind) -> PaneView { panes[k.rawValue] }
    func change(_ k:PaneKind,_ f:(inout PaneView)->Void) { f(&panes[k.rawValue]); paneRevision[k.rawValue] &+= 1; revision &+= 1 }
    func paneQuad(_ k:PaneKind,in r:CGRect) -> CameraQuad { let p = panes[k.rawValue]; return quad(p.layout,zoom:1,left:p.left,p.morph,in:r,aspect:Self.boardAspect,k,p.beside) }
    func paneNow(_ k:PaneKind,ratio:CGFloat) -> CameraQuad { Self.shares(ratio) { paneQuad(k,in:$0) } }
    /// Where a camera picture lies that has three edges in common with the frame.
    struct Beside: Equatable { var layout: CameraLayout, left: Bool, zoom: CGFloat, aspect: CGFloat }
    /// The rest of the frame beside such a picture, or above or below it; nil where next to nothing is left.
    func rest(_ b:Beside,in r:CGRect) -> CGRect? {
        let q = offEdges(b.layout.quad(in:r,aspect:b.aspect,zoom:b.zoom,left:b.left),in:r), c = q.bounds, g = q.edged > 0 ? Self.gap*Self.scale(r) : 0
        var out: CGRect
        switch b.layout {
        case .portrait, .slant, .fullEdge: out = b.left ? CGRect(x:c.maxX+g,y:r.minY,width:r.maxX-c.maxX-g,height:r.height) : CGRect(x:r.minX,y:r.minY,width:c.minX-g-r.minX,height:r.height)
        case .half, .whole: out = CGRect(x:r.minX,y:r.minY,width:r.width,height:c.minY-g-r.minY)
        case .halfTop, .wholeTop: out = CGRect(x:r.minX,y:c.maxY+g,width:r.width,height:r.maxY-c.maxY-g)
        default: return nil
        }
        return out.width > 0.12*r.width && out.height > 0.12*r.height ? out : nil
    }
    /// A place in the frame, before any motion.
    private func place(_ layout:CameraLayout,zoom:CGFloat,left:Bool,in r:CGRect,aspect:CGFloat,_ kind:PaneKind?,_ beside:Beside? = nil) -> CameraQuad {
        if kind == .pdf, let b = beside.flatMap({ rest($0,in:r) }) {
            return CameraQuad(corners:[CGPoint(x:b.minX,y:b.minY),CGPoint(x:b.maxX,y:b.minY),CGPoint(x:b.maxX,y:b.maxY),CGPoint(x:b.minX,y:b.maxY)],crop:CGRect(x:0,y:0,width:1,height:1))
        }
        guard let kind else { return offEdges(layout.quad(in:r,aspect:aspect,zoom:zoom,left:left),in:r) }
        // At an edge it is 16:9, like a camera picture there; over the full width it has its own shape, the board 20:9.
        let film: CGFloat = 16.0/9, across = [.whole,.wholeTop].contains(layout)
        var q = layout.quad(in:r,aspect:layout == .fullEdge || across && kind == .pdf ? film : kind == .pdf ? r.width/max(1,r.height) : aspect,left:left)
        if layout == .fullEdge, kind == .board { let k = film/aspect; q.crop = CGRect(x:0.5-k/2,y:0,width:k,height:1) }
        q = offEdges(q,in:r)
        if kind == .pdf { q.crop = CGRect(x:0,y:0,width:1,height:1) }
        return q
    }
    /// What the board is made of, as textures.
    private struct BoardParts { let enamel: MTLTexture, metal: MTLTexture, items: [MTLTexture] }
    private var boardParts: BoardParts?
    /// What is not on the ledge because it is in somebody's hand.
    var taken = Set<BoardPicture.Item>() { didSet { if taken != oldValue { change(.board) { _ in } } } }
    /// What is somewhere on the board instead of on its ledge: its middle, in shares of the board, and how far it is turned.
    struct Loose: Equatable { var at: CGPoint, turn: CGFloat, long: CGFloat = 1 }
    /// The board is black slate instead of green.
    var slate = false { didSet { if slate != oldValue { change(.board) { _ in } } } }
    var loose = [BoardPicture.Item:Loose]() { didSet { if loose != oldValue { change(.board) { _ in } } } }
    /// The boards one sees some of, those behind first, and where each is, in widths and heights of the board's place.
    struct BoardSeen: Equatable { var number: Int, at: CGPoint, scale: CGFloat = 1 }
    /// All boards are looked at: the ledge has gone down out of sight, from 0 to 1.
    var ledgeDown: CGFloat = 0 { didSet { if ledgeDown != oldValue { change(.board) { _ in } } } }
    var wall = [BoardSeen(number:0,at:.zero)] { didSet { if wall != oldValue { change(.board) { _ in } } } }
    /// The board's size in its own units (1920ths of the frame's longer side), and how large its frame, its ledge and what
    /// lies on it are: a little smaller on a narrow board.
    static func boardSize(_ b:CGRect,in slide:CGRect) -> (size:CGSize,trim:CGFloat) {
        let k = scale(slide), s = CGSize(width:b.width/k,height:b.height/k)
        return (s,min(1,max(0.45,s.width/900)))
    }
    /// The ledge lies in the middle, as long as a 9:20 frame of the board's height is wide: half of that, in board units. It
    /// always has room for what lies on it, and never reaches the sides.
    static func shelfHalf(_ s:CGSize,_ trim:CGFloat) -> CGFloat {
        let things = BoardPicture.Item.allCases.map { max(abs($0.box.minX),abs($0.box.maxX)) }.max() ?? 0
        return min(max(0.225*s.height,(things+CGFloat(BoardPicture.shelfEnd)+4)*trim),s.width/2-CGFloat(BoardPicture.frame)*trim-6*trim)
    }
    /// Where something on the ledge is, in shares of the board.
    static func itemBox(_ i:BoardPicture.Item,_ s:CGSize,_ trim:CGFloat) -> CGRect {
        let b = i.box, top = s.height-CGFloat(BoardPicture.ledge)*trim
        return CGRect(x:(s.width/2+b.minX*trim)/s.width,y:(top+b.minY*trim)/s.height,width:b.width*trim/s.width,height:b.height*trim/s.height)
    }
    /// The picture of the board takes a moment to work out: ahead of time in the background, or at once when it is needed.
    private let boardWork = DispatchQueue(label:"lecture.board",qos:.utility)
    private var boardMade: BoardParts?
    func readyBoard(now:Bool) {
        guard boardParts == nil else { return }
        let make = { [self] in
            guard boardMade == nil else { return }
            func texture(_ p:[UInt8],_ w:Int,_ h:Int) -> MTLTexture? { p.withUnsafeBytes { pageTexture($0.baseAddress!,width:w,height:h,row:w*4,.rgba8Unorm) } }
            let items = BoardPicture.Item.allCases.compactMap { i -> MTLTexture? in let p = BoardPicture.picture(i,scale:4); return texture(p.pixels,p.width,p.height) }
            guard items.count == BoardPicture.Item.allCases.count, let enamel = texture(BoardPicture.pixels(width:3840,height:1728),3840,1728),
                  let metal = texture(BoardPicture.metal(width:3840,height:80),3840,80) else { return }
            boardMade = BoardParts(enamel:enamel,metal:metal,items:items)
        }
        if now { boardWork.sync(execute:make); boardParts = boardMade } else { boardWork.async(execute:make) }
    }
    /// A page of the PDF in its pane: its box and the part of it that shows, both as shares, how much of it shows and how much
    /// its paper covers what is behind it.
    struct PageView {
        let texture: MTLTexture, number: Int, box: CGRect, part: CGRect, alpha: Float, back: Float, paper: SIMD3<Float>
        /// A fine line around it, as beside the large page.
        let line: Float
        /// The page itself in the pane, also when `box` is the whole pane.
        let rim: CGRect
    }
    /// The pages for a pane this many times as high as wide, from the back to the front, and the pane's own colour.
    var pages: ((CGFloat)->(paper:SIMD3<Float>,list:[PageView]))?
    /// The curtain: from this height, in source points, down to the frame's lower edge the audience sees only its colour,
    /// and the board and the camera picture in front of it.
    var curtain: CGFloat? { didSet { if curtain != oldValue { revision &+= 1 } } }
    var curtainColor = SIMD3<Float>(1,1,1) { didSet { if curtainColor != oldValue, curtain != nil { revision &+= 1 } } }
    /// The magnifying glass: what it shows, and where, in source points.
    struct LensView: Equatable { var from: CGRect, to: CGRect, alpha: CGFloat = 1 }
    var lens: LensView? { didSet { if lens != oldValue { revision &+= 1 } } }
    /// Drawing for the glass is cut to this box, in pixels.
    private var cut: CGRect?
    private func room(_ output:MTLTexture) -> CGRect {
        let all = CGRect(x:0,y:0,width:output.width,height:output.height)
        return cut.map { $0.integral.intersection(all) } ?? all
    }
    private func openScissor(_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder) {
        let r = room(output)
        guard r.width >= 1, r.height >= 1 else { return }
        encoder.setScissorRect(MTLScissorRect(x:Int(r.minX),y:Int(r.minY),width:Int(r.width),height:Int(r.height)))
    }
    private func fill(_ r:CGRect,_ c:SIMD4<Float>,_ encoder:MTLRenderCommandEncoder) {
        guard r.width > 0, r.height > 0 else { return }
        var uv = SIMD4<Float>(0,0,1,1), c = c
        encoder.setRenderPipelineState(plain)
        encoder.setViewport(MTLViewport(originX:r.minX,originY:r.minY,width:r.width,height:r.height,znear:0,zfar:1))
        encoder.setVertexBytes(&uv,length:16,index:0)
        encoder.setFragmentBytes(&c,length:16,index:0)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    }
    /// A picture that never changes, as a texture.
    private func still(_ image:CGImage) -> MTLTexture? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let bytes = ctx.data, let texture = device.makeTexture(descriptor:desc) else { return nil }
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:bytes,bytesPerRow:w*4)
        return texture
    }
    /// The curtain's edge in the slide's pixels, or nil while there is none to see.
    private func curtainEdge(_ f:Framing,in slide:CGRect) -> CGFloat? {
        guard let curtain, curtain < f.crop.maxY-0.5 else { return nil }
        return (slide.minY+max(0,curtain-f.crop.minY)*slide.width/f.crop.width).rounded()
    }
    private func encodeCurtain(_ f:Framing,in slide:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder,seen:Float) {
        let area = slide.integral.intersection(room(output))
        guard let y = curtainEdge(f,in:slide), area.width >= 1, area.height >= 1 else { return }
        encoder.setScissorRect(MTLScissorRect(x:Int(area.minX),y:Int(area.minY),width:Int(area.width),height:Int(area.height)))
        fill(CGRect(x:slide.minX,y:y,width:slide.width,height:slide.maxY-y),SIMD4<Float>(curtainColor*seen,seen),encoder)
    }
    private func quad(_ layout:CameraLayout,zoom:CGFloat,left:Bool,_ morph:CameraMorph?,in r:CGRect,aspect:CGFloat,_ kind:PaneKind? = nil,_ beside:Beside? = nil) -> CameraQuad {
        let to = place(layout,zoom:zoom,left:left,in:r,aspect:aspect,kind,beside)
        guard let m = morph, m.t < 1 else { return to }
        let from = m.from, t = m.t
        func mix(_ a:CGFloat,_ b:CGFloat) -> CGFloat { a+(b-a)*t }
        let h = m.push == nil ? 0 : m.h, none = CGRect.zero
        // Signed sizes: a width may be shrinking.
        func mix(_ a:CGRect,_ b:CGRect,_ v:CGRect) -> CGRect {
            CGRect(x:mix(a.minX,b.minX)+h*v.origin.x*r.width,y:mix(a.minY,b.minY)+h*v.origin.y*r.height,
                   width:mix(a.width,b.width)+h*v.size.width*r.width,height:mix(a.height,b.height)+h*v.size.height*r.height)
        }
        // Two things move evenly: the window, and the whole camera picture behind it, which keeps its shape. The window
        // cuts out what it covers, so nothing is ever stretched, only cut differently.
        let whole = Self.whole
        let a = from.bounds.applying(.init(scaleX:r.width,y:r.height)).offsetBy(dx:r.minX,dy:r.minY), b = to.bounds
        let window = mix(a,b,m.push?.window ?? none), picture = mix(whole(a,from.crop),whole(b,to.crop),m.push?.picture ?? none)
        let corners: [CGPoint] = from.corners.indices.map { i in
            let p = from.corners[i], q = to.corners[i], v = m.push?.corners[i] ?? .zero
            return CGPoint(x:mix(r.minX+p.x*r.width,q.x)+h*v.x*r.width,y:mix(r.minY+p.y*r.height,q.y)+h*v.y*r.height)
        }
        return CameraQuad(corners:corners,
                          crop:CGRect(x:(window.minX-picture.minX)/picture.width,y:(window.minY-picture.minY)/picture.height,
                                      width:window.width/picture.width,height:window.height/picture.height),edged:mix(from.edged,to.edged))
    }
    /// The camera picture stands a little off the frame's edges, in proportion to the frame, with round corners and a fine line around it. A picture
    /// that has three or four edges in common with the frame stays flush.
    var cameraGap = false { didSet { if cameraGap != oldValue { cameraChanged() } } }
    /// The frame's width in points: how large a point is in whatever is being drawn.
    var frameWidth: CGFloat = 0
    private func point(_ r:CGRect) -> CGFloat { frameWidth > 1 ? r.width/frameWidth : 1 }
    /// In pixels of an output whose longer side is 1920, and in proportion for any other size.
    static let gap: CGFloat = 12, rounding: CGFloat = 15
    static func scale(_ r:CGRect) -> CGFloat { max(r.width,r.height)/1920 }
    private func offEdges(_ q:CameraQuad,in r:CGRect) -> CameraQuad {
        guard cameraGap else { return q }
        let g = Self.gap*Self.scale(r), b = q.bounds, near = max(0.6,g/2)
        let left = abs(b.minX-r.minX) < near, right = abs(b.maxX-r.maxX) < near, top = abs(b.minY-r.minY) < near, bottom = abs(b.maxY-r.maxY) < near
        guard [left,right,top,bottom].filter({ $0 }).count < 3, b.width > 3*g, b.height > 3*g else { return q }
        var out = q
        out.edged = 1
        if left != right { let d = left ? g : -g; out.corners = out.corners.map { CGPoint(x:$0.x+d,y:$0.y) } }
        if top != bottom { let d = top ? g : -g; out.corners = out.corners.map { CGPoint(x:$0.x,y:$0.y+d) } }
        // Between two opposite edges it is cut, not moved.
        if left && right {
            out.corners = [out.corners[0],out.corners[3]].map { CGPoint(x:$0.x+g,y:$0.y) }+[out.corners[1],out.corners[2]].map { CGPoint(x:$0.x-g,y:$0.y) }
            out.corners = [out.corners[0],out.corners[2],out.corners[3],out.corners[1]]
            out.crop = out.crop.insetBy(dx:out.crop.width*g/b.width,dy:0)
        }
        if top && bottom {
            out.corners = [CGPoint(x:out.corners[0].x,y:out.corners[0].y+g),CGPoint(x:out.corners[1].x,y:out.corners[1].y+g),
                           CGPoint(x:out.corners[2].x,y:out.corners[2].y-g),CGPoint(x:out.corners[3].x,y:out.corners[3].y-g)]
            out.crop = out.crop.insetBy(dx:0,dy:out.crop.height*g/b.height)
        }
        return out
    }
    /// The camera picture as it shows now, as shares of a frame of this shape.
    func cameraNow(ratio:CGFloat,aspect:CGFloat) -> CameraQuad { Self.shares(ratio) { cameraQuad(in:$0,aspect:aspect) } }
    private static func shares(_ ratio:CGFloat,_ quad:(CGRect)->CameraQuad) -> CameraQuad {
        // Large, so that rounding to whole points does not show.
        let r = CGRect(x:0,y:0,width:8000*ratio,height:8000), q = quad(r)
        return CameraQuad(corners:q.corners.map { CGPoint(x:$0.x/r.width,y:$0.y/r.height) },crop:q.crop,edged:q.edged)
    }
    /// The newest camera picture, or nil for none. False if it cannot be drawn.
    func acceptCamera(_ picture:CVPixelBuffer?) -> Bool {
        if picture == nil && camera == nil { return true }
        camera = nil
        cameraChanged()
        guard let picture else { return true }
        return CVMetalTextureCacheCreateTextureFromImage(nil,cache,picture,nil,.bgra8Unorm,
            CVPixelBufferGetWidth(picture),CVPixelBufferGetHeight(picture),0,&camera) == kCVReturnSuccess && camera != nil
    }
    /// Laser strokes, repeated in every picture the audience sees and in the movie.
    var ink = [InkMark]() { didSet { if ink != oldValue { revision &+= 1; prune() } } }
    /// Writing that is out of sight just now, on the other boards. Its pictures are made ahead and kept, so that it is there at
    /// once when one steps back and sees them all.
    var spare = [InkMark]()
    /// The pen pointer, over everything the audience sees and in the movie; nil while it is not in use.
    var pen: PenMark? { didSet { if pen != oldValue { revision &+= 1 } } }
    /// The ordinary mouse pointer, in source points, or nil while there is none to show.
    var arrow: CGPoint? { didSet { if arrow != oldValue { revision &+= 1 } } }
    private func encodeArrow(_ f:Framing,in slide:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder) {
        let area = slide.integral.intersection(room(output)), cursor = NSCursor.arrow, size = cursor.image.size
        guard let arrow, area.width >= 1, area.height >= 1, size.width > 0, f.crop.insetBy(dx:-size.width,dy:-size.height).contains(arrow) else { return }
        let k = slide.width/f.crop.width, hot = cursor.hotSpot
        let at = CGPoint(x:(slide.minX+(arrow.x-f.crop.minX-hot.x)*k).rounded(),y:(slide.minY+(arrow.y-f.crop.minY-hot.y)*k).rounded())
        guard let s = sprite(SpriteKey(id:Self.arrowID,revision:0,scale:Int((k*4096).rounded()),x:0,y:0),width:size.width*k,height:size.height*k,{ ctx in
            ctx.translateBy(x:0,y:size.height*k); ctx.scaleBy(x:k,y:-k)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:false)
            cursor.image.draw(in:CGRect(origin:.zero,size:size))
            NSGraphicsContext.restoreGraphicsState()
        }) else { return }
        encoder.setRenderPipelineState(overlay)
        encoder.setScissorRect(MTLScissorRect(x:Int(area.minX),y:Int(area.minY),width:Int(area.width),height:Int(area.height)))
        put(s,at:at,alpha:1,encoder)
    }
    private func encodePen(_ f:Framing,in slide:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder) {
        let area = slide.integral.intersection(room(output))
        guard let pen, area.width >= 1, area.height >= 1, f.crop.contains(pen.at) else { return }
        let scale = slide.width/f.crop.width, side = max(8,(pen.size*scale).rounded()), k = side/18
        if let c = pen.stick {
            guard let picture = stick(c.rose) else { return }
            let u = c.unit*scale, W = CGFloat(output.width), H = CGFloat(output.height), a = cos(c.turn), b = sin(c.turn)
            let tip = CGPoint(x:slide.minX+(pen.at.x-f.crop.minX)*scale,y:slide.minY+(pen.at.y-f.crop.minY)*scale), box = CGRect(origin:CGPoint(x:-BoardPicture.tip.x,y:-BoardPicture.tip.y),size:BoardPicture.stick)
            var corners = [CGPoint(x:box.minX,y:box.minY),CGPoint(x:box.maxX,y:box.minY),CGPoint(x:box.minX,y:box.maxY),CGPoint(x:box.maxX,y:box.maxY)].map { p -> SIMD4<Float> in
                let x = tip.x+(p.x*a+p.y*b)*u, y = tip.y+(-p.x*b+p.y*a)*u
                return SIMD4<Float>(Float(x/W*2-1),Float(1-y/H*2),0,1)
            }
            var uv = SIMD4<Float>(0,0,1,1), all: Float = 1
            encoder.setRenderPipelineState(movingOverlay)
            encoder.setScissorRect(MTLScissorRect(x:Int(area.minX),y:Int(area.minY),width:Int(area.width),height:Int(area.height)))
            encoder.setViewport(MTLViewport(originX:0,originY:0,width:W,height:H,znear:0,zfar:1))
            encoder.setVertexBytes(&corners,length:64,index:0); encoder.setVertexBytes(&uv,length:16,index:1)
            encoder.setFragmentTexture(picture,index:0); encoder.setFragmentBytes(&all,length:4,index:0)
            encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
            return
        }
        // The nib's point is exactly on the ink; the picture's y points down.
        let at = CGPoint(x:slide.minX+(pen.at.x-f.crop.minX)*scale-App.penNib.x*k,y:slide.minY+(pen.at.y-f.crop.minY)*scale-(18-App.penNib.y)*k)
        guard let s = sprite(SpriteKey(id:Self.penID,revision:pen.color.hashValue,scale:Int(side),x:0,y:0),width:side,height:side,{ ctx in
            ctx.translateBy(x:0,y:side); ctx.scaleBy(x:k,y:-k)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:false)
            App.drawPen(tip:NSColor(cgColor:pen.tip) ?? App.laserTip,on:true)
            NSGraphicsContext.restoreGraphicsState()
        }) else { return }
        encoder.setRenderPipelineState(overlay)
        encoder.setScissorRect(MTLScissorRect(x:Int(area.minX),y:Int(area.minY),width:Int(area.width),height:Int(area.height)))
        put(s,at:at,alpha:1,encoder)
    }
    private var sticks = [Bool:MTLTexture]()
    private func stick(_ rose:Bool) -> MTLTexture? {
        if let t = sticks[rose] { return t }
        let p = BoardPicture.stick(rose,scale:5)
        sticks[rose] = p.pixels.withUnsafeBytes { pageTexture($0.baseAddress!,width:p.width,height:p.height,row:p.width*4,.rgba8Unorm) }
        return sticks[rose]
    }
    /// A finished picture, and of which box of the source, at which scale and moved by how much inside it, it is one.
    private struct Sprite { let texture: MTLTexture, size: CGSize; var box = CGRect.zero, scale: CGFloat = 1, shift = CGPoint.zero }
    /// While the frame changes size, finished strokes are stretched from the picture already made instead of being
    /// drawn again at every step.
    var stretchInk = false { didSet { if oldValue && !stretchInk { revision &+= 1 } } }
    /// Drawing chalk takes long. With this on, more of it than fits into one picture of the movie is drawn on other threads;
    /// until it is there the earlier picture of the same line is shown, moved and stretched to its place.
    var patient = false
    var arrived: (()->Void)?
    static let painters: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 3; q.qualityOfService = .userInitiated; return q }()
    private var waiting = Set<SpriteKey>(), spent = 0.0, spentSince = -1e9
    /// So long lines may take in one picture before the others have to wait.
    static let patience = 0.003
    private struct SpriteKey: Hashable { let id: Int, revision: Int, scale: Int, x: Int, y: Int }
    private var sprites = [Int:[SpriteKey:Sprite]]()
    /// How many finished pictures of writing there are, for the checks.
    var stock: (made:Int,waiting:Int) { (sprites.filter { $0.key >= 0 }.reduce(0) { $0+$1.value.count },waiting.count) }
    private static let logoID = -1, penID = -2, arrowID = -3
    private func prune() {
        let current = Dictionary((ink+spare).map { ($0.id,$0.revision) },uniquingKeysWith:{ a,_ in a })
        for (id,all) in sprites where id >= 0 {
            guard let now = current[id] else { sprites[id] = nil; continue }
            guard all.count > 1 || all.first?.key.revision != now else { continue }
            // What is out of date stays only while there is nothing newer.
            let best = all.keys.contains { $0.revision == now } ? now : all.keys.map(\.revision).max()
            if all.keys.contains(where:{ $0.revision != best }) { sprites[id] = all.filter { $0.key.revision == best } }
        }
    }
    private func store(_ s:Sprite,_ key:SpriteKey) {
        // A zoom needs a new picture at every step. Keep only a few of them.
        if (sprites[key.id]?.count ?? 0) >= (lens == nil ? 3 : 6) {
            sprites[key.id] = sprites[key.id]?.filter { $0.key.scale == key.scale && $0.key.revision == key.revision }
            if (sprites[key.id]?.count ?? 0) >= 6 { sprites[key.id] = nil }
        }
        sprites[key.id,default:[:]][key] = s
    }
    private static func picture(_ mark:InkMark,_ key:SpriteKey,_ scale:CGFloat,_ device:MTLDevice) -> Sprite? {
        let box = mark.box, shift = CGPoint(x:CGFloat(key.x)/4,y:CGFloat(key.y)/4)
        guard var s = paint(box.width*scale+1,box.height*scale+1,device,{ ctx in
            ctx.translateBy(x:shift.x,y:shift.y); ctx.scaleBy(x:scale,y:scale); ctx.translateBy(x:-box.minX,y:-box.minY)
            mark.render(ctx)
        }) else { return nil }
        s.box = box; s.scale = scale; s.shift = shift
        return s
    }
    /// The picture of a line at this scale, `exact` where it needs nothing but to be put there.
    private func picture(_ mark:InkMark,_ scale:CGFloat,_ x:Int,_ y:Int) -> (Sprite,exact:Bool)? {
        let key = SpriteKey(id:mark.id,revision:mark.revision,scale:Int((scale*4096).rounded()),x:x,y:y), all = sprites[mark.id] ?? [:]
        if let s = all[key] { return (s,true) }
        let same = all.filter { $0.key.revision == mark.revision }
        // Carried along, a quarter of a pixel does not matter.
        if mark.warp != nil, let s = same.first(where:{ $0.key.scale == key.scale }) { return (s.value,false) }
        let near = (same.isEmpty ? all : same).max { $0.key.scale < $1.key.scale }?.value
        if stretchInk, !same.isEmpty, let near { return (near,false) }
        let now = CACurrentMediaTime()
        if now-spentSince > 0.010 || now < spentSince { spentSince = now; spent = 0 }
        if patient, !mark.live, spent > Self.patience {
            // An earlier picture is good enough for a moment if it is the same line, only larger or smaller.
            let like = near.map { n in
                let k = mark.box.width/max(0.01,n.box.width), off = abs(n.box.height*k-mark.box.height)
                return off < 2 || off < 0.06*mark.box.height
            } ?? false
            if like || spent > 0.012 { ask(key,mark,scale); return like ? near.map { ($0,false) } : nil }
        }
        guard let s = Self.picture(mark,key,scale,device) else { return nil }
        spent += CACurrentMediaTime()-now
        store(s,key)
        return (s,true)
    }
    private func ask(_ key:SpriteKey,_ mark:InkMark,_ scale:CGFloat) {
        guard waiting.count < 600, waiting.insert(key).inserted else { return }
        let device = self.device
        Self.painters.addOperation { [weak self] in
            let s = Self.picture(mark,key,scale,device)
            onMain {
                guard let self else { return }
                self.waiting.remove(key)
                guard let s, self.ink.contains(where:{ $0.id == key.id && $0.revision == key.revision }) || self.spare.contains(where:{ $0.id == key.id && $0.revision == key.revision }) else { return }
                self.store(s,key); self.revision &+= 1; self.arrived?()
            }
        }
    }
    /// What is on the other boards, drawn ahead while there is time.
    private func prepareSpare(_ scale:CGFloat) {
        guard patient, !spare.isEmpty, waiting.count < 12, !stretchInk else { return }
        for m in spare where m.board && waiting.count < 24 && sprites[m.id]?.keys.contains(where:{ $0.revision == m.revision }) != true {
            ask(SpriteKey(id:m.id,revision:m.revision,scale:Int((scale*4096).rounded()),x:0,y:0),m,scale)
        }
    }
    /// The part of the source a finished picture lies on for this line as it is now, and how much of the source one of its pixels is.
    private static func lies(_ s:Sprite,_ box:CGRect) -> (CGRect,CGFloat) {
        let one = (s.box.width > 0 ? box.width/s.box.width : 1)/s.scale
        return (CGRect(x:box.minX-s.shift.x*one,y:box.minY-s.shift.y*one,width:s.size.width*one,height:s.size.height*one),one)
    }
    /// A small picture drawn once by Core Graphics, with y pointing down.
    private func sprite(_ key:SpriteKey,width:CGFloat,height:CGFloat,_ draw:(CGContext)->Void) -> Sprite? {
        if let old = sprites[key.id]?[key] { return old }
        guard let made = Self.paint(width,height,device,draw) else { return nil }
        store(made,key)
        return made
    }
    private static func paint(_ width:CGFloat,_ height:CGFloat,_ device:MTLDevice,_ draw:(CGContext)->Void) -> Sprite? {
        let w = Int(width.rounded(.up)), h = Int(height.rounded(.up))
        guard w > 0, h > 0, w <= 8192, h <= 8192,
              let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.translateBy(x:0,y:CGFloat(h)); ctx.scaleBy(x:1,y:-1)
        draw(ctx)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let bytes = ctx.data, let texture = device.makeTexture(descriptor:desc) else { return nil }
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:bytes,bytesPerRow:w*4)
        return Sprite(texture:texture,size:CGSize(width:w,height:h))
    }
    static let logoWidth: CGFloat = 0.06, logoMargin: CGFloat = 0.016
    static var logoAlpha: CGFloat = 0.6
    /// How much of the watermark shows now (0 to 1): set by the app as the recording goes.
    var watermark: CGFloat = 1
    static func logoBox(in slide:CGRect) -> CGRect {
        let long = max(slide.width,slide.height)
        let w = (long*logoWidth).rounded(), h = (w*3/4).rounded(), m = (long*logoMargin).rounded()
        return CGRect(x:(slide.maxX-m-w).rounded(),y:(slide.maxY-m-h).rounded(),width:w,height:h)
    }
    /// Ink over the slide: level 0 on windows, 1 on a PDF, 2 on the chalkboard, 3 over the camera; each is drawn before
    /// what lies over it, and comes and goes with what it is written on.
    private func encodeInk(_ f:Framing,in slide:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder,level:Int,around camera:CGRect? = nil,page:Int? = nil,share:CGFloat = 1) {
        guard ink.contains(where:{ $0.level == level && (page == nil || $0.page == page) }) else { return }
        let area = slide.integral.intersection(room(output))
        guard area.width >= 1, area.height >= 1 else { return }
        encoder.setRenderPipelineState(overlay)
        let scale = slide.width/f.crop.width, shade = level == 1 ? panes[PaneKind.pdf.rawValue].shade*share : level == 2 ? panes[PaneKind.board.rawValue].shade : 1
        // Beside a see-through camera, as on this screen: four bands around it, so nothing shows through it.
        let bands: [CGRect] = camera.map { c in
            let c = c.integral
            return [CGRect(x:area.minX,y:area.minY,width:area.width,height:c.minY-area.minY),CGRect(x:area.minX,y:c.maxY,width:area.width,height:area.maxY-c.maxY),
                    CGRect(x:area.minX,y:c.minY,width:c.minX-area.minX,height:c.height),CGRect(x:c.maxX,y:c.minY,width:area.maxX-c.maxX,height:c.height)]
                .filter { $0.size.width >= 1 && $0.size.height >= 1 }.map { $0.intersection(area) }.filter { $0.width >= 1 && $0.height >= 1 }
        } ?? []
        func draw(_ s:Sprite,at p:CGPoint,_ mark:InkMark,stretch:CGFloat = 1) {
            guard camera != nil else { put(s,at:p,alpha:mark.alpha*shade,stretch:stretch,encoder); return }
            for b in bands {
                encoder.setScissorRect(MTLScissorRect(x:Int(b.minX),y:Int(b.minY),width:Int(b.width),height:Int(b.height)))
                put(s,at:p,alpha:mark.alpha*shade,stretch:stretch,encoder)
            }
        }
        for mark in ink where mark.level == level && (page == nil || mark.page == page) {
            let box = mark.box
            if let h = mark.warp {
                putMoving(mark,h,scale:scale,slide:slide,crop:f.crop,area:area,output:output,shade:shade,encoder)
                continue
            }
            // Writing on the camera is cut to the camera's box.
            let clip = mark.clip.map { CGRect(x:slide.minX+($0.minX-f.crop.minX)*scale,y:slide.minY+($0.minY-f.crop.minY)*scale,width:$0.width*scale,height:$0.height*scale).integral.intersection(area) } ?? area
            guard clip.width >= 1, clip.height >= 1 else { continue }
            let at = CGPoint(x:slide.minX+(box.minX+mark.offset.x-f.crop.minX)*scale,y:slide.minY+(box.minY+mark.offset.y-f.crop.minY)*scale)
            guard CGRect(origin:at,size:CGSize(width:box.width*scale,height:box.height*scale)).intersects(clip) else { continue }
            // Draw at a whole pixel and move the ink inside the picture by quarters, so thin lines stay sharp.
            let whole = CGPoint(x:at.x.rounded(.down),y:at.y.rounded(.down))
            let qx = Int(((at.x-whole.x)*4).rounded()), qy = Int(((at.y-whole.y)*4).rounded())
            encoder.setScissorRect(MTLScissorRect(x:Int(clip.minX),y:Int(clip.minY),width:Int(clip.width),height:Int(clip.height)))
            guard let (s,exact) = picture(mark,scale,qx,qy) else { continue }
            if !exact {
                let (r,one) = Self.lies(s,box)
                draw(s,at:CGPoint(x:slide.minX+(r.minX+mark.offset.x-f.crop.minX)*scale,y:slide.minY+(r.minY+mark.offset.y-f.crop.minY)*scale),mark,stretch:one*scale)
                continue
            }
            draw(s,at:whole,mark)
        }
    }
    private func put(_ s:Sprite,at p:CGPoint,alpha:CGFloat,stretch:CGFloat = 1,_ encoder:MTLRenderCommandEncoder) {
        var uv = SIMD4<Float>(0,0,1,1), a = Float(alpha)
        encoder.setViewport(MTLViewport(originX:p.x,originY:p.y,width:s.size.width*stretch,height:s.size.height*stretch,znear:0,zfar:1))
        encoder.setVertexBytes(&uv,length:16,index:0)
        encoder.setFragmentTexture(s.texture,index:0)
        encoder.setFragmentBytes(&a,length:4,index:0)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    }
    /// The logo in the corner of a recording.
    private func encodeLogo(in slide:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder) {
        let area = slide.integral.intersection(room(output))
        guard watermark > 0.01, area.width >= 1, area.height >= 1 else { return }
        encoder.setRenderPipelineState(overlay)
        encoder.setScissorRect(MTLScissorRect(x:Int(area.minX),y:Int(area.minY),width:Int(area.width),height:Int(area.height)))
        let box = Self.logoBox(in:slide)
        if let s = sprite(SpriteKey(id:Self.logoID,revision:1,scale:Int(box.width),x:0,y:0),width:box.width,height:box.height,{
            Logo.drawLines(in:$0,rect:CGRect(origin:.zero,size:box.size))
        }) { put(s,at:box.origin,alpha:Self.logoAlpha*watermark,encoder) }
    }
    /// Writing on the camera while it moves: the finished picture of the stroke on a tilted quad, cut to the camera.
    private func putMoving(_ mark:InkMark,_ h:[CGFloat],scale:CGFloat,slide:CGRect,crop:CGRect,area:CGRect,output:MTLTexture,shade:CGFloat,_ encoder:MTLRenderCommandEncoder) {
        let W = CGFloat(output.width), H = CGFloat(output.height)
        let clip = mark.clip.map { CGRect(x:slide.minX+($0.minX-crop.minX)*scale,y:slide.minY+($0.minY-crop.minY)*scale,width:$0.width*scale,height:$0.height*scale).integral.intersection(area) } ?? area
        guard clip.width >= 1, clip.height >= 1, let (s,_) = picture(mark,scale,0,0) else { return }
        let r = Self.lies(s,mark.box).0
        var corners = [SIMD4<Float>]()
        for p in [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.minX,y:r.maxY),CGPoint(x:r.maxX,y:r.maxY)] {
            let q = VideoPlace.apply(h,p)
            guard q.w > 1e-6 else { return }
            let x = slide.minX+(q.x/q.w-crop.minX)*scale, y = slide.minY+(q.y/q.w-crop.minY)*scale
            corners.append(SIMD4<Float>(Float((x/W*2-1)*q.w),Float((1-y/H*2)*q.w),0,Float(q.w)))
        }
        var uv = SIMD4<Float>(0,0,1,1), a = Float(mark.alpha*shade)
        encoder.setRenderPipelineState(movingOverlay)
        encoder.setScissorRect(MTLScissorRect(x:Int(clip.minX),y:Int(clip.minY),width:Int(clip.width),height:Int(clip.height)))
        encoder.setViewport(MTLViewport(originX:0,originY:0,width:W,height:H,znear:0,zfar:1))
        encoder.setVertexBytes(&corners,length:64,index:0)
        encoder.setVertexBytes(&uv,length:16,index:1)
        encoder.setFragmentTexture(s.texture,index:0)
        encoder.setFragmentBytes(&a,length:4,index:0)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        encoder.setRenderPipelineState(overlay)
        encoder.setScissorRect(MTLScissorRect(x:Int(area.minX),y:Int(area.minY),width:Int(area.width),height:Int(area.height)))
    }
    var animated: Bool { image?.pattern == true }
    var completed: ((Double,Double)->Void)?
    var presented: ((Double,Double)->Void)?
    /// When a camera picture really appeared on this screen.
    var cameraPresented: ((Double)->Void)?
    private let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; float2 uv; float2 at; };
    vertex Out vertexMain(uint i [[vertex_id]], constant float4& crop [[buffer(0)]]) {
        float2 corner = float2(i & 1, i >> 1);
        return {float4(corner*float2(2,-2)+float2(-1,1),0,1),crop.xy + corner*crop.zw,corner};
    }
    // Four corners given in clip space with their own w, so a tilted panel maps in perspective.
    vertex Out quadMain(uint i [[vertex_id]], constant float4* corner [[buffer(0)]], constant float4& crop [[buffer(1)]]) {
        float2 c = float2(i & 1, i >> 1);
        return {corner[i],crop.xy + c*crop.zw,c};
    }
    // Separable Catmull-Rom. Combine the two positive middle weights for hardware bilinear taps.
    float3 cubic(float x,thread float3& weights) {
        float base = floor(x-0.5)+0.5, f = x-base, g = 1-f;
        float a = -0.5*f*g*g, d = -0.5*f*f*g;
        float c = f*(0.5+f*(2-1.5*f));
        weights = float3(a,1-a-d,d);
        return float3(base-1,base+c/weights.y,base+2);
    }
    // For a picture shown larger than it is: looks for edges in the pixels around and follows them, so that letters and lines
    // stay crisp instead of soft (after AMD's FidelityFX EASU), and makes the edges as steep as the pixels allow.
    float3 crisp(texture2d<float> source,float2 pos) {
        float2 p = pos-0.5, base = floor(p); p -= base;
        int2 b = int2(base), most = int2(source.get_width(),source.get_height())-1;
        float3 c[4][4]; float l[4][4];
        for (int j=0;j<4;j++) for (int i=0;i<4;i++) {
            c[j][i] = source.read(uint2(clamp(b+int2(i-1,j-1),int2(0),most))).rgb;
            l[j][i] = 0.5*c[j][i].b+0.5*c[j][i].r+c[j][i].g;
        }
        float2 dir = float2(0); float len = 0;
        for (int q=0;q<4;q++) {
            int i = 1+(q&1), j = 1+(q>>1);
            float w = (q&1 ? p.x : 1-p.x)*(q>>1 ? p.y : 1-p.y), m = l[j][i];
            float d = l[j][i+1]-l[j][i-1], e = max(abs(l[j][i+1]-m),abs(m-l[j][i-1]));
            float k = e > 1e-6 ? saturate(abs(d)/e) : 0; dir.x += d*w; len += k*k*w;
            d = l[j+1][i]-l[j-1][i]; e = max(abs(l[j+1][i]-m),abs(m-l[j-1][i]));
            k = e > 1e-6 ? saturate(abs(d)/e) : 0; dir.y += d*w; len += k*k*w;
        }
        float r = dot(dir,dir);
        dir = r < 1.0/32768 ? float2(1,0) : dir/sqrt(r);
        len *= 0.5; len *= len;
        float2 far = float2(1+(1/max(abs(dir.x),abs(dir.y))-1)*len,1-0.5*len);
        float lob = 0.5+(0.21-0.5)*len, clip = 1/lob, sum = 0;
        float3 a = float3(0);
        for (int j=0;j<4;j++) for (int i=0;i<4;i++) {
            if ((i == 0 || i == 3) && (j == 0 || j == 3)) continue;
            float2 o = float2(i-1,j-1)-p, v = float2(dot(o,dir),dot(o,float2(-dir.y,dir.x)))*far;
            float d2 = min(dot(v,v),clip), w1 = 0.4*d2-1, w2 = lob*d2-1;
            w1 *= w1; w2 *= w2;
            float w = (1.5625*w1-0.5625)*w2;
            a += c[j][i]*w; sum += w;
        }
        float3 lo = min(min(c[1][1],c[1][2]),min(c[2][1],c[2][2])), hi = max(max(c[1][1],c[1][2]),max(c[2][1],c[2][2]));
        float3 h = (hi-lo)/2, m = (hi+lo)/2, t = clamp((a/sum-m)/max(h,float3(1e-4)),-1.0,1.0);
        t += (0.5*t-0.5*t*t*t)*len;
        return clamp(m+h*t,lo,hi);
    }
    float4 shade(Out in,texture2d<float> source,constant float4& info,constant float4& origin) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        float phase = info.x;
        float2 dim = float2(source.get_width(),source.get_height());
        float2 pos = in.uv*dim;
        float3 rgb = 0;
        if (info.w > 0) {
            // Integer indices derived from fragment position avoid UV rounding at 1:1.
            rgb = source.read(uint2(in.position.xy-origin.xy+origin.zw)).rgb;
        } else if (info.y > 1.0001 || info.z > 1.0001) {
            // Box integration with exact pixel overlap, combining pairs via linear sampling.
            // Beyond 16x reduction use bounded stratified samples for small previews.
            float2 extent = info.yz;
            float2 lo = pos-extent/2, hi = pos+extent/2;
            if (max(extent.x,extent.y) > 15) {
                for (int y=0;y<8;y++) for (int x=0;x<8;x++)
                    rgb += source.sample(s,(lo+extent*(float2(x,y)+0.5)/8)/dim).rgb/64;
            } else {
                float2 begin = floor(lo);
                for (float y=begin.y;y<hi.y;y+=2) {
                    float ya = max(0.f,min(hi.y,y+1)-max(lo.y,y));
                    float yb = max(0.f,min(hi.y,y+2)-max(lo.y,y+1));
                    float v = y+0.5+yb/max(ya+yb,0.00001f);
                    for (float x=begin.x;x<hi.x;x+=2) {
                        float xa = max(0.f,min(hi.x,x+1)-max(lo.x,x));
                        float xb = max(0.f,min(hi.x,x+2)-max(lo.x,x+1));
                        float u = x+0.5+xb/max(xa+xb,0.00001f);
                        rgb += source.sample(s,float2(u,v)/dim).rgb*((xa+xb)*(ya+yb));
                    }
                }
                rgb /= extent.x*extent.y;
            }
        } else if (origin.z > 0.5 && max(info.y,info.z) < 0.86) {
            rgb = crisp(source,pos);
        } else {
            float3 wx,wy;
            float3 xs = cubic(pos.x,wx), ys = cubic(pos.y,wy);
            for (int y=0;y<3;y++) for (int x=0;x<3;x++)
                rgb += source.sample(s,float2(xs[x],ys[y])/dim).rgb*wx[x]*wy[y];
        }
        if (phase >= 0 && abs(in.uv.x-phase)<0.003 && abs(in.uv.y-0.52)<0.017)
            rgb = float3(1,0.36,0.12);
        // The key colour lets what is behind show through. Nearness is measured in all three dimensions of colour,
        // on a bell curve: colours near the key are a little less see-through the farther they are from it.
        if (phase < -1.5) {
            float3 lum = float3(0.2126,0.7152,0.0722);
            float py = dot(rgb,lum);
            float2 c = float2(rgb.b-py,rgb.r-py);
            float len = length(c);
            if (origin.y > 0.5 && origin.y < 2.5) {
                // Green or blue: hue, saturation, and lightness with much leeway, so shadows on the backdrop count too.
                bool green = origin.y < 1.5;
                float3 keyRGB = green ? float3(0.0,0.69,0.25) : float3(0.0,0.28,0.73);
                float ky = dot(keyRGB,lum);
                float2 k = normalize(float2(keyRGB.b-ky,keyRGB.r-ky));
                float angle = acos(clamp(dot(c,k)/max(len,1e-5),-1.0,1.0));
                float hue = angle/0.32, sat = max(0.0,0.16-len)/0.055, light = max(0.0,abs(py-ky)-0.30)/0.16;
                float peak = exp(-0.5*(hue*hue+sat*sat+light*light));
                // Edges keep a tint of the backdrop; a wider bell takes that tint out (spill suppression).
                float wide = angle/0.80;
                float spill = exp(-0.5*wide*wide)*smoothstep(0.02,0.10,len);
                if (green) rgb.g = mix(rgb.g,min(rgb.g,max(rgb.r,rgb.b)),spill);
                else rgb.b = mix(rgb.b,min(rgb.b,max(rgb.r,rgb.g)),spill);
                float a = 1-origin.x*peak;
                return float4(rgb*a,a);
            }
            // Every colour alike: the whole camera picture is half see-through.
            if (origin.y > 4.5) { float a = 1-origin.x*(2.0/3.0); return float4(rgb*a,a); }
            // Black, white or light gray: lightness and any tint both count.
            bool gray = origin.y > 3.5;
            float ky = gray ? 0.78 : origin.y > 2.5 ? 1.0 : 0.0;
            float light = max(0.0,abs(py-ky)-0.035)/(gray ? 0.085 : 0.075), tint = max(0.0,len-0.015)/0.055;
            float through = origin.x*exp(-0.5*(light*light+tint*tint)), a = 1-through;
            // Around hair a pixel mixes the person and the backdrop: take the backdrop's share out, not only make it fainter.
            return float4(clamp(rgb-through*ky,float3(0.0),float3(a)),a);
        }
        return float4(rgb,1);
    }
    // The picture, and where `edge` says so (width, height, corner radius and line, in pixels) with round corners and a
    // fine light line just inside its outline.
    fragment float4 fragmentMain(Out in [[stage_in]],texture2d<float> source [[texture(0)]],
                                 constant float4& info [[buffer(0)]], constant float4& origin [[buffer(1)]], constant float4& edge [[buffer(2)]]) {
        float4 c = shade(in,source,info,origin);
        // A whole picture may be coming, going, or half see-through.
        float whole = info.x < 0 && info.w <= 0 ? 1-origin.w : 1;
        c *= whole;
        if (edge.z <= 0) return c;
        float2 p = abs(in.at-0.5)*edge.xy-(edge.xy/2-edge.z);
        float d = length(max(p,float2(0.0)))+min(max(p.x,p.y),0.0)-edge.z;
        float cover = clamp(0.5-d,0.0,1.0), rim = clamp(d+edge.w+0.5,0.0,1.0);
        return mix(c,float4(float3(0.92),1)*whole,rim*0.5)*cover;
    }
    // The outline of a pane, given a point in it: how much of it is inside, and the fine line along it.
    float2 outline(float2 at,float4 edge) {
        if (at.x < 0 || at.y < 0 || at.x > 1 || at.y > 1) return float2(0);
        if (edge.z <= 0) return float2(1,0);
        float2 e = abs(at-0.5)*edge.xy-(edge.xy/2-edge.z);
        float d = length(max(e,float2(0.0)))+min(max(e.x,e.y),0.0)-edge.z;
        return float2(clamp(0.5-d,0.0,1.0),clamp(d+edge.w+0.5,0.0,1.0));
    }
    // A page of a PDF in its pane (box: where; part: what of it). Its paper is see-through, except for `paper.w` of it. `more`:
    // how much shows, its line, and 1 for the pane's own colour or 2 for the pane's rim instead of a page.
    struct Page { float4 edge; float4 box; float4 part; float4 paper; float4 more; float4 rim; };
    fragment float4 pageMain(Out in [[stage_in]],texture2d<float> page [[texture(0)]],constant Page& p [[buffer(0)]]) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(4));
        float2 o = outline(p.box.xy+in.at*p.box.zw,p.edge), px = max(fwidth(in.at),float2(1e-6));
        float2 q = p.part.xy+in.at*p.part.zw;
        float3 c = page.sample(s,q,gradient2d(dfdx(q)*0.75,dfdy(q)*0.75)).rgb, b = p.paper.rgb;
        if (p.more.z > 1.5) return float4(float3(0.92),1)*(o.y*0.5*o.x*p.more.x);
        if (p.more.z > 0.5) return float4(b,1)*(o.x*p.more.x);
        // As transparent as it can be so that over its own paper it looks as it always did.
        float3 k = select((c-b)/max(1-b,float3(0.02)),(b-c)/max(b,float3(0.02)),c < b);
        float a = clamp(max(k.x,max(k.y,k.z))*1.01-0.01,0.0,1.0);
        float3 rgb = clamp(c-(1-a)*b,float3(0.0),float3(a))+(1-a)*p.paper.w*b;
        a += (1-a)*p.paper.w;
        // A thin gray line just inside the page's own edge.
        float2 w = p.box.xy+in.at*p.box.zw, one = px*p.box.zw, r1 = (w-p.rim.xy)/one, r2 = (p.rim.xy+p.rim.zw-w)/one;
        float near = min(min(r1.x,r1.y),min(r2.x,r2.y));
        float l = p.more.y*0.62*clamp(near+0.5,0.0,1.0)*clamp(2.0-near,0.0,1.0);
        rgb = mix(rgb,float3(0.5),l); a = mix(a,1.0,l);
        return float4(rgb,a)*(o.x*p.more.x);
    }
    // The chalkboard in any size and shape: the enamel at one scale everywhere, and around it a frame and a ledge of aluminium.
    // size: width, height, how large frame and ledge are, and how much of it all shows. trim: thickness of frame and ledge.
    // more: 0 for all of it; while boards move, 1 for the wall behind them, 2 for a board alone and 3 for the ledge alone; and
    // where the board is now.
    struct Board { float4 edge; float4 size; float4 trim; float4 more; };
    fragment float4 boardMain(Out in [[stage_in]],texture2d<float> enamel [[texture(0)]],texture2d<float> metal [[texture(1)]],constant Board& b [[buffer(0)]]) {
        constexpr sampler s(coord::normalized, address::mirrored_repeat, filter::linear, mip_filter::linear, max_anisotropy(4));
        float2 S = b.size.xy, p = in.at*S, dx = dfdx(p), dy = dfdy(p);
        float d = b.size.z, F = b.trim.x*d, L = b.trim.y*d, aa = max(1e-4,max(length(dx),length(dy)));
        // The ledge grows out of the lower side of the frame in the middle of the board: its ends rise from it in a slanting curve.
        float ax = abs(p.x-S.x/2), rise = clamp((b.trim.z-ax)/b.trim.w,0.0,1.0);
        // A board that moves is without it.
        rise = b.more.x > 1.5 && b.more.x < 2.5 ? 0.0 : rise*rise*(3-2*rise);
        float H = F+(L-F)*rise, bottom = S.y-H;
        float2 one = float2(1.0/1920,1.0/864);
        int mode = int(b.more.x+0.5);
        float2 o = outline(b.more.yz+in.at,b.edge);
        if (mode == 1) {
            // The wall, and the tracks at its sides.
            float side = min(p.x,S.x-p.x), h1 = (in.at.x-0.5)*2;
            float3 w = float3(0.150,0.158,0.160)*(1.10-0.28*in.at.y-0.16*h1*h1)+0.012*(enamel.sample(s,p*one*1.7).g-0.2);
            float r1 = side/(1.7*F);
            float3 g1 = metal.sample(s,float2(p.y/1920,0.585+0.36*clamp(abs(r1-0.5)*2,0.0,1.0)),level(0)).rgb*0.80;
            w = mix(w*(1-0.5*exp(-max(0.0,side-1.7*F)/(5*d))),g1,clamp((1.7*F-side)/aa+0.5,0.0,1.0));
            return float4(w,1)*(o.x*b.size.w);
        }
        float3 c = enamel.sample(s,(p-S/2)*one+0.5,gradient2d(dx*one,dy*one)).rgb;
        // Slate: the same wiped surface without the green.
        if (b.more.w > 0.5) c = dot(c,float3(0.30,0.52,0.18))*float3(0.72,0.76,0.80);
        // Light from above, less towards the sides; dust that has come down, and the shade of the ledge and the frame.
        float h = (in.at.x-0.5)*2, up = max(0.0,(bottom-p.y)/L);
        c = (c*(1.06-0.16*in.at.y-0.10*h*h)+0.020*exp(-up*0.9))*(1-(0.24+0.18*rise)*exp(-up*(9-4*rise)));
        float tx = min(p.x,S.x-p.x);
        c *= 1-0.45*exp(-max(0.0,min(tx,p.y)-F)/(4*d));
        float ty = min(p.y,S.y-p.y);
        bool top = ty < tx;
        float t = (top ? ty : tx)/F, along = top ? p.x : p.y;
        float3 f = metal.sample(s,float2(along/1920,0.585+0.36*clamp(t,0.0,1.0)),level(0)).rgb;
        f *= 1.04+0.18*exp(-pow((t-0.25)/0.16,2))-0.35*smoothstep(0.86,1.0,t);
        if (ty < F) f *= 1-0.45*clamp(1-abs(ty-tx)/max(aa,0.4*d),0.0,1.0);
        c = mix(c,f,clamp((F-min(tx,ty))/aa+0.5,0.0,1.0));
        if (mode == 2) return float4(c,1)*(clamp((S.y-p.y)/aa+0.5,0.0,1.0)*clamp(tx/aa+0.5,0.0,1.0)*o.x*b.size.w);
        float g = p.y-bottom, v = g/H;
        float2 m = float2(1.0/1920,1/H);
        float3 e = metal.sample(s,float2(p.x/1920,clamp(v,0.008,0.992)),gradient2d(dx*m,dy*m)).rgb;
        // Where it leaves the frame it is still the frame; along the slanting ends the edge catches the light.
        float slope = clamp(rise*(1-rise)*4,0.0,1.0);
        e = mix(f,e,smoothstep(0.0,0.35,rise));
        e *= 1+0.16*slope*exp(-max(0.0,g)/(2.2*d))-0.10*slope;
        float led = clamp(g/max(1e-4,fwidth(g))+0.5,0.0,1.0)*step(1e-5,rise);
        c = mix(c,e,led);
        if (mode == 3) return (float4(e,1)*led*(1-o.y*0.5)+float4(float3(0.92),1)*o.y*0.5)*(o.x*b.size.w);
        return mix(float4(c,1),float4(float3(0.92),1),o.y*0.5)*(o.x*b.size.w);
    }
    fragment float4 plainMain(Out in [[stage_in]],constant float4& color [[buffer(0)]]) { return color; }
    fragment float4 overlayMain(Out in [[stage_in]],texture2d<float> picture [[texture(0)]],constant float& alpha [[buffer(0)]]) {
        constexpr sampler s(coord::normalized, address::clamp_to_zero, filter::linear, mip_filter::linear);
        return picture.sample(s,in.uv)*alpha;
    }
    """
    init() throws {
        queue = device.makeCommandQueue()!
        let lib = try device.makeLibrary(source:shader,options:nil)
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name:"vertexMain")
        p.fragmentFunction = lib.makeFunction(name:"fragmentMain")
        p.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor:p)
        p.vertexFunction = lib.makeFunction(name:"quadMain")
        quadPipeline = try device.makeRenderPipelineState(descriptor:p)
        p.vertexFunction = lib.makeFunction(name:"vertexMain")
        // Premultiplied pictures over the slide.
        p.colorAttachments[0].isBlendingEnabled = true
        p.colorAttachments[0].sourceRGBBlendFactor = .one
        p.colorAttachments[0].sourceAlphaBlendFactor = .one
        p.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        p.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        p.vertexFunction = lib.makeFunction(name:"quadMain")
        keyedPipeline = try device.makeRenderPipelineState(descriptor:p)
        p.fragmentFunction = lib.makeFunction(name:"pageMain")
        pagePipeline = try device.makeRenderPipelineState(descriptor:p)
        p.fragmentFunction = lib.makeFunction(name:"boardMain")
        boardPipeline = try device.makeRenderPipelineState(descriptor:p)
        p.vertexFunction = lib.makeFunction(name:"vertexMain")
        p.fragmentFunction = lib.makeFunction(name:"plainMain")
        plain = try device.makeRenderPipelineState(descriptor:p)
        p.fragmentFunction = lib.makeFunction(name:"overlayMain")
        overlay = try device.makeRenderPipelineState(descriptor:p)
        p.vertexFunction = lib.makeFunction(name:"quadMain")
        movingOverlay = try device.makeRenderPipelineState(descriptor:p)
        CVMetalTextureCacheCreate(nil,nil,device,nil,&cache)
    }
    func accept(_ next: Frame?) {
        image = next
        revision &+= 1
        texture = nil
        guard let b = next?.buffer else { return }
        CVMetalTextureCacheCreateTextureFromImage(nil,cache,b,nil,.bgra8Unorm,
            CVPixelBufferGetWidth(b),CVPixelBufferGetHeight(b),0,&texture)
    }
    private func encode(_ f: Framing, _ output: MTLTexture, _ cmd: MTLCommandBuffer, _ now: Double, audience: Bool = true, forceBlack:Bool = false, logo:Bool = false, base:MTLTexture? = nil, below:Bool = false) {
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = output
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].storeAction = .store
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1)
        let encoder = cmd.makeRenderCommandEncoder(descriptor:desc)!
        defer { encoder.endEncoding() }
        guard !forceBlack, !f.blank, let src = base ?? texture.flatMap(CVMetalTextureGetTexture) else { return }
        var dst = fit(CGSize(width:output.width,height:output.height), f.format.ratio)
        let pixels = CGSize(width:src.width,height:src.height)
        let r = pixelCrop(f.crop,source:f.size,pixels:pixels)
        let matches = abs(dst.width-r.width)<0.0001 && abs(dst.height-r.height)<0.0001
        let aligned = (matches || (audience && f.oneToOne)) &&
            [r.width,r.height,r.minX,r.minY].allSatisfy { abs($0-$0.rounded()) < 0.0001 }
        if audience && f.oneToOne || matches {
            dst = CGRect(x:floor((CGFloat(output.width)-r.width.rounded())/2),
                         y:floor((CGFloat(output.height)-r.height.rounded())/2),
                         width:r.width.rounded(),height:r.height.rounded())
        }
        keep(cmd)
        scene(f,src,r,in:dst,output,encoder,cmd,now,aligned:aligned,below:below)
        guard !below else { return }
        encodeLens(f,src,r,in:dst,output,encoder,cmd,now)
        // On the glass the pointers stand where the hand has them.
        if let arrow, lens?.to.contains(arrow) == true { encodeArrow(f,in:dst,output,encoder) }
        if !penBehindCurtain(f) { encodePen(f,in:dst,output,encoder) }
        if logo { encodeLogo(in:dst,output,encoder) }
    }
    private func keep(_ cmd:MTLCommandBuffer) { let held: [Any?] = [texture,image,camera]; cmd.addCompletedHandler { _ in withExtendedLifetime(held) {} } }
    /// Everything in the frame, from below: the screen and what is written on windows, the PDF and its writing, the curtain,
    /// the board and its writing, the camera picture and its writing. `below` stops under the curtain, without any writing.
    private func scene(_ f:Framing,_ src:MTLTexture,_ r:CGRect,in dst:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder,_ cmd:MTLCommandBuffer,_ now:Double,
                       aligned:Bool,below:Bool = false,curtainSeen:Float = 1) {
        openScissor(output,encoder)
        var uv = SIMD4<Float>(Float(r.minX/CGFloat(src.width)),Float(r.minY/CGFloat(src.height)),Float(r.width/CGFloat(src.width)),Float(r.height/CGFloat(src.height)))
        let phase: Float = image?.pattern == true && !below ? Float((now/5).truncatingRemainder(dividingBy:1)) : -1
        encoder.setViewport(MTLViewport(originX:dst.minX,originY:dst.minY,width:dst.width,height:dst.height,znear:0,zfar:1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uv,length:16,index:0)
        encoder.setFragmentTexture(src,index:0)
        var info = SIMD4<Float>(phase,Float(r.width/dst.width),Float(r.height/dst.height),aligned ? 1 : 0)
        // Only an exact copy uses these; otherwise they must not make the picture see-through.
        var origin = aligned ? SIMD4<Float>(Float(dst.minX),Float(dst.minY),Float(r.minX.rounded()),Float(r.minY.rounded())) : SIMD4<Float>(0,0,1,0)
        encoder.setFragmentBytes(&info,length:16,index:0)
        encoder.setFragmentBytes(&origin,length:16,index:1)
        var edge = SIMD4<Float>(0,0,0,0)
        encoder.setFragmentBytes(&edge,length:16,index:2)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        let face = below ? nil : camera.flatMap(CVMetalTextureGetTexture)
        let seeThrough = face.flatMap { cameraKeyStrength > 0 ? cameraQuad(in:dst,aspect:CGFloat($0.width)/CGFloat($0.height)).bounds : nil }
        if !below {
            if arrow.map({ lens?.to.contains($0) != true }) == true { encodeArrow(f,in:dst,output,encoder) }
            encodeInk(f,in:dst,output,encoder,level:0,around:seeThrough)
        }
        if panes[PaneKind.pdf.rawValue].alpha > 0 {
            openScissor(output,encoder)
            // Each page with the writing on it, so that a page in front of another also covers what is written there.
            encodePages(in:dst,size:CGSize(width:output.width,height:output.height),encoder) { page,shade in
                if !below { self.encodeInk(f,in:dst,output,encoder,level:1,around:seeThrough,page:page,share:shade); self.openScissor(output,encoder) }
            }
        }
        guard !below else { return }
        encodeCurtain(f,in:dst,output,encoder,seen:curtainSeen)
        if panes[PaneKind.board.rawValue].alpha > 0 {
            prepareSpare(dst.width/f.crop.width)
            openScissor(output,encoder)
            encodeBoard(in:dst,size:CGSize(width:output.width,height:output.height),encoder) { n in
                self.encodeInk(f,in:dst,output,encoder,level:2,around:seeThrough,page:n); self.openScissor(output,encoder)
            }
        }
        if let camera {
            openScissor(output,encoder)
            encodeCamera(camera,in:dst,size:CGSize(width:output.width,height:output.height),encoder,cmd)
        }
        encodeInk(f,in:dst,output,encoder,level:3)
    }
    /// The scene once more, larger, in the glass's box: drawn anew at that size, so writing and pages are sharp in it.
    private func encodeLens(_ f:Framing,_ src:MTLTexture,_ r:CGRect,in dst:CGRect,_ output:MTLTexture,_ encoder:MTLRenderCommandEncoder,_ cmd:MTLCommandBuffer,_ now:Double,curtainSeen:Float = 1) {
        guard let lens, lens.from.width > 1, lens.alpha > 0.01 else { return }
        let k = dst.width/f.crop.width
        let box = CGRect(x:dst.minX+(lens.to.minX-f.crop.minX)*k,y:dst.minY+(lens.to.minY-f.crop.minY)*k,width:lens.to.width*k,height:lens.to.height*k).integral
        // A broad soft shade around it, darkest at its rim, so that the glass stands clear of the slide; and a light line.
        openScissor(output,encoder)
        let one = max(1,point(dst)), rings = 18
        for n in 0..<rings {
            let u = 1-CGFloat(n)/CGFloat(rings), far = 46*u*u*one+one, dark = Float((0.008+0.032*(1-u))*lens.alpha)
            fill(box.insetBy(dx:-far,dy:-far).offsetBy(dx:0,dy:0.05*far),SIMD4<Float>(0,0,0,dark),encoder)
        }
        fill(box.insetBy(dx:-1.5*one,dy:-1.5*one),SIMD4<Float>(0.92,0.92,0.92,1)*Float(lens.alpha),encoder)
        cut = box; defer { cut = nil }
        scene(f,src,r,in:Self.enlarged(dst,f.crop,lens,to:box.origin),output,encoder,cmd,now,aligned:false,curtainSeen:curtainSeen)
    }
    /// Where the whole slide would lie for the glass to show its part of it at this corner.
    private static func enlarged(_ dst:CGRect,_ crop:CGRect,_ lens:LensView,to corner:CGPoint) -> CGRect {
        let k = dst.width/crop.width, m = lens.to.width/lens.from.width
        return CGRect(x:corner.x-(lens.from.minX-crop.minX)*k*m,y:corner.y-(lens.from.minY-crop.minY)*k*m,width:dst.width*m,height:dst.height*m)
    }
    /// The glass on this screen, with its shade. The view covers the whole frame and stays where it is; only what is drawn in it
    /// moves, so the glass and what one sees through it always move as one.
    @discardableResult func renderLens(_ view:Surface,_ f:Framing,_ now:Double) -> Bool {
        guard view.window?.isVisible == true, let lens, !f.blank, let src = texture.flatMap(CVMetalTextureGetTexture),
              let d = (view.layer as? CAMetalLayer)?.nextDrawable(), let cmd = queue.makeCommandBuffer() else { return false }
        encodeGlass(lens,f,src,d.texture,cmd,now)
        cmd.present(d); cmd.commit()
        return true
    }
    private func encodeGlass(_ lens:LensView,_ f:Framing,_ src:MTLTexture,_ output:MTLTexture,_ cmd:MTLCommandBuffer,_ now:Double) {
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = output
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].storeAction = .store
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        guard let encoder = cmd.makeRenderCommandEncoder(descriptor:desc) else { return }
        let r = pixelCrop(f.crop,source:f.size,pixels:CGSize(width:src.width,height:src.height))
        keep(cmd)
        encodeLens(f,src,r,in:CGRect(x:0,y:0,width:output.width,height:output.height),output,encoder,cmd,now,curtainSeen:Curtain.seen)
        encoder.endEncoding()
    }
    var hasPicture: Bool { texture != nil }
    /// What lies under the curtain, without any writing: `h` rows of pixels, blue, green, red. `base` stands in for the
    /// captured screen while nothing is captured.
    func under(_ f:Framing,_ h:Int,base:CGImage? = nil) -> (pixels:[UInt8],width:Int)? {
        let w = max(2,Int((CGFloat(h)*f.format.ratio).rounded())), picture = base.flatMap(still)
        guard h > 1, picture != nil || texture != nil else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.usage = .renderTarget; desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor:desc), let cmd = queue.makeCommandBuffer() else { return nil }
        encode(f,tex,cmd,0,audience:false,base:picture,below:true)
        cmd.commit(); cmd.waitUntilCompleted()
        var bytes = [UInt8](repeating:0,count:w*h*4)
        tex.getBytes(&bytes,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
        return (bytes,w)
    }
    /// A box in a pane (in shares of it) on a tilted quad.
    private func tilted(_ t:Tilt,_ r:CGRect,size:CGSize,_ encoder:MTLRenderCommandEncoder) { tilted(t,corners:Tilt.corners(r),size:size,encoder) }
    private func tilted(_ t:Tilt,corners c:[CGPoint],size:CGSize,_ encoder:MTLRenderCommandEncoder) {
        var corners = [c[0],c[1],c[3],c[2]].map { p -> SIMD4<Float> in
            let d = t.deep(p)
            return SIMD4<Float>(Float(d.x/size.width*2-d.w),Float(d.w-d.y/size.height*2),0,Float(d.w))
        }
        var uv = SIMD4<Float>(0,0,1,1)
        encoder.setViewport(MTLViewport(originX:0,originY:0,width:size.width,height:size.height,znear:0,zfar:1))
        encoder.setVertexBytes(&corners,length:64,index:0)
        encoder.setVertexBytes(&uv,length:16,index:1)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    }
    private func edge(_ q:CameraQuad,_ slide:CGRect) -> SIMD4<Float> {
        let b = q.bounds, round = min(Self.rounding*Self.scale(slide),min(b.width,b.height)*0.12)*q.edged
        return SIMD4<Float>(Float(b.width),Float(b.height),q.edged > 0.01 ? Float(round) : 0,Float(point(slide)*q.edged))
    }
    private func four(_ r:CGRect) -> SIMD4<Float> { SIMD4<Float>(Float(r.minX),Float(r.minY),Float(r.width),Float(r.height)) }
    /// The pages of the PDF on their pane, from the back to the front. `after` is called when one is drawn, with how much of
    /// it shows.
    private func encodePages(in slide:CGRect,size:CGSize,_ encoder:MTLRenderCommandEncoder,after:((Int,CGFloat)->Void)? = nil) {
        let q = paneQuad(.pdf,in:slide), b = q.bounds, all = Float(panes[PaneKind.pdf.rawValue].alpha)
        guard b.width >= 1, b.height >= 1, let (paper,list) = pages?(b.height/b.width), let any = list.first?.texture ?? whitePage else { return }
        let t = Tilt(q.corners), whole = CGRect(x:0,y:0,width:1,height:1), e = edge(q,slide)
        func draw(_ page:MTLTexture,_ box:CGRect,_ part:CGRect,_ color:SIMD4<Float>,_ more:SIMD4<Float>,_ rim:CGRect? = nil) {
            var data = [e,four(box),four(part),color,more,four(rim ?? box)]
            encoder.setRenderPipelineState(pagePipeline)
            encoder.setFragmentTexture(page,index:0)
            encoder.setFragmentBytes(&data,length:96,index:0)
            tilted(t,box,size:size,encoder)
        }
        draw(any,whole,whole,SIMD4<Float>(paper,1),SIMD4<Float>(all,0,1,0))
        for v in list {
            draw(v.texture,v.box,v.part,SIMD4<Float>(v.paper,v.back),SIMD4<Float>(all*v.alpha,v.line,0,0),v.rim)
            after?(v.number,CGFloat(v.alpha))
        }
        if e.z > 0 { draw(any,whole,whole,SIMD4<Float>(paper,1),SIMD4<Float>(all,0,2,0)) }
    }
    private lazy var whitePage: MTLTexture? = { let white: [UInt8] = [255,255,255,255]; return white.withUnsafeBytes { pageTexture($0.baseAddress!,width:1,height:1,row:4) } }()
    /// The chalkboard: its enamel, its frame and ledge, and what lies there. While boards pass each other: the wall behind them,
    /// each board with the writing on it, and the ledge, which stays where it is. `after` is called when a board is drawn.
    private func encodeBoard(in slide:CGRect,size:CGSize,_ encoder:MTLRenderCommandEncoder,after:((Int)->Void)? = nil) {
        let q = paneQuad(.board,in:slide), b = q.bounds, alpha = Float(panes[PaneKind.board.rawValue].alpha)
        guard b.width >= 1, b.height >= 1, let parts = boardParts else { return }
        let t = Tilt(q.corners), (s,trim) = Self.boardSize(b,in:slide), columns = ledgeDown > 0 ? [0] : Set(wall.map(\.at.x)).sorted(), down = ledgeDown*0.16
        func draw(_ mode:Float,_ at:CGPoint = .zero,_ scale:CGFloat = 1) {
            // A small one lies well inside: nothing of it is cut off by the place's own edge.
            let whole = scale > 0.9999
            var data = [whole ? edge(q,slide) : SIMD4<Float>(Float(b.width),Float(b.height),0,0),SIMD4<Float>(Float(s.width),Float(s.height),Float(trim),alpha),SIMD4<Float>(BoardPicture.frame,BoardPicture.ledge,Float(Self.shelfHalf(s,trim)),BoardPicture.shelfEnd*Float(trim)),
                        SIMD4<Float>(mode,whole ? Float(at.x) : 0,whole ? Float(at.y) : 0,slate ? 1 : 0)]
            encoder.setRenderPipelineState(boardPipeline)
            encoder.setFragmentTexture(parts.enamel,index:0); encoder.setFragmentTexture(parts.metal,index:1)
            encoder.setFragmentBytes(&data,length:64,index:0)
            tilted(t,CGRect(x:at.x,y:at.y,width:scale,height:scale),size:size,encoder)
        }
        if wall.count == 1, ledgeDown == 0, let only = wall.first, only.at == .zero { draw(0); after?(only.number) }
        else {
            for x in columns { draw(1,CGPoint(x:x,y:0)) }
            for w in wall { draw(2,w.at,w.scale); after?(w.number) }
            if down < 0.159 { for x in columns { draw(3,CGPoint(x:x,y:down)) } }
        }
        // Going to the other pair is a walk along the wall: the ledge and what lies there go by like all the rest, and only
        // what is in the board's place shows.
        let all = cut ?? CGRect(origin:.zero,size:size), mine = b.integral.intersection(all)
        guard mine.width >= 1, mine.height >= 1 else { return }
        encoder.setScissorRect(MTLScissorRect(x:Int(mine.minX),y:Int(mine.minY),width:Int(mine.width),height:Int(mine.height)))
        defer { let r = all.integral.intersection(CGRect(origin:.zero,size:size)); encoder.setScissorRect(MTLScissorRect(x:Int(r.minX),y:Int(r.minY),width:Int(r.width),height:Int(r.height))) }
        encoder.setRenderPipelineState(movingOverlay)
        // The things on the ledge stay solid enough to be found, also on a see-through board.
        var a = Float(panes[PaneKind.board.rawValue].shade)
        encoder.setFragmentBytes(&a,length:4,index:0)
        for (i,item) in BoardPicture.Item.allCases.enumerated() where !taken.contains(item) && loose[item] == nil {
            encoder.setFragmentTexture(parts.items[i],index:0)
            for x in columns { tilted(t,Self.itemBox(item,s,trim).offsetBy(dx:x,dy:down),size:size,encoder) }
        }
        for (i,item) in BoardPicture.Item.allCases.enumerated() {
            guard let l = loose[item] else { continue }
            let r = Self.itemBox(item,s,trim), w = r.width*s.width/2*l.long, h = r.height*s.height/2, c = cos(l.turn), d = sin(l.turn)
            encoder.setFragmentTexture(parts.items[i],index:0)
            func turned(_ x:CGFloat,_ y:CGFloat) -> CGPoint {
                let u: CGFloat = x*c+y*d, v: CGFloat = y*c-x*d
                return CGPoint(x:l.at.x+u/s.width,y:l.at.y+v/s.height)
            }
            tilted(t,corners:[turned(-w,-h),turned(w,-h),turned(w,h),turned(-w,h)],size:size,encoder)
        }
    }
    /// A picture's corners for the shader, in strip order: top left, top right, bottom left, bottom right. The shorter left
    /// side is farther away.
    private static func clip(_ q:CameraQuad,size:CGSize) -> [SIMD4<Float>] {
        let left = q.corners[3].y-q.corners[0].y, right = q.corners[2].y-q.corners[1].y
        return [q.corners[0],q.corners[1],q.corners[3],q.corners[2]].enumerated().map { (pair) -> SIMD4<Float> in
            let (i,p) = pair
            let w = i%2 == 0 ? max(1e-3,right)/max(1e-3,left) : 1
            return SIMD4<Float>(Float((p.x/size.width*2-1)*w),Float((1-p.y/size.height*2)*w),0,Float(w))
        }
    }
    /// Under the curtain the pen is as hidden as what it writes there, except on the camera picture.
    private func penBehindCurtain(_ f:Framing) -> Bool {
        guard let curtain, let pen, pen.at.y > curtain else { return false }
        if panes[PaneKind.board.rawValue].shade > 0.5, paneQuad(.board,in:f.crop).bounds.contains(pen.at) { return false }
        guard let camera, let t = CVMetalTextureGetTexture(camera) else { return true }
        return !cameraQuad(in:f.crop,aspect:CGFloat(t.width)/CGFloat(t.height)).bounds.contains(pen.at)
    }
    /// The camera picture over the slide, with the same layout and transparency as on the screen.
    private func encodeCamera(_ wrapper:CVMetalTexture,in slide:CGRect,size:CGSize,_ encoder:MTLRenderCommandEncoder,_ cmd:MTLCommandBuffer) {
        guard let src = CVMetalTextureGetTexture(wrapper) else { return }
        let q = cameraQuad(in:slide,aspect:CGFloat(src.width)/CGFloat(src.height))
        encodeQuad(src,q,size:size,encoder,key:cameraKeyStrength,keyColor:cameraKeyColor,point:point(slide),scale:Self.scale(slide))
        cmd.addCompletedHandler { _ in withExtendedLifetime(wrapper) {} }
    }
    private func encodeQuad(_ src:MTLTexture,_ q:CameraQuad,size:CGSize,_ encoder:MTLRenderCommandEncoder,key:Float = 0,keyColor:CameraKeyColor = .green,point:CGFloat = 1,scale:CGFloat = 1,mirror:Bool? = nil,alpha:Float = 1) {
        let b = q.bounds
        guard b.width >= 1, b.height >= 1, size.width >= 1, size.height >= 1 else { return }
        var corners = Self.clip(q,size:size)
        var uv = SIMD4<Float>(Float(q.crop.minX),Float(q.crop.minY),Float(q.crop.width),Float(q.crop.height))
        // Read the same columns from right to left.
        if mirror ?? mirrorCamera { uv.x += uv.z; uv.z = -uv.z }
        var info = SIMD4<Float>(key > 0 ? -2 : -1,Float(q.crop.width*CGFloat(src.width)/b.width),Float(q.crop.height*CGFloat(src.height)/b.height),0)
        var origin = SIMD4<Float>(key,Float(keyColor.rawValue),0,1-alpha)
        let round = min(Self.rounding*scale,min(b.width,b.height)*0.12)*q.edged
        var edge = SIMD4<Float>(Float(b.width),Float(b.height),q.edged > 0.01 ? Float(round) : 0,Float(point*q.edged))
        encoder.setFragmentBytes(&edge,length:16,index:2)
        encoder.setRenderPipelineState(key > 0 || edge.z > 0 || alpha < 1 ? keyedPipeline : quadPipeline)
        encoder.setViewport(MTLViewport(originX:0,originY:0,width:size.width,height:size.height,znear:0,zfar:1))
        encoder.setVertexBytes(&corners,length:64,index:0)
        encoder.setVertexBytes(&uv,length:16,index:1)
        encoder.setFragmentTexture(src,index:0)
        encoder.setFragmentBytes(&info,length:16,index:0)
        encoder.setFragmentBytes(&origin,length:16,index:1)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    }
    /// The camera on this screen. `area` is the frame in the view's points, y pointing down.
    @discardableResult func renderCamera(_ view:Surface,area:CGRect) -> Bool {
        guard view.window?.isVisible == true, let wrapper = camera, let src = CVMetalTextureGetTexture(wrapper),
              let d = (view.layer as? CAMetalLayer)?.nextDrawable(), let cmd = queue.makeCommandBuffer() else { return false }
        let k = CGFloat(d.texture.width)/max(1,view.bounds.width)
        let scaled = CGRect(x:area.minX*k,y:area.minY*k,width:area.width*k,height:area.height*k)
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = d.texture
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].storeAction = .store
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        guard let encoder = cmd.makeRenderCommandEncoder(descriptor:desc) else { return false }
        let q = cameraQuad(in:scaled,aspect:CGFloat(src.width)/CGFloat(src.height))
        encodeQuad(src,q,size:CGSize(width:d.texture.width,height:d.texture.height),encoder,key:cameraKeyStrength,keyColor:cameraKeyColor,point:point(scaled),scale:Self.scale(scaled))
        encoder.endEncoding()
        cmd.addCompletedHandler { _ in withExtendedLifetime(wrapper) {} }
        if let cameraPresented {
            d.addPresentedHandler { drawable in
                let when = drawable.presentedTime
                DispatchQueue.main.async { cameraPresented(when) }
            }
        }
        cmd.present(d); cmd.commit()
        return true
    }
    /// The board or the PDF on this screen, in the same way.
    @discardableResult func renderPane(_ k:PaneKind,_ view:Surface,area:CGRect) -> Bool {
        if k == .board { readyBoard(now:true) }
        guard view.window?.isVisible == true, let d = (view.layer as? CAMetalLayer)?.nextDrawable(), let cmd = queue.makeCommandBuffer() else { return false }
        let s = CGFloat(d.texture.width)/max(1,view.bounds.width)
        let scaled = CGRect(x:area.minX*s,y:area.minY*s,width:area.width*s,height:area.height*s), size = CGSize(width:d.texture.width,height:d.texture.height)
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = d.texture
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].storeAction = .store
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        guard let encoder = cmd.makeRenderCommandEncoder(descriptor:desc) else { return false }
        if k == .pdf { encodePages(in:scaled,size:size,encoder) } else { encodeBoard(in:scaled,size:size,encoder) }
        encoder.endEncoding()
        cmd.present(d); cmd.commit()
        return true
    }
    /// A page as a texture, with smaller copies of itself for smaller places.
    func pageTexture(_ bytes:UnsafeRawPointer,width w:Int,height h:Int,row:Int,_ format:MTLPixelFormat = .bgra8Unorm) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:w > 1 && h > 1)
        desc.usage = .shaderRead
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let t = device.makeTexture(descriptor:desc) else { return nil }
        t.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:bytes,bytesPerRow:row)
        if t.mipmapLevelCount > 1, let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() { blit.generateMipmaps(for:t); blit.endEncoding(); cmd.commit() }
        return t
    }
    func render(_ view: Surface, _ f: Framing, _ now: Double, audience: Bool, syntheticCopy: MTLTexture? = nil, forceBlack:Bool = false) -> Bool {
        guard view.window?.isVisible == true, let d = (view.layer as? CAMetalLayer)?.nextDrawable(), let cmd = queue.makeCommandBuffer() else { return false }
        encode(f,d.texture,cmd,now,audience:audience,forceBlack:forceBlack)
        if let copy = syntheticCopy, image?.pattern == true && !view.framebufferOnly {
            guard d.texture.width == copy.width, d.texture.height == copy.height,
                  let blit = cmd.makeBlitCommandEncoder() else { return false }
            blit.copy(from:d.texture,to:copy)
            blit.endEncoding()
        }
        if audience, let completed {
            cmd.addCompletedHandler { _ in
                let when = CACurrentMediaTime()
                DispatchQueue.main.async { completed(now,when) }
            }
        }
        if audience, let presented {
            d.addPresentedHandler { drawable in
                let when = drawable.presentedTime
                DispatchQueue.main.async { presented(now,when) }
            }
        }
        cmd.present(d)
        cmd.commit()
        if syntheticCopy != nil { cmd.waitUntilCompleted(); return cmd.status == .completed }
        return true
    }
    func exportFrame(_ f:Framing,_ b:CVPixelBuffer,_ now:Double) -> Bool { startExport(f,b,now)?() ?? false }
    /// Starts drawing a movie picture and returns at once. What comes back waits for it, on whatever thread it is called.
    func startExport(_ f:Framing,_ b:CVPixelBuffer,_ now:Double) -> (()->Bool)? {
        var wrap:CVMetalTexture?
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
        let attrs = [kCVMetalTextureUsage:NSNumber(value:MTLTextureUsage.renderTarget.rawValue)] as CFDictionary
        guard CVMetalTextureCacheCreateTextureFromImage(nil,cache,b,attrs,.bgra8Unorm,w,h,0,&wrap) == kCVReturnSuccess,
              let wrap,let texture = CVMetalTextureGetTexture(wrap),let command = queue.makeCommandBuffer() else { return nil }
        // A pixel-locked projector can be larger than the file. Always fit its
        // whole crop into the movie, never crop a second time or stretch it.
        encode(f,texture,command,now,audience:false,logo:true)
        command.commit()
        return {
            command.waitUntilCompleted()
            withExtendedLifetime(wrap) {}
            return command.status == .completed
        }
    }
    func probe(_ f: Framing, w: Int, h: Int, logo:Bool = false) -> [UInt8] {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        let tex = device.makeTexture(descriptor:desc)!
        let cmd = queue.makeCommandBuffer()!
        encode(f,tex,cmd,0,logo:logo)
        cmd.commit()
        cmd.waitUntilCompleted()
        var bytes = [UInt8](repeating:0,count:w*h*4)
        tex.getBytes(&bytes,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
        return bytes
    }
}

// A local BGRA source goes through the same texture cache, viewport and shader as ScreenCaptureKit.
func pattern(_ size: CGSize) -> Frame {
    let w = Int(size.width), h = Int(size.height)
    let props = [kCVPixelBufferMetalCompatibilityKey:true,kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary
    var b: CVPixelBuffer?
    CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,props,&b)
    let buffer = b!
    CVPixelBufferLockBaseAddress(buffer,[])
    defer { CVPixelBufferUnlockBaseAddress(buffer,[]) }
    let ctx = CGContext(data:CVPixelBufferGetBaseAddress(buffer),width:w,height:h,bitsPerComponent:8,
                        bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),space:CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
    let scale = size.width/1920, height = size.height/scale
    ctx.scaleBy(x:scale,y:scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:false)
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ink = NSColor(calibratedRed:0.085,green:0.17,blue:0.25,alpha:1)
    let teal = NSColor(calibratedRed:0.02,green:0.46,blue:0.46,alpha:1)
    NSColor(calibratedRed:0.97,green:0.98,blue:0.97,alpha:1).setFill()
    CGRect(x:0,y:0,width:1920,height:height).fill()
    for x in stride(from:0,to:1920,by:40) {
        ink.withAlphaComponent(0.09).setFill()
        CGRect(x:x,y:0,width:1,height:Int(height)).fill()
    }
    for y in stride(from:0,to:Int(height),by:40) {
        CGRect(x:0,y:y,width:1920,height:1).fill()
    }
    func label(_ s: String, _ x: CGFloat, _ y: CGFloat, _ pt: CGFloat, _ c: NSColor) {
        (s as NSString).draw(at:.init(x:x,y:y),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:pt,weight:.medium),.foregroundColor:c])
    }
    for i in 0...2 {
        let x = CGFloat(i)*640+70
        label("0\(i+1)   /   LECTURE TEST",x,height*0.76,22,teal)
        label(["f(x) = sin(x)","eⁱπ + 1 = 0","a² + b² = c²"][i],x,height*0.55,54,ink)
        label(["f′(x) = cos(x)","for n in 0..<10 {","c = √(a² + b²)"][i],x,height*0.36,30,ink)
        label(["∫₀¹ x² dx = 1/3","    print(n * n)","θ = arctan(b/a)"][i],x,height*0.30,30,ink)
        if i == 1 { label("}",x,height*0.24,30,ink) }
    }
    teal.setFill()
    NSBezierPath(ovalIn:CGRect(x:900,y:height*0.5-60,width:120,height:120)).fill()
    return Frame(buffer:buffer,time:CACurrentMediaTime(),pattern:true)
}

/// The camera colour that turns see-through.
enum CameraKeyColor: Int, CaseIterable {
    case black = 0, green = 1, blue = 2, white = 3, gray = 4, all = 5
    var title: String { ["Black","Green","Blue","White","Light gray","All colors"][rawValue] }
    /// The choices in the order shown; green, the usual backdrop, first.
    static let shown: [CameraKeyColor] = [.green,.blue,.gray,.white,.black,.all]
    var swatch: CGColor {
        switch self {
        case .black: CGColor(srgbRed:0,green:0,blue:0,alpha:1)
        case .green: CGColor(srgbRed:0,green:0.69,blue:0.25,alpha:1)
        case .blue: CGColor(srgbRed:0,green:0.28,blue:0.73,alpha:1)
        case .white: CGColor(srgbRed:1,green:1,blue:1,alpha:1)
        case .gray: CGColor(srgbRed:0.78,green:0.78,blue:0.78,alpha:1)
        case .all: CGColor(gray:0.25,alpha:1)
        }
    }
}

/// Back on the main thread, also while a menu is open or a button is held.
func onMain(_ work:@escaping ()->Void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue,work)
    CFRunLoopWakeUp(CFRunLoopGetMain())
}
