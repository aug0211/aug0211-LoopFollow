// LoopFollow
// PagerFace.swift

import CoreText
import Foundation
import SwiftUI
import UIKit

// Fork: Pager. The round Pager button, made after Walkie-Talkie's: the button's color in a soft
// diagonal gradient, a walkie-talkie in the middle, "HOLD TO TALK" curved along the top and what a
// push does, "PUSH TO PAGE" or "PUSH TO SEND", along the bottom.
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
    var top: String = "HOLD TO TALK"
    /// While waiting, what a push does.
    var curve: String = "PUSH TO PAGE"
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

/// Fork: how long a page has left: a ring that empties over its window, with the minutes left in it, the
/// same on the sender's devices and the receiver's. Past its end, it is empty and gray, and reads 0.
struct PagerCountdownRing: View {
    let start: Date
    let end: Date
    var size: CGFloat = 30
    var color: Color = .yellow

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = max(end.timeIntervalSince(start), 1)
            let left = max(end.timeIntervalSince(context.date), 0)
            let width = max(2, size * 0.12)
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: width)
                Circle()
                    .trim(from: 0, to: left / total)
                    .stroke(left > 0 ? color : Color.gray, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(Self.label(left))
                    .font(.system(size: size * 0.34, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(width)
            }
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(left > 0 ? "\(Self.spoken(left)) left" : "Expired")
        }
    }

    /// The minutes left, rounded up, "5"; "0:42" in the last minute; "0" past the end.
    static func label(_ left: TimeInterval) -> String {
        if left <= 0 { return "0" }
        let seconds = Int(left.rounded(.up))
        if seconds < 60 { return String(format: "0:%02d", seconds) }
        return "\(Int((left / 60).rounded(.up)))"
    }

    private static func spoken(_ left: TimeInterval) -> String {
        let seconds = Int(left.rounded(.up))
        return seconds < 60 ? "\(seconds) seconds" : "\(Int((left / 60).rounded(.up))) minutes"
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
                let leftLimit: CGFloat = -radius * Self.leftmost
                let rightLimit: CGFloat = size * Self.rightEdge - photo / 2
                let across: CGFloat = min(max(cos(angle) * out, leftLimit), rightLimit)
                let down: CGFloat = sin(angle) * out
                let rim: CGFloat = max(1, size * 0.045)
                avatar(id, photo)
                    .frame(width: photo, height: photo)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.black, lineWidth: rim))
                    .rotationEffect(.degrees(own.tilt))
                    .offset(x: across, y: down)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
    }

    /// How far left of the icon's center a photo's center goes, by the radius: no further, so none
    /// leaves the screen, the icon sitting near its edge.
    static var leftmost: CGFloat { 0.6 }

    /// How far right of the icon's center a photo's right edge goes, by the icon's width: no
    /// further, so none reaches what sits beside the icon, 0.735 of its width right of its center.
    static var rightEdge: CGFloat { 0.64 }

    /// Where the photo `index` of `count` sits: round from up and to the icon's left to up and a
    /// little to its right, in degrees, how far out by the radius, and how big. Above the icon and
    /// to its left, clear of what sits to its right. Placed for each count so that up to three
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

