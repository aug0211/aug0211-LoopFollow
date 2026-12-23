// LoopFollow
// AppDelegate.swift

import AVFoundation
import UIKit
import UserNotifications

class AppDelegate: UIResponder, UIApplicationDelegate {
    let notificationCenter = UNUserNotificationCenter.current()

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        LogManager.shared.log(category: .general, message: "App started")
        ExitDiagnostics.shared.start()
        HubClient.shared.observeChanges()
        HubAlarmSnoozeBridge.shared.setHandler { @MainActor alarmID in
            let known = Storage.shared.alarms.value.contains(where: { $0.id == alarmID })
            LogManager.shared.log(category: .alarm, message: "System alarm snooze tapped for \(alarmID) (known=\(known), current=\(Observable.shared.currentAlarm.value?.uuidString ?? "nil"))")
            guard known else { return }
            Observable.shared.currentAlarm.value = alarmID
            AlarmManager.shared.performSnooze()
        }

        // Notification and calendar permissions are no longer requested here.
        // They're deferred to the moment the user opts into the feature that
        // needs them (alarms request notifications via NotificationAuthorization;
        // the Calendar settings screen requests calendar access), so a fresh
        // install isn't fronted with permission prompts before onboarding.

        // Before-First-Unlock detection. isProtectedDataAvailable is false on ANY
        // locked launch, so it alone isn't a BFU signal — post-first-unlock
        // UserDefaults (class C) reads fine while locked. Only true BFU makes a key
        // that should exist read as absent. Suspect only when ALL presence probes
        // are absent, so an existing user who updated but hasn't foregrounded this
        // build isn't misread on an ordinary locked launch. Probes cover every user
        // shape (marker / migrated / consented / NS-configured); presence, not value.
        _ = Storage.shared // ensure every StorageValue is registered before recovery
        let storageConfirmedReadable = StorageReadiness.markerExists
            || Storage.shared.migrationStep.exists
            || Storage.shared.telemetryConsentDecisionMade.exists
            || Storage.shared.url.exists
        let suspectBFU = !UIApplication.shared.isProtectedDataAvailable && !storageConfirmedReadable
        StorageReadiness.configure(suspectBFU: suspectBFU)
        LogManager.shared.log(category: .general, message: "BFU check: isProtectedDataAvailable=\(UIApplication.shared.isProtectedDataAvailable), storageConfirmedReadable=\(storageConfirmedReadable), suspectBFU=\(suspectBFU)")

        if suspectBFU {
            // Driven here, not MainViewController: on a BG-only launch (BGAppRefreshTask,
            // BLE wake) the home VC may not exist yet. protectedDataDidBecomeAvailable is
            // authoritative; willEnterForeground is a fallback.
            let nc = NotificationCenter.default
            nc.addObserver(self, selector: #selector(protectedDataDidBecomeAvailable), name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            nc.addObserver(self, selector: #selector(handleWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)

            // Race guard: protected data may have become available between the check
            // above and the observer registration just now.
            if UIApplication.shared.isProtectedDataAvailable {
                completeStorageRecovery()
            }
        }

        AlarmManager.registerNotificationCategories()
        AlarmQuickSnooze.observe() // Fork: each alarm's alert offers its own two snoozes
        UrgentLowRule.observeDefaults() // Fork: "Use Raw BG Too" starts on for the lowest Low alarm
        MacBGWidget.reloadAfterUpdate() // Fork: a Mac's BG widget runs this build's code

        UNUserNotificationCenter.current().delegate = self

        PhoneSessionManager.shared.startSession()
        // Reads Trio replies that came while LoopFollow was not running, and follows app activations.
        Task { @MainActor in MealReminderCenter.shared.readDeliveredReplies() }
        Task { @MainActor in CGMCalibrationCenter.shared.readDeliveredReplies() } // Fork: remote CGM calibration replies

        // Only spin up Bluetooth if the user has chosen a BLE-based background
        // refresh. Initializing BLEManager creates a CBCentralManager, which
        // triggers the Bluetooth permission prompt — deferring it keeps that
        // prompt off fresh installs until the feature is actually enabled.
        if Storage.shared.backgroundRefreshType.value.isBluetooth {
            _ = BLEManager.shared
        }
        // Ensure VolumeButtonHandler is initialized so it can receive alarm notifications
        _ = VolumeButtonHandler.shared

        // Register for remote notifications
        DispatchQueue.main.async {
            UIApplication.shared.registerForRemoteNotifications()
        }

        BackgroundRefreshManager.shared.register()

        // Telemetry mutates rolling history (coldLaunches7d), so defer past a BFU
        // window — poisoned defaults would discard real history. Runs synchronously
        // on a normal launch.
        StorageReadiness.whenReady {
            TelemetryClient.shared.start()
        }

        return true
    }

    // MARK: - BFU recovery

    @objc private func protectedDataDidBecomeAvailable() {
        completeStorageRecovery()
    }

    @objc private func handleWillEnterForeground() {
        completeStorageRecovery()
    }

    private func completeStorageRecovery() {
        // recover() hydrates every value and opens the gate; true only on the one
        // transition that did the work, so the notification fires exactly once.
        guard StorageReadiness.recover() else { return }
        LogManager.shared.log(category: .general, message: "BFU recovery complete: url='\(Storage.shared.url.value)'")
        NotificationCenter.default.post(name: .bfuReloadCompleted, object: nil)
    }

    func applicationWillTerminate(_: UIApplication) {
        LogManager.shared.log(category: .general, message: "App will terminate (\(ExitDiagnostics.memoryDescription()))")
        #if !targetEnvironment(macCatalyst)
            LiveActivityManager.shared.endOnTerminate()
        #endif
    }

    // MARK: - Remote Notifications

    /// Called when successfully registered for remote notifications
    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let tokenString = deviceToken.map { String(format: "%02.2hhx", $0) }.joined()

        Observable.shared.loopFollowDeviceToken.value = tokenString
        Task { await HubClient.shared.sync() }

        LogManager.shared.log(category: .apns, message: "Successfully registered for remote notifications with token: \(LogRedactor.tail(tokenString))")
    }

    /// Called when failed to register for remote notifications
    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        LogManager.shared.log(category: .apns, message: "Failed to register for remote notifications: \(error.localizedDescription)")
    }

    /// Called when a remote notification is received
    func application(_: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        let userInfoKeys = userInfo.keys.compactMap { $0 as? String }.sorted()
        LogManager.shared.log(category: .apns, message: "Received remote notification: keys=\(userInfoKeys)")
        RemoteCommandTracker.shared.handleNotification(userInfo: userInfo)
        Task { @MainActor in _ = MealReminderCenter.shared.handleHubPush(userInfo) } // Fork: LF Hub withdrew a meal reminder; a Mac has no notification service extension for it

        // Check if this is a response notification from Loop or Trio
        if let aps = userInfo["aps"] as? [String: Any] {
            // Handle visible notification (alert, sound, badge)
            if let alert = aps["alert"] as? [String: Any] {
                let title = alert["title"] as? String ?? ""
                let body = alert["body"] as? String ?? ""
                LogManager.shared.log(category: .apns, message: "Notification - Title: \(title), Body: \(body)")
            }

            // Handle silent notification (content-available)
            if let contentAvailable = aps["content-available"] as? Int, contentAvailable == 1 {
                // This is a silent push, nothing implemented but logging for now

                if let commandStatus = userInfo["command_status"] as? String {
                    LogManager.shared.log(category: .apns, message: "Command status: \(commandStatus)")
                }

                if let commandType = userInfo["command_type"] as? String {
                    LogManager.shared.log(category: .apns, message: "Command type: \(commandType)")
                }
            }
        }

        // Call completion handler
        completionHandler(.newData)
    }

    func application(_: UIApplication, willFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UIApplication.shared.isIdleTimerDisabled = Storage.shared.screenlockSwitchState.value
        return true
    }

    // MARK: - Scene configuration

    // Under the scene-based lifecycle (which the SwiftUI App lifecycle uses),
    // UIKit delivers Home Screen quick actions and opened URLs to the window
    // scene delegate — application(_:performActionFor:) is never called.
    // Injecting a delegate class here is the supported way to receive those
    // events; SwiftUI still creates and manages the window itself.
    func application(_: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options _: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowApplication {
            configuration.delegateClass = AppSceneDelegate.self
        }
        return configuration
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        RemoteCommandTracker.shared.handleNotification(userInfo: response.notification.request.content.userInfo)
        let replyInfo = response.notification.request.content.userInfo
        let replyDate = response.notification.date
        Task { @MainActor in MealReminderCenter.shared.handleReply(replyInfo, receivedAt: replyDate) }
        Task { @MainActor in CGMCalibrationCenter.shared.handle(replyInfo, receivedAt: replyDate) } // Fork
        CGMCalibrationOpportunity.opened(response) // Fork: a calibration opportunity opens the finger-stick sheet

        if response.actionIdentifier == "OPEN_APP_ACTION" {
            // Dismiss any presented modal/sheet so the user actually sees Home
            UIApplication.shared.topMost?.dismiss(animated: true)
            Observable.shared.selectedTabIndex.value = 0
        }

        if HubClient.shared.drivesAlarms || response.actionIdentifier == "snooze" || response.actionIdentifier == "acknowledge",
           let hubAlarm = response.notification.request.content.userInfo["lfhubAlarmId"] as? String,
           let alarmID = UUID(uuidString: hubAlarm)
        {
            HubClient.shared.adoptHubAlarm(alarmID)
        }

        if response.actionIdentifier == "snooze" {
            AlarmManager.shared.performSnooze()
        }
        // Fork: Acknowledge stops the alarm; a later reading that still meets it alerts again.
        if response.actionIdentifier == "acknowledge" {
            AlarmManager.shared.performSnooze(0)
        }
        AlarmQuickSnooze.snooze(response) // Fork: Snooze (15 min) or Snooze (30 min), the alarm's own snoozes

        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, // Fork: an opened page plays its voice message
           let page = PagePayload(userInfo: response.notification.request.content.userInfo)
        {
            Task { @MainActor in await PhonePager.shared.opened(page) }
        }

        // Fork: a page's alert cleared unopened: not read, but its update or cancel adds no alert here.
        if response.actionIdentifier == UNNotificationDismissActionIdentifier,
           let page = PagePayload(userInfo: response.notification.request.content.userInfo), page.isPage
        {
            Task {
                try? await HubClient.shared.pagerCleared([page.id])
                completionHandler()
            }
            return
        }

        if PagerReplies.clears(response) { // Fork: Clear, or Clear All Finished, on a Pager alert
            Task { @MainActor in
                await PagerReplies.clear(response)
                completionHandler()
            }
            return
        }

        if let answer = PagerReplies.answer(response) { // Fork: 👍 Yes or 👎 No answers a question, the app unopened
            Task { @MainActor in
                await PhonePager.shared.answer(answer.page, emoji: answer.emoji)
                completionHandler()
            }
            return
        }

        if let page = PagerReplies.done(response) { // Fork: ✅ Done marks the page done and tells its sender
            Task { @MainActor in
                await PhonePager.shared.done(page)
                completionHandler()
            }
            return
        }

        if let reply = PagerReplies.reply(response) { // Fork: a Quick Reply pages the sender back, the app unopened
            Task { @MainActor in
                await PhonePager.shared.reply(to: reply.page, text: reply.text)
                completionHandler()
            }
            return
        }

        completionHandler()
    }

    func application(_: UIApplication, supportedInterfaceOrientationsFor _: UIWindow?) -> UIInterfaceOrientationMask {
        let forcePortrait = Storage.shared.forcePortraitMode.value

        if forcePortrait {
            return .portrait
        } else {
            return .all
        }
    }
}

extension Notification.Name {
    /// Posted by AppDelegate after a Before-First-Unlock recovery completes
    /// (StorageReadiness.recover has hydrated every value from the now-decrypted
    /// UserDefaults).
    static let bfuReloadCompleted = Notification.Name("LoopFollow.bfuReloadCompleted")
}

/// Window scene delegate installed via configurationForConnecting. SwiftUI owns
/// the window; this class only handles the events UIKit routes to the scene
/// delegate instead of the application delegate.
final class AppSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// A quick action used to cold-launch the app arrives in the connection
    /// options; windowScene(_:performActionFor:) is not called for that launch.
    func scene(_: UIScene, willConnectTo _: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let shortcutItem = connectionOptions.shortcutItem {
            handleShortcutItem(shortcutItem)
        }
    }

    /// Called when the user taps the "Speak BG" Home Screen quick action while
    /// the app is already running.
    func windowScene(_: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(handleShortcutItem(shortcutItem))
    }

    @discardableResult
    private func handleShortcutItem(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier,
              shortcutItem.type == bundleIdentifier + ".toggleSpeakBG"
        else {
            return false
        }
        Storage.shared.speakBG.value.toggle()
        let message = Storage.shared.speakBG.value ? "BG Speak is now on" : "BG Speak is now off"
        if SpeechOutput.shared.activateAudioSession() {
            SpeechOutput.shared.speak(AVSpeechUtterance(string: message))
        }
        return true
    }

    /// With a custom scene delegate installed, UIKit delivers opened URLs here
    /// rather than through SwiftUI's onOpenURL, so the Live Activity tap
    /// handling from LoopFollowApp is mirrored. Posting twice is harmless —
    /// the navigation it triggers is idempotent.
    func scene(_: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard URLContexts.contains(where: { $0.url.scheme == AppGroupID.urlScheme && $0.url.host == "la-tap" }) else { return }
        #if !targetEnvironment(macCatalyst)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .liveActivityDidForeground, object: nil)
            }
        #endif
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void)
    {
        let content = notification.request.content
        RemoteCommandTracker.shared.handleNotification(userInfo: content.userInfo)
        let replyInfo = content.userInfo
        let replyDate = notification.date
        Task { @MainActor in MealReminderCenter.shared.handleReply(replyInfo, receivedAt: replyDate) }
        Task { @MainActor in CGMCalibrationCenter.shared.handle(replyInfo, receivedAt: replyDate) } // Fork
        let userInfoKeys = content.userInfo.keys.compactMap { $0 as? String }.sorted()
        LogManager.shared.log(
            category: .general,
            message: "Will present notification: keys=\(userInfoKeys), interruption=\(content.interruptionLevel.rawValue), title=\(content.title.isEmpty ? "empty" : "set"), body=\(content.body.isEmpty ? "empty" : "set")"
        )

        // Fork: a calibration's status as the extension shaped it: accepted only into Notification
        // Center, anything else as an alert.
        if CGMCalibrationCenter.isCalibration(content.userInfo) {
            completionHandler(content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound])
            return
        }

        // Fork: Pager, whose conversation LF Hub's bundle has the open app read again. Into the chat on
        // screen, it shows there: a light tap and no alert, as a message into the conversation open in
        // Messages. A page's update, once it is done or canceled, goes quietly into Notification Center
        // in place of the page; a ✅ Done shows without its sound, with a tap.
        if let page = PagePayload(userInfo: content.userInfo) {
            if PagerOpenChat.shows(page) {
                // Fork: on a Mac, which may be on with no one at it, it waits in Notification Center
                // too, until its person acts there and reads it.
                if HubClient.isMac {
                    completionHandler([.list])
                    return
                }
                DispatchQueue.main.async { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                completionHandler([])
                return
            }
            if page.kind == .update || page.kind == .cancel {
                completionHandler([.list])
                return
            }
            if page.kind == .done {
                DispatchQueue.main.async { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                completionHandler([.banner, .list])
                return
            }
            // Fork: a page, reply or tapback stays in Notification Center, as with the app closed, so
            // its update or cancel takes its place there rather than coming as an alert of its own.
            completionHandler([.banner, .list, .sound, .badge])
            return
        }

        // The hub stopped an alarm: whether it still counts as sounding is the hub's to say.
        if content.userInfo["lfhubStopAlarmId"] != nil {
            Task { await HubClient.shared.refreshStatus() }
        }

        // A hub alarm ringing as a system alarm arrives passive; it still becomes the
        // current alarm while the hub drives the alarms, so the in-app snooze acts on it.
        if HubClient.shared.drivesAlarms,
           let hubAlarm = content.userInfo["lfhubAlarmId"] as? String, let alarmID = UUID(uuidString: hubAlarm)
        {
            HubClient.shared.adoptHubAlarm(alarmID)
        }

        // Suppress notifications iOS routes here that we never intended to surface:
        // the Live Activity push-to-start uses interruption-level: passive with empty
        // title/body and must not produce a banner or sound when LF is foregrounded.
        // The hub's badge push is also silent, so only its badge is applied.
        if content.interruptionLevel == .passive || (content.title.isEmpty && content.body.isEmpty) {
            completionHandler(content.badge != nil ? [.badge] : [])
            return
        }

        // The hub's Speak BG: the app on screen shows the reading, so only the speech plays.
        if content.userInfo["lfhubSpeak"] != nil {
            completionHandler([.sound, .list])
            return
        }

        // Loop's and Trio's replies to remote commands stay in Notification Center to be read later.
        // Alarms are handled on screen, and a listed alarm's snooze action would act on the current alarm.
        if content.userInfo["command_status"] != nil {
            completionHandler([.banner, .list, .sound, .badge])
            return
        }

        completionHandler([.banner, .sound, .badge])
    }
}
