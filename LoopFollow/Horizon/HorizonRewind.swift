// LoopFollow
// HorizonRewind.swift

import SwiftUI
import UIKit

/// Looking back on the Horizon Home: hold on the tunnel, then slide. The time under the finger
/// is where the tunnel stands, and the reading and the information rows show that time, from
/// the same source the Classic graph's scrubbing uses. Lifting the finger returns to now.
@MainActor
final class HorizonRewind: ObservableObject {
    /// The time shown, on the readings' five-minute grid; nil when live.
    @Published private(set) var date: Date?
    /// The right edge of the strip the finger slides along.
    @Published private(set) var windowEnd = Date()
    /// The hold has taken: the finger now moves through time.
    @Published private(set) var isHeld = false

    /// The time the strip spans.
    static let span: TimeInterval = 3 * 3600
    /// The strip's distance from the scene's sides.
    static let inset: CGFloat = 12
    static let holdDelay: TimeInterval = 0.25
    /// A finger this near a side slides the strip further that way.
    private static let edge: CGFloat = 30

    private var touching = false
    private var gaveUp = false
    private var lastX: CGFloat = 0
    private var width: CGFloat = 1
    private var holdTask: Task<Void, Never>?
    private var edgeTask: Task<Void, Never>?
    private weak var model: BGChartModel?
    private let haptic = UISelectionFeedbackGenerator()

    /// A touch on the scene, at `x` across its `width`, having moved `moved` since it began.
    func touch(x: CGFloat, moved: CGSize, width: CGFloat, model: BGChartModel) {
        self.model = model
        self.width = max(width, 1)
        lastX = x
        if isHeld {
            select()
            return
        }
        if gaveUp { return }
        if !touching {
            touching = true
            holdTask?.cancel()
            holdTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(HorizonRewind.holdDelay * 1_000_000_000))
                guard let self, !Task.isCancelled, self.touching, !self.gaveUp, !self.isHeld else { return }
                self.latch()
            }
            return
        }
        // A touch that moves before the hold takes is a scroll or a swipe.
        if abs(moved.width) > 10 || abs(moved.height) > 10 {
            gaveUp = true
            holdTask?.cancel()
        }
    }

    /// The finger lifted, or the touch was taken away.
    func end() {
        holdTask?.cancel()
        holdTask = nil
        edgeTask?.cancel()
        edgeTask = nil
        touching = false
        gaveUp = false
        if isHeld { isHeld = false }
        if date != nil {
            date = nil
            RetroSelection.shared.select(nil)
        }
    }

    /// One step along the readings' grid without a touch, for VoiceOver: back with -1, forward
    /// with 1. It stays until `end()`.
    func step(_ direction: Int, model: BGChartModel) {
        self.model = model
        guard let newest = model.scrubSlots.readingDates.last, let first = model.scrubSlots.readingDates.first else { return }
        let from = date ?? newest
        let wanted = from.addingTimeInterval(Double(direction) * BGChartScrubSlots.cadence)
        if wanted < first { return }
        if wanted >= newest {
            end()
            return
        }
        let picked = model.scrubSlots.slot(containing: wanted).date
        date = picked
        RetroSelection.shared.select(picked)
    }

    private func latch() {
        guard let model, !model.scrubSlots.readingDates.isEmpty else { return }
        windowEnd = Date()
        isHeld = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        haptic.prepare()
        select()
        edgeTask?.cancel()
        edgeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard let self, self.isHeld else { return }
                self.slideWindow()
            }
        }
    }

    /// The time under the finger, on the strip between the insets.
    static func time(x: CGFloat, width: CGFloat, windowEnd: Date) -> Date {
        let usable = max(width - 2 * inset, 1)
        let fraction = min(max((x - inset) / usable, 0), 1)
        return windowEnd.addingTimeInterval(-span * (1 - Double(fraction)))
    }

    private func select() {
        guard let model, let newest = model.scrubSlots.readingDates.last else { return }
        let wanted = min(HorizonRewind.time(x: lastX, width: width, windowEnd: windowEnd), newest)
        let picked = model.scrubSlots.slot(containing: wanted).date
        if picked != date {
            date = picked
            haptic.selectionChanged()
            haptic.prepare()
            RetroSelection.shared.select(picked)
        }
    }

    /// Held near a side, the strip slides: back as far as the readings go, forward to now.
    private func slideWindow() {
        guard let model, let first = model.scrubSlots.readingDates.first else { return }
        let step = BGChartScrubSlots.cadence
        if lastX < HorizonRewind.edge {
            let earliestEnd = first.addingTimeInterval(HorizonRewind.span)
            if windowEnd > earliestEnd {
                windowEnd = max(windowEnd.addingTimeInterval(-step), earliestEnd)
                select()
            }
        } else if lastX > width - HorizonRewind.edge {
            let now = Date()
            if windowEnd < now {
                windowEnd = min(windowEnd.addingTimeInterval(step), now)
                select()
            }
        }
    }
}

/// The strip the finger slides along while looking back: three hours of readings with the time
/// looked at marked, and what the lines in the tunnel are while it stands in the past.
struct HorizonRewindStrip: View {
    @ObservedObject var rewind: HorizonRewind
    let model: BGChartModel
    let palette: HorizonPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("REWIND · " + (rewind.date.map { HorizonFormat.clock($0) } ?? ""))
                    .foregroundColor(palette.text)
                Spacer(minLength: 4)
                Text("ROAD: THE LOOP'S PATH THEN · WHITE: WHAT HAPPENED")
                    .foregroundColor(palette.dim)
            }
            .font(HorizonFont.mono(8.5, .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 5)
            HorizonRearView(
                model: model,
                palette: palette,
                minutes: HorizonRewind.span / 60,
                end: rewind.windowEnd,
                selected: rewind.date,
                hourMarks: true
            )
            .frame(height: 60)
        }
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.ground.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.rule, lineWidth: 1))
        .padding(.horizontal, HorizonRewind.inset)
        .accessibilityHidden(true)
    }
}
