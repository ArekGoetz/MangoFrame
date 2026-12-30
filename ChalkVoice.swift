import Foundation

/// The sound of chalk on a board, worked out sample by sample. Chalk does not hiss evenly: it sticks and slips, so one hears
/// many tiny knocks, few, dull and faint when it goes slowly, crowded and clearly higher when it is quick. A quick line now and then
/// squeaks for a moment. Meeting the board it taps. The eraser is soft: a low, breathing rustle that swells with each stroke.
/// Nothing in it comes from a recording.
struct ChalkVoice {
    let rate: Float
    init(rate:Double) { self.rate = Float(rate); newLine() }
    private var seed: UInt64 = 0x9E3779B97F4A7C15
    private mutating func white() -> Float { seed ^= seed<<13; seed ^= seed>>7; seed ^= seed<<17; return Float(seed>>40)/Float(1<<23)-1 }
    private mutating func any() -> Float { 0.5*(white()+1) }
    /// A resonance: Chamberlin's filter, twice a sample, so that it stays steady at the top.
    private struct Ring {
        var low: Float = 0, band: Float = 0
        mutating func step(_ x:Float,_ f:Float,_ q:Float) -> Float {
            for _ in 0..<2 { low += f*band; let high = x-low-q*band; band += f*high }
            return band
        }
    }
    private var body = Ring(), bite = Ring(), air = Ring(), dust = Ring(), tap = Ring(), wool = Ring(), nap = Ring()
    private var soft1: Float = 0, soft2: Float = 0
    /// How quick it goes now, and a moment ago; the hand's unevenness; the last tiny knock; the tap at the beginning.
    private var pace: Float = 0, before: Float = 0, hand: Float = 0, grit: Float = 0, spark: Float = 0, knock: Float = 0, click: Float = 0
    /// How quick the eraser goes, and the slow swell of its rustle.
    private var sweep: Float = 0, swell: Float = 0, felt1: Float = 0, felt2: Float = 0
    /// Every line lies a little differently on the board: how its resonances are tuned, and how readily it squeaks.
    private var tuneA: Float = 1, tuneB: Float = 1, mood: Float = 0.5
    /// The squeak: how loud, how loud it wants to be, until when, its phase and the drift of its pitch.
    private(set) var squeal: Float = 0
    private var squealTo: Float = 0, squealLeft = 0, phase: Float = 0, bend: Float = 0
    private mutating func newLine() { tuneA = 0.86+0.28*any(); tuneB = 0.88+0.26*any(); mood = any() }
    private func tune(_ hz:Float) -> Float { 2*sin(.pi*min(hz,rate*0.22)/(2*rate)) }
    /// `speed`: 0 at rest, about 1 for a quick line, more for a dash. `knocks`: how many times the chalk has just met the board.
    mutating func fill(_ out:UnsafeMutablePointer<Float>,_ n:Int,speed:Float,knocks:Int,felt:Float = 0,volume:Float = 1) {
        let want = min(1.8,max(0,speed)), rise = 1-exp(-1/(0.014*rate)), fall = 1-exp(-1/(0.030*rate))
        if knocks > 0 { knock = 1; click = 1; newLine() }
        let kd = exp(-1/(0.016*rate)), cd = exp(-1/(0.0022*rate)), sd = exp(-1/(0.0009*rate)), soft = 1-exp(-1/(0.045*rate)), wood = 1-exp(-2*Float.pi*1500/rate)
        let dull = 1-exp(-2*Float.pi*5200/rate), slow = min(1,14*6.28/rate), grain = min(1,420*6.28/rate), late = 1-exp(-1/(0.060*rate))
        for i in 0..<n {
            pace += (want-pace)*(want > pace ? rise : fall)
            before += (pace-before)*late
            hand += (white()-hand)*slow; grit += (white()-grit)*grain
            let alive = min(1,pace*14)
            // The tiny knocks: how many follow from the speed, most are faint and a few are strong.
            if pace > 0.004, any() < (40+1700*pace)/rate { let a = any(); spark = (0.10+0.90*a*a*a)*(white() > 0 ? 1 : -1) }
            let strike = spark*alive
            spark *= sd
            let uneven = max(0.15,1+9*hand)
            let x = strike*(0.35+0.65*pace)*uneven
            let a = body.step(x,tune((950+950*pace)*tuneA),0.26), b = bite.step(x,tune((1900+2000*pace)*tuneB),0.24), c = air.step(x,tune(3900+2300*pace),0.44)
            // Under it a faint rubbing, which comes only with speed.
            let rub = dust.step(white()*max(0,0.5+2.2*grit),tune(1900+2700*pace),0.8)*0.026*pace*pace.squareRoot()*uneven
            var y = 0.74*(0.25*a*(1-0.30*min(1,pace))+0.52*b*(0.55+0.45*pace)+0.30*c*pace)+rub
            // The squeak: at speed, and where the hand has just become quicker. Short, never twice the same.
            if squealLeft > 0 { squealLeft -= 1; if squealLeft == 0 { squealTo = 0 } }
            else if pace > 0.62 {
                let eager = (0.25+2.6*mood)*(pace-0.55)+7*max(0,pace-before)
                if any() < eager*1.6/rate { squealLeft = Int(rate*(0.030+0.110*any())); squealTo = (0.35+0.65*any())*min(1,(pace-0.50)*1.5); bend = white() }
            }
            if pace < 0.4 { squealTo = 0; squealLeft = 0 }
            squeal += (squealTo-squeal)*(squealTo > squeal ? 1-exp(-1/(0.010*rate)) : 1-exp(-1/(0.022*rate)))
            if squeal > 1e-4 {
                bend += (white()-bend)*min(1,9*6.28/rate)
                let f = (1550+950*pace)*tuneB*(1+0.05*bend+0.30*hand)
                phase += f/rate; if phase >= 1 { phase -= 1 }
                let p = 2*Float.pi*phase
                y += squeal*(0.55+4*abs(grit))*(sin(p)+0.42*sin(2*p+0.6)+0.20*sin(3*p+1.1))*0.055
            }
            // Wood and air take the sharpest part away.
            soft1 += (y-soft1)*dull; soft2 += (soft1-soft2)*dull; y = soft2*1.5
            if knock > 1e-4 {
                y += 0.85*tap.step(white()*click*0.9+knock*0.02,tune(980),0.16)*knock+0.22*click*white()
                knock *= kd; click *= cd
            }
            // The quicker the higher, rather than the louder.
            y *= 0.21/(1+0.55*pace)
            sweep += (min(1.5,max(0,felt))-sweep)*soft
            if sweep > 1e-3 {
                swell += (white()-swell)*slow
                let n = white()
                let r = (wool.step(n,tune(420+260*sweep),0.9)*0.55+nap.step(n,tune(1500+900*sweep),1.1)*0.20*sweep)*(0.45+0.55*sweep)*max(0.25,1+7*swell)*min(1,sweep*4)*0.105
                felt1 += (r-felt1)*wood; felt2 += (felt1-felt2)*wood; y += felt2
            }
            y *= volume
            out[i] = y/(1+abs(y)*0.6)
        }
    }
    /// How quick a line sounds, from its speed in frame widths a second: small letters are nearly silent.
    static func speed(_ widths:CGFloat) -> Float { let v = Float(widths); return v < 0.006 ? 0 : min(1.8,pow(v/0.80,0.90)) }
}
