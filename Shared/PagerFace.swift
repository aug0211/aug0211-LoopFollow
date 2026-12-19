// LoopFollow
// PagerFace.swift

import CoreText
import Foundation
import SwiftUI
import UIKit

// Fork: Pager. The round Pager button, made after Walkie-Talkie's: the button's color in a soft
// diagonal gradient, a walkie-talkie in the middle and "PUSH TO TALK" curved along the top.
// Sizes are fractions of the diameter, measured from Walkie-Talkie on an Apple Watch Ultra. The
// watch's Pager page and the iPhone's preview of a button both draw it.

extension Color {
    /// A Pager button's "#RRGGBB" color; yellow for anything else.
    init(pagerHex hex: String) {
        let c = PagerColors.components(hex) ?? PagerColors.components(PagerColors.yellow) ?? (red: 1, green: 0.9, blue: 0.3)
        self.init(red: c.red, green: c.green, blue: c.blue)
    }
}

/// The round button: `middle` in the middle, given the color to draw it in, `top` curved along the
/// top and `curve` along the bottom.
struct PagerFace<Middle: View>: View {
    let hex: String
    let diameter: CGFloat
    var top: String = "PUSH TO TALK"
    /// Nothing while waiting: the slider beside the button says how to page.
    var curve: String = ""
    /// Gray, for a page that did not go out.
    var failed: Bool = false
    /// Red with white letters while a voice message is recorded; white with red ones on a red button.
    var recording: Bool = false
    @ViewBuilder let middle: (Color) -> Middle

    var body: some View {
        let d = diameter
        let redButton = PagerColors.canonical(hex) == PagerColors.canonical(PagerColors.red)
        let fill = recording ? (redButton ? "#FFFFFF" : PagerColors.red) : hex
        let shades = PagerColors.shades(fill)
        let ink: Color = if recording {
            redButton ? Color(pagerHex: PagerColors.red) : .white
        } else {
            !failed && PagerColors.isLight(hex) ? .black : .white
        }
        ZStack {
            if failed && !recording {
                Circle().fill(Color(white: 0.36))
            } else {
                Circle().fill(LinearGradient(colors: [Color(pagerHex: shades.light), Color(pagerHex: shades.deep)],
                                             startPoint: .bottomLeading, endPoint: .topTrailing))
            }
            middle(ink)
                .foregroundStyle(ink)
                .offset(y: -d * 0.008)
            // The letters, 13.5 pt bold on a 114 pt button, a little larger than Walkie-Talkie's 12,
            // have their middles at 71% of the radius, along the bottom and along the top.
            PagerCurvedLabel(text: top, radius: d * 0.356, size: d * 0.118, atTop: true)
                .foregroundStyle(ink)
            PagerCurvedLabel(text: curve, radius: d * 0.356, size: d * 0.118)
                .foregroundStyle(ink)
        }
        .frame(width: d, height: d)
        .animation(.easeOut(duration: 0.2), value: recording)
    }
}

/// Walkie-Talkie's walkie-talkie, drawn: a rounded body with an antenna at its top left and a
/// button on its right side, and a speaker of a ring and a dot cut through it, so the button's
/// color shows through. Centered on its body.
struct PagerWalkieTalkie: View {
    /// The Pager button's diameter.
    let d: CGFloat

    var body: some View {
        let width = d * 0.302, height = d * 0.341
        let antennaWidth = d * 0.0405, antennaRise = d * 0.044
        let buttonHeight = d * 0.068, buttonOut = d * 0.020
        ZStack {
            RoundedRectangle(cornerRadius: d * 0.062, style: .circular)
                .frame(width: width, height: height)
            Capsule()
                .frame(width: antennaWidth, height: antennaRise * 2)
                .offset(x: -width / 2 + d * 0.0815, y: -height / 2)
            RoundedRectangle(cornerRadius: d * 0.008, style: .circular)
                .frame(width: buttonOut * 2, height: buttonHeight)
                .offset(x: width / 2, y: -d * 0.053)
            // The speaker, a little below the body's middle.
            Circle()
                .strokeBorder(lineWidth: d * 0.0176)
                .frame(width: d * 0.196, height: d * 0.196)
                .offset(y: d * 0.021)
                .blendMode(.destinationOut)
            Circle()
                .frame(width: d * 0.1035, height: d * 0.1035)
                .offset(y: d * 0.021)
                .blendMode(.destinationOut)
        }
        // Room for the antenna and the side button, which stand out of the body.
        .frame(width: width + 2 * buttonOut, height: height + 2 * antennaRise)
        .compositingGroup()
        .accessibilityHidden(true)
    }
}

/// Text set along the bottom of a circle, or its top, reading left to right, each letter upright
/// toward the middle, as on a round badge. Letters are spaced as the bold system font sets them on
/// a line, kerning included, measured where the letters' middles run, so the top and the bottom
/// read alike.
struct PagerCurvedLabel: View {
    let text: String
    /// From the circle's center to the middle of the letters.
    let radius: CGFloat
    let size: CGFloat
    /// Along the top, the letters' feet toward the middle, rather than along the bottom.
    var atTop: Bool = false

    var body: some View {
        let letters = Array(text)
        let line = Self.layout(text, size: size)
        ZStack {
            ForEach(letters.indices, id: \.self) { i in
                // Radians from the middle of the text: along the bottom, from straight down and to
                // the left for the letters before the middle; along the top, from straight up and to
                // the right for the letters after it.
                let along = line.middles[i] - line.width / 2
                let angle = (atTop ? along : -along) / radius
                Text(String(letters[i]))
                    .font(.system(size: size, weight: .bold))
                    .fixedSize()
                    .rotationEffect(.radians(angle))
                    .offset(x: atTop ? radius * sin(angle) : -radius * sin(angle),
                            y: atTop ? -radius * cos(angle) : radius * cos(angle))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.capitalized)
    }

    /// Where the middle of each letter falls along a straight line of the text, and the line's
    /// width, in the bold system font of `size`, as SwiftUI sets it.
    private static func layout(_ text: String, size: CGFloat) -> (middles: [CGFloat], width: CGFloat) {
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var middles: [CGFloat] = []
        var start = 0
        for letter in text {
            let end = start + String(letter).utf16.count
            let from = CTLineGetOffsetForStringIndex(line, start, nil)
            let to = end < text.utf16.count ? CTLineGetOffsetForStringIndex(line, end, nil) : width
            middles.append((from + to) / 2)
            start = end
        }
        return (middles, width)
    }
}

/// Fork: a chat bubble, as in Messages, on the iPhone, the Mac and the watch: rounded, with a tail at the bottom on the sender's side on
/// the last of a run of their messages.
struct PagerBubbleShape: Shape {
    let mine: Bool
    let tail: Bool

    func path(in rect: CGRect) -> Path {
        let path = Path(roundedRect: rect, cornerRadius: 18, style: .continuous)
        guard tail else { return path }
        // The tail on the right; mirrored for the left.
        var curl = Path()
        curl.move(to: CGPoint(x: rect.maxX - 12, y: rect.maxY - 18))
        curl.addCurve(to: CGPoint(x: rect.maxX + 6, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX - 10, y: rect.maxY - 7),
                      control2: CGPoint(x: rect.maxX - 2, y: rect.maxY - 1))
        curl.addCurve(to: CGPoint(x: rect.maxX - 22, y: rect.maxY - 3),
                      control1: CGPoint(x: rect.maxX - 6, y: rect.maxY + 1),
                      control2: CGPoint(x: rect.maxX - 14, y: rect.maxY))
        curl.closeSubpath()
        if !mine {
            curl = curl.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + rect.maxX, ty: 0))
        }
        // One outline: mirrored, the tail runs the other way round, and added as a second path its
        // overlap with the bubble would cancel out and show the background, a dark spike.
        return Path(path.cgPath.union(curl.cgPath))
    }
}

/// Fork: the tapbacks on a message, as Messages shows them on its outer top corner: each in a small
/// round bubble, this person's in blue and the others' in gray, the newest on top, and ✅ once it is
/// done; the two dots of a thought bubble trail from them, down and away from the message.
struct PagerTapbacks: View {
    let reactions: [PagerMessage.Reaction]
    /// This person, whose tapbacks are blue.
    let me: String?
    let done: Bool
    /// Each bubble's diameter.
    let size: CGFloat
    /// The chat's background, ringing each so it stands off the message.
    let ring: Color
    /// The message is this person's, on the right: the tapbacks sit on its top left, the dots trailing
    /// down to their left.
    let onRight: Bool

    private static let gray = Color(red: 0.23, green: 0.23, blue: 0.25)

    var body: some View {
        let shown = Array(reactions.suffix(3))
        let last = shown.last.map { $0.person == me ? Color.blue : Self.gray } ?? Color.green
        HStack(spacing: -size * 0.32) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, reaction in
                Text(reaction.emoji)
                    .font(.system(size: size * 0.56))
                    .frame(width: size, height: size)
                    .background(Circle().fill(reaction.person == me ? Color.blue : Self.gray))
                    .background(Circle().fill(ring).padding(-size * 0.08))
                    .accessibilityLabel("\(reaction.person == me ? "You" : reaction.name): \(PagerTapback.name(reaction.emoji))")
            }
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .green)
                    .background(Circle().fill(ring).padding(-size * 0.08))
                    .accessibilityLabel("Done")
            }
        }
        .overlay(alignment: onRight ? .bottomLeading : .bottomTrailing) {
            // The thought bubble's two dots.
            ZStack(alignment: onRight ? .topTrailing : .topLeading) {
                Circle().fill(last)
                    .frame(width: size * 0.24, height: size * 0.24)
                Circle().fill(last)
                    .frame(width: size * 0.13, height: size * 0.13)
                    .offset(x: onRight ? -size * 0.24 : size * 0.24, y: size * 0.3)
            }
            .frame(width: size * 0.5, height: size * 0.5, alignment: onRight ? .topTrailing : .topLeading)
            .offset(x: onRight ? -size * 0.14 : size * 0.14, y: size * 0.36)
        }
        .allowsHitTesting(false)
    }
}

/// Fork: Pager's slide to page, on the iPhone, the Mac and the watch, as Emergency SOS's slider: the knob,
/// in the button's color, dragged to the far end pages; let go sooner, it springs back, so a brush of
/// the screen never pages. VoiceOver pages with its action.
struct PagerSlider: View {
    /// What the track says: "slide to page", or why the last page did not go.
    let label: String
    /// The knob's color, the button's.
    let hex: String
    let height: CGFloat
    var enabled = true
    let onSlide: () -> Void

    @State private var offset: CGFloat = 0
    @State private var slid = false

    var body: some View {
        GeometryReader { geometry in
            let inset = height * 0.09
            let knob = height - 2 * inset
            let travel = max(geometry.size.width - knob - 2 * inset, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Text(label)
                    .font(.system(size: height * 0.36, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7 * (1 - offset / travel)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.leading, knob + 3 * inset)
                    .padding(.trailing, 2 * inset)
                    .frame(maxWidth: .infinity)
                Circle()
                    .fill(Color(pagerHex: hex))
                    .overlay(
                        Image(systemName: "chevron.right.2")
                            .font(.system(size: knob * 0.38, weight: .bold))
                            .foregroundStyle(PagerColors.isLight(hex) ? Color.black : Color.white)
                    )
                    .frame(width: knob, height: knob)
                    .offset(x: inset + offset)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard enabled, !slid else { return }
                                offset = min(max(value.translation.width, 0), travel)
                            }
                            .onEnded { _ in
                                guard enabled, !slid else { return }
                                guard offset >= travel * 0.9 else {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { offset = 0 }
                                    return
                                }
                                slid = true
                                offset = travel
                                onSlide()
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 700_000_000)
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { offset = 0 }
                                    slid = false
                                }
                            }
                    )
            }
        }
        .frame(height: height)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { onSlide() } }
    }
}

/// Fork: a voice message in a chat bubble, as Messages shows one, on the iPhone, the Mac and the watch:
/// ▶︎ to play it and ■ to stop, a bar that fills as it plays, and its length, counting down while it
/// plays. The device's own player plays it (PhonePagerChatPlayer, WatchPagerChatPlayer); this draws it.
struct PagerVoiceRow: View {
    enum Phase: Equatable {
        case idle
        /// Its clip is on its way from LF Hub.
        case loading
        /// Playing since `start`, for `length` seconds.
        case playing(start: Date, length: TimeInterval)
        /// It could not play: LF Hub could not be reached, or no longer has it. A tap tries again.
        case failed
    }

    let phase: Phase
    /// Its length, in whole seconds, as LF Hub lists it.
    let seconds: Int
    /// The bubble's text color.
    let ink: Color
    /// The play button's diameter.
    let size: CGFloat
    /// The bar's width.
    let width: CGFloat
    let toggle: () -> Void

    private var playing: (start: Date, length: TimeInterval)? {
        if case let .playing(start, length) = phase { return (start, length) }
        return nil
    }

    var body: some View {
        let label: String = playing == nil ? "Play voice message, \(seconds) seconds" : "Stop voice message"
        HStack(spacing: size * 0.32) {
            Button(action: toggle) {
                ZStack {
                    Circle().fill(ink.opacity(0.22))
                    icon
                }
                .frame(width: size, height: size)
                .foregroundStyle(ink)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: playing == nil)) { context in
                let elapsed = playing.map { min(max(context.date.timeIntervalSince($0.start), 0), $0.length) } ?? 0
                let length = playing?.length ?? Double(seconds)
                HStack(spacing: size * 0.3) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.3))
                        Capsule().fill(ink)
                            .frame(width: length > 0 ? width * elapsed / length : 0)
                    }
                    .frame(width: width, height: max(3, size * 0.12))
                    Text(Self.clock(playing == nil ? Double(seconds) : length - elapsed))
                        .font(.system(size: size * 0.42, weight: .medium).monospacedDigit())
                        .foregroundStyle(ink)
                }
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch phase {
        case .loading:
            ProgressView()
                .tint(ink)
                .scaleEffect(0.7)
        case .playing:
            Image(systemName: "stop.fill")
                .font(.system(size: size * 0.36, weight: .bold))
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: size * 0.42, weight: .bold))
        case .idle:
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .offset(x: size * 0.04)
        }
    }

    /// "0:07": seconds as a clock reads them, whole seconds rounded up.
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// Fork: Everyone's message button on Pager: the chat icon, with the family around it in small
/// circles, as Messages shows a group. `avatar` draws one person, by their hub id, at a side.
struct PagerGroupIcon<Avatar: View>: View {
    /// The people, by hub id; the first five show.
    let ids: [String]
    /// The chat icon's diameter.
    let size: CGFloat
    @ViewBuilder let avatar: (String, CGFloat) -> Avatar

    var body: some View {
        let shown = Array(ids.prefix(5))
        // The photos half as big again as they first were, out far enough to sit round the icon and
        // near enough to stay on screen beside it.
        let small = (size * 0.72).rounded()
        let radius = size * 0.8
        ZStack {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(0.17)))
            ForEach(Array(shown.enumerated()), id: \.offset) { index, id in
                let spot = Self.spot(index, of: shown.count)
                let own = Self.scatter(id)
                let angle = (spot.angle + own.angle) * .pi / 180
                let out = radius * spot.reach * own.reach
                let photo = (small * spot.scale * own.scale).rounded()
                avatar(id, photo)
                    .frame(width: photo, height: photo)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.black, lineWidth: max(1, size * 0.045)))
                    .rotationEffect(.degrees(own.tilt))
                    .offset(x: min(max(cos(angle) * out, -radius * Self.leftmost), size * Self.rightEdge - photo / 2),
                            y: sin(angle) * out)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
    }

    /// How far left of the icon's center a photo's center goes, by the radius: no further, so none
    /// leaves the screen, the icon sitting near its edge.
    static var leftmost: CGFloat { 0.6 }

    /// How far right of the icon's center a photo's right edge goes, by the icon's width: no
    /// further, so none reaches the slider, which starts 0.735 of the icon's width right of it.
    static var rightEdge: CGFloat { 0.64 }

    /// Where the photo `index` of `count` sits: round from up and to the icon's left to up and a
    /// little to its right, in degrees, how far out by the radius, and how big. Above the icon and
    /// to its left, as the slider sits to its right. Placed for each count so that up to three
    /// never touch one another, whatever each person's own scatter; four or five pile a little.
    static func spot(_ index: Int, of count: Int) -> (angle: CGFloat, reach: CGFloat, scale: CGFloat) {
        let spots: [(CGFloat, CGFloat, CGFloat)]
        switch count {
        case ...1: spots = [(-71, 1, 1)]
        case 2: spots = [(-127, 1.02, 1), (-63, 0.99, 0.88)]
        case 3: spots = [(-130, 1.01, 0.92), (-96, 1.71, 1), (-61, 1, 0.86)]
        case 4: spots = [(-129, 1.12, 0.88), (-116, 1.8, 0.94), (-85, 1.45, 0.9), (-63, 0.93, 0.82)]
        default: spots = [(-136, 1.04, 0.84), (-120, 1.66, 0.88), (-100, 2.27, 0.9), (-85, 1.45, 0.84), (-50, 1.05, 0.78)]
        }
        let spot = spots[min(max(index, 0), spots.count - 1)]
        return (angle: spot.0, reach: spot.1, scale: spot.2)
    }

    /// A little of each person's own on top of their spot, the same on every screen and every time
    /// it draws: degrees round, how far out and how big, and its tilt.
    static func scatter(_ id: String) -> (angle: CGFloat, reach: CGFloat, scale: CGFloat, tilt: Double) {
        // FNV-1a, then mixed, so ids alike in all but a letter still land apart. Not hashValue,
        // which changes each launch.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
        hash ^= hash >> 33
        hash = hash &* 0xFF51_AFD7_ED55_8CCD
        hash ^= hash >> 33
        hash = hash &* 0xC4CE_B9FE_1A85_EC53
        hash ^= hash >> 33
        // -1 to 1, from 16 bits of the hash each.
        func unit(_ shift: UInt64) -> Double { Double((hash >> shift) & 0xFFFF) / 65535 * 2 - 1 }
        return (angle: CGFloat(unit(0) * 3),
                reach: CGFloat(1 + unit(16) * 0.03),
                scale: CGFloat(1 + unit(32) * 0.05),
                tilt: unit(48) * 10)
    }
}

