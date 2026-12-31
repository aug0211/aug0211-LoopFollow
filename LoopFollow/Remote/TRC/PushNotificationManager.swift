// LoopFollow
// PushNotificationManager.swift

import Foundation
import HealthKit

class PushNotificationManager {
    private var sharedSecret: String
    private var apnsKey: String
    private var teamId: String
    private var keyId: String
    private var user: String

    /// Trio's push address, read at send time: screens keep one manager open,
    /// and the profile may bring a new token while they do.
    private var deviceToken: String { Storage.shared.deviceToken.value }
    private var productionEnvironment: Bool { Storage.shared.productionEnvironment.value }
    private var bundleId: String { Storage.shared.bundleId.value }

    init() {
        sharedSecret = Storage.shared.sharedSecret.value
        user = Storage.shared.user.value

        let resolved = RemoteSigningKey.resolve(
            lfTeamID: BuildDetails.default.teamID ?? "",
            remoteTeamID: Storage.shared.teamId.value ?? "",
            lfKey: (Storage.shared.lfApnsKey.value, Storage.shared.lfKeyId.value),
            remoteKey: (Storage.shared.remoteApnsKey.value, Storage.shared.remoteKeyId.value)
        )
        apnsKey = resolved.key
        keyId = resolved.keyID
        teamId = resolved.teamID
    }

    func sendOverridePushNotification(override: ProfileManager.TrioOverride, completion: @escaping (Bool, String?) -> Void) {
        let payload = CommandPayload(
            user: user,
            commandType: .startOverride,
            timestamp: Date().timeIntervalSince1970,
            overrideName: override.name,
            returnNotification: ReturnNotificationInfo.loopFollow()
        )
        let name = override.name
        sendEncryptedCommand(payload: payload, completion: RemoteCommandRefresh.following(.override) { success, error in
            if success { RemoteBolusAttribution.shared.recordOverride(name: name) }
            completion(success, error)
        })
    }

    func sendCancelOverridePushNotification(completion: @escaping (Bool, String?) -> Void) {
        let payload = CommandPayload(
            user: user,
            commandType: .cancelOverride,
            timestamp: Date().timeIntervalSince1970,
            overrideName: nil,
            returnNotification: ReturnNotificationInfo.loopFollow()
        )
        sendEncryptedCommand(payload: payload, completion: RemoteCommandRefresh.following(.override, completion))
    }

    func sendBolusPushNotification(bolusAmount: HKQuantity, origin: RemoteCommandOrigin, completion: @escaping (Bool, String?) -> Void) {
        let bolusAmountDecimal = Decimal(bolusAmount.doubleValue(for: .internationalUnit()))
        let payload = Self.bolusPayload(
            user: user,
            bolusAmount: bolusAmountDecimal,
            knownThroughID: origin.knownThroughID,
            returnNotification: ReturnNotificationInfo.loopFollow()
        )
        let units = bolusAmount.doubleValue(for: .internationalUnit())
        sendEncryptedCommand(payload: payload, completion: RemoteCommandRefresh.following(.bolus(units: units), Self.recordingBolus(units, completion)))
    }

    func sendTempTargetPushNotification(target: HKQuantity, duration: HKQuantity, completion: @escaping (Bool, String?) -> Void) {
        let targetValue = Int(target.doubleValue(for: HKUnit.milligramsPerDeciliter))
        let durationValue = Int(duration.doubleValue(for: HKUnit.minute()))
        let payload = CommandPayload(
            user: user,
            commandType: .tempTarget,
            timestamp: Date().timeIntervalSince1970,
            target: targetValue,
            duration: durationValue,
            returnNotification: ReturnNotificationInfo.loopFollow()
        )
        sendEncryptedCommand(payload: payload, completion: RemoteCommandRefresh.following(.tempTarget, completion))
    }

    func sendCancelTempTargetPushNotification(completion: @escaping (Bool, String?) -> Void) {
        let payload = CommandPayload(
            user: user,
            commandType: .cancelTempTarget,
            timestamp: Date().timeIntervalSince1970,
            returnNotification: ReturnNotificationInfo.loopFollow()
        )
        sendEncryptedCommand(payload: payload, completion: RemoteCommandRefresh.following(.tempTarget, completion))
    }

    func sendMealPushNotification(
        carbs: HKQuantity,
        protein: HKQuantity,
        fat: HKQuantity,
        bolusAmount: HKQuantity,
        scheduledTime: Date?,
        origin: RemoteCommandOrigin,
        commandID: String = UUID().uuidString,
        completion: @escaping (Bool, String?) -> Void
    ) {
        func convertToOptionalInt(_ quantity: HKQuantity) -> Int? {
            let valueInGrams = quantity.doubleValue(for: .gram())
            return valueInGrams > 0 ? Int(valueInGrams) : nil
        }
        let carbsValue = convertToOptionalInt(carbs)
        let proteinValue = convertToOptionalInt(protein)
        let fatValue = convertToOptionalInt(fat)
        let scheduledTimeInterval: TimeInterval? = scheduledTime?.timeIntervalSince1970
        // A meal with an adjusted time keeps its bolus, which Trio enacts right away.
        let bolusAmountValue = MealBolusPolicy.commandBolus(
            enteredAmount: bolusAmount.doubleValue(for: .internationalUnit())
        )
        guard carbsValue != nil || proteinValue != nil || fatValue != nil else {
            completion(false, "No nutrient data provided. At least one of carbs, fat, or protein must be greater than 0.")
            return
        }
        let payload = Self.mealPayload(
            user: user,
            bolusAmount: bolusAmountValue,
            carbs: carbsValue,
            protein: proteinValue,
            fat: fatValue,
            scheduledTime: scheduledTimeInterval,
            knownThroughID: origin.knownThroughID,
            returnNotification: ReturnNotificationInfo.loopFollow(),
            commandID: commandID
        )
        let bolusUnits = bolusAmountValue.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
        sendEncryptedCommand(payload: payload, completion: RemoteCommandRefresh.following(
            .meal(grams: Double(carbsValue ?? 0), bolus: bolusAmount.doubleValue(for: .internationalUnit())),
            Self.recordingBolus(bolusUnits) { success, error in
                if success {
                    RemoteBolusAttribution.shared.recordMeal(
                        carbs: Double(carbsValue ?? 0),
                        fat: Double(fatValue ?? 0),
                        protein: Double(proteinValue ?? 0),
                        entryDate: scheduledTime
                    )
                }
                completion(success, error)
            }
        ))
    }

    /// Records who sent the bolus once the command is on its way, so the bolus is labeled with the sender.
    static func recordingBolus(_ units: Double, _ completion: @escaping (Bool, String?) -> Void) -> (Bool, String?) -> Void {
        { success, error in
            if success, units > 0 {
                RemoteBolusAttribution.shared.recordSent(units: units)
            }
            completion(success, error)
        }
    }

    /// A bolus command with a command id of its own, so Trio enacts it at most once.
    static func bolusPayload(
        user: String,
        bolusAmount: Decimal,
        knownThroughID: String?,
        returnNotification: ReturnNotificationInfo?,
        now: Date = Date(),
        commandID: String = UUID().uuidString
    ) -> CommandPayload {
        CommandPayload(
            user: user,
            commandType: .bolus,
            timestamp: now.timeIntervalSince1970,
            bolusAmount: bolusAmount,
            commandID: commandID,
            knownThroughID: knownThroughID,
            returnNotification: returnNotification
        )
    }

    /// A meal command with a command id of its own, so Trio enacts it at most once.
    static func mealPayload(
        user: String,
        bolusAmount: Decimal?,
        carbs: Int?,
        protein: Int?,
        fat: Int?,
        scheduledTime: TimeInterval?,
        knownThroughID: String?,
        returnNotification: ReturnNotificationInfo?,
        now: Date = Date(),
        commandID: String = UUID().uuidString
    ) -> CommandPayload {
        CommandPayload(
            user: user,
            commandType: .meal,
            timestamp: now.timeIntervalSince1970,
            bolusAmount: bolusAmount,
            carbs: carbs,
            protein: protein,
            fat: fat,
            scheduledTime: scheduledTime,
            commandID: commandID,
            knownThroughID: knownThroughID,
            returnNotification: returnNotification
        )
    }

    /// Trio confirms edit/delete through a return notification, so LoopFollow's own APNs credentials are required.
    func sendDeleteMealPushNotification(mealID: String, commandID: String, completion: @escaping (Bool, String?) -> Void) {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, Self.returnNotificationRequiredMessage)
            return
        }
        let payload = CommandPayload(
            user: user,
            commandType: .deleteMeal,
            timestamp: Date().timeIntervalSince1970,
            commandID: commandID,
            mealID: mealID,
            returnNotification: returnNotification
        )
        sendEncryptedCommand(payload: payload, completion: completion)
    }

    func sendEditMealPushNotification(
        mealID: String,
        commandID: String,
        carbs: Int,
        fat: Int,
        protein: Int,
        scheduledTime: Date,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard carbs >= 0, fat >= 0, protein >= 0, carbs > 0 || fat > 0 || protein > 0 else {
            completion(false, "No nutrient data provided. At least one of carbs, fat, or protein must be greater than 0.")
            return
        }
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, Self.returnNotificationRequiredMessage)
            return
        }
        let payload = CommandPayload(
            user: user,
            commandType: .editMeal,
            timestamp: Date().timeIntervalSince1970,
            carbs: carbs,
            protein: protein,
            fat: fat,
            scheduledTime: scheduledTime.timeIntervalSince1970,
            commandID: commandID,
            mealID: mealID,
            returnNotification: returnNotification
        )
        sendEncryptedCommand(payload: payload, completion: completion)
    }

    /// Fork: remote CGM calibration. Trio's two replies carry the command id, which matches them to it.
    func sendCalibrationPushNotification(glucose: Int, measuredAt: Date, commandID: String, completion: @escaping (Bool, String?) -> Void) {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, "Calibrating needs LoopFollow's own APNS credentials so Trio can report the result. Configure them in App Settings → APN.")
            return
        }
        var payload = CommandPayload(
            user: user,
            commandType: .calibrate,
            timestamp: Date().timeIntervalSince1970,
            commandID: commandID,
            returnNotification: returnNotification
        )
        payload.calibrationGlucose = glucose
        payload.measuredAt = measuredAt.timeIntervalSince1970
        sendEncryptedCommand(payload: payload, completion: completion)
    }

    /// Fork: turns Trio's glucose smoothing on or off. Trio replies with the state after the command.
    func sendSmoothingPushNotification(enabled: Bool, commandID: String, completion: @escaping (Bool, String?) -> Void) {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, "Changing smoothing needs LoopFollow's own APNS credentials so Trio can confirm the result. Configure them in App Settings → APN.")
            return
        }
        var payload = CommandPayload(
            user: user,
            commandType: .setSmoothing,
            timestamp: Date().timeIntervalSince1970,
            commandID: commandID,
            returnNotification: returnNotification
        )
        payload.enabled = enabled
        sendEncryptedCommand(payload: payload, completion: completion)
    }

    /// Fork: makes the secondary Dexcom G6 sensor the one Trio loops from. Trio replies with its two sensors
    /// after the command.
    func sendSensorSwapPushNotification(transmitter: String, commandID: String, completion: @escaping (Bool, String?) -> Void) {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, "Swapping sensors needs LoopFollow's own APNS credentials so Trio can report the result. Configure them in App Settings → APN.")
            return
        }
        let payload = Self.sensorSwapPayload(user: user, transmitter: transmitter, commandID: commandID, returnNotification: returnNotification)
        sendEncryptedCommand(payload: payload, completion: completion)
    }

    /// Fork: a swap_sensor command. It names the transmitter to end up looping from, so Trio changes
    /// nothing when the command arrives twice or Trio already loops from it.
    static func sensorSwapPayload(
        user: String,
        transmitter: String,
        commandID: String,
        returnNotification: ReturnNotificationInfo?,
        now: Date = Date()
    ) -> CommandPayload {
        var payload = CommandPayload(
            user: user,
            commandType: .swapSensor,
            timestamp: now.timeIntervalSince1970,
            commandID: commandID,
            returnNotification: returnNotification
        )
        payload.transmitter = transmitter
        return payload
    }

    private static let returnNotificationRequiredMessage = "Editing or deleting a meal needs LoopFollow's own APNS credentials so Trio can confirm the result. Configure them in App Settings → APN."
    private static let profileReturnNotificationRequiredMessage = "Profile commands need LoopFollow's own APNS credentials so Trio can confirm the result. Configure them in App Settings → APN."

    func sendProfileSwitchPushNotification(name: String, fingerprint: String, commandID: String, completion: @escaping (Bool, String?) -> Void) {
        sendProfileCommand(commandType: .switchProfile, name: name, baseFingerprint: fingerprint, commandID: commandID, completion: completion)
    }

    /// Creates `name` when `originalName` is nil; otherwise updates `originalName`, which Trio only changes while
    /// its values still have `baseFingerprint`.
    func sendProfileSavePushNotification(
        name: String,
        originalName: String?,
        baseFingerprint: String?,
        values: TherapyProfileValues,
        commandID: String,
        completion: @escaping (Bool, String?) -> Void
    ) {
        sendProfileCommand(
            commandType: .saveProfile,
            name: name,
            originalName: originalName,
            baseFingerprint: baseFingerprint,
            values: values,
            commandID: commandID,
            completion: completion
        )
    }

    func sendProfileDeletePushNotification(name: String, fingerprint: String, commandID: String, completion: @escaping (Bool, String?) -> Void) {
        sendProfileCommand(commandType: .deleteProfile, name: name, baseFingerprint: fingerprint, commandID: commandID, completion: completion)
    }

    /// Replaces Trio's scheduled switches, which Trio only does while its list has `baseFingerprint`.
    func sendScheduledSwitchesSavePushNotification(
        entries: [ScheduledProfileSwitch],
        baseFingerprint: String,
        commandID: String,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, Self.profileReturnNotificationRequiredMessage)
            return
        }
        LogManager.shared.log(category: .apns, message: "Sending \(TRCCommandType.saveScheduledSwitches.rawValue) base=\(baseFingerprint) new=\(ScheduledProfileSwitch.fingerprint(entries))")
        let payload = scheduledSwitchesPayload(entries: entries, baseFingerprint: baseFingerprint, commandID: commandID, returnNotification: returnNotification)
        sendEncryptedCommand(payload: payload, tooLargeMessage: ScheduledSwitchesPushSize.tooLargeMessage, completion: completion)
    }

    /// The size of the push a scheduled switches save would send. Nil when it can not be built.
    func scheduledSwitchesSavePushSize(entries: [ScheduledProfileSwitch], baseFingerprint: String) -> Int? {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else { return nil }
        let payload = scheduledSwitchesPayload(entries: entries, baseFingerprint: baseFingerprint, commandID: UUID().uuidString, returnNotification: returnNotification)
        return try? encryptedBody(payload).count
    }

    private func scheduledSwitchesPayload(
        entries: [ScheduledProfileSwitch],
        baseFingerprint: String,
        commandID: String,
        returnNotification: ReturnNotificationInfo
    ) -> CommandPayload {
        CommandPayload(
            user: user,
            commandType: .saveScheduledSwitches,
            timestamp: Date().timeIntervalSince1970,
            commandID: commandID,
            baseFingerprint: baseFingerprint,
            scheduledSwitches: entries,
            returnNotification: returnNotification
        )
    }

    /// The size of the push a profile save would send. Nil when it can not be built.
    func profileSavePushSize(name: String, originalName: String?, baseFingerprint: String?, values: TherapyProfileValues) -> Int? {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else { return nil }
        let payload = profilePayload(
            commandType: .saveProfile,
            name: name,
            originalName: originalName,
            baseFingerprint: baseFingerprint,
            values: values,
            commandID: UUID().uuidString,
            returnNotification: returnNotification
        )
        return try? encryptedBody(payload).count
    }

    private func profilePayload(
        commandType: TRCCommandType,
        name: String,
        originalName: String? = nil,
        baseFingerprint: String?,
        values: TherapyProfileValues? = nil,
        commandID: String,
        returnNotification: ReturnNotificationInfo
    ) -> CommandPayload {
        CommandPayload(
            user: user,
            commandType: commandType,
            timestamp: Date().timeIntervalSince1970,
            commandID: commandID,
            profileName: name,
            originalProfileName: originalName,
            baseFingerprint: baseFingerprint,
            profile: values,
            returnNotification: returnNotification
        )
    }

    private func sendProfileCommand(
        commandType: TRCCommandType,
        name: String,
        originalName: String? = nil,
        baseFingerprint: String?,
        values: TherapyProfileValues? = nil,
        commandID: String,
        completion: @escaping (Bool, String?) -> Void
    ) {
        guard let returnNotification = ReturnNotificationInfo.loopFollow() else {
            completion(false, Self.profileReturnNotificationRequiredMessage)
            return
        }
        LogManager.shared.log(category: .apns, message: "Sending \(commandType.rawValue) base=\(baseFingerprint ?? "-")\(values.map { " new=\($0.fingerprint)" } ?? "")")
        let payload = profilePayload(
            commandType: commandType,
            name: name,
            originalName: originalName,
            baseFingerprint: baseFingerprint,
            values: values,
            commandID: commandID,
            returnNotification: returnNotification
        )
        sendEncryptedCommand(payload: payload, tooLargeMessage: values == nil ? nil : ProfilePushSize.tooLargeMessage, completion: completion)
    }

    private func validateCredentials() -> [String]? {
        var errors = [String]()
        let keyIdPattern = "^[A-Z0-9]{10}$"
        if !matchesRegex(keyId, pattern: keyIdPattern) {
            errors.append("APNS Key ID (\(keyId)) must be 10 uppercase alphanumeric characters.")
        }
        let teamIdPattern = "^[A-Z0-9]{10}$"
        if !matchesRegex(teamId, pattern: teamIdPattern) {
            errors.append("Team ID (\(teamId)) must be 10 uppercase alphanumeric characters.")
        }
        if !apnsKey.contains("-----BEGIN PRIVATE KEY-----") || !apnsKey.contains("-----END PRIVATE KEY-----") {
            errors.append("APNS Key must be a valid PEM-formatted private key.")
        } else {
            if let keyData = extractKeyData(from: apnsKey) {
                if Data(base64Encoded: keyData) == nil {
                    errors.append("APNS Key contains invalid Base64 key data.")
                }
            } else {
                errors.append("APNS Key has invalid formatting.")
            }
        }
        return errors.isEmpty ? nil : errors
    }

    private func matchesRegex(_ text: String, pattern: String) -> Bool {
        let regex = try? NSRegularExpression(pattern: pattern)
        let range = NSRange(location: 0, length: text.utf16.count)
        return regex?.firstMatch(in: text, options: [], range: range) != nil
    }

    private func extractKeyData(from pemString: String) -> String? {
        let lines = pemString.components(separatedBy: "\n")
        guard let startIndex = lines.firstIndex(of: "-----BEGIN PRIVATE KEY-----"),
              let endIndex = lines.firstIndex(of: "-----END PRIVATE KEY-----"),
              startIndex < endIndex
        else {
            return nil
        }
        let keyLines = lines[(startIndex + 1) ..< endIndex]
        return keyLines.joined()
    }

    /// The push body: the payload encrypted with the shared secret.
    private func encryptedBody(_ payload: CommandPayload) throws -> Data {
        guard let messenger = SecureMessenger(sharedSecret: sharedSecret) else {
            throw EncryptionError.invalidSharedSecret
        }
        let encryptedDataString = try messenger.encrypt(payload)
        return try JSONEncoder().encode(EncryptedPushMessage(encryptedData: encryptedDataString, commandType: payload.commandType))
    }

    private enum EncryptionError: LocalizedError {
        case invalidSharedSecret

        var errorDescription: String? {
            "Failed to initialize security module. Check shared secret."
        }
    }

    /// `tooLargeMessage` explains a push over the APNs size limit; such a push is never sent.
    private func sendEncryptedCommand(payload: CommandPayload, tooLargeMessage: ((Int) -> String)? = nil, completion: @escaping (Bool, String?) -> Void) {
        sendEncryptedCommand(payload: payload, tooLargeMessage: tooLargeMessage, retryOnStaleToken: true) { success, error in
            // Fork: Apple taking a command is newer news about the token than Trio's last check of it.
            if success {
                DispatchQueue.main.async {
                    Storage.shared.trioPushAcceptedToken.value = Storage.shared.deviceToken.value
                    Storage.shared.trioPushAcceptedAt.value = Date()
                }
            }
            completion(success, error)
        }
    }

    /// When Trio is rebuilt or reinstalled it gets a new push token, and APNs
    /// rejects the old one. Nothing was delivered, so re-read the token from
    /// Nightscout and, if Trio has uploaded a new one, send once more.
    private func sendEncryptedCommand(payload: CommandPayload, tooLargeMessage: ((Int) -> String)?, retryOnStaleToken: Bool, completion: @escaping (Bool, String?) -> Void) {
        let sentToken = deviceToken
        let sentProduction = productionEnvironment
        let finish: (Bool, String?) -> Void = { success, error in
            guard !success, retryOnStaleToken, APNSDelivery.isStaleToken(error) else {
                completion(success, error)
                return
            }
            LogManager.shared.log(category: .apns, message: "Trio's push token was rejected; reloading the Nightscout profile")
            DispatchQueue.main.async {
                guard let main = MainViewController.shared else {
                    completion(false, Self.staleTokenFailure())
                    return
                }
                main.webLoadNSProfile {
                    let changed = !self.deviceToken.isEmpty &&
                        (self.deviceToken != sentToken || self.productionEnvironment != sentProduction)
                    if changed {
                        LogManager.shared.log(category: .apns, message: "Found a new Trio push token; sending again")
                        self.sendEncryptedCommand(payload: payload, tooLargeMessage: tooLargeMessage, retryOnStaleToken: false, completion: completion)
                        return
                    }
                    // Fork: same token and environment. Apple's servers do not always agree about a token,
                    // and a sender stays with one server through its connection, so ask on fresh connections first.
                    self.sendOnFreshConnections(payload: payload, tooLargeMessage: tooLargeMessage) { success, error in
                        if success {
                            completion(true, nil)
                            return
                        }
                        // Anything but another refusal of the token (a timeout, say) may have been
                        // delivered, so nothing more is sent.
                        guard APNSFreshConnectionRetry.wasRefused(success: success, error: error) else {
                            completion(false, error)
                            return
                        }
                        // Same token: Trio may have reported the wrong APNs environment.
                        // Every send so far was refused, so trying the other one can't deliver twice.
                        let other = !sentProduction
                        LogManager.shared.log(category: .apns, message: "Trying Trio's token on the \(other ? "production" : "sandbox") APNs environment")
                        self.sendEncryptedCommandOnce(payload: payload, tooLargeMessage: tooLargeMessage, production: other) { success, error in
                            guard success else {
                                completion(false, APNSDelivery.isStaleToken(error) ? Self.staleTokenFailure() : error)
                                return
                            }
                            LogManager.shared.log(category: .apns, message: "Trio's token works on the \(other ? "production" : "sandbox") environment; using it from now on")
                            DispatchQueue.main.async {
                                Storage.shared.apnsEnvironmentFlippedToken.value = sentToken
                                Storage.shared.productionEnvironment.value = other
                            }
                            completion(true, nil)
                        }
                    }
                }
            }
        }
        sendEncryptedCommandOnce(payload: payload, tooLargeMessage: tooLargeMessage, completion: finish)
    }

    /// Fork: the same push again, each try on a connection of its own (see `APNSFreshConnectionRetry`).
    private func sendOnFreshConnections(payload: CommandPayload, tooLargeMessage: ((Int) -> String)?, completion: @escaping (Bool, String?) -> Void) {
        APNSFreshConnectionRetry.run(
            wait: { delay, next in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: next) },
            attempt: { number, done in
                LogManager.shared.log(category: .apns, message: "Same Trio push token; fresh connection try \(number) of \(APNSFreshConnectionRetry.tries)")
                // Ephemeral and not the shared session: no connection is carried over from the refused send.
                let session = URLSession(configuration: .ephemeral)
                self.sendEncryptedCommandOnce(payload: payload, tooLargeMessage: tooLargeMessage, session: session) { success, error in
                    session.finishTasksAndInvalidate()
                    done(success, error)
                }
            },
            completion: { success, error, used in
                if success {
                    LogManager.shared.log(category: .apns, message: "Fresh connection try \(used) of \(APNSFreshConnectionRetry.tries) was accepted, after the first send was refused for the same token")
                } else if APNSFreshConnectionRetry.wasRefused(success: success, error: error) {
                    LogManager.shared.log(category: .apns, message: "All \(used) fresh connection tries were refused for the same token")
                } else {
                    LogManager.shared.log(category: .apns, message: "Fresh connection try \(used) ended without a refusal; not sending again")
                }
                completion(success, error)
            }
        )
    }

    /// Fork: the stale-token message; or, when Trio has reported the rejection itself, that it is recovering;
    /// or, when Trio reports its token as working, that Apple's push service is the one refusing it.
    /// Read after the profile reload, so it goes by what Trio says now.
    static func staleTokenFailure() -> String {
        TrioPushToken.failedSendMessage(
            status: TrioPushToken.Status(Storage.shared.trioPushTokenStatus.value),
            checkedAt: Storage.shared.trioPushTokenCheckedAt.value,
            fallback: staleTokenMessage
        )
    }

    static let staleTokenMessage = "Trio's push token in Nightscout is out of date, so nothing was sent. Open Trio on the looping phone so it uploads its new token, wait a minute, then try again."

    private func sendEncryptedCommandOnce(payload: CommandPayload, tooLargeMessage: ((Int) -> String)?, production: Bool? = nil, session: URLSession = .shared, completion: @escaping (Bool, String?) -> Void) {
        var missingFields = [String]()
        if sharedSecret.isEmpty { missingFields.append("sharedSecret") }
        if apnsKey.isEmpty { missingFields.append("apnsKey") }
        if keyId.isEmpty { missingFields.append("keyId") }
        if user.isEmpty { missingFields.append("user") }
        if deviceToken.isEmpty { missingFields.append("deviceToken") }
        if bundleId.isEmpty { missingFields.append("bundleId") }
        if teamId.isEmpty { missingFields.append("teamId") }

        if !missingFields.isEmpty {
            let errorMessage = "Missing required fields for command: \(missingFields.joined(separator: ", "))"
            LogManager.shared.log(category: .apns, message: errorMessage)
            completion(false, errorMessage)
            return
        }

        if let validationErrors = validateCredentials() {
            let errorMessage = "Credential validation failed: \(validationErrors.joined(separator: ", "))"
            LogManager.shared.log(category: .apns, message: errorMessage)
            completion(false, errorMessage)
            return
        }

        do {
            let body = try encryptedBody(payload)
            if let tooLargeMessage, body.count > APNSDelivery.maxPayloadBytes {
                LogManager.shared.log(category: .apns, message: "Command not sent: \(body.count) bytes")
                completion(false, tooLargeMessage(body.count))
                return
            }

            APNSDelivery.send(
                body: body,
                deviceToken: deviceToken,
                topic: bundleId,
                production: production ?? productionEnvironment,
                keyId: keyId,
                teamId: teamId,
                apnsKey: apnsKey,
                expiration: "600",
                collapseID: payload.apnsCollapseID,
                session: session,
                completion: completion
            )
        } catch {
            let errorMessage = "Failed to encode or encrypt push message: \(error.localizedDescription)"
            LogManager.shared.log(category: .apns, message: errorMessage)
            completion(false, errorMessage)
        }
    }
}
