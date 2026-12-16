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

    /// The round button's largest diameter: about two thirds of the screen's width.
    private static let maxDiameter: CGFloat = min(136, (WKInterfaceDevice.current().screenBounds.width * 0.66).rounded())

    /// Room above and below the button for the name and the note, which sit over the carousel.
    private static let textRoom: CGFloat = 20

    /// How far the name rises toward the time, and the note sinks toward the page dots.
    private static let textNudge: CGFloat = 8

    /// The round button as large as the page's height leaves room for, between the name and the note.
    private static func diameter(forHeight height: CGFloat) -> CGFloat {
        min(maxDiameter, max((height - 2 * textRoom - 2 * ringRoom).rounded(.down), 64))
    }

    /// Room around the button for the ring that fills while it is held.
    private static let ringRoom: CGFloat = 8

    var body: some View {
        Group {
            if buttons.isEmpty {
                Text("Add Pager buttons on your iPhone, under Settings → Pager.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            } else {
                // The carousel takes the whole page, the buttons rolling past under the name and
                // the note rather than being cut off between them.
                carousel
                    .overlay(alignment: .trailing) { dots }
                    .overlay {
                        VStack(spacing: 0) {
                            // The person the middle button pages, in its color, under the time.
                            Text(current.map(name) ?? "")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(current.map { Color(pagerHex: $0.color) } ?? .yellow)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.trailing, 6)
                                .offset(y: -Self.textNudge)
                            Spacer(minLength: 0)
                            Text(current.map(note) ?? "")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 8)
                                .offset(y: Self.textNudge)
                        }
                        .allowsHitTesting(false)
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
            let d = Self.diameter(forHeight: geometry.size.height)
            ScrollView(.vertical, showsIndicators: false) {
                // One button a page, so only one shows at a time.
                VStack(spacing: 0) {
                    ForEach(buttons) { button in
                        chip(button, d: d)
                            .frame(maxWidth: .infinity)
                            .frame(height: geometry.size.height)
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
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selection, anchor: .center)
        }
    }

    /// One button. The one in the middle pages when held; tapping another brings it to the middle.
    private func chip(_ button: PagerButton, d: CGFloat) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent { withAnimation { selection = button.target } }
        } label: {
            face(button, isCurrent: isCurrent, d: d)
                .padding(Self.ringRoom)
                .overlay { if isCurrent { ring } }
        }
        .buttonStyle(PressReporting { pressed in
            guard isCurrent else { return }
            pressed ? startHold(button) : endHold()
        })
        .frame(width: d + 2 * Self.ringRoom, height: d + 2 * Self.ringRoom)
    }

    /// The round button: what it pages, or the hold's countdown, or how the page went, in the
    /// middle, and what to do curved along the bottom.
    private func face(_ button: PagerButton, isCurrent: Bool, d: CGFloat) -> some View {
        let failed: Bool = if isCurrent, case .failed = phase { true } else { false }
        let fill = failed ? Color(white: 0.36) : Color(pagerHex: button.color)
        let ink: Color = !failed && PagerColors.isLight(button.color) ? Color(red: 0.1, green: 0.08, blue: 0) : .white
        let pressed = isCurrent && (holdStart != nil || phase == .sending)

        return ZStack {
            Circle().fill(fill)
            // Light from the top left and a little shade below, for depth.
            Circle().fill(RadialGradient(colors: [.white.opacity(0.24), .white.opacity(0)],
                                         center: UnitPoint(x: 0.32, y: 0.26), startRadius: 0, endRadius: d * 0.75))
            Circle().fill(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.14)], startPoint: .center,
                                         endPoint: .bottom))

            middle(button, isCurrent: isCurrent, ink: ink, d: d)
                .foregroundStyle(ink)
                .offset(y: -d * 0.07)
            // The letters' middles sit a little more than half their size in from the edge.
            CurvedLabel(text: curve(isCurrent: isCurrent), radius: d / 2 - labelSize(d) * 0.62 - d * 0.035,
                        size: labelSize(d), tracking: d * 0.004)
                .foregroundStyle(ink)
        }
        .frame(width: d, height: d)
        .scaleEffect(pressed ? 0.95 : 1)
        .brightness(pressed ? -0.08 : 0)
        .animation(.easeOut(duration: 0.15), value: pressed)
    }

    /// What the bottom of the button says.
    private func curve(isCurrent: Bool) -> String {
        guard isCurrent else { return "HOLD TO PAGE" }
        if holdStart != nil { return "KEEP HOLDING" }
        switch phase {
        case .ready: return "HOLD TO PAGE"
        case .sending: return "SENDING"
        case .sent: return "PAGED"
        case .failed: return "HOLD TO RETRY"
        }
    }

    @ViewBuilder
    private func middle(_ button: PagerButton, isCurrent: Bool, ink: Color, d: CGFloat) -> some View {
        if isCurrent, let holdStart {
            TimelineView(.periodic(from: holdStart, by: 0.1)) { context in
                let left = max(Double(hold) - context.date.timeIntervalSince(holdStart), 0)
                Text("\(Int(left.rounded(.up)))")
                    .font(.system(size: d * 0.42, weight: .heavy, design: .rounded))
                    .monospacedDigit()
            }
        } else if isCurrent, phase == .sending {
            ProgressView().tint(ink)
        } else if isCurrent, phase == .sent {
            Image(systemName: "checkmark").font(.system(size: d * 0.36, weight: .heavy))
        } else if isCurrent, case .failed = phase {
            Image(systemName: "exclamationmark.triangle").font(.system(size: d * 0.34, weight: .semibold))
        } else {
            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: d * 0.42, weight: .bold))
        }
    }

    /// Fills around the middle button while it is held, and stays full while the page goes out.
    @ViewBuilder
    private var ring: some View {
        if let holdStart {
            TimelineView(.animation) { context in
                let progress = min(context.date.timeIntervalSince(holdStart) / Double(hold), 1)
                ZStack {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                    Circle().trim(from: 0, to: progress)
                        .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(2)
            }
        } else if phase == .sending || phase == .sent {
            Circle().stroke(.white, lineWidth: 4).padding(2)
        }
    }

    /// Which button of how many, by the Crown, when there are more than one.
    @ViewBuilder
    private var dots: some View {
        if buttons.count > 1 {
            VStack(spacing: 4) {
                ForEach(buttons, id: \.target) { button in
                    Circle()
                        .fill(button.target == current?.target ? Color.white : Color.white.opacity(0.35))
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.trailing, 1)
        }
    }

    /// The size of the curved label's letters.
    private func labelSize(_ d: CGFloat) -> CGFloat {
        (d * 0.14).rounded()
    }

    /// The button's name, without spaces typed around it.
    private func name(_ button: PagerButton) -> String {
        button.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func note(for button: PagerButton) -> String {
        if case let .failed(why) = phase { return why }
        if let reply = pager.reply, !button.pagesEveryone, button.target == reply.from {
            return "\(name(button)) paged \(Self.time(reply.at))"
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

/// Text set along the bottom of a circle, reading left to right, each letter upright toward the
/// middle, as on a round badge. Letters are spaced by their usual widths in the system font.
private struct CurvedLabel: View {
    let text: String
    /// From the circle's center to the middle of the letters.
    let radius: CGFloat
    let size: CGFloat
    let tracking: CGFloat

    var body: some View {
        let letters = Array(text)
        // Condensed letters take about 85% of their usual width.
        let widths = letters.map { Self.width(of: $0) * 0.85 * size + tracking }
        let total = widths.reduce(0, +)
        ZStack {
            ForEach(letters.indices, id: \.self) { i in
                // Radians from straight down, to the left for the letters before the middle.
                let angle = (total / 2 - widths[..<i].reduce(0, +) - widths[i] / 2) / radius
                Text(String(letters[i]))
                    .font(.system(size: size, weight: .heavy))
                    .fontWidth(.condensed)
                    .fixedSize()
                    .rotationEffect(.radians(angle))
                    .offset(x: -radius * sin(angle), y: radius * cos(angle))
            }
        }
    }

    /// About how wide each capital, digit and space is in the bold system font, in ems.
    private static func width(of letter: Character) -> CGFloat {
        switch letter {
        case " ": 0.28
        case "I", "1": 0.32
        case "J": 0.52
        case "M": 0.84
        case "W": 0.92
        case "E", "F", "L", "T", "Z": 0.58
        case "O", "Q", "G", "C", "D", "H", "N", "U": 0.72
        default: 0.65
        }
    }
}
