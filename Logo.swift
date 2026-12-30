import AppKit

/// The MangoFrame logo: a mango with a square root sign, in a 1600 × 1200 (4:3) box with y pointing down.
/// logo/MangoFrame-logo.svg holds the same curves and colours. The app icon is built from this file too.
enum Logo {
    static let size = CGSize(width:1600,height:1200)
    static let body = path("M186,405 C212,256 268,149 400,102 C520,61 640,50 730,50 C930,50 1150,144 1330,263 C1470,357 1550,435 1550,552 C1550,676 1450,813 1290,930 C1110,1062 900,1150 675,1150 C430,1150 250,1054 150,889 C96,799 72,735 74,672 C77,586 100,538 135,493 C168,476 190,449 186,405 Z")
    static let stem = path("M46,361 C92,388 138,399 186,405 C190,449 168,476 135,493 C113,449 84,416 44,391 Z")
    static let root = path("M204,703 L390,691 C455,786 530,875 614,922 C695,751 742,531 771,291 L1074,293 L1233,327 L1074,337 L868,339 C858,572 808,820 712,982 C688,1022 658,1037 622,1024 C540,990 455,841 360,717 Z")

    /// Reads the absolute M, L, C and Z commands of an SVG path.
    static func path(_ text:String) -> CGPath {
        let p = CGMutablePath()
        var command: Character = " ", points = [CGPoint]()
        for part in text.split(separator:" ") {
            var rest = part
            if let c = rest.first, c.isLetter { command = c; rest = rest.dropFirst(); points = [] }
            if command == "Z" { p.closeSubpath(); continue }
            let v = rest.split(separator:",").compactMap { Double(String($0)) }
            guard v.count == 2 else { continue }
            points.append(CGPoint(x:v[0],y:v[1]))
            if command == "M" { p.move(to:points[0]); points = [] }
            else if command == "L" { p.addLine(to:points[0]); points = [] }
            else if command == "C", points.count == 3 { p.addCurve(to:points[2],control1:points[0],control2:points[1]); points = [] }
        }
        return p
    }
    private static func color(_ hex:Int,_ alpha:CGFloat = 1) -> CGColor {
        CGColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
    }
    private static func gradient(_ stops:[(CGFloat,CGColor)]) -> CGGradient {
        CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB)!,colors:stops.map { $0.1 } as CFArray,locations:stops.map { $0.0 })!
    }
    /// Draws the logo in colour. The context's y axis must point down.
    /// The line drawing of the opening animation as a watermark: pale amber lines with a nearly white heart and a soft dark edge.
    static func drawLines(in ctx:CGContext,rect:CGRect) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x:rect.minX,y:rect.minY)
        ctx.scaleBy(x:rect.width/size.width,y:rect.height/size.height)
        ctx.setLineJoin(.round); ctx.setLineCap(.round)
        for (color,width) in [(CGColor(srgbRed:0.20,green:0.16,blue:0.12,alpha:0.7),CGFloat(40)),(CGColor(srgbRed:1,green:0.76,blue:0.50,alpha:1),CGFloat(23)),
                              (CGColor(srgbRed:0.96,green:0.95,blue:0.93,alpha:1),CGFloat(12))] {
            for p in [body,stem,root] { ctx.addPath(p) }
            ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.strokePath()
        }
    }
    static func draw(in ctx:CGContext,rect:CGRect) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x:rect.minX,y:rect.minY)
        ctx.scaleBy(x:rect.width/size.width,y:rect.height/size.height)
        ctx.saveGState()
        ctx.addPath(body); ctx.clip()
        let flesh = gradient([(0,color(0xB3262B)),(0.16,color(0xD23C31)),(0.36,color(0xEE9A45)),(0.52,color(0xF3BE4C)),
                              (0.68,color(0xC3B851)),(0.86,color(0x8E9E48)),(1,color(0x56682F))])
        ctx.drawLinearGradient(flesh,start:CGPoint(x:60,y:751),end:CGPoint(x:1550,y:531),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        func oval(_ x:CGFloat,_ y:CGFloat,_ a:CGFloat,_ b:CGFloat,_ g:CGGradient) {
            ctx.saveGState()
            ctx.translateBy(x:x,y:y); ctx.scaleBy(x:a,y:b)
            ctx.drawRadialGradient(g,startCenter:.zero,startRadius:0,endCenter:.zero,endRadius:1,options:[.drawsAfterEndLocation])
            ctx.restoreGState()
        }
        oval(660,324,520,340,gradient([(0,color(0xF6BE52,0.95)),(1,color(0xF6BE52,0))]))
        oval(350,930,330,290,gradient([(0,color(0xD2606A,0.85)),(1,color(0xD2606A,0))]))
        oval(800,600,900,660,gradient([(0,color(0x4A1210,0)),(0.66,color(0x4A1210,0)),(0.86,color(0x4A1210,0.35)),(1,color(0x2E0D0A,0.8))]))
        ctx.restoreGState()
        ctx.addPath(stem); ctx.setFillColor(color(0x33251A)); ctx.fillPath()
        ctx.addPath(root); ctx.setFillColor(color(0x5E0F0B)); ctx.fillPath()
    }
}
