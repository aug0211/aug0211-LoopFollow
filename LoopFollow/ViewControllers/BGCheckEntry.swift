// LoopFollow
// BGCheckEntry.swift

// Fork-only: a double-tap on the BG number on Home logs a fingerstick to Nightscout as a BG Check,
// or sends it to Trio to calibrate the CGM. BGDisplayView.swift and MainHomeView.swift only call in here.

import Charts
import SwiftUI
import UIKit

// MARK: - Opening the sheet

/// Opens the fingerstick sheet and shows the note that one was logged.
@MainActor
final class BGCheckEntryPresenter: ObservableObject {
    static let shared = BGCheckEntryPresenter()
    private init() {}

    @Published var isPresented = false
    /// Where Home's trend arrow and delta end on screen, so the sheet starts just below them.
    var trendBottom: CGFloat?
    /// "BG Check 188 logged · 6:10 PM", for a few seconds after one is logged.
    @Published var toast: String?

    /// Opens the sheet when this device's Nightscout token may add treatments, or Trio can be
    /// calibrated from here; does nothing otherwise.
    func open() {
        guard BGCheckLogger.available || CGMCalibrationCenter.isAvailable else { return }
        isPresented = true
    }

    func logged(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toast == text { toast = nil }
        }
    }
}

/// The sheet and the note, on Home.
struct BGCheckEntryHost: ViewModifier {
    @ObservedObject private var presenter = BGCheckEntryPresenter.shared

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presenter.isPresented) {
                BGCheckEntryView()
                    .presentationDetents([.height(BGCheckEntryView.sheetHeight), .large])
                    .presentationDragIndicator(.visible)
            }
            .overlay(alignment: .top) {
                if let toast = presenter.toast {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.green)
                        Text(toast)
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color(.secondarySystemBackground)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: presenter.toast)
    }
}

// MARK: - The sheet

/// The BG typed on the left, the time on the right (now, until tapped for a wheel), the difference
/// to the CGM at that time, a small graph with the fingerstick's dot, and Log BG Check.
struct BGCheckEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    /// When the sheet opened: the fingerstick was just taken.
    @State private var time = Date()
    @State private var pickingTime = false
    @State private var saving = false
    @State private var failure: String?
    /// The calibration whose warnings are shown before it is sent.
    @State private var calibration: CGMCalibrationDraft?

    private let mmol = Storage.shared.units.value != "mg/dL"

    /// The sheet's height: its top sits just below Home's trend arrow and delta, where they were
    /// measured (`BGCheckEntryPresenter.trendBottom`); about 250 pt down before they have been.
    /// A sheet's top sits about 15 pt above its height from the screen's bottom.
    @MainActor static var sheetHeight: CGFloat {
        let top = (BGCheckEntryPresenter.shared.trendBottom ?? 248) + 2
        return max(520, UIScreen.main.bounds.height - top - 15)
    }

    /// The typed value in mg/dL, when it is a BG worth logging.
    private var mgdl: Double? {
        guard let value = Double(typed) else { return nil }
        let mgdl = mmol ? value * GlucoseConversion.mmolToMgDl : value
        return (20 ... 600).contains(mgdl) ? mgdl : nil
    }

    /// The CGM reading nearest `time`, within 7.5 minutes.
    private var cgm: ShareGlucoseData? {
        let at = time.timeIntervalSince1970
        return (MainViewController.shared?.bgData ?? [])
            .filter { abs($0.date - at) <= 450 }
            .min { abs($0.date - at) < abs($1.date - at) }
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            HStack(spacing: 10) {
                bgField
                timeButton
            }
            .frame(height: 64)
            comparison
            // Takes the height the keypad leaves.
            BGCheckMiniGraph(time: time, mgdl: mgdl)
                .frame(minHeight: 88, maxHeight: .infinity)
            HStack(spacing: 10) {
                if BGCheckLogger.available {
                    Button(action: log) {
                        ZStack {
                            if saving { ProgressView().tint(.white) } else { Text("Log BG Check") }
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(RoundedRectangle(cornerRadius: 14).fill(mgdl == nil ? Color.gray.opacity(0.5) : Color.blue))
                    }
                    .buttonStyle(.plain)
                    .disabled(mgdl == nil || saving)
                }
                if CGMCalibrationCenter.isAvailable {
                    Button(action: reviewCalibration) {
                        Text("Calibrate CGM")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(RoundedRectangle(cornerRadius: 14)
                                .fill(calibrationMgdl == nil ? Color.gray.opacity(0.5) : CGMCalibrationMarker.ringColor))
                    }
                    .buttonStyle(.plain)
                    .disabled(calibrationMgdl == nil || saving)
                    .accessibilityHint("Shows whether now is a good time, then sends the finger stick to Trio for the sensor")
                }
            }
            if pickingTime {
                DatePicker("Time", selection: $time, in: Date().addingTimeInterval(-24 * 3600) ... Date(),
                           displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
            } else {
                keypad
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        // Down to just above the home indicator: the floating sheet's own bottom is clear of it.
        .padding(.bottom, 18)
        .ignoresSafeArea(.container, edges: .bottom)
        .alert("Not logged", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .sheet(item: $calibration) { draft in
            CGMCalibrationPromptView(draft: draft) {
                BGCheckEntryPresenter.shared.isPresented = false
                BGCheckEntryPresenter.shared.logged(
                    "Calibration \(CGMCalibrationText.glucose(draft.glucose, mmol: mmol)) sent to Trio · \(draft.measuredAt.formatted(date: .omitted, time: .shortened))"
                )
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    /// The typed value for a calibration, whole mg/dL: mmol/L × 18.0182, rounded.
    private var calibrationMgdl: Int? {
        guard mgdl != nil, let value = Double(typed) else { return nil }
        return Int((mmol ? value * 18.0182 : value).rounded())
    }

    /// Checks whether now is a good time to calibrate and shows what it found before sending.
    private func reviewCalibration() {
        guard let glucose = calibrationMgdl else { return }
        pickingTime = false
        let flags = CGMCalibrationCheck.current().flags(glucose: glucose, measuredAt: time)
        calibration = CGMCalibrationDraft(glucose: glucose, measuredAt: time, flags: flags)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "drop.fill")
                .foregroundStyle(.red)
            Text("BG Check")
                .font(.headline)
            Spacer()
            Text("Finger")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(.tertiarySystemFill)))
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel")
        }
    }

    private var bgField: some View {
        Button { pickingTime = false } label: {
            HStack(spacing: 3) {
                Text(typed.isEmpty ? "BG" : Self.shown(typed))
                    .font(.system(size: 36, weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(typed.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !pickingTime {
                    Rectangle()
                        .fill(Color.blue)
                        .frame(width: 2, height: 32)
                }
                Spacer(minLength: 4)
                Text(mmol ? "mmol/L" : "mg/dL")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(.tertiarySystemFill)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fingerstick BG, \(typed.isEmpty ? "empty" : Self.shown(typed)) \(mmol ? "millimoles per litre" : "milligrams per decilitre")")
    }

    private var timeButton: some View {
        Button { pickingTime.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.day(time))
                        .font(.caption)
                        .opacity(0.8)
                    Text(time.formatted(date: .omitted, time: .shortened))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Image(systemName: pickingTime ? "chevron.up" : "chevron.down")
                    .font(.footnote.weight(.bold))
            }
            .foregroundStyle(Color.blue)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.blue.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.blue, lineWidth: pickingTime ? 2 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Time, \(Self.day(time)) \(time.formatted(date: .omitted, time: .shortened))")
        .accessibilityHint("Opens a wheel to change it")
    }

    /// "CGM 199 · finger 188 · −11 (−6%)": green within 15% of the CGM, orange beyond.
    @ViewBuilder
    private var comparison: some View {
        if let cgm {
            // The sensor's own reading, which a calibration corrects: Trio's raw one while it smooths.
            let sensor = Double(cgm.rawSgv ?? cgm.sgv)
            if let mgdl {
                let delta = mgdl - sensor
                let percent = delta / sensor * 100
                let close = abs(percent) <= 15
                HStack(spacing: 8) {
                    Text("CGM \(Self.bg(sensor, mmol: mmol))")
                    Text("·").opacity(0.6)
                    Text("finger \(Self.bg(mgdl, mmol: mmol))")
                    Text("·").opacity(0.6)
                    Text("\(Self.signed(delta, mmol: mmol)) (\(Self.signedPercent(percent)))")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(close ? Color.green : Color.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill((close ? Color.green : Color.orange).opacity(0.15)))
            } else {
                Text("CGM \(Self.bg(sensor, mmol: mmol)) at \(Date(timeIntervalSince1970: cgm.date).formatted(date: .omitted, time: .shortened))")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }
        } else {
            Text("No CGM reading near this time")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
        }
    }

    /// Keys grow with the room the sheet has, from `keyMinHeight` up to `keyMaxHeight`; the graph takes the rest.
    private var keypad: some View {
        let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [mmol ? "." : "", "0", "⌫"]]
        return VStack(spacing: 6) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(rows[row], id: \.self) { key in
                        keyButton(key)
                    }
                }
            }
        }
    }

    static let keyMinHeight: CGFloat = 48
    static let keyMaxHeight: CGFloat = 60

    @ViewBuilder
    private func keyButton(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear.frame(maxWidth: .infinity, minHeight: Self.keyMinHeight, maxHeight: Self.keyMaxHeight)
        } else {
            Button { press(key) } label: {
                Group {
                    if key == "⌫" {
                        Image(systemName: "delete.left")
                    } else {
                        Text(key)
                    }
                }
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: Self.keyMinHeight, maxHeight: Self.keyMaxHeight)
                .background(RoundedRectangle(cornerRadius: 10).fill(key == "⌫" ? Color.clear : Color(.tertiarySystemFill)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(key == "⌫" ? "Delete" : key == "." ? "Decimal point" : key)
        }
    }

    // MARK: Typing

    private func press(_ key: String) {
        pickingTime = false
        switch key {
        case "⌫":
            if !typed.isEmpty { typed.removeLast() }
        case ".":
            if mmol, !typed.contains("."), !typed.isEmpty { typed.append(".") }
        default:
            if typed == "0" { typed = "" }
            let next = typed + key
            if mmol {
                let parts = next.split(separator: ".", omittingEmptySubsequences: false)
                guard parts[0].count <= 2, parts.count < 2 || parts[1].count <= 1 else { return }
            } else {
                guard next.count <= 3 else { return }
            }
            typed = next
        }
    }

    private func log() {
        guard let mgdl, let value = Double(typed) else { return }
        saving = true
        let at = time
        Task {
            do {
                try await BGCheckLogger.log(value: mmol ? (value * 10).rounded() / 10 : value.rounded(), mmol: mmol, at: at)
                saving = false
                BGCheckEntryPresenter.shared.logged(
                    "BG Check \(Self.bg(mgdl, mmol: mmol)) logged · \(at.formatted(date: .omitted, time: .shortened))"
                )
                dismiss()
            } catch {
                saving = false
                failure = error.localizedDescription
            }
        }
    }

    // MARK: Text

    /// The typed text with this locale's decimal separator.
    private static func shown(_ typed: String) -> String {
        typed.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }

    private static func bg(_ mgdl: Double, mmol: Bool) -> String {
        mmol ? String(format: "%.1f", mgdl * GlucoseConversion.mgDlToMmolL) : String(Int(mgdl.rounded()))
    }

    /// "−11" or "+0.6", with a true minus.
    private static func signed(_ mgdl: Double, mmol: Bool) -> String {
        let text = bg(abs(mgdl), mmol: mmol)
        return (mgdl < 0 ? "\u{2212}" : "+") + text
    }

    private static func signedPercent(_ percent: Double) -> String {
        let rounded = Int(percent.rounded())
        return (rounded < 0 ? "\u{2212}" : "+") + "\(abs(rounded))%"
    }

    private static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide))
    }
}

// MARK: - The small graph

/// The two hours of CGM before `time` drawn as the main graph draws them (its line and dot colors,
/// lines or dots as set), with its high (yellow), low (red) and target (green) lines, and the
/// fingerstick's dot where it will land.
struct BGCheckMiniGraph: View {
    let time: Date
    let mgdl: Double?

    var body: some View {
        Group {
            if let model = MainViewController.shared?.chartModel {
                chart(model)
            } else {
                Color.clear
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
        .accessibilityHidden(true)
    }

    private func chart(_ model: BGChartModel) -> some View {
        let end = min(time.addingTimeInterval(15 * 60), Date())
        let start = end.addingTimeInterval(-2 * 3600)
        let margin: TimeInterval = 10 * 60
        let inWindow = { (date: Date) in date >= start.addingTimeInterval(-margin) && date <= end.addingTimeInterval(margin) }
        let runs = model.bgRuns
            .map { BGChartModel.BGRun(id: $0.id, color: $0.color, points: $0.points.filter { inWindow($0.date) }) }
            .filter { !$0.points.isEmpty }
        let points = model.bg.filter { inWindow($0.date) }
        let target = model.profileTarget.last { $0.date <= time } ?? model.profileTarget.first
        let values = points.map(\.value) + [mgdl, model.lowLine, model.highLine, target?.low, target?.high].compactMap { $0 }
        let minY = max((values.min() ?? 70) - 10, 0)
        let maxY = (values.max() ?? 180) + 10
        return Chart {
            RuleMark(y: .value("high", model.highLine))
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(Color.yellow.opacity(0.5))
            RuleMark(y: .value("low", model.lowLine))
                .lineStyle(StrokeStyle(lineWidth: 2))
                .foregroundStyle(Color.red.opacity(0.5))
            if let target {
                RuleMark(y: .value("target", target.low))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .foregroundStyle(Color.green.opacity(0.5))
                if target.high > target.low {
                    RuleMark(y: .value("target top", target.high))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(Color.green.opacity(0.5))
                }
            }
            if model.showLines {
                ForEach(runs) { run in
                    ForEach(run.points) { pt in
                        LineMark(x: .value("time", pt.date), y: .value("bg", pt.value), series: .value("series", "bg-\(run.id)"))
                            .foregroundStyle(run.color)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                    }
                }
            }
            if model.showDots {
                ForEach(points) { pt in
                    PointMark(x: .value("time", pt.date), y: .value("bg", pt.value))
                        .symbolSize(24)
                        .foregroundStyle(pt.color)
                }
            }
            RuleMark(x: .value("fingerstick time", time))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .foregroundStyle(Color.red)
            if let mgdl {
                PointMark(x: .value("fingerstick time", time), y: .value("fingerstick", mgdl))
                    .symbol {
                        Circle()
                            .fill(Color.red)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .frame(width: 13, height: 13)
                    }
            }
        }
        .chartXScale(domain: start ... end)
        .chartYScale(domain: minY ... maxY)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartPlotStyle { $0.clipped() }
    }
}

// MARK: - Logging

/// Logs a fingerstick to Nightscout, with this device's own Nightscout token, as a BG Check
/// measured by finger; the graph shows it once the treatments come in again.
enum BGCheckLogger {
    enum Failure: LocalizedError {
        case notAllowed
        case failed(Int)

        var errorDescription: String? {
            switch self {
            case .notAllowed: "This Nightscout token can't add treatments."
            case let .failed(code): "Nightscout answered \(code)."
            }
        }
    }

    /// Whether this device's Nightscout token may add treatments.
    static var available: Bool {
        Storage.shared.nsWriteAuth.value && !Storage.shared.url.value.isEmpty
    }

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// `value` in the units Nightscout is told: mmol/L to one decimal, or mg/dL.
    static func log(value: Double, mmol: Bool, at date: Date) async throws {
        let jwt = try await NightscoutUtils.retrieveJWTToken()
        guard let url = URL(string: Storage.shared.url.value + "/api/v1/treatments") else {
            throw NightscoutUtils.NightscoutError.invalidURL
        }
        let entry: [String: Any] = [
            "eventType": "BG Check",
            "glucose": value,
            "glucoseType": "Finger",
            "units": mmol ? "mmol" : "mg/dl",
            "created_at": iso.string(from: date),
            "enteredBy": "LoopFollow",
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [entry])
        let (_, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw Failure.notAllowed }
        guard (200 ..< 300).contains(code) else { throw Failure.failed(code) }
        LogManager.shared.log(category: .nightscout, message: "BG Check logged for \(date)")
        await MainActor.run { TaskScheduler.shared.rescheduleTask(id: .treatments, to: Date()) }
    }
}
