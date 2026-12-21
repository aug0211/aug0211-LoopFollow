// LoopFollow
// CalibrationOpportunityCondition.swift

// Fork-only: Calibration Opportunity. LF Hub (API 2 and up) checks it while it drives this phone's
// alarms, with the same checks (Engine/Alarms/CalibrationOpportunity.Fork.cs); the app checks it otherwise.

import Foundation
import UserNotifications

/// Fires once glucose has been steady for the alarm's `persistentMinutes` (20 by default) with
/// nothing in the way (`CGMCalibrationCheck.opportunity`), at most once every `threshold` hours
/// (12 by default), and not within that long of a finger stick or calibration.
struct CalibrationOpportunityCondition: AlarmCondition {
    static let type: AlarmType = .calibrationOpportunity
    init() {}

    var firedTitle: String? { CGMCalibrationOpportunity.title }

    func evaluate(alarm: Alarm, data _: AlarmData, now: Date) -> Bool {
        let quiet = CGMCalibrationOpportunity.quiet(alarm)
        if let last = CGMCalibrationOpportunity.lastNotified.value, now.timeIntervalSince1970 - last < quiet { return false }
        let check = CGMCalibrationCheck.current()
        let steady = CGMCalibrationOpportunity.steadyMinutes(alarm)
        let result = check.opportunity(now: now, steadyMinutes: steady, quiet: quiet,
                                       lastFingerStick: CGMCalibrationOpportunity.lastFingerStick(now: now))
        guard result.isOpportunity, let glucose = result.glucose else { return false }
        CGMCalibrationOpportunity.lastNotified.value = now.timeIntervalSince1970
        CGMCalibrationOpportunity.lastBody = CGMCalibrationOpportunity.body(glucose: glucose, steadyMinutes: steady, mmol: check.mmol)
        LogManager.shared.log(category: .alarm, message: "Calibration opportunity at \(Int(glucose)) mg/dL, steady \(steady) min")
        return true
    }
}

enum CGMCalibrationOpportunity {
    static let title = "Good time to calibrate"
    static let defaultSteadyMinutes = 20
    static let defaultQuietHours = 12.0

    /// When the alarm last fired on this phone.
    static let lastNotified = StorageValue<TimeInterval?>(key: "lastCalibrationOpportunityNotified", defaultValue: nil)
    /// The latest alert's text, for its notification.
    static var lastBody: String?

    static func steadyMinutes(_ alarm: Alarm) -> Int {
        (alarm.persistentMinutes ?? 0) > 0 ? alarm.persistentMinutes! : defaultSteadyMinutes
    }

    static func quiet(_ alarm: Alarm) -> TimeInterval {
        ((alarm.threshold ?? 0) > 0 ? alarm.threshold! : defaultQuietHours) * 3600
    }

    /// "Glucose has been steady at 112 mg/dL for 20 minutes and should stay steady. Take a finger stick and calibrate now."
    static func body(glucose: Double, steadyMinutes: Int, mmol: Bool) -> String {
        let value = mmol ? String(format: "%.1f mmol/L", glucose / 18.0182) : "\(Int(glucose.rounded())) mg/dL"
        return "Glucose has been steady at \(value) for \(steadyMinutes) minutes and should stay steady. Take a finger stick and calibrate now."
    }

    /// The latest finger stick: a BG Check, a Nightscout mbg entry, or a calibration sent from here.
    static func lastFingerStick(now: Date) -> Date? {
        var dates = ManualGlucoseEntries.shared.entries.map(\.date)
        dates += (MainViewController.shared?.bgCheckData ?? []).map { Date(timeIntervalSince1970: $0.date) }
        dates += CGMCalibrationRecords.current.filter { $0.status != .notSent }.map(\.measuredAt)
        return dates.filter { $0 <= now.addingTimeInterval(60) }.max()
    }

    /// Opening the alert, from LF Hub or the app, opens the finger-stick sheet on Home.
    static func opened(_ response: UNNotificationResponse) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.content.title.hasSuffix(title)
        else { return }
        Task { @MainActor in
            Observable.shared.selectedTabIndex.value = 0
            BGCheckEntryPresenter.shared.open()
        }
    }
}
