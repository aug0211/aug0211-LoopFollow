// LoopFollow
// Pager.swift

import Foundation
import UserNotifications

// Fork: Pager. A family member pages one person, or everyone, from the watch's Pager page, through
// LF Hub (POST /v1/pager/page). Each phone sets its own buttons and hold time; its watch gets them
// with the rest of its settings. Compiled into the iPhone app, the watch app and their extensions.

/// One button on the watch's Pager page: whom it pages, what it says and its color.
struct PagerButton: Codable, Equatable, Hashable, Identifiable {
    /// `PagerButton.everyone`, or the hub id of the person it pages, uppercased.
    var target: String
    var label: String
    /// "#RRGGBB".
    var color: String

    var id: String { target }
    var pagesEveryone: Bool { target == Self.everyone }

    static let everyone = "all"

    /// Whether a page from the person `personID` is answered by this button: it pages them.
    func pages(_ personID: String) -> Bool {
        pagesEveryone || target == PagerID.normalized(personID)
    }
}

/// Pager on one phone and its watch: how long a button is held to page, and the buttons, the
/// first being where Pager starts.
struct PagerSettings: Codable, Equatable {
    var holdSeconds: Int = 3
    var buttons: [PagerButton] = [PagerButton(target: PagerButton.everyone, label: "All", color: PagerColors.purple)]

    static let holdRange = 1 ... 10

    var hold: Int { min(max(holdSeconds, Self.holdRange.lowerBound), Self.holdRange.upperBound) }

    /// The label this phone gives the person, for "Dad paged you"; nil without a button for them.
    func label(for personID: String) -> String? {
        let id = PagerID.normalized(personID)
        return buttons.first { $0.target == id }?.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// For the watch's settings, which travel as a property list.
    var data: Data? { try? JSONEncoder().encode(self) }

    init() {}

    init?(data: Data?) {
        guard let data, let settings = try? JSONDecoder().decode(PagerSettings.self, from: data) else { return nil }
        self = settings
    }
}

enum PagerColors {
    /// Walkie-Talkie's yellow.
    static let yellow = "#FAE74D"
    /// The yellow before Pager took Walkie-Talkie's; buttons saved with it show the new one.
    private static let earlierYellow = "FFD60A"
    static let purple = "#BF5AF2"
    static let blue = "#0A84FF"
    static let pink = "#FF4F9A"
    static let green = "#30D158"
    static let orange = "#FF9F0A"
    static let teal = "#40C8E0"

    static let red = "#FF453A"
    static let indigo = "#5E5CE6"
    static let mint = "#66D4CF"

    /// The colors new buttons for people take, in turn.
    static let people = [yellow, blue, pink, green, orange, teal]

    /// The colors Settings → Pager offers, each bright enough on the watch's black.
    static let palette: [PagerColor] = [
        PagerColor(name: "Yellow", hex: yellow), PagerColor(name: "Orange", hex: orange),
        PagerColor(name: "Red", hex: red), PagerColor(name: "Pink", hex: pink),
        PagerColor(name: "Purple", hex: purple), PagerColor(name: "Indigo", hex: indigo),
        PagerColor(name: "Blue", hex: blue), PagerColor(name: "Teal", hex: teal),
        PagerColor(name: "Mint", hex: mint), PagerColor(name: "Green", hex: green),
    ]

    /// The red, green and blue of "#RRGGBB", from 0 to 1; nil for anything else.
    static func components(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
        var digits = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "").uppercased()
        if digits == earlierYellow { digits = String(yellow.dropFirst()) }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// "#RRGGBB" for color components from 0 to 1.
    static func hex(red: Double, green: Double, blue: Double) -> String {
        func byte(_ value: Double) -> String {
            let text = String(Int((min(max(value, 0), 1) * 255).rounded()), radix: 16, uppercase: true)
            return text.count < 2 ? "0" + text : text
        }
        return "#" + byte(red) + byte(green) + byte(blue)
    }

    /// The same "#RRGGBB" for colors that show the same, to tell which one a button has.
    static func canonical(_ hex: String) -> String {
        components(hex).map { Self.hex(red: $0.red, green: $0.green, blue: $0.blue) } ?? hex.uppercased()
    }

    /// A button's color as Walkie-Talkie shades its yellow: a little lighter and greener at the
    /// bottom left of the button, a little deeper at its top right, and lighter still for the name
    /// over it. The shifts are measured from Walkie-Talkie on an Apple Watch Ultra. Each "#RRGGBB".
    static func shades(_ hex: String) -> (light: String, deep: String, name: String) {
        guard let c = components(hex) else { return (hex, hex, hex) }
        let (hue, saturation, brightness) = hsb(c.red, c.green, c.blue)
        func shade(degrees: Double, saturationBy: Double, brightnessBy: Double) -> String {
            var h = hue + degrees / 360
            if h < 0 { h += 1 }
            if h >= 1 { h -= 1 }
            let rgb = Self.rgb(h, min(saturation * saturationBy, 1), min(brightness * brightnessBy, 1))
            return Self.hex(red: rgb.0, green: rgb.1, blue: rgb.2)
        }
        return (shade(degrees: 6.2, saturationBy: 0.92, brightnessBy: 0.993),
                shade(degrees: -4.9, saturationBy: 1.078, brightnessBy: 1.008),
                shade(degrees: 8.5, saturationBy: 0.906, brightnessBy: 1.008))
    }

    /// Hue, saturation and brightness, from 0 to 1, of red, green and blue from 0 to 1.
    private static func hsb(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let top = max(r, g, b), spread = top - min(r, g, b)
        var hue = 0.0
        if spread > 0 {
            if top == r {
                hue = (g - b) / spread
            } else if top == g {
                hue = 2 + (b - r) / spread
            } else {
                hue = 4 + (r - g) / spread
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, top == 0 ? 0 : spread / top, top)
    }

    /// Red, green and blue, from 0 to 1, of a hue, saturation and brightness from 0 to 1.
    private static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let sector = (h * 6).rounded(.down), f = h * 6 - sector
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch Int(sector) % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    /// Dark text reads better than white on this color.
    static func isLight(_ hex: String) -> Bool {
        guard let c = components(hex) else { return false }
        return 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue > 0.62
    }
}

/// One of the colors Settings → Pager offers.
struct PagerColor: Identifiable, Equatable {
    let name: String
    let hex: String
    var id: String { hex }
}

enum PagerID {
    /// A hub id as Pager keeps it: uppercased, as the hub sends it in pages.
    static func normalized(_ id: String) -> String {
        UUID(uuidString: id)?.uuidString ?? id.uppercased()
    }
}

/// The Pager beep: four quick 2.5 kHz beeps, a walkie-talkie's call, in the LoopFollow app and in its watch app.
enum PagerSound {
    static let name = "Pager_Beep.wav"
}

#if os(watchOS)
    /// More taps on the wrist: the watch's notification extension follows each page with a few
    /// alerts, a couple of seconds apart, each with the beep and a tap, until the page is answered.
    /// They go in Notification Center with the page.
    enum PagerFollowUps {
        /// Seconds after the page, one alert each.
        static let offsets: [TimeInterval] = [2, 4, 6]

        static func ids(for pageID: String) -> [String] {
            offsets.indices.map { "lfpage-\(pageID)-\($0 + 1)" }
        }

        /// The page's alert again at each offset, with the page's own sound and level, a critical
        /// alert when the page is one. watchOS names no sound of an app's for a local alert, so the
        /// copy keeps the sound the page came with.
        static func schedule(after content: UNNotificationContent, page: PagePayload) async {
            let center = UNUserNotificationCenter.current()
            for (id, offset) in zip(ids(for: page.id), offsets) {
                guard let followUp = content.mutableCopy() as? UNMutableNotificationContent else { continue }
                if followUp.sound == nil { followUp.sound = .default }
                // The page's alert keeps its voice message; scheduling a copy would take its file.
                followUp.attachments = []
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: offset, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: id, content: followUp, trigger: trigger))
            }
        }

        /// The page was answered, opened or dismissed: its alerts still to come are dropped, and those shown.
        static func stop(pageID: String) {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids(for: pageID))
            center.removeDeliveredNotifications(withIdentifiers: ids(for: pageID))
        }
    }
#endif

/// A page as it arrives in a push from LF Hub (`lfPage`).
struct PagePayload: Codable, Equatable {
    let id: String
    /// The person who paged: the hub id of their phone.
    let from: String
    /// Their phone's name on the hub.
    let fromName: String
    /// The page went to everyone.
    let all: Bool
    let at: Date
    /// The voice message it carries, if any.
    let voice: PageVoice?

    init?(userInfo: [AnyHashable: Any]) {
        guard let page = userInfo["lfPage"] as? [String: Any], let id = page["id"] as? String,
              let from = page["from"] as? String
        else { return nil }
        self.id = id
        self.from = PagerID.normalized(from)
        fromName = page["fromName"] as? String ?? "Someone"
        all = page["all"] as? Bool ?? false
        at = (page["at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        voice = PageVoice(page["voice"])
    }

    static let category = "lfhub-page"
}

/// What the watch app shares with its notification extension about Pager: its settings, for the
/// names in a page's alert, and the page waiting to be answered, for the button Pager opens on.
enum PagerAppGroup {
    private static let settingsKey = "pagerSettings"
    private static let replyKey = "pagerReply"
    private static let lastVoiceKey = "pagerLastVoice"
    private static let playedKey = "pagerPlayedVoices"
    private static let voiceAlertsKey = "pagerVoiceAlerts"

    /// A voice page's alert in Notification Center, kept so the alert goes when its voice message
    /// does: once played, or five minutes after the page.
    struct VoiceAlert: Codable {
        let pageID: String
        /// The alert's notification request.
        let requestID: String
        let at: Date
    }

    private static var voiceAlerts: [VoiceAlert] {
        get { defaults?.data(forKey: voiceAlertsKey).flatMap { try? JSONDecoder().decode([VoiceAlert].self, from: $0) } ?? [] }
        set { defaults?.set(try? JSONEncoder().encode(newValue), forKey: voiceAlertsKey) }
    }

    /// The notification extension notes each voice page's alert as it comes in.
    static func noteVoiceAlert(pageID: String, requestID: String, at: Date) {
        voiceAlerts = Array((voiceAlerts.filter { $0.requestID != requestID }
                + [VoiceAlert(pageID: pageID, requestID: requestID, at: at)]).suffix(20))
    }

    /// The voice pages' alerts that `match`, no longer kept.
    static func takeVoiceAlerts(where match: (VoiceAlert) -> Bool) -> [VoiceAlert] {
        let all = voiceAlerts
        let taken = all.filter(match)
        if !taken.isEmpty { voiceAlerts = all.filter { !match($0) } }
        return taken
    }

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: AppGroupID.current())
    }

    static var settings: PagerSettings {
        get { PagerSettings(data: defaults?.data(forKey: settingsKey)) ?? PagerSettings() }
        set { defaults?.set(newValue.data, forKey: settingsKey) }
    }

    /// The last page that came in, until it is paged back.
    static var reply: PagePayload? {
        get { defaults?.data(forKey: replyKey).flatMap { try? JSONDecoder().decode(PagePayload.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults?.set(data, forKey: replyKey)
            } else {
                defaults?.removeObject(forKey: replyKey)
            }
        }
    }

    /// The last page with a voice message, to play it again.
    static var lastVoice: PagePayload? {
        get { defaults?.data(forKey: lastVoiceKey).flatMap { try? JSONDecoder().decode(PagePayload.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults?.set(data, forKey: lastVoiceKey)
            } else {
                defaults?.removeObject(forKey: lastVoiceKey)
            }
        }
    }

    /// The pages whose voice messages played, the last few, so each plays once.
    static func wasPlayed(_ pageID: String) -> Bool {
        defaults?.stringArray(forKey: playedKey)?.contains(pageID) == true
    }

    static func markPlayed(_ pageID: String) {
        var played = defaults?.stringArray(forKey: playedKey) ?? []
        guard !played.contains(pageID) else { return }
        played = Array((played + [pageID]).suffix(20))
        defaults?.set(played, forKey: playedKey)
        if lastVoice?.id == pageID { lastVoice = nil }
    }

    /// Keeps `page` as the one to page back, unless a later one is kept already, and as the last
    /// voice message when it carries one.
    static func received(_ page: PagePayload) {
        if page.voice != nil, !wasPlayed(page.id), (lastVoice?.at ?? .distantPast) <= page.at { lastVoice = page }
        if let current = reply, current.at > page.at { return }
        reply = page
    }

    /// The alert's title, with the name this watch gives the sender.
    static func title(for page: PagePayload) -> String {
        "\(settings.label(for: page.from) ?? page.fromName) paged you"
    }
}

// Fork: Pager voice. Holding a Pager button on the watch records a voice message, sent with the
// page when it is let go. A voice message is for now: LF Hub keeps the clip five minutes, and the
// watch plays it once, within five minutes of the page. The page's push names the clip, with a
// token that fetches it. The watch's notification extension fetches it as the page comes in, keeps
// it in the App Group for the app to play, and attaches it to the alert.

/// The voice message a page carries (`lfPage.voice`).
struct PageVoice: Codable, Equatable {
    /// The clip's id on the hub.
    let id: String
    /// Its length, in milliseconds.
    let ms: Int
    /// Fetches it from the hub, in the `X-LFHub-Clip` header.
    let token: String

    init?(_ object: Any?) {
        guard let voice = object as? [String: Any], let id = voice["id"] as? String,
              let token = voice["token"] as? String, !id.isEmpty, !token.isEmpty
        else { return nil }
        self.id = id
        ms = (voice["ms"] as? NSNumber)?.intValue ?? 0
        self.token = token
    }

    /// Its length in whole seconds, at least 1.
    var seconds: Int { max(1, Int((Double(ms) / 1000).rounded())) }
}

/// The voice messages that came in, kept in the App Group until played, five minutes at most, one
/// file a page.
enum PagerVoiceFiles {
    /// A voice message plays within this long of its page, or not at all.
    static let lifetime: TimeInterval = 5 * 60

    /// The page's voice message can still be played: within five minutes, and not played yet.
    static func playable(_ page: PagePayload) -> Bool {
        page.voice != nil && Date().timeIntervalSince(page.at) < lifetime && !PagerAppGroup.wasPlayed(page.id)
    }

    private static var directory: URL? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroupID.current())
        else { return nil }
        let directory = base.appendingPathComponent("PagerVoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func url(for pageID: String) -> URL? {
        directory?.appendingPathComponent("\(pageID).m4a")
    }

    /// The page's voice message, when it was fetched.
    static func saved(for pageID: String) -> URL? {
        guard let url = url(for: pageID), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// The page's voice message, fetched from the hub at `hubURL` unless it was already; nil when the
    /// hub no longer has it or cannot be reached.
    static func fetch(_ voice: PageVoice, pageID: String, hubURL: String) async -> URL? {
        if let saved = saved(for: pageID) { return saved }
        guard let target = url(for: pageID), let source = URL(string: "\(hubURL)/v1/pager/voice/\(voice.id)") else {
            return nil
        }
        var request = URLRequest(url: source, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(voice.token, forHTTPHeaderField: "X-LFHub-Clip")
        guard let result = try? await URLSession.shared.data(for: request) else { return nil }
        let (data, response) = result
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        removeOld()
        guard (try? data.write(to: target, options: .atomic)) != nil else { return nil }
        return target
    }

    /// Drops the page's voice message.
    static func remove(pageID: String) {
        if let url = url(for: pageID) { try? FileManager.default.removeItem(at: url) }
    }

    /// The clip as an alert's attachment. An attachment takes its file away, so it gets a copy.
    static func attachment(for file: URL) -> UNNotificationAttachment? {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "voice", url: copy,
                                             options: [UNNotificationAttachmentOptionsTypeHintKey: "com.apple.m4a-audio"])
    }

    /// Drops the voice messages older than five minutes.
    static func removeOld() {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                       includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let cutoff = Date().addingTimeInterval(-lifetime)
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? FileManager.default.removeItem(at: file) }
        }
    }
}
