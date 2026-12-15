// LoopFollow
// WatchBolusView.swift

import SwiftUI
import WatchKit

/// Optional meal data passed from the meal screen for the meal→bolus flow.
struct PendingMealData {
    let carbs: Int
    let protein: Int?
    let fat: Int?
    let timeOffset: Double // minutes offset from now
}

struct WatchBolusView: View {
    let config: WatchConfig
    @ObservedObject var bgFetcher: BGFetcher
    @ObservedObject private var session = WatchSessionManager.shared
    var pendingMeal: PendingMealData?
    var popToRoot: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var rawCrown: Double = 0
    @State private var lastHapticAmount: Double = 0
    @State private var confirmedAmount: Double = 0
    @State private var showConfirm = false
    @State private var resultMessage: String?
    @State private var isError = false
    @State private var showCalcDetail = false
    @State private var showBolusOptions = false
    @State private var bolusMode: BolusCalculatorMode = .standard
    @State private var showCelebration = false
    @State private var isRefreshing = true
    /// A bolus or meal command is in flight; blocks a second send.
    @State private var isSending = false
    /// The bolus went through but the carbs did not. Retry sends only the carbs.
    @State private var carbsFailed = false
    /// "Remind me to eat" minutes for this command; nil is off.
    @State private var reminderMinutes: Int?

    /// The displayed amount, snapped to 0.05U increments
    private var amount: Double {
        let scaled = rawCrown * 0.25
        let snapped = (scaled / 0.05).rounded() * 0.05
        return min(max(snapped, 0), config.maxBolus)
    }

    private var calculatorSettings: BolusCalculatorSettings {
        session.config?.bolusCalculatorSettings ?? config.bolusCalculatorSettings
    }

    private var calculatedRecommendation: Double? {
        // No dose from old inputs or after a failed refresh.
        guard bgFetcher.staleInputReason() == nil else { return nil }
        guard bgFetcher.bolusCalc != nil || bgFetcher.loopStatus?.recommendedBolus != nil else { return nil }
        // Corrections use the same recommended percentage as a standard meal.
        // The underlying calculator is unchanged; the cap still applies on selection.
        guard pendingMeal != nil else {
            return BolusCalculatorAdjustment.correctionRecommendation(
                base: bgFetcher.recommendedBolus,
                fullBolus: bgFetcher.bolusCalc?.fullBolus,
                settings: calculatorSettings
            )
        }
        return BolusCalculatorAdjustment.recommendation(
            base: bgFetcher.recommendedBolus,
            fullBolus: bgFetcher.bolusCalc?.fullBolus,
            scheduledBasal: bgFetcher.lookupScheduleValue(bgFetcher.basalSchedule),
            mode: bolusMode,
            settings: calculatorSettings,
            maxBolus: config.maxBolus
        )
    }

    private var calculatedText: String {
        if let reason = bgFetcher.staleInputReason() { return "No calc: \(reason)" }
        guard let recommendation = calculatedRecommendation else { return "Calculated: Unavailable" }
        return String(format: "Calculated: %.2f U", recommendation)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let result = resultMessage {
                    ZStack {
                        VStack {
                            Spacer()
                            Text(result)
                                .font(.system(size: carbsFailed ? 20 : 24, weight: .bold))
                                .foregroundColor(carbsFailed ? .orange : (isError ? .red : .green))
                                .multilineTextAlignment(.center)
                            if carbsFailed, let meal = pendingMeal {
                                Button(isSending ? "Sending..." : "Retry carbs") {
                                    guard !isSending else { return }
                                    isSending = true
                                    sendMeal(meal, reminder: nil, bolusReminder: config.offersMealReminder ? reminderMinutes : nil)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.yellow)
                                .disabled(isSending)
                                .padding(.top, 6)
                            }
                            Spacer()
                        }
                        CelebrationOverlay(isActive: $showCelebration)
                    }
                } else if showConfirm {
                    confirmSummary
                        .padding(.bottom, config.offersMealReminder ? 6 : 12)

                    if config.offersMealReminder {
                        reminderChip
                            .padding(.bottom, 6)
                    }

                    CrownConfirmView(label: confirmedAmount > 0 ? "to deliver" : "to send meal") {
                        sendBolusAndMeal()
                    }

                } else {
                    Text("Bolus")
                        .font(.system(size: 16, weight: .semibold))
                        .padding(.top, pendingMeal == nil ? 16 : 4)

                    // Keep dose controls below the navigation back button.
                    HStack(spacing: 4) {
                        Button {
                            rawCrown = max(rawCrown - 1.0, 0)
                            WKInterfaceDevice.current().play(.click)
                        } label: {
                            Text("−")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.blue)
                                .frame(width: 32, height: 32)
                                .background(Color.blue.opacity(0.3))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)

                        Text(String(format: "%.2f U", amount))
                            .font(.system(size: 60, weight: .bold, design: .rounded))
                            .foregroundColor(.blue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .frame(maxWidth: .infinity)

                        Button {
                            rawCrown = min(rawCrown + 1.0, config.maxBolus / 0.25)
                            WKInterfaceDevice.current().play(.click)
                        } label: {
                            Text("+")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.blue)
                                .frame(width: 32, height: 32)
                                .background(Color.blue.opacity(0.3))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)

                    HStack(spacing: 6) {
                        Text(calculatedText)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.blue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .onTapGesture {
                                guard let recommendation = calculatedRecommendation else { return }
                                rawCrown = min(recommendation, config.maxBolus) / 0.25
                            }
                            .opacity(calculatedRecommendation == nil ? 0.5 : 1)
                        if bgFetcher.bolusCalc != nil {
                            Button {
                                showCalcDetail = true
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 20))
                                    .foregroundColor(.blue.opacity(0.8))
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.top, pendingMeal == nil ? 0 : 4)

                    if pendingMeal != nil, calculatorSettings.availableModes.count > 1 {
                        Button {
                            showBolusOptions = true
                        } label: {
                            HStack(spacing: 4) {
                                Text(calculatorSettings.shortLabel(for: bolusMode))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .font(.system(size: 13))
                            .foregroundColor(.blue)
                            .frame(minHeight: 32)
                            .padding(.horizontal, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 2)
                    }

                    Button(amount > 0 ? "Confirm" : (pendingMeal != nil ? "Skip" : "Confirm")) {
                        confirmedAmount = amount
                        showConfirm = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled((amount <= 0 && pendingMeal == nil) || isSending)
                }
            }
            .modifier(CrownRotationModifier(
                isActive: !showConfirm && !showBolusOptions && !showCalcDetail && resultMessage == nil,
                value: $rawCrown,
                from: 0,
                through: config.maxBolus / 0.25,
                by: 0.01,
                sensitivity: .low
            ))
            .onChange(of: rawCrown) { _ in
                let current = amount
                if current != lastHapticAmount {
                    lastHapticAmount = current
                    WKInterfaceDevice.current().play(.click)
                }
            }
            .sheet(isPresented: $showCalcDetail) {
                if let calc = bgFetcher.bolusCalc {
                    BolusCalcDetailView(
                        calc: calc, recommended: calculatedRecommendation,
                        adjustmentDescription: calculatorSettings.detail(for: pendingMeal == nil ? .standard : bolusMode)
                    )
                }
            }
            .sheet(isPresented: $showBolusOptions) {
                List {
                    ForEach(calculatorSettings.availableModes) { mode in
                        Button {
                            bolusMode = mode
                            showBolusOptions = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mode.title)
                                    Text(calculatorSettings.detail(for: mode))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if calculatorSettings.validMode(bolusMode) == mode {
                                    Image(systemName: "checkmark").foregroundColor(.blue)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Bolus Option")
            }
            .onChange(of: calculatorSettings) { settings in
                bolusMode = settings.validMode(bolusMode)
            }
            .navigationBarBackButtonHidden(showConfirm || isSending)
            .toolbar {
                // No way back while a send is in flight.
                if showConfirm && !isSending {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            showConfirm = false
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                    }
                }
            }
            .onAppear {
                if pendingMeal == nil {
                    bgFetcher.pendingCarbs = 0
                }
                isRefreshing = true
                bgFetcher.fetchDeviceStatus(config: config) {
                    bgFetcher.updateRecommendedBolus()
                    isRefreshing = false
                }
            }
            .onDisappear {
                bgFetcher.pendingCarbs = 0
            }

            if isRefreshing {
                Color.black.opacity(0.6)
                    .ignoresSafeArea()
                ProgressView()
                    .tint(.blue)
            }
        }
    }

    @ViewBuilder
    private var confirmSummary: some View {
        VStack(spacing: 4) {
            Label(String(format: "%.2f U", confirmedAmount), systemImage: "drop.fill")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(confirmedAmount > 0 ? .blue : .secondary)
            if let meal = pendingMeal {
                HStack(spacing: 8) {
                    Label("\(meal.carbs)g", systemImage: "fork.knife")
                        .foregroundColor(.yellow)
                    if let f = meal.fat, f > 0 {
                        Label("\(f)g", systemImage: "circle.hexagongrid.fill")
                            .foregroundColor(.orange)
                    }
                    if let p = meal.protein, p > 0 {
                        Label("\(p)g", systemImage: "figure.strengthtraining.functional")
                            .foregroundColor(.orange)
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

                // Ask before sending a bolus much smaller than the carbs need.
                let carbRatio = bgFetcher.loopStatus?.carbRatio ?? bgFetcher.lookupScheduleValue(bgFetcher.carbRatioSchedule)
                if let carbRatio,
                   let lowDose = calculatorSettings.lowMealDose(bolus: confirmedAmount, carbs: Double(meal.carbs), carbRatio: carbRatio)
                {
                    Text(BolusCalculatorSettings.lowMealDoseText(
                        bolus: confirmedAmount, carbs: Double(meal.carbs), carbRatio: carbRatio,
                        needed: lowDose.needed, share: lowDose.share
                    ))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.orange)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                }
            }
        }
    }

    /// Tapping steps through off and the iPhone's quick times.
    private var reminderChip: some View {
        let title: String = reminderMinutes.map { "Eat reminder: \($0) min" } ?? "Eat reminder: Off"
        return Button {
            reminderMinutes = Self.nextReminder(after: reminderMinutes, quickTimes: config.mealReminderPresets)
            WKInterfaceDevice.current().play(.click)
        } label: {
            Label(title, systemImage: reminderMinutes == nil ? "bell.slash" : "bell.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(reminderMinutes == nil ? .secondary : .orange)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: 28)
                .padding(.horizontal, 10)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Steps through the meal reminder times")
    }

    /// Off, then each quick time in turn, then off again.
    static func nextReminder(after current: Int?, quickTimes: [Int]) -> Int? {
        let times = quickTimes.isEmpty ? [MealReminder.defaultPresets[0]] : quickTimes
        guard let current else { return times[0] }
        guard let index = times.firstIndex(of: current), index + 1 < times.count else { return nil }
        return times[index + 1]
    }

    private static func reminderLine(_ minutes: Int?) -> String {
        minutes.map { "\nMeal reminder: \($0) min after Trio confirms" } ?? ""
    }

    private func autoDismiss() {
        let delay = showCelebration ? CelebrationOverlay.displayDuration : 3.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if let popToRoot = popToRoot {
                popToRoot()
            } else {
                dismiss()
            }
        }
    }

    private func sendBolusAndMeal() {
        // One send at a time: a second confirm must not send another bolus.
        guard !isSending else { return }
        isSending = true
        // The reminder rides on the first command: the bolus when there is one.
        let reminder = config.offersMealReminder ? reminderMinutes : nil
        if confirmedAmount > 0 {
            // Send bolus first — if carbs arrived before the bolus, Trio could
            // auto-dose on the carbs and stack with our remote bolus.
            sendBolus(reminder: reminder)
        } else if let meal = pendingMeal {
            // Skip (0U) — send meal only
            sendMeal(meal, reminder: reminder)
        } else {
            isSending = false
        }
    }

    private func sendBolus(reminder: Int?) {
        WatchRemoteService.sendBolus(
            amount: confirmedAmount, config: config, reminderMinutes: reminder, reminderCarbs: pendingMeal?.carbs ?? 0
        ) { success, error in
            if success {
                bgFetcher.recordSentInsulin(confirmedAmount)
                if let meal = pendingMeal {
                    // Bolus succeeded — now safe to send carbs
                    sendMeal(meal, reminder: nil, bolusReminder: reminder)
                } else {
                    isSending = false
                    bgFetcher.pendingCarbs = 0
                    resultMessage = "Bolus sent!"
                    showCelebration = CelebrationOverlay.shouldCelebrate()
                    WatchRemoteService.postLocalNotification(
                        title: "Bolus Sent",
                        body: String(format: "%.2fU bolus command sent", confirmedAmount) + Self.reminderLine(reminder)
                    )
                    autoDismiss()
                }
            } else {
                isSending = false
                bgFetcher.pendingCarbs = 0
                resultMessage = error ?? "Failed"
                isError = true
            }
        }
    }

    /// `reminder` rides on this meal command; `bolusReminder` rode on the bolus sent before it.
    private func sendMeal(_ meal: PendingMealData, reminder: Int?, bolusReminder: Int? = nil) {
        let mealProtein = (config.mealWithFatProtein && meal.protein != nil && meal.protein! > 0) ? meal.protein : nil
        let mealFat = (config.mealWithFatProtein && meal.fat != nil && meal.fat! > 0) ? meal.fat : nil
        let mealTime = abs(meal.timeOffset) >= 1 ? Date().addingTimeInterval(meal.timeOffset * 60) : nil

        WatchRemoteService.sendMeal(
            carbs: meal.carbs,
            protein: mealProtein,
            fat: mealFat,
            entryTime: mealTime,
            config: config,
            reminderMinutes: reminder
        ) { success, error in
            // Always clear pending carbs — whether the send succeeded or failed,
            // the meal flow is done and we must not double-count.
            bgFetcher.pendingCarbs = 0
            isSending = false

            if success {
                carbsFailed = false
                isError = false
                if confirmedAmount > 0 {
                    resultMessage = "Bolus + Meal\nsent!"
                    showCelebration = CelebrationOverlay.shouldCelebrate()
                    WatchRemoteService.postLocalNotification(
                        title: "Bolus + Meal Sent",
                        body: String(format: "%.2fU bolus + %dg carbs", confirmedAmount, meal.carbs)
                            + Self.reminderLine(reminder ?? bolusReminder)
                    )
                } else {
                    resultMessage = "Meal sent!"
                    showCelebration = CelebrationOverlay.shouldCelebrate()
                    WatchRemoteService.postLocalNotification(
                        title: "Meal Sent",
                        body: "\(meal.carbs)g carbs logged" + Self.reminderLine(reminder ?? bolusReminder)
                    )
                }
                autoDismiss()
            } else if confirmedAmount > 0 {
                // The bolus already went through. Say so plainly, so it is not sent again.
                resultMessage = String(format: "%.2f U sent.\nCarbs not sent.", confirmedAmount)
                carbsFailed = true
                isError = true
            } else {
                resultMessage = error ?? "Meal failed"
                isError = true
            }
        }
    }
}

private struct BolusCalcDetailView: View {
    let calc: BolusCalculation
    let recommended: Double?
    let adjustmentDescription: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bolus Calculation")
                    .font(.system(size: 14, weight: .bold))
                    .frame(maxWidth: .infinity, alignment: .center)

                calcRow(
                    label: "GLUCOSE",
                    detail: "(\(fmtInt(calc.bg)) − \(fmtInt(calc.target))) / \(fmtInt(calc.isf))",
                    result: calc.glucoseEffect
                )

                calcRow(
                    label: "IOB",
                    detail: "−1 × \(fmt(calc.iob))",
                    result: calc.iobEffect
                )

                let totalCarbs = calc.cob + calc.pendingCarbs
                calcRow(
                    label: "COB",
                    detail: "(\(fmtInt(calc.cob)) + \(fmtInt(calc.pendingCarbs))) / \(fmtInt(calc.cr))",
                    result: calc.cobEffect
                )

                calcRow(
                    label: "DELTA",
                    detail: "\(fmtInt(calc.delta)) / \(fmtInt(calc.isf))",
                    result: calc.deltaEffect
                )

                Divider()

                HStack {
                    Text("Full Bolus")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Text(fmt(calc.fullBolus))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(calc.fullBolus >= 0 ? .green : .red)
                }

                if let adjustmentDescription = adjustmentDescription {
                    Text(adjustmentDescription)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                HStack {
                    Text("Recommended")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Text(recommended.map { "\(fmt($0)) U" } ?? "Unavailable")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.blue)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func calcRow(label: String, detail: String, result: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.secondary)
            HStack {
                Text(detail)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer()
                Text(fmt(result))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(result >= 0 ? .green : .red)
            }
        }
    }

    private func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
    private func fmtInt(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.1f", v)
    }
}
