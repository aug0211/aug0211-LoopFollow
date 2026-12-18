// LoopFollow
// PagerFace.swift

import CoreText
import Foundation
import SwiftUI
import UIKit

// Fork: Pager. The round Pager button, made after Walkie-Talkie's: the button's color in a soft
// diagonal gradient, a walkie-talkie in the middle and "HOLD TO PAGE" curved along the bottom.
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
    var top: String = "HOLD FOR VOICE"
    var curve: String = "TAP TO PAGE"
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
                let angle = Self.angle(index, of: shown.count)
                avatar(id, small)
                    .frame(width: small, height: small)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.black, lineWidth: max(1, size * 0.045)))
                    .offset(x: cos(angle) * radius, y: sin(angle) * radius)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
    }

    /// Spread over the top of the icon, from up and to its left round to its right: none so far
    /// left that it leaves the screen, the icon sitting near its edge.
    static func angle(_ index: Int, of count: Int) -> CGFloat {
        let start = -125.0 * Double.pi / 180
        let end = 0.0
        guard count > 1 else { return CGFloat(-90.0 * Double.pi / 180) }
        return CGFloat(start + (end - start) * Double(index) / Double(count - 1))
    }
}

