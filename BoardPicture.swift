import Foundation

/// What the chalkboard is made of: dark green enamel wiped many times, brushed aluminium for its frame and ledge, two sticks
/// of chalk and an eraser. Worked out point by point, once; nothing in it comes from a file. The renderer puts them together
/// for every size and shape of the board, so that none of them is ever stretched.
enum BoardPicture {
    /// Lengths on the board, in 1920ths of the frame's longer side.
    static let ledge: Float = 40, frame: Float = 10, shelfEnd: Float = 46
    /// Smooth noise from 0 to 1 whose spots are about this large.
    private struct Noise {
        let sx: Float, sy: Float, columns: Int, rows: Int
        private let grid: [Float]
        init(_ sx:Float,_ sy:Float,width:Int,height:Int,seed:UInt64) {
            self.sx = sx; self.sy = sy
            columns = Int(Float(width)/sx)+12; rows = Int(Float(height)/sy*1.9)+12
            var s = seed&*0x9E3779B97F4A7C15 | 1
            grid = (0..<columns*rows).map { _ in
                s ^= s<<13; s ^= s>>7; s ^= s<<17
                return Float(s%10_000)/10_000
            }
        }
        @inline(__always) func at(_ x:Float,_ y:Float) -> Float {
            let u = max(0,x/sx+4), v = max(0,y/sy+4), i = min(columns-2,Int(u)), j = min(rows-2,Int(v))
            var a = min(1,u-Float(i)), b = min(1,v-Float(j))
            a = a*a*(3-2*a); b = b*b*(3-2*b)
            let k = j*columns+i
            return grid.withUnsafeBufferPointer { g in (g[k]*(1-a)+g[k+1]*a)*(1-b)+(g[k+columns]*(1-a)+g[k+columns+1]*a)*b }
        }
    }
    @inline(__always) private static func step(_ a:Float,_ b:Float,_ x:Float) -> Float { let t = min(1,max(0,(x-a)/(b-a))); return t*t*(3-2*t) }
    /// The enamel. Red, green, blue and 255 for every pixel, by rows from the top.
    static func pixels(width w:Int,height h:Int) -> [UInt8] {
        let k = Float(w)/960, W = Float(w)
        func noise(_ sx:Float,_ sy:Float,_ seed:UInt64) -> Noise { Noise(sx*k,sy*k,width:w,height:h,seed:seed) }
        let wide = noise(210,130,1), near = noise(64,46,2), bendX = noise(230,170,3), bendY = noise(170,210,4)
        let long = noise(150,8.5,5), fine = noise(95,2.6,6), hair = noise(60,0.9,7), where1 = noise(190,120,8), swirl = noise(9,120,9), where2 = noise(150,100,10)
        let peel = noise(1.5,1.5,11), dust = noise(2.4,2.4,12)
        var out = [UInt8](repeating:255,count:w*h*4)
        out.withUnsafeMutableBufferPointer { buffer in
            let p = UnsafeMutableBufferPointer(rebasing:buffer[...])
            DispatchQueue.concurrentPerform(iterations:h) { row in
                let y = Float(row)+0.5
                var seed = UInt64(row+1)&*0xD1342543DE82EF95 | 1
                for column in 0..<w {
                    let x = Float(column)+0.5
                    seed ^= seed<<13; seed ^= seed>>7; seed ^= seed<<17
                    let grain = Float(seed%1024)/1023-0.5
                    var c: SIMD3<Float>
                    do {
                        let low = 0.6*wide.at(x,y)+0.4*near.at(x,y)
                        // The eraser went over it in long, slightly bent strokes, and in places up and down.
                        let bx = x+(bendX.at(x,y)-0.5)*150*k, by = y+(bendY.at(x,y)-0.5)*58*k
                        func stroke(_ u:Float,_ v:Float) -> Float { max(0,0.50*long.at(u,v)+0.32*fine.at(u,v)+0.18*hair.at(u,v)-0.43)*2.4 }
                        // Some strokes rise, others fall; where they cross, both are there.
                        let rise = step(0.35,0.65,near.at(W-x,y)), a = stroke(bx,by+0.16*x)*rise+stroke(W-bx,by+0.42*(W-x)*0.5)*(1-rise)
                        let b = max(0,swirl.at(x+(bendY.at(x,y)-0.5)*120*k,y)-0.52)*1.2
                        let wiped = min(1,a)*step(0.22,0.78,where1.at(x,y))+0.5*min(1,b)*step(0.45,0.85,where2.at(x,y))
                        // The enamel's own fine roughness, which catches the dust.
                        let rough = (peel.at(x,y)-0.5)*0.55+grain*0.45
                        let speck = step(0.90,0.99,dust.at(x,y))*0.05
                        // Nothing at the upper and lower edge, where a higher board goes on with the picture mirrored.
                        let far = step(0,38*k,min(y,Float(h)-y))
                        let shade = 0.90+0.24*low, chalk = 0.072*far*wiped*(1+0.9*rough)+speck*(0.4+wiped), g = rough*0.020
                        c = SIMD3(0.084,0.184,0.143)*shade
                        c += SIMD3(0.74,0.80,0.76)*chalk+SIMD3(repeating:g+0.012*near.at(x,y))
                    }
                    let i = 4*(row*w+column)
                    p[i] = UInt8(max(0,min(1,c.x))*255+0.5); p[i+1] = UInt8(max(0,min(1,c.y))*255+0.5); p[i+2] = UInt8(max(0,min(1,c.z))*255+0.5)
                }
            }
        }
        return out
    }
    /// Brushed aluminium, `w` along and `h` across: from the top the ledge's edge against the board, its floor seen from above,
    /// the front edge that catches the light, and the rounded front.
    static func metal(width w:Int,height h:Int) -> [UInt8] {
        let k = Float(w)/960
        func noise(_ sx:Float,_ sy:Float,_ seed:UInt64) -> Noise { Noise(sx*k,sy*k,width:w,height:h,seed:seed) }
        let brush = noise(70,0.32,13), brush2 = noise(16,0.5,14), wide = noise(210,130,1), near = noise(64,46,2)
        var out = [UInt8](repeating:255,count:w*h*4), seed: UInt64 = 0xD1342543DE82EF95
        for row in 0..<h { for column in 0..<w {
            let x = Float(column)+0.5, y = Float(row)+0.5, v = y/Float(h)
            seed ^= seed<<13; seed ^= seed>>7; seed ^= seed<<17
            let grain = Float(seed%1024)/1023-0.5
            let lines = (brush.at(x,y)-0.5)*0.085+(brush2.at(x,y)-0.5)*0.03+grain*0.018, sheen = 0.5+0.5*wide.at(x,0)
            var g: Float
            if v < 0.07 { g = 0.80+0.10*sheen }
            else if v < 0.50 {
                let t = (v-0.07)/0.43
                g = 0.43+0.10*t+0.10*sheen+lines*0.8
                g += 0.055*step(0.45,0.9,near.at(x,y))   // chalk dust on it
                g *= 1-0.28*exp(-t*9)
            }
            else if v < 0.57 { g = 0.90+0.08*sheen-0.9*abs(v-0.535) }
            else {
                let t = (v-0.57)/0.43
                g = 0.66-0.40*t*t+0.10*exp(-pow((t-0.22)/0.13,2))*sheen+lines
            }
            let i = 4*(row*w+column)
            for (n,c) in [Float(0.965),0.985,1.0].enumerated() { out[i+n] = UInt8(max(0,min(1,c*g))*255+0.5) }
        } }
        return out
    }
    /// What lies on the ledge. Boxes in the board's units, from the middle of the ledge's upper edge; y down.
    enum Item: Int, CaseIterable {
        case eraser, cream, rose, lasso
        var box: CGRect { [CGRect(x:-147,y:-9,width:112,height:32),CGRect(x:29,y:5,width:46,height:19),CGRect(x:72,y:6,width:44,height:19),CGRect(x:113,y:-2,width:33,height:25)][rawValue] }
    }
    /// One of them with its shade, premultiplied, `k` pixels a unit.
    static func picture(_ item:Item,scale k:Int) -> (pixels:[UInt8],width:Int,height:Int) {
        let w = Int(item.box.width)*k, h = Int(item.box.height)*k, u = 1/Float(k)
        let peel = Noise(1.3*Float(k),1.3*Float(k),width:w,height:h,seed:21), felt = Noise(0.5*Float(k),1.6*Float(k),width:w,height:h,seed:22), dust = Noise(9*Float(k),3*Float(k),width:w,height:h,seed:23)
        var out = [UInt8](repeating:0,count:w*h*4)
        for row in 0..<h { for column in 0..<w {
            let x = (Float(column)+0.5)*u, y = (Float(row)+0.5)*u, W = Float(item.box.width), px = Float(column)+0.5, py = Float(row)+0.5
            var c = SIMD3<Float>(0,0,0), a: Float = 0, shade: Float = 0
            func inside(_ d:Float) -> Float { min(1,max(0,d*Float(k)+0.5)) }
            if item == .eraser {
                // A wooden back over a thick felt, both a little rounded.
                let l: Float = 4, r = W-6, t: Float = 2, mid: Float = 11, b: Float = 27
                func box(_ x0:Float,_ y0:Float,_ x1:Float,_ y1:Float,_ q:Float) -> Float {
                    let dx = abs(x-(x0+x1)/2)-(x1-x0)/2+q, dy = abs(y-(y0+y1)/2)-(y1-y0)/2+q
                    return q-(sqrt(max(dx,0)*max(dx,0)+max(dy,0)*max(dy,0))+min(max(dx,dy),0))
                }
                let wood = inside(box(l+1,t,r-1,mid+1,2.4)), pad = inside(box(l,mid,r,b,2))
                let sx = max(0,abs(x-(l+r)/2-1.5)-(r-l)/2), sy = y-b
                shade = 0.55*exp(-(sx*sx/5+sy*sy/6))
                let grainy = 0.92+0.16*felt.at(px,py)
                let stripe: Float = abs((y-mid).truncatingRemainder(dividingBy:5.3)-0.4) < 0.45 ? 0.80 : 1
                let white = 0.55*min(1,max(0,(y-mid-6)/10))*(0.4+dust.at(px,py))
                var p = SIMD3<Float>(0.235,0.245,0.27)*grainy*stripe*(1.05-0.25*(y-mid)/(b-mid)); p += (SIMD3<Float>(0.86,0.85,0.81)-p)*white
                let n = (y-t)/(mid-t)
                let q = SIMD3<Float>(0.66,0.44,0.24)*(1.18-0.42*n)*(0.93+0.14*dust.at(px*0.3,py*4))
                c = p*pad; a = pad
                c = c*(1-wood)+q*wood; a = a+wood*(1-a)
            } else if item == .lasso {
                // A small noose of rope, leaning against the board: a loop, its knot, and the end that hangs down.
                let cx: Float = W*0.46, cy: Float = 9.6, rx: Float = 11, ry: Float = 6.6, dx = (x-cx)/rx, dy = (y-cy)/ry
                let q = sqrt(dx*dx+dy*dy), ring = abs(q-1)*(rx*ry)/max(0.1,sqrt(ry*ry*dx*dx+rx*rx*dy*dy)/max(0.2,q))
                let v = min(1,max(0,(x-(cx+rx*0.72))/7)), ty = cy+ry*0.70+5.2*v*v, tail = x > cx+rx*0.66 && x < cx+rx*0.72+7.4 ? abs(y-ty) : 9
                let knot = sqrt(pow(x-(cx+rx*0.72),2)+pow(y-(cy+ry*0.70),2))-2.5
                let d = min(min(ring,tail)-1.9,knot-0.3), turn = sin((x*1.9+y*2.6)*1.1)
                shade = 0.30*exp(-(max(0,abs(x-cx-1)-rx*0.8)*0.4+pow((y-20)/2.0,2)))
                a = inside(-d)
                c = SIMD3<Float>(1.0,0.86,0.56)*((0.90+0.12*turn)*(1-0.22*max(0,(d+1.9)/1.9)))*a
            } else {
                let half = W/2-6, cx = W/2-1, r: Float = 5.4, cy: Float = 9+(x-cx)*(item == .cream ? 0.012 : -0.03), dx = x-cx, e = y-cy
                let sx = max(0,abs(dx-2)-half), sy = y-(cy+r*0.75)
                shade = 0.45*exp(-(sx*sx+sy*sy*2.2)/(r*r*0.42))
                a = min(inside(half-abs(dx)),inside(r-abs(e)))
                let n = e/r, round = 0.62+0.42*max(0,1-pow((n+0.35)/1.15,2)), end = 1-0.16*step(half-2,half,abs(dx))
                c = (item == .cream ? SIMD3<Float>(0.95,0.93,0.87) : SIMD3<Float>(0.97,0.60,0.80))*(round*end*(0.97+0.06*peel.at(px,py)))*a
            }
            a += shade*(1-a)
            let i = 4*(row*w+column)
            for n in 0..<3 { out[i+n] = UInt8(max(0,min(1,c[n]))*255+0.5) }
            out[i+3] = UInt8(max(0,min(1,a))*255+0.5)
        } }
        return (out,w,h)
    }
    /// A stick of chalk in the hand, in the board's units. It stands out from the board towards whoever looks: its worn tip
    /// touches the board at `tip`, from there it runs along x (y down), looks short, grows wider as it comes nearer, and one
    /// sees the round face of its other end. `length` is as far as the middle of that face. Its shade begins at the tip, where
    /// it is sharp, and leaves the stick more and more, softer and paler, for the stick is ever farther off the board.
    static let stick = CGSize(width:78,height:54), tip = CGPoint(x:9,y:14), length: CGFloat = 49
    static func stick(_ rose:Bool,scale k:Int) -> (pixels:[UInt8],width:Int,height:Int) {
        let w = Int(stick.width)*k, h = Int(stick.height)*k, u = 1/Float(k), L = Float(length), x0 = Float(tip.x), y0 = Float(tip.y)
        let near: Float = 6.4, away: Float = 5.1, deep: Float = 3.7
        let peel = Noise(1.2*Float(k),1.2*Float(k),width:w,height:h,seed:31), dust = Noise(6*Float(k),2*Float(k),width:w,height:h,seed:32), pores = Noise(0.8*Float(k),0.8*Float(k),width:w,height:h,seed:33)
        let own = rose ? SIMD3<Float>(0.97,0.60,0.80) : SIMD3<Float>(0.95,0.93,0.87)
        func inside(_ d:Float) -> Float { min(1,max(0,d*Float(k)+0.5)) }
        var out = [UInt8](repeating:0,count:w*h*4)
        for row in 0..<h { for column in 0..<w {
            let px = Float(column)+0.5, py = Float(row)+0.5, x = px*u-x0, y = py*u-y0, s = min(1,max(0,x/L))
            // Nearer is larger, and more quickly so towards the near end, as in a photograph.
            let r = away+(near-away)*s
            // Worn slanting at the tip.
            let wear = min(1,max(0,(x+1.2)/6.0)), half = r*(0.38+0.62*wear.squareRoot()), mid = -r*0.26*(1-wear)
            let body = min(inside(x),inside(L-x))*inside(half-abs(y-mid))
            let n = (y-mid)/max(0.5,half), light = 0.56+0.46*max(0,1-pow((n+0.38)/1.12,2))
            let grainy = 0.95+0.10*peel.at(px,py)-0.05*step(0.6,0.95,dust.at(px,py))
            // Darker down at the board, and the tip, just rubbed flat, a little lighter.
            var c = own*(light*grainy*(0.86+0.14*s)*(1+0.10*(1-wear)))*body
            var a = body
            // The round face, turned to the eye: evenly lit, broken rather than cut, with an edge that catches the light above.
            let fx = (x-L)/deep, fy = y/near, d = (fx*fx+fy*fy).squareRoot(), face = inside((1-d)*deep)
            if face > 0 {
                let rim = exp(-pow((d-0.93)/0.06,2)), lit = 0.965+0.05*(-fy)-0.035*fx
                var q = own*(lit*(0.97+0.06*peel.at(px,py))-0.10*step(0.72,0.95,pores.at(px,py))*(1-rim))
                q += SIMD3(repeating:rim*(fy < 0 ? 0.05 : -0.10))
                c = c*(1-face)+q*face; a = max(a,face)
            }
            c = SIMD3(min(a,c.x),min(a,c.y),min(a,c.z))
            // The shade.
            let far = 1.2+23*s, soft = away*0.62+5.6*s, e = (y-far)/soft, side = max(0,max(-x,x-L*0.92))/(1.6+4*s)
            let shade = 0.54*(1-0.60*s)*exp(-e*e-side*side), all = a+shade*(1-a), i = 4*(row*w+column)
            for m in 0..<3 { out[i+m] = UInt8(max(0,min(1,c[m]))*255+0.5) }
            out[i+3] = UInt8(max(0,min(1,all))*255+0.5)
        } }
        return (out,w,h)
    }
    /// How much chalk stays at each point of a rough surface, `n` points square, for the edge and for the middle of a line.
    /// The left side goes on where the right one ends, and the top where the bottom does.
    static func grain(_ n:Int) -> [[UInt8]] {
        var s: UInt64 = 0xA0761D6478BD642F
        func random() -> Float { s ^= s<<13; s ^= s>>7; s ^= s<<17; return Float(s%10_000)/10_000 }
        var sum = [Float](repeating:0,count:n*n)
        for (cell,much) in [(2,Float(0.30)),(4,0.38),(8,0.20),(32,0.12)] {
            let m = n/cell, grid = (0..<m*m).map { _ in random() }
            for y in 0..<n { for x in 0..<n {
                let u = Float(x)/Float(cell), v = Float(y)/Float(cell), i = Int(u), j = Int(v)
                var a = u-Float(i), b = v-Float(j)
                a = a*a*(3-2*a); b = b*b*(3-2*b)
                let i1 = (i+1)%m, j1 = (j+1)%m
                sum[y*n+x] += much*((grid[j*m+i]*(1-a)+grid[j*m+i1]*a)*(1-b)+(grid[j1*m+i]*(1-a)+grid[j1*m+i1]*a)*b)
            } }
        }
        for i in sum.indices { sum[i] += 0.10*(random()-0.5) }
        // Where the board is dustier or was pressed on less, less of it stays: broad, soft clouds that also go on at the edges.
        let clouds = 8, thick = (0..<clouds*clouds).map { _ in random() }, cell = Float(n)/Float(clouds)
        func cloud(_ i:Int) -> Float {
            let u = Float(i%n)/cell, v = Float(i/n)/cell, p = Int(u), q = Int(v), p1 = (p+1)%clouds, q1 = (q+1)%clouds
            var a = u-Float(p), b = v-Float(q)
            a = a*a*(3-2*a); b = b*b*(3-2*b)
            let above = thick[q*clouds+p]*(1-a)+thick[q*clouds+p1]*a, below = thick[q1*clouds+p]*(1-a)+thick[q1*clouds+p1]*a
            return 0.86+0.14*(above*(1-b)+below*b)
        }
        // By rank, so that the shares of covered points are what they are meant to be.
        var rank = [Float](repeating:0,count:n*n)
        for (r,i) in sum.indices.sorted(by:{ sum[$0] < sum[$1] }).enumerated() { rank[i] = Float(r)/Float(n*n) }
        let edge = rank.indices.map { UInt8(step(0.34,0.76,rank[$0])*cloud($0)*255) }
        return [edge,rank.indices.map { UInt8((0.50+0.50*step(0,0.30,rank[$0]))*cloud($0)*255) }]
    }
}
