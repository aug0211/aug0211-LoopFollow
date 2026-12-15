// LoopFollow
// MinAgoCadence.swift

import UIKit

extension MainViewController {
    /// When the time since the reading is next updated: every second while the app can be
    /// seen. In the background nobody sees it, so it updates at each whole minute of the
    /// reading's age instead. That still marks the reading stale and clears the badge right
    /// at 12 minutes, and keeps the scheduler ticking at least once a minute, which its
    /// runtime gap check and the background alerts rely on.
    func minAgoInterval(secondsAgo: TimeInterval) -> TimeInterval {
        guard UIApplication.shared.applicationState == .background else { return 1 }
        let toNextMinute = 60 - secondsAgo.truncatingRemainder(dividingBy: 60)
        return min(max(toNextMinute, 1), 60)
    }
}
