// LoopFollow
// WatchRemoteService.swift

import CryptoKit
import Foundation
import UserNotifications
import WatchConnectivity
import WatchKit

class WatchRemoteService {
    // MARK: - Local Notification Helper

    static func postLocalNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        WKInterfaceDevice.current().play(.notification)
    }

    // MARK: - Public API

    /// `reminderMinutes` sets the meal reminder, which starts when Trio confirms the bolus;
    /// `reminderCarbs` are the carbs of the meal sent after it, for the reminder's text.
    static func sendBolus(amount: Double, config: WatchConfig, reminderMinutes: Int? = nil, reminderCarbs: Int = 0,
                          completion: @escaping (Bool, String?) -> Void)
    {
        switch config.remoteType {
        case "Trio Remote Control":
            let ringsOnWatch = reminderRingsOnWatch(reminderMinutes, config: config)
            let commandID = MealReminder.commandID(reminderMinutes: reminderMinutes, ringsOnWatch: ringsOnWatch)
            let payload = TRCPayload(
                user: config.trcUser,
                commandType: "bolus",
                timestamp: Date().timeIntervalSince1970,
                bolusAmount: amount,
                returnNotification: makeReturnNotificationInfo(config: config),
                commandID: commandID
            )
            let sentAt = Date()
            if ringsOnWatch, let reminderMinutes {
                recordReminder(commandID: commandID, commandType: "bolus", minutes: reminderMinutes,
                               carbs: Double(reminderCarbs), bolus: amount, sentAt: sentAt)
            }
            sendTRCCommand(payload: payload, config: config) { success, error in
                if success {
                    // The iPhone writes the note that labels this bolus with its sender.
                    WCSession.default.transferUserInfo(["remoteBolusSent": [
                        "units": amount,
                        "date": sentAt.timeIntervalSince1970,
                        "sender": config.trcUser,
                    ]])
                    if let reminderMinutes {
                        tellPhoneAboutReminder(commandID: commandID, commandType: "bolus", minutes: reminderMinutes,
                                               carbs: Double(reminderCarbs), bolus: amount, sentAt: sentAt)
                    }
                } else if ringsOnWatch {
                    dropReminder(commandID: commandID)
                }
                completion(success, error)
            }
        case "Nightscout":
            let body: [String: Any] = [
                "enteredBy": "LoopFollow Watch",
                "eventType": "Correction Bolus",
                "insulin": amount,
                "created_at": ISO8601DateFormatter().string(from: Date()),
            ]
            postNightscoutTreatment(body: body, config: config, completion: completion)
        default:
            completion(false, "Remote type not supported")
        }
    }

    /// `reminderMinutes` sets the meal reminder, which starts when Trio confirms the meal.
    static func sendMeal(carbs: Int, protein: Int? = nil, fat: Int? = nil, entryTime: Date? = nil, config: WatchConfig,
                         reminderMinutes: Int? = nil, completion: @escaping (Bool, String?) -> Void)
    {
        let timestamp = entryTime ?? Date()
        switch config.remoteType {
        case "Trio Remote Control":
            let ringsOnWatch = reminderRingsOnWatch(reminderMinutes, config: config)
            let commandID = MealReminder.commandID(reminderMinutes: reminderMinutes, ringsOnWatch: ringsOnWatch)
            var payload = TRCPayload(
                user: config.trcUser,
                commandType: "meal",
                timestamp: Date().timeIntervalSince1970,
                carbs: carbs,
                returnNotification: makeReturnNotificationInfo(config: config),
                commandID: commandID
            )
            payload.protein = protein
            payload.fat = fat
            if let entryTime = entryTime {
                payload.scheduledTime = entryTime.timeIntervalSince1970
            }
            let sentAt = Date()
            if ringsOnWatch, let reminderMinutes {
                recordReminder(commandID: commandID, commandType: "meal", minutes: reminderMinutes,
                               carbs: Double(carbs), bolus: 0, sentAt: sentAt)
            }
            sendTRCCommand(payload: payload, config: config) { success, error in
                if success {
                    // The iPhone writes the note that labels this meal with its sender.
                    var meal: [String: Any] = [
                        "carbs": carbs, "fat": fat ?? 0, "protein": protein ?? 0,
                        "date": sentAt.timeIntervalSince1970, "sender": config.trcUser,
                    ]
                    if let entryTime { meal["entryDate"] = entryTime.timeIntervalSince1970 }
                    WCSession.default.transferUserInfo(["remoteMealSent": meal])
                    if let reminderMinutes {
                        tellPhoneAboutReminder(commandID: commandID, commandType: "meal", minutes: reminderMinutes,
                                               carbs: Double(carbs), bolus: 0, sentAt: sentAt)
                    }
                } else if ringsOnWatch {
                    dropReminder(commandID: commandID)
                }
                completion(success, error)
            }
        case "Nightscout":
            var body: [String: Any] = [
                "enteredBy": "LoopFollow Watch",
                "eventType": "Meal Bolus",
                "carbs": carbs,
                "created_at": ISO8601DateFormatter().string(from: timestamp),
            ]
            if let protein = protein { body["protein"] = protein }
            if let fat = fat { body["fat"] = fat }
            postNightscoutTreatment(body: body, config: config, completion: completion)
        default:
            completion(false, "Remote type not supported")
        }
    }

    static func sendTempTarget(target: Int, duration: Int, config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        switch config.remoteType {
        case "Trio Remote Control":
            let payload = TRCPayload(
                user: config.trcUser,
                commandType: "temp_target",
                timestamp: Date().timeIntervalSince1970,
                target: target,
                duration: duration,
                returnNotification: makeReturnNotificationInfo(config: config)
            )
            sendTRCCommand(payload: payload, config: config, completion: completion)
        case "Nightscout":
            let body: [String: Any] = [
                "enteredBy": "LoopFollow Watch",
                "eventType": "Temporary Target",
                "reason": "Manual",
                "targetTop": Double(target),
                "targetBottom": Double(target),
                "duration": duration,
                "created_at": ISO8601DateFormatter().string(from: Date()),
            ]
            postNightscoutTreatment(body: body, config: config, completion: completion)
        default:
            completion(false, "Remote type not supported")
        }
    }

    static func cancelTempTarget(config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        switch config.remoteType {
        case "Trio Remote Control":
            let payload = TRCPayload(
                user: config.trcUser,
                commandType: "cancel_temp_target",
                timestamp: Date().timeIntervalSince1970,
                returnNotification: makeReturnNotificationInfo(config: config)
            )
            sendTRCCommand(payload: payload, config: config, completion: completion)
        case "Nightscout":
            let body: [String: Any] = [
                "enteredBy": "LoopFollow Watch",
                "eventType": "Temporary Target",
                "reason": "Manual",
                "duration": 0,
                "created_at": ISO8601DateFormatter().string(from: Date()),
            ]
            postNightscoutTreatment(body: body, config: config, completion: completion)
        default:
            completion(false, "Remote type not supported")
        }
    }

    static func sendOverride(name: String, config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        switch config.remoteType {
        case "Trio Remote Control":
            let payload = TRCPayload(
                user: config.trcUser,
                commandType: "start_override",
                timestamp: Date().timeIntervalSince1970,
                overrideName: name,
                returnNotification: makeReturnNotificationInfo(config: config)
            )
            let sentAt = Date()
            sendTRCCommand(payload: payload, config: config) { success, error in
                if success {
                    WCSession.default.transferUserInfo(["remoteOverrideSent": [
                        "name": name, "date": sentAt.timeIntervalSince1970, "sender": config.trcUser,
                    ]])
                }
                completion(success, error)
            }
        default:
            completion(false, "Remote type not supported for overrides")
        }
    }

    static func cancelOverride(config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        switch config.remoteType {
        case "Trio Remote Control":
            let payload = TRCPayload(
                user: config.trcUser,
                commandType: "cancel_override",
                timestamp: Date().timeIntervalSince1970,
                returnNotification: makeReturnNotificationInfo(config: config)
            )
            sendTRCCommand(payload: payload, config: config, completion: completion)
        default:
            completion(false, "Remote type not supported for overrides")
        }
    }

    // MARK: - TRC (Trio Remote Control) via APNS

    private struct TRCPayload: Encodable {
        var user: String
        var commandType: String
        var timestamp: TimeInterval

        var bolusAmount: Double?
        var target: Int?
        var duration: Int?
        var carbs: Int?
        var protein: Int?
        var fat: Int?
        var overrideName: String?
        var scheduledTime: TimeInterval?
        var returnNotification: ReturnNotificationInfo?
        /// This watch's own address, set for every command: Trio replies here as well as to
        /// the iPhone, so the reply reaches the watch when the iPhone is not with it.
        var watchReturnNotification: ReturnNotificationInfo?
        /// Bolus and meal commands only. Trio enacts a command id once and echoes it in its
        /// reply; a meal reminder's minutes ride at its end.
        var commandID: String?

        struct ReturnNotificationInfo: Encodable {
            let productionEnvironment: Bool
            let deviceToken: String
            let bundleId: String
            let teamId: String
            let keyId: String
            let apnsKey: String

            enum CodingKeys: String, CodingKey {
                case productionEnvironment = "production_environment"
                case deviceToken = "device_token"
                case bundleId = "bundle_id"
                case teamId = "team_id"
                case keyId = "key_id"
                case apnsKey = "apns_key"
            }
        }

        enum CodingKeys: String, CodingKey {
            case user
            case commandType = "command_type"
            case timestamp
            case bolusAmount = "bolus_amount"
            case target, duration, carbs, protein, fat, overrideName
            case scheduledTime = "scheduled_time"
            case returnNotification = "return_notification"
            case watchReturnNotification = "watch_return_notification"
            case commandID = "command_id"
        }
    }

    /// Whether this watch rings the reminder of a command it sends: when Trio can reply to the
    /// watch itself. Otherwise the iPhone rings it, as it does for its own commands.
    private static func reminderRingsOnWatch(_ minutes: Int?, config: WatchConfig) -> Bool {
        minutes != nil && makeWatchReturnNotificationInfo(config: config) != nil
    }

    /// Records the reminder the watch rings for a command before the command goes out, so
    /// Trio's reply finds it with its amounts.
    private static func recordReminder(commandID: String, commandType: String, minutes: Int,
                                       carbs: Double, bolus: Double, sentAt: Date)
    {
        Task { @MainActor in
            WatchMealReminders.shared.register(commandID: commandID, commandType: commandType, minutes: minutes,
                                               carbs: carbs, bolus: bolus, sentAt: sentAt)
        }
    }

    /// The command was not sent: its reminder is dropped.
    private static func dropReminder(commandID: String) {
        Task { @MainActor in WatchMealReminders.shared.end(commandID: commandID) }
    }

    /// Lets the iPhone show the reminder, with its amounts, while it waits for Trio. Trio's
    /// reply starts it on the iPhone even when this has not arrived yet.
    private static func tellPhoneAboutReminder(commandID: String, commandType: String, minutes: Int,
                                               carbs: Double, bolus: Double, sentAt: Date)
    {
        WCSession.default.transferUserInfo(["mealReminderSet": [
            "commandID": commandID,
            "commandType": commandType,
            "minutes": minutes,
            "carbs": carbs,
            "bolus": bolus,
            "date": sentAt.timeIntervalSince1970,
        ]])
    }

    /// Build the return-notification block from LF credentials in
    /// WatchConfig. Returns nil if any required field is missing —
    /// matches PushNotificationManager.createReturnNotificationInfo()
    /// behavior so Trio falls back to its default ack channel.
    private static func makeReturnNotificationInfo(config: WatchConfig) -> TRCPayload.ReturnNotificationInfo? {
        guard !config.lfDeviceToken.isEmpty,
              !config.lfApnsKey.isEmpty,
              !config.lfKeyId.isEmpty,
              !config.lfTeamId.isEmpty,
              !config.lfBundleId.isEmpty
        else {
            return nil
        }
        return TRCPayload.ReturnNotificationInfo(
            productionEnvironment: config.lfProductionEnv,
            deviceToken: config.lfDeviceToken,
            bundleId: config.lfBundleId,
            teamId: config.lfTeamId,
            keyId: config.lfKeyId,
            apnsKey: config.lfApnsKey
        )
    }

    /// The watch's own return address: its push token and bundle id with LoopFollow's APNs
    /// key, which serves every app of the team. The watch and the iPhone app are built and
    /// signed together, so they share the iPhone's APNs environment. Nil without a token.
    private static func makeWatchReturnNotificationInfo(config: WatchConfig) -> TRCPayload.ReturnNotificationInfo? {
        guard let token = WatchPushToken.current,
              let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty,
              !config.lfApnsKey.isEmpty,
              !config.lfKeyId.isEmpty,
              !config.lfTeamId.isEmpty
        else {
            return nil
        }
        return TRCPayload.ReturnNotificationInfo(
            productionEnvironment: config.lfProductionEnv,
            deviceToken: token,
            bundleId: bundleID,
            teamId: config.lfTeamId,
            keyId: config.lfKeyId,
            apnsKey: config.lfApnsKey
        )
    }

    private struct APSPayload: Encodable {
        let contentAvailable: Int = 1
        let interruptionLevel: String = "time-sensitive"
        let alert: String

        enum CodingKeys: String, CodingKey {
            case contentAvailable = "content-available"
            case interruptionLevel = "interruption-level"
            case alert
        }
    }

    private struct APNSMessage: Encodable {
        let aps: APSPayload
        let encryptedData: String

        enum CodingKeys: String, CodingKey {
            case aps
            case encryptedData = "encrypted_data"
        }
    }

    private static func sendTRCCommand(payload: TRCPayload, config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        guard !config.trcSharedSecret.isEmpty,
              !config.trcApnsKey.isEmpty,
              !config.trcKeyId.isEmpty,
              !config.trcTeamId.isEmpty,
              !config.trcDeviceToken.isEmpty,
              !config.trcBundleId.isEmpty
        else {
            completion(false, "Missing TRC credentials")
            return
        }

        var payload = payload
        payload.watchReturnNotification = makeWatchReturnNotificationInfo(config: config)

        // Encrypt payload
        guard let encryptedData = encryptPayload(payload, sharedSecret: config.trcSharedSecret) else {
            completion(false, "Encryption failed")
            return
        }
        postToTrio(encryptedData: encryptedData, commandType: payload.commandType, collapseID: payload.commandType,
                   expiration: "300", config: config, completion: completion)
    }

    /// Posts an encrypted command to Trio through APNs.
    private static func postToTrio(encryptedData: String, commandType: String, collapseID: String, expiration: String,
                                   config: WatchConfig, completion: @escaping (Bool, String?) -> Void)
    {
        // Sign JWT (cached for 55 min — see jwtCache above)
        guard let jwt = cachedJWT(keyId: config.trcKeyId, teamId: config.trcTeamId, apnsKey: config.trcApnsKey) else {
            completion(false, "JWT signing failed")
            return
        }

        // Build APNS request
        let host = config.trcProductionEnv ? "api.push.apple.com" : "api.sandbox.push.apple.com"
        guard let url = URL(string: "https://\(host)/3/device/\(config.trcDeviceToken)") else {
            completion(false, "Invalid APNS URL")
            return
        }

        let message = APNSMessage(
            aps: APSPayload(alert: "Remote Command: \(commandType)"),
            encryptedData: encryptedData
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("bearer \(jwt)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("10", forHTTPHeaderField: "apns-priority")
        request.setValue(expiration, forHTTPHeaderField: "apns-expiration")
        request.setValue(config.trcBundleId, forHTTPHeaderField: "apns-topic")
        request.setValue("alert", forHTTPHeaderField: "apns-push-type")
        request.setValue(collapseID, forHTTPHeaderField: "apns-collapse-id")
        request.httpBody = try? JSONEncoder().encode(message)

        URLSession.shared.dataTask(with: request) { _, response, error in
            DispatchQueue.main.async {
                if let error = error {
                    completion(false, error.localizedDescription)
                    return
                }
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    WatchTrioPushTokenWarning.accepted(token: config.trcDeviceToken) // Fork
                    completion(true, nil)
                } else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if code == 403 {
                        // Stale or invalid JWT — drop the cache so the
                        // next send re-signs.
                        invalidateJWTCache()
                    }
                    if code == 410 || code == 400 {
                        // Trio's push token is no longer valid (410) or not one
                        // Apple recognizes (400): Trio was rebuilt or reinstalled
                        // and has a new one. Ask the iPhone to re-read it from
                        // Nightscout; the new token comes back with the config.
                        WatchSessionManager.shared.requestConfigFromPhone(refreshProfile: true)
                        // Fork: when Trio has reported the rejection itself, it knows and is recovering.
                        completion(false, TrioPushToken.failedSendMessage(
                            status: TrioPushToken.Status(config.trcTokenStatus),
                            checkedAt: config.trcTokenCheckedAt > 0 ? Date(timeIntervalSince1970: config.trcTokenCheckedAt) : nil,
                            fallback: "Trio's push token was refused (APNS \(code)). Getting Trio's latest from the iPhone. If this repeats, open Trio on the looping phone."
                        ))
                        return
                    }
                    completion(false, "APNS error: \(code)")
                }
            }
        }.resume()
    }

    // MARK: - Profile commands to Trio

    /// Whether this watch can send profile commands to Trio itself: Trio's credentials are here and Trio can reply
    /// to the watch.
    static func canSendTrioProfileCommands(config: WatchConfig) -> Bool {
        config.remoteType == "Trio Remote Control" && hasTrioCredentials(config) && watchReturnAddress(config: config) != nil
    }

    private static func hasTrioCredentials(_ config: WatchConfig) -> Bool {
        !config.trcSharedSecret.isEmpty && !config.trcApnsKey.isEmpty && !config.trcKeyId.isEmpty &&
            !config.trcTeamId.isEmpty && !config.trcDeviceToken.isEmpty && !config.trcBundleId.isEmpty
    }

    /// The iPhone's return address for Trio's reply, as the iPhone sends it.
    static func phoneReturnAddress(config: WatchConfig) -> ReturnNotificationInfo? {
        makeReturnNotificationInfo(config: config).map(returnAddress)
    }

    /// This watch's return address for Trio's reply.
    static func watchReturnAddress(config: WatchConfig) -> ReturnNotificationInfo? {
        makeWatchReturnNotificationInfo(config: config).map(returnAddress)
    }

    private static func returnAddress(_ info: TRCPayload.ReturnNotificationInfo) -> ReturnNotificationInfo {
        ReturnNotificationInfo(productionEnvironment: info.productionEnvironment, deviceToken: info.deviceToken,
                               bundleId: info.bundleId, teamId: info.teamId, keyId: info.keyId, apnsKey: info.apnsKey)
    }

    /// The APNs body a profile command would be sent in, or nil when it can not be built.
    private static func trioBody(_ payload: CommandPayload, config: WatchConfig) -> (encryptedData: String, body: Data)? {
        guard let encryptedData = encryptPayload(payload, sharedSecret: config.trcSharedSecret) else { return nil }
        let message = APNSMessage(aps: APSPayload(alert: "Remote Command: \(payload.commandType.rawValue)"), encryptedData: encryptedData)
        guard let body = try? JSONEncoder().encode(message) else { return nil }
        return (encryptedData, body)
    }

    /// The size of the push a profile command is sent in.
    static func trioPushSize(_ payload: CommandPayload, config: WatchConfig) -> Int? {
        trioBody(payload, config: config)?.body.count
    }

    /// Sends a profile command to Trio. `payload` carries its command id, which Trio echoes in its reply.
    static func sendTrioProfileCommand(_ payload: CommandPayload, config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        guard hasTrioCredentials(config) else {
            completion(false, "Missing TRC credentials")
            return
        }
        guard let built = trioBody(payload, config: config) else {
            completion(false, "Encryption failed")
            return
        }
        guard built.body.count <= APNSDelivery.maxPayloadBytes else {
            completion(false, ProfilePushSize.tooLargeMessage(built.body.count))
            return
        }
        postToTrio(encryptedData: built.encryptedData, commandType: payload.commandType.rawValue,
                   collapseID: payload.apnsCollapseID, expiration: "600", config: config, completion: completion)
    }

    // MARK: - CryptoKit AES-GCM Encryption

    private static func encryptPayload<T: Encodable>(_ payload: T, sharedSecret: String) -> String? {
        guard let secretData = sharedSecret.data(using: .utf8) else { return nil }
        let keyHash = SHA256.hash(data: secretData)
        let symmetricKey = SymmetricKey(data: keyHash)

        guard let payloadData = try? JSONEncoder().encode(payload) else { return nil }

        guard let sealedBox = try? AES.GCM.seal(payloadData, using: symmetricKey) else { return nil }

        // Format: nonce (12 bytes) + ciphertext + tag (16 bytes) — matches CryptoSwift GCM combined mode
        guard let combined = sealedBox.combined else { return nil }
        return combined.base64EncodedString()
    }

    // MARK: - CryptoKit P256 JWT Signing

    /// 55-minute JWT cache. APNS rejects JWTs older than 1 hour, so we
    /// regenerate a few minutes before the boundary. Keyed by
    /// "keyId:teamId" so distinct credentials (e.g. LF vs remote) don't
    /// collide. Mirrors JWTManager.shared on the phone.
    private static let jwtTTL: TimeInterval = 55 * 60
    private static var jwtCache: [String: (token: String, expiresAt: Date)] = [:]
    private static let jwtCacheQueue = DispatchQueue(label: "com.loopfollow.watch.jwtCache")

    private static func cachedJWT(keyId: String, teamId: String, apnsKey: String) -> String? {
        let cacheKey = "\(keyId):\(teamId)"
        if let entry = jwtCacheQueue.sync(execute: { jwtCache[cacheKey] }),
           entry.expiresAt > Date()
        {
            return entry.token
        }
        guard let fresh = signJWT(keyId: keyId, teamId: teamId, apnsKey: apnsKey) else {
            return nil
        }
        let expiresAt = Date().addingTimeInterval(jwtTTL)
        jwtCacheQueue.sync { jwtCache[cacheKey] = (fresh, expiresAt) }
        return fresh
    }

    /// Drop cached JWTs. Call when APNS returns 403 so the next send
    /// signs fresh credentials.
    private static func invalidateJWTCache() {
        jwtCacheQueue.sync { jwtCache.removeAll() }
    }

    private static func signJWT(keyId: String, teamId: String, apnsKey: String) -> String? {
        // Extract raw key data from PEM
        let lines = apnsKey.components(separatedBy: "\n")
            .filter { !$0.hasPrefix("-----") && !$0.isEmpty }
        let base64Key = lines.joined()
        guard let keyData = Data(base64Encoded: base64Key) else { return nil }

        guard let privateKey = try? P256.Signing.PrivateKey(derRepresentation: keyData) else { return nil }

        // Header
        let header = #"{"alg":"ES256","kid":"\#(keyId)"}"#
        // Claims
        let claims = #"{"iss":"\#(teamId)","iat":\#(Int(Date().timeIntervalSince1970))}"#

        guard let headerData = header.data(using: .utf8),
              let claimsData = claims.data(using: .utf8)
        else { return nil }

        let headerB64 = base64URLEncode(headerData)
        let claimsB64 = base64URLEncode(claimsData)
        let signingInput = "\(headerB64).\(claimsB64)"

        guard let signingData = signingInput.data(using: .utf8),
              let signature = try? privateKey.signature(for: signingData)
        else { return nil }

        let signatureB64 = base64URLEncode(signature.rawRepresentation)
        return "\(signingInput).\(signatureB64)"
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Nightscout Treatments POST

    private static func postNightscoutTreatment(body: [String: Any], config: WatchConfig, completion: @escaping (Bool, String?) -> Void) {
        guard config.nsWriteAuth else {
            completion(false, "Nightscout write auth not enabled")
            return
        }

        // First get JWT token from status endpoint
        fetchNightscoutJWT(config: config) { jwt in
            guard let jwt = jwt else {
                completion(false, "Failed to get Nightscout auth token")
                return
            }

            var components = URLComponents(string: config.nsURL)
            components?.path = "/api/v1/treatments.json"

            guard let url = components?.url else {
                completion(false, "Invalid Nightscout URL")
                return
            }

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)

            URLSession.shared.dataTask(with: request) { _, response, error in
                DispatchQueue.main.async {
                    if let error = error {
                        completion(false, error.localizedDescription)
                        return
                    }
                    if let http = response as? HTTPURLResponse, (200 ... 299).contains(http.statusCode) {
                        completion(true, nil)
                    } else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                        completion(false, "Nightscout error: \(code)")
                    }
                }
            }.resume()
        }
    }

    private static func fetchNightscoutJWT(config: WatchConfig, completion: @escaping (String?) -> Void) {
        var components = URLComponents(string: config.nsURL)
        components?.path = "/api/v1/status.json"
        if !config.nsToken.isEmpty {
            components?.queryItems = [URLQueryItem(name: "token", value: config.nsToken)]
        }

        guard let url = components?.url else {
            completion(nil)
            return
        }

        URLSession.shared.dataTask(with: url) { data, _, error in
            // The caller updates the screen from this, so reply on the main queue.
            let reply = { (jwt: String?) in DispatchQueue.main.async { completion(jwt) } }
            // Nightscout's /api/v1/status.json wraps the JWT inside an
            // `authorized` object: { "authorized": { "token": "..." } }.
            // The previous code looked for a top-level `token` and never
            // found it, silently falling back to the raw API secret —
            // which doesn't authorize as Bearer JWT on the POST.
            guard error == nil, let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let authorized = json["authorized"] as? [String: Any],
                  let jwt = authorized["token"] as? String
            else {
                reply(nil)
                return
            }
            reply(jwt)
        }.resume()
    }
}
