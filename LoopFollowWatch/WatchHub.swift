// LoopFollow
// WatchHub.swift

import CryptoKit
import Foundation
import Security
import UserNotifications
import WatchConnectivity
import WatchKit

/// The notification categories and actions of LoopFollow Hub's alarms on the watch; the hub
/// names the categories. Acknowledge stops the alarm without snoozing it, as on the iPhone.
/// Each of the iPhone's alarms has its own category too, "lfhub-watch-alarm-" and its id, with
/// its own snoozes, "Snooze (15 min)" and "Snooze (30 min)", as the iPhone sends them.
enum WatchHubAlarms {
    static let category = "lfhub-watch"
    static let acknowledgeCategory = "lfhub-watch-ack"
    static let snoozeAction = "lfhub.snooze"
    static let acknowledgeAction = "lfhub.acknowledge"
    private static let alarmCategoryPrefix = "lfhub-watch-alarm-"
    private static let snoozesKey = "hubAlarmSnoozes"

    static var categories: [UNNotificationCategory] {
        let snooze = UNNotificationAction(identifier: snoozeAction, title: "Snooze", options: [])
        let acknowledge = UNNotificationAction(identifier: acknowledgeAction, title: "Acknowledge", options: [])
        return [
            UNNotificationCategory(identifier: category, actions: [snooze, acknowledge], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: acknowledgeCategory, actions: [acknowledge], intentIdentifiers: [], options: []),
        ] + alarmCategories(stored, acknowledge: acknowledge)
    }

    private static func alarmCategories(_ entries: [AlarmSnoozeActions.Entry],
                                        acknowledge: UNNotificationAction) -> [UNNotificationCategory]
    {
        entries.map { entry in
            let snoozes = entry.snoozes.map {
                UNNotificationAction(identifier: AlarmSnoozeActions.identifier(units: $0.units), title: $0.title, options: [])
            }
            return UNNotificationCategory(identifier: alarmCategoryPrefix + entry.id.uuidString,
                                          actions: snoozes + [acknowledge], intentIdentifiers: [], options: [])
        }
    }

    private static var stored: [AlarmSnoozeActions.Entry] {
        UserDefaults.standard.data(forKey: snoozesKey)
            .flatMap { try? JSONDecoder().decode([AlarmSnoozeActions.Entry].self, from: $0) } ?? []
    }

    /// The iPhone's alarms' snoozes, from its config; a change goes on the alerts at once.
    static func receive(snoozes data: Data?) {
        guard let data, let entries = try? JSONDecoder().decode([AlarmSnoozeActions.Entry].self, from: data),
              entries != stored
        else { return }
        UserDefaults.standard.set(data, forKey: snoozesKey)
        let acknowledge = UNNotificationAction(identifier: acknowledgeAction, title: "Acknowledge", options: [])
        let fresh = alarmCategories(entries, acknowledge: acknowledge)
        PagerReplies.register(fresh, replacingPrefix: alarmCategoryPrefix)
    }

    /// The hub alarm a Snooze or Acknowledge answers, and the length of one of the alarm's own
    /// snoozes in its snooze units; nil for any other response.
    static func answer(_ response: UNNotificationResponse) -> (alarmID: UUID, snooze: Bool, units: Int?)? {
        let snooze: Bool
        let units = AlarmSnoozeActions.units(response.actionIdentifier)
        switch response.actionIdentifier {
        case snoozeAction: snooze = true
        case acknowledgeAction: snooze = false
        default:
            guard units != nil else { return nil }
            snooze = true
        }
        guard let id = response.notification.request.content.userInfo["lfhubAlarmId"] as? String,
              let alarmID = UUID(uuidString: id)
        else { return nil }
        return (alarmID, snooze, units)
    }
}

/// The watch's hub device key in the Keychain: readable after the first unlock, and kept on
/// this watch only.
enum WatchHubKeychain {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "LoopFollowHub",
            kSecAttrAccount as String: "watchDeviceKey",
        ]
    }

    /// The key, and whether the Keychain cannot be read yet: before the watch's first unlock.
    static func read() -> (key: String?, locked: Bool) {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return (nil, status == errSecInteractionNotAllowed) }
        return (key, false)
    }

    static func load() -> String? {
        read().key
    }

    static func save(_ key: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    static func delete() {
        _ = SecItemDelete(query as CFDictionary)
    }
}

/// What the watch sends the iPhone for its hub device.
enum WatchHubPhone {
    /// Asks the iPhone for an invite: at once while it is in reach, and otherwise when it next is.
    static func requestInvite() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let request: [String: Any] = [WatchHubMessage.inviteRequest: true]
        guard session.isReachable else {
            session.transferUserInfo(request)
            return
        }
        session.sendMessage(request, replyHandler: { reply in
            Task { @MainActor in WatchHub.shared.receive(reply) }
        }, errorHandler: { _ in
            WCSession.default.transferUserInfo(request)
        })
    }

    /// The watch's device, or an empty one once the watch left the hub. Replaces one not sent yet.
    static func sendDevice(_ device: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        for transfer in session.outstandingUserInfoTransfers where transfer.userInfo[WatchHubMessage.watchDevice] != nil {
            transfer.cancel()
        }
        session.transferUserInfo([WatchHubMessage.watchDevice: device])
    }

    static func sendHandled(alarmID: UUID, snooze: Bool, units: Int? = nil, at: Date) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        var report: [String: Any] = [
            "alarmID": alarmID.uuidString,
            "snooze": snooze,
            "at": at.timeIntervalSince1970,
        ]
        if let units { report["units"] = units }
        session.transferUserInfo([WatchHubMessage.alarmHandled: report])
    }
}

/// The watch as its own device at LoopFollow Hub, so the hub's alarms and the complication's
/// pushes reach it without the iPhone. The iPhone, whatever its role at the hub, makes the watch
/// an invite; the watch joins with it as a member, with its own alarms off, registers its own
/// push address and complication token, and tells the iPhone which device it is. The iPhone
/// names it to the hub, which then sends the watch the iPhone's alarms when the iPhone does not
/// take them; Snooze or Acknowledge on either one handles both. The watch leaves when the
/// iPhone leaves the hub.
@MainActor
final class WatchHub: ObservableObject {
    static let shared = WatchHub()

    enum Status: Equatable {
        /// The iPhone is not connected to a hub that sends a phone's alarms to its watch.
        case off
        /// The hub has no APN key to push to the watch with.
        case needsPushKey
        /// watchOS has not given the watch its push address yet.
        case waitingForPush
        case joining
        case linked
        /// The hub no longer knows the watch: it was removed from the hub's devices.
        case removed
        case failed(String)

        /// In a word or two, for the status screen.
        var label: String {
            switch self {
            case .off: return "Off"
            case .needsPushKey: return "Needs APNs key"
            case .waitingForPush: return "Waiting"
            case .joining: return "Joining…"
            case .linked: return "Linked"
            case .removed: return "Removed"
            case .failed: return "Error"
            }
        }

        /// What to do about it, when there is something to do.
        var detail: String? {
            switch self {
            case .needsPushKey: return "LF Hub has no APNs key for the watch yet."
            case .waitingForPush: return "watchOS has not given the watch a push address yet."
            case .removed: return "The hub removed this watch."
            case let .failed(problem): return problem
            case .off, .joining, .linked: return nil
            }
        }
    }

    @Published private(set) var status: Status = .off

    /// The device the watch is at a hub.
    private struct Joined: Codable, Equatable {
        var hubURL: String
        var deviceID: UUID
    }

    /// Snooze or Acknowledge on the watch, until the hub takes it.
    private struct Handled: Codable, Equatable {
        var alarmID: UUID
        var snooze: Bool
        var at: Date
        /// The length of one of the alarm's own snoozes; nil for its Default Snooze.
        var units: Int?
    }

    private struct Claim: Decodable {
        let deviceId: String
        let deviceKey: String
    }

    private enum Key {
        static let joined = "watchHubJoined"
        static let removedURL = "watchHubRemovedURL"
        static let inviteAskedAt = "watchHubInviteAskedAt"
        static let sent = "watchHubSent"
        static let sentAt = "watchHubSentAt"
        static let toldPhoneAt = "watchHubToldPhoneAt"
        static let pending = "watchHubPendingHandled"
        static let sentName = "watchHubSentName"
        static let complicationSentAt = "watchHubComplicationSentAt"
    }

    /// The APN key the hub pushes to the watch with, as the iPhone said: LoopFollow's own, which
    /// the watch sends along, or the key the hub shares for the iPhone app.
    private enum PushKey: Equatable {
        case own(keyID: String, key: String)
        case shared
    }

    /// Nil while there is none: the iPhone has no key of its own to give, and the hub shares none.
    private static func pushKey(_ config: WatchConfig) -> PushKey? {
        guard !config.lfTeamId.isEmpty else { return nil }
        switch config.hubWatchKey {
        case "shared": return .shared
        case "none": return nil
        default:
            guard !config.lfApnsKey.isEmpty, !config.lfKeyId.isEmpty else { return nil }
            return .own(keyID: config.lfKeyId, key: config.lfApnsKey)
        }
    }

    /// A handled alarm the hub has not taken is sent again for this long.
    private static let pendingFor: TimeInterval = 3600

    private let defaults = UserDefaults.standard
    private var running = false
    private var runAgain = false
    private var joining = false

    private init() {}

    private var joined: Joined? {
        get { defaults.data(forKey: Key.joined).flatMap { try? JSONDecoder().decode(Joined.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.joined)
            } else {
                defaults.removeObject(forKey: Key.joined)
            }
        }
    }

    private var pending: [Handled] {
        get { defaults.data(forKey: Key.pending).flatMap { try? JSONDecoder().decode([Handled].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.pending) }
    }

    /// A digest of each registration call the hub last took.
    private var sent: [String: String] {
        get { defaults.dictionary(forKey: Key.sent) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Key.sent) }
    }

    /// Brings the watch's hub device in line with what the iPhone last said: joins, registers
    /// what changed, sends handled alarms the hub has not taken, or leaves. Safe to call often.
    func sync() {
        guard !running else {
            runAgain = true
            return
        }
        running = true
        Task {
            await run()
            running = false
            if runAgain {
                runAgain = false
                sync()
            }
        }
    }

    /// Joins the hub again after it removed the watch.
    func joinAgain() {
        defaults.removeObject(forKey: Key.removedURL)
        defaults.removeObject(forKey: Key.inviteAskedAt)
        sync()
    }

    private func run() async {
        // An iPhone whose LoopFollow does not say anything of the hub leaves things as they are.
        guard let config = WatchSessionManager.shared.config, let offered = config.hubURL else { return }
        if let joined, !WatchHubMessage.sameHub(joined.hubURL, offered) {
            await leave(joined)
        }
        guard !offered.isEmpty else {
            status = .off
            return
        }
        if let removedFrom = defaults.string(forKey: Key.removedURL), WatchHubMessage.sameHub(removedFrom, offered) {
            status = .removed
            return
        }
        guard let keyUse = Self.pushKey(config) else {
            status = .needsPushKey
            return
        }
        guard let pushToken = WatchPushToken.current else {
            status = .waitingForPush
            return
        }
        // Before the first unlock the key cannot be read: that is no reason to join again.
        let stored = WatchHubKeychain.read()
        guard !stored.locked else { return }
        guard let joined, let key = stored.key else {
            // A problem with the last invite stays shown until the next answer.
            if case .failed = status {} else { status = .joining }
            askForInvite()
            return
        }
        guard await register(joined, key: key, config: config, pushToken: pushToken, pushKey: keyUse) else { return }
        await sendPending(joined, key: key)
        // Unless the hub answered meanwhile that it removed the watch.
        guard self.joined == joined else { return }
        tellPhoneIfNeeded(joined, config: config)
    }

    // MARK: - Joining and leaving

    private func askForInvite() {
        let now = Date().timeIntervalSince1970
        guard now - defaults.double(forKey: Key.inviteAskedAt) > 60 else { return }
        defaults.set(now, forKey: Key.inviteAskedAt)
        WatchHubPhone.requestInvite()
    }

    /// The iPhone's answer to the watch's request for an invite.
    func receive(_ message: [String: Any]) {
        guard let answer = message[WatchHubMessage.invite] as? [String: Any] else { return }
        if let problem = answer["error"] as? String {
            if joined == nil { status = .failed(problem) }
            return
        }
        guard let hubURL = answer["hubURL"] as? String, let code = answer["code"] as? String else { return }
        Task { await join(hubURL: hubURL, code: code) }
    }

    private func join(hubURL: String, code inviteCode: String) async {
        let stored = WatchHubKeychain.read()
        guard !joining, !stored.locked, joined == nil || stored.key == nil,
              let offered = WatchSessionManager.shared.config?.hubURL, WatchHubMessage.sameHub(offered, hubURL)
        else { return }
        joining = true
        defer { joining = false }
        status = .joining
        do {
            let (data, code) = try await Self.call("POST", "/v1/join/watch", hubURL: hubURL, key: nil,
                                                   body: ["code": inviteCode, "deviceName": Self.deviceName])
            guard (200 ..< 300).contains(code) else {
                status = .failed(Self.problem(code, data))
                return
            }
            let claim = try JSONDecoder().decode(Claim.self, from: data)
            guard let deviceID = UUID(uuidString: claim.deviceId), WatchHubKeychain.save(claim.deviceKey) else {
                status = .failed("The watch could not keep its hub key.")
                return
            }
            joined = Joined(hubURL: hubURL, deviceID: deviceID)
            WatchHubAppGroup.hubURL = hubURL
            sent = [:]
            defaults.removeObject(forKey: Key.sentAt)
            defaults.removeObject(forKey: Key.toldPhoneAt)
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        sync()
    }

    /// Leaves a hub the iPhone left, or a hub other than the iPhone's.
    private func leave(_ joined: Joined) async {
        if let key = WatchHubKeychain.load() {
            _ = try? await Self.call("DELETE", "/v1/device", hubURL: joined.hubURL, key: key)
        }
        forget()
        WatchHubPhone.sendDevice([:])
    }

    /// The hub answered that it does not know the watch: an admin removed it. It joins again
    /// only when asked to.
    private func removed(_ joined: Joined) {
        defaults.set(joined.hubURL, forKey: Key.removedURL)
        forget()
        WatchHubPhone.sendDevice([:])
        status = .removed
    }

    private func forget() {
        WatchHubKeychain.delete()
        joined = nil
        WatchHubAppGroup.hubURL = nil
        sent = [:]
        pending = []
        defaults.removeObject(forKey: Key.sentAt)
        defaults.removeObject(forKey: Key.toldPhoneAt)
    }

    /// Tells the iPhone which device the watch is, until the iPhone's config shows it knows; at
    /// most once a minute.
    private func tellPhoneIfNeeded(_ joined: Joined, config: WatchConfig) {
        if config.hubWatchDeviceID.flatMap(UUID.init(uuidString:)) == joined.deviceID { return }
        let now = Date().timeIntervalSince1970
        guard now - defaults.double(forKey: Key.toldPhoneAt) > 60 else { return }
        defaults.set(now, forKey: Key.toldPhoneAt)
        WatchHubPhone.sendDevice(["deviceID": joined.deviceID.uuidString, "hubURL": joined.hubURL])
    }

    // MARK: - Registration

    /// Sends the hub what changed since it last took it, and all of it once a day, which also
    /// shows the hub the watch is still in use. False when the hub refused or was not reached.
    /// The watch's own alarms stay off: the hub sends it the iPhone's.
    private func register(_ joined: Joined, key: String, config: WatchConfig, pushToken: String,
                          pushKey: PushKey) async -> Bool
    {
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        var apns: [String: Any] = [
            "token": pushToken,
            "environment": config.lfProductionEnv ? "production" : "sandbox",
            "bundleId": bundleID,
            "teamId": config.lfTeamId,
        ]
        if case let .own(keyID, apnKey) = pushKey {
            apns["keyId"] = keyID
            apns["key"] = apnKey
        }
        let critical = await criticalAlertsAllowed()
        var settings: [String: Any] = ["alarms": false, "badge": false, "liveActivity": false, "criticalAlerts": critical]
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !version.isEmpty
        {
            settings["appVersion"] = String(version.prefix(32))
        }
        // The iPhone's client settings, so the hub's fetches cover what they covered, with the
        // watch's own time zone and complication token.
        var client = config.hubClientSettingsObject ?? [:]
        client["timeZone"] = TimeZone.current.identifier
        if var push = WatchWidgetPush.loadFromAppGroup() {
            push.appBundleId = bundleID
            client[WatchWidgetPush.clientSettingKey] = push.dictionary
        }
        let calls: [(name: String, path: String, body: [String: Any])] = [
            ("apns", "/v1/device/apns", apns),
            ("settings", "/v1/device/settings", settings),
            ("clientsettings", "/v1/device/clientsettings", client),
        ]
        let daily = Date().timeIntervalSince1970 - defaults.double(forKey: Key.sentAt) > 24 * 3600
        var taken = daily ? [:] : sent
        defer { sent = taken }
        do {
            for step in calls {
                let digest = Self.digest(step.body)
                guard taken[step.name] != digest else { continue }
                let (data, code) = try await Self.call("PUT", step.path, hubURL: joined.hubURL, key: key, body: step.body)
                if code == 401 {
                    taken = [:]
                    removed(joined)
                    return false
                }
                guard (200 ..< 300).contains(code) else {
                    status = .failed(Self.problem(code, data))
                    return false
                }
                taken[step.name] = digest
                if step.name == "clientsettings", step.body[WatchWidgetPush.clientSettingKey] != nil {
                    defaults.set(Date().timeIntervalSince1970, forKey: Key.complicationSentAt)
                }
            }
        } catch {
            status = .failed(error.localizedDescription)
            return false
        }
        if daily { defaults.set(Date().timeIntervalSince1970, forKey: Key.sentAt) }
        await sendName(hubURL: joined.hubURL, key: key)
        status = .linked
        return true
    }

    /// When the watch last sent the hub its complication's push token; nil before it ever did. For the
    /// status page, which shows where a complication that is not pushed stops.
    var complicationSentAt: Date? {
        let at = defaults.double(forKey: Key.complicationSentAt)
        return at > 0 ? Date(timeIntervalSince1970: at) : nil
    }

    // MARK: - Name

    /// The name the watch gives itself on the hub: whose it is, as the iPhone's name there says,
    /// and which watch, as "Dad’s Apple Watch Ultra 3"; the watch alone until the iPhone says whose.
    static var deviceName: String {
        let model = WatchModel.name
        guard let owner = WatchSessionManager.shared.config?.hubWatchOwner?
            .trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty
        else { return model }
        return "\(owner)’s \(model)"
    }

    /// Names the watch on the hub when its name changed: a watch that joined as "Apple Watch", or
    /// whose iPhone was renamed. A hub that cannot rename devices leaves the name as it is.
    private func sendName(hubURL: String, key: String) async {
        let name = Self.deviceName
        guard defaults.string(forKey: Key.sentName) != name,
              let response = try? await Self.call("PUT", "/v1/device/name", hubURL: hubURL, key: key,
                                                  body: ["name": name])
        else { return }
        let code = response.1
        if (200 ..< 300).contains(code) || code == 404 || code == 405 { defaults.set(name, forKey: Key.sentName) }
    }

    /// Whether the watch delivers critical alerts, so the hub's copy of an alarm the iPhone sounds
    /// as a critical alert is critical here too. While it is not, asks while the app is open:
    /// watchOS shows the question until it is answered, and nothing once it is.
    private func criticalAlertsAllowed() async -> Bool {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().criticalAlertSetting == .enabled { return true }
        guard WKApplication.shared().applicationState == .active else { return false }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge, .criticalAlert])
        return await center.notificationSettings().criticalAlertSetting == .enabled
    }

    // MARK: - Handled alarms

    /// Snooze or Acknowledge on one of the hub's alarms: the hub is told, which handles it on
    /// the iPhone too, and so is the iPhone, which keeps the snooze. Returns once the hub took
    /// it or could not be reached; what it did not take is sent again later.
    func handled(alarmID: UUID, snooze: Bool, units: Int? = nil) async {
        let report = Handled(alarmID: alarmID, snooze: snooze, at: Date(), units: snooze ? units : nil)
        WatchHubPhone.sendHandled(alarmID: alarmID, snooze: snooze, units: report.units, at: report.at)
        pending = pending.filter { $0.alarmID != alarmID } + [report]
        guard let joined, let key = WatchHubKeychain.load() else { return }
        await sendPending(joined, key: key)
    }

    private func sendPending(_ joined: Joined, key: String) async {
        let reports = pending
        guard !reports.isEmpty else { return }
        var left: [Handled] = []
        var reachable = true
        for report in reports where Date().timeIntervalSince(report.at) < Self.pendingFor {
            guard reachable else {
                left.append(report)
                continue
            }
            let action = report.snooze ? "snooze" : "acknowledge"
            let at = Int(report.at.timeIntervalSince1970)
            var path = "/v1/device/alarm/\(report.alarmID.uuidString)/handled?action=\(action)&at=\(at)"
            if let units = report.units { path += "&units=\(units)" }
            do {
                let (_, code) = try await Self.call("POST", path, hubURL: joined.hubURL, key: key)
                if code == 401 {
                    removed(joined)
                    return
                }
                if code == 429 || code >= 500 { left.append(report) }
            } catch {
                reachable = false
                left.append(report)
            }
        }
        // Keep what was handled meanwhile.
        pending = left + pending.filter { !reports.contains($0) }
    }

    // MARK: - Pager

    /// Fork: how a page went.
    enum PageResult: Equatable {
        /// LF Hub reached this many of the people it went to.
        case sent(reached: Int, people: Int)
        case failed(String)
    }

    /// Fork: Pager. Pages a person, by their hub id, or everyone (`PagerButton.everyone`), with a
    /// voice message when there is one: an AAC clip and its length in milliseconds. With `about`, the
    /// page it answers, it is a reply.
    func page(to target: String, voice: (clip: Data, ms: Int)? = nil, text: String? = nil,
              about: String? = nil, minutes: Int? = nil) async -> PageResult
    {
        guard let joined, let key = WatchHubKeychain.load() else { return .failed("Not on LF Hub") }
        // A message, if any: "take 1 tab".
        let message = text.map(PagerText.clean).flatMap { $0.isEmpty ? nil : $0 }
        // How long the presses since the last page lasted, for LF Hub's log (PagerPressLog).
        let presses = PagerPressLog.take()
        do {
            let response: (Data, Int)
            if let voice {
                var query = CharacterSet.urlQueryAllowed
                query.remove(charactersIn: "&=+?#")
                let to = target.addingPercentEncoding(withAllowedCharacters: query) ?? target
                var path = "/v1/pager/voice?to=\(to)&ms=\(voice.ms)"
                if let message, let encoded = message.addingPercentEncoding(withAllowedCharacters: query) {
                    path += "&text=\(encoded)"
                }
                if let presses, let encoded = presses.addingPercentEncoding(withAllowedCharacters: query) {
                    path += "&presses=\(encoded)"
                }
                // Fork: how long it is good for: its window, or until someone takes it.
                if let minutes { path += minutes == 0 ? "&untilTaken=true" : "&window=\(minutes * 60)" }
                response = try await Self.call("POST", path, hubURL: joined.hubURL, key: key,
                                               raw: (voice.clip, "audio/mp4"))
            } else {
                var body: [String: Any] = ["to": target]
                if let message { body["text"] = message }
                if let about { body["about"] = PagerID.normalized(about) }
                if let presses { body["presses"] = presses }
                if let minutes, about == nil {
                    if minutes == 0 { body["untilTaken"] = true } else { body["window"] = minutes * 60 }
                }
                response = try await Self.call("POST", "/v1/pager/page", hubURL: joined.hubURL, key: key, body: body)
            }
            let (data, code) = response
            if code == 401 {
                removed(joined)
                return .failed("Not on LF Hub")
            }
            guard code == 200 else { return .failed(Self.problem(code, data)) }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let reached = (body?["reached"] as? NSNumber)?.intValue ?? 0
            let people = (body?["people"] as? NSNumber)?.intValue ?? 0
            guard reached > 0 else { return .failed(people == 0 ? "No one to page" : "No one reached") }
            return .sent(reached: reached, people: people)
        } catch {
            return .failed("No connection to LF Hub")
        }
    }

    /// Fork: how marking a page done went.
    enum DoneResult: Equatable {
        case done
        /// Someone had marked it done already: their name on LF Hub.
        case already(String?)
        /// Its sender had canceled it.
        case canceled
        case failed(String)
    }

    /// Fork: how canceling a page went.
    enum CancelResult: Equatable {
        case canceled
        /// One of the people it went to had marked it done: their name on LF Hub.
        case done(String?)
        case failed(String)
    }

    /// Fork: Pager. Marks page `pageID` done: LF Hub tells its sender, as loud as a page.
    func done(pageID: String) async -> DoneResult {
        guard let joined, let key = WatchHubKeychain.load() else { return .failed("Not on LF Hub") }
        do {
            let (data, code) = try await Self.call("POST", "/v1/pager/done/\(PagerID.normalized(pageID))",
                                                   hubURL: joined.hubURL, key: key)
            switch code {
            case 200:
                let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if body?["canceled"] as? Bool == true { return .canceled }
                // Fork: a newer page replaced it, or its window ended: no longer one to act on.
                if let ended = body?["ended"] as? String {
                    return .failed(ended == "replaced" ? "Replaced by a newer message" : "Expired. Check before acting")
                }
                return body?["already"] as? Bool == true ? .already(body?["doneByName"] as? String) : .done
            case 401:
                removed(joined)
                return .failed("Not on LF Hub")
            case 403: return .failed("Not a page to you")
            case 404: return .failed("More than a day old")
            default: return .failed(Self.problem(code, data))
            }
        } catch {
            return .failed("No connection to LF Hub")
        }
    }

    /// Fork: Pager. Cancels page `pageID`, which this person sent: LF Hub tells the people it went
    /// to, as loud as the page.
    func cancel(pageID: String) async -> CancelResult {
        guard let joined, let key = WatchHubKeychain.load() else { return .failed("Not on LF Hub") }
        do {
            let (data, code) = try await Self.call("POST", "/v1/pager/cancel/\(PagerID.normalized(pageID))",
                                                   hubURL: joined.hubURL, key: key)
            switch code {
            case 200:
                let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                return body?["canceled"] as? Bool == true ? .canceled : .done(body?["doneByName"] as? String)
            case 401:
                removed(joined)
                return .failed("Not on LF Hub")
            case 403: return .failed("Not a page you sent")
            case 404: return .failed("More than a day old")
            default: return .failed(Self.problem(code, data))
            }
        } catch {
            return .failed("No connection to LF Hub")
        }
    }

    /// Fork: Pager. This person's pages and replies of the last day; nil when LF Hub cannot say.
    /// This watch's person read these pages and replies, so their senders see them read; whether LF
    /// Hub took it.
    /// Fork: this watch's person's tapback on a message, in place of theirs there; nil takes it off.
    func react(id: String, emoji: String?) async -> Bool {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("POST", "/v1/pager/react/\(PagerID.normalized(id))",
                                                hubURL: joined.hubURL, key: key, body: ["emoji": emoji.map { $0 as Any } ?? NSNull()])
        else { return false }
        return answer.1 == 204
    }

    func read(ids: [String], via: String) async -> Bool {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("POST", "/v1/pager/read", hubURL: joined.hubURL, key: key,
                                                body: ["ids": ids.map { PagerID.normalized($0) }, "via": via])
        else { return false }
        return answer.1 == 204
    }

    /// Fork: these pages' alerts were cleared on the watch unopened, so their updates and cancels leave
    /// it be. False when LF Hub could not be told.
    func cleared(ids: [String]) async -> Bool {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("POST", "/v1/pager/cleared", hubURL: joined.hubURL, key: key,
                                                body: ["ids": ids.map { PagerID.normalized($0) }])
        else { return false }
        return answer.1 == 204
    }

    /// Fork: a user of LF Hub, for their photo on Pager.
    struct HubUser: Decodable {
        let id: String
        let name: String
        /// When they set their photo, Unix seconds; nil for none.
        let photo: Double?
    }

    /// Fork: the patient's users on LF Hub; nil when it can't be read.
    func users() async -> [HubUser]? {
        struct List: Decodable { let users: [HubUser] }
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("GET", "/v1/users", hubURL: joined.hubURL, key: key),
              answer.1 == 200
        else { return nil }
        return (try? JSONDecoder().decode(List.self, from: answer.0))?.users
    }

    /// Fork: the meal reminders the patient's devices set, as LF Hub shares them, without those
    /// this watch's iPhone hid or answered; nil when the hub can't be read or shares none.
    func meals() async -> [SharedMeal]? {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("GET", "/v1/meals", hubURL: joined.hubURL, key: key),
              answer.1 == 200
        else { return nil }
        return SharedMeal.list(from: answer.0)
    }

    /// Fork: a user's photo on LF Hub, a JPEG; nil when it can't be read.
    func userPhoto(_ id: String) async -> Data? {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("GET", "/v1/users/\(id.lowercased())/photo", hubURL: joined.hubURL, key: key),
              answer.1 == 200
        else { return nil }
        return answer.0
    }

    /// Fork: a Pager message's voice clip, for the chat to play; nil when LF Hub no longer has it or
    /// can't be reached.
    func pagerVoice(_ id: String) async -> Data? {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("GET", "/v1/pager/messages/\(id.lowercased())/voice",
                                                hubURL: joined.hubURL, key: key),
              answer.1 == 200, !answer.0.isEmpty
        else { return nil }
        return answer.0
    }

    /// Fork: the conversation once Pager changes past `since`, LF Hub holding the request up to `wait`
    /// seconds, with the change it is as of; `.same` when nothing changed; nil when LF Hub can't be
    /// reached. Without `since`, at once.
    enum Messages {
        case changed(PagerConversation, change: Int64?)
        case same
    }

    func messages(since: Int64?, wait: Int) async -> Messages? {
        guard let joined, let key = WatchHubKeychain.load() else { return nil }
        var path = "/v1/pager/messages"
        if let since { path += "?since=\(since)&wait=\(wait)" }
        guard let answer = try? await Self.call("GET", path, hubURL: joined.hubURL, key: key,
                                                timeout: TimeInterval(wait + 15))
        else { return nil }
        if answer.1 == 304 { return .same }
        guard answer.1 == 200, let conversation = PagerConversation(data: answer.0) else { return nil }
        let change = ((try? JSONSerialization.jsonObject(with: answer.0)) as? [String: Any])?["change"] as? NSNumber
        return .changed(conversation, change: change?.int64Value)
    }

    func messages() async -> PagerConversation? {
        guard let joined, let key = WatchHubKeychain.load(),
              let answer = try? await Self.call("GET", "/v1/pager/messages", hubURL: joined.hubURL, key: key),
              answer.1 == 200
        else { return nil }
        return PagerConversation(data: answer.0)
    }

    // MARK: - Calls

    /// The response body and status code of a call to the hub; `key` nil sends no key. `raw` sends
    /// bytes of a content type rather than a JSON `body`.
    private static func call(_ method: String, _ path: String, hubURL: String, key: String?,
                             body: [String: Any]? = nil, raw: (Data, String)? = nil,
                             timeout: TimeInterval? = nil) async throws -> (Data, Int)
    {
        guard let url = URL(string: hubURL + path), url.scheme == "https" || url.scheme == "http" else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: timeout ?? (raw == nil ? 15 : 30))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            guard JSONSerialization.isValidJSONObject(body) else { throw URLError(.cannotDecodeContentData) }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else if let raw {
            request.setValue(raw.1, forHTTPHeaderField: "Content-Type")
            request.httpBody = raw.0
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// The hub's reason for refusing a call, or the status code's.
    private static func problem(_ code: Int, _ data: Data) -> String {
        if let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String {
            return detail
        }
        return HTTPURLResponse.localizedString(forStatusCode: code)
    }

    private static func digest(_ body: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        else {
            return UUID().uuidString
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Fork: the watch's model as Apple sells it, from its hardware identifier ("Watch7,12" is an
/// Apple Watch Ultra 3), for the name it gives itself on LF Hub. A model newer than this list is
/// "Apple Watch".
enum WatchModel {
    static var name: String {
        name(for: identifier)
    }

    /// The hardware identifier, as "Watch7,12"; in the simulator, the simulated watch's.
    static var identifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static func name(for identifier: String) -> String {
        let parts = identifier.replacingOccurrences(of: "Watch", with: "").split(separator: ",").compactMap { Int($0) }
        guard identifier.hasPrefix("Watch"), parts.count == 2 else { return "Apple Watch" }
        let models: [(major: Int, minors: ClosedRange<Int>, name: String)] = [
            (4, 1 ... 4, "Series 4"),
            (5, 1 ... 4, "Series 5"),
            (5, 9 ... 12, "SE"),
            (6, 1 ... 4, "Series 6"),
            (6, 6 ... 9, "Series 7"),
            (6, 10 ... 13, "SE"),
            (6, 14 ... 17, "Series 8"),
            (6, 18 ... 18, "Ultra"),
            (7, 1 ... 4, "Series 9"),
            (7, 5 ... 5, "Ultra 2"),
            (7, 8 ... 11, "Series 10"),
            (7, 12 ... 12, "Ultra 3"),
            (7, 13 ... 16, "SE 3"),
            (7, 17 ... 20, "Series 11"),
        ]
        guard let model = models.first(where: { $0.major == parts[0] && $0.minors.contains(parts[1]) }) else {
            return "Apple Watch"
        }
        return "Apple Watch " + model.name
    }
}
