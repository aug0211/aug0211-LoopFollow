// LoopFollow
// PagerView.swift

import SwiftUI
import UserNotifications
import WatchKit

/// Fork: the Pager page, left of the main graph, laid out as Walkie-Talkie's. The buttons set on the
/// iPhone under Settings → Pager sit in a vertical carousel, one at a time: dragging or turning the
/// Crown rolls the next one in. Holding the button 1 second, as its ring fills and taps on the wrist
/// come closer together, then letting go, pages its person, or everyone; a tap alone does nothing,
/// so a page never goes by accident. Holding on to the set time, as a red ring fills and the taps
/// wind up again, starts a voice message, the button turning red; letting go sends it with the page.
/// Starting to drag sends nothing. The message button, in the bottom corner, opens the conversation
/// with the button's person: their pages still open, to mark ✅ Done, this person's own, to cancel,
/// the Quick Messages and Say or Type…, and the last day's pages and replies. A badge on a button
/// counts its person's pages still open.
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
    /// The press lasted long enough to page: when, for the button's words while it is held.
    @State private var armedAt: Date?
    /// Letting go pages: the press lasted long enough, and no voice message began.
    @State private var releaseToPage = false
    /// A tap alone: the button says to hold it, until then.
    @State private var hintUntil: Date?
    /// With VoiceOver, a double tap pages, as holding cannot be done the same way.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var phase: Phase = .ready
    @State private var holdTask: Task<Void, Never>?
    /// The conversation is showing.
    @State private var showMessages = false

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

    /// How long a hold lasts before a voice message records.
    private var voiceAfter: TimeInterval { TimeInterval(pager.settings.hold) }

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
            if let current {
                PagerConversationSheet(button: current, name: name(current)) { text in
                    showMessages = false
                    send(current, text: text)
                }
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

    /// One button. The one in the middle pages when held a second and let go, and records when held
    /// longer; a tap alone says to hold it. Tapping another brings it to the middle.
    private func chip(_ button: PagerButton, d: CGFloat) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent {
                withAnimation { selection = button.target }
            } else if !pressRecorded, phase != .sending {
                if releaseToPage || voiceOver {
                    releaseToPage = false
                    send(button)
                } else {
                    hintHold()
                }
            }
        } label: {
            face(button, isCurrent: isCurrent, d: d)
                .overlay(alignment: .topTrailing) { badge(pager.open(for: button).count, d: d) }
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

    /// How many of the button's person's pages are still open, on the button's edge, up and to the
    /// right, as on an app's icon; nothing for none.
    @ViewBuilder
    private func badge(_ count: Int, d: CGFloat) -> some View {
        if count > 0 {
            let size: CGFloat = 22
            Text(count > 9 ? "9+" : "\(count)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(minWidth: size, minHeight: size)
                .background(Capsule().fill(Color.red))
                .offset(x: size / 2 - d * 0.146, y: d * 0.146 - size / 2)
                .allowsHitTesting(false)
                .accessibilityLabel("\(count) open")
        }
    }

    /// What the top of the button says.
    private func top(isCurrent: Bool) -> String {
        guard isCurrent else { return "HOLD FOR VOICE" }
        if recordStart != nil { return "RECORDING" }
        return phase == .ready ? "HOLD FOR VOICE" : ""
    }

    /// What the bottom of the button says.
    private func curve(isCurrent: Bool) -> String {
        guard isCurrent else { return "HOLD TO PAGE" }
        if recordStart != nil { return "LET GO TO SEND" }
        if holdStart != nil { return armedAt == nil ? "KEEP HOLDING" : "LET GO TO PAGE" }
        if hintUntil != nil { return "HOLD 1 SECOND" }
        switch phase {
        case .ready: return "HOLD TO PAGE"
        case .sending: return "SENDING"
        case .sent: return "PAGED"
        case .failed: return "HOLD TO RETRY"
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

    /// Fills around the middle button while it is held: white over the second to a page, then red
    /// over the rest of the way to a voice message; then over the longest a message can be while it
    /// records; and stays full while the page goes out.
    @ViewBuilder
    private var ring: some View {
        if let recordStart {
            progressRing(from: recordStart, over: PagerVoiceRecorder.longest)
        } else if let holdStart {
            ZStack {
                progressRing(from: holdStart, over: PagerHold.page)
                progressRing(from: holdStart.addingTimeInterval(PagerHold.page),
                             over: max(voiceAfter - PagerHold.page, 0.5), color: .red, track: false)
            }
        } else if phase == .sending || phase == .sent {
            Circle().stroke(.white, lineWidth: 4).padding(2)
        }
    }

    private func progressRing(from start: Date, over seconds: TimeInterval, color: Color = .white,
                              track: Bool = true) -> some View
    {
        TimelineView(.animation) { context in
            let progress = min(max(context.date.timeIntervalSince(start) / seconds, 0), 1)
            ZStack {
                if track { Circle().stroke(.white.opacity(0.16), lineWidth: 4) }
                Circle().trim(from: 0, to: progress)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(2)
        }
    }

    /// Under the button: why a page did not go out, or, on the sender's button, a voice message not
    /// yet played, for five minutes after its page. A page's message shows in the conversation, with
    /// whether it is done, not here, so an old one is never taken for a new one.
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
            TimelineView(.periodic(from: .now, by: 5)) { _ in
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
                }
            }
        }
    }

    /// The message button: the conversation with the button's person.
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
        .accessibilityLabel("Messages")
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

    /// The press begins: taps on the wrist wind up to the page's mark at 1 second, closer and closer
    /// together, then again to the voice message's (`PagerHold`). The watch has one strength of tap,
    /// so the quickening says how near each mark is; the page's mark is a rising double tap.
    private func pressBegan(_ button: PagerButton) {
        guard holdStart == nil, recordStart == nil, phase != .sending else { return }
        pressRecorded = false
        releaseToPage = false
        armedAt = nil
        hintUntil = nil
        phase = .ready
        let start = Date()
        holdStart = start
        holdTask?.cancel()
        let beats = PagerHold.beats(voiceAfter: voiceAfter)
        holdTask = Task { @MainActor in
            for (at, beat) in beats {
                let wait = at - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                guard !Task.isCancelled, holdStart == start else { return }
                switch beat {
                case .tick:
                    WKInterfaceDevice.current().play(.click)
                case .page:
                    armedAt = Date()
                    releaseToPage = true
                    WKInterfaceDevice.current().play(.directionUp)
                case .voice:
                    startRecording(button)
                }
            }
        }
    }

    /// Let go, or a drag began: a voice message being recorded goes out. A press held long enough
    /// pages through the button's action, which only a let-go brings, never a drag.
    private func pressEnded(_ button: PagerButton) {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        armedAt = nil
        if recordStart != nil { finishRecording(button) }
    }

    /// A tap alone: the button says to hold it, for a moment.
    private func hintHold() {
        let until = Date().addingTimeInterval(1.5)
        hintUntil = until
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if hintUntil == until { hintUntil = nil }
        }
    }

    /// Held long enough: the voice message starts, the button turning red, for at most 30 seconds.
    private func startRecording(_ button: PagerButton) {
        holdTask = nil
        holdStart = nil
        armedAt = nil
        releaseToPage = false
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
        armedAt = nil
        releaseToPage = false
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

/// Fork: the message button's conversation with a button's person, or with everyone: their pages
/// still open, each with ✅ Done; this person's own still open, each with Cancel Page; the Quick
/// Messages, in the order set on the iPhone, then Say or Type…, for the watch's dictation, Scribble
/// or keyboard, any of which pages at once; and the last day's pages and replies, each page with
/// whether it is done, and by whom, or canceled.
private struct PagerConversationSheet: View {
    @ObservedObject private var pager = WatchPager.shared
    let button: PagerButton
    /// The button's name.
    let name: String
    let send: (String) -> Void

    /// Pages being marked done or canceled.
    @State private var marking: Set<String> = []
    /// Why a page could not be marked done.
    @State private var problem: String?
    /// Why a page could not be canceled.
    @State private var cancelProblem: String?
    /// The page Cancel Page asks about.
    @State private var confirming: PagerMessage?
    /// The message a long press is replying to.
    @State private var replyingTo: PagerMessage?

    var body: some View {
        let open = pager.open(for: button)
        let waiting = pager.conversation?.waiting(for: button) ?? []
        let shown = Set((open + waiting).map(\.id))
        let earlier = (pager.conversation?.thread(for: button) ?? []).filter { !shown.contains($0.id) }
        NavigationStack {
            List {
                if !open.isEmpty {
                    Section {
                        ForEach(open) { message in
                            openRow(message)
                                .onLongPressGesture { replyingTo = message }
                        }
                    } header: {
                        Text("To Do")
                    } footer: {
                        if let problem {
                            Text(problem).foregroundStyle(.red)
                        }
                    }
                }
                if !waiting.isEmpty {
                    Section {
                        ForEach(waiting) { message in
                            waitingRow(message)
                        }
                    } header: {
                        Text("Waiting")
                    } footer: {
                        if let cancelProblem {
                            Text(cancelProblem).foregroundStyle(.red)
                        }
                    }
                }
                Section {
                    ForEach(Array(pager.settings.messages.enumerated()), id: \.offset) { _, message in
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
                } header: {
                    if !open.isEmpty || !waiting.isEmpty { Text("Send") }
                }
                if !earlier.isEmpty {
                    Section {
                        ForEach(earlier) { message in
                            earlierRow(message)
                                .onLongPressGesture {
                                    if message.from != pager.conversation?.me { replyingTo = message }
                                }
                        }
                    } header: {
                        Text("Last 24 Hours")
                    }
                }
            }
            .navigationTitle(name.isEmpty ? "Messages" : name)
        }
        .confirmationDialog("Cancel this page?", isPresented: Binding(
            get: { confirming != nil },
            set: { if !$0 { confirming = nil } }
        ), presenting: confirming) { message in
            Button("Cancel Page", role: .destructive) { cancel(message) }
            Button("Keep", role: .cancel) {}
        } message: { _ in
            Text("Their alert changes to Canceled, quietly.")
        }
        // A long press on someone's message: reply with a Quick Reply, or say or type one.
        .sheet(item: $replyingTo) { message in
            List {
                Section {
                    ForEach(Array(pager.settings.replies.enumerated()), id: \.offset) { _, reply in
                        Button {
                            sendReply(reply, to: message)
                        } label: {
                            Text(reply)
                                .font(.body.weight(.medium))
                                .lineLimit(3)
                        }
                    }
                    TextFieldLink(prompt: Text("Reply")) {
                        Label("Say or Type…", systemImage: "mic.fill")
                            .foregroundStyle(.secondary)
                    } onSubmit: { typed in
                        let text = PagerText.clean(typed)
                        if !text.isEmpty { sendReply(text, to: message) }
                    }
                } header: {
                    Text("Reply to \(pager.settings.label(for: message.from) ?? message.fromName)")
                } footer: {
                    Text(message.summary).lineLimit(2)
                }
            }
        }
        .onAppear { pager.loadConversation() }
        // What shows here, sent to this person, they have now read.
        .onReceive(pager.$conversation) { conversation in pager.markShownRead(for: button, in: conversation) }
    }

    /// One of this person's own pages still open: whom and when, what it said, and Cancel Page.
    private func waitingRow(_ message: PagerMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            caption(message)
            Text(message.summary)
                .font(.body.weight(.semibold))
                .lineLimit(5)
            Text("Not done yet")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button(role: .destructive) {
                confirming = message
            } label: {
                Label(marking.contains(message.id) ? "Canceling…" : "Cancel Page", systemImage: "xmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(marking.contains(message.id))
        }
        .padding(.vertical, 2)
    }

    private func sendReply(_ text: String, to message: PagerMessage) {
        replyingTo = nil
        Task { @MainActor in
            switch await pager.reply(to: message, text: text) {
            case .sent:
                WKInterfaceDevice.current().play(.success)
            case let .failed(why):
                WKInterfaceDevice.current().play(.failure)
                problem = "Reply not sent: \(why)"
            }
        }
    }

    private func cancel(_ message: PagerMessage) {
        confirming = nil
        guard !marking.contains(message.id) else { return }
        marking.insert(message.id)
        cancelProblem = nil
        Task { @MainActor in
            let result = await pager.cancel(message.id)
            marking.remove(message.id)
            switch result {
            case .canceled:
                WKInterfaceDevice.current().play(.success)
            case let .done(name):
                WKInterfaceDevice.current().play(.click)
                cancelProblem = "Already done by \(name ?? "someone")"
            case let .failed(why):
                WKInterfaceDevice.current().play(.failure)
                cancelProblem = why
            }
        }
    }

    /// A page to mark done: who sent it and when, what it said, and ✅ Done.
    private func openRow(_ message: PagerMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            caption(message)
            Text(message.summary)
                .font(.body.weight(.semibold))
                .lineLimit(5)
            Button {
                markDone(message)
            } label: {
                Label(marking.contains(message.id) ? "Marking…" : "Done", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.green)
            .disabled(marking.contains(message.id))
        }
        .padding(.vertical, 2)
    }

    /// A page or reply of the last day: who and when, what it said, and, for a page, whether it is done.
    private func earlierRow(_ message: PagerMessage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            caption(message)
            Text(message.summary)
                .font(message.reply ? .footnote : .body)
                .foregroundStyle(message.reply ? .secondary : .primary)
                .lineLimit(5)
            if !message.reply {
                Text(message.status(me: pager.conversation?.me, settings: pager.settings))
                    .font(.caption2)
                    .foregroundStyle(message.isDone ? Color.green : Color.secondary)
            }
        }
    }

    /// "Dad · 3:40 PM", "To Linc · 3:40 PM"; a reply's with an arrow.
    private func caption(_ message: PagerMessage) -> some View {
        let people = message.people(me: pager.conversation?.me, settings: pager.settings)
        return HStack(spacing: 3) {
            if message.reply {
                Image(systemName: "arrowshape.turn.up.left.fill")
            }
            Text("\(people) · \(PagerTime.short(message.at))")
                .lineLimit(1)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func markDone(_ message: PagerMessage) {
        guard !marking.contains(message.id) else { return }
        marking.insert(message.id)
        problem = nil
        Task { @MainActor in
            let result = await pager.markDone(message.id)
            marking.remove(message.id)
            switch result {
            case .done:
                WKInterfaceDevice.current().play(.success)
            case .already:
                WKInterfaceDevice.current().play(.click)
            case .canceled:
                WKInterfaceDevice.current().play(.click)
                problem = "Canceled by its sender"
            case let .failed(why):
                WKInterfaceDevice.current().play(.failure)
                problem = why
            }
        }
    }
}

/// Fork: a Pager alert in its long look, which watchOS shows once the wrist stays up on the alert.
/// The person is looking at it, so the alerts that would follow it, to make sure it is seen, are
/// dropped: another one coming in would seem a different alert. Who and what, as the alert says it;
/// its actions, ✅ Done and the replies, follow under it as before.
final class PagerNotificationController: WKUserNotificationHostingController<PagerNotificationView> {
    private var title = ""
    private var message = ""

    override var body: PagerNotificationView {
        PagerNotificationView(title: title, message: message)
    }

    override func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        title = content.title
        message = content.body
        // The follow-ups carry the page's own content, so they name the page too.
        if let page = PagePayload(userInfo: content.userInfo) { PagerFollowUps.stop(pageID: page.id) }
    }
}

struct PagerNotificationView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty {
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
