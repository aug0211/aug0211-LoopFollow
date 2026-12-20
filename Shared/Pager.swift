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

/// Pager on one phone and its watch: the buttons, the first being where Pager starts, and the presets
/// (Quick Messages) and Quick Replies, in the order they show.
struct PagerSettings: Codable, Equatable {
    var buttons: [PagerButton] = [PagerButton(target: PagerButton.everyone, label: "Everyone", color: PagerColors.purple)]
    /// Fork: the presets, each a message Pager sends with a page and how long it is good for.
    var presets: [PagerPreset] = PagerText.defaultMessages.map(PagerPreset.guess)
    /// Answer a page from its alert, the first `PagerText.alertReplies` of them.
    var replies: [String] = PagerText.defaultReplies

    /// The presets' messages, in order. Setting them keeps each one's window, by its words; a new one
    /// gets the window its words suggest (`PagerPreset.guess`).
    var messages: [String] {
        get { presets.map(\.text) }
        set {
            let old = presets
            presets = newValue.map { text in old.first { $0.text == text } ?? PagerPreset.guess(text) }
        }
    }

    /// The preset with these words, else a message said or typed, open for `PagerWindow.typed`.
    func preset(for text: String) -> PagerPreset {
        presets.first { $0.text == text } ?? PagerPreset(text: text, minutes: PagerWindow.typed)
    }

    private enum CodingKeys: String, CodingKey {
        case buttons, presets, messages, replies
    }

    /// Settings saved before a key existed take its default; Quick Messages saved before presets
    /// had windows get the window their words suggest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PagerSettings()
        buttons = try container.decodeIfPresent([PagerButton].self, forKey: .buttons) ?? defaults.buttons
        // "All" is "Everyone" now, the family's group chat.
        for index in buttons.indices where buttons[index].pagesEveryone && buttons[index].label == "All" {
            buttons[index].label = "Everyone"
        }
        if let presets = try container.decodeIfPresent([PagerPreset].self, forKey: .presets) {
            self.presets = presets
        } else if let messages = try container.decodeIfPresent([String].self, forKey: .messages) {
            presets = messages.map(PagerPreset.guess)
        } else {
            presets = defaults.presets
        }
        replies = try container.decodeIfPresent([String].self, forKey: .replies) ?? defaults.replies
    }

    /// The messages go too, for a watch app from before presets had windows.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(buttons, forKey: .buttons)
        try container.encode(presets, forKey: .presets)
        try container.encode(messages, forKey: .messages)
        try container.encode(replies, forKey: .replies)
    }

    /// The label of the person's button, for "Dad paged you": their user's name on LF Hub, which the
    /// button follows (`followNames`); nil without a button for them.
    func label(for personID: String) -> String? {
        let id = PagerID.normalized(personID)
        return buttons.first { $0.target == id }?.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Each person's button takes their user's name, by hub id (`names`), so Pager shows the name LF
    /// Hub gives them everywhere. Whether a name changed.
    mutating func followNames(_ names: [String: String]) -> Bool {
        let byID = Dictionary(names.map { (PagerID.normalized($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for index in buttons.indices where !buttons[index].pagesEveryone {
            guard let name = byID[buttons[index].target].map(PagerText.shortName), !name.isEmpty,
                  name != buttons[index].label
            else { continue }
            buttons[index].label = name
            changed = true
        }
        return changed
    }

    /// For the watch's settings, which travel as a property list.
    var data: Data? { try? JSONEncoder().encode(self) }

    init() {}

    init?(data: Data?) {
        guard let data, let settings = try? JSONDecoder().decode(PagerSettings.self, from: data) else { return nil }
        self = settings
    }
}

/// Fork: a Pager preset: a short message sent with a page, "Take 1 tab", and how long the page is good
/// for. Once its window ends, the page expires everywhere it went, its alert too, so nobody acts on an
/// old one. An ask, as "I need help", is open until someone takes it instead.
struct PagerPreset: Codable, Equatable, Hashable, Identifiable {
    var text: String
    /// Minutes the page is open for; 0 for an ask, open until someone takes it.
    var minutes: Int

    var id: String { text }
    var untilTaken: Bool { minutes == 0 }

    /// The windows Settings offers, the ask last.
    static let choices = [5, 10, 15, 30, 60, 0]

    /// "5 min", "1 hour", or "Until someone takes it".
    static func label(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Until someone takes it"
        case 60: return "1 hour"
        default: return "\(minutes) min"
        }
    }

    var windowLabel: String { Self.label(minutes) }

    /// The window a message's words suggest, for one without its own: an ask for help is open until
    /// someone takes it, a meal for 30 minutes, anything else, as tabs or juice, for 5.
    static func guess(_ text: String) -> PagerPreset {
        let words = text.lowercased()
        if words.contains("help") { return PagerPreset(text: text, minutes: 0) }
        if words.contains("eat") { return PagerPreset(text: text, minutes: 30) }
        return PagerPreset(text: text, minutes: PagerWindow.plain)
    }
}

/// Fork: how long a page without a preset is good for, in minutes.
enum PagerWindow {
    /// A page alone, or a voice message alone.
    static let plain = 5
    /// A message said or typed.
    static let typed = 30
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

/// Fork: Pager's one button, as Walkie-Talkie's. A touch ticks and darkens it. Let go before `counts`
/// and it was a brush of the screen: nothing goes, and there is no sound. Still down at `counts`, the
/// press counts: the chirp plays, and once it ends the voice message records. Let go on the button and
/// it goes, as a voice message when the whole press reached `voice` or speech was heard, else as a
/// page. Sliding off the button while the press counts drops it.
enum PagerPress {
    /// Fork: the chirp on the device that pages, a quarter of full volume: it only says the press
    /// counted. The person paged hears their alert at full volume.
    static let chirpVolume: Float = 0.25
    /// Down this long, a press counts; shorter is a brush of the screen.
    static let counts: TimeInterval = 0.25
    /// A press this long, from the touch, goes as a voice message even when no speech was heard.
    static let voice: TimeInterval = 1
    /// After the finger leaves the button while a press counts, how long to wait for the let-go on it
    /// that sends; without one, the finger slid off and nothing goes.
    static let slideOff: TimeInterval = 0.15
    /// Speech, to the recorder's meter: this loud (dB below full scale, averaged over about 50 ms)
    /// for `speechTime` in all. A starting point, to set from the levels LF Hub's log shows.
    static let speechLevel: Float = -32
    static let speechTime: TimeInterval = 0.15
    /// How often the recorder's meter is read while a voice message records.
    static let meterInterval: TimeInterval = 0.05
    /// Recording starts this long after the chirp starts: the chirp is 0.22 s, so the clip does not
    /// open with it.
    static let afterChirp: TimeInterval = 0.25
}

/// Fork: how long recent Pager presses lasted and how each ended, sent with the next page so LF Hub's
/// log shows them, to set `PagerPress.counts` from real presses: "120x" a brush that sent nothing,
/// "430p" a page, "2300v" a voice message, "1800c" one slid off; "@-41" after one the loudest the
/// microphone heard, in dB, to set `PagerPress.speechLevel`. The last 20.
@MainActor
enum PagerPressLog {
    enum Outcome: String {
        case brush = "x"
        case page = "p"
        case voice = "v"
        case canceled = "c"
    }

    private static var recent: [String] = []

    static func note(_ seconds: TimeInterval, _ outcome: Outcome, loudest: Float? = nil) {
        var entry = "\(max(0, Int((seconds * 1000).rounded())))\(outcome.rawValue)"
        if let loudest, loudest.isFinite { entry += "@\(Int(loudest.rounded()))" }
        recent.append(entry)
        if recent.count > 20 { recent.removeFirst(recent.count - 20) }
    }

    /// The presses so far, comma separated, emptied for the next page; nil for none.
    static func take() -> String? {
        guard !recent.isEmpty else { return nil }
        defer { recent.removeAll() }
        return recent.joined(separator: ",")
    }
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
    /// alerts, 10 seconds apart, each with the beep and a tap, while the page goes unseen. Looking at
    /// its alert (its long look), answering or opening it, or opening the app drops them, so an alert
    /// already seen never seems to be another one.
    enum PagerFollowUps {
        /// Seconds after the page, one alert each: only once it has gone unseen for 10 seconds.
        static let offsets: [TimeInterval] = [10, 20, 30]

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
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: offset, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: id, content: followUp, trigger: trigger))
            }
        }

        /// The page was seen, answered, opened or dismissed: its alerts still to come are dropped, and
        /// the copies shown; the page's own alert stays.
        static func stop(pageID: String) {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids(for: pageID))
            center.removeDeliveredNotifications(withIdentifiers: ids(for: pageID))
        }

        /// The app was opened, where its pages show: every page's alerts still to come are dropped.
        static func stopAll() {
            let center = UNUserNotificationCenter.current()
            center.getPendingNotificationRequests { requests in
                let ids = requests.map(\.identifier).filter {
                    $0.hasPrefix("lfpage-") && !$0.hasPrefix("lfpage-reply-") && !$0.hasPrefix("lfpage-done-")
                }
                if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
            }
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
    /// The short message it carries, if any ("take 1 tab").
    let text: String?
    /// What it is besides a page; nil for a page.
    let kind: Kind?
    /// The page a reply answers, or that was marked done.
    let about: String?
    /// A page's update: who marked it done, and their name as LF Hub gives it, "you" on their own.
    let doneBy: String?
    let doneByName: String?
    /// A tapback: the emoji, one of `PagerTapback.all`.
    let emoji: String?
    /// Fork: when a page's window ends; nil for none.
    let expiresAt: Date?
    /// Fork: an ask, open until someone takes it, as "I need help".
    let untilTaken: Bool?
    /// Fork: the person's newest reading as LF Hub put it on the alert, "BG 68 ↓ -4".
    let bg: String?
    /// Fork: the message of the open page this one replaced.
    let replaces: String?
    /// Fork: why a cancel's page ended when its sender did not cancel it: "expired" or "replaced".
    let ended: String?
    /// Fork: "replaced": the newer page's message.
    let replacedBy: String?
    /// Fork: a ❓ nudge, as loud as a page.
    let loud: Bool?

    /// Fork: an ask, which I'm on it takes.
    var isAsk: Bool { untilTaken == true }

    /// What a Pager push is besides a page, which is open until one of the people it went to marks
    /// it done, or its sender cancels it.
    enum Kind: String, Codable {
        /// A reply to a page, never done.
        case reply
        /// To a page's sender, from the person who marked it done: "User: ✅ Done", as loud as a page.
        case done
        /// To the people a page went to, quietly, in place of its alert, once it is done.
        case update
        /// To the people a page went to, quietly, in place of its alert, once its sender canceled it.
        case cancel
        /// A tapback on a message, as in Messages: to whoever sent it, or, on one's own, to whom it
        /// went; a normal alert, "Loved “take 1 tab”", never as loud as a page.
        case reaction
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let page = userInfo["lfPage"] as? [String: Any], let id = page["id"] as? String,
              let from = page["from"] as? String
        else { return nil }
        self.id = id
        self.from = PagerID.normalized(from)
        fromName = (page["fromName"] as? String).map(PagerText.shortName) ?? "Someone"
        all = page["all"] as? Bool ?? false
        at = (page["at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        voice = PageVoice(page["voice"])
        text = (page["text"] as? String).map(PagerText.clean).flatMap { $0.isEmpty ? nil : $0 }
        kind = (page["kind"] as? String).flatMap(Kind.init(rawValue:))
        about = (page["about"] as? String).map(PagerID.normalized)
        doneBy = (page["doneBy"] as? String).map(PagerID.normalized)
        doneByName = (page["doneByName"] as? String).map(PagerText.shortName)
        emoji = page["emoji"] as? String
        expiresAt = (page["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        untilTaken = page["untilTaken"] as? Bool
        bg = page["bg"] as? String
        replaces = page["replaces"] as? String
        ended = page["ended"] as? String
        replacedBy = page["replacedBy"] as? String
        loud = page["loud"] as? Bool
    }

    /// The page this is about: itself, or the page a reply answers or that was marked done.
    var pageID: String { PagerID.normalized(about ?? id) }

    /// A page, which ✅ Done answers, not a reply, a Done or an update.
    var isPage: Bool { kind == nil }

    static let category = "lfhub-page"
    /// Fork: an ask's category: I'm on it, then Reply….
    static let askCategory = "lfhub-ask"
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

    /// The alert's title and body, with the names this watch gives the people. A Done's body, what
    /// was done, is LF Hub's: nil here.
    static func alert(for page: PagePayload) -> (title: String, body: String?) {
        let name = settings.label(for: page.from) ?? page.fromName
        switch page.kind {
        case .done:
            return (PagerText.doneTitle(name: name, ask: page.isAsk, answer: page.emoji), nil)
        case .cancel:
            switch page.ended {
            case "expired": return PagerText.expired(name: name, text: page.text)
            case "replaced": return PagerText.replaced(name: name, text: page.text, by: page.replacedBy)
            default: return PagerText.canceled(name: name, text: page.text)
            }
        case .update:
            let doer = page.doneBy.flatMap { settings.label(for: $0) } ?? page.doneByName ?? "someone"
            return PagerText.update(name: name, text: page.text, doneBy: doer, ask: page.isAsk, answer: page.emoji)
        case .reply, nil:
            return PagerText.withLines(PagerText.alert(name: name, text: page.text, all: page.all,
                                                       voiceSeconds: page.voice?.seconds),
                                       bg: page.bg, replaces: page.replaces, until: page.expiresAt)
        case .reaction:
            // What they did, "Loved “take 1 tab”", is LF Hub's.
            return (name, nil)
        }
    }
}

/// Fork: Pager's tapbacks, as LF Hub offers them (HubEngine.Tapbacks): ✅, which marks an open page
/// done, and ❓, a nudge as loud as a page: whoever sent it, or, on one's own, those it went to. Older
/// tapbacks still show by name.
enum PagerTapback {
    static let all = ["✅", "❓", "👍", "👎"]
    /// Fork: yes and no (LF Hub's HubEngine.Answers): from one an open page went to, not an ask, they
    /// answer it, as "feel low?" asks, and mark it done with the answer.
    static let answers = ["👍", "👎"]

    /// Fork: an answer as its alert says it: "👍 Yes", "👎 No".
    static func answered(_ emoji: String) -> String {
        emoji == "👎" ? "👎 No" : "\(emoji) Yes"
    }

    static func name(_ emoji: String) -> String {
        switch emoji {
        case "✅": return "Done"
        case "❓": return "Question"
        case "❤️": return "Love"
        case "👍": return "Yes"
        case "👎": return "No"
        case "😂": return "Haha"
        case "‼️": return "Emphasize"
        default: return emoji
        }
    }
}

/// Fork: the Pager chat on screen, by its button's target, so what comes into it while it shows comes
/// in quietly, as a message does into the conversation open in Messages; nil for none.
enum PagerOpenChat {
    private static let lock = NSLock()
    private static var current: String?

    static var target: String? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    /// Whether `page` goes into the chat on screen: Everyone's, for one to everyone; else theirs.
    static func shows(_ page: PagePayload) -> Bool {
        guard let target else { return false }
        if target == PagerButton.everyone { return page.all }
        return !page.all && page.from == PagerID.normalized(target)
    }
}

// Fork: Pager voice. Holding a Pager button on the watch records a voice message, sent with the
// page when it is let go. A voice message is for now: LF Hub keeps the clip five minutes, and the
// watch plays it once, within five minutes of the page. The page's push names the clip, with a
// token that fetches it. The watch's notification extension fetches it as the page comes in, keeps
// it in the App Group, and the app plays it as soon as it opens, on Pager, on the sender's button.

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

/// Fork: a person's face in a chat, under the latest message they have read there
/// (PagerConversation.seen(in:)).
struct PagerSeenFace: Equatable, Identifiable {
    /// The person, by the hub id of their phone.
    let person: String
    /// Their name on LF Hub, for one without a Pager button.
    let name: String
    /// When they read that message, or sent it.
    let at: Date

    var id: String { person }

    /// The most faces under a message; the rest show as "+2".
    static let shown = 5
}

/// Fork: voice messages in the chat. LF Hub keeps a voice message's clip with the message for its day
/// (GET /v1/pager/messages/{id}/voice), so the chat plays it on any device, as often as asked, that
/// day. A device fetches a clip as it first plays and keeps it in its caches for the day, by message.
enum PagerChatVoice {
    /// As long as LF Hub keeps the message.
    static let lifetime: TimeInterval = 24 * 60 * 60

    private static var directory: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let directory = caches.appendingPathComponent("PagerChatVoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Where the message's clip is kept; nil for an id that is not a hub id.
    private static func url(for messageID: String) -> URL? {
        guard let id = UUID(uuidString: messageID) else { return nil }
        return directory?.appendingPathComponent("\(id.uuidString).m4a")
    }

    /// The message's clip, kept since it first played.
    static func saved(_ messageID: String) -> URL? {
        guard let url = url(for: messageID), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Keeps the message's clip; its file, or nil when it cannot be kept. Clips past their day go.
    static func save(_ clip: Data, for messageID: String) -> URL? {
        removeOld()
        guard !clip.isEmpty, let url = url(for: messageID), (try? clip.write(to: url, options: .atomic)) != nil
        else { return nil }
        return url
    }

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

// Fork: Pager messages. A page can carry a short message: a Quick Message picked on Pager, or one
// said or typed there, or a Quick Reply picked on a page's alert, which pages the sender back. Each
// phone keeps its own lists under Settings → Pager, in the order they show, and its watch gets them
// with the rest of Pager's settings.

/// A page's message, and how its alert shows it. LF Hub builds the alert by the same rule
/// (PageAlertText), and the watch builds it again with the name it gives the sender.
enum PagerText {
    /// The most characters, the sender's name, ": " and "…" included, of a title that shows whole:
    /// about a line in Notification Center on a 42 mm watch.
    static let titleLimit = 15
    /// The longest message a page carries; LF Hub refuses longer.
    static let maxLength = 100
    /// The Quick Replies a page's alert offers, the first in the list, after ✅ Done and before
    /// Reply…, to fill Apple's four buttons.
    static let alertReplies = 2

    /// None: the Quick Messages are the ones set under Settings → Pager.
    static let defaultMessages: [String] = []
    /// None: the Quick Replies are the ones set under Settings → Pager.
    static let defaultReplies: [String] = []

    /// A person's name on Pager: the part of their phone's name before a possessive, "Dad" from
    /// "Dad’s iPhone 17 Pro", so the alert's title has room for the message; the whole name without
    /// one. LF Hub shortens names the same way (PageAlertText.ShortName).
    static func shortName(_ name: String) -> String {
        let characters = Array(name.trimmingCharacters(in: .whitespacesAndNewlines))
        for index in characters.indices where index > 0 && index + 1 < characters.count {
            guard characters[index] == "'" || characters[index] == "’",
                  characters[index + 1] == "s" || characters[index + 1] == "S",
                  index + 2 == characters.count || characters[index + 2].isWhitespace
            else { continue }
            let prefix = String(characters[..<index]).trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty { return prefix }
        }
        return String(characters)
    }

    /// The message's words with single spaces, line breaks included, at most `maxLength` characters.
    static func clean(_ raw: String) -> String {
        let words = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return String(words.joined(separator: " ").prefix(maxLength))
    }

    /// The alert of a page: "Dad paged you" alone; "Dad: take 1 tab" with a message that fits the
    /// title, and otherwise the title cut after the last whole word that fits, with "…", and the
    /// whole message as the body's first line. The body ends with "Paged everyone" or the voice
    /// message's length, as a page without a message.
    static func alert(name: String, text: String?, all: Bool, voiceSeconds: Int?) -> (title: String, body: String?) {
        let info: String? = voiceSeconds.map { all ? "Voice message to everyone, \($0)s" : "Voice message, \($0)s" }
            ?? (all ? "Paged everyone" : nil)
        guard let text, !text.isEmpty else { return ("\(name) paged you", info) }
        let title = Array("\(name): \(text)")
        guard let cut = cutIndex(title, nameLength: name.count) else { return ("\(name): \(text)", info) }
        let shown = trimmingTrailingSpace(String(title[..<cut])) + "…"
        return (shown, info.map { "\(text)\n\($0)" } ?? text)
    }

    /// A page marked done, to its sender: "User: ✅ Done"; an ask, "Dad is on it" (LF Hub's
    /// PageAlertText.Done).
    static func doneTitle(name: String, ask: Bool = false, answer: String? = nil) -> String {
        if ask { return "\(name) is on it" }
        // Fork: a page answered yes or no: "User: 👍 Yes".
        if let answer, PagerTapback.answers.contains(answer) { return "\(name): \(PagerTapback.answered(answer))" }
        return "\(name): ✅ Done"
    }

    /// Fork: a question, as "feel low?", which 👍 Yes and 👎 No answer: its message ends with "?"
    /// (LF Hub's PageAlertText.IsQuestion).
    static func isQuestion(_ text: String?) -> Bool {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") == true
    }

    /// Fork: a page's alert with the lines after its message, each its own: the person's newest
    /// reading, "BG 68 ↓ -4", what it replaces, "Replaces “Take 1 tab”", and until when it is good,
    /// "Good until 12:09" (LF Hub's PageAlertText.WithLines, without the last).
    static func withLines(_ alert: (title: String, body: String?), bg: String?, replaces: String?,
                          until: Date?) -> (title: String, body: String?)
    {
        var lines: [String] = []
        if let bg, !bg.isEmpty { lines.append(bg) }
        if let replaces, !replaces.isEmpty { lines.append("Replaces “\(replaces)”") }
        if let until { lines.append(goodUntil(until)) }
        guard !lines.isEmpty else { return alert }
        if let body = alert.body, !body.isEmpty { lines.append(body) }
        return (alert.title, lines.joined(separator: "\n"))
    }

    /// Fork: "Good until 12:09".
    static func goodUntil(_ date: Date) -> String {
        "Good until \(date.formatted(date: .omitted, time: .shortened))"
    }

    /// Fork: a page whose window ended before anyone marked it done, in its alert's place: "⏱ Dad:
    /// take 1 tab", "Expired. Don't act on it." (PageAlertText.Expired).
    static func expired(name: String, text: String?) -> (title: String, body: String?) {
        ("⏱ " + alert(name: name, text: text, all: false, voiceSeconds: nil).title, "Expired. Don't act on it.")
    }

    /// Fork: a page a newer one replaced, in its alert's place: "↻ Dad: take 1 tab", "Replaced by “Take 2
    /// tabs”" (PageAlertText.Replaced).
    static func replaced(name: String, text: String?, by newer: String?) -> (title: String, body: String?) {
        ("↻ " + alert(name: name, text: text, all: false, voiceSeconds: nil).title,
         newer.map { "Replaced by “\($0)”" } ?? "Replaced by a newer message")
    }

    /// A page's alert once its sender canceled it: "🚫 Dad: take 1 tab", "Canceled" (PageAlertText.Canceled).
    static func canceled(name: String, text: String?) -> (title: String, body: String?) {
        ("🚫 " + alert(name: name, text: text, all: false, voiceSeconds: nil).title, "Canceled")
    }

    /// A page's alert once it is done: "✅ Dad: take 1 tab", "Done by User"; an ask's, "Dad is on it"
    /// (PageAlertText.Update).
    static func update(name: String, text: String?, doneBy: String, ask: Bool = false,
                       answer: String? = nil) -> (title: String, body: String?)
    {
        let title = alert(name: name, text: text, all: false, voiceSeconds: nil).title
        if ask { return ("✅ " + title, doneBy == "you" ? "You're on it" : "\(doneBy) is on it") }
        // Fork: answered yes or no: "👎 Dad: feel low?", "User said no".
        if let answer, PagerTapback.answers.contains(answer) {
            let said = answer == "👎" ? "no" : "yes"
            return ("\(answer) " + title, doneBy == "you" ? "You said \(said)" : "\(doneBy) said \(said)")
        }
        return ("✅ " + title, "Done by \(doneBy)")
    }

    /// What of the message shows on the title line after "Name: ", and the rest, which shows only
    /// in the body; the rest is empty when the whole message fits.
    static func titleSplit(name: String, text: String) -> (shown: String, rest: String) {
        let title = Array("\(name): \(text)")
        let start = name.count + 2
        guard let cut = cutIndex(title, nameLength: name.count) else { return (text, "") }
        guard cut > start else { return ("", text) }
        let shown = trimmingTrailingSpace(String(title[start ..< cut]))
        let rest = String(title[cut...]).trimmingCharacters(in: .whitespaces)
        return (shown, rest)
    }

    /// How many characters of `title` stay before "…": up to the last space that leaves room for it,
    /// after the message's first word, else all the room. Nil when the title fits whole.
    private static func cutIndex(_ title: [Character], nameLength: Int) -> Int? {
        guard title.count > titleLimit else { return nil }
        let room = titleLimit - 1
        let nameEnd = nameLength + 2
        var index = room
        while index > nameEnd {
            if title[index] == " " { return index }
            index -= 1
        }
        return room
    }

    private static func trimmingTrailingSpace(_ text: String) -> String {
        var text = text
        while text.last?.isWhitespace == true {
            text.removeLast()
        }
        return text
    }
}

/// The buttons on Pager's alerts, which answer without opening the app. A page's: ✅ Done, which marks
/// it done and tells its sender, then the first `PagerText.alertReplies` Quick Replies, each paging
/// the sender back with it, and Reply…, to say or type one. A reply's, and a Done's: Reply… alone. A
/// page's update, once it is done or canceled, has none. Fork: a reply or a tapback about a page still
/// open has the buttons of who gets it (LF Hub's OpenPageRole): the page's own for one it went to, ✅
/// Done and Reply… for its sender. On the iPhone and the Mac, every alert but a page's or an ask's has
/// Clear too, and a finished page's update Clear All Finished; the watch has its own Dismiss.
enum PagerReplies {
    /// A Quick Reply's action: this, then the reply itself.
    static let actionPrefix = "lfhub.page.reply:"
    /// Reply…, which asks for the message.
    static let typedAction = "lfhub.page.reply.typed"
    /// ✅ Done.
    static let doneAction = "lfhub.page.done"
    /// The category of a reply, and of a Done (LF Hub's PageReplyCategory).
    static let replyCategory = "lfhub-reply"
    /// Fork: the category of a reply or a tapback to a page's sender while the page is open (LF Hub's
    /// PageAnswerCategory): ✅ Done, which closes it, then Reply….
    static let answerCategory = "lfhub-answer"
    /// Fork: the category of a page's update once it is done, canceled, replaced or expired (LF Hub's
    /// PageUpdateCategory).
    static let updateCategory = "lfhub-done"
    /// Fork: the category of a question, as "feel low?", and of a reply or a tapback about one still
    /// open, to one it went to (LF Hub's PageQuestionCategory): 👍 Yes, 👎 No, a Quick Reply, Reply….
    static let questionCategory = "lfhub-question"
    /// Fork: 👍 Yes or 👎 No: this, then the tapback.
    static let answerPrefix = "lfhub.page.answer:"
    /// Fork: Clear: the alert goes from Notification Center.
    static let clearAction = "lfhub.page.clear"
    /// Fork: Clear All Finished: every Pager alert of a page that is done, canceled, replaced or expired
    /// goes, and the "✅ Done" each sender got.
    static let clearFinishedAction = "lfhub.page.clear.finished"

    /// The page's alert category and the reply's, with `replies`.
    static func categories(_ replies: [String]) -> [UNNotificationCategory] {
        var seen = Set<String>()
        let quick = replies.map(PagerText.clean).filter { !$0.isEmpty && seen.insert($0).inserted }
        let typed = UNTextInputNotificationAction(identifier: typedAction, title: "Reply…", options: [],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        var answers: [UNNotificationAction] = quick.prefix(PagerText.alertReplies).map {
            UNNotificationAction(identifier: actionPrefix + $0, title: $0, options: [])
        }
        // Fork: a question's: 👍 Yes and 👎 No, then the first Quick Reply, to fill four buttons.
        let yesNo = PagerTapback.answers.map {
            UNNotificationAction(identifier: answerPrefix + $0, title: PagerTapback.answered($0), options: [])
        }
        let questionAnswers: [UNNotificationAction] = yesNo + Array(answers.prefix(1)) + [typed]
        answers.append(typed)
        let done = UNNotificationAction(identifier: doneAction, title: "✅ Done", options: [])
        // Fork: an ask, as "I need help": I'm on it takes it, as ✅ Done does a page.
        let onIt = UNNotificationAction(identifier: doneAction, title: "I'm on it", options: [])
        // Fork: Clear, on the iPhone and the Mac; a watch's alert has its own Dismiss.
        #if os(watchOS)
            let clear: [UNNotificationAction] = []
            let finished: [UNNotificationAction] = []
        #else
            let clear = [UNNotificationAction(identifier: clearAction, title: "Clear", options: [])]
            let finished = [UNNotificationAction(identifier: clearFinishedAction, title: "Clear All Finished", options: [])]
        #endif
        // Dismissing a page reaches the app too, which stops the alerts that follow it on the watch.
        return [
            UNNotificationCategory(identifier: PagePayload.category, actions: [done] + answers, intentIdentifiers: [],
                                   options: [.customDismissAction]),
            UNNotificationCategory(identifier: PagePayload.askCategory, actions: [onIt, typed], intentIdentifiers: [],
                                   options: [.customDismissAction]),
            UNNotificationCategory(identifier: replyCategory, actions: [typed] + clear, intentIdentifiers: [],
                                   options: [.customDismissAction]),
            UNNotificationCategory(identifier: answerCategory, actions: [done, typed] + clear, intentIdentifiers: [],
                                   options: [.customDismissAction]),
            UNNotificationCategory(identifier: questionCategory, actions: questionAnswers, intentIdentifiers: [],
                                   options: [.customDismissAction]),
            UNNotificationCategory(identifier: updateCategory, actions: clear + finished, intentIdentifiers: [],
                                   options: []),
        ]
    }

    /// Fork: the page whose alert's 👍 Yes or 👎 No was tapped, and the answer; nil for any other.
    static func answer(_ response: UNNotificationResponse) -> (page: PagePayload, emoji: String)? {
        let action = response.actionIdentifier
        guard action.hasPrefix(answerPrefix),
              let page = PagePayload(userInfo: response.notification.request.content.userInfo)
        else { return nil }
        let emoji = String(action.dropFirst(answerPrefix.count))
        return PagerTapback.answers.contains(emoji) ? (page, emoji) : nil
    }

    /// Fork: Clear or Clear All Finished was tapped on a Pager alert.
    static func clears(_ response: UNNotificationResponse) -> Bool {
        response.actionIdentifier == clearAction || response.actionIdentifier == clearFinishedAction
    }

    /// Fork: Clear takes the alert out of Notification Center; Clear All Finished takes every Pager
    /// alert of a finished page with it: an update (done, canceled, replaced or expired) or a ✅ Done.
    static func clear(_ response: UNNotificationResponse) async {
        let center = UNUserNotificationCenter.current()
        var ids = [response.notification.request.identifier]
        if response.actionIdentifier == clearFinishedAction {
            for alert in await center.deliveredNotifications() {
                guard let page = PagePayload(userInfo: alert.request.content.userInfo),
                      page.kind == .update || page.kind == .cancel || page.kind == .done
                else { continue }
                ids.append(alert.request.identifier)
            }
        }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// The page whose alert's ✅ Done was tapped; nil for any other answer.
    static func done(_ response: UNNotificationResponse) -> PagePayload? {
        guard response.actionIdentifier == doneAction else { return nil }
        return PagePayload(userInfo: response.notification.request.content.userInfo)
    }

    /// The page a reply on its alert answers, and the reply; nil for any other answer.
    static func reply(_ response: UNNotificationResponse) -> (page: PagePayload, text: String)? {
        guard let page = PagePayload(userInfo: response.notification.request.content.userInfo) else { return nil }
        let action = response.actionIdentifier
        let raw: String
        if action == typedAction, let typed = (response as? UNTextInputNotificationResponse)?.userText {
            raw = typed
        } else if action.hasPrefix(actionPrefix) {
            raw = String(action.dropFirst(actionPrefix.count))
        } else {
            return nil
        }
        let text = PagerText.clean(raw)
        return text.isEmpty ? nil : (page, text)
    }

    /// Puts `categories` in place of Pager's among those registered, keeping the others, and drops
    /// those whose identifier starts with `replacingPrefix`. One change at a time, so two made
    /// together both stay.
    static func register(_ categories: [UNNotificationCategory], replacingPrefix: String? = nil) {
        let ids = Set(categories.map(\.identifier))
        registering.async {
            let center = UNUserNotificationCenter.current()
            let done = DispatchSemaphore(value: 0)
            center.getNotificationCategories { current in
                var all = current.filter { category in
                    !ids.contains(category.identifier)
                        && !(replacingPrefix.map { category.identifier.hasPrefix($0) } ?? false)
                }
                all.formUnion(categories)
                center.setNotificationCategories(all)
                done.signal()
            }
            _ = done.wait(timeout: .now() + 5)
        }
    }

    private static let registering = DispatchQueue(label: "PagerReplies.register")

    /// Fork: takes the alerts of these pages and replies out of Notification Center once they are read
    /// here, as Messages does: their own, and their updates. LF Hub hears they are gone here, so a
    /// page's later update or cancel adds no alert where there is none.
    static func removeAlerts(for ids: [String]) {
        let read = Set(ids.map { PagerID.normalized($0) })
        guard !read.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let alerts = delivered.filter {
                guard let page = PagePayload(userInfo: $0.request.content.userInfo),
                      read.contains(PagerID.normalized(page.id))
                else { return false }
                return page.isPage || page.kind == .reply || page.kind == .update
            }.map(\.request.identifier)
            if !alerts.isEmpty { center.removeDeliveredNotifications(withIdentifiers: alerts) }
        }
    }

    /// Takes the alert of page `pageID` out of Notification Center, the page's own or its update, once
    /// it is done here.
    static func removeAlert(pageID: String) {
        let id = PagerID.normalized(pageID)
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let alerts = delivered.filter {
                guard let page = PagePayload(userInfo: $0.request.content.userInfo) else { return false }
                return (page.isPage || page.kind == .update) && PagerID.normalized(page.id) == id
            }.map(\.request.identifier)
            if !alerts.isEmpty { center.removeDeliveredNotifications(withIdentifiers: alerts) }
        }
    }
}

// Fork: Pager's conversations. LF Hub keeps each page, and each reply to one, for a day. A page is
// open until one of the people it went to marks it done; then its sender is told, as loud as a page,
// and its alert, where the others got it, reads as done. Until then its sender can cancel it: its
// alert, where the people it went to got it, reads as canceled, quietly. The message button's list
// shows, with a person: their pages still open, to mark done; this person's own still open, to
// cancel; the Quick Messages; and the last day's pages and replies between them, each with whether
// it is done or canceled.

/// A page or a reply of the last day, as LF Hub lists them (GET /v1/pager/messages).
struct PagerMessage: Decodable, Equatable, Identifiable {
    let id: String
    let from: String
    let fromName: String
    /// The person it went to; nil for everyone.
    let to: String?
    /// The page a reply answers.
    let about: String?
    let reply: Bool
    let text: String?
    let voiceSeconds: Int?
    let at: Date
    var doneBy: String?
    var doneByName: String?
    var doneAt: Date?
    /// When its sender canceled it.
    var canceledAt: Date?
    /// How it went for each person it went to: when one of their devices got it, and when they read it.
    var receipts: [Receipt] = []
    /// Its tapbacks, one a person at most, oldest first.
    var reactions: [Reaction] = []
    /// Fork: when its window ends; nil for none.
    var expiresAt: Date?
    /// Fork: an ask, open until someone takes it, as "I need help".
    var untilTaken = false
    /// Fork: the newer page that replaced it, and when.
    var replacedBy: String?
    var replacedAt: Date?
    /// Fork: when LF Hub found its window over, with no one marking it done.
    var expiredAt: Date?

    /// A person's tapback on it.
    struct Reaction: Decodable, Equatable {
        /// The person, by the hub id of their phone.
        let person: String
        let name: String
        let emoji: String
        let at: Date

        init(person: String, name: String, emoji: String, at: Date) {
            self.person = person
            self.name = name
            self.emoji = emoji
            self.at = at
        }

        private enum CodingKeys: String, CodingKey {
            case person, name, emoji, at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            person = try PagerID.normalized(c.decode(String.self, forKey: .person))
            name = try c.decodeIfPresent(String.self, forKey: .name).map(PagerText.shortName) ?? "Someone"
            emoji = try c.decode(String.self, forKey: .emoji)
            at = try Date(timeIntervalSince1970: c.decodeIfPresent(Double.self, forKey: .at) ?? 0)
        }
    }

    struct Receipt: Decodable, Equatable {
        /// The person, by the hub id of their phone.
        let person: String
        let name: String
        let deliveredAt: Date?
        let readAt: Date?

        private enum CodingKeys: String, CodingKey {
            case person, name, deliveredAt, readAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            person = try PagerID.normalized(c.decode(String.self, forKey: .person))
            name = try c.decodeIfPresent(String.self, forKey: .name).map(PagerText.shortName) ?? "Someone"
            deliveredAt = try c.decodeIfPresent(Double.self, forKey: .deliveredAt).map { Date(timeIntervalSince1970: $0) }
            readAt = try c.decodeIfPresent(Double.self, forKey: .readAt).map { Date(timeIntervalSince1970: $0) }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, from, fromName, to, about, reply, text, voiceSeconds, at, doneBy, doneByName, doneAt, canceledAt
        case receipts, reactions
        case expiresAt, untilTaken, replacedBy, replacedAt, expiredAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try PagerID.normalized(c.decode(String.self, forKey: .id))
        from = try PagerID.normalized(c.decode(String.self, forKey: .from))
        fromName = try c.decodeIfPresent(String.self, forKey: .fromName).map(PagerText.shortName) ?? "Someone"
        to = try c.decodeIfPresent(String.self, forKey: .to).map(PagerID.normalized)
        about = try c.decodeIfPresent(String.self, forKey: .about).map(PagerID.normalized)
        reply = try c.decodeIfPresent(Bool.self, forKey: .reply) ?? false
        text = try c.decodeIfPresent(String.self, forKey: .text)
        voiceSeconds = try c.decodeIfPresent(Int.self, forKey: .voiceSeconds)
        at = try Date(timeIntervalSince1970: c.decode(Double.self, forKey: .at))
        doneBy = try c.decodeIfPresent(String.self, forKey: .doneBy).map(PagerID.normalized)
        doneByName = try c.decodeIfPresent(String.self, forKey: .doneByName).map(PagerText.shortName)
        doneAt = try c.decodeIfPresent(Double.self, forKey: .doneAt).map { Date(timeIntervalSince1970: $0) }
        canceledAt = try c.decodeIfPresent(Double.self, forKey: .canceledAt).map { Date(timeIntervalSince1970: $0) }
        receipts = try c.decodeIfPresent([Receipt].self, forKey: .receipts) ?? []
        reactions = (try c.decodeIfPresent([Reaction].self, forKey: .reactions) ?? []).sorted { $0.at < $1.at }
        expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt).map { Date(timeIntervalSince1970: $0) }
        untilTaken = try c.decodeIfPresent(Bool.self, forKey: .untilTaken) ?? false
        replacedBy = try c.decodeIfPresent(String.self, forKey: .replacedBy).map(PagerID.normalized)
        replacedAt = try c.decodeIfPresent(Double.self, forKey: .replacedAt).map { Date(timeIntervalSince1970: $0) }
        expiredAt = try c.decodeIfPresent(Double.self, forKey: .expiredAt).map { Date(timeIntervalSince1970: $0) }
    }

    /// The tapback `me` put on it; nil for none.
    func tapback(by me: String?) -> String? {
        reactions.first { $0.person == me }?.emoji
    }

    var isDone: Bool { doneBy != nil }
    var isCanceled: Bool { canceledAt != nil }
    /// Fork: a newer page replaced it.
    var isReplaced: Bool { replacedBy != nil }
    /// Fork: its window has ended, as LF Hub found or as the clock says.
    var isExpired: Bool { expiredAt != nil || expiresAt.map { $0 <= Date() } == true }
    /// A page neither done, canceled, replaced nor past its window.
    var isOpen: Bool { !reply && !isDone && !isCanceled && !isReplaced && !isExpired }

    /// Fork: how long its window is, for its countdown ring; nil for none.
    var window: TimeInterval? { expiresAt.map { $0.timeIntervalSince(at) } }

    /// Who sent it, and to whom, as Pager names them: "Dad", "Dad to Everyone", "To User", "Mom to Dad".
    func people(me: String?, settings: PagerSettings) -> String {
        let target = to.map { settings.label(for: $0) ?? "them" } ?? "Everyone"
        if from == me { return "To \(target)" }
        let sender = settings.label(for: from) ?? fromName
        if to == nil { return "\(sender) to Everyone" }
        return to == me ? sender : "\(sender) to \(target)"
    }

    /// A page's state: "✅ Done by User, 3:42 PM", "✅ Done by you", "🚫 Canceled, 3:45 PM", or "Not
    /// done yet".
    func status(me: String?, settings: PagerSettings) -> String {
        if let canceledAt { return "🚫 Canceled, \(PagerTime.short(canceledAt))" }
        if let doneBy {
            let who = doneBy == me ? "you" : (settings.label(for: doneBy) ?? doneByName ?? "someone")
            if untilTaken, doneBy != from {
                return (who == "you" ? "You're on it" : "\(who) is on it") + (doneAt.map { ", \(PagerTime.short($0))" } ?? "")
            }
            // Fork: answered yes or no: "👍 User said yes, 6:33 PM".
            if let answer {
                let said = answer == "👎" ? "no" : "yes"
                return "\(answer) \(who == "you" ? "You" : who) said \(said)" + (doneAt.map { ", \(PagerTime.short($0))" } ?? "")
            }
            return "✅ Done by \(who)" + (doneAt.map { ", \(PagerTime.short($0))" } ?? "")
        }
        if let replacedAt { return "↻ Replaced, \(PagerTime.short(replacedAt))" }
        if isExpired { return "⏱ Expired, not done" + ((expiredAt ?? expiresAt).map { ", \(PagerTime.short($0))" } ?? "") }
        if untilTaken { return "Waiting for someone to take it" }
        return "Not done yet"
    }

    /// How a message `me` sent went, as Messages says it: "Read 3:42 PM", "Delivered" or "Sent"; to
    /// everyone, "Read by Mom, User" once anyone read it. Nil for a message they did not send.
    func delivery(me: String?, settings: PagerSettings) -> String? {
        guard let me, from == me else { return nil }
        if to != nil, let receipt = receipts.first {
            if let readAt = receipt.readAt { return "Read \(PagerTime.short(readAt))" }
            return receipt.deliveredAt != nil ? "Delivered" : "Sent"
        }
        let readers = receipts.filter { $0.readAt != nil }.map { settings.label(for: $0.person) ?? $0.name }
        if !readers.isEmpty { return "Read by " + readers.joined(separator: ", ") }
        return receipts.contains { $0.deliveredAt != nil } ? "Delivered" : "Sent"
    }

    /// Someone else's, in a chat `me` sees, that `me` has not read yet: one that went to them, or one
    /// that shows to them without going to them, as a Quick Reply in Everyone. Reading it marks it read
    /// for them on LF Hub, which moves their face down in the chat (PagerConversation.seen(in:)).
    func unseen(by me: String?) -> Bool {
        guard let me, from != me else { return false }
        return receipts.first { $0.person == me }?.readAt == nil
    }

    /// Fork: when `me` last nudged it (❓); nil for not.
    func nudgedAt(by me: String?) -> Date? {
        guard let me else { return nil }
        return reactions.first { $0.person == me && $0.emoji == "❓" }?.at
    }

    /// Fork: the answer, 👍 or 👎, of whoever marked it done with one: yes or no.
    var answer: String? {
        guard let doneBy else { return nil }
        return reactions.first { $0.person == doneBy && PagerTapback.answers.contains($0.emoji) }?.emoji
    }

    /// Fork: the tapbacks to show under it: all but its answer, which its status says.
    var shownReactions: [Reaction] {
        reactions.filter { !($0.person == doneBy && PagerTapback.answers.contains($0.emoji)) }
    }

    /// Fork: a question, as "feel low?", that 👍 Yes and 👎 No answer; never an ask.
    var isQuestion: Bool { !reply && !untilTaken && PagerText.isQuestion(text) }

    /// What it said: its message, else its voice message's length, else that it paged.
    var summary: String {
        if let text, !text.isEmpty { return text }
        if let voiceSeconds { return "Voice message, \(voiceSeconds)s" }
        return "Paged"
    }
}

/// Fork: a page's delivery receipt. Its push carries a token for the person it went to, which the
/// device that shows it posts back to LF Hub, with no key, so its sender sees it delivered.
enum PagerDelivery {
    /// The receipt token a page's push carries; nil for none.
    static func token(in userInfo: [AnyHashable: Any]) -> String? {
        guard let page = userInfo["lfPage"] as? [String: Any], let token = page["receipt"] as? String,
              token.count == 32, token.allSatisfy(\.isHexDigit)
        else { return nil }
        return token
    }

    /// Tells the hub at `hubURL` that the page `userInfo` carries reached this device; quietly
    /// nothing when it carries no receipt or the hub can't be reached.
    static func post(userInfo: [AnyHashable: Any], hubURL: String?) async {
        guard let token = token(in: userInfo), let hubURL, !hubURL.isEmpty,
              let url = URL(string: "\(hubURL)/v1/pager/receipt/\(token)")
        else { return }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        _ = try? await URLSession.shared.data(for: request)
    }
}

/// Times in Pager's conversations, which go back a day: "3:40 PM", "Yesterday 9:15 PM".
enum PagerTime {
    static func short(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? time : "Yesterday \(time)"
    }
}

/// This person's pages and replies of the last day, as LF Hub lists them, oldest first.
struct PagerConversation: Equatable {
    /// This person on LF Hub; nil for a watch no phone names.
    var me: String?
    var messages: [PagerMessage]

    init(me: String?, messages: [PagerMessage]) {
        self.me = me
        self.messages = messages
    }

    /// GET /v1/pager/messages's answer; nil for anything else.
    init?(data: Data) {
        struct Answer: Decodable {
            let me: String?
            let messages: [PagerMessage]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        self.init(me: answer.me.map(PagerID.normalized), messages: answer.messages)
    }

    /// The pages to everyone, by id.
    private var everyonePages: Set<String> {
        Set(messages.filter { !$0.reply && $0.to == nil }.map(\.id))
    }

    /// Whether `message` belongs to `button`'s chat. Everyone is the family's group chat: the pages
    /// to everyone and the replies to them. A person's chat holds what went between them and this
    /// person alone, a reply to a page to everyone excepted, which stays in Everyone.
    private func belongs(_ message: PagerMessage, to button: PagerButton, everyone: Set<String>) -> Bool {
        let inEveryone = message.reply ? message.about.map(everyone.contains) ?? false : message.to == nil
        if button.pagesEveryone { return inEveryone }
        guard !inEveryone else { return false }
        let them = button.target
        return message.from == them && message.to == me || message.from == me && message.to == them
    }

    /// The chat a Pager alert belongs in, by its Pager button's target: Everyone's for a page to
    /// everyone, else the sender's. A reply, a ✅ Done or a tapback goes where the message it is about
    /// is, when this conversation has it: Everyone's for one to everyone, or a reply to one.
    func chat(for page: PagePayload) -> String {
        if page.all { return PagerButton.everyone }
        if let about = page.about, let message = messages.first(where: { $0.id == about }) {
            let inEveryone = message.reply ? message.about.map(everyonePages.contains) ?? false : message.to == nil
            if inEveryone { return PagerButton.everyone }
        }
        return page.from
    }

    /// Who has read how far in `chat` (oldest first), as Messenger shows it: each other person's face
    /// under the latest message there they have read, by message id, in the order they read them. A
    /// person has read what they sent, and their face does not show under their own message, which
    /// says as much; as they read on, it moves down. This person's own face never shows.
    func seen(in chat: [PagerMessage]) -> [String: [PagerSeenFace]] {
        var latest: [String: (index: Int, face: PagerSeenFace)] = [:]
        for (index, message) in chat.enumerated() {
            if message.from != me {
                latest[message.from] = (index, PagerSeenFace(person: message.from, name: message.fromName, at: message.at))
            }
            for receipt in message.receipts where receipt.person != me {
                guard let readAt = receipt.readAt else { continue }
                latest[receipt.person] = (index, PagerSeenFace(person: receipt.person, name: receipt.name, at: readAt))
            }
        }
        var faces: [String: [PagerSeenFace]] = [:]
        for (person, entry) in latest where chat[entry.index].from != person {
            faces[chat[entry.index].id, default: []].append(entry.face)
        }
        return faces.mapValues { $0.sorted { $0.at == $1.at ? $0.person < $1.person : $0.at < $1.at } }
    }

    /// `button`'s chat, oldest first, as a conversation reads.
    func chat(for button: PagerButton) -> [PagerMessage] {
        let everyone = everyonePages
        return messages.filter { belongs($0, to: button, everyone: everyone) }
    }

    /// `button`'s chat, newest first.
    func thread(for button: PagerButton) -> [PagerMessage] {
        Array(chat(for: button).reversed())
    }

    /// The pages in `button`'s chat to this person that no one has marked done yet, nor their sender
    /// canceled, newest first: theirs to do.
    func open(for button: PagerButton) -> [PagerMessage] {
        thread(for: button).filter { $0.isOpen && $0.from != me && ($0.to == nil || $0.to == me) }
    }

    /// This person's own pages in `button`'s chat that no one has marked done yet, newest first:
    /// theirs to cancel.
    func waiting(for button: PagerButton) -> [PagerMessage] {
        thread(for: button).filter { $0.isOpen && $0.from == me }
    }

    /// Fork: when the next open page's window ends, so a screen showing it redraws then: the page
    /// leaves Now for Today, and the chip under the button lets it go.
    var nextEnd: Date? { messages.filter(\.isOpen).compactMap(\.expiresAt).min() }

    /// This person's tapback `emoji` on message `id`, in place of theirs there, or none with nil, until
    /// LF Hub's list says so too.
    func reacting(_ id: String, emoji: String?) -> PagerConversation {
        guard let me, let index = messages.firstIndex(where: { $0.id == PagerID.normalized(id) }) else { return self }
        var marked = self
        marked.messages[index].reactions.removeAll { $0.person == me }
        if let emoji {
            marked.messages[index].reactions.append(PagerMessage.Reaction(person: me, name: "You", emoji: emoji, at: Date()))
        }
        return marked
    }

    /// The page `id` canceled, until LF Hub's list says so too.
    func markingCanceled(_ id: String) -> PagerConversation {
        var marked = self
        if let index = marked.messages.firstIndex(where: { $0.id == PagerID.normalized(id) }),
           marked.messages[index].isOpen
        {
            marked.messages[index].canceledAt = Date()
        }
        return marked
    }

    /// The page `id` marked done by this person, named `name`, until LF Hub's list says so too.
    func markingDone(_ id: String, name: String) -> PagerConversation {
        var marked = self
        if let index = marked.messages.firstIndex(where: { $0.id == PagerID.normalized(id) }),
           !marked.messages[index].isDone
        {
            marked.messages[index].doneBy = me ?? ""
            marked.messages[index].doneByName = name
            marked.messages[index].doneAt = Date()
        }
        return marked
    }
}

/// Fork: waits until half a second past `end`, the end of a page's window, for a screen to redraw
/// then; false when there is none or the wait was canceled first.
enum PagerClock {
    static func waited(until end: Date?) async -> Bool {
        guard let end else { return false }
        let wait = end.timeIntervalSinceNow + 0.5
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        return !Task.isCancelled
    }
}
