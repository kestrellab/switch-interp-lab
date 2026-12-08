import SwiftUI

/// The loading indicator: the Kestrel Lab kestrel rising and settling while it beats its wings, over the circuit
/// traces of the app icon, with a pulse running along each trace.
///
/// Each wing is a chain of bones (shoulder, elbow, wrist, tip). Every frame the joints get angles that lag from the
/// root to the tip, so the wing bends and the tips trail. Feathers hang off the bones: secondaries along the arm
/// (the inner ones tuck under the body, so the wing never parts from it), primaries fanning from the hand, and an
/// orange covert panel over the bones. Everything is drawn in a 1024-point square and scaled to the view.
/// The body and head are one picture (KestrelLoadingBody) drawn on top of the wings.
struct LoadingMark: View {
    let animated: Bool

    /// One loop (two beats, then a glide), in seconds.
    static let cycle = 2.8

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !animated)) { context in
            // With Reduce Motion: a still frame with the wings spread.
            let t = animated ? context.date.timeIntervalSinceReferenceDate : 0
            let pose = Pose(t)
            GeometryReader { geometry in
                let s = geometry.size.width
                let k = s / 1024
                ZStack {
                    Canvas { ctx, _ in Self.draw(pose, in: &ctx, k: k) }
                    Image(.kestrelLoadingBody)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: Color(red: 10 / 255, green: 8 / 255, blue: 20 / 255).opacity(0.45),
                                radius: 10 * k, x: 8 * k, y: 12 * k)
                        .offset(y: pose.rise * k)
                }
                .frame(width: s, height: s)
            }
            .aspectRatio(1, contentMode: .fit)
            .scaleEffect(1.16)
        }
    }

    // MARK: Motion

    struct Pose {
        var shoulder = 0.0, elbow = 0.0, wrist = 0.0
        /// Points the whole bird is raised by (negative is up), in the 1024 square.
        var rise = 0.0
        /// Where the pulse is along the traces, 0 to 1.
        var pulse = 0.0
        var lift = 0.0

        init(_ t: Double) {
            let p = (t / LoadingMark.cycle).truncatingRemainder(dividingBy: 1)
            lift = pow(LoadingMark.hop(p, 0, 1), 1.4)
            let fade = p < 0.6 ? min(1, (0.6 - p) / 0.1) : 0
            let phase = 2 * Double.pi * 2 * p / 0.6
            let glide = LoadingMark.hop(p, 0.5, 0.5)
            shoulder = 24 * sin(phase) * fade + 12 * glide
            elbow = 16 * sin(phase - 0.7) * fade + 6 * glide          // lags the shoulder
            wrist = 14 * sin(phase - 1.4) * fade - 4 * glide          // lags more; the tips curl down in the glide
            rise = -70 * lift
            pulse = p
        }
    }

    static func hop(_ p: Double, _ start: Double, _ length: Double) -> Double {
        let x = (p - start) / length
        return x > 0 && x < 1 ? sin(.pi * x) : 0
    }

    // MARK: Drawing

    private static let shoulderJoint = CGPoint(x: 492, y: 438)
    /// (length, rest angle in degrees; 180 points left, y down)
    private static let bones: [(Double, Double)] = [(125, 197), (115, 203), (120, 190)]
    private static let trace = [CGPoint(x: 408, y: 820), CGPoint(x: 347, y: 880), CGPoint(x: 184, y: 880)]
    private static let dot = CGPoint(x: 163, y: 880), dotRadius = 21.0
    private static let groundY = 812.0

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> { [r / 255, g / 255, b / 255] }
    private static let orange = rgb(0xEE, 0x84, 0x36), orangeHigh = rgb(0xFF, 0xB0, 0x66)
    private static let rust = rgb(0xC2, 0x5E, 0x26), rustDark = rgb(0x7E, 0x37, 0x12)
    private static let slate = rgb(0x56, 0x68, 0x8F), slateDark = rgb(0x28, 0x32, 0x4E)
    private static let spot = rgb(0xA9, 0x48, 0x1B)
    private static func color(_ c: SIMD3<Double>, _ opacity: Double = 1) -> Color {
        Color(red: c.x, green: c.y, blue: c.z).opacity(opacity)
    }

    private static func draw(_ pose: Pose, in ctx: inout GraphicsContext, k: Double) {
        // The glow on the ground, which shrinks and fades as the bird rises.
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 18 * k))
            let w = 190 - 80 * pose.lift
            layer.fill(Path(ellipseIn: CGRect(x: (512 - w) * k, y: (groundY - w * 0.22) * k, width: 2 * w * k, height: 0.44 * w * k)),
                       with: .color(Color(red: 64 / 255, green: 220 / 255, blue: 210 / 255).opacity((95 - 70 * pose.lift) / 255)))
        }
        // The traces, then the pulse along them (blurred, then sharp).
        let arrive = max(0, 1 - abs(pose.pulse - 0.97) / 0.12)
        let traceColor = Color(red: 63 / 255, green: 163 / 255, blue: 173 / 255)
        let glowColor = Color(red: 181 / 255, green: 1, blue: 246 / 255)
        var glow = Path(), glowDots: [(CGRect, Double)] = []
        for side in [1.0, -1.0] {
            let points = trace.map { mirrored($0, side) }
            ctx.stroke(scaled(polyline(points), k), with: .color(traceColor.opacity(170 / 255)),
                       style: StrokeStyle(lineWidth: 7 * k, lineJoin: .round))
            let part = polylinePart(points, from: max(0, pose.pulse - 0.22), to: pose.pulse)
            if part.count > 1 { glow.addPath(polyline(part)) }
            let centre = mirrored(dot, side)
            ctx.fill(scaled(circle(centre, dotRadius), k), with: .color(traceColor))
            if arrive > 0 { glowDots.append((circleRect(centre, dotRadius * (1 + 0.6 * arrive)), arrive)) }
        }
        let drawGlow = { (c: inout GraphicsContext) in
            c.stroke(scaled(glow, k), with: .color(glowColor), style: StrokeStyle(lineWidth: 9 * k, lineJoin: .round))
            for (rect, a) in glowDots { c.fill(scaled(Path(ellipseIn: rect), k), with: .color(glowColor.opacity(a))) }
        }
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 6 * k))
            drawGlow(&layer)
        }
        drawGlow(&ctx)
        // The wings, raised with the bird. Raised wings catch a little more light.
        var wings = ctx
        wings.translateBy(x: 0, y: pose.rise * k)
        let shine = 0.004 * max(0, pose.shoulder)
        for side in [1.0, -1.0] {
            for shape in wingShapes(pose) { drawShape(shape, side: side, shine: shine, in: &wings, k: k) }
        }
    }

    private enum WingPart {
        case feather([CGPoint], from: CGPoint, to: CGPoint, light: SIMD3<Double>, dark: SIMD3<Double>)
        case spot(CGPoint, Double)
        case edge([CGPoint])
    }

    /// The left wing's shapes, back to front.
    private static func wingShapes(_ pose: Pose) -> [WingPart] {
        let chain = skeleton([pose.shoulder, pose.elbow, pose.wrist])
        let (s, e, w, t) = (chain[0], chain[1], chain[2], chain[3])
        var shapes: [WingPart] = []
        // Primaries: from the hand, fanning from pointing down at the wrist to along the bone at the tip.
        let hand = unit(t - w)
        for i in stride(from: 6, through: 0, by: -1) {
            let f = Double(i) / 6
            let base = lerp(w, t, 0.1 + 0.8 * f)
            let d = unit(lerp(downNormal(hand), hand, 0.25 + 0.6 * f))
            let length = 118 + 30 * f
            shapes.append(.feather(feather(base, d, length, 34), from: base, to: base + d * length, light: slate, dark: slateDark))
        }
        // Secondaries: along the arm, hanging down; the innermost lean in and tuck under the body's side.
        for i in stride(from: 7, through: 0, by: -1) {
            let f = Double(i) / 7
            let (a, b, g) = f < 0.5 ? (s, e, f * 2) : (e, w, (f - 0.5) * 2)
            let base = lerp(a, b, g)
            let d = unit(lerp(downNormal(unit(b - a)), CGPoint(x: 0.25, y: 1), 0.35 * (1 - f)))
            let length = 150 - 35 * f
            shapes.append(.feather(feather(base, d, length, 44), from: base, to: base + d * length, light: rust, dark: rustDark))
        }
        // Coverts: the orange panel over the bones.
        var top: [CGPoint] = [], low: [CGPoint] = []
        let up = [16.0, 14, 12, 2], down = [70.0, 60, 46, 4]
        for i in 0..<4 {
            let n = downNormal(unit(chain[min(i + 1, 3)] - chain[max(i - 1, 0)]))
            top.append(chain[i] - n * up[i])
            low.append(chain[i] + n * down[i])
        }
        let nArm = downNormal(unit(w - s))
        shapes.append(.feather(top + low.reversed(), from: e - nArm * 14, to: e + nArm * 60, light: orangeHigh, dark: orange))
        for f in [0.35, 0.6, 0.85] { shapes.append(.spot(lerp(s, w, f) + nArm * 22, 9)) }
        shapes.append(.edge(top))
        return shapes
    }

    private static func drawShape(_ shape: WingPart, side: Double, shine: Double, in ctx: inout GraphicsContext, k: Double) {
        switch shape {
        case let .feather(points, from, to, light, dark):
            let pts = points.map { mirrored($0, side) }, a = mirrored(from, side), b = mirrored(to, side)
            let path = scaled(polygon(pts), k)
            // The shadow it casts on what is under it.
            ctx.fill(path.offsetBy(dx: 4 * k, dy: 6 * k), with: .color(Color(red: 20 / 255, green: 10 / 255, blue: 5 / 255).opacity(60 / 255)))
            // Light to dark along it...
            ctx.fill(path, with: .linearGradient(Gradient(colors: [color(light), color(dark)]),
                                                 startPoint: a * k, endPoint: b * k))
            // ...and rounded across it: lit on the side facing the light, darker towards the far edge.
            let axis = unit(b - a), n = CGPoint(x: -axis.y, y: axis.x)
            let half = max(1, pts.map { abs(dot($0 - a, n)) }.max() ?? 1)
            ctx.fill(path, with: .linearGradient(Gradient(stops: [.init(color: .white.opacity(0.16), location: 0),
                                                                  .init(color: .clear, location: 0.45),
                                                                  .init(color: .black.opacity(0.28), location: 1)]),
                                                 startPoint: (a - n * half) * k, endPoint: (a + n * half) * k))
            if shine > 0 { ctx.fill(path, with: .color(.white.opacity(shine))) }
            ctx.stroke(path, with: .color(color(dark * 0.55, 200 / 255)), lineWidth: max(1, 1.5 * k))
        case let .spot(centre, r):
            let c = mirrored(centre, side)
            ctx.fill(scaled(circle(c, r), k), with: .color(color(spot)))
            let x0 = side > 0 ? c.x - r * 0.55 : c.x - r * 0.05
            ctx.fill(scaled(Path(ellipseIn: CGRect(x: x0, y: c.y - r * 0.6, width: r * 0.6, height: r * 0.55)), k),
                     with: .color(Color(red: 230 / 255, green: 140 / 255, blue: 90 / 255)))
        case let .edge(points):
            ctx.stroke(scaled(polyline(points.map { mirrored($0, side) }), k),
                       with: .color(Color(red: 1, green: 205 / 255, blue: 150 / 255).opacity(220 / 255)),
                       style: StrokeStyle(lineWidth: max(1, 4 * k), lineCap: .round, lineJoin: .round))
        }
    }

    // MARK: Geometry

    /// Shoulder, elbow, wrist and tip. Each joint's offset adds to the ones before it, so the wing bends progressively.
    private static func skeleton(_ offsets: [Double]) -> [CGPoint] {
        var points = [shoulderJoint], total = 0.0
        for ((length, rest), offset) in zip(bones, offsets) {
            let angle = (rest + offset + total) * .pi / 180
            total += offset
            points.append(points.last! + CGPoint(x: cos(angle), y: sin(angle)) * length)
        }
        return points
    }

    private static func feather(_ base: CGPoint, _ d: CGPoint, _ length: Double, _ width: Double) -> [CGPoint] {
        let n = CGPoint(x: -d.y, y: d.x) * (width / 2)
        return [base - n, base + n, base + d * (length * 0.78) + n * 0.8, base + d * length, base + d * (length * 0.78) - n * 0.8]
    }

    /// The perpendicular to `b` that points down the screen.
    private static func downNormal(_ b: CGPoint) -> CGPoint {
        let n = CGPoint(x: -b.y, y: b.x)
        return n.y > 0 ? n : n * -1
    }

    private static func polylinePart(_ points: [CGPoint], from start: Double, to end: Double) -> [CGPoint] {
        let lengths = zip(points, points.dropFirst()).map { Double(hypot($1.x - $0.x, $1.y - $0.y)) }
        let total = lengths.reduce(0, +)
        let (s, e) = (start * total, end * total)
        var out: [CGPoint] = [], run = 0.0
        for (i, length) in lengths.enumerated() {
            let lo = max(s, run), hi = min(e, run + length)
            if lo < hi {
                if out.isEmpty { out.append(lerp(points[i], points[i + 1], (lo - run) / length)) }
                out.append(lerp(points[i], points[i + 1], (hi - run) / length))
            }
            run += length
        }
        return out
    }

    private static func mirrored(_ p: CGPoint, _ side: Double) -> CGPoint { side > 0 ? p : CGPoint(x: 1024 - p.x, y: p.y) }
    private static func unit(_ v: CGPoint) -> CGPoint { let n = max(hypot(v.x, v.y), 1e-9); return CGPoint(x: v.x / n, y: v.y / n) }
    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint { a + (b - a) * t }
    private static func dot(_ a: CGPoint, _ b: CGPoint) -> Double { a.x * b.x + a.y * b.y }
    private static func circleRect(_ c: CGPoint, _ r: Double) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }
    private static func circle(_ c: CGPoint, _ r: Double) -> Path { Path(ellipseIn: circleRect(c, r)) }
    private static func scaled(_ path: Path, _ k: Double) -> Path { path.applying(CGAffineTransform(scaleX: k, y: k)) }
    private static func polygon(_ points: [CGPoint]) -> Path { var p = Path(); p.addLines(points); p.closeSubpath(); return p }
    private static func polyline(_ points: [CGPoint]) -> Path { var p = Path(); p.addLines(points); return p }
}

private extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, s: Double) -> CGPoint { CGPoint(x: a.x * s, y: a.y * s) }
}
