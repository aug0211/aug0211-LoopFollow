// LoopFollow
// HorizonSceneView.swift

import SwiftUI

/// Keeps the scene's data between frames: it is rebuilt when the chart's data changes, and a
/// few times a minute so the road keeps sliding toward now.
@MainActor
final class HorizonSnapshotCache: ObservableObject {
    private var key = ""
    private var snapshot = HorizonSnapshot()

    /// With `rewind`, the scene at that past time; `now` stays the real now.
    func snapshot(model: BGChartModel, meal: MealCountdown?, mealDue: Bool, mealColor: Color, now: Date, lookAhead: Double, rewind: Date? = nil) -> HorizonSnapshot {
        let bucket = Int(now.timeIntervalSince1970 / 15)
        let stand = rewind.map { String(Int($0.timeIntervalSince1970)) } ?? "live"
        let newKey = "\(model.generation)|\(bucket)|\(meal?.id ?? "")|\(mealDue)|\(Int(lookAhead))|\(model.bg.count)|\(model.prediction.count)|\(stand)"
        if newKey != key {
            key = newKey
            if let rewind {
                let history = HorizonHistory.stored(at: rewind, liveNow: now)
                snapshot = HorizonSnapshot.make(model: model, meal: nil, mealDue: false, mealColor: mealColor, now: rewind, lookAhead: lookAhead, history: history)
            } else {
                snapshot = HorizonSnapshot.make(model: model, meal: meal, mealDue: mealDue, mealColor: mealColor, now: now, lookAhead: lookAhead)
            }
        }
        return snapshot
    }
}

enum HorizonFormat {
    /// mg/dL into the unit the app shows.
    static func glucose(_ mgdl: Double) -> String {
        Localizer.toDisplayUnits(String(Int(mgdl.rounded())))
    }

    private static let clock12: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "h:mm"
        return df
    }()

    private static let clock24: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    static func clock(_ date: Date) -> String {
        (dateTimeUtils.is24Hour() ? clock24 : clock12).string(from: date)
    }
}

/// The tunnel. Draws from the same chart model as the Classic Home.
struct HorizonSceneView: View {
    @ObservedObject var model: BGChartModel
    var palette: HorizonPalette = .day
    var showLabels: Bool = true
    var centerYFraction: Double = 0.6
    /// A past time to stand at; nil for now.
    var rewind: Date?

    @ObservedObject private var center = MealReminderCenter.shared
    @ObservedObject private var motion = HorizonSettings.motion
    @ObservedObject private var lookAhead = HorizonSettings.lookAhead
    @ObservedObject private var carOnRoad = HorizonSettings.carOnRoad
    @ObservedObject private var spriteVersion = HorizonSettings.spriteVersion
    @StateObject private var cache = HorizonSnapshotCache()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let moving = motion.value && !reduceMotion && scenePhase == .active
        TimelineView(.periodic(from: Date(), by: moving ? 1.0 / 15.0 : 15.0)) { timeline in
            scene(at: timeline.date, moving: moving)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    private func scene(at date: Date, moving: Bool) -> some View {
        let snapshot = cache.snapshot(
            model: model,
            meal: center.countdown,
            mealDue: center.countdownDue,
            mealColor: palette.meal,
            now: date,
            lookAhead: Double(lookAhead.value),
            rewind: rewind
        )
        let stand = rewind ?? date
        let car = carOnRoad.value ? GarageSprite.shared.sprite(version: spriteVersion.value) : nil
        let phase = moving ? date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600) : 0
        let pal = palette
        let labels = showLabels
        let yFraction = centerYFraction
        return Canvas { context, size in
            guard let current = snapshot.current, size.width > 40, size.height > 40 else {
                let words = Text("Waiting for readings").font(HorizonFont.mono(12)).foregroundColor(pal.dim)
                context.draw(words, at: CGPoint(x: size.width / 2, y: size.height / 2), anchor: .center)
                return
            }
            let ky = HorizonRenderer.roofHeight / max(snapshot.high - snapshot.low, 20)
            let markerY = min(max((current - snapshot.low) * ky, -25), 130)
            let camera = HorizonCamera.chase(markerHeight: markerY, width: Double(size.width), height: Double(size.height), centerYFraction: yFraction)
            let fiveAgo = snapshot.value(at: -5) ?? current
            let lowAhead = current < snapshot.low || snapshot.plan.contains(where: { $0.t <= 45 && $0.v < snapshot.low })
            let renderer = HorizonRenderer(
                ctx: context,
                size: size,
                cam: camera,
                snap: snapshot,
                pal: pal,
                phase: phase,
                sprite: car?.image,
                spriteAspect: car?.aspect ?? 1.6,
                braking: current - fiveAgo <= -4,
                hazard: lowAhead,
                showLabels: labels,
                lineScale: Double(size.width) / 390,
                unitText: { HorizonFormat.glucose($0) },
                clockText: { HorizonFormat.clock(stand.addingTimeInterval($0 * 60)) }
            )
            renderer.draw()
        }
    }

    /// The scene in words, for VoiceOver.
    private var accessibilitySummary: String {
        var parts: [String] = ["Glucose road"]
        if let last = model.bg.last {
            parts.append("now \(HorizonFormat.glucose(last.value))")
        }
        if let land = model.prediction.last {
            parts.append("predicted \(HorizonFormat.glucose(land.value)) at \(HorizonFormat.clock(land.date))")
        }
        if let meal = center.countdown, !center.countdownDue {
            parts.append("meal reminder at \(HorizonFormat.clock(meal.dueAt))")
        }
        return parts.joined(separator: ", ")
    }
}

/// The last three hours, small, in the corner: the rear view.
struct HorizonRearView: View {
    @ObservedObject var model: BGChartModel
    var palette: HorizonPalette = .day
    var minutes: Double = 180
    /// The strip's right edge; nil for now.
    var end: Date?
    /// A time to mark on the strip.
    var selected: Date?
    var hourMarks = false

    var body: some View {
        let pal = palette
        let span = minutes
        let edge = end
        let mark = selected
        let hours = hourMarks
        TimelineView(.periodic(from: Date(), by: 30)) { timeline in
            let now = edge ?? timeline.date
            Canvas { context, size in
                var points: [(t: Double, v: Double)] = []
                for point in model.bg {
                    let t = point.date.timeIntervalSince(now) / 60
                    if t >= -span, t <= 0.5 { points.append((t, point.value)) }
                }
                if points.count < 2 {
                    if hours {
                        let words = Text("No readings here").font(HorizonFont.mono(10)).foregroundColor(pal.dim)
                        context.draw(words, at: CGPoint(x: size.width / 2, y: size.height / 2), anchor: .center)
                    }
                    return
                }
                points.sort { $0.t < $1.t }
                let low = model.lowLine
                let high = model.highLine
                var bottom = low - 20
                var top = high + 30
                for point in points {
                    bottom = min(bottom, point.v - 8)
                    top = max(top, point.v + 8)
                }
                let w = Double(size.width)
                let h = Double(size.height)
                func x(_ t: Double) -> CGFloat { CGFloat((t + span) / span * w) }
                func y(_ v: Double) -> CGFloat { CGFloat(h - (v - bottom) / (top - bottom) * h) }

                // Whole hours, with their clock times.
                if hours {
                    var tick = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
                    while tick.timeIntervalSince(now) / 60 >= -span {
                        let tx = x(tick.timeIntervalSince(now) / 60)
                        var rule = Path()
                        rule.move(to: CGPoint(x: tx, y: 0))
                        rule.addLine(to: CGPoint(x: tx, y: size.height))
                        context.stroke(rule, with: .color(pal.rule.opacity(0.9)), lineWidth: 0.6)
                        let words = Text(HorizonFormat.clock(tick)).font(HorizonFont.mono(8)).foregroundColor(pal.dim)
                        if tx + 30 < size.width {
                            context.draw(words, at: CGPoint(x: tx + 3, y: 1), anchor: .topLeading)
                        }
                        tick = tick.addingTimeInterval(-3600)
                    }
                }

                // Overrides and temp targets as shaded stretches.
                for (bands, color) in [(model.overrides, model.overrideColor), (model.tempTargets, model.tempTargetColor)] {
                    for band in bands {
                        let t0 = max(band.start.timeIntervalSince(now) / 60, -span)
                        let t1 = min(band.end.timeIntervalSince(now) / 60, 0)
                        if t1 <= t0 { continue }
                        let rect = CGRect(x: x(t0), y: 0, width: x(t1) - x(t0), height: size.height)
                        context.fill(Path(rect), with: .color(color.opacity(0.28)))
                    }
                }
                for (value, color) in [(low, pal.low), (high, pal.high)] {
                    var rule = Path()
                    rule.move(to: CGPoint(x: 0, y: y(value)))
                    rule.addLine(to: CGPoint(x: size.width, y: y(value)))
                    context.stroke(rule, with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
                }
                var line = Path()
                line.move(to: CGPoint(x: x(points[0].t), y: y(points[0].v)))
                for point in points.dropFirst() {
                    line.addLine(to: CGPoint(x: x(point.t), y: y(point.v)))
                }
                context.stroke(line, with: .color(pal.mint), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

                // Boluses and carbs as ticks along the bottom.
                for (marks, color) in [(model.boluses + model.smbs, pal.insulin), (model.carbs, pal.carb)] {
                    for mark in marks {
                        let t = mark.date.timeIntervalSince(now) / 60
                        if t < -span || t > 0 { continue }
                        let rect = CGRect(x: x(t) - 1, y: size.height - 6, width: 2, height: 6)
                        context.fill(Path(rect), with: .color(color))
                    }
                }
                if let mark {
                    // The time looked at: a line down the strip and a dot on its reading.
                    let t = mark.timeIntervalSince(now) / 60
                    if t >= -span, t <= 0.5 {
                        var rule = Path()
                        rule.move(to: CGPoint(x: x(t), y: 0))
                        rule.addLine(to: CGPoint(x: x(t), y: size.height))
                        context.stroke(rule, with: .color(pal.text), lineWidth: 1.5)
                        if let near = points.min(by: { abs($0.t - t) < abs($1.t - t) }), abs(near.t - t) <= 3 {
                            let dot = CGRect(x: x(near.t) - 4, y: y(near.v) - 4, width: 8, height: 8)
                            context.fill(Path(ellipseIn: dot), with: .color(pal.text))
                        }
                    }
                } else if let last = points.last {
                    let dot = CGRect(x: x(last.t) - 2.5, y: y(last.v) - 2.5, width: 5, height: 5)
                    context.fill(Path(ellipseIn: dot), with: .color(pal.text))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
