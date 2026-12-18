import SwiftUI
import simd

/// Constrained inverse kinematics in millimetres. X runs along the neck, Y from
/// string 1 to 6, positive Z out of the fingerboard. Only contacting fingers
/// are illustrated. A missing solution is explicit, never a stretched joint.
struct HandTeaching {
    static func clearCache() { poses.removeAllObjects() }
    typealias V = SIMD3<Double>

    struct Finger {
        let number: Int
        let points: [V]  // MCP, PIP, DIP, contact
        let cost: Double
        var depth: Double { points[1].z + points[2].z }
    }

    var fingers: [Finger]
    var knuckles: [V]
    let capo: Int
    static let pitch = 7.4
    static let lengths = [
        V(41, 24, 18), V(45, 28, 19), V(43, 26, 18), V(34, 20, 16),
    ]
    private static let knuckleOffsets: [V] = [V(-24, 0, 0), V(-7, 3, 1), V(9, 1, 0), V(24, -4, -1)]

    private final class Memo: NSObject {
        let pose: HandTeaching?
        init(_ pose: HandTeaching?) { self.pose = pose }
    }
    private static let poses: NSCache<NSString, Memo> = {
        let cache = NSCache<NSString, Memo>()
        cache.countLimit = 256
        return cache
    }()

    static func wire(_ fret: Int) -> Double { 648 * (1 - pow(2, -Double(fret) / 12)) }

    static func solve(_ shape: HandShape, capo: Int) -> HandTeaching? {
        let held = shape.points.filter { $0.tone.f > 0 }
        guard !held.isEmpty && held.count <= 4 && Set(held.map(\.finger)).count == held.count,
            held.allSatisfy({ (1...4).contains($0.finger) && !$0.tone.harmonic && $0.tone.f + capo <= 28 })
        else { return nil }
        let key =
            ("\(capo):" + held.map { "\($0.finger).\($0.tone.s).\($0.tone.f)" }.joined(separator: "/")) as NSString
        if let value = poses.object(forKey: key) { return value.pose }
        let result = fit(held, capo: capo)
        poses.setObject(Memo(result), forKey: key)
        return result
    }

    private static func fit(_ held: [HandPoint], capo: Int) -> HandTeaching? {
        let targets: [(number: Int, target: V)] = held.map { point in
            let fret = point.tone.f + capo
            let x = (wire(fret) + wire(fret - 1)) * 0.5
            return (point.finger, V(x, Double(point.tone.s - 1) * pitch, 2.5))
        }
        let centers = targets.map { $0.target.x - knuckleOffsets[$0.number - 1].x }
        let ordered = targets.sorted { $0.target.y > $1.target.y }
        let mean = centers.reduce(0, +) / Double(centers.count)
        var best: HandTeaching?
        var minimum = Double.infinity
        for angle in [0.0, 0.30, -0.30, 0.55, -0.55] {
            let cs = cos(angle)
            let sn = sin(angle)
            let rotated = knuckleOffsets.map { V($0.x * cs + $0.y * sn, $0.y * cs - $0.x * sn, $0.z) }
            for offset in [0.0, -10, 10] {
                for y in [-40.0, -34, -48, -26, -56] {
                    for z in [11.0, 20, 5] {
                        let center = V(mean + offset + sn * y, y, z)
                        let bases = rotated.map { center + $0 }
                        var digits = [Finger]()
                        var cost = abs(angle) * 3 + abs(offset) * 0.03 + abs(y + 40) * 0.025
                        for contact in ordered {
                            let root = bases[contact.number - 1]
                            guard
                                let finger = bend(
                                    contact.number, root: root, tip: contact.target, yaw: angle, avoiding: digits)
                            else { break }
                            cost += finger.cost
                            if cost >= minimum { break }
                            digits.append(finger)
                        }
                        if digits.count == targets.count && cost < minimum {
                            minimum = cost
                            best = HandTeaching(
                                fingers: digits.sorted { $0.depth < $1.depth }, knuckles: bases, capo: capo)
                        }
                    }
                }
            }
        }
        return best
    }

    /// Pick the terminal pad inclination, then solve the remaining two links
    /// analytically on the finger's flexion plane. Angles are measured in radians.
    private static func bend(_ n: Int, root: V, tip: V, yaw: Double, avoiding: [Finger]) -> Finger? {
        let length = lengths[n - 1]
        let delta = tip - root
        let lateral = atan2(delta.x, delta.y) - yaw
        guard abs(lateral) < (n == 1 || n == 4 ? 0.87 : 0.68) else { return nil }
        let u = simd_normalize(V(delta.x, delta.y, 0))
        let z = V(0, 0, 1)
        var best: Finger?
        for tilt in [1.38, 1.22, 1.58, 1.05, 1.74, 0.88] {
            let distal = tip - u * (length.z * cos(tilt)) + z * (length.z * sin(tilt))
            let span = distal - root
            let radius = simd_length(span)
            guard radius < length.x + length.y && radius > abs(length.x - length.y) else { continue }
            let projection = simd_dot(span, u)
            let angle =
                atan2(span.z, projection)
                + acos(
                    min(
                        1,
                        max(
                            -1,
                            (radius * radius + length.x * length.x - length.y * length.y) / (2 * length.x * radius))))
            let middle = root + u * (length.x * cos(angle)) + z * (length.x * sin(angle))
            let shaft = atan2(distal.z - middle.z, simd_dot(distal - middle, u))
            let pip = angle - shaft
            let dip = shaft + tilt
            guard (-0.2...1.43).contains(angle), (0.09...1.94).contains(pip),
                (0...1.43).contains(dip), middle.z > 8, distal.z > 8
            else { continue }
            let energy = 3 * abs(lateral) + abs(pip - 1.28) + abs(dip - 0.7) + 0.3 * abs(tilt - 1.35)
            if energy < (best?.cost ?? .infinity) {
                let candidate = Finger(number: n, points: [root, middle, distal, tip], cost: energy)
                if !avoiding.contains(where: { collide($0, candidate) }) { best = candidate }
            }
        }
        return best
    }

    /// Compare closest points on every pair of finite phalanges.
    private static func collide(_ a: Finger, _ b: Finger) -> Bool {
        for i in 0..<3 {
            for j in 0..<3 {
                let p = a.points[i]
                let q = b.points[j]
                let u = a.points[i + 1] - p
                let v = b.points[j + 1] - q
                let w = p - q
                let aa = simd_dot(u, u)
                let bb = simd_dot(u, v)
                let cc = simd_dot(v, v)
                let d = simd_dot(u, w)
                let e = simd_dot(v, w)
                let den = aa * cc - bb * bb
                let initS = den > 0.001 ? min(1, max(0, (bb * e - cc * d) / den)) : 0
                let t = min(1, max(0, (bb * initS + e) / cc))
                let s = min(1, max(0, (bb * t - d) / aa))
                let minDistance: Double = i == 2 && j == 2 ? 6.7 : 9.4
                if simd_length_squared(w + u * s - v * t) < minDistance * minDistance { return true }
            }
        }
        return false
    }

    func draw(_ canvas: GraphicsContext, neck: NeckGeometry, opacity: Double) {
        guard let root = knuckles.first, let last = knuckles.last else { return }
        let start = Self.wire(capo + neck.first - 1)
        let end = Self.wire(capo + neck.first + neck.count - 1)
        func project(_ p: V) -> CGPoint {
            let x = neck.nut + (p.x - start - (p.z - 2.5) * 0.09) / (end - start) * neck.span
            // An oblique projection keeps the exact contact centered on its fret.
            let y = neck.y(1) + (p.y - (p.z - 2.5) * 0.06) * neck.step / Self.pitch
            return CGPoint(x: neck.mirror ? neck.size.width - x : x, y: y)
        }
        let unit = max(0.48, min(neck.step / Self.pitch, neck.span / (end - start)))
        let tint = Color(red: 1, green: 0.81, blue: 0.66)
        let shade = Color(red: 0.76, green: 0.39, blue: 0.27)
        var layer = canvas
        layer.opacity = opacity
        layer.drawLayer { c in
            let pen = NotationInk(canvas: c)
            var palm = Path()
            palm.move(to: project(root + V(-8, -38, 0)))
            palm.addLine(to: project(root + V(-7, 0, 0)))
            for p in knuckles { palm.addLine(to: project(p + V(0, 4, 0))) }
            palm.addLine(to: project(last + V(7, 0, 0)))
            palm.addLine(to: project(last + V(9, -38, 0)))
            palm.closeSubpath()
            c.fill(palm, with: .color(tint.opacity(0.7)))
            for digit in fingers {
                for i in 0..<3 {
                    let p = project(digit.points[i])
                    let q = project(digit.points[i + 1])
                    let width = (i == 0 ? 13.5 : i == 1 ? 11.5 : 9) * unit
                    let stroke = StrokeStyle(lineWidth: width, lineCap: .round)
                    var shaft = Path()
                    shaft.move(to: p)
                    shaft.addLine(to: q)
                    c.stroke(shaft, with: .color(shade), style: stroke)
                    let norm = max(1, hypot(q.x - p.x, q.y - p.y))
                    let shift = CGSize(width: (p.y - q.y) / norm * width / 2, height: (q.x - p.x) / norm * width / 2)
                    let shading = Gradient(colors: [shade, tint, .white.opacity(0.87), tint, shade.opacity(0.8)])
                    let a = CGPoint(x: p.x - shift.width, y: p.y - shift.height)
                    let b = CGPoint(x: p.x + shift.width, y: p.y + shift.height)
                    c.stroke(shaft, with: .linearGradient(shading, startPoint: a, endPoint: b), style: stroke)
                    pen.dot(p.x, p.y, width * 0.25, .white.opacity(0.7))
                    pen.line(p.x, p.y, q.x, q.y, .white.opacity(0.7), 1)
                }
            }
        }
    }
}
