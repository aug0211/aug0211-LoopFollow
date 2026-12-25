// LoopFollow
// GarageBuild.swift

import Foundation
import SwiftUI
import UIKit

/// How the paint is finished.
enum GarageFinish: String, Codable, CaseIterable, Equatable {
    case gloss
    case metallic
    case satin
    case matte
    case chrome

    var displayName: String {
        switch self {
        case .gloss: return "Gloss"
        case .metallic: return "Metallic"
        case .satin: return "Satin"
        case .matte: return "Matte"
        case .chrome: return "Chrome"
        }
    }

    var detail: String {
        switch self {
        case .gloss: return "Solid"
        case .metallic: return "Flake"
        case .satin: return "Low sheen"
        case .matte: return "Flat"
        case .chrome: return "Mirror"
        }
    }
}

/// The car's own wheels, or one of the Garage's.
enum GarageWheelStyle: String, Codable, CaseIterable, Equatable {
    case stock
    case fiveSpoke
    case multiSpoke
    case deepDish

    var displayName: String {
        switch self {
        case .stock: return "Stock"
        case .fiveSpoke: return "Five spoke"
        case .multiSpoke: return "Multi spoke"
        case .deepDish: return "Deep dish"
        }
    }
}

enum GarageWing: String, Codable, CaseIterable, Equatable {
    case none
    case lip
    case ducktail
    case gt
    case swanNeck

    var displayName: String {
        switch self {
        case .none: return "None"
        case .lip: return "Lip"
        case .ducktail: return "Ducktail"
        case .gt: return "GT wing"
        case .swanNeck: return "Swan neck"
        }
    }
}

/// One car as built in the Garage. Every part is cosmetic and none has to be earned.
struct GarageBuild: Codable, Equatable {
    var carID: String = GarageCatalog.defaultCarID
    var paintHex: UInt32 = 0x6C7278
    var finish: GarageFinish = .gloss
    /// nil keeps the car's own wheel color.
    var rimHex: UInt32?
    /// nil keeps the car's own caliper color.
    var caliperHex: UInt32?
    var wheelStyle: GarageWheelStyle = .stock
    /// Metres, up is positive.
    var rideHeight: Double = 0
    /// Degrees; negative leans the tops of the wheels in.
    var camber: Double = 0
    /// Metres outward on each side.
    var track: Double = 0
    /// 1 is the car's own tire size.
    var tireScale: Double = 1
    /// 0 clear to 1 dark.
    var tint: Double = 0
    var wing: GarageWing = .none
    var splitter: Bool = false
    var skirts: Bool = false
    var diffuser: Bool = false
    /// The id of the car whose nose is fitted; empty for the car's own.
    var frontEnd: String = ""
    /// Materials chosen by tapping the car, for a car whose paint the Garage does not know.
    var paintMaterials: [String] = []

    var partCount: Int {
        var count = 0
        if wheelStyle != .stock { count += 1 }
        if rimHex != nil { count += 1 }
        if caliperHex != nil { count += 1 }
        if rideHeight != 0 || camber != 0 || track != 0 || tireScale != 1 { count += 1 }
        if tint > 0 { count += 1 }
        if wing != .none { count += 1 }
        if splitter { count += 1 }
        if skirts { count += 1 }
        if diffuser { count += 1 }
        if !frontEnd.isEmpty { count += 1 }
        return count
    }
}

extension UIColor {
    convenience init(garageHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

enum GaragePaint {
    /// The swatches, with names for VoiceOver.
    static let swatches: [(hex: UInt32, name: String)] = [
        (0x6C7278, "Fighter grey"),
        (0xC8102E, "Race red"),
        (0xF26A1B, "Orange"),
        (0xF2C230, "Yellow"),
        (0x7ACB2A, "Lime"),
        (0x157A6E, "Teal"),
        (0x1E4FD8, "Blue"),
        (0x6A3FD0, "Purple"),
        (0xEDEFF2, "White"),
        (0x2B2E33, "Graphite"),
        (0x0B0C0E, "Black"),
        (0x7A5C3A, "Bronze"),
    ]

    static let accents: [(hex: UInt32, name: String)] = [
        (0xD0D3D8, "Silver"),
        (0x24262A, "Gunmetal"),
        (0x0B0C0E, "Black"),
        (0xB08D57, "Bronze"),
        (0xE1171E, "Red"),
        (0xF2C230, "Yellow"),
        (0x1E4FD8, "Blue"),
        (0xF26A1B, "Orange"),
    ]
}
