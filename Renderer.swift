import AppKit
import MetalKit
import CoreVideo

struct Frame {
    let buffer: CVPixelBuffer
    let time: Double
    let pattern: Bool
}

final class Surface: MTKView {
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

final class Renderer {
    let device = MTLCreateSystemDefaultDevice()!
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var cache: CVMetalTextureCache!
    private var texture: CVMetalTexture?
    private var image: Frame?
    // Changes with every accepted frame, so the recorder can tell when nothing moved.
    private(set) var revision = 0
    var animated: Bool { image?.pattern == true }
    var completed: ((Double,Double)->Void)?
    var presented: ((Double,Double)->Void)?
    private let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out vertexMain(uint i [[vertex_id]], constant float4& crop [[buffer(0)]]) {
        float2 corner = float2(i & 1, i >> 1);
        return {float4(corner*float2(2,-2)+float2(-1,1),0,1),crop.xy + corner*crop.zw};
    }
    // Separable Catmull-Rom. Combine the two positive middle weights for hardware bilinear taps.
    float3 cubic(float x,thread float3& weights) {
        float base = floor(x-0.5)+0.5, f = x-base, g = 1-f;
        float a = -0.5*f*g*g, d = -0.5*f*f*g;
        float c = f*(0.5+f*(2-1.5*f));
        weights = float3(a,1-a-d,d);
        return float3(base-1,base+c/weights.y,base+2);
    }
    fragment float4 fragmentMain(Out in [[stage_in]],texture2d<float> source [[texture(0)]],
                                 constant float4& info [[buffer(0)]], constant float4& origin [[buffer(1)]]) {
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
        } else {
            float3 wx,wy;
            float3 xs = cubic(pos.x,wx), ys = cubic(pos.y,wy);
            for (int y=0;y<3;y++) for (int x=0;x<3;x++)
                rgb += source.sample(s,float2(xs[x],ys[y])/dim).rgb*wx[x]*wy[y];
        }
        if (phase >= 0 && abs(in.uv.x-phase)<0.003 && abs(in.uv.y-0.52)<0.017)
            rgb = float3(1,0.36,0.12);
        return float4(rgb,1);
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
    private func encode(_ f: Framing, _ output: MTLTexture, _ cmd: MTLCommandBuffer, _ now: Double, audience: Bool = true, forceBlack:Bool = false) {
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = output
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].storeAction = .store
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1)
        let encoder = cmd.makeRenderCommandEncoder(descriptor:desc)!
        defer { encoder.endEncoding() }
        guard !forceBlack, !f.blank, let image, let wrapper = texture, let src = CVMetalTextureGetTexture(wrapper) else { return }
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
        var uv = SIMD4<Float>(Float(r.minX/pixels.width),Float(r.minY/pixels.height),
                              Float(r.width/pixels.width),Float(r.height/pixels.height))
        let phase: Float = image.pattern ? Float((now/5).truncatingRemainder(dividingBy:1)) : -1
        encoder.setViewport(MTLViewport(originX:dst.minX,originY:dst.minY,width:dst.width,height:dst.height,znear:0,zfar:1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uv,length:16,index:0)
        encoder.setFragmentTexture(src,index:0)
        var info = SIMD4<Float>(phase,Float(r.width/dst.width),Float(r.height/dst.height),aligned ? 1 : 0)
        var origin = SIMD4<Float>(Float(dst.minX),Float(dst.minY),Float(r.minX.rounded()),Float(r.minY.rounded()))
        encoder.setFragmentBytes(&info,length:16,index:0)
        encoder.setFragmentBytes(&origin,length:16,index:1)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        cmd.addCompletedHandler { _ in withExtendedLifetime((wrapper,image)) {} }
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
    func exportFrame(_ f:Framing,_ b:CVPixelBuffer,_ now:Double) -> Bool {
        var wrap:CVMetalTexture?
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
        let attrs = [kCVMetalTextureUsage:NSNumber(value:MTLTextureUsage.renderTarget.rawValue)] as CFDictionary
        guard CVMetalTextureCacheCreateTextureFromImage(nil,cache,b,attrs,.bgra8Unorm,w,h,0,&wrap) == kCVReturnSuccess,
              let wrap,let texture = CVMetalTextureGetTexture(wrap),let command = queue.makeCommandBuffer() else { return false }
        // A pixel-locked projector can be larger than the file. Always fit its
        // whole crop into the movie, never crop a second time or stretch it.
        encode(f,texture,command,now,audience:false)
        command.commit()
        command.waitUntilCompleted()
        withExtendedLifetime(wrap) {}
        return command.status == .completed
    }
    func probe(_ f: Framing, w: Int, h: Int) -> [UInt8] {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        let tex = device.makeTexture(descriptor:desc)!
        let cmd = queue.makeCommandBuffer()!
        encode(f,tex,cmd,0)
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
