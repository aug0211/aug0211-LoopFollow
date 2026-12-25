// LoopFollow
// LiveActivityOpenReading.swift

// Fork-only: on open, the BG on screen is the newest this device already holds until the app's own is newer.

#if !targetEnvironment(macCatalyst)
    @preconcurrency import ActivityKit
#endif
import Foundation
import SwiftUI

/// A reading shown in place of the app's own older one, or before the app has one.
struct HeldReading: Codable, Equatable {
    let mgdl: Int
    /// The change from the reading before; nil for the first reading after Trio changed sensors.
    let delta: Int?
    /// The Nightscout direction, e.g. "Flat"; nil for none.
    let direction: String?
    /// When it was read, Unix seconds.
    let at: TimeInterval
}

/// LF Hub keeps the Live Activity current by push while LoopFollow is closed, and
/// LoopFollow fetches its own data only after it opens. Until that fetch has the
/// reading, the BG, arrow, delta, color and time since the reading on screen are the
/// newest this device already holds, so they are there the moment the app opens:
/// - on returning to the app in Hub mode, the Live Activity's reading while it is newer;
/// - on launch, before the app has any data, the Live Activity's reading or the one the
///   app last showed, whichever is newer, with its age, in place of the loading spinner.
/// Main thread only.
enum LiveActivityOpenReading {
    /// The held reading, on screen in place of the app's older one.
    fileprivate(set) static var shown: HeldReading?

    /// The newest reading the app showed, kept for its next launch.
    fileprivate static let lastShown = StorageValue<HeldReading?>(key: "lastShownReading", defaultValue: nil)

    /// A held reading this old is not shown on launch; the app loads as before.
    static let launchMaxAge: TimeInterval = 60 * 60

    /// When the BG on screen was read: `appNewest`, the time of the app's newest
    /// reading (0 for none), or the held one's while that is on screen.
    static func readingTime(appNewest: TimeInterval) -> TimeInterval {
        max(appNewest, shown?.at ?? 0)
    }

    /// Whether a reading is on screen: the app's own, or a held one.
    static func hasReading(appNewest: TimeInterval?) -> Bool {
        appNewest != nil || shown != nil
    }
}

extension MainViewController {
    /// On open in Hub mode: asks the hub for its newer data at once, and meanwhile shows
    /// the Live Activity's reading if it is newer than the app's.
    func catchUpOnOpen() {
        guard HubClient.shared.isHubMode else { return }
        // appDidBecomeActive starts it too, a moment later.
        HubBundle.shared.startListening()
        #if !targetEnvironment(macCatalyst)
            guard let appNewest = bgData.last?.date, let newest = Self.liveActivityReading,
                  newest.at > appNewest
            else { return }
            LiveActivityOpenReading.shown = newest
            showReading(newest)
        #endif
    }

    /// On launch, before the app has fetched anything: shows the newest reading this
    /// device holds, the Live Activity's or the one the app last showed, unless it is
    /// older than `launchMaxAge`. Whether it showed one; then the Home screen need not
    /// wait behind the loading spinner, and the rest fills in as it loads.
    func showHeldReadingOnLaunch() -> Bool {
        guard bgData.isEmpty else { return false }
        var newest = LiveActivityOpenReading.lastShown.value
        #if !targetEnvironment(macCatalyst)
            if let activity = Self.liveActivityReading, activity.at > (newest?.at ?? 0) {
                newest = activity
            }
        #endif
        guard let held = newest else { return false }
        // Not too old to help, nor from a clock that is ahead.
        let age = Date().timeIntervalSince1970 - held.at
        guard age < LiveActivityOpenReading.launchMaxAge, age > -5 * 60 else { return false }
        LiveActivityOpenReading.shown = held
        showReading(held)
        return true
    }

    /// After the app shows its own BG: puts the held reading back while the app's is
    /// older in Hub mode, and lets it go once the app has it.
    func keepLiveActivityReading() {
        guard let shown = LiveActivityOpenReading.shown else { return }
        if HubClient.shared.isHubMode, shown.at > (bgData.last?.date ?? 0) {
            showReading(shown)
        } else {
            LiveActivityOpenReading.shown = nil
        }
    }

    /// Keeps the reading on screen for the next launch.
    func rememberShownReading(_ reading: HeldReading) {
        if LiveActivityOpenReading.lastShown.value != reading {
            LiveActivityOpenReading.lastShown.value = reading
        }
    }

    #if !targetEnvironment(macCatalyst)
        /// The newest reading among the Live Activities on screen.
        private static var liveActivityReading: HeldReading? {
            Activity<GlucoseLiveActivityAttributes>.activities
                .filter { $0.activityState == .active || $0.activityState == .stale }
                .map(\.content.state.snapshot)
                .max { $0.updatedAt < $1.updatedAt }
                .map { snapshot in
                    HeldReading(mgdl: Int(snapshot.glucose.rounded()), delta: snapshot.noDelta ? nil : Int(snapshot.delta.rounded()),
                                direction: MainViewController.directionCode(snapshot.trend),
                                at: snapshot.updatedAt.timeIntervalSince1970)
                }
        }
    #endif

    /// Shows `reading` as `viewUpdateNSBG` shows the app's newest one.
    private func showReading(_ reading: HeldReading) {
        let bg = reading.mgdl
        let delta = reading.delta

        if bg <= globalVariables.minDisplayGlucose {
            Observable.shared.bgText.value = "LOW"
        } else if bg >= globalVariables.maxDisplayGlucose {
            Observable.shared.bgText.value = "HIGH"
        } else {
            Observable.shared.bgText.value = Localizer.toDisplayUnits(String(bg))
        }
        Observable.shared.bg.value = bg
        Observable.shared.directionText.value = reading.direction.map { bgDirectionGraphic($0) } ?? ""
        Observable.shared.deltaText.value = Self.deltaText(delta)

        // The colors of updateBGTextAppearance.
        if Storage.shared.colorBGText.value {
            if Storage.shared.dynamicBGColor.value {
                Observable.shared.bgTextColor.value = bgDynamicColor(Double(bg))
            } else {
                switch UnitSettingsStore.shared.glucoseBand(for: Double(bg)) {
                case .high: Observable.shared.bgTextColor.value = .yellow
                case .low: Observable.shared.bgTextColor.value = .red
                case .inRange: Observable.shared.bgTextColor.value = .green
                }
            }
        } else {
            Observable.shared.bgTextColor.value = .primary
        }

        // The newest reading as the app stores it, so a Live Activity refresh from the
        // app carries this one and not the older one.
        Storage.shared.lastBgReadingTimeSeconds.value = reading.at
        Storage.shared.lastDeltaMgdl.value = delta.map { Double($0) }
        Storage.shared.lastTrendCode.value = reading.direction
        rememberShownReading(reading)

        // The time since this reading, and whether it is stale, at once.
        TaskScheduler.shared.rescheduleTask(id: .minAgoUpdate, to: Date())
    }

    /// The Nightscout direction for `trend`, nil when it has none.
    private static func directionCode(_ trend: GlucoseSnapshot.Trend) -> String? {
        switch trend {
        case .upFast: return "DoubleUp"
        case .up: return "SingleUp"
        case .upSlight: return "FortyFiveUp"
        case .flat: return "Flat"
        case .downSlight: return "FortyFiveDown"
        case .down: return "SingleDown"
        case .downFast: return "DoubleDown"
        case .unknown: return nil
        }
    }
}
