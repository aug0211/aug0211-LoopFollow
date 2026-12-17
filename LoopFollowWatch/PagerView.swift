// LoopFollow
// PagerView.swift

import SwiftUI
import WatchKit

/// Fork: the Pager page, left of the main graph, laid out as Walkie-Talkie's. The buttons set on the
/// iPhone under Settings → Pager sit in a vertical carousel, one at a time: dragging or turning the
/// Crown rolls the next one in. A tap on the button pages its person, or everyone. Holding it for the
/// set time, with a ring filling around it and a tap on the wrist each second, starts a voice
/// message, the button turning red; letting go sends it with the page. Letting go sooner is a tap;
/// starting to drag sends nothing. The message button, in the bottom corner, pages with a Quick
/// Message, or one said or typed.
struct PagerView: View {
    @ObservedObject private var pager = WatchPager.shared
    /// The target of the button in the middle.
    @State private var selection: String?
    /// The middle button is pressed, not yet recording.
    @State private var holdStart: Date?
    /// A voice message is being recorded.
    @State private var recordStart: Date?
    /// The press became a voice message, so letting go sends that rather than a page.
    @State private var pressRecorded = false
    @State private var phase: Phase = .ready
    @State private var holdTask: Task<Void, Never>?
    /// The Quick Messages are showing.
    @State private var showMessages = false

    /// How long a message that came in shows under its sender's button, until it is answered.
    private static let messageShown: TimeInterval = 10 * 60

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

    /// The round button, sized as Walkie-Talkie's: 113.5 pt across on a 205 pt wide screen.
    private static let diameter: CGFloat = (WKInterfaceDevice.current().screenBounds.width * 0.554).rounded()

    /// Where Walkie-Talkie puts the name, measured on a 205 x 251 pt Ultra: its right edge under the
    /// time's, 17 pt in from the screen's edge, and its baseline 52.75 pt down, just under the time.
    private static let nameRightInset: CGFloat = 17 / 205
    private static let nameBaseline: CGFloat = 52.75 / 251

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
                // Laid out on the screen as Walkie-Talkie's: the button in the screen's middle and the
                // name under the time, measured from the screen's edges, wherever the page starts.
                GeometryReader { page in
                    let frame = page.frame(in: .global)
                    let screen = WKInterfaceDevice.current().screenBounds
                    carousel(height: page.size.height, lift: screen.midY - frame.midY)
                        .overlay(alignment: .trailing) {
                            dots.allowsHitTesting(false)
                        }
                        .overlay(alignment: .topTrailing) {
                            Text(current.map(name) ?? "")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(Color(pagerHex: PagerColors.shades(current?.color ?? PagerColors.yellow).name))
                                .lineLimit(1)
                                .alignmentGuide(.top) { $0[.firstTextBaseline] }
                                .offset(x: -page.size.width * Self.nameRightInset,
                                        y: screen.height * Self.nameBaseline - frame.minY)
                                .allowsHitTesting(false)
                        }
                        .overlay(alignment: .bottom) {
                            footer
                                .padding(.bottom, max(frame.maxY - screen.maxY, 0) + 18)
                        }
                        .overlay(alignment: .bottomLeading) {
                            if holdStart == nil, recordStart == nil {
                                messageButton
                                    .padding(.leading, 14)
                                    .padding(.bottom, max(frame.maxY - screen.maxY, 0) + 8)
                            }
                        }
                }
                .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showMessages) {
            PagerMessagesSheet(to: current.map(name) ?? "", messages: pager.settings.messages) { text in
                showMessages = false
                if let current { send(current, text: text) }
            }
        }
        .onAppear {
            pager.refresh()
            phase = .ready
            selection = buttons.indices.contains(pager.startIndex) ? buttons[pager.startIndex].target : nil
            showFocus()
            // Asks for the microphone the first time Pager shows, rather than in the middle of a hold.
            Task { _ = await PagerVoiceRecorder.shared.microphoneAllowed() }
        }
        .onDisappear {
            endHold()
        }
        .onChange(of: pager.reply) { _, _ in
            guard holdStart == nil, recordStart == nil, phase != .sending,
                  buttons.indices.contains(pager.startIndex) else { return }
            withAnimation { selection = buttons[pager.startIndex].target }
        }
        .onChange(of: pager.focus) { _, _ in
            showFocus()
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

    /// The buttons, one a page of `height`, each moved down by `lift` to sit in the screen's middle.
    private func carousel(height: CGFloat, lift: CGFloat) -> some View {
        let d = Self.diameter
        return ScrollView(.vertical, showsIndicators: false) {
            // One button a page, so only one shows at a time.
            VStack(spacing: 0) {
                ForEach(buttons) { button in
                    chip(button, d: d)
                        .offset(y: lift)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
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
        // A voice message holds still.
        .scrollDisabled(recordStart != nil)
    }

    /// One button. The one in the middle pages when tapped and records when held; tapping another
    /// brings it to the middle.
    private func chip(_ button: PagerButton, d: CGFloat) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent {
                withAnimation { selection = button.target }
            } else if !pressRecorded, phase != .sending {
                send(button)
            }
        } label: {
            face(button, isCurrent: isCurrent, d: d)
                .padding(Self.ringRoom)
                .overlay { if isCurrent { ring } }
        }
        .buttonStyle(PressReporting { pressed in
            guard isCurrent else { return }
            pressed ? pressBegan(button) : pressEnded(button)
        })
        .frame(width: d + 2 * Self.ringRoom, height: d + 2 * Self.ringRoom)
    }

    /// The round button: a walkie-talkie, or the voice message's time, or how the page went, in the
    /// middle, and what to do curved along the top and the bottom.
    private func face(_ button: PagerButton, isCurrent: Bool, d: CGFloat) -> some View {
        let failed: Bool = if isCurrent, case .failed = phase { true } else { false }
        let recording = isCurrent && recordStart != nil
        let pressed = isCurrent && (holdStart != nil || phase == .sending)

        return PagerFace(hex: button.color, diameter: d, top: top(isCurrent: isCurrent),
                         curve: curve(isCurrent: isCurrent), failed: failed, recording: recording) { ink in
            middle(isCurrent: isCurrent, ink: ink, d: d)
        }
        .scaleEffect(pressed || recording ? 0.95 : 1)
        .brightness(pressed ? -0.08 : 0)
        .animation(.easeOut(duration: 0.15), value: pressed || recording)
    }

    /// What the top of the button says.
    private func top(isCurrent: Bool) -> String {
        guard isCurrent else { return "HOLD FOR VOICE" }
        if recordStart != nil { return "RECORDING" }
        return phase == .ready ? "HOLD FOR VOICE" : ""
    }

    /// What the bottom of the button says.
    private func curve(isCurrent: Bool) -> String {
        guard isCurrent else { return "TAP TO PAGE" }
        if recordStart != nil { return "LET GO TO SEND" }
        switch phase {
        case .ready: return "TAP TO PAGE"
        case .sending: return "SENDING"
        case .sent: return "PAGED"
        case .failed: return "TAP TO RETRY"
        }
    }

    @ViewBuilder
    private func middle(isCurrent: Bool, ink: Color, d: CGFloat) -> some View {
        if isCurrent, let recordStart {
            TimelineView(.periodic(from: recordStart, by: 0.5)) { context in
                let seconds = Int(min(context.date.timeIntervalSince(recordStart), PagerVoiceRecorder.longest))
                VStack(spacing: d * 0.015) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: d * 0.2, weight: .semibold))
                    Text(String(format: "0:%02d", seconds))
                        .font(.system(size: d * 0.12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
        } else if isCurrent, phase == .sending {
            ProgressView().tint(ink)
        } else if isCurrent, phase == .sent {
            Image(systemName: "checkmark").font(.system(size: d * 0.28, weight: .heavy))
        } else if isCurrent, case .failed = phase {
            Image(systemName: "exclamationmark.triangle").font(.system(size: d * 0.26, weight: .semibold))
        } else {
            PagerWalkieTalkie(d: d)
        }
    }

    /// Fills around the middle button while it is held toward a voice message, then again over the
    /// longest a message can be while it records, and stays full while the page goes out.
    @ViewBuilder
    private var ring: some View {
        if let recordStart {
            progressRing(from: recordStart, over: PagerVoiceRecorder.longest)
        } else if let holdStart {
            progressRing(from: holdStart, over: Double(hold))
        } else if phase == .sending || phase == .sent {
            Circle().stroke(.white, lineWidth: 4).padding(2)
        }
    }

    private func progressRing(from start: Date, over seconds: TimeInterval) -> some View {
        TimelineView(.animation) { context in
            let progress = min(context.date.timeIntervalSince(start) / seconds, 1)
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                Circle().trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(2)
        }
    }

    /// Under the button: why a page did not go out, or, on the sender's button, a voice message not
    /// yet played, for five minutes after its page, else the message their page brought, until it is
    /// answered.
    @ViewBuilder
    private var footer: some View {
        if case let .failed(why) = phase {
            Text(why)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 48)
                .allowsHitTesting(false)
        } else if recordStart == nil, let current {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                if let page = pager.lastVoice, voiceButton(for: page)?.target == current.target,
                   PagerVoiceFiles.playable(page)
                {
                    Button {
                        pager.playVoice(page)
                    } label: {
                        Label("\(pager.settings.label(for: page.from) ?? page.fromName), \(page.voice?.seconds ?? 1)s",
                              systemImage: "play.fill")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                } else if let page = pager.reply, let text = page.text,
                          voiceButton(for: page)?.target == current.target,
                          context.date.timeIntervalSince(page.at) < Self.messageShown
                {
                    Text("“\(text)”")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 48)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// The message button: the Quick Messages, and Say or Type….
    private var messageButton: some View {
        Button {
            showMessages = true
        } label: {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.17)))
        }
        .buttonStyle(.plain)
        .disabled(phase == .sending)
        .accessibilityLabel("Send a message")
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

    /// The button a voice message shows on: the one that pages its sender, else the one that pages
    /// everyone.
    private func voiceButton(for page: PagePayload) -> PagerButton? {
        buttons.first { !$0.pagesEveryone && $0.pages(page.from) } ?? buttons.first { $0.pagesEveryone }
    }

    /// Moves to the button for the person whose voice message is playing, so holding it answers
    /// them, unless a hold or a page is under way.
    private func showFocus() {
        guard let person = pager.focus else { return }
        pager.focus = nil
        guard holdStart == nil, recordStart == nil, phase != .sending,
              let button = buttons.first(where: { !$0.pagesEveryone && $0.pages(person) })
        else { return }
        withAnimation { selection = button.target }
    }

    /// The button's name, without spaces typed around it.
    private func name(_ button: PagerButton) -> String {
        button.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Holding

    /// The press begins: a tap on the wrist each second, and a voice message once it has lasted.
    private func pressBegan(_ button: PagerButton) {
        guard holdStart == nil, recordStart == nil, phase != .sending else { return }
        pressRecorded = false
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
            startRecording(button)
        }
    }

    /// Let go: a voice message being recorded goes out; sooner, the button's tap pages.
    private func pressEnded(_ button: PagerButton) {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        if recordStart != nil { finishRecording(button) }
    }

    /// Held long enough: the voice message starts, the button turning red, for at most 30 seconds.
    private func startRecording(_ button: PagerButton) {
        holdTask = nil
        holdStart = nil
        pressRecorded = true
        guard PagerVoiceRecorder.shared.microphoneGranted else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("Allow the microphone for LoopFollow in the watch's Settings")
            return
        }
        guard PagerVoiceRecorder.shared.start() else {
            WKInterfaceDevice.current().play(.failure)
            phase = .failed("The microphone is not available")
            return
        }
        let start = Date()
        recordStart = start
        WKInterfaceDevice.current().play(.start)
        holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerVoiceRecorder.longest * 1_000_000_000))
            guard !Task.isCancelled, recordStart == start else { return }
            finishRecording(button)
        }
    }

    /// The voice message ends and goes out with the page.
    private func finishRecording(_ button: PagerButton) {
        holdTask?.cancel()
        holdTask = nil
        recordStart = nil
        WKInterfaceDevice.current().play(.stop)
        guard let voice = PagerVoiceRecorder.shared.finish() else {
            phase = .failed("Too short to send")
            return
        }
        send(button, voice: voice)
    }

    /// The carousel moved or Pager closed: the hold stops, and a voice message is dropped unsent.
    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        if recordStart != nil {
            PagerVoiceRecorder.shared.cancel()
            recordStart = nil
        }
    }

    private func send(_ button: PagerButton, voice: (clip: Data, ms: Int)? = nil, text: String? = nil) {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        phase = .sending
        Task { @MainActor in
            switch await pager.page(button, voice: voice, text: text) {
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

/// Fork: the message button's list: the Quick Messages, in the order set on the iPhone, then Say or
/// Type…, for the watch's dictation, Scribble or keyboard. Picking one pages with it at once.
private struct PagerMessagesSheet: View {
    /// Whom the page goes to: the button's name.
    let to: String
    let messages: [String]
    let send: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                    Button {
                        send(message)
                    } label: {
                        Text(message)
                            .font(.body.weight(.medium))
                            .lineLimit(3)
                    }
                }
                TextFieldLink(prompt: Text("Message")) {
                    Label("Say or Type…", systemImage: "mic.fill")
                        .foregroundStyle(.secondary)
                } onSubmit: { typed in
                    let text = PagerText.clean(typed)
                    if !text.isEmpty { send(text) }
                }
            }
            .navigationTitle(to.isEmpty ? "Message" : "To \(to)")
        }
    }
}
