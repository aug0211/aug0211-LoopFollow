// LoopFollow
// GarageCatalog.swift

import Foundation

struct GarageWheelSpot: Equatable {
    let x: Double
    let z: Double
    let radius: Double
    let width: Double
}

/// Where a car's wheels are, in metres, with the car centred, its front toward +z.
struct GarageWheels: Equatable {
    let frontZ: Double
    let rearZ: Double
    let frontX: Double
    let rearX: Double
    let frontRadius: Double
    let rearRadius: Double
    let frontWidth: Double
    let rearWidth: Double

    /// Front then rear, the +x side first.
    var all: [GarageWheelSpot] {
        [
            GarageWheelSpot(x: frontX, z: frontZ, radius: frontRadius, width: frontWidth),
            GarageWheelSpot(x: -frontX, z: frontZ, radius: frontRadius, width: frontWidth),
            GarageWheelSpot(x: rearX, z: rearZ, radius: rearRadius, width: rearWidth),
            GarageWheelSpot(x: -rearX, z: rearZ, radius: rearRadius, width: rearWidth),
        ]
    }
}

/// Where bolt-on parts mount, in the same space.
struct GarageAnchors: Equatable {
    let halfWidth: Double
    /// Top of the tail, where a wing stands.
    let deckY: Double
    let noseZ: Double
    let tailZ: Double
    /// Underside of the nose and of the tail.
    let noseY: Double
    let tailBottomY: Double
    let sillY: Double
}

/// Another car's nose on this one: everything ahead of the front wheels below the lamps, and
/// the grille between them, is drawn from the donor's model in place of this car's own.
struct GarageFrontSwap: Equatable {
    let donorID: String
    let name: String
    /// Ahead of this, in metres from the car's centre.
    let cutZ: Double
    /// Below this everywhere, and below `centreTopY` within `centreHalfWidth` of the middle.
    let cutY: Double
    let centreHalfWidth: Double
    let centreTopY: Double
}

struct GarageCredit: Equatable {
    let title: String
    let author: String
    let license: String
    let url: String
}

struct GarageCar: Identifiable, Equatable {
    let id: String
    let make: String
    let name: String
    let year: String
    let tag: String
    /// What the model is, where it is not exactly the car named.
    let note: String
    /// The model's file in the app, without its extension.
    let file: String
    /// Real length in metres; the model is scaled to it.
    let length: Double
    /// The model was saved with z up.
    let upIsZ: Bool
    /// The model's front points toward -z.
    let frontIsNegativeZ: Bool
    /// Lowercased pieces of material or part names: what takes the paint, and so on.
    let paintKeys: [String]
    let paintExclude: [String]
    let glassKeys: [String]
    let rimKeys: [String]
    let caliperKeys: [String]
    let wheels: GarageWheels?
    let anchors: GarageAnchors
    let credit: GarageCredit
    var frontSwap: GarageFrontSwap?

    var modelURL: URL? {
        Bundle.main.url(forResource: file, withExtension: "usdz")
    }

    var isInstalled: Bool { modelURL != nil }

    var title: String { make + " " + name }
}

/// The cars. Measurements were taken from each model once it stood at its real length.
enum GarageCatalog {
    static let defaultCarID = "mach1"

    private static let ccBy = "CC Attribution"
    private static let ccByNcSa = "CC Attribution-NonCommercial-ShareAlike"
    private static let commonExclude = ["trim", "interior", "plastic"]

    static let cars: [GarageCar] = [
        GarageCar(
            id: "taurus", make: "Ford", name: "Taurus Wagon", year: "1998", tag: "Sleeper",
            note: "The wagon body of 1996 to 1999. This model keeps its factory wheel covers in its own colors; the wheel styles replace them.",
            file: "garage-taurus", length: 5.07, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["carpaint"], paintExclude: commonExclude, glassKeys: ["windowglass"], rimKeys: [], caliperKeys: [],
            wheels: GarageWheels(frontZ: 1.34, rearZ: -1.295, frontX: 0.73, rearX: 0.73, frontRadius: 0.33, rearRadius: 0.33, frontWidth: 0.24, rearWidth: 0.24),
            anchors: GarageAnchors(halfWidth: 0.95, deckY: 1.28, noseZ: 2.53, tailZ: -2.53, noseY: 0.24, tailBottomY: 0.31, sillY: 0.29),
            credit: GarageCredit(title: "1997 Ford Taurus Wagon", author: "teenlin3", license: ccBy, url: "https://sketchfab.com/3d-models/1997-ford-taurus-wagon-718d899b4d304660b690b4f509aa42ba")
        ),
        GarageCar(
            id: "rsx", make: "Acura", name: "RSX Type-S", year: "2004", tag: "Sport compact",
            note: "",
            file: "garage-rsx", length: 4.374, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["carpaint"], paintExclude: commonExclude, glassKeys: ["window"], rimKeys: ["rim_main"], caliperKeys: ["caliper"],
            wheels: GarageWheels(frontZ: 1.29, rearZ: -1.28, frontX: 0.75, rearX: 0.75, frontRadius: 0.32, rearRadius: 0.32, frontWidth: 0.20, rearWidth: 0.20),
            anchors: GarageAnchors(halfWidth: 0.86, deckY: 1.11, noseZ: 2.19, tailZ: -2.19, noseY: 0.24, tailBottomY: 0.25, sillY: 0.29),
            credit: GarageCredit(title: "2004 Acura RSX Type-S", author: "Ddiaz Design", license: ccByNcSa, url: "https://sketchfab.com/3d-models/2004-acura-rsx-type-s-17cd7279a8804744bec6f297d067843e")
        ),
        GarageCar(
            id: "jeep", make: "Jeep", name: "Wrangler Rubicon", year: "2023", tag: "4-door 4x4",
            note: "Modelled as the Rubicon 392, the same four-door body.",
            file: "garage-jeep", length: 4.882, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["jmi_1355060001"], paintExclude: commonExclude, glassKeys: ["glass"], rimKeys: ["jmi_rim"], caliperKeys: ["changea_brake"],
            wheels: GarageWheels(frontZ: 1.68, rearZ: -1.32, frontX: 0.82, rearX: 0.82, frontRadius: 0.43, rearRadius: 0.43, frontWidth: 0.31, rearWidth: 0.31),
            anchors: GarageAnchors(halfWidth: 0.85, deckY: 1.84, noseZ: 2.44, tailZ: -2.44, noseY: 0.54, tailBottomY: 0.66, sillY: 0.60),
            credit: GarageCredit(title: "2023 Jeep Wrangler Rubicon 392 20th Anniversary", author: "Ddiaz Design", license: ccByNcSa, url: "https://sketchfab.com/3d-models/2023-jeep-wrangler-rubicon-392-20th-anniversary-7247a74596224c3dadc219836430279c")
        ),
        GarageCar(
            id: "x5", make: "BMW", name: "X5", year: "2024", tag: "Super SUV",
            note: "The LCI body, modelled as the xDrive40i.",
            file: "garage-x5", length: 4.935, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["carpaint"], paintExclude: commonExclude, glassKeys: ["windows"], rimKeys: [], caliperKeys: [],
            wheels: GarageWheels(frontZ: 1.59, rearZ: -1.39, frontX: 0.84, rearX: 0.83, frontRadius: 0.38, rearRadius: 0.38, frontWidth: 0.28, rearWidth: 0.32),
            anchors: GarageAnchors(halfWidth: 0.97, deckY: 1.62, noseZ: 2.47, tailZ: -2.47, noseY: 0.30, tailBottomY: 0.34, sillY: 0.27),
            credit: GarageCredit(title: "2024 BMW X5 xDrive40i", author: "Ddiaz Design", license: ccByNcSa, url: "https://sketchfab.com/3d-models/2024-bmw-x5-xdrive40i-b453ba441ff04f9290955d09c3d46b9f")
        ),
        GarageCar(
            id: "mach1", make: "Ford", name: "Mustang Mach 1", year: "2021", tag: "Muscle",
            note: "",
            file: "garage-mach1", length: 4.797, upIsZ: false, frontIsNegativeZ: true,
            paintKeys: ["paint_material"], paintExclude: commonExclude, glassKeys: ["window"], rimKeys: ["wheel1a", "wheel2a"], caliperKeys: ["calliper"],
            wheels: GarageWheels(frontZ: 1.39, rearZ: -1.28, frontX: 0.79, rearX: 0.81, frontRadius: 0.34, rearRadius: 0.35, frontWidth: 0.28, rearWidth: 0.29),
            anchors: GarageAnchors(halfWidth: 0.92, deckY: 0.99, noseZ: 2.40, tailZ: -2.40, noseY: 0.14, tailBottomY: 0.21, sillY: 0.21),
            credit: GarageCredit(title: "2021 Ford Mustang Mach 1", author: "Galaxy Car Showroom (adrianaflak09)", license: ccBy, url: "https://sketchfab.com/3d-models/2021-ford-mustang-mach-1-2bde3679a8674ac79d726cf6045914bc"),
            frontSwap: GarageFrontSwap(donorID: "gt500", name: "Shelby GT500", cutZ: 1.82, cutY: 0.60, centreHalfWidth: 0.55, centreTopY: 0.80)
        ),
        GarageCar(
            id: "gt500", make: "Ford", name: "Shelby GT500", year: "2020", tag: "Muscle",
            note: "",
            file: "garage-gt500", length: 4.831, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["paint_material"], paintExclude: commonExclude, glassKeys: ["window"], rimKeys: ["wheel1a", "wheel2a"], caliperKeys: ["calliper"],
            wheels: GarageWheels(frontZ: 1.43, rearZ: -1.29, frontX: 0.81, rearX: 0.80, frontRadius: 0.35, rearRadius: 0.35, frontWidth: 0.33, rearWidth: 0.34),
            anchors: GarageAnchors(halfWidth: 0.93, deckY: 1.01, noseZ: 2.42, tailZ: -2.42, noseY: 0.14, tailBottomY: 0.23, sillY: 0.23),
            credit: GarageCredit(title: "2020 Ford Mustang Shelby GT500", author: "Ddiaz Design", license: ccByNcSa, url: "https://sketchfab.com/3d-models/2020-ford-mustang-shelby-gt500-5e864cfc33294b34b7a43c96646bc9f4")
        ),
        GarageCar(
            id: "gt3", make: "Porsche", name: "911 GT3", year: "2022", tag: "Track",
            note: "",
            file: "garage-gt3", length: 4.573, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["paint_material"], paintExclude: commonExclude, glassKeys: ["window"], rimKeys: ["wheel1a", "wheel2a"], caliperKeys: ["calliper"],
            wheels: GarageWheels(frontZ: 1.24, rearZ: -1.21, frontX: 0.79, rearX: 0.77, frontRadius: 0.35, rearRadius: 0.37, frontWidth: 0.28, rearWidth: 0.35),
            anchors: GarageAnchors(halfWidth: 0.93, deckY: 1.12, noseZ: 2.29, tailZ: -2.29, noseY: 0.12, tailBottomY: 0.17, sillY: 0.23),
            credit: GarageCredit(title: "2022 Porsche 911 GT3 (992)", author: "Ddiaz Design", license: ccByNcSa, url: "https://sketchfab.com/3d-models/2022-porsche-911-gt3-992-ba01afbaf32846e598db315be3507db3")
        ),
        GarageCar(
            id: "eclipse", make: "Mitsubishi", name: "Eclipse GSX", year: "1999", tag: "Tuner",
            note: "The 1997 to 1999 body, with the factory hoop spoiler.",
            file: "garage-eclipse", length: 4.380, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["carpaint", "gsxphong2sg", "gsxphong10sg"], paintExclude: commonExclude, glassKeys: ["glass_window"], rimKeys: ["wheel1a"], caliperKeys: ["calliper"],
            wheels: GarageWheels(frontZ: 1.25, rearZ: -1.28, frontX: 0.75, rearX: 0.75, frontRadius: 0.32, rearRadius: 0.32, frontWidth: 0.26, rearWidth: 0.26),
            anchors: GarageAnchors(halfWidth: 0.88, deckY: 0.96, noseZ: 2.19, tailZ: -2.19, noseY: 0.15, tailBottomY: 0.26, sillY: 0.16),
            credit: GarageCredit(title: "1999 Mitsubishi Eclipse GSX", author: "Ddiaz Design", license: ccByNcSa, url: "https://sketchfab.com/3d-models/1999-mitsubishi-eclipse-gsx-38ea726a6aae496981069cdfdb140adc")
        ),
        GarageCar(
            id: "svj", make: "Lamborghini", name: "Aventador SVJ", year: "2019", tag: "Hypercar",
            note: "",
            file: "garage-svj", length: 4.943, upIsZ: false, frontIsNegativeZ: false,
            paintKeys: ["red_paint"], paintExclude: commonExclude, glassKeys: ["window"], rimKeys: ["wheel1a", "wheel2a"], caliperKeys: ["calliper"],
            wheels: GarageWheels(frontZ: 1.24, rearZ: -1.46, frontX: 0.87, rearX: 0.83, frontRadius: 0.33, rearRadius: 0.36, frontWidth: 0.24, rearWidth: 0.36),
            anchors: GarageAnchors(halfWidth: 0.99, deckY: 1.03, noseZ: 2.47, tailZ: -2.47, noseY: 0.10, tailBottomY: 0.30, sillY: 0.13),
            credit: GarageCredit(title: "2019 Lamborghini Aventador SVJ", author: "Ddiaz Design", license: ccBy, url: "https://sketchfab.com/3d-models/2019-lamborghini-aventador-svj-1910d24bbad34fdda0c4fe30f01b3cc1")
        ),
    ]

    static func car(_ id: String) -> GarageCar {
        cars.first(where: { $0.id == id }) ?? cars.first(where: { $0.id == defaultCarID }) ?? cars[0]
    }
}
