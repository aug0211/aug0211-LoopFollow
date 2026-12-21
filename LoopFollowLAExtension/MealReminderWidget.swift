// LoopFollow
// MealReminderWidget.swift

import SwiftUI
import WidgetKit

#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    import ActivityKit
    import AlarmKit

    /// The meal reminder's countdown on the Lock Screen and in the Dynamic Island, shown by
    /// the system for the AlarmKit timer `MealReminderAlarm` schedules.
    @available(iOS 26.0, *)
    struct MealReminderWidget: Widget {
        var body: some WidgetConfiguration {
            ActivityConfiguration(for: AlarmAttributes<MealReminderMetadata>.self) { context in
                MealReminderLockScreenView(context: context)
                    .padding()
                    .activityBackgroundTint(Color.black.opacity(0.55))
            } dynamicIsland: { context in
                DynamicIsland {
                    DynamicIslandExpandedRegion(.leading) {
                        Image(systemName: "fork.knife")
                            .foregroundStyle(context.attributes.tintColor)
                            .font(.title2)
                    }
                    DynamicIslandExpandedRegion(.trailing) {
                        MealReminderCountdownText(context: context)
                            .font(.title2.monospacedDigit())
                            .foregroundStyle(context.attributes.tintColor)
                    }
                    DynamicIslandExpandedRegion(.bottom) {
                        Text(context.mealSummary.isEmpty ? "Meal reminder" : context.mealSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } compactLeading: {
                    Image(systemName: "fork.knife")
                        .foregroundStyle(context.attributes.tintColor)
                } compactTrailing: {
                    MealReminderCountdownText(context: context)
                        .monospacedDigit()
                        .foregroundStyle(context.attributes.tintColor)
                } minimal: {
                    Image(systemName: "fork.knife")
                        .foregroundStyle(context.attributes.tintColor)
                }
                .keylineTint(context.attributes.tintColor)
            }
        }
    }

    @available(iOS 26.0, *)
    private struct MealReminderLockScreenView: View {
        let context: ActivityViewContext<AlarmAttributes<MealReminderMetadata>>

        var body: some View {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "fork.knife")
                    .font(.title)
                    .foregroundStyle(context.attributes.tintColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.isAlerting ? "Time to eat" : "Meal Reminder")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if !context.mealSummary.isEmpty {
                        Text(context.mealSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                MealReminderCountdownText(context: context)
                    .font(.title.monospacedDigit())
                    .foregroundStyle(context.attributes.tintColor)
            }
        }
    }

    @available(iOS 26.0, *)
    private struct MealReminderCountdownText: View {
        let context: ActivityViewContext<AlarmAttributes<MealReminderMetadata>>

        var body: some View {
            switch context.state.mode {
            case let .countdown(countdown):
                // A late render can come after the fire date; `max` keeps the range valid.
                Text(timerInterval: Date.now ... max(Date.now, countdown.fireDate), countsDown: true)
                    .multilineTextAlignment(.trailing)
            case .paused:
                Text("Paused")
            case .alert:
                Text("Now")
            }
        }
    }

    @available(iOS 26.0, *)
    private extension ActivityViewContext<AlarmAttributes<MealReminderMetadata>> {
        var isAlerting: Bool {
            if case .alert = state.mode { return true }
            return false
        }

        var mealSummary: String {
            guard let metadata = attributes.metadata else { return "" }
            return MealReminder.summary(carbs: metadata.carbs, bolus: metadata.bolus)
        }
    }
#endif
