// LoopFollow
// PagerView.swift

import SwiftUI
import WatchKit

/// Fork: the Pager page, left of the main graph. The buttons set on the iPhone under Settings →
/// Pager sit in a vertical carousel: dragging or turning the Crown rolls them past, the one in the
/// middle large and the others turning away above and below it. Holding the middle one for the set
/// time pages its person, or everyone, with a ring filling around it and a tap on the wrist each
/// second; letting go sooner, or starting to drag, sends nothing.
struct PagerView: View {
    @ObservedObject private var pager = WatchPager.shared
    /// The target of the button in the middle.
    @State private var selection: String?
    @State private var holdStart: Date?
    @State private var phase: Phase = .ready
    @State private var holdTask: Task<Void, Never>?

    private enum Phase: Equatable {
        case ready
        case sending
        case sent
        case failed(String)
    }

    private var buttons: [PagerButton] { pager.settings.buttons }

    private var current: PagerButton? {
        buttons.first { $0.target == selection } ?? buttons.first
    }

    private var hold: Int { pager.settings.hold }

    /// A button's size: about three quarters of the screen's width.
    private static let chipSize: CGSize = {
        let width = min(150, WKInterfaceDevice.current().screenBounds.width - 50)
        return CGSize(width: width, height: (width / 1.15).rounded())
    }()

    var body: some View {
        Group {
            if buttons.isEmpty {
                Text("Add Pager buttons on your iPhone, under Settings → Pager.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            } else {
                VStack(spacing: 2) {
                    carousel
                    Text(current.map(note) ?? "")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
            }
        }
        .onAppear {
            pager.refresh()
            phase = .ready
            selection = buttons.indices.contains(pager.startIndex) ? buttons[pager.startIndex].target : nil
        }
        .onChange(of: pager.reply) { _, _ in
            guard holdStart == nil, phase != .sending, buttons.indices.contains(pager.startIndex) else { return }
            withAnimation { selection = buttons[pager.startIndex].target }
        }
        .onChange(of: buttons) { _, _ in
            if !buttons.contains(where: { $0.target == selection }) { selection = buttons.first?.target }
        }
        .onChange(of: selection) { _, _ in
            endHold()
            if phase != .sending { phase = .ready }
        }
    }

    // MARK: - The carousel

    private var carousel: some View {
        GeometryReader { geometry in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(buttons) { button in
                        chip(button)
                            .id(button.target)
                            .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                content
                                    .scaleEffect(1 - 0.2 * abs(phase.value))
                                    .opacity(1 - 0.55 * abs(phase.value))
                                    .rotation3DEffect(.degrees(-35 * phase.value), axis: (x: 1, y: 0, z: 0),
                                                      perspective: 0.5)
                            }
                    }
                }
                .frame(maxWidth: .infinity)
                .scrollTargetLayout()
            }
            // The first and last buttons can come to the middle too.
            .contentMargins(.vertical, max((geometry.size.height - Self.chipSize.height) / 2, 0), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $selection, anchor: .center)
        }
    }

    /// One button. The one in the middle pages when held; tapping another brings it to the middle.
    private func chip(_ button: PagerButton) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent { withAnimation { selection = button.target } }
        } label: {
            face(button, isCurrent: isCurrent)
                .padding(6)
                .overlay { if isCurrent { ring } }
        }
        .buttonStyle(PressReporting { pressed in
            guard isCurrent else { return }
            pressed ? startHold(button) : endHold()
        })
        .frame(width: Self.chipSize.width + 12, height: Self.chipSize.height + 12)
    }

    /// The button: what it pages, or the hold's countdown, or how the page went.
    private func face(_ button: PagerButton, isCurrent: Bool) -> some View {
        let failed: Bool = if isCurrent, case .failed = phase { true } else { false }
        let fill = failed ? Color(white: 0.33) : Color(pagerHex: button.color)
        let ink: Color = !failed && PagerColors.isLight(button.color) ? Color(red: 0.1, green: 0.08, blue: 0) : .white
        let pressed = isCurrent && (holdStart != nil || phase == .sending)

        return ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [fill, fill.opacity(0.82)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0)], startPoint: .top,
                                     endPoint: .center))
                .blendMode(.plusLighter)
                .opacity(failed ? 0.3 : 1)

            label(button, isCurrent: isCurrent, ink: ink)
                .foregroundStyle(ink)
        }
        .frame(width: Self.chipSize.width, height: Self.chipSize.height)
        .scaleEffect(pressed ? 0.95 : 1)
        .brightness(pressed ? -0.08 : 0)
        .animation(.easeOut(duration: 0.15), value: pressed)
    }

    @ViewBuilder
    private func label(_ button: PagerButton, isCurrent: Bool, ink: Color) -> some View {
        if isCurrent, let holdStart {
            TimelineView(.periodic(from: holdStart, by: 0.1)) { context in
                let left = max(Double(hold) - context.date.timeIntervalSince(holdStart), 0)
                VStack(spacing: 2) {
                    Text("\(Int(left.rounded(.up)))")
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                    Text("Keep holding")
                        .font(.system(size: 13, weight: .semibold))
                        .opacity(0.8)
                }
            }
        } else if isCurrent, phase == .sending {
            VStack(spacing: 6) {
                ProgressView().tint(ink)
                Text("Sending").font(.system(size: 18, weight: .bold))
            }
        } else if isCurrent, phase == .sent {
            VStack(spacing: 2) {
                Image(systemName: "checkmark").font(.system(size: 28, weight: .bold))
                Text("Paged").font(.system(size: 19, weight: .heavy))
                Text(button.label).font(.system(size: 13, weight: .semibold)).opacity(0.8).lineLimit(1)
            }
        } else if isCurrent, case .failed = phase {
            VStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 24, weight: .semibold))
                Text("Not sent").font(.system(size: 16, weight: .heavy))
                Text("Hold to try again").font(.system(size: 12, weight: .semibold)).opacity(0.8)
            }
        } else {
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

    /// Fills around the middle button while it is held, and stays full while the page goes out.
    @ViewBuilder
    private var ring: some View {
        let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        if let holdStart {
            TimelineView(.animation) { context in
                let progress = min(context.date.timeIntervalSince(holdStart) / Double(hold), 1)
                ZStack {
                    shape.stroke(.white.opacity(0.16), lineWidth: 4)
                    shape.trim(from: 0, to: progress).stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
        } else if phase == .sending || phase == .sent {
            shape.stroke(.white, lineWidth: 4)
        }
    }

    private func note(for button: PagerButton) -> String {
        if case let .failed(why) = phase { return why }
        if let reply = pager.reply, !button.pagesEveryone, button.target == reply.from {
            return "\(button.label) paged \(Self.time(reply.at))"
        }
        if let last = pager.lastPages[button.target] { return "Last page \(Self.time(last))" }
        return "Hold \(hold) s to page"
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: - Holding

    /// The hold begins: a tap on the wrist each second, and the page once it has lasted.
    private func startHold(_ button: PagerButton) {
        guard holdStart == nil, phase != .sending else { return }
        phase = .ready
        let start = Date()
        holdStart = start
        WKInterfaceDevice.current().play(.click)
        let seconds = hold
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            for second in 1 ... seconds {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, holdStart == start else { return }
                if second < seconds { WKInterfaceDevice.current().play(.click) }
            }
            send(button)
        }
    }

    /// Let go, or the carousel moved: the countdown stops and nothing is sent.
    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
    }

    private func send(_ button: PagerButton) {
        holdTask = nil
        holdStart = nil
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

/// A button that reports when it is pressed and let go. Inside the carousel a press ends as soon as
/// a drag begins, so dragging a button moves the carousel instead of holding it.
private struct PressReporting: ButtonStyle {
    let onPress: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        PressObserver(configuration: configuration, onPress: onPress)
    }

    private struct PressObserver: View {
        let configuration: ButtonStyleConfiguration
        let onPress: (Bool) -> Void

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .onChange(of: configuration.isPressed) { _, pressed in onPress(pressed) }
        }
    }
}
