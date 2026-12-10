// LoopFollow
// ScheduledSwitchList.swift

import Foundation

/// The scheduled switches in the latest profile document of Loop or Trio.
struct ScheduledSwitchList: Equatable {
    /// The entries, with Trio's `default` named Default as in the profile list.
    let entries: [ScheduledProfileSwitch]
    /// Fingerprint of the list as uploaded. A replace command sends it so the phone only replaces this list.
    let fingerprint: String
    /// False when an entry could not be read or the list does not match the fingerprint the phone uploaded, so the
    /// list can not be replaced faithfully.
    let isComplete: Bool
    /// The time zone of the therapy schedules, in which the start times apply.
    let timeZone: TimeZone

    static let empty = ScheduledSwitchList(entries: [], fingerprint: ScheduledProfileSwitch.fingerprint([]), isComplete: true, timeZone: .current)

    init(entries: [ScheduledProfileSwitch], fingerprint: String, isComplete: Bool, timeZone: TimeZone) {
        self.entries = entries
        self.fingerprint = fingerprint
        self.isComplete = isComplete
        self.timeZone = timeZone
    }

    init(_ profile: NSProfile) {
        let readable = profile.scheduledSwitches.map { $0.value != nil } ?? true
        let decoded = profile.scheduledSwitches?.value ?? []
        let raw = decoded.compactMap(\.value)
        let fingerprint = ScheduledProfileSwitch.fingerprint(raw)
        let uploaded = profile.scheduledSwitchesFingerprint
        self.init(
            entries: raw.map { entry in
                var entry = entry
                if TherapyProfile.isDefaultName(entry.profile) { entry.profile = TherapyProfile.defaultName }
                return entry
            },
            fingerprint: fingerprint,
            isComplete: readable && raw.count == decoded.count && (uploaded == nil || uploaded == fingerprint),
            timeZone: profile.store[profile.defaultProfile].map { NightscoutValues.timeZone(identifier: $0.timezone) } ?? .current
        )
    }

    var pausedCount: Int { entries.filter(\.paused).count }
}
