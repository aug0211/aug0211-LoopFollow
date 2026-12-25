// LoopFollow
// HorizonPalette.swift

import SwiftUI

extension Color {
    /// 0xRRGGBB in sRGB.
    init(horizon hex: UInt32, opacity: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

/// The colors of the Horizon Home. Dark only, by design.
struct HorizonPalette {
    var ground: Color
    var text: Color
    var dim: Color
    var rule: Color
    /// The road, the marker's ring and the loop's own path.
    var mint: Color
    var low: Color
    var high: Color
    var insulin: Color
    var carb: Color
    var uam: Color
    var zt: Color
    var roadNear: Color
    var roadFar: Color
    var lane: Color
    var flag: Color
    var puck: Color
    var meal: Color

    static let day = HorizonPalette(
        ground: Color(horizon: 0x04060A),
        text: Color(horizon: 0xEEF3F7),
        dim: Color(horizon: 0x8E9BAA),
        rule: Color(horizon: 0xAAC8E6, opacity: 0.14),
        mint: Color(horizon: 0x6FF0D0),
        low: Color(horizon: 0xFF5A6A),
        high: Color(horizon: 0xF5B83D),
        insulin: Color(horizon: 0x4DA3FF),
        carb: Color(horizon: 0xFF9F45),
        uam: Color(horizon: 0xD95BF2),
        zt: Color(horizon: 0x8B7BFF),
        roadNear: Color(horizon: 0x070B11),
        roadFar: Color(horizon: 0x0A1018),
        lane: Color(horizon: 0x0C141E),
        flag: Color(horizon: 0x0A1017),
        puck: Color.white,
        meal: Color(horizon: 0xFF9F0A)
    )

    /// Red only, for a dark room.
    static let night = HorizonPalette(
        ground: Color.black,
        text: Color(horizon: 0xF0704F),
        dim: Color(horizon: 0xC9553A),
        rule: Color(horizon: 0xF0704F, opacity: 0.22),
        mint: Color(horizon: 0xD9502F),
        low: Color(horizon: 0x8A2A18),
        high: Color(horizon: 0x8A2A18),
        insulin: Color(horizon: 0xC9553A),
        carb: Color(horizon: 0xC9553A),
        uam: Color(horizon: 0xC9553A),
        zt: Color(horizon: 0xC9553A),
        roadNear: Color(horizon: 0x040100),
        roadFar: Color(horizon: 0x070201),
        lane: Color(horizon: 0x0A0302),
        flag: Color(horizon: 0x0A0302),
        puck: Color(horizon: 0xF0704F),
        meal: Color(horizon: 0xC9553A)
    )
}

enum HorizonFont {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
