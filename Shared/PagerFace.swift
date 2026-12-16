// LoopFollow
// PagerFace.swift

import SwiftUI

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

/// The round button: `middle` in the middle, given the color to draw it in, and `curve` along the bottom.
struct PagerFace<Middle: View>: View {
    let hex: String
    let diameter: CGFloat
    var curve: String = "HOLD TO PAGE"
    /// Gray, for a page that did not go out.
    var failed: Bool = false
    @ViewBuilder let middle: (Color) -> Middle

    var body: some View {
        let d = diameter
        let shades = PagerColors.shades(hex)
        let ink: Color = !failed && PagerColors.isLight(hex) ? .black : .white
        ZStack {
            if failed {
                Circle().fill(Color(white: 0.36))
            } else {
                Circle().fill(LinearGradient(colors: [Color(pagerHex: shades.light), Color(pagerHex: shades.deep)],
                                             startPoint: .bottomLeading, endPoint: .topTrailing))
            }
            middle(ink)
                .foregroundStyle(ink)
                .offset(y: -d * 0.008)
            // The letters, 13.5 pt bold on a 114 pt button, a little larger than Walkie-Talkie's 12,
            // have their middles at 71% of the radius.
            PagerCurvedLabel(text: curve, radius: d * 0.356, size: d * 0.118)
                .foregroundStyle(ink)
        }
        .frame(width: d, height: d)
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

/// Text set along the bottom of a circle, reading left to right, each letter upright toward the
/// middle, as on a round badge. Letters are spaced by their usual widths in the bold system font.
struct PagerCurvedLabel: View {
    let text: String
    /// From the circle's center to the middle of the letters.
    let radius: CGFloat
    let size: CGFloat

    var body: some View {
        let letters = Array(text)
        let widths = letters.map { Self.width(of: $0) * size }
        let total = widths.reduce(0, +)
        ZStack {
            ForEach(letters.indices, id: \.self) { i in
                // Radians from straight down, to the left for the letters before the middle.
                let angle = (total / 2 - widths[..<i].reduce(0, +) - widths[i] / 2) / radius
                Text(String(letters[i]))
                    .font(.system(size: size, weight: .bold))
                    .fixedSize()
                    .rotationEffect(.radians(angle))
                    .offset(x: -radius * sin(angle), y: radius * cos(angle))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.capitalized)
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
