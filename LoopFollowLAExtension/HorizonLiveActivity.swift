// LoopFollow
// HorizonLiveActivity.swift

import SwiftUI
import WidgetKit

// The Horizon style of the lock screen card: the Standard card, with the road of the Horizon
// Home in the graph's place. Everything else on the card is Standard's own, so its states
// (Not Looping, the renewal overlay, a stale card, the CGM line, the override strip, the meal
// countdown) are the same views.
//
// The card is sent the readings and one eventual glucose, not the loop's whole prediction. So
// the road here is the last three hours, receding behind the marker, and ahead of the marker
// only a dashed line that points at the eventual value.

/// The road in the graph's place. Where the card leaves it too little height, the graph.
struct HorizonRoadRow: View {
    let snapshot: GlucoseSnapshot
    /// The meal reminder counting down.
    var meal: MealCountdown?

    var body: some View {
        let height = StandardMetrics.graphHeight(snapshot)
        if height >= HorizonRoad.leastHeight {
            HorizonRoad(snapshot: snapshot, readings: HorizonRoad.history(for: snapshot), meal: meal)
                .frame(maxWidth: .infinity)
                .frame(height: height)
        } else {
            StandardGraphRow(snapshot: snapshot)
        }
    }
}

struct HorizonRoad: View {
    let snapshot: GlucoseSnapshot
    let readings: [LARecentReadings.Reading]
    var meal: MealCountdown?

    /// In one color, and on a card tinted with the BG color, the road is white.
    @Environment(\.laMonochrome) private var monochrome
    @Environment(\.laActivityStale) private var stale

    /// Under this the road is too flat to read.
    static let leastHeight: CGFloat = 26

    /// Saved readings plus the one on screen, oldest first, saving the one on screen as the
    /// Standard graph does, so the history keeps filling in while LF Hub sends the updates.
    static func history(for s: GlucoseSnapshot) -> [LARecentReadings.Reading] {
        let current = LARecentReadings.Reading(date: s.updatedAt.timeIntervalSince1970, mgdl: s.glucose)
        let saved = LARecentReadings.load()
        let all = LARecentReadings.combine(saved, [current])
        if all != saved {
            LARecentReadings.merge([current])
        }
        return all
    }

    var body: some View {
        GeometryReader { geo in
            scene(HorizonRoadPlan(snapshot: snapshot, readings: readings, meal: meal, size: geo.size))
        }
        .opacity(stale ? 0.5 : 1)
        .accessibilityHidden(true)
    }

    private func scene(_ plan: HorizonRoadPlan) -> some View {
        let plain = monochrome || LAAppGroupSettings.cardColor()
        let road = plain ? Color.white : HorizonRoadColors.mint
        return ZStack(alignment: .topLeading) {
            corridor(plan, plain: plain)
            surface(plan, plain: plain, road: road)
            ahead(plan)
            marker(plan, ring: road)
            ForEach(plan.labels) { label in
                Text(label.text)
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(label.bright ? 0.95 : 0.55))
                    .fixedSize()
                    .position(label.point)
            }
        }
    }

    /// The stretches ahead, the low and high lines, and the hour posts.
    private func corridor(_ plan: HorizonRoadPlan, plain: Bool) -> some View {
        let low = plain ? Color.white : HorizonRoadColors.low
        let high = plain ? Color.white : HorizonRoadColors.high
        let dash = StrokeStyle(lineWidth: 0.8, dash: [4, 4])
        return ZStack {
            if let zone = plan.zone {
                zone.fill(plan.zoneColor.opacity(plain ? 0.2 : 0.3))
            }
            if let mealZone = plan.mealZone {
                mealZone.fill(MealCountdownLA.orange.opacity(0.3))
            }
            plan.lowRail.stroke(low.opacity(plain ? 0.45 : 0.75), style: dash)
            plan.highRail.stroke(high.opacity(plain ? 0.45 : 0.75), style: dash)
            plan.posts.stroke(Color.white.opacity(0.3), lineWidth: 0.6)
        }
    }

    /// The road and the curtain under it.
    private func surface(_ plan: HorizonRoadPlan, plain: Bool, road: Color) -> some View {
        let low = plain ? Color.white : HorizonRoadColors.low
        let high = plain ? Color.white : HorizonRoadColors.high
        let fade = LinearGradient(colors: [road.opacity(0.05), road.opacity(0.26)], startPoint: .leading, endPoint: .trailing)
        return ZStack {
            plan.curtain.fill(fade)
            plan.roadInRange.fill(road)
            plan.roadLow.fill(low)
            plan.roadHigh.fill(high)
        }
    }

    /// The dashed line toward the eventual glucose, and the meal reminder's gate.
    private func ahead(_ plan: HorizonRoadPlan) -> some View {
        ZStack {
            plan.stub.stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [5, 5]))
            if let gate = plan.mealGate {
                gate.stroke(MealCountdownLA.orange, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
        }
    }

    /// The marker at now: a ring on the road and an arrow in it, pointing the way the road goes.
    private func marker(_ plan: HorizonRoadPlan, ring: Color) -> some View {
        let size = plan.markerSize
        return ZStack {
            Circle()
                .fill(Color.black.opacity(0.6))
                .frame(width: size, height: size)
                .position(plan.marker)
            Circle()
                .stroke(ring, lineWidth: 1.6)
                .frame(width: size, height: size)
                .position(plan.marker)
            plan.arrow.fill(Color.white)
        }
    }
}

/// The Horizon Home's colors, as far as the road uses them.
private enum HorizonRoadColors {
    static let mint = Color(red: 111.0 / 255, green: 240.0 / 255, blue: 208.0 / 255)
    static let low = Color(red: 1, green: 90.0 / 255, blue: 106.0 / 255)
    static let high = Color(red: 245.0 / 255, green: 184.0 / 255, blue: 61.0 / 255)
    /// An override's stretch of road, the color of the card's override strip.
    static let overrideZone = Color.purple
    /// A temp target's stretch.
    static let tempTargetZone = Color.green
}

/// Every shape of the road, worked out once for a size.
private struct HorizonRoadPlan {
    struct Tag: Identifiable {
        let id: Int
        let text: String
        let point: CGPoint
        let bright: Bool
    }

    private struct Sample {
        let t: Double
        let v: Double
    }

    var lowRail = Path()
    var highRail = Path()
    var posts = Path()
    var curtain = Path()
    var roadInRange = Path()
    var roadLow = Path()
    var roadHigh = Path()
    var stub = Path()
    var arrow = Path()
    var zone: Path?
    var zoneColor = Color.clear
    var mealZone: Path?
    var mealGate: Path?
    var marker = CGPoint.zero
    var markerSize: CGFloat = 10
    var labels: [Tag] = []

    init(snapshot: GlucoseSnapshot, readings: [LARecentReadings.Reading], meal: MealCountdown?, size: CGSize) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 20, h > 10, w.isFinite, h.isFinite else { return }

        // The readings, as minutes before the newest.
        let end = readings.last?.date ?? snapshot.updatedAt.timeIntervalSince1970
        var samples: [Sample] = []
        for reading in readings {
            let t = (reading.date - end) / 60
            if t >= -HorizonRoadGeometry.window, t <= 0 {
                samples.append(Sample(t: t, v: reading.mgdl))
            }
        }
        if samples.isEmpty {
            samples = [Sample(t: 0, v: snapshot.glucose)]
        }
        let current = samples[samples.count - 1].v

        let thresholds = LAAppGroupSettings.thresholdsMgdl()
        var values = samples.map(\.v)
        if let projected = snapshot.projected { values.append(projected) }
        let geo = HorizonRoadGeometry(width: w, height: h, low: thresholds.low, high: thresholds.high, values: values)
        let edge = geo.edgeMinutes
        let far = -HorizonRoadGeometry.window - 60
        let roomy = h >= 44

        // The low and high lines, from the distance to the right edge.
        lowRail.move(to: geo.point(far, thresholds.low))
        lowRail.addLine(to: geo.point(edge, thresholds.low))
        highRail.move(to: geo.point(far, thresholds.high))
        highRail.addLine(to: geo.point(edge, thresholds.high))

        // A post at each hour behind.
        for hour in 1 ... 3 {
            let t = -60.0 * Double(hour)
            posts.move(to: geo.point(t, thresholds.low))
            posts.addLine(to: geo.point(t, thresholds.high))
            if roomy {
                let top = geo.point(t, thresholds.high)
                labels.append(Tag(id: hour, text: "\(hour)h", point: CGPoint(x: top.x + 8, y: top.y + 6), bright: false))
            }
        }

        // The road, thicker the nearer it is, and the curtain from it down to the low line.
        let mmol = snapshot.unit == .mmol
        var index = 0
        while index + 1 < samples.count {
            let a = samples[index]
            let b = samples[index + 1]
            index += 1
            if b.t - a.t > 12 { continue }
            let pa = geo.point(a.t, a.v)
            let pb = geo.point(b.t, b.v)
            let ha = CGFloat(0.5 + 1.3 * geo.scale(a.t))
            let hb = CGFloat(0.5 + 1.3 * geo.scale(b.t))
            var quad = Path()
            quad.move(to: CGPoint(x: pa.x, y: pa.y - ha))
            quad.addLine(to: CGPoint(x: pb.x, y: pb.y - hb))
            quad.addLine(to: CGPoint(x: pb.x, y: pb.y + hb))
            quad.addLine(to: CGPoint(x: pa.x, y: pa.y + ha))
            quad.closeSubpath()
            switch GlucoseBand.of((a.v + b.v) / 2, low: thresholds.low, high: thresholds.high, mmol: mmol) {
            case .low: roadLow.addPath(quad)
            case .high: roadHigh.addPath(quad)
            case .inRange: roadInRange.addPath(quad)
            }
            curtain.move(to: pa)
            curtain.addLine(to: pb)
            curtain.addLine(to: geo.point(b.t, thresholds.low))
            curtain.addLine(to: geo.point(a.t, thresholds.low))
            curtain.closeSubpath()
        }

        marker = geo.point(0, current)
        markerSize = CGFloat(min(max(h * 0.2, 7), 11))

        // Ahead: a dashed line that points at the eventual glucose.
        if let projected = snapshot.projected {
            let target = min(max(geo.y(edge, projected), 3), h - 3)
            stub.move(to: CGPoint(x: marker.x + markerSize / 2 + 2, y: marker.y))
            stub.addLine(to: CGPoint(x: w, y: target))
            if roomy {
                let above = target > 14
                labels.append(Tag(
                    id: 10,
                    text: "\u{2192} " + LAFormat.projected(snapshot),
                    point: CGPoint(x: w - 17, y: above ? target - 7 : target + 8),
                    bright: true
                ))
            }
        }

        // An override or a temp target tints the road ahead.
        let now = Date().timeIntervalSince1970
        let overrideOn = snapshot.override != nil && (snapshot.overrideEndAt.map { $0 > now } ?? true)
        let tempTargetOn = snapshot.tempTargetMgdl != nil && (snapshot.tempTargetEndAt.map { $0 > now } ?? false)
        if overrideOn || tempTargetOn {
            zone = HorizonRoadPlan.stretch(geo, from: 0, to: edge, low: thresholds.low, high: thresholds.high)
            zoneColor = overrideOn ? HorizonRoadColors.overrideZone : HorizonRoadColors.tempTargetZone
        }

        // The meal reminder: an orange stretch from now to its gate, where it rings.
        if let meal {
            let minutes = meal.dueAt.timeIntervalSince1970 - now
            let t = min(max(minutes / 60, 1.5), edge)
            mealZone = HorizonRoadPlan.stretch(geo, from: 0, to: t, low: thresholds.low, high: thresholds.high)
            var gate = Path()
            gate.move(to: geo.point(t, thresholds.low))
            gate.addLine(to: geo.point(t, thresholds.high))
            mealGate = gate
        }

        // The arrow in the marker, pointing along the road.
        let r = markerSize * 0.28
        arrow.move(to: CGPoint(x: marker.x - r * 0.8, y: marker.y - r))
        arrow.addLine(to: CGPoint(x: marker.x + r * 1.1, y: marker.y))
        arrow.addLine(to: CGPoint(x: marker.x - r * 0.8, y: marker.y + r))
        arrow.closeSubpath()
    }

    /// The stretch of the corridor between two times, from the low line to the high line.
    private static func stretch(_ geo: HorizonRoadGeometry, from a: Double, to b: Double, low: Double, high: Double) -> Path {
        var path = Path()
        path.move(to: geo.point(a, high))
        path.addLine(to: geo.point(b, high))
        path.addLine(to: geo.point(b, low))
        path.addLine(to: geo.point(a, low))
        path.closeSubpath()
        return path
    }
}
