// LoopFollow
// SensorSwapScreen.swift

// Fork-only: what the CGM Sensors screen says and offers, worked out from the sensors as they are
// known, so that it can be checked without the screen. SensorSwapView.swift shows it. The sensor Trio
// reads besides the one it loops from is the Secondary Sensor, on screen and in Trio's data, as in
// Trio itself: no text for the user says backup.

import Foundation

// MARK: - Words

enum SensorSwapText {
    static let pauseNote = "Looping pauses 5 to 10 minutes after a swap, until the new sensor has given two readings."
    static let swappedNote = "Sensor swapped. Looping pauses 5 to 10 minutes, until the new sensor has given two readings."
    static let unchangedNote = "No change: Trio already looped from this sensor."
    static let oneSensor = "Trio reads one sensor only. Prepare the next sensor in Trio's CGM settings to swap to it from here."
    static let refusesWithoutReading = "Trio refuses the swap when the secondary sensor has no current reading."

    /// "Looping from 8LW6JL"
    static func active(_ transmitter: String) -> String {
        "Looping from \(transmitter)"
    }

    /// "Secondary Sensor: 8L4CWX · 104 at 2:35 PM", "Secondary Sensor: 8L4CWX" without a word on its
    /// reading, or "Secondary Sensor: none".
    static func secondary(_ transmitter: String?, reading: String? = nil) -> String {
        guard let transmitter else { return "Secondary Sensor: none" }
        guard let reading else { return "Secondary Sensor: \(transmitter)" }
        return "Secondary Sensor: \(transmitter) · \(reading)"
    }

    /// "Loop from 8L4CWX instead of 8LW6JL?"
    static func confirmation(target: String, active: String) -> String {
        "Loop from \(target) instead of \(active)?"
    }

    /// "Looping from 8L4CWX. Secondary Sensor: 8LW6JL."
    static func result(_ sensors: SensorSwapReply.Sensors) -> String {
        "Looping from \(sensors.active). Secondary Sensor: \(sensors.secondary ?? "none")."
    }

    /// "25 min", "3 h", "2 days"
    static func age(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 48 { return "\(hours) h" }
        return "\(hours / 24) days"
    }

    /// The time of day, with the date when it is not today's.
    static func time(_ date: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// A reading in mg/dL as the app shows glucose.
    static func glucose(_ mgdl: Int) -> String {
        Localizer.toDisplayUnits(String(mgdl))
    }
}

extension SensorSwapRemote.Outcome {
    /// The result's first line: where Trio loops from after a success, or why nothing changed.
    var headline: String {
        if success, let sensors { return SensorSwapText.result(sensors) }
        return message
    }

    /// The line under it: what the success means, or the sensors as a refusal left them.
    var detail: String? {
        guard let sensors else { return nil }
        guard success else { return SensorSwapText.result(sensors) }
        return sensors.swapped ? SensorSwapText.swappedNote : SensorSwapText.unchangedNote
    }
}

// MARK: - What the screen says and offers

/// The CGM Sensors screen for the sensors as they are known: Trio's reply while it is the newest word,
/// else the latest devicestatus.
struct SensorSwapScreen: Equatable {
    /// The transmitter Trio loops from.
    let active: String
    /// "Looping from 8LW6JL"
    let activeLine: String
    /// "Since 2:36 PM", when Trio says since when.
    let sinceLine: String?
    /// "Secondary Sensor: 8L4CWX · 104 at 2:35 PM", or "Secondary Sensor: none"
    let secondaryLine: String
    /// Whose word this is, and how old.
    let sourceLine: String
    /// "Loop from 8L4CWX"
    let buttonTitle: String
    /// The transmitter a swap would loop from; nil when none can be sent.
    let target: String?
    /// Why no swap can be sent, or what to know before sending one on old news.
    let note: String?
}

extension SensorSwapScreen {
    /// `glucose` shows a reading in mg/dL, `time` a time of day.
    init(_ shown: SensorSwapRemote.Shown, now: Date, glucose: (Int) -> String, time: (Date) -> String) {
        switch shown {
        case let .reply(sensors, at):
            // The reply names the sensors only. Whether the secondary one has a reading is Trio's to check.
            self.init(
                active: sensors.active,
                activeLine: SensorSwapText.active(sensors.active),
                sinceLine: nil,
                secondaryLine: SensorSwapText.secondary(sensors.secondary),
                sourceLine: "As Trio replied at \(time(at)). Its next status adds the secondary sensor's reading.",
                buttonTitle: Self.title(swappingTo: sensors.secondary),
                target: sensors.secondary,
                note: sensors.secondary == nil
                    ? SensorSwapText.oneSensor
                    : "Trio's status has not caught up with its reply yet. " + SensorSwapText.refusesWithoutReading
            )

        case let .status(sensors, at):
            let age = at.map { now.timeIntervalSince($0) }
            let stale = (age ?? 0) > SensorSwapRemote.staleAfter

            var reading: String?
            if sensors.secondary != nil {
                if let value = sensors.secondaryGlucose {
                    reading = sensors.secondaryDate.map { "\(glucose(value)) at \(time($0))" } ?? glucose(value)
                } else {
                    reading = "no current reading"
                }
            }

            let source: String
            if let at, let age {
                source = stale
                    ? "Trio's last status is \(SensorSwapText.age(age)) old (\(time(at))). The sensors may have changed since."
                    : "As of Trio's status at \(time(at))."
            } else {
                source = "As of Trio's latest status."
            }

            let swapTarget: String?
            let swapNote: String?
            if let secondary = sensors.secondary {
                if stale {
                    // An old status says nothing about now. Trio checks the secondary sensor itself, and a
                    // sensor that failed is when the swap is needed most.
                    swapTarget = secondary
                    swapNote = "Trio's status is old, so the secondary sensor's reading is not known. " + SensorSwapText.refusesWithoutReading
                } else if sensors.secondaryReady {
                    swapTarget = secondary
                    swapNote = nil
                } else {
                    swapTarget = nil
                    swapNote = "The sensor on \(secondary) has no current reading, so Trio would refuse the swap."
                }
            } else {
                swapTarget = nil
                swapNote = SensorSwapText.oneSensor
            }

            self.init(
                active: sensors.active,
                activeLine: SensorSwapText.active(sensors.active),
                sinceLine: sensors.activeSince.map { "Since \(time($0))" },
                secondaryLine: SensorSwapText.secondary(sensors.secondary, reading: reading),
                sourceLine: source,
                buttonTitle: Self.title(swappingTo: sensors.secondary),
                target: swapTarget,
                note: swapNote
            )
        }
    }

    private static func title(swappingTo secondary: String?) -> String {
        secondary.map { "Loop from \($0)" } ?? "Swap Sensors"
    }
}
