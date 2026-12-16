// LoopFollow
// PagerVoice.swift

import Foundation
import UserNotifications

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
