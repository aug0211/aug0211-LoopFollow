// LoopFollow
// WatchSharedMeals.swift

import Combine
import SwiftUI

/// The meal reminder the watch's graph shows counting down, whichever of the patient's devices
/// set it: the reminders this watch rings itself, and those LF Hub shares, which the watch
/// reads as its own hub device while its app is open. Only shown here: the watch rings for
/// the reminders it sent, as before.
@MainActor
final class WatchSharedMeals: ObservableObject {
    static let shared = WatchSharedMeals()

    /// The reminder to show: the soonest counting down, else the newest that rang.
    @Published private(set) var countdown: MealCountdown?
    /// Whether `countdown` has rung.
    @Published private(set) var due = false

    /// How often the open app reads the hub's list.
    private static let readEvery: UInt64 = 30

    /// The hub's list as last read; kept when the hub can't be read, since each ends on its own.
    private var hubMeals: [SharedMeal] = []
    private var changeTimer: Timer?
    private var ownReminders: AnyCancellable?

    private init() {
        // A reminder this watch rings started, was cancelled or ended.
        ownReminders = WatchMealReminders.shared.objectWillChange
            .sink { _ in Task { @MainActor in WatchSharedMeals.shared.publish() } }
        publish()
    }

    /// Reads the hub's list now and every half minute, for as long as the graph is on screen with
    /// the wrist raised. What time alone changed since the watch last looked shows before the read.
    func follow() async {
        while !Task.isCancelled {
            publish()
            if let meals = await WatchHub.shared.meals() { hubMeals = meals }
            publish()
            try? await Task.sleep(nanoseconds: Self.readEvery * 1_000_000_000)
        }
    }

    /// Publishes the reminder to show, and again when it rings and when Time to eat ends.
    private func publish() {
        let now = Date()
        let records = MealReminderStore.load(now: now)
        let shown = MealCountdown.current(records: records, hubMeals: hubMeals, now: now)
        let shownDue = shown?.phase(at: now) == .due
        if countdown != shown { countdown = shown }
        if due != shownDue { due = shownDue }

        changeTimer?.invalidate()
        changeTimer = nil
        if let next = shown?.nextChange(after: now) {
            changeTimer = Timer.scheduledTimer(withTimeInterval: max(next.timeIntervalSinceNow, 0) + 1, repeats: false) { _ in
                Task { @MainActor in WatchSharedMeals.shared.publish() }
            }
        }
    }
}

/// The tag on the meal reminder's line: the fork and knife with the countdown, or Eat once it rings.
struct WatchMealTag: View {
    let meal: MealCountdown
    let due: Bool

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "fork.knife")
            if due {
                Text("Eat")
            } else {
                Text(timerInterval: Date() ... max(Date(), meal.dueAt), countsDown: true)
                    .monospacedDigit()
            }
        }
        .font(.system(size: 8, weight: .bold))
        .foregroundStyle(.black)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 2).fill(Color.orange))
    }
}
