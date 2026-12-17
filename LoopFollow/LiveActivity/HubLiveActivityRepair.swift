// LoopFollow
// HubLiveActivityRepair.swift

#if !targetEnvironment(macCatalyst)
    @preconcurrency import ActivityKit
#endif
import Foundation
import UIKit

/// Keeps a Live Activity that LF Hub drives in step with the app.
///
/// The hub updates the activity through the push token the app reports. A token
/// held over from the activity before (the app replaces activities on renewal) sends
/// every push to an activity that is gone: Apple accepts them, the activity on screen
/// never changes, and the app leaves an activity the hub drives alone. So:
/// - the token reported is always the bound activity's own, read from the activity;
/// - reports go to the hub one at a time, so an older token cannot land after a newer one;
/// - each refresh reports the token again when the hub may not hold it;
/// - while LoopFollow is open and has a newer reading than the activity shows, it writes
///   that reading to the activity itself, as the hub would.
enum HubLiveActivityRepair {
    private static let lock = NSLock()
    private static var lastReport: Task<Void, Never>?
    private static var reportedToken: String?

    /// Runs `report` once the report before it has finished, so the hub gets them in order.
    static func enqueue(_ report: @escaping () async throws -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let previous = lastReport
        lastReport = Task {
            await previous?.value
            do { try await report() } catch {
                LogManager.shared.log(category: .hub, message: "Hub Live Activity report failed: \(error.localizedDescription)")
            }
        }
    }

    /// The hub took a report: `token` is the activity token it now holds ("" for none);
    /// nil left the one it had.
    static func reported(_ token: String?) {
        guard let token else { return }
        lock.withLock { reportedToken = token }
    }
}

#if !targetEnvironment(macCatalyst)
    extension HubLiveActivityRepair {
        /// The hub's `StaleAfter`: a hub-driven activity goes stale 12 minutes after its reading.
        static let staleAfter: TimeInterval = 12 * 60

        /// Draws the activity the hub drives again with what it shows, so a change to how it
        /// looks (style, card color, graph, slots) appears at once instead of with the hub's
        /// next update. The settings screen is open, so the app is in the foreground.
        static func redraw() {
            Task { @MainActor in
                guard HubClient.shared.drivesLiveActivity,
                      let activity = LiveActivityManager.shared.current,
                      activity.activityState == .active || activity.activityState == .stale
                else { return }
                let shown = activity.content
                let state = GlucoseLiveActivityAttributes.ContentState(
                    snapshot: shown.state.snapshot,
                    seq: Int(Date().timeIntervalSince1970),
                    reason: shown.state.reason,
                    producedAt: Date()
                )
                await activity.update(ActivityContent(
                    state: state,
                    staleDate: shown.staleDate,
                    relevanceScore: shown.relevanceScore
                ))
            }
        }

        /// The activity's own push token, nil until iOS issues one.
        static func token(of activity: Activity<GlucoseLiveActivityAttributes>?) -> String? {
            activity?.pushToken.map { data in data.map { String(format: "%02x", $0) }.joined() }
        }

        /// On each refresh: reports the activity's token if the hub may not hold it, and,
        /// while LoopFollow is open, writes the snapshot when its reading is newer than the one
        /// shown. The write is what the hub sends ("hub", stale 12 minutes after the reading),
        /// so the activity still reads Not updating if the hub stops; the hub's next push replaces it.
        static func keepCurrent(_ snapshot: GlucoseSnapshot, on activity: Activity<GlucoseLiveActivityAttributes>) {
            Task { @MainActor in
                guard activity.activityState == .active || activity.activityState == .stale else { return }
                if let token = token(of: activity) {
                    let held = lock.withLock { reportedToken }
                    if token != held {
                        let heldTail = held.map { String($0.suffix(8)) } ?? "nil"
                        LogManager.shared.log(
                            category: .general,
                            message: "[LA] Hub mode: reporting the activity's token …\(token.suffix(8)) (last reported …\(heldTail))"
                        )
                        HubClient.shared.reportLiveActivitySoon()
                    }
                }
                let shown = activity.content.state.snapshot.updatedAt
                guard UIApplication.shared.applicationState == .active, snapshot.updatedAt > shown else { return }
                let state = GlucoseLiveActivityAttributes.ContentState(
                    snapshot: snapshot,
                    seq: Int(Date().timeIntervalSince1970),
                    reason: "hub",
                    producedAt: Date()
                )
                await activity.update(ActivityContent(
                    state: state,
                    staleDate: snapshot.updatedAt.addingTimeInterval(staleAfter),
                    relevanceScore: 100
                ))
                LogManager.shared.log(
                    category: .general,
                    message: "[LA] Hub mode: the activity showed a reading \(Int(snapshot.updatedAt.timeIntervalSince(shown)))s older than the app's; updated it from the app"
                )
            }
        }
    }
#endif

#if !targetEnvironment(macCatalyst)
    extension HubLiveActivityRepair {
        /// Takes over a Live Activity that started while LoopFollow was not running. LF Hub
        /// renews the activity through push-to-start, and iOS does not always wake the app for
        /// it; when it does, `activityUpdates` reports only activities that start while the app
        /// watches. So an activity the hub started can wait unadopted: it never updates, the old
        /// one runs out, and each start adds another. At launch, a few seconds after, and each
        /// time the app opens, the newest one waiting is adopted (which ends every other) once
        /// the bound activity is past its renewal deadline or gone.
        static func startAdoptingWaitingActivities() {
            StorageReadiness.whenReady {
                Task { @MainActor in
                    adoptWaitingActivity(reason: "launch")
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    adoptWaitingActivity(reason: "launch, 5 s later")
                }
            }
            NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { _ in
                Task { @MainActor in adoptWaitingActivity(reason: "app opened") }
            }
        }

        @MainActor
        private static func adoptWaitingActivity(reason: String) {
            guard Storage.shared.laEnabled.value else { return }
            let manager = LiveActivityManager.shared
            let running = Activity<GlucoseLiveActivityAttributes>.activities.filter {
                $0.activityState == .active || $0.activityState == .stale
            }
            let boundID = manager.current?.id ?? Storage.shared.laBoundActivityId.value
            let waiting = running.filter { $0.id != boundID }
            guard let newest = waiting.max(by: { $0.content.state.producedAt < $1.content.state.producedAt })
            else { return }
            let renewBy = Storage.shared.laRenewBy.value
            let boundRunning = running.contains { $0.id == boundID }
            guard !boundRunning || (renewBy > 0 && Date().timeIntervalSince1970 >= renewBy) else { return }

            LogManager.shared.log(
                category: .general,
                message: "[LA] \(reason): adopting the newest of \(waiting.count) waiting activities id=\(newest.id) (bound \(boundRunning ? "past its deadline" : "gone"))"
            )
            manager.adoptPushToStartActivity(newest)
            // It never updated, so what it shows was produced when it started, from which
            // iOS counts its 8 hours.
            let deadline = newest.content.state.producedAt.timeIntervalSince1970 + LiveActivityManager.renewalThreshold
            if deadline < Storage.shared.laRenewBy.value {
                Storage.shared.laRenewBy.value = deadline
            }
            HubClient.shared.reportLiveActivitySoon()
        }
    }
#endif
