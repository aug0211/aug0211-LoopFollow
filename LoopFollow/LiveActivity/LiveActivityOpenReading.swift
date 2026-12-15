// LoopFollow
// LiveActivityOpenReading.swift

// Fork-only: on open, the BG on screen is the Live Activity's while that is newer.

#if !targetEnvironment(macCatalyst)
    @preconcurrency import ActivityKit
#endif
import Foundation
import SwiftUI

/// LF Hub keeps the Live Activity current by push while LoopFollow is closed, and
/// LoopFollow fetches its own data from the hub only after it opens. Until that fetch
/// has the activity's reading, the BG, arrow, delta, color and time since the reading
/// on screen are the activity's, so they are current the moment the app opens.
/// Main thread only.
enum LiveActivityOpenReading {
    /// The activity's reading, on screen in place of the app's older one.
    fileprivate(set) static var shown: GlucoseSnapshot?

    /// When the BG on screen was read: `appNewest`, the time of the app's newest
    /// reading, or the activity's while that is on screen.
    static func readingTime(appNewest: TimeInterval) -> TimeInterval {
        max(appNewest, shown?.updatedAt.timeIntervalSince1970 ?? 0)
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
                  newest.updatedAt.timeIntervalSince1970 > appNewest
            else { return }
            LiveActivityOpenReading.shown = newest
            showReading(newest)
        #endif
    }

    /// After the app shows its own BG: puts the activity's reading back while the app's
    /// is older, and lets it go once the app has it.
    func keepLiveActivityReading() {
        guard let shown = LiveActivityOpenReading.shown else { return }
        if HubClient.shared.isHubMode, shown.updatedAt.timeIntervalSince1970 > (bgData.last?.date ?? 0) {
            showReading(shown)
        } else {
            LiveActivityOpenReading.shown = nil
        }
    }

    #if !targetEnvironment(macCatalyst)
        /// The newest reading among the Live Activities on screen.
        private static var liveActivityReading: GlucoseSnapshot? {
            Activity<GlucoseLiveActivityAttributes>.activities
                .filter { $0.activityState == .active || $0.activityState == .stale }
                .map(\.content.state.snapshot)
                .max { $0.updatedAt < $1.updatedAt }
        }
    #endif

    /// Shows `reading` as `viewUpdateNSBG` shows the app's newest one.
    private func showReading(_ reading: GlucoseSnapshot) {
        let bg = Int(reading.glucose.rounded())
        let delta = Int(reading.delta.rounded())
        let direction = Self.directionCode(reading.trend)

        if bg <= globalVariables.minDisplayGlucose {
            Observable.shared.bgText.value = "LOW"
        } else if bg >= globalVariables.maxDisplayGlucose {
            Observable.shared.bgText.value = "HIGH"
        } else {
            Observable.shared.bgText.value = Localizer.toDisplayUnits(String(bg))
        }
        Observable.shared.bg.value = bg
        Observable.shared.directionText.value = direction.map { bgDirectionGraphic($0) } ?? ""
        Observable.shared.deltaText.value = (delta < 0 ? "" : "+") + Localizer.toDisplayUnits(String(delta))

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
        Storage.shared.lastBgReadingTimeSeconds.value = reading.updatedAt.timeIntervalSince1970
        Storage.shared.lastDeltaMgdl.value = reading.delta
        Storage.shared.lastTrendCode.value = direction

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
