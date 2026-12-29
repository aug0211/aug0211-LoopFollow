// LoopFollow
// PagerView.swift

import SwiftUI
import UserNotifications
import WatchKit

/// Fork: the Pager page, left of the main graph, laid out as Walkie-Talkie's. The buttons set on the
/// iPhone under Settings → Pager sit in a vertical carousel, one at a time: dragging or turning the
/// Crown rolls the next one in. The button is Walkie-Talkie's, one button for both (PagerPress): a
/// touch ticks and darkens it, and let go at once it was a brush, and nothing goes. Held a moment, the
/// press counts: the chirp plays, the button turns red, and the voice message records. Let go on the
/// button and it goes, as a voice message once the press reached a second or speech was heard, else as
/// a page; slide off the button and nothing goes. Double Tap pages too. Starting to drag before the
/// press counts sends nothing. The message button, in the bottom corner, opens the
/// conversation with the button's person: their pages still open, to mark ✅ Done, this person's own,
/// to cancel, the Quick Messages and Say or Type…, and the last day's pages and replies. A badge on a
/// button counts its person's pages still open.
struct PagerView: View {
    @ObservedObject private var pager = WatchPager.shared
    @ObservedObject private var photos = WatchPeoplePhotos.shared // Fork: on the message button
    /// The target of the button in the middle.
    @State private var selection: String?
    /// The middle button is touched, the press not yet counting.
    @State private var holdStart: Date?
    /// The press counts, since then: the chirp plays, and the voice message records.
    @State private var recordStart: Date?
    /// When the touch that now counts began, to tell a page from a voice message.
    @State private var pressStart: Date?
    /// What went last: a voice message, or a page.
    @State private var sentVoice = false
    /// What the next page carries: a preset, or a message said or typed; nil for a page alone. It goes
    /// back to nil once a page carries it, so nothing goes twice by accident.
    @State private var armed: PagerPreset?
    /// The list that picks what the next page carries.
    @State private var showPicker = false
    /// A word on the button for a moment: a voice message dropped, or too short to send.
    @State private var notice: PagerNotice?
    @State private var phase: Phase = .ready
    @State private var holdTask: Task<Void, Never>?
    /// The conversation is showing.
    @State private var showMessages = false
    /// The conversation was pushed: back from it, Pager stays as it was.
    @State private var backFromChat = false
    /// The page's own area on the screen, as it was before the conversation was pushed from it: the
    /// message button and the line under the button keep their places from its edges.
    @State private var pageFrame: CGRect = .zero
    /// When this screen last redrew for a page whose window ended.
    @State private var tick = Date()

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

    /// Fork: the message button's and the chip's height: a quarter taller than 34 pt where the screen
    /// has the room under the button, as an Ultra's, less where it has less, and never under 34 pt nor
    /// nearer the button than 8 pt. They grow upward; their foot stays where it was.
    private static let controlHeight: CGFloat = {
        let screen = WKInterfaceDevice.current().screenBounds
        let room = screen.height / 2 - PagerView.diameter / 2 - 14 - 8
        return min(34 * 1.25, max(34, room)).rounded()
    }()

    /// Fork: the chip's words grow half as much as the chip.
    private static var chipScale: CGFloat { 1 + (controlHeight / 34 - 1) / 2 }

    /// Pager, with its conversation pushed in from the side, as a conversation is in Messages; < or a
    /// swipe from the left edge takes it back.
    var body: some View {
        let _ = tick
        NavigationStack {
            content
                .toolbar(.hidden, for: .navigationBar)
                .sheet(isPresented: $showPicker) {
                    PagerPresetPicker(presets: pager.settings.presets, armed: armed) { picked in
                        armed = picked
                        showPicker = false
                    }
                }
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
        // When this person's open page's window ends, the chip under the button lets it go.
        .task(id: pager.conversation?.nextEnd) {
            if await PagerClock.waited(until: pager.conversation?.nextEnd) { tick = Date() }
        }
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
                            if holdStart == nil, recordStart == nil {
                                messageButton
                                    .background { if let current { doubleTap(current) } }
                                    .padding(.leading, lead)
                                    .padding(.bottom, below + 14)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            // What the next page carries, beside the message button, inside the screen's
                            // rounded corner.
                            if holdStart == nil, recordStart == nil, let current {
                                messageChip(current)
                                    .frame(width: max(page.size.width - lead - Self.controlHeight - 8 - 14, 80),
                                           height: Self.controlHeight)
                                    .padding(.trailing, 14)
                                    .padding(.bottom, below + 14)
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
        .onChange(of: pager.pick) { _, _ in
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

    /// One button. The one in the middle takes the press (PagerPress); the button's action comes with
    /// the let-go on it, which sends once the press counts. Tapping another brings it to the middle.
    private func chip(_ button: PagerButton, d: CGFloat) -> some View {
        let isCurrent = button.target == current?.target
        return Button {
            if !isCurrent {
                withAnimation { selection = button.target }
            } else if recordStart != nil {
                release(button)
            }
        } label: {
            face(button, isCurrent: isCurrent, d: d)
                .overlay(alignment: .topTrailing) { badge(pager.open(for: button).count, d: d) }
                .padding(Self.ringRoom)
                .overlay { if isCurrent { ring } }
        }
        // The button's own pressed state is the press. No gesture goes on the button: one would keep
        // a swipe that starts on it from turning the carousel.
        .buttonStyle(PressReporting { pressed in
            guard isCurrent else { return }
            if pressed {
                pressBegan(button)
            } else {
                pressEnded(button)
            }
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
        guard isCurrent else { return "HOLD TO TALK" }
        if recordStart != nil { return "RECORDING" }
        return phase == .sending || phase == .sent ? "" : "HOLD TO TALK"
    }

    /// What the bottom of the button says.
    private func curve(isCurrent: Bool) -> String {
        // While waiting, what a push does: send what the chip shows, or page.
        guard isCurrent else { return "PUSH TO PAGE" }
        if recordStart != nil { return "LET GO TO SEND" }
        if let notice, notice.until > Date() { return notice.text }
        switch phase {
        case .ready, .failed: return armed == nil ? "PUSH TO PAGE" : "PUSH TO SEND"
        case .sending: return "SENDING"
        case .sent: return sentVoice ? "VOICE SENT" : "SENT"
        }
    }

    /// Beside the message button: what the next page carries, Page only unless a preset is picked;
    /// while a page of this person's to this button's person is open, its countdown and how it is
    /// going; why the last one did not go. A tap picks what the next one carries.
    private func messageChip(_ button: PagerButton) -> some View {
        let me = pager.conversation?.me
        let mine = pager.conversation?.waiting(for: button).first
        return Button {
            showPicker = true
        } label: {
            HStack(spacing: 6) {
                if case let .failed(why) = phase {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12 * Self.chipScale))
                        .foregroundStyle(.red)
                    Text(why)
                        .font(.system(size: 12 * Self.chipScale, weight: .semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                } else if let armed {
                    Circle()
                        .fill(Color(pagerHex: button.color))
                        .frame(width: 9 * Self.chipScale, height: 9 * Self.chipScale)
                    Text(armed.text)
                        .font(.system(size: 15 * Self.chipScale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else if let mine {
                    if let expiresAt = mine.expiresAt {
                        PagerCountdownRing(start: mine.at, end: expiresAt, size: Self.controlHeight - 8,
                                           color: Color(pagerHex: button.color))
                    } else {
                        Image(systemName: "hourglass")
                            .font(.system(size: 13 * Self.chipScale, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(mine.summary)
                            .font(.system(size: 13 * Self.chipScale, weight: .semibold))
                            .lineLimit(1)
                        Text(mine.delivery(me: me, settings: pager.settings) ?? "Sent")
                            .font(.system(size: 11 * Self.chipScale))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text("Page only")
                        .font(.system(size: 15 * Self.chipScale, weight: .semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.system(size: 10 * Self.chipScale, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule().fill(Color.white.opacity(0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(phase == .sending)
        .accessibilityLabel(armed.map { "Sends \($0.text). Pick another" } ?? "Page only. Pick a message")
    }

    /// Double Tap, the pinch of thumb and finger, pages the button in the middle, with the chirp, on
    /// watches that have it: a button of its own, behind the message button, that nothing else presses.
    private func doubleTap(_ button: PagerButton) -> some View {
        Button {
            guard phase != .sending, holdStart == nil, recordStart == nil else { return }
            PagerVoiceRecorder.shared.chirp()
            send(button)
        } label: {
            Color.clear
        }
        .buttonStyle(.plain)
        .modifier(PagerDoubleTap(enabled: phase != .sending))
        .accessibilityHidden(true)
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

    /// Around the middle button while a voice message records: filling over the longest one can be.
    @ViewBuilder
    private var ring: some View {
        if let recordStart {
            progressRing(from: recordStart, over: PagerVoiceRecorder.longest)
        }
    }

    private func progressRing(from start: Date, over seconds: TimeInterval) -> some View {
        TimelineView(.animation) { context in
            let progress = min(max(context.date.timeIntervalSince(start) / seconds, 0), 1)
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                Circle().trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(2)
        }
    }

    /// While the press counts, in the message button's place: how to drop it. Why a page did not go
    /// out shows beside the message button; a voice message that came in plays from the conversation.
    @ViewBuilder
    private var footer: some View {
        if recordStart != nil {
            Text("Slide off to cancel")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
        }
    }

    /// The message button: the conversation with the button's person.
    private var messageButton: some View {
        Button {
            showMessages = true
        } label: {
            // The same chat button, in the same place, on every page, so it stays put as the pages
            // turn. On Everyone, the family's photos sit round it, as Messages shows a group.
            let people = current?.pagesEveryone == true ? buttons.filter { !$0.pagesEveryone } : []
            PagerGroupIcon(ids: people.map(\.target), size: Self.controlHeight) { id, side in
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

    /// Moves to the button for the person whose voice message is playing, so holding it answers
    /// them, unless a hold or a page is under way.
    private func showFocus() {
        // A person's complication was tapped: their button, or Everyone's.
        if let target = pager.pick {
            pager.pick = nil
            if pager.openChat == nil, !showMessages, holdStart == nil, recordStart == nil, phase != .sending,
               buttons.contains(where: { $0.target == target })
            {
                selection = target
            }
            return
        }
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

    // MARK: - Pressing

    /// The touch begins: a tick, and the button darkens. Still down at `PagerPress.counts`, the press
    /// counts; let go sooner and it was a brush of the screen, and nothing goes.
    private func pressBegan(_ button: PagerButton) {
        guard holdStart == nil, recordStart == nil, phase != .sending else { return }
        notice = nil
        if case .failed = phase { phase = .ready }
        let start = Date()
        holdStart = start
        WKInterfaceDevice.current().play(.click)
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.counts * 1_000_000_000))
            guard !Task.isCancelled, holdStart == start else { return }
            pressCounts(button, from: start)
        }
    }

    /// Let go, or the finger left the button, or a drag began. Before the press counts, it was a brush
    /// or a swipe, and nothing goes. Once it counts, a let-go on the button brings the button's
    /// action, which sends; without it in a moment, the finger slid off, and nothing goes.
    private func pressEnded(_ button: PagerButton) {
        if let start = holdStart {
            holdTask?.cancel()
            holdTask = nil
            holdStart = nil
            PagerPressLog.note(Date().timeIntervalSince(start), .brush)
            return
        }
        guard let started = recordStart else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PagerPress.slideOff * 1_000_000_000))
            guard recordStart == started else { return }
            cancelPress()
        }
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

    /// The press counts: another tick, the chirp, the button turning red, and, once the chirp has
    /// played, the voice message recording, for at most 30 seconds.
    private func pressCounts(_ button: PagerButton, from start: Date) {
        holdTask = nil
        holdStart = nil
        pressStart = start
        let live = Date()
        recordStart = live
        WKInterfaceDevice.current().play(.click)
        PagerVoiceRecorder.shared.begin()
        let longest = PagerPress.afterChirp + PagerVoiceRecorder.longest
        holdTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(longest * 1_000_000_000))
            guard !Task.isCancelled, recordStart == live else { return }
            release(button)
        }
    }

    /// Let go on the button while the press counts: it goes, as a voice message when the whole press
    /// reached `PagerPress.voice` or speech was heard, else as a page.
    private func release(_ button: PagerButton) {
        holdTask?.cancel()
        holdTask = nil
        guard recordStart != nil else { return }
        recordStart = nil
        let length = pressStart.map { Date().timeIntervalSince($0) } ?? PagerPress.counts
        pressStart = nil
        let recorder = PagerVoiceRecorder.shared
        let wanted = length >= PagerPress.voice || recorder.heardSpeech
        let loudest = recorder.loudest
        let voice = recorder.finish(keep: wanted)
        PagerPressLog.note(length, voice == nil ? .page : .voice, loudest: loudest)
        send(button, voice: voice)
    }

    /// The finger slid off the button while the press counted: nothing goes.
    private func cancelPress() {
        holdTask?.cancel()
        holdTask = nil
        guard recordStart != nil else { return }
        let length = pressStart.map { Date().timeIntervalSince($0) } ?? PagerPress.counts
        let loudest = PagerVoiceRecorder.shared.loudest
        PagerVoiceRecorder.shared.cancel()
        recordStart = nil
        pressStart = nil
        PagerPressLog.note(length, .canceled, loudest: loudest)
        WKInterfaceDevice.current().play(.directionDown)
        showNotice("CANCELED")
    }

    /// The carousel moved or Pager closed: the press stops, and nothing goes.
    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        pressStart = nil
        if recordStart != nil {
            PagerVoiceRecorder.shared.cancel()
            recordStart = nil
        }
    }

    /// Pages `button`'s person with what the chip shows, and the voice message if there is one, good
    /// for the preset's window; a page alone, or a voice message alone, for `PagerWindow.plain`.
    private func send(_ button: PagerButton, voice: (clip: Data, ms: Int)? = nil, text: String? = nil) {
        holdTask?.cancel()
        holdTask = nil
        holdStart = nil
        sentVoice = voice != nil
        phase = .sending
        let carried = text == nil ? armed : nil
        let words = text ?? carried?.text
        let minutes = carried?.minutes ?? text.map { pager.settings.preset(for: $0).minutes } ?? PagerWindow.plain
        Task { @MainActor in
            switch await pager.page(button, voice: voice, text: words, minutes: minutes) {
            case .sent:
                if let carried, armed == carried { armed = nil }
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

/// Fork: a word on a Pager button for a moment.
private struct PagerNotice: Equatable {
    let text: String
    let until: Date
}

/// Fork: Double Tap, on watches that have it (watchOS 11 on Series 9, Ultra 2 and later), presses the
/// button it is on, so a page goes with the hand that holds something.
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

/// Fork: what the next page carries, picked from the chip beside the message button: Page only, one of
/// this phone's presets, each with how long it is good for, or a message said or typed.
private struct PagerPresetPicker: View {
    let presets: [PagerPreset]
    let armed: PagerPreset?
    let pick: (PagerPreset?) -> Void

    var body: some View {
        List {
            Button {
                pick(nil)
            } label: {
                row("Page only", detail: PagerPreset.label(PagerWindow.plain), on: armed == nil)
            }
            ForEach(presets) { preset in
                Button {
                    pick(preset)
                } label: {
                    row(preset.text, detail: preset.windowLabel, on: armed == preset)
                }
            }
            TextFieldLink(prompt: Text("Message")) {
                Label("Say or Type…", systemImage: "mic.fill")
            } onSubmit: { typed in
                let text = PagerText.clean(typed)
                if !text.isEmpty { pick(PagerPreset(text: text, minutes: PagerWindow.typed)) }
            }
        }
        .navigationTitle("Send")
    }

    private func row(_ text: String, detail: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if on {
                Image(systemName: "checkmark")
                    .foregroundStyle(.green)
            }
        }
    }
}

/// Fork: the message button's screen with a button's person, or Everyone, the family's: what is open
/// now, as cards, then today's pages and messages, one line each, newest first, with how each ended.
/// A page to this person still open shows who sent it, its countdown, and ✅ Done (I'm on it for an
/// ask); this person's own still open, how it is going, its countdown, a nudge, and
/// Cancel. Touch and hold anything for ✅ and ❓, Reply and the Quick Replies, or Cancel Page. At the
/// top of today, the field to say or type a message; under today, the presets, each sending at once.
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
    /// Fork: pages being nudged, and those whose last nudge did not go.
    @State private var nudging: Set<String> = []
    @State private var nudgeFailed: Set<String> = []
    /// Why a page could not be marked done or canceled, or a reply not sent.
    @State private var problem: String?
    /// The page Cancel Page asks about.
    @State private var confirming: PagerMessage?
    /// The message touched and held, with what can be done with it over the screen.
    @State private var held: PagerMessage?
    /// Messages sent from here until LF Hub's list has them: going, or why they did not go.
    @State private var outgoing: [Outgoing] = []
    /// When this screen last redrew for a page whose window ended.
    @State private var tick = Date()

    /// Quick, with a little give.
    private static let spring = Animation.spring(response: 0.36, dampingFraction: 0.82)
    private static let card = Color(white: 0.13)

    var body: some View {
        let _ = tick
        let me = pager.conversation?.me
        let chat = pager.conversation?.chat(for: button) ?? []
        let going = outgoing.filter { arrivedID($0) == nil }
        let toDo = Array(chat.filter { canDone($0, me: me) }.reversed())
        let waiting = Array(chat.filter { $0.isOpen && $0.from == me }.reversed())
        let today = Array(chat.filter { $0.reply || !$0.isOpen }.reversed())
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !toDo.isEmpty || !waiting.isEmpty {
                    sectionTitle("Now")
                    ForEach(toDo, id: \.id) { message in
                        toDoCard(message)
                    }
                    ForEach(waiting, id: \.id) { message in
                        waitingCard(message, me: me)
                    }
                }
                if let problem {
                    Text(problem)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                field
                sectionTitle("Today")
                ForEach(going) { item in
                    outgoingRow(item)
                }
                if today.isEmpty, going.isEmpty {
                    Text(button.pagesEveryone
                        ? "Pages and messages to everyone show here, for a day."
                        : "Pages and messages between you and \(name) show here, for a day.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(today, id: \.id) { message in
                    logRow(message, me: me)
                }
                quickMessages
            }
            .padding(.horizontal, 4)
            .animation(Self.spring, value: chat.map(\.id))
            .animation(Self.spring, value: going.map(\.id))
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
        // How each message went, Delivered and Read, while this shows: LF Hub holds a request until
        // Pager changes, so each status shows the moment it does. Only on a raised wrist.
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await pager.follow() }
        }
        // A page whose window ends leaves Now for Today, then and there.
        .task(id: pager.conversation?.nextEnd) {
            if await PagerClock.waited(until: pager.conversation?.nextEnd) { tick = Date() }
        }
        // What shows here, sent to this person, they have now read: only on a raised wrist.
        .onReceive(pager.$conversation) { conversation in pager.markShownRead(for: button, in: conversation) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { pager.markShownRead(for: button, in: pager.conversation) }
        }
    }

    // MARK: Now

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
            .padding(.leading, 6)
    }

    /// A page to this person, still open: who sent it and what, its countdown, and ✅ Done (I'm on it for
    /// an ask).
    private func toDoCard(_ message: PagerMessage) -> some View {
        let hex = senderColor(message) ?? PagerColors.yellow
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(senderName(message))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(pagerHex: PagerColors.shades(hex).name))
                    Text(message.summary)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                countdown(message, hex: hex)
            }
            if let seconds = message.voiceSeconds {
                voiceRow(message, seconds: seconds)
            }
            if message.isQuestion {
                // Fork: a question, as "feel low?": 👍 Yes or 👎 No answers it, each the card's width.
                ForEach(PagerTapback.answers, id: \.self) { emoji in
                    Button {
                        answer(message, with: emoji)
                    } label: {
                        Text(marking.contains(message.id) ? "…" : PagerTapback.answered(emoji))
                            .font(.body.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(.blue)
                    .disabled(marking.contains(message.id))
                }
            } else {
                Button {
                    markDone(message)
                } label: {
                    Text(marking.contains(message.id) ? "…" : (message.untilTaken ? "I'm on it" : "Done"))
                        .font(.body.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.green)
                .disabled(marking.contains(message.id))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Self.card))
        .onLongPressGesture(minimumDuration: 0.35) { hold(message) }
    }

    /// This person's own page, still open: to whom and what, how it is going, its countdown, Nudge (❓),
    /// and Cancel Page.
    private func waitingCard(_ message: PagerMessage, me: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(message.people(me: me, settings: pager.settings))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(message.summary)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message.delivery(me: me, settings: pager.settings) ?? "Sent")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                    // Fork: whether a nudge went, and when.
                    if nudgeFailed.contains(message.id) {
                        Text("Nudge not sent")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                    } else if let nudged = message.nudgedAt(by: me) {
                        Text("Nudged \(PagerTime.short(nudged))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 4)
                countdown(message, hex: button.color)
            }
            // Stacked, each the card's width: side by side, a watch's button wraps its words.
            Button {
                nudge(message)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "questionmark")
                    Text(nudging.contains(message.id) ? "Nudging…"
                        : message.nudgedAt(by: me) == nil ? "Nudge" : "Nudge Again")
                }
                .font(.body.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
            }
            // Fork: filled: blue to nudge, red to cancel.
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.blue)
            .disabled(nudging.contains(message.id))
            .accessibilityLabel("Nudge")
            Button(role: .destructive) {
                confirming = message
            } label: {
                Text("Cancel Page")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.red)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Self.card))
        .onLongPressGesture(minimumDuration: 0.35) { hold(message) }
    }

    /// The countdown of a page with a window; an hourglass for an ask, open until someone takes it.
    @ViewBuilder
    private func countdown(_ message: PagerMessage, hex: String) -> some View {
        if let expiresAt = message.expiresAt {
            PagerCountdownRing(start: message.at, end: expiresAt, size: 34, color: Color(pagerHex: hex))
        } else if message.untilTaken {
            Image(systemName: "hourglass")
                .font(.title3)
                .foregroundStyle(.orange)
        }
    }

    private func voiceRow(_ message: PagerMessage, seconds: Int) -> some View {
        PagerVoiceRow(phase: player.phase(message.id), seconds: seconds, ink: .white, size: 24, width: 50) {
            player.toggle(message)
        }
    }

    // MARK: Today

    /// One line of today: when, who to whom, what, and how it ended, its tapbacks after it.
    private func logRow(_ message: PagerMessage, me: String?) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(dot(message))
                .frame(width: 7, height: 7)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(message.at.formatted(date: .omitted, time: .shortened))  \(message.people(me: me, settings: pager.settings))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(message.summary)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let seconds = message.voiceSeconds {
                    voiceRow(message, seconds: seconds)
                }
                if let outcome = outcome(message, me: me) {
                    Text(outcome)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(message.isDone ? Color.green : Color.secondary)
                }
                if !message.shownReactions.isEmpty {
                    Text(message.shownReactions.map(\.emoji).joined(separator: " "))
                        .font(.caption2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.35) { hold(message) }
    }

    /// How it ended: done, canceled, replaced or expired; how one's own reply went.
    private func outcome(_ message: PagerMessage, me: String?) -> String? {
        if message.reply { return message.delivery(me: me, settings: pager.settings) }
        return message.status(me: me, settings: pager.settings)
    }

    private func dot(_ message: PagerMessage) -> Color {
        if message.reply { return .blue }
        if message.isDone { return .green }
        return .gray
    }

    private func senderName(_ message: PagerMessage) -> String {
        pager.settings.label(for: message.from).flatMap { $0.isEmpty ? nil : $0 } ?? message.fromName
    }

    /// The color of the sender's Pager button; nil without one.
    private func senderColor(_ message: PagerMessage) -> String? {
        pager.settings.buttons.first { $0.target == message.from }?.color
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

    /// ❓ on one's own open page: those it went to get it again, as loud as a page. Each tap nudges,
    /// so one already there comes off first.
    private func nudge(_ message: PagerMessage) {
        guard !nudging.contains(message.id) else { return }
        problem = nil
        nudging.insert(message.id)
        nudgeFailed.remove(message.id)
        Task { @MainActor in
            if message.tapback(by: pager.conversation?.me) == "❓" { _ = await pager.react(message, emoji: nil) }
            let sent = await pager.react(message, emoji: "❓")
            nudging.remove(message.id)
            // Fork: it went: the card says "Nudged" with the time.
            WKInterfaceDevice.current().play(sent ? .success : .failure)
            if !sent { nudgeFailed.insert(message.id) }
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

    /// Over the screen, blurred behind, as Messages on the watch shows a message touched and held: ✅,
    /// which marks an open page done, ❓, a nudge, and 👍 and 👎, yes and no, this person's own ringed in blue; under them, Reply,
    /// the Quick Replies, and Cancel Page on one's own still open. X, where < was, puts it away.
    private func heldOverlay(_ message: PagerMessage, me: String?) -> some View {
        let mine = message.from == me
        let current = message.tapback(by: me)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 2)
        return ScrollView {
            VStack(spacing: 8) {
                LazyVGrid(columns: columns, spacing: 6) {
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
            Text("Say or type…")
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
        .padding(.top, 6)
    }

    /// The presets, under today, each sending at once, good for its window.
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
            let result = await pager.page(button, text: item.text,
                                          minutes: pager.settings.preset(for: item.text).minutes)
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

    /// A message going out, as a line of today: Sending…, Sent, or, for one that did not go, why, and
    /// a tap tries again.
    private func outgoingRow(_ item: Outgoing) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: item.failure == nil ? "arrow.up.circle.fill" : "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(item.failure == nil ? Color.blue : Color.red)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.text)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if let failure = item.failure {
                        Text("Not Delivered").foregroundStyle(.red)
                            + Text(" · \(failure). Tap to try again.").foregroundStyle(.secondary)
                    } else {
                        Text(item.sent ? "Sent" : "Sending…").foregroundStyle(.secondary)
                    }
                }
                .font(.caption2.weight(.medium))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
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

    /// Fork: answers a question yes or no, 👍 or 👎, and it is done.
    private func answer(_ message: PagerMessage, with emoji: String) {
        guard !marking.contains(message.id) else { return }
        marking.insert(message.id)
        problem = nil
        Task { @MainActor in
            let answered = await pager.answer(pageID: message.id, emoji: emoji)
            marking.remove(message.id)
            WKInterfaceDevice.current().play(answered ? .success : .failure)
            if !answered { problem = "Answer not sent" }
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
    /// Fork: a page with a window: when it went and when it ends, for its countdown.
    private var window: (start: Date, end: Date)?
    /// Fork: the color of the sender's Pager button.
    private var hex = PagerColors.yellow

    override var body: PagerNotificationView {
        PagerNotificationView(title: title, message: message, window: window, hex: hex)
    }

    override func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        title = content.title
        message = content.body
        // The follow-ups carry the page's own content, so they name the page too.
        if let page = PagePayload(userInfo: content.userInfo) {
            PagerFollowUps.stop(pageID: page.id)
            if page.kind == nil, let end = page.expiresAt { window = (page.at, end) }
            hex = PagerAppGroup.settings.buttons.first { $0.target == page.from }?.color ?? PagerColors.yellow
            // Fork: an alert on screen is not a read: watchOS shows the long look on its own, as for a
            // critical alert, with no one looking. The page is read once it is opened or answered.
        }
    }
}

struct PagerNotificationView: View {
    let title: String
    let message: String
    /// Fork: a page with a window: its countdown, as on the sender's devices.
    var window: (start: Date, end: Date)? = nil
    var hex = PagerColors.yellow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let window {
                    PagerCountdownRing(start: window.start, end: window.end, size: 34, color: Color(pagerHex: hex))
                }
            }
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
