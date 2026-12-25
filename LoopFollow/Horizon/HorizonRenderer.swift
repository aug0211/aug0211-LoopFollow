// LoopFollow
// HorizonRenderer.swift

import SwiftUI

/// Draws the tunnel into a Canvas, back to front. The road's height is glucose, its length is
/// time; the floor is the low line and the roof the high line, whatever those are set to.
struct HorizonRenderer {
    let ctx: GraphicsContext
    let size: CGSize
    let cam: HorizonCamera
    let snap: HorizonSnapshot
    let pal: HorizonPalette
    /// Seconds, for the moving parts; 0 draws them still.
    let phase: Double
    /// The Garage car, drawn in place of the arrow.
    let sprite: Image?
    let spriteAspect: CGFloat
    /// The car's own signals: brake lights while glucose falls, flashers with a low ahead.
    let braking: Bool
    let hazard: Bool
    let showLabels: Bool
    let lineScale: Double
    let unitText: (Double) -> String
    let clockText: (Double) -> String

    /// Half the tunnel's width and half the road's.
    let gw: Double = 20
    let rw: Double = 4.8
    /// The roof's height in the tunnel's space, kept the same for any low and high line.
    static let roofHeight: Double = 46.2

    var ky: Double { HorizonRenderer.roofHeight / max(snap.high - snap.low, 20) }
    var tPast: Double { -snap.lookBack }
    var tMax: Double { snap.lookAhead }
    var roofY: Double { HorizonRenderer.roofHeight }

    func height(_ glucose: Double) -> Double { (glucose - snap.low) * ky }

    private func fog(_ depth: Double) -> Double { max(0.10, min(1.0, 1.2 - depth / 300)) }

    // MARK: - Primitives

    private func line(_ a: HorizonPoint, _ b: HorizonPoint, _ color: Color, width: Double = 1, opacity: Double = 1, dash: [CGFloat] = [], cap: CGLineCap = .butt) {
        guard let s = cam.segment(a, b) else { return }
        let w = max(0.5, lineScale * width * min(2.0, 90.0 / s.depth))
        let o = min(1.0, opacity * fog(s.depth))
        var path = Path()
        path.move(to: s.from)
        path.addLine(to: s.to)
        ctx.stroke(path, with: .color(color.opacity(o)), style: StrokeStyle(lineWidth: CGFloat(w), lineCap: cap, dash: dash))
    }

    private func fill(_ points: [HorizonPoint], _ color: Color, opacity: Double) {
        let ps = cam.polygon(points)
        if ps.count < 3 { return }
        var path = Path()
        path.addLines(ps)
        path.closeSubpath()
        ctx.fill(path, with: .color(color.opacity(opacity)))
    }

    private func polyline(_ points: [HorizonPoint]) -> Path {
        var path = Path()
        var pen = false
        if points.count < 2 { return path }
        for i in 0 ..< points.count - 1 {
            guard let s = cam.segment(points[i], points[i + 1]) else {
                pen = false
                continue
            }
            if !pen { path.move(to: s.from) }
            path.addLine(to: s.to)
            pen = true
        }
        return path
    }

    /// A frame across the tunnel at one time: both walls, the roof and the floor.
    private func frame(at t: Double, _ color: Color, width: Double, opacity: Double, dash: [CGFloat] = []) {
        line(HorizonPoint(-gw, 0, t), HorizonPoint(-gw, roofY, t), color, width: width, opacity: opacity, dash: dash)
        line(HorizonPoint(-gw, roofY, t), HorizonPoint(gw, roofY, t), color, width: width, opacity: opacity, dash: dash)
        line(HorizonPoint(gw, 0, t), HorizonPoint(gw, roofY, t), color, width: width, opacity: opacity, dash: dash)
        line(HorizonPoint(-gw, 0, t), HorizonPoint(gw, 0, t), color, width: width, opacity: opacity, dash: dash)
    }

    private func text(_ string: String, at point: CGPoint, size: CGFloat, weight: Font.Weight = .regular, color: Color, anchor: UnitPoint = .leading) {
        ctx.draw(Text(string).font(HorizonFont.mono(size, weight)).foregroundColor(color), at: point, anchor: anchor)
    }

    /// A small filled tag with text, kept inside the canvas.
    private func tag(_ string: String, at point: CGPoint, size: CGFloat, fill: Color, stroke: Color?, ink: Color, weight: Font.Weight = .medium) {
        let resolved = ctx.resolve(Text(string).font(HorizonFont.mono(size, weight)).foregroundColor(ink))
        let measured = resolved.measure(in: CGSize(width: 320, height: 60))
        let w = measured.width + 10
        let h = measured.height + 5
        let x = min(max(point.x, 2), size > 0 ? self.size.width - w - 2 : point.x)
        let y = min(max(point.y - h / 2, 2), self.size.height - h - 2)
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let shape = Path(roundedRect: rect, cornerRadius: 4)
        ctx.fill(shape, with: .color(fill))
        if let stroke {
            ctx.stroke(shape, with: .color(stroke), lineWidth: 1)
        }
        ctx.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
    }

    /// 0...1, a wave that travels down a run of marks.
    private func pulse(_ index: Int, period: Double = 1.6, step: Double = 0.2) -> Double {
        if phase == 0 { return 0.8 }
        let x = (phase - Double(index) * step) / period
        let wave = 0.5 + 0.5 * sin(x * 2 * Double.pi)
        return 0.3 + 0.7 * wave
    }

    // MARK: - Scene

    func draw() {
        let w = Double(size.width)
        let h = Double(size.height)
        let hz = cam.horizonY
        let active = snap.activeRule
        let glow = active?.color ?? pal.mint
        let z0 = tPast - 80
        let z1 = tMax + 260
        let roadEnd = snap.roadEnd

        // Sky glow and ground.
        let vanish = cam.screen(cam.cameraSpace(HorizonPoint(0, height(snap.targetValue(at: 0) ?? 100), 1e5)))
        let skyRect = CGRect(x: 0, y: 0, width: w, height: max(0, hz))
        let skyGradient = Gradient(colors: [glow.opacity(active != nil ? 0.46 : 0.34), glow.opacity(0)])
        ctx.fill(Path(skyRect), with: .radialGradient(skyGradient, center: CGPoint(x: vanish.x, y: hz), startRadius: 0, endRadius: CGFloat(w * 0.62)))
        let groundRect = CGRect(x: 0, y: hz, width: w, height: max(0, h - hz))
        ctx.fill(Path(groundRect), with: .linearGradient(Gradient(colors: [pal.roadFar, pal.roadNear]), startPoint: CGPoint(x: 0, y: hz), endPoint: CGPoint(x: 0, y: h)))

        // The lane, and the zones' tint on it.
        fill([HorizonPoint(-gw, 0, z0), HorizonPoint(gw, 0, z0), HorizonPoint(gw, 0, z1), HorizonPoint(-gw, 0, z1)], pal.lane, opacity: 1)
        for zone in snap.zones where !zone.due {
            let a = max(zone.t0, zone.isRule ? z0 : 0)
            let b = min(zone.t1, tMax + 40)
            if b <= a { continue }
            fill([HorizonPoint(-gw, 0, a), HorizonPoint(gw, 0, a), HorizonPoint(gw, 0, b), HorizonPoint(-gw, 0, b)], zone.color, opacity: zone.isRule ? 0.34 : 0.30)
        }

        // The ground beside the tunnel.
        fill([HorizonPoint(-400, 0, z0), HorizonPoint(-gw, 0, z0), HorizonPoint(-gw, 0, z1), HorizonPoint(-400, 0, z1)], pal.low, opacity: 0.05)
        fill([HorizonPoint(gw, 0, z0), HorizonPoint(400, 0, z0), HorizonPoint(400, 0, z1), HorizonPoint(gw, 0, z1)], pal.low, opacity: 0.05)
        for x in [-100.0, -80, -60, -40, 40, 60, 80, 100] {
            line(HorizonPoint(x, 0, z0), HorizonPoint(x, 0, z1), .white, opacity: 0.07)
        }
        var cross = -75.0
        while cross <= tMax {
            line(HorizonPoint(-100, 0, cross), HorizonPoint(100, 0, cross), .white, opacity: 0.06)
            line(HorizonPoint(-gw, 0, cross), HorizonPoint(gw, 0, cross), .white, opacity: 0.16)
            cross += 15
        }

        drawZoneFloorMarks()

        // The horizon's haze.
        let hazeRect = CGRect(x: 0, y: hz, width: w, height: 60)
        ctx.fill(Path(hazeRect), with: .linearGradient(Gradient(colors: [pal.ground.opacity(0.95), pal.ground.opacity(0)]), startPoint: CGPoint(x: 0, y: hz), endPoint: CGPoint(x: 0, y: hz + 60)))

        // The low line: the floor's two edges.
        line(HorizonPoint(-gw, 0, z0), HorizonPoint(-gw, 0, tMax), pal.low, width: 1.5, opacity: 0.95)
        line(HorizonPoint(gw, 0, z0), HorizonPoint(gw, 0, tMax), pal.low, width: 1.5, opacity: 0.95)

        // The road's glow on the floor.
        var floorTrack: [HorizonPoint] = []
        var ft = tPast
        while ft <= tMax {
            floorTrack.append(HorizonPoint(0, 0, ft))
            ft += 5
        }
        let glowPath = polyline(floorTrack)
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 5))
            layer.stroke(glowPath, with: .color(pal.mint.opacity(0.5)), lineWidth: 5)
        }

        // Zone walls and roof.
        for zone in snap.zones where !zone.due {
            let a = max(zone.t0, zone.isRule ? tPast : 0)
            let b = min(zone.t1, tMax)
            if b <= a { continue }
            if zone.isRule {
                fill([HorizonPoint(-gw, 0, a), HorizonPoint(-gw, roofY, a), HorizonPoint(-gw, roofY, b), HorizonPoint(-gw, 0, b)], zone.color, opacity: 0.18)
            }
            fill([HorizonPoint(-gw, roofY, a), HorizonPoint(gw, roofY, a), HorizonPoint(gw, roofY, b), HorizonPoint(-gw, roofY, b)], zone.color, opacity: zone.isRule ? 0.20 : 0.16)
        }

        // The high line and the target, far wall first.
        line(HorizonPoint(-gw, roofY, 0), HorizonPoint(-gw, roofY, tMax), pal.high, width: 1.3, opacity: 0.8)
        drawTargetRail(x: -gw, opacity: 0.4)

        // Time gates.
        for t in gateTimes().reversed() {
            line(HorizonPoint(-gw, 0, t), HorizonPoint(-gw, roofY, t), .white, opacity: 0.22)
            line(HorizonPoint(-gw, roofY, t), HorizonPoint(gw, roofY, t), pal.high, opacity: 0.85)
            line(HorizonPoint(gw, 0, t), HorizonPoint(gw, roofY, t), .white, opacity: 0.22)
        }

        drawZoneRibsAndGates()

        line(HorizonPoint(gw, roofY, 0), HorizonPoint(gw, roofY, tMax), pal.high, width: 1.5, opacity: 0.95)
        drawTargetRail(x: gw, opacity: 0.5)

        // The curtain under the road, far to near.
        let steps = roadSteps(to: roadEnd)
        for i in stride(from: steps.count - 2, through: 0, by: -1) {
            let a = steps[i]
            let b = steps[i + 1]
            guard let va = snap.value(at: a), let vb = snap.value(at: b) else { continue }
            let ya = height(va)
            let yb = height(vb)
            let isLow = (ya + yb) / 2 < 0
            let color = isLow ? pal.low : pal.mint
            let alpha = isLow ? 0.30 : (a >= 0 ? 0.11 : 0.14)
            fill([HorizonPoint(0, ya, a), HorizonPoint(0, yb, b), HorizonPoint(0, 0, b), HorizonPoint(0, 0, a)], color, opacity: alpha)
        }

        drawMealBand(roadEnd: roadEnd)

        // The loop's other predictions.
        for alt in snap.alts {
            var points: [HorizonPoint] = []
            if let now = snap.current { points.append(HorizonPoint(0, height(now), 0)) }
            for sample in alt.samples where sample.t <= tMax {
                points.append(HorizonPoint(0, height(sample.v), sample.t))
            }
            ctx.stroke(polyline(points), with: .color(alt.color.opacity(0.8)), lineWidth: CGFloat(1.4 * lineScale))
        }

        // Drop lines at the gates.
        for t in gateTimes() where t <= roadEnd {
            if let v = snap.value(at: t), v > snap.low {
                line(HorizonPoint(0, 0, t), HorizonPoint(0, height(v), t), pal.mint, width: 1.3, opacity: 0.6, dash: [2, 3])
            }
        }

        drawLowCrossings(roadEnd: roadEnd)

        // The road itself, far to near.
        for i in stride(from: steps.count - 2, through: 0, by: -1) {
            let a = steps[i]
            let b = steps[i + 1]
            guard let va = snap.value(at: a), let vb = snap.value(at: b) else { continue }
            let ya = height(va)
            let yb = height(vb)
            let isLow = (ya + yb) / 2 < 0
            let depth = cam.cameraSpace(HorizonPoint(0, ya, a)).z
            let quad = [HorizonPoint(-rw, ya, a), HorizonPoint(rw, ya, a), HorizonPoint(rw, yb, b), HorizonPoint(-rw, yb, b)]
            if a >= 0 {
                fill(quad, isLow ? pal.low : pal.mint, opacity: isLow ? 0.9 : 0.30 + 0.5 * fog(depth))
            } else {
                fill(quad, pal.mint, opacity: max(0.12, min(1.0, (depth - 8) / 40)))
            }
        }
        for side in [-1.0, 1.0] {
            var edge: [HorizonPoint] = []
            for t in steps where t >= 0 {
                if let v = snap.value(at: t) { edge.append(HorizonPoint(side * rw, height(v), t)) }
            }
            ctx.stroke(polyline(edge), with: .color(pal.mint.opacity(0.9)), lineWidth: CGFloat(1.1 * lineScale))
        }

        drawRoadChevrons(roadEnd: roadEnd)
        drawMarks()
        if showLabels { drawLabels() }
        drawLanding()

        // An active override or temp target tints the edges of the view.
        if let active {
            let edge: CGFloat = 54
            ctx.fill(Path(CGRect(x: 0, y: 0, width: edge, height: h)), with: .linearGradient(Gradient(colors: [active.color.opacity(0.42), active.color.opacity(0)]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: edge, y: 0)))
            ctx.fill(Path(CGRect(x: w - Double(edge), y: 0, width: Double(edge), height: h)), with: .linearGradient(Gradient(colors: [active.color.opacity(0.42), active.color.opacity(0)]), startPoint: CGPoint(x: w, y: 0), endPoint: CGPoint(x: w - Double(edge), y: 0)))
        }

        drawMarker(active: active)
    }

    // MARK: - Parts

    private func gateTimes() -> [Double] {
        [15.0, 30, 60, 90, 120, 180].filter { $0 <= tMax }
    }

    /// Five-minute steps from the back of the tunnel to the end of the road.
    private func roadSteps(to roadEnd: Double) -> [Double] {
        var out: [Double] = []
        var t = tPast
        while t < roadEnd {
            out.append(t)
            t += 5
        }
        out.append(roadEnd)
        return out
    }

    /// Hatching on a rule zone's floor; chevrons toward the gate for a meal countdown.
    private func drawZoneFloorMarks() {
        for zone in snap.zones where !zone.due {
            let a = max(zone.t0, tPast)
            let b = min(zone.t1, tMax)
            if b <= a { continue }
            if zone.isRule {
                var t = a
                while t < b - 0.5 {
                    line(HorizonPoint(-gw, 0.02, t), HorizonPoint(gw, 0.02, min(b, t + 6)), zone.color, width: 1.4, opacity: 0.75)
                    t += 5
                }
            } else {
                let spots: [Double] = [2, 4, 6, 8, 10, 12.5, 15, 18, 21, 25, 30, 36, 44, 54]
                var index = 0
                for t in spots where t > a && t < b - 0.8 {
                    let d = 0.8 + t * 0.035
                    let pts = [HorizonPoint(-gw * 0.5, 0.03, t - d), HorizonPoint(0, 0.03, t + d), HorizonPoint(gw * 0.5, 0.03, t - d)]
                    if let p0 = cam.project(pts[0]), let p1 = cam.project(pts[1]), let p2 = cam.project(pts[2]) {
                        var path = Path()
                        path.move(to: p0.point)
                        path.addLine(to: p1.point)
                        path.addLine(to: p2.point)
                        let width = max(1.0, min(3.4, 150.0 / p1.depth)) * lineScale
                        ctx.stroke(path, with: .color(zone.color.opacity(0.95 * pulse(index, step: 0.16))), style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round))
                    }
                    index += 1
                }
            }
        }
    }

    /// The target as a dashed rail along a wall, stepping where a temp target starts and ends.
    private func drawTargetRail(x: Double, opacity: Double) {
        var breaks: [Double] = [0, tMax]
        for zone in snap.zones where zone.kind == .tempTarget {
            breaks.append(min(max(zone.t0, 0), tMax))
            breaks.append(min(max(zone.t1, 0), tMax))
        }
        let sorted = Array(Set(breaks)).sorted()
        if sorted.count < 2 { return }
        for i in 0 ..< sorted.count - 1 {
            let a = sorted[i]
            let b = sorted[i + 1]
            if b <= a { continue }
            let mid = (a + b) / 2
            guard let target = snap.targetValue(at: mid) else { continue }
            let zone = snap.zones.last(where: { $0.kind == .tempTarget && $0.t0 <= mid && mid < $0.t1 })
            let y = height(target)
            line(HorizonPoint(x, y, a), HorizonPoint(x, y, b), zone?.color ?? pal.mint, width: zone != nil ? 1.8 : 1.0, opacity: min(1.0, opacity * (zone != nil ? 2.4 : 1.0)), dash: [3, 5])
        }
        for t in sorted.dropFirst().dropLast() {
            guard let before = snap.targetValue(at: t - 0.01), let after = snap.targetValue(at: t + 0.01) else { continue }
            if abs(before - after) < 0.5 { continue }
            let zone = snap.zones.last(where: { $0.kind == .tempTarget && abs($0.t0 - t) < 0.02 || $0.kind == .tempTarget && abs($0.t1 - t) < 0.02 })
            line(HorizonPoint(x, height(before), t), HorizonPoint(x, height(after), t), zone?.color ?? pal.mint, width: 1.8, opacity: min(1.0, opacity * 2.4))
        }
    }

    /// Ribs every 7.5 minutes through a rule zone, lit rails along it, and a gate where it starts and ends.
    private func drawZoneRibsAndGates() {
        for zone in snap.zones {
            let a = max(zone.t0, zone.isRule ? tPast : 0)
            let b = min(zone.t1, tMax)
            if zone.isRule {
                var ribs: [Double] = []
                var t = (a / 7.5).rounded(.down) * 7.5 + 7.5
                while t < b - 2 {
                    ribs.append(t)
                    t += 7.5
                }
                for rib in ribs.reversed() {
                    frame(at: rib, zone.color, width: 1.3, opacity: 0.8)
                }
                if b > a {
                    let e = 0.7
                    for x in [-gw + e, gw - e] {
                        line(HorizonPoint(x, roofY - e, a), HorizonPoint(x, roofY - e, b), zone.color, width: 1.8)
                        line(HorizonPoint(x, e * 0.4, a), HorizonPoint(x, e * 0.4, b), zone.color, width: 1.8)
                    }
                    fill([HorizonPoint(gw, 0, a), HorizonPoint(gw, roofY, a), HorizonPoint(gw, roofY, b), HorizonPoint(gw, 0, b)], zone.color, opacity: 0.07)
                }
            } else if !zone.due, b > 0 {
                // Runway dots along both edges up to the meal's gate.
                var index = 0
                var t = 2.0
                while t <= b {
                    for x in [-gw, gw] {
                        if let p = cam.project(HorizonPoint(x, 0.5, t)) {
                            let r = min(3.4, max(1.3, 70.0 / p.depth))
                            let rect = CGRect(x: p.point.x - CGFloat(r), y: p.point.y - CGFloat(r), width: CGFloat(2 * r), height: CGFloat(2 * r))
                            ctx.fill(Path(ellipseIn: rect), with: .color(zone.color.opacity(pulse(index, step: 0.13))))
                        }
                    }
                    index += 1
                    t += 2
                }
            }
            for edge in [zone.t0, zone.t1] where edge > 0 && edge <= tMax {
                if zone.isRule {
                    frame(at: edge, zone.color, width: 6.0, opacity: 0.28)
                    frame(at: edge, zone.color, width: 2.6, opacity: 1.0)
                } else if zone.due {
                    frame(at: edge, zone.color, width: 7.0, opacity: 0.3)
                    frame(at: edge, zone.color, width: 3.2, opacity: 1.0)
                } else if edge == zone.t1 {
                    frame(at: edge, zone.color, width: 5.0, opacity: 0.22)
                    frame(at: edge, zone.color, width: 2.4, opacity: 1.0, dash: [7, 4])
                }
            }
        }
    }

    /// The meal countdown: an orange band under the road from the marker to the gate.
    private func drawMealBand(roadEnd: Double) {
        for zone in snap.zones where zone.kind == .meal && !zone.due {
            let a = max(zone.t0, 0)
            let b = min(zone.t1, roadEnd)
            if b <= a { continue }
            let count = max(2, Int(b - a))
            var top: [HorizonPoint] = []
            for i in 0 ... count {
                let t = a + (b - a) * Double(i) / Double(count)
                if let v = snap.value(at: t) { top.append(HorizonPoint(0, height(v), t)) }
            }
            if top.count < 2 { continue }
            fill(top + [HorizonPoint(0, 0, b), HorizonPoint(0, 0, a)], zone.color, opacity: 0.36)
            fill(top + [HorizonPoint(0, roofY, b), HorizonPoint(0, roofY, a)], zone.color, opacity: 0.12)
        }
    }

    /// Where the road goes under the floor: a red ring on the floor there.
    private func drawLowCrossings(roadEnd: Double) {
        var t = 1.0
        var previous = snap.value(at: 0)
        while t < roadEnd {
            let value = snap.value(at: t)
            if let previous, let value, (previous - snap.low) * (value - snap.low) < 0 {
                if let p = cam.project(HorizonPoint(0, 0, t)) {
                    let k = CGFloat(min(1.5, 70.0 / p.depth))
                    let soft = CGRect(x: p.point.x - 15 * k, y: p.point.y - 5 * k, width: 30 * k, height: 10 * k)
                    let softPath = Path(ellipseIn: soft)
                    ctx.drawLayer { layer in
                        layer.addFilter(.blur(radius: 5))
                        layer.fill(softPath, with: .color(pal.low.opacity(0.45)))
                    }
                    let ring = CGRect(x: p.point.x - 11 * k, y: p.point.y - 3.6 * k, width: 22 * k, height: 7.2 * k)
                    ctx.stroke(Path(ellipseIn: ring), with: .color(pal.low), lineWidth: 1.5)
                }
            }
            previous = value
            t += 1
        }
    }

    private func drawRoadChevrons(roadEnd: Double) {
        let spots: [Double] = [8, 15, 23, 32, 42, 54, 68, 84, 104, 128]
        for (index, t) in spots.enumerated() {
            let d = 2.2 + t * 0.03
            if t + d > roadEnd { continue }
            guard let back = snap.value(at: t - d), let front = snap.value(at: t + d) else { continue }
            let pts = [HorizonPoint(-rw * 0.62, height(back), t - d), HorizonPoint(0, height(front), t + d), HorizonPoint(rw * 0.62, height(back), t - d)]
            guard let p0 = cam.project(pts[0]), let p1 = cam.project(pts[1]), let p2 = cam.project(pts[2]) else { continue }
            var path = Path()
            path.move(to: p0.point)
            path.addLine(to: p1.point)
            path.addLine(to: p2.point)
            let width = max(0.8, min(2.4, 110.0 / p1.depth)) * lineScale
            ctx.stroke(path, with: .color(pal.text.opacity(0.8 * pulse(index))), style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round))
        }
    }

    /// Boluses and carbs given on the stretch behind the marker: a pin on the road with its amount.
    private func drawMarks() {
        for mark in snap.marks {
            guard let v = snap.value(at: mark.t), let p = cam.project(HorizonPoint(0, height(v) + 0.5, mark.t)) else { continue }
            let color = mark.kind == .bolus ? pal.insulin : pal.carb
            var stem = Path()
            stem.move(to: p.point)
            stem.addLine(to: CGPoint(x: p.point.x, y: p.point.y - 22))
            ctx.stroke(stem, with: .color(color), lineWidth: 1.3)
            ctx.fill(Path(ellipseIn: CGRect(x: p.point.x - 3.4, y: p.point.y - 3.4, width: 6.8, height: 6.8)), with: .color(color))
            if showLabels, !mark.text.isEmpty {
                tag(mark.text, at: CGPoint(x: p.point.x - 14, y: p.point.y - 31), size: 10, fill: pal.flag, stroke: color, ink: pal.text)
            }
        }
    }

    private func drawLabels() {
        let h = Double(size.height)
        var taken: [Double] = []
        // Zone signs first: they take the room they need beside the near wall.
        for zone in snap.zones {
            for (edge, isEnd) in [(zone.t0, false), (zone.t1, true)] where edge > 0 && edge <= tMax {
                if zone.kind == .meal, !isEnd { continue }
                guard let p = cam.project(HorizonPoint(gw + 2.5, 0, edge)) else { continue }
                let size = CGFloat(max(9, min(10.5, 8 + 200.0 / p.depth)))
                let words: String
                switch zone.kind {
                case .meal: words = zone.due ? "EAT NOW" : "EAT " + clockText(edge) + " · " + zone.label.uppercased()
                case .overrideRule: words = (isEnd ? "ENDS " : "STARTS ") + clockText(edge)
                case .tempTarget: words = (isEnd ? "ENDS " : "STARTS ") + clockText(edge)
                }
                let y = min(Double(p.point.y), h - 16)
                tag(words, at: CGPoint(x: p.point.x + 2, y: CGFloat(y)), size: size, fill: zone.color, stroke: nil, ink: .black, weight: .bold)
                taken.append(y)
            }
        }
        let scale: [(Double, String)] = [(15, "+15"), (30, "+30"), (60, "+1 H"), (120, "+2 H"), (180, "+3 H")]
        for (t, words) in scale where t <= tMax {
            guard let p = cam.project(HorizonPoint(gw + 2.5, 0, t)) else { continue }
            let y = Double(p.point.y)
            if y > h - 12 { continue }
            if taken.contains(where: { abs($0 - y) < 15 }) { continue }
            let size = CGFloat(max(8.5, min(12, 8 + 260.0 / p.depth)))
            text(words, at: CGPoint(x: p.point.x + 3, y: p.point.y), size: size, color: pal.dim)
            taken.append(y)
        }
        if let roof = cam.project(HorizonPoint(gw, roofY, 0)) {
            text(unitText(snap.high), at: CGPoint(x: roof.point.x - 6, y: roof.point.y - 8), size: 11, weight: .medium, color: pal.high, anchor: .trailing)
        }
        if let floor = cam.project(HorizonPoint(gw, 0, -6)), Double(floor.point.y) < h - 22 {
            text(unitText(snap.low), at: CGPoint(x: floor.point.x - 6, y: floor.point.y + 9), size: 11, weight: .medium, color: pal.low, anchor: .trailing)
        }
        if let rule = snap.zones.last(where: { $0.kind == .tempTarget && $0.t0 <= 6 && $0.t1 > 0 }), let target = rule.target {
            let at = max(8, min(rule.t1 - 8, 44))
            if let p = cam.project(HorizonPoint(gw, height(target), at)) {
                text(unitText(target), at: CGPoint(x: p.point.x, y: p.point.y - 9), size: 11.5, weight: .bold, color: rule.color, anchor: .center)
            }
        } else if let target = snap.target, let p = cam.project(HorizonPoint(gw, height(target), 0)), Double(p.point.y) < h - 24 {
            text(unitText(target), at: CGPoint(x: p.point.x - 6, y: p.point.y - 7), size: 10, color: pal.mint, anchor: .trailing)
        }
    }

    /// Where the prediction lands: a marker above the road's end with the value and the time.
    private func drawLanding() {
        guard let land = snap.landing else { return }
        let y = height(land.v)
        guard let p = cam.project(HorizonPoint(0, y, land.t)), let q = cam.project(HorizonPoint(0, y + ky * 52, land.t)) else { return }
        var stem = Path()
        stem.move(to: p.point)
        stem.addLine(to: q.point)
        ctx.stroke(stem, with: .color(pal.text.opacity(0.8)), lineWidth: 1.2)
        var diamond = Path()
        diamond.move(to: CGPoint(x: p.point.x, y: p.point.y - 5))
        diamond.addLine(to: CGPoint(x: p.point.x + 5, y: p.point.y))
        diamond.addLine(to: CGPoint(x: p.point.x, y: p.point.y + 5))
        diamond.addLine(to: CGPoint(x: p.point.x - 5, y: p.point.y))
        diamond.closeSubpath()
        ctx.fill(diamond, with: .color(pal.text))
        if showLabels {
            let words = "LANDS " + unitText(land.v) + " · " + clockText(land.t)
            let resolved = ctx.resolve(Text(words).font(HorizonFont.mono(10, .medium)).foregroundColor(pal.text))
            let width = resolved.measure(in: CGSize(width: 300, height: 40)).width
            let x = min(q.point.x + 7, size.width - width - 4)
            ctx.draw(resolved, at: CGPoint(x: x, y: q.point.y), anchor: .leading)
        }
    }

    /// The marker at now: a ring on the road and the arrow, or the Garage car.
    private func drawMarker(active: HorizonSnapshot.Zone?) {
        guard let now = snap.current else { return }
        let ahead = snap.value(at: 6) ?? now
        guard let p0 = cam.project(HorizonPoint(0, height(now) + 1.2, 0)), let p1 = cam.project(HorizonPoint(0, height(ahead) + 1.2, 6)) else { return }
        let angle = atan2(Double(p1.point.y - p0.point.y), Double(p1.point.x - p0.point.x))
        let k = CGFloat(min(1.6, 95.0 / p0.depth))
        let center = p0.point
        let breathe = phase == 0 ? 1.0 : 1.0 + 0.08 * sin(phase * 2 * Double.pi / 2.4)
        let ringColor = active?.color ?? pal.mint
        let ringW = 22 * k * CGFloat(breathe)
        let ringH = 8 * k * CGFloat(breathe)
        ctx.stroke(Path(ellipseIn: CGRect(x: center.x - ringW, y: center.y + 2 - ringH, width: 2 * ringW, height: 2 * ringH)), with: .color(ringColor.opacity(0.6)), lineWidth: 1.5)
        if let active {
            let inner = Path(ellipseIn: CGRect(x: center.x - 19 * k, y: center.y + 2 - 7 * k, width: 38 * k, height: 14 * k))
            ctx.fill(inner, with: .color(active.color.opacity(0.28)))
            ctx.stroke(inner, with: .color(active.color), lineWidth: 2.2)
        }
        if let sprite {
            let width = 78 * k
            let heightPx = width / max(spriteAspect, 0.2)
            let rect = CGRect(x: center.x - width * 0.5, y: center.y + 6 * k - heightPx, width: width, height: heightPx)
            ctx.draw(sprite, in: rect)
            let blink = phase == 0 ? true : Int(phase * 2) % 2 == 0
            if hazard, blink {
                drawTailGlow(rect: rect, color: Color(horizon: 0xFFB020))
            } else if braking {
                drawTailGlow(rect: rect, color: Color(horizon: 0xFF2A20))
            }
        } else {
            let ca = CGFloat(cos(angle))
            let sa = CGFloat(sin(angle))
            func turned(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: center.x + (x * ca - y * sa) * k, y: center.y + (x * sa + y * ca) * k)
            }
            var arrow = Path()
            arrow.move(to: turned(15, 0))
            arrow.addLine(to: turned(-10, -10))
            arrow.addLine(to: turned(-4, 0))
            arrow.addLine(to: turned(-10, 10))
            arrow.closeSubpath()
            ctx.fill(arrow, with: .color(pal.puck))
            ctx.stroke(arrow, with: .color(pal.ground), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }

    /// A soft glow over each rear corner of the car's picture.
    private func drawTailGlow(rect: CGRect, color: Color) {
        for fx in [0.16, 0.62] {
            let c = CGPoint(x: rect.minX + rect.width * CGFloat(fx), y: rect.minY + rect.height * 0.56)
            let r = rect.width * 0.11
            let glow = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.6, width: 2 * r, height: 1.2 * r))
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: 4))
                layer.fill(glow, with: .color(color.opacity(0.9)))
            }
        }
    }
}
