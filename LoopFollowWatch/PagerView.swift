// LoopFollow
// PagerView.swift

import SwiftUI
import UserNotifications
import WatchKit

/// Fork: the Pager page, left of the main graph, laid out as Walkie-Talkie's. The buttons set on the
/// iPhone under Settings → Pager sit in a vertical carousel, one at a time: dragging or turning the
/// Crown rolls the next one in. A press pages its person, or everyone, once the undo window set on
/// the iPhone runs out, a ring running down meanwhile; a touch shorter than the press set there does
/// nothing, and a tap while the page waits, or Undo, takes it back, and Message writes to them
/// instead. Holding on talks, as in Walkie-Talkie: the button turns red and records, letting go on
/// the button sends the voice message, and sliding off the button drops it. Double Tap pages, as a tap does. Starting to drag sends nothing. The message
/// button, in the bottom corner, opens the conversation
/// with the button's person: their pages still open, to mark ✅ Done, this person's own, to cancel,
/// the Quick Messages and Say or Type…, and the last day's pages and replies. A badge on a button
/// counts its person's pages still open.
struct PagerView: View {
    @ObservedObject private var pager = WatchPager.shared
    @ObservedObject private var photos = WatchPeoplePhotos.shared // Fork: on the message button
    /// The target of the button in the middle.
    @State private var selection: String?
    /// The middle button is pressed, not yet recording.
    @State private var holdStart: Date?
    /// A voice message is being recorded.
    @State private var recordStart: Date?
    /// The press became a voice message, so letting go sends that rather than a page.
    @State private var pressRecorded = false
    /// When the press now ending began, to tell a press that pages from a brush of the button.
    @State private var pressStart: Date?
    /// A page waiting out its undo window.
    @State private var pending: PendingPage?
    @State private var pendingTask: Task<Void, Never>?
    /// A word on the button for a moment: a page taken back, or a voice message dropped.
    @State private var notice: PagerNotice?
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: Phase = .ready
    @State private var holdTask: Task<Void, Never>?
    /// The conversation is showing.
    @State private var showMessages = false
    /// The conversation was pushed: back from it, Pager stays as it was.
    @State private var backFromChat = false
    /// The page's own area on the screen, as it was before the conversation was pushed from it: the
    /// message button and the line under the button keep their places from its edges.
    @State private var pageFrame: CGRect = .zero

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

    /// The round button, sized as Walkie-Talkie's: 113.5 pt across on a 205 pt wide screen.
    private static let diameter: CGFloat = (WKInterfaceDevice.current().screenBounds.width * 0.554).rounded()

    /// Where Walkie-Talkie puts the name, measured on a 205 x 251 pt Ultra: its right edge under the
    /// time's, 17 pt in from the screen's edge, and its baseline 52.75 pt down, just under the time.
    private static let nameRightInset: CGFloat = 17 / 205
    private static let nameBaseline: CGFloat = 52.75 / 251

    /// Room around the button for the ring that fills while it is held.
    private static let ringRoom: CGFloat = 8

    /// Pager, with its conversation pushed in from the side, as a conversation is in Messages; < or a
    /// swipe from the left edge takes it back.
    var body: some View {
        NavigationStack {
            content
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showMessages) {
                    if let current {
                        PagerConversationSheet(button: current, name: name(current))
                            .id(current.target)
                    }
                }
        }
        // The page's area as the pager gives it, measured as Pager's own was before it went in a
        // navigation stack, so what sits at its foot stays where it was.
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { pageFrame = geometry.frame(in: .global) }
                .onChange(of: geometry.frame(in: .global)) { _, frame in pageFrame = frame }
        }
        .ignoresSafeArea())
    }

    private var content: some View {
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
                    // From the page's own edges, as before it was in a navigation stack.
                    let area = pageFrame == .zero ? frame : pageFrame
                    let lead = 14 + max(0, area.minX - frame.minX)
                    let below = max(0, frame.maxY - area.maxY) + max(area.maxY - screen.maxY, 0)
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
                                .padding(.bottom, below + 18)
                        }
                        .overlay(alignment: .bottomLeading) {
                            if holdStart == nil, recordStart == nil, pending == nil {
                                messageButton
                                    .padding(.leading, lead)
                                    .padding(.bottom, below + 8)
                            }
                        }
                }
                .ignoresSafeArea()
            }
        }
        .onAppear {
            if backFromChat {
                backFromChat = false
                openRoutedChat()
                return
            }
            pager.refresh()
            Task { await WatchPeoplePhotos.shared.refresh() } // Fork: the people's photos, on the message button
            phase = .ready
            selection = buttons.indices.contains(pager.startIndex) ? buttons[pager.startIndex].target : nil
            showFocus()
            openRoutedChat()
            // Asks for the microphone the first time Pager shows, rather than in the middle of a hold.
            Task { _ = await PagerVoiceRecorder.shared.microphoneAllowed() }
        }
        // An opened Pager alert opens its chat, once the conversation tells where it belongs.
        .onChange(of: pager.openChat) { _, _ in openRoutedChat() }
        .onReceive(pager.$conversation) { _ in openRoutedChat() }
        .onDisappear {
            endHold()
        }
        .onChange(of: pager.reply) { _, _ in
            // A chat that shows stays: a page from someone else doesn't change it.
            guard !showMessages, holdStart == nil, recordStart == nil, phase != .sending,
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
        .onChange(of: showMessages) { _, shown in
            if shown { backFromChat = true }
        }
        // Lowering the wrist would hold a waiting page until the wrist comes up again: it goes now.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { pageNow() }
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
        // A voice message, or a page waiting to be taken back, holds still.
        .scrollDisabled(recordStart != nil || pending != nil)
    }

    /// One button. The one in the middle pages when tapped, after the undo window, and records while
    /// held; the button's action comes with each let-go on it, so it also sends a voice message, and
    /// takes back a page still waiting. Tapping another brings it to the middle.
    private func chip(_ button: PagerButton, d: CGFloat) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent {
                withAnimation { selection = button.target }
            } else if recordStart != nil {
                finishRecording(button)
            } else if pending?.target == button.target {
                undoPage()
            } else if pressLongEnough(), !pressRecorded, phase != .sending {
                pageSoon(button)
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
        // Double Tap, the pinch of thumb and finger, pages the button in the middle, as a tap does.
        .modifier(PagerDoubleTap(enabled: isCurrent))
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
        guard isCurrent else { return "HOLD TO TALK" }
        if recordStart != nil { return "RECORDING" }
        if pending != nil { return "PAGING" }
        return phase == .ready ? "HOLD TO TALK" : ""
    }

    /// What the bottom of the button says.
    private func curve(isCurrent: Bool) -> String {
        guard isCurrent else { return "TAP TO PAGE" }
        if recordStart != nil { return "LET GO TO SEND" }
        if pending != nil { return "TAP TO UNDO" }
        if let notice, notice.until > Date() { return notice.text }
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

    /// Around the middle button: red, quickly, as a press turns to talking; then over the longest a
    /// message can be while it records; running down while a tapped page waits to be taken back; and
    /// full while the page goes out.
    @ViewBuilder
    private var ring: some View {
        if let recordStart {
            progressRing(from: recordStart, over: PagerVoiceRecorder.longest)
        } else if let holdStart {
            progressRing(from: holdStart, over: pager.settings.talkAfter, color: .red)
        } else if let pending {
            progressRing(from: pending.start, over: pending.seconds, runsDown: true)
        } else if phase == .sending || phase == .sent {
            Circle().stroke(.white, lineWidth: 4).padding(2)
        }
    }

    private func progressRing(from start: Date, over seconds: TimeInterval, color: Color = .white,
                              runsDown: Bool = false) -> some View
    {
        TimelineView(.animation) { context in
            let progress = min(max(context.date.timeIntervalSince(start) / seconds, 0), 1)
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                Circle().trim(from: 0, to: runsDown ? 1 - progress : progress)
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
        if pending != nil {
            // The undo window's way out: take the page back, or write to them instead.
            HStack(spacing: 6) {
                Button("Undo") { undoPage() }
                Button("Message") { messageInstead() }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.mini)
        } else if recordStart != nil {
            Text("Slide off to cancel")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
        } else if case let .failed(why) = phase {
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
            messageInstead()
        } label: {
            // The same chat button, in the same place, on every page, so it stays put as the pages
            // turn. On Everyone, the family's photos sit round it, as Messages shows a group.
            let people = current?.pagesEveryone == true ? buttons.filter { !$0.pagesEveryone } : []
            PagerGroupIcon(ids: people.map(\.target), size: 34) { id, side in
                personPhoto(people.first { $0.target == id }, id: id, side: side)
            }
        }
        .buttonStyle(.plain)
        .disabled(phase == .sending)
        .accessibilityLabel("Messages")
    }

    /// A person's photo from LF Hub, else their initial on their Pager color.
    @ViewBuilder
    private func personPhoto(_ button: PagerButton?, id: String, side: CGFloat) -> some View {
        if let image = photos.image(for: id) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            let hex = button?.color ?? PagerColors.purple
            ZStack {
                Circle().fill(Color(pagerHex: hex))
                Text(String((button.map(name) ?? "?").prefix(1)).uppercased())
                    .font(.system(size: side * 0.5, weight: .bold))
                    .foregroundStyle(PagerColors.isLight(hex) ? Color.black : Color.white)
            }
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
        // An opened alert's chat, opening or open, stays as it is.
        guard pager.openChat == nil, !showMessages, holdStart == nil, recordStart == nil, phase != .sending,
              let button = buttons.first(where: { !$0.pagesEveryone && $0.pages(person) })
        else { return }
        withAnimation { selection = button.target }
    }

    /// Opens the chat of the Pager alert opened last (WatchPager.openChat), on its button: Everyone's,
    /// or the person's. A reply, a Done or a tapback waits for the conversation, which tells where the
    /// message it is about is. Without a button for that chat, Pager shows on the sender's button.
    private func openRoutedChat() {
        guard let page = pager.openChat, page.all || page.about == nil || pager.conversation != nil else { return }
        pager.openChat = nil
        let target = pager.conversation?.chat(for: page) ?? (page.all ? PagerButton.everyone : page.from)
        if let button = buttons.first(where: { $0.target == target }) {
            selection = button.target
            showMessages = true
        } else if let button = buttons.first(where: { !$0.pagesEveryone && $0.pages(page.from) }) {
            withAnimation { selection = button.target }
        }
    }

    /// The button's name, without spaces typed around it.
    private func name(_ button: PagerButton) -> String {
        button.label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Holding

    /// The press begins: held past `PagerSettings.talkAfter`, it records, with a tap on the wrist to
    /// say talk now; let go sooner, the button's action pages, if it lasted past `pageAfter`.
    private func pressBegan(_ button: PagerButton) {
        guard holdStart == nil, recordStart == nil, pending == nil, phase != .sending else { return }
        pressRecorded = false
        notice = nil
        if case .failed = phase { phase = .ready }
        let start = Date()
        holdStart = start
        pressStart = start
        holdTask?.cancel()
        let talkAfter = pager.settings.talkAfter
        holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(talkAfter * 1_000_000_000))
            guard !Task.isCancelled, holdStart == start else { return }
            startRecording(button)
        }
    }

    /// Let go, or the finger left the button, or a drag began. While recording, a let-go on the
    /// button brings the button's action, which sends; without it in a moment, the finger slid off,
    /// and the voice message is dropped.
    private func pressEnded(_ button: PagerButton) {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        // A press that recorded never pages: its let-go comes first, then it is forgotten, so Double
        // Tap pages again.
        if pressRecorded {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                if holdStart == nil, recordStart == nil { pressRecorded = false }
            }
        }
        guard let started = recordStart else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerHold.slideOff * 1_000_000_000))
            guard recordStart == started else { return }
            cancelRecording()
        }
    }

    /// The press now ending lasted long enough to page, past `PagerSettings.pageAfter`; a shorter one
    /// is let go of unnoticed, so a brush of the button never pages. Double Tap and VoiceOver press no
    /// button to time, so they page.
    private func pressLongEnough() -> Bool {
        defer { pressStart = nil }
        guard let pressStart else { return true }
        return Date().timeIntervalSince(pressStart) >= pager.settings.pageAfter
    }

    /// A press that pages: the page goes once the undo window runs out, or at once with none.
    /// Meanwhile a second tap, or Undo, takes it back, and Message writes to the person instead.
    private func pageSoon(_ button: PagerButton) {
        let seconds = TimeInterval(pager.settings.undo)
        guard seconds > 0 else {
            send(button)
            return
        }
        WKInterfaceDevice.current().play(.click)
        let waiting = PendingPage(target: button.target, start: Date(), seconds: seconds)
        pending = waiting
        pendingTask?.cancel()
        pendingTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, pending == waiting else { return }
            pageNow()
        }
    }

    /// The waiting page goes now: its window ran out, or the wrist came down.
    private func pageNow() {
        guard let waiting = pending else { return }
        pendingTask?.cancel()
        pendingTask = nil
        pending = nil
        guard let button = buttons.first(where: { $0.target == waiting.target }) else { return }
        send(button)
    }

    /// Takes back the page still waiting; it never went.
    private func undoPage() {
        guard pending != nil else { return }
        pendingTask?.cancel()
        pendingTask = nil
        pending = nil
        WKInterfaceDevice.current().play(.directionDown)
        showNotice("TAKEN BACK")
    }

    /// The message button, or Message under a waiting page: the page waiting, if any, is taken back
    /// quietly, and the conversation opens to write to them.
    private func messageInstead() {
        pendingTask?.cancel()
        pendingTask = nil
        pending = nil
        showMessages = true
    }

    /// A word on the button's lower edge for a moment.
    private func showNotice(_ text: String) {
        let shown = PagerNotice(text: text, until: Date().addingTimeInterval(1.5))
        notice = shown
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if notice == shown { notice = nil }
        }
    }

    /// Held long enough: the voice message starts, the button turning red, for at most 30 seconds.
    private func startRecording(_ button: PagerButton) {
        holdTask = nil
        holdStart = nil
        pressStart = nil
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
        guard let voice = PagerVoiceRecorder.shared.finish() else {
            WKInterfaceDevice.current().play(.failure)
            showNotice("TOO SHORT")
            return
        }
        send(button, voice: voice)
    }

    /// The finger slid off the button: the voice message is dropped unsent.
    private func cancelRecording() {
        holdTask?.cancel()
        holdTask = nil
        guard recordStart != nil else { return }
        PagerVoiceRecorder.shared.cancel()
        recordStart = nil
        WKInterfaceDevice.current().play(.directionDown)
        showNotice("CANCELED")
    }

    /// The carousel moved or Pager closed: the hold stops, and a voice message is dropped unsent. A
    /// page waiting out its undo window still goes.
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

/// Fork: a page from a tap, waiting out its undo window.
private struct PendingPage: Equatable {
    let target: String
    let start: Date
    let seconds: TimeInterval
}

/// Fork: a word on a Pager button for a moment.
private struct PagerNotice: Equatable {
    let text: String
    let until: Date
}

/// Fork: Double Tap, on watches that have it (watchOS 11 on Series 9, Ultra 2 and later), presses the
/// button in the middle, so a page goes with the hand that holds something.
private struct PagerDoubleTap: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction, isEnabled: enabled)
        } else {
            content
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

/// Fork: the message button's chat with a button's person, or Everyone, the family's group chat, as
/// Messages has a conversation on the watch: pushed in from the side, oldest at the top and newest at
/// the bottom, where it opens, over the message field. This person's messages on the right in blue;
/// the others' on the left in the color of their Pager button, under their name in Everyone. A run of
/// messages from one person sits close, its last with the tail; the time stands over the chat after a
/// gap. A page to this person still open has ✅ Done under it; their newest message says Sent,
/// Delivered or Read; a page marked done says by whom. Touch and hold any message for Messages'
/// tapbacks, ✅ Done first on a page to do, then Reply and the Quick Replies on someone's, or Cancel
/// Page on one's own still open. Under the field, the Quick Messages.
private struct PagerConversationSheet: View {
    @ObservedObject private var pager = WatchPager.shared
    @ObservedObject private var photos = WatchPeoplePhotos.shared
    @ObservedObject private var player = WatchPagerChatPlayer.shared
    @Environment(\.scenePhase) private var scenePhase
    let button: PagerButton
    /// The button's name.
    let name: String

    /// Pages being marked done or canceled.
    @State private var marking: Set<String> = []
    /// Why a page could not be marked done or canceled, or a reply not sent.
    @State private var problem: String?
    /// The page Cancel Page asks about.
    @State private var confirming: PagerMessage?
    /// The message touched and held, with what can be done with it over the chat.
    @State private var held: PagerMessage?
    /// Messages sent from here until LF Hub's list has them: going, or why they did not go.
    @State private var outgoing: [Outgoing] = []
    /// Each person's face moves from message to message as they read on.
    @Namespace private var seenFaces

    private static let field = "field"
    /// Messages' movement: quick, with a little give.
    private static let spring = Animation.spring(response: 0.36, dampingFraction: 0.82)
    /// Theirs without a Pager button, in Messages' gray.
    private static let gray = Color(red: 0.17, green: 0.17, blue: 0.18)
    /// Room beside a bubble, as wide as a bubble may not go.
    private static let margin: CGFloat = 24

    var body: some View {
        let me = pager.conversation?.me
        let chat = pager.conversation?.chat(for: button) ?? []
        let going = outgoing.filter { arrivedID($0) == nil }
        // A message sent from here takes its going bubble's place as it is, rather than coming in again.
        let replacing = Set(outgoing.compactMap(arrivedID))
        let newestMine = going.isEmpty ? chat.last(where: { $0.from == me })?.id : nil
        let lastMine = chat.last?.from == me
        let seen = pager.conversation?.seen(in: chat) ?? [:]
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if chat.isEmpty, going.isEmpty {
                        Text(button.pagesEveryone
                            ? "Pages and messages to everyone show here, for a day."
                            : "Pages and messages between you and \(name) show here, for a day.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 16)
                    }
                    ForEach(Array(chat.enumerated()), id: \.element.id) { index, message in
                        let previous = index > 0 ? chat[index - 1] : nil
                        let next = index + 1 < chat.count ? chat[index + 1] : nil
                        VStack(spacing: 0) {
                            if Self.startsTime(message, after: previous) { timeHeader(message.at) }
                            messageRow(message, previous: previous, next: next, me: me,
                                       newest: message.id == newestMine, seen: seen[message.id] ?? [])
                        }
                        .transition(replacing.contains(message.id) ? .identity : Self.arrival(mine: message.from == me))
                    }
                    ForEach(Array(going.enumerated()), id: \.element.id) { index, item in
                        outgoingRow(item, joins: index > 0 || lastMine)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                    removal: .identity))
                    }
                    if let problem {
                        Text(problem)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.top, 4)
                            .padding(.trailing, 10)
                    }
                    field
                        .id(Self.field)
                    quickMessages
                }
                .padding(.horizontal, 3)
                .animation(Self.spring, value: chat.map(\.id))
                .animation(Self.spring, value: going.map(\.id))
                // A face that moves on glides down to the message it is under now, as in Messenger.
                .animation(Self.spring, value: seen)
            }
            .onAppear { proxy.scrollTo(Self.field, anchor: .bottom) }
            .onChange(of: chat.count + going.count) { _, _ in
                withAnimation(Self.spring) { proxy.scrollTo(Self.field, anchor: .bottom) }
            }
        }
        .navigationTitle(held == nil ? (name.isEmpty ? "Messages" : name) : "")
        .navigationBarBackButtonHidden(held != nil)
        .toolbar {
            if held != nil {
                // X where < was, as Messages puts its tapbacks away.
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        held = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            } else {
                // Their photo at the top, as Messages shows whom the conversation is with.
                ToolbarItem(placement: .topBarTrailing) {
                    headerPhoto
                }
            }
        }
        .overlay {
            if let held {
                heldOverlay(held, me: me)
                    .transition(.opacity.combined(with: .scale(scale: 1.06)))
            }
        }
        .animation(Self.spring, value: held?.id)
        // While it shows, what comes into it comes in quietly, as in Messages.
        .onAppear { PagerOpenChat.target = button.target }
        .onDisappear { if PagerOpenChat.target == button.target { PagerOpenChat.target = nil } }
        .confirmationDialog("Cancel this page?", isPresented: Binding(
            get: { confirming != nil },
            set: { if !$0 { confirming = nil } }
        ), presenting: confirming) { message in
            Button("Cancel Page", role: .destructive) { cancel(message) }
            Button("Keep", role: .cancel) {}
        } message: { _ in
            Text("Their alert changes to Canceled, quietly.")
        }
        // How each message went, Delivered and Read, while the chat is open: LF Hub holds a request
        // until Pager changes, so each status shows the moment it does. Only on a raised wrist: down,
        // the watch asks nothing, and raised, it reads the conversation at once and follows again.
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await pager.follow() }
        }
        // What shows here, sent to this person, they have now read.
        .onReceive(pager.$conversation) { conversation in pager.markShownRead(for: button, in: conversation) }
    }

    // MARK: Messages

    /// A time over the chat: before the first message, and after a gap.
    private static func startsTime(_ message: PagerMessage, after previous: PagerMessage?) -> Bool {
        guard let previous else { return true }
        return message.at.timeIntervalSince(previous.at) > 15 * 60
    }

    /// A message coming in grows from its corner, as in Messages.
    private static func arrival(mine: Bool) -> AnyTransition {
        .scale(scale: 0.82, anchor: mine ? .bottomTrailing : .bottomLeading).combined(with: .opacity)
    }

    /// "Today 9:41 AM", the day in bold, as Messages heads a stretch of the chat.
    private func timeHeader(_ date: Date) -> some View {
        let day = Calendar.current.isDateInToday(date) ? "Today" : "Yesterday"
        return (Text(day).fontWeight(.semibold) + Text(" \(date.formatted(date: .omitted, time: .shortened))"))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    /// One message: on the right in blue for this person's, else on the left in the sender's color,
    /// under their name in Everyone; under it, ✅ Done for a page to do, and how it went.
    @ViewBuilder
    private func messageRow(_ message: PagerMessage, previous: PagerMessage?, next: PagerMessage?, me: String?,
                            newest: Bool, seen: [PagerSeenFace]) -> some View
    {
        let mine = message.from == me
        let tapbacks = message.isDone || !message.reactions.isEmpty
        let startsRun = previous?.from != message.from || Self.startsTime(message, after: previous)
        let endsRun = next.map { $0.from != message.from || Self.startsTime($0, after: message) } ?? true
        VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            // Who sent it, over the first of their run, as in a group chat.
            if !mine, startsRun, button.pagesEveryone {
                Text(senderName(message))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
            }
            // What a reply answers.
            if message.reply, let quoted = answered(message) {
                Label(quoted.summary, systemImage: "arrowshape.turn.up.left.fill")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .padding(mine ? .trailing : .leading, 12)
            }
            HStack(spacing: 0) {
                if mine { Spacer(minLength: Self.margin) }
                bubble(message, mine: mine, tail: endsRun, me: me)
                    .onLongPressGesture(minimumDuration: 0.35) { hold(message) }
                if !mine { Spacer(minLength: Self.margin) }
            }
            under(message, mine: mine, me: me, newest: newest)
                .padding(mine ? .trailing : .leading, 10)
            if !seen.isEmpty {
                seenRow(seen)
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .padding(.top, (startsRun ? 8 : 2) + (tapbacks ? 16 : 0))
        // Toward the screen's top and bottom edges a message draws back a little, as the watch's lists do.
        .scrollTransition(.interactive) { content, phase in
            content
                .scaleEffect(1 - abs(phase.value) * 0.07, anchor: mine ? .trailing : .leading)
                .opacity(1 - abs(phase.value) * 0.35)
        }
    }

    private func bubble(_ message: PagerMessage, mine: Bool, tail: Bool, me: String?) -> some View {
        // Theirs in the color of their Pager button; Messages' gray for someone without one.
        let hex = mine ? nil : senderColor(message)
        let fill = mine ? Color.blue : hex.map { Color(pagerHex: $0) } ?? Self.gray
        let ink = mine ? Color.white : hex.map { PagerColors.isLight($0) ? Color.black : Color.white } ?? Color.white
        return bubbleContent(message, ink: ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(PagerBubbleShape(mine: mine, tail: tail).fill(fill))
            .padding(mine ? .trailing : .leading, 5)
            .overlay(alignment: mine ? .topLeading : .topTrailing) {
                // Its tapbacks, and ✅ once done, on its outer top corner, as in Messages.
                if message.isDone || !message.reactions.isEmpty {
                    PagerTapbacks(reactions: message.reactions, me: me, done: message.isDone, size: 22,
                                  ring: .black, onRight: mine)
                        .alignmentGuide(.leading) { $0[.trailing] - 8 }
                        .alignmentGuide(.trailing) { $0[.leading] + 8 }
                        .offset(y: -17)
                }
            }
            .opacity(message.isCanceled ? 0.45 : 1)
    }

    /// What the bubble shows: a voice message, to play, over its message if it has one; or the
    /// message; or that it paged.
    @ViewBuilder
    private func bubbleContent(_ message: PagerMessage, ink: Color) -> some View {
        if let seconds = message.voiceSeconds {
            VStack(alignment: .leading, spacing: 5) {
                PagerVoiceRow(phase: player.phase(message.id), seconds: seconds, ink: ink, size: 24, width: 50) {
                    player.toggle(message)
                }
                if let text = message.text, !text.isEmpty {
                    Text(text)
                        .font(.body)
                        .foregroundStyle(ink)
                }
            }
        } else {
            Text(bubbleText(message))
                .font(.body)
                .foregroundStyle(ink)
        }
    }

    /// What the bubble says: the message, a voice message with its length, or that it paged.
    private func bubbleText(_ message: PagerMessage) -> String {
        if let text = message.text, !text.isEmpty { return text }
        if let seconds = message.voiceSeconds { return "🎙️ Voice message, \(seconds)s" }
        return "📟 Paged"
    }

    /// Under a message: ✅ Done for a page to this person still open; whether it was done, and by
    /// whom, or canceled; and for their newest, how it went.
    @ViewBuilder
    private func under(_ message: PagerMessage, mine: Bool, me: String?, newest: Bool) -> some View {
        if message.isOpen, !mine, message.to == nil || message.to == me {
            Button {
                markDone(message)
            } label: {
                Label(marking.contains(message.id) ? "Marking…" : "Done", systemImage: "checkmark")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.mini)
            .tint(.green)
            .disabled(marking.contains(message.id))
            .padding(.top, 3)
        } else if !message.reply, message.isDone || message.isCanceled {
            statusLine(message.status(me: me, settings: pager.settings), done: message.isDone)
        } else if mine, newest, !message.receipts.contains(where: { $0.readAt != nil }),
                  let delivery = message.delivery(me: me, settings: pager.settings)
        {
            // Sent, then Delivered; once read, the faces of those who read it show instead.
            statusLine(delivery, done: false)
        }
    }

    /// The faces of those whose latest read in this chat is this message, small, at the right under
    /// it, as in Messenger; each glides down to the next message as they read on.
    private func seenRow(_ faces: [PagerSeenFace]) -> some View {
        HStack(spacing: 2) {
            ForEach(faces.prefix(PagerSeenFace.shown)) { face in
                seenFace(face)
                    .frame(width: 13, height: 13)
                    .clipShape(Circle())
                    .matchedGeometryEffect(id: face.person, in: seenFaces)
            }
            if faces.count > PagerSeenFace.shown {
                Text("+\(faces.count - PagerSeenFace.shown)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 8)
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Read by " + faces.map(seenName).joined(separator: ", "))
    }

    /// A person's photo on LF Hub, or the first letter of their name on their Pager button's color.
    @ViewBuilder
    private func seenFace(_ face: PagerSeenFace) -> some View {
        if let image = photos.image(for: face.person) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            let hex = pager.settings.buttons.first { $0.target == face.person }?.color ?? PagerColors.purple
            ZStack {
                Circle().fill(Color(pagerHex: hex))
                Text(String(seenName(face).prefix(1)).uppercased())
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(PagerColors.isLight(hex) ? Color.black : Color.white)
            }
        }
    }

    /// A face's person, as Pager names them.
    private func seenName(_ face: PagerSeenFace) -> String {
        pager.settings.label(for: face.person).flatMap { $0.isEmpty ? nil : $0 } ?? face.name
    }

    /// Sent, Delivered, Read, or what became of a page, small and gray under it as in Messages.
    private func statusLine(_ text: String, done: Bool) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(done ? Color.green : Color.secondary)
            .padding(.top, 1)
    }

    private func senderName(_ message: PagerMessage) -> String {
        pager.settings.label(for: message.from).flatMap { $0.isEmpty ? nil : $0 } ?? message.fromName
    }

    /// The color of the sender's Pager button; nil without one.
    private func senderColor(_ message: PagerMessage) -> String? {
        pager.settings.buttons.first { $0.target == message.from }?.color
    }

    /// The page a reply answers, while the chat has it.
    private func answered(_ reply: PagerMessage) -> PagerMessage? {
        guard let about = reply.about else { return nil }
        return pager.conversation?.messages.first { $0.id == about }
    }

    // MARK: Touch and hold

    /// A message touched and held: its tapbacks, and what else can be done with it, show over the chat.
    private func hold(_ message: PagerMessage) {
        WKInterfaceDevice.current().play(.click)
        held = message
    }

    /// A tapback, as Messages does it: the same one again takes it off.
    private func react(_ message: PagerMessage, with emoji: String) {
        let next = message.tapback(by: pager.conversation?.me) == emoji ? nil : emoji
        problem = nil
        Task { @MainActor in
            if await pager.react(message, emoji: next) {
                WKInterfaceDevice.current().play(.click)
            } else {
                WKInterfaceDevice.current().play(.failure)
                problem = "Tapback not sent"
            }
        }
    }

    /// Whom the conversation is with, at the top: their photo, or the family for Everyone.
    @ViewBuilder
    private var headerPhoto: some View {
        if button.pagesEveryone {
            Image(systemName: "person.3.fill")
                .font(.system(size: 12, weight: .semibold))
                .accessibilityLabel("Everyone")
        } else if let image = photos.image(for: button.target) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 30, height: 30)
                .clipShape(Circle())
                .accessibilityLabel(name)
        }
    }

    /// A page to this person, still open: theirs to mark done.
    private func canDone(_ message: PagerMessage, me: String?) -> Bool {
        message.isOpen && message.from != me && (message.to == nil || message.to == me)
    }

    /// Over the chat, blurred behind, as Messages on the watch shows a message touched and held: the
    /// tapbacks in a grid, ✅ Done first on a page to do, this person's own ringed in blue; under them,
    /// Reply, the Quick Replies, and Cancel Page on one's own still open. X, where < was, puts it away.
    private func heldOverlay(_ message: PagerMessage, me: String?) -> some View {
        let mine = message.from == me
        let current = message.tapback(by: me)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)
        return ScrollView {
            VStack(spacing: 8) {
                LazyVGrid(columns: columns, spacing: 6) {
                    if canDone(message, me: me) {
                        Button {
                            held = nil
                            markDone(message)
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 38))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .green)
                                .frame(width: 54, height: 54)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Done")
                    }
                    ForEach(PagerTapback.all, id: \.self) { emoji in
                        Button {
                            held = nil
                            react(message, with: emoji)
                        } label: {
                            Text(emoji)
                                .font(.system(size: 36))
                                .frame(width: 54, height: 54)
                                .background(Circle().fill(Color.blue.opacity(current == emoji ? 0.85 : 0)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(PagerTapback.name(emoji))
                    }
                }
                if !mine {
                    TextFieldLink(prompt: Text("Reply")) {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                            .frame(maxWidth: .infinity)
                    } onSubmit: { typed in
                        let text = PagerText.clean(typed)
                        if !text.isEmpty { sendReply(text, to: message) }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    ForEach(Array(pager.settings.replies.enumerated()), id: \.offset) { _, reply in
                        Button {
                            sendReply(reply, to: message)
                        } label: {
                            Text(reply)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                } else if message.isOpen {
                    Button(role: .destructive) {
                        held = nil
                        confirming = message
                    } label: {
                        Label("Cancel Page", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
        .background(Rectangle().fill(.ultraThinMaterial).ignoresSafeArea())
    }

    // MARK: Sending

    /// The message field, as Messages' at the foot of a conversation: the watch's dictation,
    /// Scribble or keyboard.
    private var field: some View {
        TextFieldLink(prompt: Text("Message")) {
            Text("Message")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .padding(.horizontal, 14)
                .background(Capsule().fill(Color(white: 0.14)))
                .contentShape(Capsule())
        } onSubmit: { typed in
            sendText(typed)
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
    }

    /// The Quick Messages under the field, each sending at once.
    private var quickMessages: some View {
        VStack(spacing: 6) {
            ForEach(Array(pager.settings.messages.enumerated()), id: \.offset) { _, message in
                Button {
                    sendText(message)
                } label: {
                    Text(message)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// A message sent from here, until LF Hub's list has it.
    private struct Outgoing: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let at: Date
        var sent = false
        /// Why it did not go; nil while it is going, or once it went.
        var failure: String?
    }

    /// Pages with `text` and stays here; the message shows going out, then with how it went once LF
    /// Hub's list has it, or why it did not go.
    private func sendText(_ text: String) {
        let message = PagerText.clean(text)
        guard !message.isEmpty else { return }
        problem = nil
        let item = Outgoing(text: message, at: Date())
        outgoing.append(item)
        go(item)
    }

    private func go(_ item: Outgoing) {
        Task { @MainActor in
            let result = await pager.page(button, text: item.text)
            guard let index = outgoing.firstIndex(where: { $0.id == item.id }) else { return }
            switch result {
            case .sent:
                WKInterfaceDevice.current().play(.success)
                outgoing[index].sent = true
                // LF Hub's list has it by now; should it not, it goes from here all the same.
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                outgoing.removeAll { $0.id == item.id }
            case let .failed(why):
                WKInterfaceDevice.current().play(.failure)
                outgoing[index].failure = why
            }
        }
    }

    /// The message in LF Hub's list that a message sent from here became; nil until it has it.
    private func arrivedID(_ item: Outgoing) -> String? {
        guard item.sent, let conversation = pager.conversation else { return nil }
        return conversation.messages.last {
            $0.from == conversation.me && $0.text == item.text && $0.at >= item.at.addingTimeInterval(-60)
        }?.id
    }

    /// A message going out, on the right, as it will stay once LF Hub has it; one that did not go
    /// has Messages' red ! beside it and says so, and a tap tries again. `joins` a run of this
    /// person's, it sits close under it.
    private func outgoingRow(_ item: Outgoing, joins: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                Spacer(minLength: Self.margin)
                if item.failure != nil {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                }
                Text(item.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(PagerBubbleShape(mine: true, tail: true).fill(Color.blue))
                    .padding(.trailing, 5)
            }
            Group {
                if let failure = item.failure {
                    Text("Not Delivered").foregroundStyle(.red)
                        + Text(" · \(failure). Tap to try again.").foregroundStyle(.secondary)
                } else {
                    Text(item.sent ? "Sent" : "Sending…").foregroundStyle(.secondary)
                }
            }
            .font(.caption2.weight(.medium))
            .multilineTextAlignment(.trailing)
            .padding(.trailing, 10)
            .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, joins ? 2 : 8)
        .contentShape(Rectangle())
        .onTapGesture {
            guard item.failure != nil, let index = outgoing.firstIndex(where: { $0.id == item.id }) else { return }
            outgoing[index].failure = nil
            go(outgoing[index])
        }
    }

    private func sendReply(_ text: String, to message: PagerMessage) {
        held = nil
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
        problem = nil
        Task { @MainActor in
            let result = await pager.cancel(message.id)
            marking.remove(message.id)
            switch result {
            case .canceled:
                WKInterfaceDevice.current().play(.success)
            case let .done(name):
                WKInterfaceDevice.current().play(.click)
                problem = "Already done by \(name ?? "someone")"
            case let .failed(why):
                WKInterfaceDevice.current().play(.failure)
                problem = why
            }
        }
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
        if let page = PagePayload(userInfo: content.userInfo) {
            PagerFollowUps.stop(pageID: page.id)
            // Seen: its sender sees it read.
            if page.kind == nil || page.kind == .reply {
                Task { @MainActor in WatchPager.shared.markRead([page.id]) }
            }
        }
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
