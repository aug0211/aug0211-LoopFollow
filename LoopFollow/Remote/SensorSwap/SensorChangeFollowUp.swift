// LoopFollow
// SensorChangeFollowUp.swift

// Fork-only: what follows on this device when Trio's devicestatus names the sensor it loops from. The
// sensor's age is that sensor's, also after a swap back, and no delta shows from one sensor to the
// other. DeviceStatusOpenAPS.swift and LiveActivityOpenReading.swift only call in here.

import Foundation

extension MainViewController {
    /// Reads openaps.cgmSensors from a devicestatus. When it names another sensor than before, the
    /// sensor's age and the delta on screen follow at once, without waiting for the next reading.
    /// Main thread.
    func noteTrioSensors(openaps: [String: AnyObject], createdAt: String?) {
        let before = SensorSwapRemote.trioSensors
        SensorSwapRemote.note(openaps: openaps, createdAt: createdAt)
        let after = SensorSwapRemote.trioSensors
        // The sensor's age shows only while treatments are downloaded, as before.
        if before?.activeSessionStart != after?.activeSessionStart, Storage.shared.downloadTreatments.value {
            processSage(entries: [])
        }
        if before?.activeSince != after?.activeSince { showDeltaAfterSensorChange() }
    }

    /// The delta beside the newest reading, worked out again: the devicestatus may say only after that
    /// reading came that it is the first of another sensor.
    func showDeltaAfterSensorChange() {
        // A newer reading held on screen keeps its own delta until the app's data has it.
        guard LiveActivityOpenReading.shown == nil, bgData.count >= 2 else { return }
        let newest = bgData[bgData.count - 1]
        let previous = bgData[bgData.count - 2]
        let delta: Int? = SensorSwapRemote.isAcrossSensors(previous.date, newest.date) ? nil : newest.sgv - previous.sgv
        Observable.shared.deltaText.value = Self.deltaText(delta)
        Storage.shared.lastDeltaMgdl.value = delta.map { Double($0) }
        rememberShownReading(HeldReading(mgdl: newest.sgv, delta: delta, direction: newest.direction, at: newest.date))
        #if !targetEnvironment(macCatalyst)
            LiveActivityManager.shared.refreshFromCurrentState(reason: "sensorChange")
        #endif
        MacBGWidget.keepReading(bgData, newest: newest.date)
    }

    /// A delta as it shows beside the reading: "+4", "-12", or a dash where there is none.
    static func deltaText(_ delta: Int?) -> String {
        guard let delta else { return SensorChange.noDeltaText }
        return (delta < 0 ? "" : "+") + Localizer.toDisplayUnits(String(delta))
    }
}
