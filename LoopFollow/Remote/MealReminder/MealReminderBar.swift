// LoopFollow
// MealReminderBar.swift

// Fork-only: the meal reminder counting down above the tabs, on every tab, and on Home's
// graph. MainTabView.swift and BGChartView.swift only call in here.

import Charts
import SwiftUI

extension View {
    /// Puts the meal reminder's bar under this tab's content, just above the tab bar. A VStack,
    /// not a safe area inset, so UIKit-hosted content is pushed up too.
    func mealReminderBar() -> some View {
        VStack(spacing: 0) {
            self
            MealReminderBar()
        }
    }
}

/// The bar above the tabs while a meal reminder counts down, whichever of the patient's devices
/// set it: the fork and knife, the amounts, who set it when another device did, and the
/// countdown. Tapping it opens the reminder's card, with this device's alarm switch. Once it
/// rings it turns orange and reads Time to eat, with OK.
struct MealReminderBar: View {
    @ObservedObject private var center = MealReminderCenter.shared
    @State private var showCard = false

    var body: some View {
        // The card's sheet hangs on a view that stays while the bar comes and goes with the
        // reminders, so the card closes itself when its reminder is gone, and stays closed for
        // the next one.
        ZStack {
            if let meal = center.countdown {
                Group {
                    if center.countdownDue {
                        dueBar(meal)
                    } else {
                        countingBar(meal)
                    }
                }
                .padding(.horizontal, 12)
                // The content above ends with its own margin and the tab bar starts right below, so
                // the bar sits higher in its slot: as far from the content as from the tab bar.
                .padding(.top, 2)
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showCard) {
            MealReminderCardSheet()
                .presentationDetents([.height(380), .large])
        }
    }

    private func countingBar(_ meal: MealCountdown) -> some View {
        Button { showCard = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "fork.knife")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.orange.opacity(0.18)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Meal reminder")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if !caption(meal).isEmpty {
                        Text(caption(meal))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(timerInterval: Date() ... max(Date(), meal.dueAt), countsDown: true)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing)
                    .fixedSize()
            }
            .padding(.leading, 8)
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color(.secondarySystemBackground))
                    .shadow(color: Color.orange.opacity(0.22), radius: 8)
            )
            .overlay(MealBarOutline())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Meal reminder \(caption(meal)). Opens the reminder.")
    }

    /// "45 g · 2.40 U · Dad": the amounts, and who set it when another device did.
    private func caption(_ meal: MealCountdown) -> String {
        var parts: [String] = []
        if !meal.summary.isEmpty { parts.append(meal.summary) }
        if let setBy = center.shown?.setBy, !setBy.isEmpty { parts.append(setBy) }
        return parts.joined(separator: " · ")
    }

    private func dueBar(_ meal: MealCountdown) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "fork.knife")
                .font(.system(size: 16, weight: .semibold))
            Text(meal.summary.isEmpty ? "Time to eat" : "Time to eat · \(meal.summary)")
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Button("OK") { center.answer(meal) }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.black))
                .buttonStyle(.plain)
        }
        .foregroundStyle(.black)
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.orange))
    }
}

/// The counting bar's outline: a thin orange line, with a brighter stretch that fades away on
/// both sides and travels slowly around the pill. Still with Reduce Motion.
private struct MealBarOutline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    private static let sweep = AngularGradient(
        gradient: Gradient(stops: [
            .init(color: Color.orange.opacity(0), location: 0),
            .init(color: Color.orange, location: 0.1),
            .init(color: Color.orange.opacity(0), location: 0.3),
            .init(color: Color.orange.opacity(0), location: 1),
        ]),
        center: .center
    )

    var body: some View {
        ZStack {
            Capsule().strokeBorder(Color.orange.opacity(0.4), lineWidth: 1)
            GeometryReader { geo in
                let side = (geo.size.width * geo.size.width + geo.size.height * geo.size.height).squareRoot()
                Self.sweep
                    .frame(width: side, height: side)
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .mask(Capsule().strokeBorder(lineWidth: 1.5))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 5).repeatForever(autoreverses: false)) { turning = true }
        }
    }
}

/// The reminder's card from the Remote screen, with this device's alarm switch; it closes once
/// the reminder is gone from this device.
private struct MealReminderCardSheet: View {
    @ObservedObject private var center = MealReminderCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                MealReminderBanner(showsAlarm: true)
                    .padding()
            }
            .navigationTitle("Meal reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onChange(of: center.countdown) { _, countdown in
            if countdown == nil { dismiss() }
        }
    }
}

// MARK: - Home's graph

/// The meal reminder on Home's graph: an orange band from now to when it rings, with a dashed
/// line there and the countdown and carbs on a label; once it rings, a solid line with Eat now.
@ChartContentBuilder
func mealReminderMarks(_ meal: MealCountdown?, due: Bool, now: Date, top: Double) -> some ChartContent {
    if let meal {
        if !due, meal.dueAt > now {
            RectangleMark(
                xStart: .value("meal reminder start", now),
                xEnd: .value("meal reminder due", meal.dueAt),
                yStart: .value("meal reminder bottom", 0.0),
                yEnd: .value("meal reminder top", top)
            )
            .foregroundStyle(Color.orange.opacity(0.18))
        }
        RuleMark(x: .value("meal reminder", meal.dueAt))
            .lineStyle(due ? StrokeStyle(lineWidth: 2.5) : StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .foregroundStyle(Color.orange)
            .annotation(position: .overlay, alignment: .top, spacing: 2,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled))
            {
                MealGraphLabel(meal: meal, due: due)
            }
    }
}

/// "13:45 · 2 g" on an orange tag with the fork and knife; "Eat now" once it rings.
private struct MealGraphLabel: View {
    let meal: MealCountdown
    let due: Bool

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "fork.knife")
            if due {
                Text("Eat now")
            } else {
                Text(timerInterval: Date() ... max(Date(), meal.dueAt), countsDown: true)
                    .monospacedDigit()
                if MealReminder.shownCarbs(meal.carbs) > 0 {
                    Text("· \(MealReminder.shownCarbs(meal.carbs)) g")
                }
            }
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.black)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color.orange))
    }
}
