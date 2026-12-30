import Foundation

/// A value that goes to its goal like something moved through oil: it gathers speed, slows down, and never swings past.
/// The frame feels the same under the hand.
struct Soft {
    private(set) var at: CGFloat
    var goal: CGFloat
    private(set) var speed: CGFloat = 0
    /// How quickly it answers: it trails a steady hand by 2/pace seconds.
    var pace: Double
    /// Behind the hand, and on its own way after a key or a click.
    static let hand = 8.7, alone = 6.0
    init(_ at:CGFloat,pace:Double = Soft.alone) { self.at = at; goal = at; self.pace = pace }
    var moving: Bool { at != goal || speed != 0 }
    /// Everything is measured anew, this much larger.
    mutating func stretch(_ k:CGFloat) { at *= k; goal *= k; speed *= k }
    mutating func put(_ v:CGFloat) { at = v; goal = v; speed = 0 }
    /// `fine`: so near the goal it is there.
    mutating func step(_ dt:Double,fine:CGFloat = 0.15) {
        guard moving, dt > 0 else { return }
        let x = at-goal, c = speed+CGFloat(pace)*x, e = CGFloat(exp(-pace*dt))
        at = goal+(x+c*CGFloat(dt))*e
        speed = (speed-CGFloat(pace*dt)*c)*e
        if abs(at-goal) < fine, abs(speed) < fine*CGFloat(pace)*2 { at = goal; speed = 0 }
    }
}
