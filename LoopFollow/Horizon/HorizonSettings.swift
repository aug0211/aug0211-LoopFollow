// LoopFollow
// HorizonSettings.swift

// Fork-only: the Horizon Home (glucose as a road through a 3D tunnel) and its Garage.
// Everything Horizon lives in this folder. MainHomeView only picks between the two Homes
// and GraphSettingsView only places the settings section, so upstream changes merge cleanly.

import Foundation
import SwiftUI

/// Which Home the Home tab shows. Classic is upstream's, untouched.
enum HomeStyle: String, Codable, CaseIterable, Equatable {
    case classic
    case horizon

    var displayName: String {
        switch self {
        case .classic: return "Classic"
        case .horizon: return "Horizon"
        }
    }
}

enum HorizonSettings {
    /// Classic until the switch is turned.
    static let homeStyle = StorageValue<HomeStyle>(key: "horizonHomeStyle", defaultValue: .classic)
    /// The moving chevrons on the road and the pulse under the marker.
    static let motion = StorageValue<Bool>(key: "horizonMotion", defaultValue: true)
    /// Minutes of road ahead: 60, 120 or 180.
    static let lookAhead = StorageValue<Int>(key: "horizonLookAheadMinutes", defaultValue: 180)
    /// The Garage car in place of the arrow.
    static let carOnRoad = StorageValue<Bool>(key: "horizonCarOnRoad", defaultValue: false)
    /// The saved Garage build.
    static let build = StorageValue<GarageBuild>(key: "horizonGarageBuild", defaultValue: GarageBuild())
    /// Bumped each time the road picture of the car is baked again, so Home reloads it.
    static let spriteVersion = StorageValue<Int>(key: "horizonCarSpriteVersion", defaultValue: 0)

    static let lookAheadChoices: [Int] = [60, 120, 180]
}

/// The Horizon rows of Settings > Graph.
struct HorizonSettingsSection: View {
    @ObservedObject private var homeStyle = HorizonSettings.homeStyle
    @ObservedObject private var motion = HorizonSettings.motion
    @ObservedObject private var lookAhead = HorizonSettings.lookAhead
    @ObservedObject private var carOnRoad = HorizonSettings.carOnRoad

    @State private var showGarage = false

    var body: some View {
        Section(
            header: Text("Home Style"),
            footer: Text("Classic is the graph. Horizon shows glucose as a road you drive: height is the reading, distance is time, the floor and roof are your low and high lines. Every value stays on screen in both.")
        ) {
            Picker("Home", selection: $homeStyle.value) {
                ForEach(HomeStyle.allCases, id: \.self) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.segmented)

            if homeStyle.value == .horizon {
                Picker("Road ahead", selection: $lookAhead.value) {
                    ForEach(HorizonSettings.lookAheadChoices, id: \.self) { minutes in
                        Text(minutes == 60 ? "1 hour" : "\(minutes / 60) hours").tag(minutes)
                    }
                }
                Toggle("Motion", isOn: $motion.value)
                Toggle("Drive my Garage car", isOn: $carOnRoad.value)
                Button("Open the Garage") { showGarage = true }
            }
        }
        .sheet(isPresented: $showGarage) {
            GarageView()
        }
    }
}

extension HorizonSettings {
    /// The last build of each car, by car id, so switching cars keeps what was done to each.
    static let savedBuilds = StorageValue<[String: GarageBuild]>(key: "horizonGarageSavedBuilds", defaultValue: [:])
}
