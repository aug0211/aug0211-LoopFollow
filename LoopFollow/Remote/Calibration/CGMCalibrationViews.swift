// LoopFollow
// CGMCalibrationViews.swift

// Fork-only: remote CGM calibration on screen: the warning before sending, the graph's marker, and
// a calibration's details. BGCheckEntry.swift, BGChartView.swift and BGChartModel.swift only call in here.

import Charts
import SwiftUI

// MARK: - The graph's marker

/// Calibrations on the main graph: a purple ring at the finger stick, with a badge for where it
/// stands (clock queued, check accepted, cross not applied, swap replaced, question mark unknown).
@ChartContentBuilder
func cgmCalibrationMarks(_ marks: [CGMCalibrationMark], small: Bool) -> some ChartContent {
    ForEach(marks) { mark in
        PointMark(x: .value("time", mark.date), y: .value("sgv", mark.mgdl))
            .symbol {
                CGMCalibrationMarker(status: mark.status, size: small ? 9 : 17)
            }
            .accessibilityLabel(Text("Calibration \(Localizer.toDisplayUnits(String(Int(mark.mgdl)))), \(mark.status.label)"))
    }
}

struct CGMCalibrationMarker: View {
    let status: CGMCalibrationStatus
    let size: CGFloat

    static let ringColor = Color.purple

    var body: some View {
        Circle()
            .strokeBorder(Self.ringColor, lineWidth: max(2, size * 0.2))
            .background(Circle().fill(Color(.systemBackground).opacity(0.85)))
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                if size >= 12 {
                    Image(systemName: status.symbol)
                        .font(.system(size: size * 0.36, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: size * 0.66, height: size * 0.66)
                        .background(Circle().fill(Self.badgeColor(status)))
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1))
                        .offset(x: size * 0.36, y: -size * 0.36)
                }
            }
    }

    static func badgeColor(_ status: CGMCalibrationStatus) -> Color {
        switch status {
        case .sent, .queued: return .blue
        case .accepted: return .green
        case .replaced: return .orange
        case .unknown: return .gray
        case .notSent, .refused, .rejected, .expired: return .red
        }
    }
}

// MARK: - Before sending

/// A calibration about to be sent, with what the checks found.
struct CGMCalibrationDraft: Identifiable {
    let id = UUID()
    /// The finger stick, whole mg/dL.
    let glucose: Int
    let measuredAt: Date
    let flags: [CGMCalibrationFlag]
}

/// Every warning that applies, each with its reason and the number behind it, then Send anyway or
/// Cancel; "Good time to calibrate" when none applies. A finger stick older than 5 minutes cannot be sent.
struct CGMCalibrationPromptView: View {
    let draft: CGMCalibrationDraft
    /// Called once Trio has the command.
    let onSent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sending = false
    @State private var failure: String?
    @State private var tooOldNow = false

    private let mmol = Storage.shared.units.value != "mg/dL"

    private var blocked: Bool { tooOldNow || draft.flags.contains(where: \.blocks) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summary
                    if draft.flags.isEmpty {
                        steady
                    } else {
                        Text(blocked ? "Can't calibrate" : "Check before calibrating")
                            .font(.headline)
                        ForEach(draft.flags) { flag in
                            CGMCalibrationFlagRow(flag: flag)
                        }
                    }
                    if tooOldNow {
                        CGMCalibrationFlagRow(flag: CGMCalibrationFlag(
                            id: "tooOld", title: "Finger stick too old",
                            detail: "It is now more than 5 minutes old. Trio and the sensor take a calibration only within 5 minutes of the finger stick; take a fresh one.",
                            blocks: true
                        ))
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                    Text("Trio sends it to the sensor, which applies it at its next connection, within about 5 minutes. LoopFollow tells you when the sensor answers.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .safeAreaInset(edge: .bottom) { buttons }
            .navigationTitle("Calibrate CGM")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            CGMCalibrationMarker(status: .sent, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(CGMCalibrationText.glucose(draft.glucose, mmol: mmol))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Text("Finger stick at \(draft.measuredAt.formatted(date: .omitted, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var steady: some View {
        Label {
            Text("Good time to calibrate: glucose is steady")
                .font(.headline)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.12)))
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            if !blocked {
                Button(action: send) {
                    ZStack {
                        if sending {
                            ProgressView().tint(.white)
                        } else {
                            Text(draft.flags.isEmpty ? "Send calibration" : "Send anyway")
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 14).fill(draft.flags.isEmpty ? CGMCalibrationMarker.ringColor : Color.orange))
                }
                .buttonStyle(.plain)
                .disabled(sending)
            }
            Button { dismiss() } label: {
                Text("Cancel")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
    }

    private func send() {
        // The prompt may have been open a while.
        if Date().timeIntervalSince(draft.measuredAt) > CGMCalibrationCheck.maxAge {
            tooOldNow = true
            return
        }
        sending = true
        failure = nil
        Task {
            let error = await CGMCalibrationCenter.shared.send(glucose: draft.glucose, measuredAt: draft.measuredAt, flags: draft.flags)
            sending = false
            if let error {
                failure = error
            } else {
                onSent()
            }
        }
    }
}

struct CGMCalibrationFlagRow: View {
    let flag: CGMCalibrationFlag

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: flag.blocks ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(flag.blocks ? Color.red : Color.orange)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(flag.title)
                    .font(.subheadline.weight(.semibold))
                Text(flag.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill((flag.blocks ? Color.red : Color.orange).opacity(0.1)))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Details

/// Holds the calibration whose details are open. The main graph's tap sets it.
@MainActor
final class CGMCalibrationDetailPresenter: ObservableObject {
    static let shared = CGMCalibrationDetailPresenter()
    private init() {}

    struct Selection: Identifiable, Equatable {
        let id: String
    }

    @Published var selected: Selection?

    func open(_ commandID: String) {
        selected = Selection(id: commandID)
    }
}

/// The calibration's details as a sheet, on the main graph only.
struct CGMCalibrationDetailSheet: ViewModifier {
    let enabled: Bool
    @ObservedObject private var presenter = CGMCalibrationDetailPresenter.shared

    func body(content: Content) -> some View {
        if enabled {
            content.sheet(item: $presenter.selected) { selection in
                NavigationStack {
                    CGMCalibrationDetailView(commandID: selection.id)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { presenter.selected = nil }
                            }
                        }
                }
            }
        } else {
            content
        }
    }
}

/// A calibration: its value, when it was measured, who sent it, where it stands and why, the
/// warnings it was sent with, and each status change. Updates as replies arrive.
struct CGMCalibrationDetailView: View {
    let commandID: String
    @ObservedObject private var center = CGMCalibrationCenter.shared

    private let mmol = Storage.shared.units.value != "mg/dL"

    var body: some View {
        Group {
            if let record = center.record(commandID) {
                List {
                    Section {
                        header(record)
                    }
                    Section("Calibration") {
                        row("Finger stick", CGMCalibrationText.glucose(record.glucose, mmol: mmol))
                        row("Measured", Self.time(record.measuredAt))
                        row("Sent by", record.sentBy)
                        row("Sent", Self.time(record.sentAt))
                    }
                    Section("Status") {
                        row("Now", record.status.label)
                        if let reason = record.reason {
                            Text(Self.sentence(reason))
                                .font(.subheadline)
                        }
                        if record.status.isFailure, let next = CGMCalibrationText.suggestion(record.status, reason: record.reason) {
                            Label(next, systemImage: "lightbulb")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if let due = record.answerDue {
                            Text("LoopFollow waits for the sensor's answer until \(due.formatted(date: .omitted, time: .shortened)).")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section("Warnings when sent") {
                        if record.flags.isEmpty {
                            Text("None: glucose was steady.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(record.flags) { flag in
                                CGMCalibrationFlagRow(flag: flag)
                                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                            }
                        }
                    }
                    Section("History") {
                        ForEach(Array(record.events.enumerated()), id: \.offset) { _, event in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: event.status.symbol)
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(CGMCalibrationMarker.badgeColor(event.status)))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.status.label)
                                        .font(.subheadline.weight(.semibold))
                                    Text(Self.time(event.at) + (event.local ? " · LoopFollow" : " · Trio"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let reason = event.reason {
                                        Text(Self.sentence(reason))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Text("This calibration is no longer kept.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("CGM Calibration")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ record: CGMCalibrationRecord) -> some View {
        HStack(spacing: 14) {
            CGMCalibrationMarker(status: record.status, size: 34)
                .padding(6)
            VStack(alignment: .leading, spacing: 2) {
                Text(CGMCalibrationText.glucose(record.glucose, mmol: mmol))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Text(record.status.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CGMCalibrationMarker.badgeColor(record.status))
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    /// "Today 6:10:24 PM", or with its date on another day.
    private static func time(_ date: Date) -> String {
        let clock = date.formatted(date: .omitted, time: .standard)
        if Calendar.current.isDateInToday(date) { return "Today \(clock)" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday \(clock)" }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    /// A reason as a sentence: a capital first letter and a final period.
    static func sentence(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { return text }
        text = first.uppercased() + text.dropFirst()
        if !text.hasSuffix(".") { text += "." }
        return text
    }
}
