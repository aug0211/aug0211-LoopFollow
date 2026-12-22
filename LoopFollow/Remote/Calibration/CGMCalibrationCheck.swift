// LoopFollow
// CGMCalibrationCheck.swift

// Fork-only: whether now is a good time to calibrate the CGM. Trio accepts every calibration that
// passes its own checks, so LoopFollow warns first when glucose is not steady: the CGM reads fluid
// under the skin and lags blood by 10 to 15 minutes, so any movement makes the finger stick and the
// CGM disagree even when the sensor is accurate. The thresholds are fixed.

import Foundation
import HealthKit

// MARK: - Inputs recorded as the data comes in

/// What the checks read that LoopFollow does not otherwise keep: the latest loop's insulin activity,
/// ISF and forecast, and the carbs eaten, without fat/protein equivalents. Set and read on the main queue.
final class CGMCalibrationInputs {
    static let shared = CGMCalibrationInputs()
    private init() {}

    struct Loop: Equatable {
        /// When Trio made the determination.
        let at: Date
        /// openaps.iob.activity, U per minute.
        let activity: Double?
        /// openaps.suggested.ISF as uploaded (mg/dL per U, or mmol/L per U from some builds).
        let isf: Double?
        /// The forecast Trio uses (UAM, else COB, else IOB), mg/dL every 5 minutes from `at`.
        let forecastName: String?
        let forecast: [Double]
    }

    struct Carb: Equatable {
        let at: Date
        let grams: Double
    }

    private(set) var loop: Loop?
    private(set) var carbs: [Carb] = []
    /// Nightscout "Exercise" treatments, as start and end, without the overrides Trio uploads as such.
    private(set) var exercise: [(start: Date, end: Date)] = []

    /// DeviceStatusOpenAPS: the openaps record of the latest devicestatus. One without a
    /// determination leaves the last one, which ages out of the checks after 15 minutes.
    func recordLoop(_ record: [String: AnyObject], formatter: ISO8601DateFormatter) {
        if let latest = Self.loop(from: record, date: formatter.date(from:)) { loop = latest }
    }

    /// The loop in a devicestatus' openaps record; nil without a determination.
    static func loop(from record: [String: AnyObject], date: (String) -> Date?) -> Loop? {
        guard let determination = record["suggested"] as? [String: AnyObject] ?? record["enacted"] as? [String: AnyObject],
              let stamp = determination["deliverAt"] as? String ?? determination["timestamp"] as? String,
              let at = date(stamp)
        else { return nil }
        let activity = Self.number((record["iob"] as? [String: AnyObject])?["activity"])
        let isf = Self.number(determination["ISF"]).flatMap { $0 > 0 ? $0 : nil }
        var forecastName: String?
        var forecast: [Double] = []
        if let predBGs = determination["predBGs"] as? [String: AnyObject] {
            for name in ["UAM", "COB", "IOB"] {
                let values = (predBGs[name] as? [Any])?.compactMap { Self.number($0 as AnyObject) } ?? []
                if !values.isEmpty {
                    forecastName = name
                    forecast = values
                    break
                }
            }
        }
        return Loop(at: at, activity: activity, isf: isf, forecastName: forecastName, forecast: forecast)
    }

    /// Treatments: the carb entries of the latest download. Trio uploads fat/protein equivalents as
    /// Carb Correction entries with an fpuID and no fat or protein, dated over the hours after the
    /// meal; their slow effect shows in the CGM trend and Trio's forecast, so they are left out.
    func recordCarbs(_ entries: [[String: AnyObject]]) {
        carbs = Self.carbs(from: entries)
    }

    static func carbs(from entries: [[String: AnyObject]]) -> [Carb] {
        entries.compactMap { entry in
            guard let date = NightscoutUtils.treatmentDate(from: entry),
                  let grams = Self.number(entry["carbs"]), grams > 0
            else { return nil }
            let fpuID = (entry["fpuID"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let fat = Self.number(entry["fat"]) ?? 0
            let protein = Self.number(entry["protein"]) ?? 0
            if !fpuID.isEmpty, fat == 0, protein == 0 { return nil }
            return Carb(at: date, grams: grams)
        }
    }

    /// Treatments: the "Exercise" entries among the overrides of the latest download. Trio uploads
    /// every override as one ("Post Low", "High FPU"), so an override of Trio's is left out: the
    /// checks go by its name, as a preset.
    func recordExercise(_ entries: [[String: AnyObject]]) {
        exercise = Self.exercise(from: entries)
    }

    static func exercise(from entries: [[String: AnyObject]]) -> [(start: Date, end: Date)] {
        entries.compactMap { entry -> (start: Date, end: Date)? in
            guard entry["eventType"] as? String == "Exercise",
                  !["Trio", "iAPS"].contains(entry["enteredBy"] as? String ?? ""),
                  let start = NightscoutUtils.treatmentDate(from: entry)
            else { return nil }
            let minutes = Self.number(entry["duration"]) ?? 0
            return (start: start, end: start.addingTimeInterval(minutes * 60))
        }
    }

    func exerciseRunning(at now: Date) -> Bool {
        exercise.contains { $0.start <= now && now < $0.end }
    }

    private static func number(_ value: AnyObject?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }
}

// MARK: - The checks

struct CGMCalibrationCheck {
    struct Reading: Equatable {
        let at: Date
        let mgdl: Double
        let direction: String?
    }

    struct Preset: Equatable {
        /// "Override" or "Temp target".
        let kind: String
        let name: String
        let start: Date
    }

    /// CGM readings, oldest first.
    var readings: [Reading]
    var loop: CGMCalibrationInputs.Loop?
    var carbs: [CGMCalibrationInputs.Carb]
    /// The overrides and temp targets running now.
    var presets: [Preset]
    var sensorStart: Date?
    /// The profile's ISF now, mg/dL per U, to tell the loop's ISF units apart.
    var profileISF: Double?
    var mmol: Bool
    /// The patient's name from LF Hub's settings; empty without LF Hub.
    var patientName: String = ""
    /// A Nightscout "Exercise" treatment is running.
    var exerciseTreatment = false

    // Fixed thresholds.
    static let maxRate = 1.0 // mg/dL per minute, over 15 minutes
    static let jump = 10.0 // mg/dL between readings 5 minutes apart, in 30 minutes
    static let reversal = 5.0 // mg/dL
    static let maxReversals = 2
    static let insulinImpact = 1.0 // mg/dL per minute
    static let loopMaxAge: TimeInterval = 15 * 60
    static let forecastChange = 15.0 // mg/dL in 30 minutes
    static let gapPercent = 0.20
    static let gapBelow100 = 20.0 // mg/dL, for a finger stick below 100
    static let low = 70
    static let high = 250
    static let newSensor: TimeInterval = 24 * 3600
    /// How long an override or temp target must have run. A short one ("Post Low": less insulin after
    /// sugar) moves glucose for all of its time; one on for hours ("Low Need") has settled.
    static let newPreset: TimeInterval = 2 * 3600
    static let maxAge: TimeInterval = 5 * 60
    static let futureTolerance: TimeInterval = 120
    /// A reading this close to a time is the CGM's reading at that time.
    static let nearReading: TimeInterval = 450

    /// The checks as the app's data stands now. Called on the main queue.
    static func current() -> CGMCalibrationCheck {
        let main = MainViewController.shared
        let now = Date()
        let readings = (main?.bgData ?? []).map {
            Reading(at: Date(timeIntervalSince1970: $0.date), mgdl: Double($0.rawSgv ?? $0.sgv), direction: $0.direction) // the sensor's own reading, which a calibration corrects
        }
        var presets: [Preset] = []
        let nowStamp = now.timeIntervalSince1970
        if let override = main?.overrideGraphData.last(where: { $0.date <= nowStamp && ($0.scheduledEndDate ?? .infinity) > nowStamp }) {
            presets.append(Preset(kind: "Override", name: override.reason, start: Date(timeIntervalSince1970: override.date)))
        }
        if let target = main?.tempTargetGraphData.last(where: { $0.date <= nowStamp && $0.endDate > nowStamp }) {
            presets.append(Preset(kind: "Temp target", name: target.reason, start: Date(timeIntervalSince1970: target.date)))
        }
        let sage = Storage.shared.sageInsertTime.value
        return CGMCalibrationCheck(
            readings: readings,
            loop: CGMCalibrationInputs.shared.loop,
            carbs: CGMCalibrationInputs.shared.carbs,
            presets: presets,
            sensorStart: sage > 0 ? Date(timeIntervalSince1970: sage) : nil,
            profileISF: main?.profileManager.currentISF()?.doubleValue(for: .milligramsPerDeciliter),
            mmol: Storage.shared.units.value != "mg/dL",
            patientName: HubClient.shared.patientName.value.trimmingCharacters(in: .whitespacesAndNewlines),
            exerciseTreatment: CGMCalibrationInputs.shared.exerciseRunning(at: now)
        )
    }

    /// Every flag that applies to a finger stick of `glucose` mg/dL taken at `measuredAt`, blocking ones first.
    func flags(glucose: Int, measuredAt: Date, now: Date = Date()) -> [CGMCalibrationFlag] {
        let finger = Double(glucose)
        var flags: [CGMCalibrationFlag] = []

        // j. Finger stick older than 5 minutes (or in the future): Trio and the sensor refuse it.
        let age = now.timeIntervalSince(measuredAt)
        if age > Self.maxAge {
            flags.append(flag("tooOld", "Finger stick too old",
                              "It was taken \(minutes(age)) ago. Trio and the sensor take a calibration only within 5 minutes of the finger stick; take a fresh one.",
                              blocks: true))
        } else if age < -Self.futureTolerance {
            flags.append(flag("tooOld", "Finger-stick time in the future",
                              "Its time is \(minutes(-age)) from now. Set the time the finger stick was taken.",
                              blocks: true))
        }

        let recent = readings.filter { $0.at <= now.addingTimeInterval(60) }
        if let latest = recent.last, now.timeIntervalSince(latest.at) <= 10 * 60 {
            // a. Glucose changing now.
            if let changing = changing(recent, latest: latest) { flags.append(changing) }
            // b. Unstable readings.
            if let unstable = unstable(recent.filter { $0.at >= now.addingTimeInterval(-30 * 60) }) { flags.append(unstable) }
        } else {
            let last = recent.last.map { "The last CGM reading is \(minutes(now.timeIntervalSince($0.at))) old" } ?? "There are no CGM readings"
            flags.append(flag("noReadings", "No recent CGM readings",
                              "\(last), so LoopFollow cannot tell whether glucose is steady."))
        }

        // c. Insulin acting strongly; e. Trio expects glucose to move. Skipped for a loop older than 15 minutes.
        if let loop, now.timeIntervalSince(loop.at) <= Self.loopMaxAge {
            if let activity = loop.activity, let isf = isfMgdl(loop.isf) {
                let impact = activity * isf
                if impact >= Self.insulinImpact {
                    flags.append(flag("insulin", "Insulin acting strongly",
                                      "Insulin is pulling glucose down at about \(amount(impact * 5)) per 5 minutes "
                                          + "(\(String(format: "%.2f", activity * 60)) U/h of insulin activity at an ISF of \(amount(isf)) per unit), so it is about to fall."))
                }
            }
            if loop.forecast.count > 6 {
                let change = loop.forecast[6] - loop.forecast[0]
                if abs(change) >= Self.forecastChange {
                    let curve = loop.forecastName.map { " (\($0))" } ?? ""
                    flags.append(flag("forecast", "Trio expects glucose to move",
                                      "Trio's own forecast\(curve) says glucose will \(change > 0 ? "rise" : "fall") by about \(amount(abs(change))) in the next 30 minutes."))
                }
            }
        }

        // d. Fast carbs eaten recently.
        if let carbs = carbsFlag(now: now) { flags.append(carbs) }

        // f. Exercise.
        for preset in presets where Self.isExercise(preset.name) {
            flags.append(flag("exercise \(preset.kind)", "Exercise",
                              "\(preset.kind) \"\(preset.name)\" is on, since \(preset.start.formatted(date: .omitted, time: .shortened)). Glucose changes faster during and after activity."))
        }

        if exerciseTreatment {
            flags.append(flag("exercise treatment", "Exercise",
                              "An Exercise treatment is running. Glucose changes faster during and after activity."))
        }

        // An override or temp target in its first 2 hours.
        for preset in newPresets(now: now) {
            let name = preset.name.isEmpty ? "" : " \"\(preset.name)\""
            flags.append(flag("preset \(preset.kind)", "\(preset.kind) just started",
                              "\(preset.kind)\(name) began \(minutes(now.timeIntervalSince(preset.start))) ago. Glucose is still settling to it; after 2 hours it usually has."))
        }

        // g. Big CGM vs finger-stick gap.
        if let cgm = readings.filter({ abs($0.at.timeIntervalSince(measuredAt)) <= Self.nearReading })
            .min(by: { abs($0.at.timeIntervalSince(measuredAt)) < abs($1.at.timeIntervalSince(measuredAt)) })
        {
            let gap = abs(cgm.mgdl - finger)
            let percent = gap / finger
            if finger < 100 ? gap > Self.gapBelow100 : percent > Self.gapPercent {
                flags.append(flag("gap", "CGM and finger stick far apart",
                                  "CGM \(amount(cgm.mgdl)) vs finger \(amount(finger)): \(amount(gap)) apart (\(Int((percent * 100).rounded()))%). "
                                      + "Double-check the meter first (clean, dry hands, fresh drop); the sensor may also reject an outlier."))
            }
        }

        // h. Low or high range.
        if glucose < Self.low {
            flags.append(flag("range", "Low finger stick",
                              "\(amount(finger)) is below \(amount(Double(Self.low))). Calibrations are most reliable in the normal range; treat a low first."))
        } else if glucose > Self.high {
            flags.append(flag("range", "High finger stick",
                              "\(amount(finger)) is above \(amount(Double(Self.high))). Calibrations are most reliable in the normal range."))
        }

        // i. New sensor.
        if let start = sensorStart, now >= start, now.timeIntervalSince(start) < Self.newSensor {
            flags.append(flag("newSensor", "New sensor",
                              "The sensor started \(minutes(now.timeIntervalSince(start))) ago. Sensors often settle on their own; calibrate only if readings do not match how \(patientName.isEmpty ? "the patient" : patientName) feels."))
        }

        return flags.filter(\.blocks) + flags.filter { !$0.blocks }
    }

    // MARK: Each check

    private func changing(_ readings: [Reading], latest: Reading) -> CGMCalibrationFlag? {
        let target = latest.at.addingTimeInterval(-15 * 60)
        let earlier = readings
            .filter { $0.at >= latest.at.addingTimeInterval(-20 * 60) && $0.at <= latest.at.addingTimeInterval(-10 * 60) }
            .min { abs($0.at.timeIntervalSince(target)) < abs($1.at.timeIntervalSince(target)) }
        var rate: Double?
        var parts: [String] = []
        if let earlier {
            let span = latest.at.timeIntervalSince(earlier.at) / 60
            let change = latest.mgdl - earlier.mgdl
            rate = change / span
            parts.append("The CGM \(change >= 0 ? "rose" : "fell") \(amount(abs(change))) in \(Int(span.rounded())) minutes, about \(rateText(abs(change / span))) per minute")
        }
        let arrow = Self.arrow(latest.direction)
        if let arrow { parts.append("its trend arrow is \(arrow)") }
        guard abs(rate ?? 0) > Self.maxRate || arrow != nil else { return nil }
        return flag("changing", "Glucose changing",
                    parts.joined(separator: ", and ") + ". The CGM lags blood by 10 to 15 minutes, so the finger stick and CGM disagree during a rise or fall.")
    }

    private func unstable(_ window: [Reading]) -> CGMCalibrationFlag? {
        var biggest: Double = 0
        for (a, b) in zip(window, window.dropFirst()) where b.at.timeIntervalSince(a.at) <= 7.5 * 60 {
            biggest = max(biggest, abs(b.mgdl - a.mgdl))
        }
        let reversals = Self.reversals(window.map(\.mgdl), threshold: Self.reversal)
        var parts: [String] = []
        if biggest >= Self.jump { parts.append("a change of \(amount(biggest)) between readings 5 minutes apart") }
        if reversals >= Self.maxReversals { parts.append("\(reversals) changes of direction of \(amount(Self.reversal)) or more") }
        guard !parts.isEmpty else { return nil }
        return flag("unstable", "Unstable readings",
                    "In the last 30 minutes: " + parts.joined(separator: " and ") + ". That points to noise or a sensor artifact.")
    }

    private func carbsFlag(now: Date) -> CGMCalibrationFlag? {
        let eaten = carbs.filter { $0.at <= now.addingTimeInterval(60) }.map { ($0, max(now.timeIntervalSince($0.at), 0)) }
        let fast = eaten.filter { $0.1 <= 45 * 60 }
        let meal = eaten.filter { $0.1 > 45 * 60 && $0.1 <= 90 * 60 && $0.0.grams >= 15 }
        guard !fast.isEmpty || !meal.isEmpty else { return nil }
        let listed = (fast + meal)
            .sorted { $0.1 < $1.1 }
            .map { "\(Int($0.0.grams.rounded())) g, \(Int(($0.1 / 60).rounded())) minutes ago" }
            .joined(separator: "; ")
        let why = fast.isEmpty
            ? "A meal is still being absorbed quickly."
            : "Carbs are still raising glucose quickly (low treatments rise within 15 to 45 minutes)."
        return flag("carbs", "Carbs eaten recently", "\(listed). \(why)")
    }

    // MARK: Helpers

    /// The loop's ISF in mg/dL per U: as uploaded, or read as mmol/L when that is far closer to the
    /// profile's ISF (an 18-fold difference, against dynamic ISF's two-fold at most).
    func isfMgdl(_ raw: Double?) -> Double? {
        guard let raw, raw > 0 else { return nil }
        let asMmol = raw * GlucoseConversion.mmolToMgDl
        if let profileISF, profileISF > 0 {
            return abs(log(raw / profileISF)) <= abs(log(asMmol / profileISF)) ? raw : asMmol
        }
        return raw < 20 ? asMmol : raw
    }

    /// Direction changes of at least `threshold`: each time glucose, having moved `threshold` one
    /// way, moves `threshold` back from its furthest point.
    static func reversals(_ values: [Double], threshold: Double) -> Int {
        guard var low = values.first else { return 0 }
        var high = low
        var direction = 0
        var extreme = low
        var count = 0
        for value in values.dropFirst() {
            switch direction {
            case 0:
                low = min(low, value)
                high = max(high, value)
                if value - low >= threshold {
                    direction = 1
                    extreme = value
                } else if high - value >= threshold {
                    direction = -1
                    extreme = value
                }
            case 1:
                if value > extreme {
                    extreme = value
                } else if extreme - value >= threshold {
                    count += 1
                    direction = -1
                    extreme = value
                }
            default:
                if value < extreme {
                    extreme = value
                } else if value - extreme >= threshold {
                    count += 1
                    direction = 1
                    extreme = value
                }
            }
        }
        return count
    }

    /// The trend arrow when it is not flat.
    static func arrow(_ direction: String?) -> String? {
        switch direction {
        case "DoubleUp": return "⇈"
        case "SingleUp": return "↑"
        case "FortyFiveUp": return "↗"
        case "FortyFiveDown": return "↘"
        case "SingleDown": return "↓"
        case "DoubleDown": return "⇊"
        case "RATE OUT OF RANGE": return "out of range"
        default: return nil
        }
    }

    private static let exerciseWords: Set<String> = [
        "exercise", "exercising", "activity", "active", "sport", "sports", "workout", "training", "train",
        "practice", "run", "running", "jog", "jogging", "walk", "walking", "hike", "hiking", "bike", "biking", "cycling",
        "swim", "swimming", "gym", "pe", "recess", "play", "playing", "game", "soccer", "football", "basketball",
        "baseball", "softball", "hockey", "tennis", "dance", "dancing", "ski", "skiing", "skate", "skating", "lacrosse",
        "volleyball", "gymnastics", "karate", "martial", "climb", "climbing", "trampoline", "sledding",
    ]
    /// Sport emoji, by their first scalar, so a skin tone or gender still matches.
    private static let exerciseSymbols: Set<Unicode.Scalar> = Set("🏃⚽🏀🏈⚾🥎🎾🏐🏊🚴🚵🏋⛹🤸🏒🏑🥍⛷🏂🧗🥾🤾🏓🏸🥋🛹⛸💪🚶".unicodeScalars)

    /// The overrides and temp targets in their first 2 hours, besides exercise, which counts for as long
    /// as it runs.
    private func newPresets(now: Date) -> [Preset] {
        presets.filter { !Self.isExercise($0.name) && now.timeIntervalSince($0.start) < Self.newPreset }
    }

    /// An override or temp target named for exercise or activity ("Exercise", "Soccer", "🏃 Run"):
    /// Nightscout does not say what a preset is for, so its name decides.
    static func isExercise(_ name: String) -> Bool {
        if name.unicodeScalars.contains(where: { exerciseSymbols.contains($0) }) { return true }
        let words = name.lowercased().split { !$0.isLetter }.map(String.init)
        if words.contains(where: { exerciseWords.contains($0) }) { return true }
        if zip(words, words.dropFirst()).contains(where: { $0 == "work" && $1 == "out" }) { return true }
        return words.contains { $0.hasPrefix("exercis") }
    }

    private func flag(_ id: String, _ title: String, _ detail: String, blocks: Bool = false) -> CGMCalibrationFlag {
        CGMCalibrationFlag(id: id, title: title, detail: detail, blocks: blocks)
    }

    /// "22 mg/dL" or "1.2 mmol/L".
    func amount(_ mgdl: Double) -> String {
        mmol ? String(format: "%.1f mmol/L", mgdl * GlucoseConversion.mgDlToMmolL) : "\(Int(mgdl.rounded())) mg/dL"
    }

    private func rateText(_ mgdlPerMinute: Double) -> String {
        mmol ? String(format: "%.2f mmol/L", mgdlPerMinute * GlucoseConversion.mgDlToMmolL) : String(format: "%.1f mg/dL", mgdlPerMinute)
    }

    /// "12 minutes", "1 minute", "9 hours".
    private func minutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes >= 120 { return "\(minutes / 60) hours" }
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

// MARK: - A good time to calibrate

extension CGMCalibrationCheck {
    struct Opportunity: Equatable {
        let isOpportunity: Bool
        /// The latest reading, mg/dL.
        let glucose: Double?
        let blockers: [String]
    }

    /// Whether now is a good time to take a finger stick and calibrate: every check clear, as LF Hub
    /// checks it (Engine/Alarms/CalibrationOpportunity.Fork.cs). A recent reading within 70-250 mg/dL;
    /// at every reading of the last `steadyMinutes`, the CGM changed no faster than 1 mg/dL per minute
    /// over 15 minutes; a flat trend arrow; no change of 10 mg/dL between readings 5 minutes apart and
    /// fewer than two reversals of 5 mg/dL, over those minutes and the 30 before; a loop at most 15
    /// minutes old, with insulin pulling glucose down at under 1 mg/dL per minute and its forecast
    /// moving less than 15 mg/dL in 30 minutes; no carbs in 45 minutes, nor 15 g or more in 90; no
    /// exercise; no override or temp target in its first 2 hours; a sensor past its first 24 hours;
    /// and no calibration in `quiet`.
    func opportunity(now: Date = Date(), steadyMinutes: Int, quiet: TimeInterval, lastCalibration: Date?) -> Opportunity {
        var blockers: [String] = []
        let recent = self.readings.filter { $0.at <= now.addingTimeInterval(60) }
        guard let latest = recent.last, now.timeIntervalSince(latest.at) <= 10 * 60 else {
            return Opportunity(isOpportunity: false, glucose: nil, blockers: ["no recent CGM reading"])
        }
        let steady = TimeInterval(max(steadyMinutes, 5) * 60)

        if latest.mgdl < Double(Self.low) || latest.mgdl > Double(Self.high) { blockers.append("CGM outside 70-250 mg/dL") }

        // Steady at every reading of the stretch: each one's change over 15 minutes.
        for reading in recent where reading.at >= latest.at.addingTimeInterval(-steady) {
            let target = reading.at.addingTimeInterval(-15 * 60)
            let earlier = recent
                .filter { $0.at >= reading.at.addingTimeInterval(-20 * 60) && $0.at <= reading.at.addingTimeInterval(-10 * 60) }
                .min { abs($0.at.timeIntervalSince(target)) < abs($1.at.timeIntervalSince(target)) }
            guard let earlier else {
                blockers.append("readings missing")
                break
            }
            let rate = (reading.mgdl - earlier.mgdl) / (reading.at.timeIntervalSince(earlier.at) / 60)
            if abs(rate) > Self.maxRate {
                blockers.append("glucose changing")
                break
            }
        }
        if Self.arrow(latest.direction) != nil { blockers.append("trend arrow not flat") }

        // Stable over the stretch and the 30 minutes before it, with no gap.
        let window = recent.filter { $0.at >= latest.at.addingTimeInterval(-steady - 30 * 60) }
        var biggest = 0.0
        for (a, b) in zip(window, window.dropFirst()) {
            let span = b.at.timeIntervalSince(a.at)
            if span > 10 * 60 { blockers.append("readings missing") }
            if span <= 7.5 * 60 { biggest = max(biggest, abs(b.mgdl - a.mgdl)) }
        }
        if window.first.map({ $0.at > latest.at.addingTimeInterval(-steady - 25 * 60) }) ?? true { blockers.append("readings missing") }
        if biggest >= Self.jump || Self.reversals(window.map(\.mgdl), threshold: Self.reversal) >= Self.maxReversals {
            blockers.append("readings unstable")
        }

        // Insulin and the forecast, from a loop recent enough to trust.
        if let loop, now.timeIntervalSince(loop.at) <= Self.loopMaxAge {
            if let activity = loop.activity, let isf = isfMgdl(loop.isf) {
                if activity * isf >= Self.insulinImpact { blockers.append("insulin acting strongly") }
            } else {
                blockers.append("no insulin activity")
            }
            if loop.forecast.count > 6 {
                if abs(loop.forecast[6] - loop.forecast[0]) >= Self.forecastChange { blockers.append("Trio expects glucose to move") }
            } else {
                blockers.append("no forecast")
            }
        } else {
            blockers.append("no recent loop")
        }

        if carbsFlag(now: now) != nil { blockers.append("carbs eaten recently") }
        if exerciseTreatment || presets.contains(where: { Self.isExercise($0.name) }) { blockers.append("exercise") }
        blockers += newPresets(now: now).map { "\($0.kind.lowercased()) in its first 2 hours" }
        if let start = sensorStart, now >= start, now.timeIntervalSince(start) < Self.newSensor { blockers.append("new sensor") }
        if let calibrated = lastCalibration, now.timeIntervalSince(calibrated) < quiet { blockers.append("calibrated recently") }

        var seen = Set<String>()
        let distinct = blockers.filter { seen.insert($0).inserted }
        return Opportunity(isOpportunity: distinct.isEmpty, glucose: latest.mgdl, blockers: distinct)
    }
}
