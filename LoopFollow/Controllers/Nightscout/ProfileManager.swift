// LoopFollow
// ProfileManager.swift

import Foundation
import HealthKit

final class ProfileManager {
    // MARK: - Singleton Instance

    static let shared = ProfileManager()

    // MARK: - Properties

    var isfSchedule: [TimeValue<HKQuantity>]
    var basalSchedule: [TimeValue<Double>]
    var carbRatioSchedule: [TimeValue<Double>]
    var targetLowSchedule: [TimeValue<HKQuantity>]
    var targetHighSchedule: [TimeValue<HKQuantity>]
    var loopOverrides: [LoopOverride]
    var trioOverrides: [TrioOverride]
    var loopDosingEnabled: Bool?
    var units: HKUnit
    var timezone: TimeZone
    var defaultProfile: String

    /// The AID app's live carb ratio can show it runs in another time zone than the uploaded profile says (after
    /// travel, until it uploads its profile again). Schedules are then read in that time zone.
    private(set) var timeZoneOverride: TimeZone?
    private var timeZoneMismatches = 0
    private static let timeZoneBanner = BannerSource.custom("profileTimeZone")

    /// The time zone schedules are read in.
    var effectiveTimeZone: TimeZone { timeZoneOverride ?? timezone }

    // MARK: - Nested Structures

    struct TimeValue<T> {
        let timeAsSeconds: Int
        let value: T
    }

    struct LoopOverride {
        let name: String
        let targetRange: [HKQuantity]
        let duration: Int?
        let insulinNeedsScaleFactor: Double
        let symbol: String
    }

    struct TrioOverride {
        let name: String
        let duration: Double?
        let percentage: Double?
        let target: HKQuantity?
    }

    // MARK: - Initializer

    private init() {
        isfSchedule = []
        basalSchedule = []
        carbRatioSchedule = []
        targetLowSchedule = []
        targetHighSchedule = []
        loopOverrides = []
        trioOverrides = []
        units = .millimolesPerLiter
        timezone = TimeZone.current
        defaultProfile = ""
    }

    // MARK: - Methods

    func loadProfile(from profileData: NSProfile) {
        guard let store = profileData.store[profileData.defaultProfile] else {
            LogManager.shared.log(category: .nightscout, message: "Profile document not loaded, its active entry could not be read")
            return
        }

        units = profileData.units(of: store).lowercased() == "mg/dl" ? .milligramsPerDeciliter : .millimolesPerLiter
        defaultProfile = profileData.defaultProfile

        let newTimeZone = getTimeZone(from: store.timezone)
        if newTimeZone.identifier != timezone.identifier {
            resetTimeZoneOverride()
        }
        timezone = newTimeZone

        isfSchedule = store.sens.map { TimeValue(timeAsSeconds: Int($0.timeAsSeconds), value: HKQuantity(unit: self.units, doubleValue: $0.value)) }
        basalSchedule = store.basal.map { TimeValue(timeAsSeconds: Int($0.timeAsSeconds), value: $0.value) }
        carbRatioSchedule = store.carbratio.map { TimeValue(timeAsSeconds: Int($0.timeAsSeconds), value: $0.value) }
        targetLowSchedule = store.target_low?.map { TimeValue(timeAsSeconds: Int($0.timeAsSeconds), value: HKQuantity(unit: self.units, doubleValue: $0.value)) } ?? []
        targetHighSchedule = store.target_high?.map { TimeValue(timeAsSeconds: Int($0.timeAsSeconds), value: HKQuantity(unit: self.units, doubleValue: $0.value)) } ?? []

        if let loopSettings = profileData.loopSettings,
           let overridePresets = loopSettings.overridePresets
        {
            loopOverrides = overridePresets.map { preset in
                let targetRangeQuantities = preset.targetRange?.map { HKQuantity(unit: self.units, doubleValue: $0) }
                return LoopOverride(
                    name: preset.name,
                    targetRange: targetRangeQuantities ?? [],
                    duration: preset.duration,
                    insulinNeedsScaleFactor: preset.insulinNeedsScaleFactor ?? 1.0,
                    symbol: preset.symbol ?? ""
                )
            }
        } else {
            loopOverrides = []
        }

        loopDosingEnabled = profileData.loopSettings?.dosingEnabled

        if let trioOverrides = profileData.trioOverrides {
            self.trioOverrides = trioOverrides.map { entry in
                let targetQuantity = entry.target != nil ? HKQuantity(unit: .milligramsPerDeciliter, doubleValue: entry.target!) : nil
                return TrioOverride(
                    name: entry.name,
                    duration: entry.duration,
                    percentage: entry.percentage,
                    target: targetQuantity
                )
            }
        } else {
            trioOverrides = []
        }

        Storage.shared.deviceToken.value = profileData.deviceToken ?? profileData.loopSettings?.deviceToken ?? ""

        if let expirationDate = profileData.expirationDate {
            Storage.shared.expirationDate.value = NightscoutUtils.parseDate(expirationDate)
        } else {
            Storage.shared.expirationDate.value = nil
        }
        Storage.shared.bundleId.value = profileData.bundleIdentifier ?? profileData.loopSettings?.bundleIdentifier ?? ""
        // Fork: Trio's own check of its push token; absent on older builds, and then unknown.
        Storage.shared.trioPushTokenStatus.value = profileData.pushTokenStatus ?? ""
        Storage.shared.trioPushTokenCheckedAt.value = profileData.pushTokenCheckedAt.flatMap { NightscoutUtils.parseDate($0) }

        if let isProduction = profileData.isAPNSProduction {
            // Trio decides "production" by whether it's a TestFlight build, so an
            // ad hoc or other distribution-signed build reports the wrong one.
            // Keep the environment that was proven to work for this token.
            let token = Storage.shared.deviceToken.value
            let flipped = !token.isEmpty && token == Storage.shared.apnsEnvironmentFlippedToken.value
            Storage.shared.productionEnvironment.value = flipped ? !isProduction : isProduction
        }

        Storage.shared.teamId.value = profileData.teamID ?? Storage.shared.teamId.value ?? ""
        Storage.shared.remoteCommands.value = profileData.remoteCommands ?? []
        Observable.shared.therapyProfiles.set(TherapyProfileSet(profileData))
    }

    func currentISF() -> HKQuantity? {
        isf(at: Date())
    }

    func currentBasal() -> String? {
        basal(at: Date())
    }

    func currentCarbRatio() -> Double? {
        carbRatio(at: Date())
    }

    func currentTargetLow() -> HKQuantity? {
        targetLow(at: Date())
    }

    func currentTargetHigh() -> HKQuantity? {
        targetHigh(at: Date())
    }

    /// The loaded profile's scheduled values at the clock time of `date`.
    func isf(at date: Date) -> HKQuantity? {
        value(from: isfSchedule, at: date)
    }

    func basal(at date: Date) -> String? {
        basalRate(at: date).map {
            Localizer.formatToLocalizedString($0, maxFractionDigits: 2, minFractionDigits: 0)
        }
    }

    func basalRate(at date: Date) -> Double? {
        value(from: basalSchedule, at: date)
    }

    /// Scheduled basal from `start` to `end`, one segment per schedule entry crossed.
    func scheduledBasalSegments(from start: Date, to end: Date) -> [(start: Date, rate: Double)] {
        guard start < end, let firstRate = basalRate(at: start) else { return [] }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = effectiveTimeZone

        var boundaries: [Date] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            for entry in basalSchedule {
                guard let boundary = calendar.date(bySettingHour: entry.timeAsSeconds / 3600,
                                                   minute: entry.timeAsSeconds % 3600 / 60,
                                                   second: entry.timeAsSeconds % 60,
                                                   of: day)
                else { continue }
                if boundary > start, boundary < end {
                    boundaries.append(boundary)
                }
            }
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = nextDay
        }

        var segments = [(start: start, rate: firstRate)]
        for boundary in boundaries.sorted() {
            if let rate = basalRate(at: boundary), rate != segments.last?.rate {
                segments.append((start: boundary, rate: rate))
            }
        }
        return segments
    }

    /// The profile's BG target from `start` to `end` in mg/dL, one segment per change: low and high are equal for
    /// a single target (Trio) and differ for a range (Loop). Empty without a target schedule.
    func targetSegments(from start: Date, to end: Date) -> [(start: Date, low: Double, high: Double)] {
        func target(at date: Date) -> (low: Double, high: Double)? {
            guard let low = targetLow(at: date)?.doubleValue(for: .milligramsPerDeciliter) else { return nil }
            let high = targetHigh(at: date)?.doubleValue(for: .milligramsPerDeciliter) ?? low
            return (low, max(low, high))
        }
        guard start < end, let first = target(at: start) else { return [] }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = effectiveTimeZone
        let seconds = Set((targetLowSchedule + targetHighSchedule).map(\.timeAsSeconds))

        var boundaries: [Date] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            for second in seconds {
                guard let boundary = calendar.date(bySettingHour: second / 3600, minute: second % 3600 / 60, second: second % 60, of: day)
                else { continue }
                if boundary > start, boundary < end { boundaries.append(boundary) }
            }
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = nextDay
        }

        var segments = [(start: start, low: first.low, high: first.high)]
        for boundary in boundaries.sorted() {
            if let value = target(at: boundary), value.low != segments.last?.low || value.high != segments.last?.high {
                segments.append((start: boundary, low: value.low, high: value.high))
            }
        }
        return segments
    }

    func carbRatio(at date: Date) -> Double? {
        value(from: carbRatioSchedule, at: date)
    }

    func targetLow(at date: Date) -> HKQuantity? {
        value(from: targetLowSchedule, at: date)
    }

    func targetHigh(at date: Date) -> HKQuantity? {
        value(from: targetHighSchedule, at: date)
    }

    /// Compares the AID app's live carb ratio with the schedule in the profile's time zone and in this device's.
    /// When it twice matches only this device's, the profile's time zone is out of date: schedules are read in this
    /// device's time zone, and a banner says to save a setting in the AID app so it uploads its profile again.
    func checkTimeZone(liveCarbRatio: Double, at date: Date = Date()) {
        let device = TimeZone.current
        guard device.secondsFromGMT(for: date) != timezone.secondsFromGMT(for: date) else {
            resetTimeZoneOverride()
            return
        }
        guard let atProfile = value(from: carbRatioSchedule, at: date, in: timezone),
              let atDevice = value(from: carbRatioSchedule, at: date, in: device),
              abs(atProfile - atDevice) > 0.01
        else { return } // the two times have the same ratio, so this reading can't tell
        if abs(liveCarbRatio - atDevice) < 0.01 {
            timeZoneMismatches += 1
        } else if abs(liveCarbRatio - atProfile) < 0.01 {
            resetTimeZoneOverride()
            return
        }
        guard timeZoneMismatches >= 2, timeZoneOverride == nil else { return }
        timeZoneOverride = device
        LogManager.shared.log(category: .nightscout, message: "Profile time zone \(timezone.identifier) looks out of date; the loop runs on \(device.identifier)")
        BannerManager.shared.report(
            source: Self.timeZoneBanner,
            severity: .warning,
            text: "The profile in Nightscout is set to \(timezone.identifier), but the loop is running on this device's time zone. Save any setting in the AID app so it uploads its profile again."
        )
    }

    private func resetTimeZoneOverride() {
        timeZoneMismatches = 0
        guard timeZoneOverride != nil else { return }
        timeZoneOverride = nil
        BannerManager.shared.clear(Self.timeZoneBanner)
    }

    private func value<T>(from schedule: [TimeValue<T>], at date: Date) -> T? {
        value(from: schedule, at: date, in: effectiveTimeZone)
    }

    private func value<T>(from schedule: [TimeValue<T>], at date: Date, in timeZone: TimeZone) -> T? {
        guard !schedule.isEmpty else { return nil }

        var calendar = Calendar.current
        calendar.timeZone = timeZone

        let currentTimeInSeconds = calendar.component(.hour, from: date) * 3600 +
            calendar.component(.minute, from: date) * 60 +
            calendar.component(.second, from: date)

        var lastValue: T?
        for timeValue in schedule {
            if currentTimeInSeconds >= timeValue.timeAsSeconds {
                lastValue = timeValue.value
            } else {
                break
            }
        }
        return lastValue
    }

    private func getTimeZone(from identifier: String) -> TimeZone {
        if let timeZone = TimeZone(identifier: identifier) {
            return timeZone
        }

        let adjustedIdentifier = identifier.replacingOccurrences(of: "ETC/", with: "Etc/")
        if let timeZone = TimeZone(identifier: adjustedIdentifier) {
            return timeZone
        }

        if identifier.uppercased().contains("GMT") {
            let components = identifier.uppercased().components(separatedBy: "GMT")
            if components.count > 1 {
                let offsetString = components[1]
                if let offsetHours = Int(offsetString) {
                    let correctedOffsetHours = -offsetHours
                    let secondsFromGMT = correctedOffsetHours * 3600
                    if let timeZone = TimeZone(secondsFromGMT: secondsFromGMT) {
                        return timeZone
                    }
                }
            }
        }

        return TimeZone.current
    }

    func clear() {
        isfSchedule = []
        basalSchedule = []
        carbRatioSchedule = []
        targetLowSchedule = []
        targetHighSchedule = []
        loopOverrides = []
        trioOverrides = []
        units = .millimolesPerLiter
        timezone = TimeZone.current
        defaultProfile = ""
        Observable.shared.therapyProfiles.set(nil)
    }
}
