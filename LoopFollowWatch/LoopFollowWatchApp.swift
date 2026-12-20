// LoopFollow
// LoopFollowWatchApp.swift

import SwiftUI
import UserNotifications
import WatchKit
import WidgetKit

class ExtensionDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        WatchSessionManager.shared.startSession()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Set([WatchMealReminderAlerts.category] + WatchPagerAlerts.categories // Fork: Pager
            + WatchHubAlarms.categories))
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }

        // Trio replies to the commands this watch sends at its own push address too, so the
        // replies, and the meal reminders they start, reach the watch without the iPhone.
        WKApplication.shared().registerForRemoteNotifications()

        // Kick off the first background refresh request immediately.
        Self.scheduleBackgroundRefresh()
    }

    func applicationDidBecomeActive() {
        // Opening the app answers a meal reminder's alarm, and lets it withdraw stale ones.
        WatchMealReminderAlarm.shared.appBecameActive()
        WatchSessionManager.shared.sendWidgetPushIfNeeded()
        Task { @MainActor in WatchHub.shared.sync() }
        Task { @MainActor in WatchPager.shared.refresh() } // Fork: Pager, for pages that came in while closed
    }

    /// watchOS relaunched the app to run a meal reminder's alarm set before the app closed.
    func handle(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        WatchMealReminderAlarm.shared.resume(extendedRuntimeSession)
    }

    func didRegisterForRemoteNotifications(withDeviceToken deviceToken: Data) {
        WatchPushToken.save(deviceToken)
        // LF Hub sends the watch's own device its alarms at this address.
        Task { @MainActor in WatchHub.shared.sync() }
    }

    func didFailToRegisterForRemoteNotificationsWithError(_ error: Error) {
        print("[Push] Registration failed: \(error.localizedDescription)")
    }

    // MARK: - Background Task Handling

    /// Called by the system when a scheduled background task fires.
    /// This is the key mechanism for keeping the complication up-to-date every ~15 min
    /// even when the app isn't in the foreground.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let refreshTask as WKApplicationRefreshBackgroundTask:
                // Fetch fresh BG data in the background. BGFetcher.shared is
                // a process-wide singleton, so it's guaranteed to exist here
                // regardless of whether the app was cold-launched by the
                // system or brought to the foreground by the user.
                WatchSessionManager.shared.sendWidgetPushIfNeeded()
                Task { @MainActor in WatchHub.shared.sync() }
                if let config = WatchSessionManager.shared.config,
                   config.hasAnySource
                {
                    BGFetcher.shared.fetch(config: config)
                    // Give the network requests a few seconds to land, then complete. A reload from
                    // the background spends the complication's budget: only for a reading it lacks.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                        if ComplicationRefresh.isNew(WidgetData.load()?.bgTimestamp) {
                            WidgetCenter.shared.reloadTimelines(ofKind: "BGComplication")
                        }
                        refreshTask.setTaskCompletedWithSnapshot(false)
                    }
                } else {
                    refreshTask.setTaskCompletedWithSnapshot(false)
                }
                // Always schedule the next one
                Self.scheduleBackgroundRefresh()

            case let snapshotTask as WKSnapshotRefreshBackgroundTask:
                snapshotTask.setTaskCompleted(
                    restoredDefaultState: true,
                    estimatedSnapshotExpiration: Date.distantFuture,
                    userInfo: nil
                )

            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    /// Schedule the next background app refresh. The preferred date is
    /// computed from the last known BG reading's timestamp so the wake-up
    /// lands right after the next reading is expected on Nightscout, rather
    /// than on a fixed 5-minute cadence that can perpetually fire just before
    /// each new reading arrives. Uses the same adaptive logic as the
    /// foreground timer in `BGFetcher`.
    static func scheduleBackgroundRefresh() {
        let lastBGTimestamp = WidgetData.load()?.bgTimestamp
        let delay = BGFetcher.nextFetchDelay(afterReadingAt: lastBGTimestamp)
        let preferredDate = Date().addingTimeInterval(delay)
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: preferredDate,
            userInfo: nil
        ) { error in
            if let error = error {
                print("[BGRefresh] Failed to schedule: \(error.localizedDescription)")
            }
        }
    }

    // Show notifications even when the app is in the foreground
    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // A reply from Trio: the extension started or cancelled its meal reminder already,
        // and applying it again here changes nothing then.
        let userInfo = notification.request.content.userInfo
        WatchProfileCommandSender.shared.receiveTrioReply(userInfo)
        if MealReminderReplyInfo(userInfo: userInfo) != nil {
            let receivedAt = notification.date
            Task { @MainActor in WatchMealReminders.shared.handleReply(userInfo, receivedAt: receivedAt) }
        }
        if let page = PagePayload(userInfo: userInfo) { // Fork: Pager, with its rhythm while the app is open
            let active = WKApplication.shared().applicationState == .active
            // Into the chat on screen, it shows there: one light tap and no alert, as a message into the
            // conversation open in Messages.
            let inChat = active && PagerOpenChat.shows(page)
            Task { @MainActor in WatchPager.shared.arrived(page, quietly: inChat) }
            // Fork: the app is in front, on a raised wrist: the page is seen, so no alerts follow it.
            if active { PagerFollowUps.stop(pageID: page.id) }
            if inChat {
                completionHandler([])
                return
            }
            // A page's update, once it is done or canceled, goes quietly into Notification Center; so
            // does a ✅ Done while the app is open, which taps once and shows in Pager, never with the
            // page's sound.
            if page.kind == .update || page.kind == .cancel || (page.kind == .done && active) {
                completionHandler([.list])
                return
            }
        }
        completionHandler([.banner, .sound])
    }

    // Any answer to a meal reminder alert, Dismiss included, stops the alerts still to come.
    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        WatchProfileCommandSender.shared.receiveTrioReply(response.notification.request.content.userInfo)
        if let commandID = response.notification.request.content.userInfo[WatchMealReminderAlerts.commandIDKey] as? String {
            WatchMealReminderAlerts.removeAlerts(forCommandID: commandID)
        }
        // Fork: Pager. Any answer to a page stops the alerts that follow it; opening it shows
        // Pager, on the button that pages the sender back.
        if let page = PagePayload(userInfo: response.notification.request.content.userInfo) {
            PagerFollowUps.stop(pageID: page.id)
            // Fork: a page's alert dismissed unopened: not read, but its update or cancel adds no alert here.
            if response.actionIdentifier == UNNotificationDismissActionIdentifier, page.isPage {
                Task { @MainActor in
                    _ = await WatchHub.shared.cleared(ids: [page.id])
                    completionHandler()
                }
                return
            }
        }
        if let answer = PagerReplies.answer(response) { // Fork: 👍 Yes or 👎 No answers a question, the app unopened
            Task { @MainActor in
                await WatchPager.shared.answer(answer.page, emoji: answer.emoji)
                completionHandler()
            }
            return
        }
        if let page = PagerReplies.done(response) { // Fork: ✅ Done marks the page done and tells its sender
            Task { @MainActor in
                await WatchPager.shared.done(page)
                completionHandler()
            }
            return
        }
        if let reply = PagerReplies.reply(response) { // Fork: a Quick Reply pages the sender back, the app unopened
            Task { @MainActor in
                await WatchPager.shared.reply(to: reply.page, text: reply.text)
                completionHandler()
            }
            return
        }
        if let page = WatchPagerAlerts.opened(response) {
            Task { @MainActor in WatchPager.shared.opened(page) }
        }
        // Snooze or Acknowledge on an LF Hub alarm: the hub and the iPhone are told before the app is suspended.
        if let answer = WatchHubAlarms.answer(response) {
            Task { @MainActor in
                await WatchHub.shared.handled(alarmID: answer.alarmID, snooze: answer.snooze, units: answer.units)
                completionHandler()
            }
            return
        }
        completionHandler()
    }
}

@main
struct LoopFollowWatchApp: App {
    @WKApplicationDelegateAdaptor(ExtensionDelegate.self) var delegate

    @StateObject private var sessionManager = WatchSessionManager.shared
    @StateObject private var bgFetcher = BGFetcher.shared
    @StateObject private var router = NavigationRouter()
    @StateObject private var pager = WatchPager.shared // Fork: Pager
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $router.activeTab) {
                // Fork: Pager, left of the main graph, while the iPhone uses LF Hub.
                if sessionManager.config?.hubURL?.isEmpty == false {
                    PagerView().tag(WatchPager.tab)
                }

                ContentView(sessionManager: sessionManager, bgFetcher: bgFetcher)
                    .edgesIgnoringSafeArea(.vertical)
                    .tag(0)

                if let config = sessionManager.config, config.remoteEnabled {
                    RemoteControlView(config: config, bgFetcher: bgFetcher, router: router)
                        .tag(1)
                }

                if let config = sessionManager.config {
                    StatsView(bgFetcher: bgFetcher, config: config)
                        .edgesIgnoringSafeArea(.vertical)
                        .tag(2)
                }
            }
            .tabViewStyle(.page)
            .onOpenURL { url in
                router.handle(url)
            }
            .onReceive(pager.$openPending) { pending in // Fork: Pager, from a page's alert
                guard pending else { return }
                pager.openPending = false
                router.activeTab = WatchPager.tab
            }
            .onChange(of: sessionManager.config) { newConfig in
                if let config = newConfig, config.hasAnySource {
                    bgFetcher.start(config: config)
                } else {
                    bgFetcher.stop()
                }
            }
            .onChange(of: scenePhase) { phase in
                // Picks up meal reminders started or cancelled while the app was closed.
                if phase == .active {
                    PagerFollowUps.stopAll() // Fork: Pager's pages show here; no more alerts follow them.
                    WatchMealReminders.shared.readDeliveredReplies()
                    WatchProfileCommandSender.shared.checkDeliveredReplies()
                    WatchProfileSource.refreshIfDirect()
                }
            }
            .onAppear {
                // Free foreground reload — doesn't count toward daily budget
                WidgetCenter.shared.reloadTimelines(ofKind: "BGComplication")

                // A cold launch has no phase change to pick up meal reminders with.
                WatchMealReminders.shared.readDeliveredReplies()
                WatchProfileCommandSender.shared.checkDeliveredReplies()
                WatchProfileSource.refreshIfDirect()

                if let config = sessionManager.config, config.hasAnySource {
                    bgFetcher.start(config: config)
                } else {
                    // No config yet — ask iPhone to send it
                    sessionManager.requestConfigFromPhone()
                }
            }
        }
        // Fork: Pager's alerts in their long look: looking at one drops the alerts that follow it.
        WKNotificationScene(controller: PagerNotificationController.self, category: PagePayload.category)
        WKNotificationScene(controller: PagerNotificationController.self, category: PagerReplies.replyCategory)
        WKNotificationScene(controller: PagerNotificationController.self, category: PagePayload.askCategory) // Fork
        WKNotificationScene(controller: PagerNotificationController.self, category: PagerReplies.answerCategory) // Fork
        WKNotificationScene(controller: PagerNotificationController.self, category: PagerReplies.questionCategory) // Fork
    }
}
