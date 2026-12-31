// LoopFollow
// APNSDeliveryLog.swift

import Foundation

/// Fork: what the log says about each push, so that a refusal can be traced to a token, a server
/// and a connection.
enum APNSDeliveryLog {
    /// The end of the token and the host: enough to tell tokens apart without logging one whole.
    static func sentTo(deviceToken: String, host: String?) -> String {
        "token …\(deviceToken.suffix(8)), host \(host ?? "unknown")"
    }

    /// When Apple says the token stopped being registered: the `timestamp` of a 410 answer, in
    /// milliseconds since 1970.
    static func unregisteredSince(_ answer: [String: Any]) -> Date? {
        guard let milliseconds = (answer["timestamp"] as? NSNumber)?.doubleValue, milliseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    static func localTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }

    /// Logs the server address a push went to, and whether its connection was a new one.
    final class Connection: NSObject, URLSessionTaskDelegate {
        private let sentTo: String

        init(sentTo: String) {
            self.sentTo = sentTo
        }

        func urlSession(_: URLSession, task _: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let last = metrics.transactionMetrics.last else { return }
            LogManager.shared.log(
                category: .apns,
                message: "APNS connection: \(sentTo), server \(last.remoteAddress ?? "unknown"), \(last.isReusedConnection ? "reused" : "new") connection"
            )
        }
    }
}
