import Foundation

/// The perspective map from the unit square (to the right, down) onto four corners: top left, top right, bottom right,
/// bottom left. A tilted pane carries its pages, its chalk and the writing on them with it.
struct Tilt {
    private let m: [CGFloat]
    init(_ p:[CGPoint]) {
        let dx1 = p[1].x-p[2].x, dx2 = p[3].x-p[2].x, dx3 = p[0].x-p[1].x+p[2].x-p[3].x
        let dy1 = p[1].y-p[2].y, dy2 = p[3].y-p[2].y, dy3 = p[0].y-p[1].y+p[2].y-p[3].y
        var g: CGFloat = 0, h: CGFloat = 0
        let det = dx1*dy2-dx2*dy1
        if abs(dx3) > 1e-9 || abs(dy3) > 1e-9, abs(det) > 1e-12 { g = (dx3*dy2-dx2*dy3)/det; h = (dx1*dy3-dx3*dy1)/det }
        m = [p[1].x-p[0].x+g*p[1].x,p[3].x-p[0].x+h*p[3].x,p[0].x,p[1].y-p[0].y+g*p[1].y,p[3].y-p[0].y+h*p[3].y,p[0].y,g,h]
    }
    /// With its depth; divide by it for the point itself.
    func deep(_ p:CGPoint) -> (x:CGFloat,y:CGFloat,w:CGFloat) {
        (m[0]*p.x+m[1]*p.y+m[2],m[3]*p.x+m[4]*p.y+m[5],m[6]*p.x+m[7]*p.y+1)
    }
    func at(_ p:CGPoint) -> CGPoint { let d = deep(p); return CGPoint(x:d.x/d.w,y:d.y/d.w) }
    static func corners(_ r:CGRect) -> [CGPoint] { [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.minX,y:r.maxY)] }
    /// Where a box of the unit square goes.
    func corners(_ r:CGRect) -> [CGPoint] { Self.corners(r).map(at) }
}
