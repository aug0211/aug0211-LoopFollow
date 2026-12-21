// LoopFollow
// BGData.NightscoutFirst.swift

// Fork-only: BG from Nightscout first, with Dexcom Share as its fallback, as LF Hub fetches it.
// Nightscout carries Trio's raw reading beside the smoothed value it doses from; Share carries the
// smoothed value only. Share fills in when Nightscout fails, has nothing, or its newest reading is
// more than 330 seconds old (one missed reading and half a minute), and then only with readings newer
// than Nightscout's. Without a Nightscout site, BG comes from Share alone. BGTask.swift only calls in here.

import Foundation

extension Storage {
    /// Fork: the faint raw BG line on the main graph while Trio smooths (on by default).
    private static let showRawBGValue = StorageValue<Bool>(key: "showRawBG", defaultValue: true)
    var showRawBG: StorageValue<Bool> { Self.showRawBGValue }
}

extension MainViewController {
    /// Fork: how old Nightscout's newest reading may be before Share's newer readings fill in.
    static let shareFallbackAfter: TimeInterval = 330

    /// How far ahead a reading may be dated, as LF Hub allows.
    private static let futureTolerance: TimeInterval = 5 * 60

    /// Readings closer than this to Nightscout's newest are the same reading.
    private static let sameReadingSeconds: TimeInterval = 30

    /// Fork: BG with Nightscout first; Share fills in once Nightscout has had nothing for 330 seconds.
    func webLoadNightscoutFirst() {
        var parameters: [String: String] = [:]
        let date = Calendar.current.date(byAdding: .day, value: -1 * bgFetchDays, to: Date())!
        parameters["count"] = "\(bgFetchDays * globalVariables.maxExpectedUploaders * 24 * 60 / 5)"
        parameters["find[date][$gte]"] = "\(Int(date.timeIntervalSince1970 * 1000))"
        parameters["find[type][$ne]"] = "cal"

        NightscoutUtils.executeRequest(eventType: .sgv, parameters: parameters, hubPart: .entries) { (result: Result<[ShareGlucoseData], Error>, fromHub: Bool) in
            switch result {
            case let .success(entries):
                BannerManager.shared.clear(.nightscout)
                DispatchQueue.main.async {
                    var nsData = entries
                    for i in 0 ..< nsData.count {
                        nsData[i].date /= 1000
                        nsData[i].date.round(FloatingPointRoundingRule.toNearestOrEven)
                    }
                    nsData = ManualGlucoseEntries.shared.keep(from: nsData)
                    nsData = SmoothedGlucose.normalized(nsData, fromHub: fromHub)
                    let now = dateTimeUtils.getNowTimeIntervalUTC()
                    // An entry from a clock running ahead is no reading yet: it would hide that Nightscout stopped.
                    let current = nsData.filter { $0.date <= now + Self.futureTolerance }
                    if current.count < nsData.count {
                        LogManager.shared.log(category: .nightscout, message: "Ignoring \(nsData.count - current.count) Nightscout readings dated ahead", limitIdentifier: "Nightscout readings dated ahead")
                    }
                    let readings = self.deduplicateBGReadings(current)
                    if let newest = readings.first, now - newest.date < Self.shareFallbackAfter {
                        self.ProcessDexBGData(data: readings, sourceName: fromHub ? Self.hubSourceName(readings.first?.source) : "Nightscout")
                    } else {
                        self.fillInFromShare(nightscout: readings)
                    }
                }
            case let .failure(error):
                LogManager.shared.log(category: .nightscout, message: "Failed to fetch bg data: \(error)", limitIdentifier: "Failed to fetch bg data")
                BannerManager.shared.reportNightscoutFetchFailure(error)
                DispatchQueue.main.async {
                    TaskScheduler.shared.rescheduleTask(id: .fetchBG, to: Date().addingTimeInterval(10))
                    self.fillInFromShare(nightscout: [])
                }
            }
        }
    }

    /// Fork: Share's readings newer than Nightscout's newest, before Nightscout's. `nightscout` newest first.
    private func fillInFromShare(nightscout: [ShareGlucoseData]) {
        guard let dexShare else {
            finishWithNightscout(nightscout)
            return
        }
        let count = 24 * bgFetchDays * 12
        dexShare.fetchData(count) { error, result in
            DispatchQueue.main.async {
                if let error {
                    LogManager.shared.log(category: .dexcom, message: "Error fetching Dexcom data: \(error.localizedDescription)", limitIdentifier: "Error fetching Dexcom data")
                    BannerManager.shared.reportDexcomFailure(error, nightscoutFallback: !nightscout.isEmpty)
                } else {
                    BannerManager.shared.clear(.dexcom)
                }
                let share = self.deduplicateBGReadings(result ?? [])
                let after = nightscout.first.map { $0.date + Self.sameReadingSeconds } ?? -.infinity
                let newer = share.prefix(while: { $0.date > after })
                if newer.isEmpty {
                    self.finishWithNightscout(nightscout)
                    return
                }
                let minutes = nightscout.first.map { Int((dateTimeUtils.getNowTimeIntervalUTC() - $0.date) / 60) }
                LogManager.shared.log(category: .dexcom,
                                      message: "Nightscout has had no reading for \(minutes.map { "\($0) min" } ?? "a while"); Dexcom Share's \(newer.count) newer fill in",
                                      limitIdentifier: "Dexcom Share fills in")
                self.ProcessDexBGData(data: Array(newer) + nightscout, sourceName: "Dexcom")
            }
        }
    }

    private func finishWithNightscout(_ nightscout: [ShareGlucoseData]) {
        if nightscout.isEmpty {
            Storage.shared.lastBGChecked.value = Date()
        } else {
            ProcessDexBGData(data: nightscout, sourceName: "Nightscout")
        }
    }
}
