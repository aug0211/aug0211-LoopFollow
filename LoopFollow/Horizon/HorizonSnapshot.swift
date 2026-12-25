// LoopFollow
// HorizonSnapshot.swift

import Foundation
import SwiftUI

/// Everything the tunnel draws, read from the chart model the Classic Home uses, so both Homes
/// always show the same data. Times are minutes from now (past is negative), glucose is mg/dL.
struct HorizonSnapshot {
    struct Sample {
        let t: Double
        let v: Double
    }

    struct Zone {
        enum Kind {
            case overrideRule
            case tempTarget
            case meal
        }

        let kind: Kind
        let t0: Double
        let t1: Double
        /// The glucose target inside a temp target; nil for the others.
        let target: Double?
        let label: String
        let color: Color
        /// A meal reminder that has rung.
        let due: Bool

        var isRule: Bool { kind != .meal }
    }

    struct Mark {
        enum Kind {
            case bolus
            case carbs
        }

        let kind: Kind
        let t: Double
        let text: String
    }

    struct Alt {
        let color: Color
        let name: String
        let samples: [Sample]
    }

    /// Readings up to now, oldest first.
    var past: [Sample] = []
    /// The loop's prediction from now on, soonest first; empty when there is none.
    var plan: [Sample] = []
    var alts: [Alt] = []
    var low: Double = 70
    var high: Double = 180
    /// The profile's target now; nil when the profile has none.
    var target: Double?
    var zones: [Zone] = []
    var marks: [Mark] = []
    var lookAhead: Double = 180
    var lookBack: Double = 30
    /// The tunnel stands at a past time: the road ahead is the loop's path as it was then.
    var rewind = false

    /// The name of the line of readings that followed a past time.
    static let actualName = "ACTUAL"

    /// The newest reading.
    var current: Double? { past.last?.v }

    /// Where the drawn road ends: the end of the prediction, never past the look-ahead.
    var roadEnd: Double {
        guard let last = plan.last else { return 0 }
        return min(last.t, lookAhead)
    }

    /// Where the prediction lands, when it reaches at least 20 minutes out.
    var landing: Sample? {
        guard let last = plan.last, last.t >= 20 else { return nil }
        if last.t <= lookAhead { return last }
        guard let v = value(at: lookAhead) else { return nil }
        return Sample(t: lookAhead, v: v)
    }

    /// Glucose on the road at a time: readings behind, the prediction ahead.
    func value(at t: Double) -> Double? {
        if t <= 0 {
            return HorizonSnapshot.interpolate(past, t)
        }
        if plan.isEmpty { return nil }
        if let first = plan.first, t < first.t {
            // Between now and the first predicted point: from the newest reading.
            guard let now = current else { return first.v }
            let f = first.t > 0 ? t / first.t : 1
            return now + (first.v - now) * f
        }
        return HorizonSnapshot.interpolate(plan, t)
    }

    /// The target a time falls under: a temp target's while one runs, else the profile's.
    func targetValue(at t: Double) -> Double? {
        for zone in zones.reversed() where zone.kind == .tempTarget {
            if let target = zone.target, zone.t0 <= t, t < zone.t1 { return target }
        }
        return target
    }

    /// The override or temp target running now, the latest one that started.
    var activeRule: Zone? {
        zones.last(where: { $0.isRule && $0.t0 <= 0 && $0.t1 > 0 })
    }

    static func interpolate(_ samples: [Sample], _ t: Double) -> Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if t <= first.t { return first.v }
        if t >= last.t { return last.v }
        var lo = 0
        var hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = samples[lo]
        let b = samples[hi]
        let span = b.t - a.t
        if span <= 0 { return a.v }
        return a.v + (b.v - a.v) * (t - a.t) / span
    }
}

/// What the tunnel needs to stand at a past time: the forecast the loop made on that reading,
/// and the real now, up to which the readings that followed are known.
struct HorizonHistory {
    /// The loop's curves by name: `main` for Loop; `ZT`, `IOB`, `COB` and `UAM` for OpenAPS and Trio.
    var curves: [String: [HorizonSnapshot.Sample]] = [:]
    var liveNow: Date

    /// The forecast stored for the loop cycle that ran on the reading at `date`.
    static func stored(at date: Date, liveNow: Date) -> HorizonHistory {
        var history = HorizonHistory(liveNow: liveNow)
        guard let forecast = DeviceStatusHistory.shared.cycle(forReadingAt: date)?.forecast else { return history }
        let step = DeviceStatusHistorySample.Forecast.step
        for (name, values) in forecast.curves {
            var samples: [HorizonSnapshot.Sample] = []
            for (index, value) in values.enumerated() {
                let t = (forecast.start + Double(index) * step - date.timeIntervalSince1970) / 60
                samples.append(HorizonSnapshot.Sample(t: t, v: Double(value)))
            }
            history.curves[name] = samples
        }
        return history
    }
}

extension HorizonSnapshot {
    /// Reads the chart model. `rearMinutes` of history are kept for the rear view; the tunnel
    /// itself shows `lookBack`. With a `history`, `now` is a past time: the road ahead is the
    /// loop's path as it was then, with what happened after as a line of its own.
    static func make(
        model: BGChartModel,
        meal: MealCountdown?,
        mealDue: Bool,
        mealColor: Color,
        now: Date,
        lookAhead: Double,
        rearMinutes: Double = 180,
        history: HorizonHistory? = nil
    ) -> HorizonSnapshot {
        var snap = HorizonSnapshot()
        snap.lookAhead = lookAhead
        snap.rewind = history != nil
        snap.low = model.lowLine
        snap.high = max(model.highLine, model.lowLine + 20)

        func minutes(_ date: Date) -> Double { date.timeIntervalSince(now) / 60 }

        // Readings.
        var past: [Sample] = []
        for point in model.bg {
            let t = minutes(point.date)
            if t < -rearMinutes - 10 || t > 0.5 { continue }
            past.append(Sample(t: min(t, 0), v: point.value))
        }
        past.sort { $0.t < $1.t }
        // The newest reading holds up to now, while it is fresh, so the marker sits at now.
        if let last = past.last, last.t < 0, last.t > -12 {
            past.append(Sample(t: 0, v: last.v))
        }
        snap.past = past

        // The loop's prediction and its alternatives.
        func future(_ points: [BGChartModel.BGPoint]) -> [Sample] {
            var out: [Sample] = []
            for point in points {
                let t = minutes(point.date)
                if t <= 0 || t > lookAhead + 30 { continue }
                out.append(Sample(t: t, v: point.value))
            }
            out.sort { $0.t < $1.t }
            return out
        }
        let palette = HorizonPalette.day
        let colors: [(String, Color)] = [("IOB", palette.insulin), ("COB", palette.carb), ("UAM", palette.uam), ("ZT", palette.zt)]
        if let history {
            func then(_ name: String) -> [Sample] {
                (history.curves[name] ?? []).filter { $0.t > 0 && $0.t <= lookAhead + 30 }
            }
            snap.plan = then(DeviceStatusHistorySample.Forecast.loopCurve)
            for (name, color) in colors {
                let samples = then(name)
                if samples.count >= 2 {
                    snap.alts.append(Alt(color: color, name: name, samples: samples))
                }
            }
        } else {
            snap.plan = future(model.prediction)
            let live: [String: [BGChartModel.BGPoint]] = [
                "IOB": model.iobPrediction,
                "COB": model.cobPrediction,
                "UAM": model.uamPrediction,
                "ZT": model.ztPrediction,
            ]
            for (name, color) in colors {
                let samples = future(live[name] ?? [])
                if samples.count >= 2 {
                    snap.alts.append(Alt(color: color, name: name, samples: samples))
                }
            }
        }
        // Without a main prediction the first alternative is the road, so there is always one
        // when the loop predicts anything.
        if snap.plan.isEmpty, let first = snap.alts.first {
            snap.plan = first.samples
        }
        if let history {
            // What happened after the time shown, up to the real now.
            var actual: [Sample] = []
            for point in model.bg where point.date > now && point.date <= history.liveNow {
                let t = minutes(point.date)
                if t > lookAhead + 30 { continue }
                actual.append(Sample(t: t, v: point.value))
            }
            actual.sort { $0.t < $1.t }
            if snap.plan.isEmpty {
                // No forecast was stored for this reading: the road is what happened.
                snap.plan = actual
            } else if actual.count >= 2 {
                snap.alts.append(Alt(color: palette.text, name: HorizonSnapshot.actualName, samples: actual))
            }
        }

        // The profile's target now.
        var target: Double?
        for corner in model.profileTarget where corner.date <= now {
            target = (corner.low + corner.high) / 2
        }
        if target == nil, let first = model.profileTarget.first {
            target = (first.low + first.high) / 2
        }
        snap.target = target

        // Overrides and temp targets that touch the visible stretch.
        var zones: [Zone] = []
        for band in model.overrides {
            let t0 = minutes(band.start)
            let t1 = minutes(band.end)
            if t1 <= -snap.lookBack || t0 >= lookAhead || t1 <= t0 { continue }
            zones.append(Zone(kind: .overrideRule, t0: t0, t1: t1, target: nil, label: band.label, color: model.overrideColor, due: false))
        }
        for band in model.tempTargets {
            let t0 = minutes(band.start)
            let t1 = minutes(band.end)
            if t1 <= -snap.lookBack || t0 >= lookAhead || t1 <= t0 { continue }
            let center = (band.yBottom + band.yTop) / 2
            zones.append(Zone(kind: .tempTarget, t0: t0, t1: t1, target: center, label: band.label, color: model.tempTargetColor, due: false))
        }
        zones.sort { $0.t0 < $1.t0 }

        // The meal reminder: from now to when it rings.
        if let meal {
            let t1 = minutes(meal.dueAt)
            let carbs = MealReminder.shownCarbs(meal.carbs)
            let label = carbs > 0 ? "\(carbs) g" : "Meal"
            if mealDue || t1 <= 0 {
                zones.append(Zone(kind: .meal, t0: 0, t1: 0.5, target: nil, label: label, color: mealColor, due: true))
            } else {
                zones.append(Zone(kind: .meal, t0: 0, t1: t1, target: nil, label: label, color: mealColor, due: false))
            }
        }
        snap.zones = zones

        // Boluses and carbs on the stretch of road behind the marker.
        var marks: [Mark] = []
        for point in model.boluses + model.smbs {
            let t = minutes(point.date)
            if t < -snap.lookBack || t > 0 { continue }
            marks.append(Mark(kind: .bolus, t: t, text: point.label))
        }
        for point in model.carbs {
            let t = minutes(point.date)
            if t < -snap.lookBack || t > 0 { continue }
            marks.append(Mark(kind: .carbs, t: t, text: point.label))
        }
        snap.marks = marks
        return snap
    }
}
