// LoopFollow
// APNSFreshConnectionRetry.swift

import Foundation

/// Fork: Apple's development push servers have refused a valid Trio token as unregistered while
/// another sender's push to the same token, in the same minute, was delivered. A sender stays with
/// one server through its connection, so after such a refusal the same push is tried again, each
/// time on a connection of its own.
///
/// The one rule that makes this safe: only a push Apple REFUSED for its token is sent again. A
/// refused push was not delivered, so sending it again cannot deliver twice. After an acceptance,
/// a timeout, a lost connection or any other answer, delivery is done or unknown, and nothing more
/// is sent.
enum APNSFreshConnectionRetry {
    static let tries = 3
    static let gap: TimeInterval = 1

    /// Whether Apple refused the push for its token, the only outcome after which it may be sent again.
    static func wasRefused(success: Bool, error: String?) -> Bool {
        !success && APNSDelivery.isStaleToken(error)
    }

    /// Runs `attempt` (numbered from 1) until it succeeds, ends in anything but a refusal, or `tries`
    /// are used, with `wait` between them. `completion` gets the last outcome and the tries used.
    static func run(
        tries: Int = tries,
        gap: TimeInterval = gap,
        wait: @escaping (TimeInterval, @escaping () -> Void) -> Void,
        attempt: @escaping (Int, @escaping (Bool, String?) -> Void) -> Void,
        completion: @escaping (Bool, String?, Int) -> Void
    ) {
        func go(_ number: Int) {
            attempt(number) { success, error in
                guard wasRefused(success: success, error: error), number < tries else {
                    completion(success, error, number)
                    return
                }
                wait(gap) { go(number + 1) }
            }
        }
        go(1)
    }
}
