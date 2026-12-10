// LoopFollow
// ProfileCommandCheck.swift

import Foundation

/// Whether profiles can be edited remotely.
enum ProfileEditing {
    /// Why profiles of this set can not be edited remotely, or nil when they can.
    static func blocker(limits: ProfileEditLimits?, remote: ProfileRemote) -> String? {
        guard let limits else {
            let missing = "\(remote.appName) has not shared the limits LoopFollow needs to change profiles safely, so profiles can only be viewed here."
            switch remote {
            case .loop:
                return missing + " Loop shares them once a pump and a maximum basal rate are set up in it; an older version of Loop may need an update first."
            case .trio:
                return missing + " An older version of Trio may need an update first."
            }
        }
        guard limits.isUsable else {
            return "The limits \(remote.appName) shared are incomplete, so profiles can only be viewed here."
        }
        return nil
    }

    /// Why this profile can not be edited remotely, or nil when it can.
    static func blocker(for profile: TherapyProfile, limits: ProfileEditLimits?, remote: ProfileRemote) -> String? {
        if let blocker = blocker(limits: limits, remote: remote) { return blocker }
        if let limits, profile.values.units != limits.normalizedUnits {
            return "This profile is stored in \(profile.values.units), but \(remote.appName) shared its limits in \(limits.normalizedUnits). Change it in \(remote.appName) instead."
        }
        if !profile.isWellFormed {
            return "The correction range of this profile could not be read completely. Change it in \(remote.appName) instead."
        }
        return nil
    }
}

/// The outcome of a profile command as the tracker reports it.
struct ProfileCommandResult: Equatable {
    let success: Bool
    let message: String
    /// The phone refused because the profile changed or no longer exists there.
    var outdated = false
}

/// Titles and texts for the result of a profile command.
enum ProfileCommandOutcome {
    static func title(kind: ProfileCommandKind, success: Bool, message: String, remote: ProfileRemote) -> String {
        if message == remote.timeoutMessage { return "No Reply From \(remote.appName)" }
        switch (kind, success) {
        case (.activate, true): return "Profile Activated"
        case (.activate, false): return "Profile Not Activated"
        case (.save, true): return "Profile Saved"
        case (.save, false): return "Profile Not Saved"
        case (.delete, true): return "Profile Deleted"
        case (.delete, false): return "Profile Not Deleted"
        case (.saveScheduledSwitches, true): return "Scheduled Switches Saved"
        case (.saveScheduledSwitches, false): return "Scheduled Switches Not Saved"
        }
    }

    /// True when the screen that sent the command closes after the result: on success; when no reply came,
    /// because the change may have been applied; and when the profile changed or is gone on the phone, because
    /// the screen's values are out of date. The profile list then shows the uploaded profiles. Any other refusal
    /// keeps the screen open so the values can be corrected.
    static func leavesAfterResult(_ result: ProfileCommandResult, remote: ProfileRemote) -> Bool {
        result.success || result.outdated || result.message == remote.timeoutMessage
    }

    /// The reply text, with a note on what happens next when the profile was out of date.
    static func message(_ result: ProfileCommandResult, remote: ProfileRemote) -> String {
        guard result.outdated else { return result.message }
        return result.message + "\n\nLoopFollow is loading the profiles \(remote.appName) uploaded. Open the profile again to see its current values."
    }
}

/// The `therapyProfiles` entry the Watch reads its profiles from: built by the iPhone for its config, and by the Watch
/// itself from Nightscout when it sends Trio commands on its own.
enum WatchProfileEntry {
    /// The `therapyProfiles` entry of the Watch config for `commands`, the ones the AID app accepts, or nil when there
    /// is nothing to offer.
    static func make(remote: ProfileRemote, set: TherapyProfileSet, commands: [String]) -> [String: Any]? {
        let kinds = [ProfileCommandKind.activate, .save, .delete].filter { remote.supports($0, in: commands) }
        guard !kinds.isEmpty else { return nil }
        let canSave = kinds.contains(.save)
        // Older Loop builds upload a Default entry that only mirrors the active settings.
        let profiles = canSave ? set.profiles : set.profiles.filter { !$0.isDefault }

        var entry: [String: Any] = [
            "app": remote.appName,
            "active": set.activeName,
            "singleTarget": remote.hasSingleTarget,
            "commands": kinds.map(\.rawValue),
            "profiles": profiles.map { profile -> [String: Any] in
                var item = values(profile.values)
                item["name"] = profile.name
                item["fingerprint"] = profile.fingerprint
                item["isDefault"] = profile.isDefault
                if let blocker = ProfileEditing.blocker(for: profile, limits: set.limits, remote: remote) {
                    item["editBlocker"] = blocker
                }
                return item
            },
        ]
        if let uploadedAt = set.uploadedAt { entry["uploadedAt"] = uploadedAt.timeIntervalSince1970 }
        if let blocker = ProfileEditing.blocker(limits: set.limits, remote: remote) {
            entry["editBlocker"] = blocker
        } else if let limits = set.limits {
            entry["limits"] = limitsEntry(limits)
        }
        return entry
    }

    private static func values(_ values: TherapyProfileValues) -> [String: Any] {
        [
            "units": values.units,
            "basal": values.basal.map { [Double($0.seconds), $0.value] },
            "carbratio": values.carbRatio.map { [Double($0.seconds), $0.value] },
            "sens": values.sensitivity.map { [Double($0.seconds), $0.value] },
            "target": values.target.map { [Double($0.seconds), $0.low, $0.high] },
        ]
    }

    private static func limitsEntry(_ limits: ProfileEditLimits) -> [String: Any] {
        func range(_ range: ProfileEditLimits.Range) -> [String: Any] {
            var entry: [String: Any] = ["min": range.min, "max": range.max, "step": range.step]
            if let recommendedMin = range.recommendedMin { entry["recommendedMin"] = recommendedMin }
            if let recommendedMax = range.recommendedMax { entry["recommendedMax"] = recommendedMax }
            return entry
        }
        return [
            "units": limits.normalizedUnits,
            "basalRates": limits.allowedBasalRates,
            "carbRatio": range(limits.carbRatio),
            "sensitivity": range(limits.sensitivity),
            "target": range(limits.target),
            "segmentSeconds": limits.segmentSeconds,
            "maxSegments": limits.segmentLimit,
            "maxBasalSegments": limits.segmentLimit(for: .basal),
        ]
    }
}

/// Checks a profile command from the Watch against the newest profiles, exactly as the iPhone's own review does. The
/// iPhone runs it for commands it sends for the Watch; the Watch runs it for Trio commands it sends itself.
enum ProfileCommandCheck {
    struct Problem: Error {
        let message: String
    }

    /// The command the Watch asked for, checked against the newest profiles and the limits. `loadFailure` explains a
    /// missing `current`; `pushSize` measures the push a save sends.
    static func command(
        from request: [String: Any],
        current: TherapyProfileSet?,
        remote: ProfileRemote,
        loadFailure: String,
        pushSize: (ProfileCommand) -> Int?
    ) -> Result<ProfileCommand, Problem> {
        guard let current else {
            return .failure(Problem(message: loadFailure))
        }
        guard let kind = (request["kind"] as? String).flatMap(ProfileCommandKind.init(rawValue:)) else {
            return .failure(Problem(message: "Unknown profile command."))
        }
        let name = request["name"] as? String ?? ""
        let baseFingerprint = request["baseFingerprint"] as? String

        /// The profile the Watch acted on, when it is unchanged on the phone.
        func unchanged(_ name: String) -> Result<TherapyProfile, Problem> {
            guard let profile = current.profile(named: name) else {
                return .failure(Problem(message: "“\(name)” is no longer in the list uploaded by \(remote.appName), so nothing was sent."))
            }
            guard profile.fingerprint == baseFingerprint else {
                return .failure(Problem(message: "“\(name)” changed in \(remote.appName), so nothing was sent. Open it again to see its current values."))
            }
            return .success(profile)
        }

        switch kind {
        case .activate:
            return unchanged(name).map { .activate($0) }
        case .delete:
            return unchanged(name).flatMap { profile -> Result<ProfileCommand, Problem> in
                if current.isActive(profile) { return .failure(Problem(message: "The active profile can't be deleted. Activate another profile first.")) }
                if profile.isDefault { return .failure(Problem(message: "The Default profile can't be deleted.")) }
                return .success(.delete(profile))
            }
        case .save:
            guard let limits = current.limits else {
                return .failure(Problem(message: ProfileEditing.blocker(limits: nil, remote: remote) ?? "Profiles can't be changed remotely."))
            }
            guard let values = profileValues(from: request["values"], units: limits.normalizedUnits) else {
                return .failure(Problem(message: "The profile values from the Watch could not be read."))
            }
            let newName = ProfileValidation.normalizedName(name)
            var original: TherapyProfile?
            if let originalName = request["originalName"] as? String {
                let profile: TherapyProfile
                switch unchanged(originalName) {
                case let .failure(problem): return .failure(problem)
                case let .success(found): profile = found
                }
                if let blocker = ProfileEditing.blocker(for: profile, limits: limits, remote: remote) {
                    return .failure(Problem(message: blocker))
                }
                if let reviewedActive = request["reviewedActive"] as? Bool, current.isActive(profile) != reviewedActive {
                    return .failure(Problem(message: reviewedActive
                            ? "“\(originalName)” is no longer the active profile in \(remote.appName), so nothing was sent. Review it again."
                            : "“\(originalName)” became active in \(remote.appName), so nothing was sent. Review it again."))
                }
                if newName != originalName,
                   let problem = ProfileValidation.nameProblem(newName, existingNames: current.profiles.map(\.name), originalName: originalName)
                {
                    return .failure(Problem(message: problem))
                }
                original = profile
            } else if let problem = ProfileValidation.countProblem(profileCount: current.profiles.count)
                ?? ProfileValidation.nameProblem(newName, existingNames: current.profiles.map(\.name))
            {
                return .failure(Problem(message: problem))
            }
            let command = ProfileCommand.save(name: newName, original: original, values: values)
            let problems = ProfileValidation.problems(for: command, limits: limits, singleTarget: remote.hasSingleTarget)
            if !problems.isEmpty {
                return .failure(Problem(message: problems.joined(separator: "\n")))
            }
            if let size = pushSize(command), size > ProfilePushSize.reviewLimit(for: remote) {
                return .failure(Problem(message: ProfilePushSize.tooLargeMessage(size)))
            }
            return .success(command)
        case .saveScheduledSwitches:
            return .failure(Problem(message: "Scheduled switches can be changed on the iPhone."))
        }
    }

    static func profileValues(from object: Any?, units: String) -> TherapyProfileValues? {
        guard let dict = object as? [String: Any] else { return nil }
        func items(_ key: String) -> [ProfileScheduleItem]? {
            guard let rows = dict[key] as? [[Double]] else { return nil }
            let items = rows.compactMap { row -> ProfileScheduleItem? in
                guard row.count == 2 else { return nil }
                return ProfileScheduleItem(seconds: Int(row[0]), value: row[1])
            }
            return items.count == rows.count ? items : nil
        }
        guard let basal = items("basal"), let carbRatio = items("carbratio"), let sensitivity = items("sens"),
              let targetRows = dict["target"] as? [[Double]]
        else { return nil }
        let target = targetRows.compactMap { row -> ProfileRangeItem? in
            guard row.count == 3 else { return nil }
            return ProfileRangeItem(seconds: Int(row[0]), low: row[1], high: row[2])
        }
        guard target.count == targetRows.count else { return nil }
        return TherapyProfileValues(
            units: TherapyProfileValues.normalizedUnits(dict["units"] as? String ?? units),
            basal: basal,
            carbRatio: carbRatio,
            sensitivity: sensitivity,
            target: target
        )
    }

    /// True once `now` shows the command's result: the profile is active, deleted, or saved with
    /// values other than those in `before` (a new or renamed profile has none there), or the scheduled switches
    /// are no longer the list the command replaced.
    static func arrived(_ command: ProfileCommand, before: TherapyProfileSet?, now: TherapyProfileSet?) -> Bool {
        guard let now else { return false }
        switch command {
        case let .activate(profile):
            return now.activeName.caseInsensitiveCompare(profile.name) == .orderedSame
        case let .delete(profile):
            return now.profile(named: profile.name) == nil
        case let .save(name, _, _):
            guard let saved = now.profile(named: name) else { return false }
            return saved.fingerprint != before?.profile(named: name)?.fingerprint
        case let .saveScheduledSwitches(_, baseFingerprint):
            return now.scheduledSwitches.fingerprint != baseFingerprint
        }
    }
}
