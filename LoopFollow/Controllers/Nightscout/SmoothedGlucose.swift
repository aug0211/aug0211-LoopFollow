// LoopFollow
// SmoothedGlucose.swift

// Fork-only: Trio's smoothed glucose. With its smoothing on, Trio uploads the value it doses from as
// an entry's sgv, the raw CGM reading as rawSgv, and sgvKind saying which one sgv is. sgv is the
// reading everywhere: the number, delta, graph, alarms, statistics, Live Activity and watch. The raw
// reading is a secondary value: the Raw BG row, a faint line on the graph and the reading's details.
// Entries without these fields (an older Trio, another uploader) are raw. Dexcom Share carries one
// value only, so a Share reading's raw value is unknown, never its sgv: the Urgent Low rule must know
// when it cannot check the raw reading. BGData.swift, DeviceStatus*.swift, AlarmTask.swift,
// InfoType.swift, RetroSnapshot.swift, BGDisplayView.swift and the chart only call in here.

import Foundation
import SwiftUI

/// What the latest Trio devicestatus says about smoothing: openaps.smoothGlucose, nil when the
/// document does not say, when Trio uploaded that devicestatus (nil when its time is unreadable), and
/// when this app read it. Kept across launches, so a launch while Nightscout is down still knows.
struct SmoothingReport: Codable, Equatable {
    let smoothGlucose: Bool?
    let at: Date?
    var receivedAt = Date()
}

enum SmoothedGlucose {
    static let smoothedKind = "smoothed"
    static let rawKind = "raw"

    /// How far back a reading marked smoothed still says smoothing is on, without a devicestatus saying so.
    static let recentWindow: TimeInterval = 30 * 60
    /// How long a devicestatus that said Trio smooths still counts, while no newer one says otherwise.
    static let reportLifetime: TimeInterval = 24 * 3600
    /// Entries this close to a Trio entry of the same value are copies of it.
    static let copySeconds: TimeInterval = 30

    // MARK: Readings

    /// A Nightscout entry's raw reading and kind, as LF Hub reads them: an entry without them is raw,
    /// its raw reading its sgv, and its kind stays unknown (nil), since while Trio smooths it may be a
    /// Dexcom bridge's copy of Share's smoothed value (knownRawSgv). A smoothed entry without its raw
    /// reading leaves it unknown (nil).
    static func normalized(_ reading: ShareGlucoseData) -> ShareGlucoseData {
        var r = reading
        if r.sgvKind == smoothedKind { return r }
        if r.sgvKind == nil {
            if let raw = r.rawSgv, raw != r.sgv {
                r.sgvKind = smoothedKind
            } else {
                r.rawSgv = r.sgv
            }
        } else if r.rawSgv == nil {
            r.rawSgv = r.sgv
        }
        return r
    }

    /// Nightscout's entries normalized, without another uploader's copies of Trio's (an untagged entry
    /// with the value of a tagged one within 30 seconds, as a Dexcom bridge writes Share's copy). LF
    /// Hub's are as the hub wrote them: it drops the copies, and its Dexcom Share readings carry no raw
    /// reading.
    static func normalized(_ entries: [ShareGlucoseData], fromHub: Bool) -> [ShareGlucoseData] {
        if fromHub { return entries }
        let readings = entries.map { normalized($0) }
        let tagged = Dictionary(grouping: readings.filter { $0.sgvKind != nil }, by: \.sgv).mapValues { $0.map(\.date) }
        guard !tagged.isEmpty else { return readings }
        return readings.filter { r in
            r.sgvKind != nil || !(tagged[r.sgv] ?? []).contains { abs($0 - r.date) <= copySeconds }
        }
    }

    // MARK: State (main thread)

    /// The latest Trio devicestatus's word on smoothing; nil before one has been read.
    static let report = StorageValue<SmoothingReport?>(key: "trioSmoothingReport", defaultValue: nil)
    /// Trio smooths glucose: the Raw BG row shows the raw reading, and the Urgent Low rule applies.
    static let active = ObservableValue<Bool>(default: false)
    /// Trio smooths glucose and the newest reading's raw value is unknown, as from Dexcom Share. The
    /// Urgent Low rule then checks the smoothed value against a higher limit.
    static let rawUnavailable = ObservableValue<Bool>(default: false)

    /// Smoothing is on: the latest devicestatus says so, or a reading of the last half hour is smoothed.
    /// Either is enough, so a missing or late devicestatus never counts as off while smoothed readings come.
    static func isActive(readings: [ShareGlucoseData], report: SmoothingReport?, now: TimeInterval) -> Bool {
        if let report, report.smoothGlucose == true, now - report.receivedAt.timeIntervalSince1970 <= reportLifetime { return true }
        for reading in readings.reversed() {
            guard reading.date >= now - recentWindow else { break }
            if reading.sgvKind == smoothedKind { return true }
        }
        return false
    }

    /// Reads openaps.smoothGlucose from a devicestatus, a failed loop's included.
    static func note(openaps: [String: AnyObject], createdAt: String?, formatter: ISO8601DateFormatter) {
        let at = createdAt.flatMap { formatter.date(from: $0) ?? fractionalFormatter.date(from: $0) }
        let next = SmoothingReport(smoothGlucose: openaps["smoothGlucose"] as? Bool, at: at)
        DispatchQueue.main.async {
            if SmoothedGlucose.report.value != next { SmoothedGlucose.report.value = next }
            SmoothedGlucose.update(readings: MainViewController.shared?.bgData ?? [])
            SmoothingRemote.shared.check(next) // a pending Smooth Glucose change it confirms
        }
    }

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// After new readings or a devicestatus. Main thread. `readings` oldest first.
    static func update(readings: [ShareGlucoseData], now: TimeInterval = Date().timeIntervalSince1970) {
        let on = isActive(readings: readings, report: report.value, now: now)
        let unavailable = on && readings.last.map { $0.knownRawSgv(smoothing: on) == nil } == true
        if active.value != on {
            active.value = on
            LogManager.shared.log(category: .nightscout, message: "Trio smoothing \(on ? "on" : "off"): the main BG is \(on ? "smoothed" : "raw")")
            // The row goes back to the loop's smoothed BG at the next devicestatus.
            if !on { MainViewController.shared?.infoManager?.clearInfoData(type: .smoothedBG) }
            MainViewController.shared?.infoManager?.refreshName(of: .smoothedBG)
        }
        if !readings.isEmpty { followSmoothing(on) }
        if rawUnavailable.value != unavailable {
            rawUnavailable.value = unavailable
            LogManager.shared.log(category: .nightscout, message: unavailable
                ? "Raw BG unavailable: the newest reading carries only Trio's smoothed value"
                : "Raw BG available again")
        }
        MainViewController.shared?.updateRawBGRow()
    }

    // MARK: Raw BG row

    /// The smoothing state the Raw BG row was last shown or hidden for; nil before the first.
    private static let rowFollows = StorageValue<Bool?>(key: "rawBGRowFollowsSmoothing", defaultValue: nil)

    /// The Raw BG row shows when Trio's smoothing turns on and hides when it turns off. Only then, so
    /// the user's own choice in between stands, across launches too.
    private static func followSmoothing(_ on: Bool) {
        let (items, follows) = followingSmoothing(Storage.shared.infoDisplayItems.value, follows: rowFollows.value, on: on)
        if rowFollows.value != follows { rowFollows.value = follows }
        guard let items else { return }
        Storage.shared.infoDisplayItems.value = items
        LogManager.shared.log(category: .general, message: "Raw BG row \(on ? "shown" : "hidden"): Trio smoothing \(on ? "on" : "off")")
    }

    /// The rows with the Raw BG row shown or hidden for `on`, nil when they stay as they are, and the
    /// state they now follow. Nothing changes while `on` is the state they follow. The first look
    /// without smoothing leaves the row as the user has it: an older Trio's Smoothed BG row.
    static func followingSmoothing(_ items: [InfoDisplayItem], follows: Bool?, on: Bool) -> (items: [InfoDisplayItem]?, follows: Bool?) {
        guard follows != on else { return (nil, follows) }
        if follows == nil, !on { return (nil, on) }
        guard let index = items.firstIndex(where: { $0.type == .smoothedBG }), items[index].isVisible != on else { return (nil, on) }
        var shown = items
        shown[index].isVisible = on
        return (shown, on)
    }

    /// The info row's text for the reading at `index`: its raw value and the change from the reading before.
    static func rawRowText(_ readings: [ShareGlucoseData], at index: Int) -> String {
        let reading = readings[index]
        let smoothing = active.value
        guard let raw = reading.knownRawSgv(smoothing: smoothing) else { return "Unavailable" }
        var text = Localizer.toDisplayUnits(String(raw))
        if index > 0, let previous = readings[index - 1].knownRawSgv(smoothing: smoothing),
           reading.date - readings[index - 1].date <= 15 * 60
        {
            let delta = raw - previous
            text += " (" + (delta < 0 ? "" : "+") + Localizer.toDisplayUnits(String(delta)) + ")"
        }
        return text
    }

    /// The Raw BG row at a scrubbed time: the raw value of the reading there, while Trio smooths or
    /// where that reading is smoothed. Nil otherwise: the row shows the loop's smoothed BG.
    static func rawRowText(at time: TimeInterval, in readings: [ShareGlucoseData]) -> String? {
        guard let index = readings.lastIndex(where: { abs($0.date - time) <= 30 }) else { return nil }
        guard active.value || readings[index].sgvKind == smoothedKind else { return nil }
        return rawRowText(readings, at: index)
    }

    /// The raw reading under a smoothed one, for the graph's details; nil when there is none to show.
    static func shownRaw(at time: TimeInterval, in readings: [ShareGlucoseData]) -> Int? {
        readings.last(where: { abs($0.date - time) <= 30 })?.shownRawSgv
    }

    // MARK: Graph

    struct RawPoint: Identifiable {
        let date: Date
        let value: Double
        /// Points of one run share a segment; a gap or an unsmoothed reading starts the next.
        let segment: Int
        var id: Double { date.timeIntervalSince1970 }
    }

    /// The faint raw line behind the readings, rebuilt with the graph.
    private(set) static var chartPoints: [RawPoint] = []

    /// Keeps the raw readings under smoothed ones, oldest first, in runs.
    static func rebuildChart(from readings: [ShareGlucoseData], show: Bool, clamp: (Int) -> Double) {
        guard show else {
            chartPoints = []
            return
        }
        var points: [RawPoint] = []
        var segment = 0
        var lastDate: TimeInterval?
        for reading in readings {
            guard reading.sgvKind == smoothedKind, let raw = reading.rawSgv else {
                if lastDate != nil { segment += 1 }
                lastDate = nil
                continue
            }
            if let last = lastDate, reading.date - last > 11 * 60 { segment += 1 }
            points.append(RawPoint(date: Date(timeIntervalSince1970: reading.date), value: clamp(raw), segment: segment))
            lastDate = reading.date
        }
        chartPoints = points
    }

    /// Whether the reading nearest `time`, within half a reading, is smoothed: the loop's smoothed BG
    /// line is not drawn there, as the readings already are the smoothed values.
    static func isSmoothed(at time: TimeInterval, in readings: [ShareGlucoseData]) -> Bool {
        var low = 0
        var high = readings.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let reading = readings[mid]
            if abs(reading.date - time) <= 150 { return reading.sgvKind == smoothedKind }
            if reading.date < time { low = mid + 1 } else { high = mid - 1 }
        }
        return false
    }
}

extension ShareGlucoseData {
    /// Fork: this reading with the raw reading and kind of `other`, the same reading as fetched.
    func withRaw(of other: ShareGlucoseData) -> ShareGlucoseData {
        var reading = self
        reading.rawSgv = other.rawSgv
        reading.sgvKind = other.sgvKind
        return reading
    }

    /// Fork: the raw reading the alarms and the Raw BG row may use: while Trio smooths, an untagged
    /// reading's raw value is unknown, since it may be a copy of Share's smoothed value; a reading from
    /// Share has none.
    func knownRawSgv(smoothing: Bool) -> Int? {
        smoothing && sgvKind == nil ? nil : rawSgv
    }

    /// Fork: the raw reading to show under this smoothed one; nil when it is not smoothed, its raw
    /// reading is unknown, or it equals the smoothed value.
    var shownRawSgv: Int? {
        guard sgvKind == SmoothedGlucose.smoothedKind, let raw = rawSgv, raw != sgv else { return nil }
        return raw
    }
}

extension InfoManager {
    /// Fork: a row's name again from its type, for the row whose name changes (Smoothed BG, Raw BG).
    /// A row keeps the name it was made with, so it is made again.
    func refreshName(of type: InfoType) {
        let row = tableData[type.rawValue]
        guard row.name != type.name else { return }
        tableData[type.rawValue] = InfoData(id: row.id, name: type.name, value: row.value, numericValue: row.numericValue)
    }
}

extension MainViewController {
    /// Fork: the Smoothed BG row reads Raw BG while Trio smooths: the newest reading's raw value and change.
    func updateRawBGRow() {
        infoManager?.refreshName(of: .smoothedBG)
        guard SmoothedGlucose.active.value, !bgData.isEmpty else { return }
        infoManager?.updateInfoData(type: .smoothedBG, value: SmoothedGlucose.rawRowText(bgData, at: bgData.count - 1))
    }
}

/// Fork: under the BG while Trio smooths and the newest reading has no raw value (it came from
/// Dexcom Share): the Urgent Low rule checks the smoothed value against a higher limit meanwhile.
struct RawBGUnavailableNote: View {
    @ObservedObject private var unavailable = SmoothedGlucose.rawUnavailable
    @ObservedObject private var alarms = Storage.shared.alarms

    var body: some View {
        if unavailable.value {
            VStack(spacing: 0) {
                Text("Raw BG unavailable")
                    .font(.system(size: 17, weight: .semibold))
                if alarms.value.contains(where: { $0.type == .low && $0.isEnabled && $0.useRawBG == true }) {
                    Text("Urgent Low uses smoothed BG with a higher limit")
                        .font(.system(size: 13))
                }
            }
            .foregroundColor(.orange)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Fork: the raw reading under a smoothed one, greyed, under the scrubbed BG.
struct RawBGSecondaryLine: View {
    let date: Date

    var body: some View {
        if let raw = SmoothedGlucose.shownRaw(at: date.timeIntervalSince1970, in: MainViewController.shared?.bgData ?? []) {
            Text("Raw \(Localizer.toDisplayUnits(String(raw)))")
                .font(.system(size: 15))
                .foregroundColor(.secondary)
        }
    }
}
