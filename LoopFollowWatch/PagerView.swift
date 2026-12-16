// LoopFollow
// PagerView.swift

import SwiftUI
import WatchKit

/// Fork: the Pager page, left of the main graph. One big button at a time, set on the iPhone
/// under Settings → Pager; swiping up or down goes through them. Holding a button for the set
/// time pages its person, or everyone, with a ring filling around it and a tap on the wrist
/// each second; letting go sooner sends nothing.
struct PagerView: View {
    @ObservedObject private var pager = WatchPager.shared
    @State private var index = 0
    @State private var holdStart: Date?
    @State private var phase: Phase = .ready
    @State private var ticks: Task<Void, Never>?

    private enum Phase: Equatable {
        case ready
        case sending
        case sent
        case failed(String)
    }

    private var buttons: [PagerButton] { pager.settings.buttons }

    private var current: PagerButton? {
        buttons.indices.contains(index) ? buttons[index] : buttons.first
    }

    private var hold: Double { Double(pager.settings.hold) }

    var body: some View {
        NavigationStack {
            Group {
                if let button = current {
                    page(button)
                } else {
                    Text("Add Pager buttons on your iPhone, under Settings → Pager.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .navigationTitle("Pager")
        }
        .tint(current.map { Color(pagerHex: $0.color) } ?? .yellow)
        .onAppear {
            pager.refresh()
            index = pager.startIndex
            phase = .ready
        }
        .onChange(of: pager.reply) { _, _ in
            if holdStart == nil, phase != .sending { index = pager.startIndex }
        }
        .onChange(of: buttons) { _, _ in
            if !buttons.indices.contains(index) { index = 0 }
        }
    }

    // MARK: - The page

    private func page(_ button: PagerButton) -> some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)
            face(button)
                .padding(6)
                .overlay { ring }
                .frame(maxWidth: 162)
                .padding(.horizontal, 14)
                .id(button.target)
                .transition(.opacity)
                .onLongPressGesture(minimumDuration: hold, maximumDistance: 14) {
                    send(button)
                } onPressingChanged: { pressing in
                    pressing ? startHold() : endHold()
                }
            Text(note(for: button))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .trailing) { dots }
        .contentShape(Rectangle())
        .simultaneousGesture(swipe)
    }

    /// The button: what it pages, or the hold's countdown, or how the page went.
    private func face(_ button: PagerButton) -> some View {
        let failed: Bool = if case .failed = phase { true } else { false }
        let fill = failed ? Color(white: 0.33) : Color(pagerHex: button.color)
        let ink: Color = !failed && PagerColors.isLight(button.color) ? Color(red: 0.1, green: 0.08, blue: 0) : .white
        let pressed = holdStart != nil || phase == .sending

        return ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [fill, fill.opacity(0.82)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0)], startPoint: .top,
                                     endPoint: .center))
                .blendMode(.plusLighter)
                .opacity(failed ? 0.3 : 1)

            label(button, ink: ink)
                .foregroundStyle(ink)
        }
        .aspectRatio(1.15, contentMode: .fit)
        .scaleEffect(pressed ? 0.95 : 1)
        .brightness(pressed ? -0.08 : 0)
        .animation(.easeOut(duration: 0.15), value: pressed)
    }

    @ViewBuilder
    private func label(_ button: PagerButton, ink: Color) -> some View {
        if let holdStart {
            TimelineView(.periodic(from: holdStart, by: 0.1)) { context in
                let left = max(hold - context.date.timeIntervalSince(holdStart), 0)
                VStack(spacing: 2) {
                    Text("\(Int(left.rounded(.up)))")
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                    Text("Keep holding")
                        .font(.system(size: 13, weight: .semibold))
                        .opacity(0.8)
                }
            }
        } else {
            switch phase {
            case .sending:
                VStack(spacing: 6) {
                    ProgressView().tint(ink)
                    Text("Sending").font(.system(size: 18, weight: .bold))
                }
            case .sent:
                VStack(spacing: 2) {
                    Image(systemName: "checkmark").font(.system(size: 28, weight: .bold))
                    Text("Paged").font(.system(size: 19, weight: .heavy))
                    Text(button.label).font(.system(size: 13, weight: .semibold)).opacity(0.8).lineLimit(1)
                }
            case .failed:
                VStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 24, weight: .semibold))
                    Text("Not sent").font(.system(size: 16, weight: .heavy))
                    Text("Hold to try again").font(.system(size: 12, weight: .semibold)).opacity(0.8)
                }
            case .ready:
                VStack(spacing: 2) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 28, weight: .bold))
                    Text("PAGE").font(.system(size: 24, weight: .heavy)).tracking(1.2)
                    Text(button.label)
                        .font(.system(size: 13, weight: .semibold))
                        .opacity(0.8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 8)
            }
        }
    }

    /// Fills around the button while it is held, and stays full once the page is sent.
    @ViewBuilder
    private var ring: some View {
        let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        if let holdStart {
            TimelineView(.animation) { context in
                let progress = min(context.date.timeIntervalSince(holdStart) / hold, 1)
                ZStack {
                    shape.stroke(.white.opacity(0.16), lineWidth: 4)
                    shape.trim(from: 0, to: progress).stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
        } else if phase == .sending || phase == .sent {
            shape.stroke(.white, lineWidth: 4)
        }
    }

    /// Which button of how many, by the Crown, when there are more than one.
    @ViewBuilder
    private var dots: some View {
        if buttons.count > 1 {
            VStack(spacing: 4) {
                ForEach(buttons.indices, id: \.self) { i in
                    Circle()
                        .fill(i == index ? Color.white : Color.white.opacity(0.35))
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.trailing, 2)
        }
    }

    private func note(for button: PagerButton) -> String {
        if case let .failed(why) = phase { return why }
        if let reply = pager.reply, !button.pagesEveryone, button.target == reply.from {
            return "\(button.label) paged \(Self.time(reply.at))"
        }
        if let last = pager.lastPages[button.target] { return "Last page \(Self.time(last))" }
        return "Hold \(pager.settings.hold) s to page"
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: - Gestures

    /// Up or down to the next or previous button, round and round.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                let dy = value.translation.height
                guard buttons.count > 1, holdStart == nil, phase != .sending,
                      abs(dy) > 24, abs(dy) > abs(value.translation.width) * 1.3
                else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    index = (index + (dy < 0 ? 1 : -1) + buttons.count) % buttons.count
                    phase = .ready
                }
                WKInterfaceDevice.current().play(dy < 0 ? .directionUp : .directionDown)
            }
    }

    private func startHold() {
        guard holdStart == nil, phase != .sending else { return }
        phase = .ready
        holdStart = Date()
        WKInterfaceDevice.current().play(.click)
        let seconds = pager.settings.hold
        ticks?.cancel()
        ticks = Task { @MainActor in
            for _ in 1 ..< max(seconds, 1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, holdStart != nil else { return }
                WKInterfaceDevice.current().play(.click)
            }
        }
    }

    /// Let go, or the hold is done: the countdown stops.
    private func endHold() {
        ticks?.cancel()
        ticks = nil
        holdStart = nil
    }

    private func send(_ button: PagerButton) {
        endHold()
        phase = .sending
        Task { @MainActor in
            switch await pager.page(button) {
            case .sent:
                WKInterfaceDevice.current().play(.success)
                phase = .sent
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if phase == .sent { phase = .ready }
            case let .failed(why):
                WKInterfaceDevice.current().play(.failure)
                phase = .failed(why)
            }
        }
    }
}
