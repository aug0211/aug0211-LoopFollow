// LoopFollow
// MealReminderBanner.swift

import SwiftUI

/// The meal reminder on the Remote screen: its countdown once Trio confirmed the command,
/// or that it waits for Trio, each with a Cancel button. One the watch sent rings there.
struct MealReminderBanner: View {
    @ObservedObject private var center = MealReminderCenter.shared

    var body: some View {
        if let active = center.active, let fireDate = active.fireDate {
            banner(icon: "fork.knife", tint: .orange, cancel: { center.cancel(active) }) {
                HStack(spacing: 4) {
                    Text("Time to eat in")
                    Text(timerInterval: Date() ... max(Date(), fireDate), countsDown: true)
                        .monospacedDigit()
                }
                .font(.headline)
                if !active.summary.isEmpty {
                    Text(active.summary)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                if active.ringsOnWatch {
                    Text("Rings on the watch.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        } else if let waiting = center.waiting {
            banner(icon: "hourglass", tint: .secondary, cancel: { center.cancel(waiting) }) {
                Text("Meal reminder: \(waiting.minutes) min")
                    .font(.headline)
                Text("Starts when Trio confirms the \(waiting.commandType).")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if waiting.ringsOnWatch {
                    Text("Rings on the watch.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func banner<Content: View>(
        icon: String,
        tint: Color,
        cancel: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(tint)
            VStack(alignment: .leading, spacing: 2) {
                content()
            }
            Spacer(minLength: 8)
            Button("Cancel", role: .destructive, action: cancel)
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }
}
