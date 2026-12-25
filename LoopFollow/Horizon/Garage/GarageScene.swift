// LoopFollow
// GarageScene.swift

import SceneKit
import simd
import SwiftUI
import UIKit

/// The Garage's 3D scene: loads a car's model, stands it on the turntable at its real size,
/// and applies a build to it (paint, wheels, stance, aero).
final class GarageSceneController: ObservableObject {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    weak var view: SCNView?

    @Published private(set) var loaded = false
    @Published private(set) var loadError: String?
    @Published private(set) var knowsPaint = true

    private(set) var car: GarageCar?

    /// Car space: metres, the front toward +z, the ground at y 0.
    private let carRoot = SCNNode()
    /// Moves with the ride height; the model and the bolt-on parts hang from it.
    private let bodyNode = SCNNode()
    /// Scale and centring of the imported model.
    private let fitNode = SCNNode()
    /// Orientation of the imported model.
    private let modelNode = SCNNode()
    private let addOns = SCNNode()
    /// A second car's model, shown only where its nose replaces this car's.
    private let donorFit = SCNNode()
    private let donorModel = SCNNode()
    private var donorID = ""
    private var donorMaterials: [SCNMaterial] = []
    private var donorPaint: [SCNMaterial] = []
    private let floorNode = SCNNode()
    /// Front left, front right, rear left, rear right.
    private var pivots: [SCNNode] = []
    private var stockWheelParts: [[SCNNode]] = [[], [], [], []]
    private var customWheels: [SCNNode?] = [nil, nil, nil, nil]

    private struct Original {
        let diffuse: Any?
        let multiply: Any?
        let metalness: Any?
        let roughness: Any?
        let transparency: CGFloat
        let lightingModel: SCNMaterial.LightingModel
    }

    private var originals: [ObjectIdentifier: Original] = [:]
    private var paintMaterials: [SCNMaterial] = []
    private var glassMaterials: [SCNMaterial] = []
    private var rimMaterials: [SCNMaterial] = []
    private var caliperMaterials: [SCNMaterial] = []
    private var allMaterials: [SCNMaterial] = []
    private var lastBuild: GarageBuild?

    init() {
        buildStage()
    }

    // MARK: - Stage

    private func buildStage() {
        scene.background.contents = UIColor(red: 0.016, green: 0.024, blue: 0.039, alpha: 1)
        scene.lightingEnvironment.contents = GarageSceneController.studioImage()
        scene.lightingEnvironment.intensity = 1.5

        let floor = SCNFloor()
        floor.reflectivity = 0.22
        floor.reflectionFalloffEnd = 2.5
        let floorMaterial = SCNMaterial()
        floorMaterial.lightingModel = .physicallyBased
        floorMaterial.diffuse.contents = UIColor(white: 0.035, alpha: 1)
        floorMaterial.roughness.contents = NSNumber(value: 0.35)
        floor.materials = [floorMaterial]
        floorNode.geometry = floor
        scene.rootNode.addChildNode(floorNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        key.castsShadow = true
        key.shadowRadius = 6
        key.shadowSampleCount = 8
        key.shadowColor = UIColor(white: 0, alpha: 0.6)
        key.shadowMode = .deferred
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.simdEulerAngles = SIMD3<Float>(-1.05, 0.6, 0)
        scene.rootNode.addChildNode(keyNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 160
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let camera = SCNCamera()
        camera.fieldOfView = 32
        camera.zNear = 0.1
        camera.zFar = 200
        camera.wantsHDR = true
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        scene.rootNode.addChildNode(carRoot)
        carRoot.addChildNode(bodyNode)
        bodyNode.addChildNode(fitNode)
        bodyNode.addChildNode(addOns)
        bodyNode.addChildNode(donorFit)
        donorFit.addChildNode(donorModel)
        fitNode.addChildNode(modelNode)
        look(.front, animated: false)
    }

    /// A simple studio to reflect: a dark room with soft light panels overhead and to the sides.
    private static func studioImage() -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [UIColor(white: 0.55, alpha: 1).cgColor, UIColor(white: 0.10, alpha: 1).cgColor, UIColor(white: 0.02, alpha: 1).cgColor] as CFArray
            let space = CGColorSpaceCreateDeviceRGB()
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.5, 1]) {
                cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            }
            UIColor(white: 1, alpha: 1).setFill()
            for x in stride(from: CGFloat(40), to: size.width, by: 256) {
                cg.fill(CGRect(x: x, y: 60, width: 150, height: 46))
            }
            UIColor(white: 0.85, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 196, width: size.width, height: 10))
        }
    }

    // MARK: - Loading

    func load(_ car: GarageCar) {
        self.car = car
        loaded = false
        loadError = nil
        lastBuild = nil
        for child in modelNode.childNodes { child.removeFromParentNode() }
        for pivot in pivots { pivot.removeFromParentNode() }
        for child in addOns.childNodes { child.removeFromParentNode() }
        pivots = []
        stockWheelParts = [[], [], [], []]
        customWheels = [nil, nil, nil, nil]
        originals = [:]
        paintMaterials = []
        glassMaterials = []
        rimMaterials = []
        caliperMaterials = []
        allMaterials = []
        fitNode.simdScale = SIMD3<Float>(repeating: 1)
        fitNode.simdPosition = SIMD3<Float>(repeating: 0)
        bodyNode.simdPosition = SIMD3<Float>(repeating: 0)
        modelNode.simdOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))

        clearDonor()
        if let problem = GarageSceneController.place(car, model: modelNode, fit: fitNode, in: carRoot) {
            loadError = problem
            return
        }

        collectMaterials(car)
        separateWheels(car)
        loaded = true
    }

    /// Imports a car's model under `model`, stands it up, points it forward and scales and
    /// centres it through `fit`. Returns what went wrong, or nil.
    private static func place(_ car: GarageCar, model: SCNNode, fit: SCNNode, in space: SCNNode) -> String? {
        for child in model.childNodes { child.removeFromParentNode() }
        fit.simdScale = SIMD3<Float>(repeating: 1)
        fit.simdPosition = SIMD3<Float>(repeating: 0)
        model.simdOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        guard let url = car.modelURL else {
            return "This car's model is not in this build."
        }
        let imported: SCNScene
        do {
            imported = try SCNScene(url: url, options: nil)
        } catch {
            return "The model could not be opened."
        }
        let children = imported.rootNode.childNodes
        for child in children {
            model.addChildNode(child)
        }
        var turn = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        if car.upIsZ {
            turn = simd_quatf(angle: -Float.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        }
        model.simdOrientation = turn
        guard var box = bounds(of: model, in: space) else {
            return "The model has nothing to show."
        }
        if box.max.x - box.min.x > box.max.z - box.min.z {
            turn = simd_quatf(angle: -Float.pi / 2, axis: SIMD3<Float>(0, 1, 0)) * turn
        }
        if car.frontIsNegativeZ {
            turn = simd_quatf(angle: Float.pi, axis: SIMD3<Float>(0, 1, 0)) * turn
        }
        model.simdOrientation = turn
        if let turned = bounds(of: model, in: space) {
            box = turned
        }
        let length = max(box.max.z - box.min.z, 0.0001)
        let scale = Float(car.length) / length
        fit.simdScale = SIMD3<Float>(repeating: scale)
        fit.simdPosition = SIMD3<Float>(
            -(box.min.x + box.max.x) / 2 * scale,
            -box.min.y * scale,
            -(box.min.z + box.max.z) / 2 * scale
        )
        return nil
    }

    // MARK: - Another car's nose

    /// Draws only part of a material: with `gDonor` 0 everything but the nose region, with 1
    /// only the nose region. The region is given in the car's own space.
    private static let noseCut = """
    #pragma arguments
    float gCutZ;
    float gCutY;
    float gHalf;
    float gTop;
    float gLift;
    float gDonor;

    #pragma body
    float4 gWorld = scn_frame.inverseViewTransform * float4(_surface.position, 1.0);
    float gHeight = gWorld.y - gLift;
    bool gNose = (gWorld.z > gCutZ) && ((gHeight < gCutY) || ((abs(gWorld.x) < gHalf) && (gHeight < gTop)));
    if ((gDonor > 0.5 && !gNose) || (gDonor < 0.5 && gNose)) {
        discard_fragment();
    }
    """

    private func clearDonor() {
        for child in donorModel.childNodes { child.removeFromParentNode() }
        donorID = ""
        donorMaterials = []
        donorPaint = []
        for material in allMaterials { material.shaderModifiers = nil }
    }

    private func applyFrontEnd(_ build: GarageBuild, car: GarageCar) {
        guard let swap = car.frontSwap, build.frontEnd == swap.donorID, let wheels = car.wheels else {
            if !donorID.isEmpty { clearDonor() }
            return
        }
        let donor = GarageCatalog.car(swap.donorID)
        if donorID != donor.id {
            clearDonor()
            if GarageSceneController.place(donor, model: donorModel, fit: donorFit, in: carRoot) != nil {
                clearDonor()
                return
            }
            // The two cars line up at their front axles.
            if let donorWheels = donor.wheels {
                donorFit.simdPosition.z += Float(wheels.frontZ - donorWheels.frontZ)
            }
            var seen = Set<ObjectIdentifier>()
            donorModel.enumerateHierarchy { node, _ in
                guard let geometry = node.geometry else { return }
                for material in geometry.materials {
                    let id = ObjectIdentifier(material)
                    if seen.contains(id) { continue }
                    seen.insert(id)
                    self.donorMaterials.append(material)
                    let names = [(material.name ?? "").lowercased(), (node.name ?? "").lowercased(), (node.parent?.name ?? "").lowercased()]
                    if !self.matches(donor.paintExclude, names), self.matches(donor.paintKeys, names) {
                        self.donorPaint.append(material)
                    }
                }
            }
            donorID = donor.id
        }
        let lift = bodyNode.simdPosition.y
        for (materials, flag) in [(allMaterials, 0.0), (donorMaterials, 1.0)] {
            for material in materials {
                if material.shaderModifiers == nil {
                    material.shaderModifiers = [.surface: GarageSceneController.noseCut]
                }
                material.setValue(NSNumber(value: swap.cutZ), forKey: "gCutZ")
                material.setValue(NSNumber(value: swap.cutY), forKey: "gCutY")
                material.setValue(NSNumber(value: swap.centreHalfWidth), forKey: "gHalf")
                material.setValue(NSNumber(value: swap.centreTopY), forKey: "gTop")
                material.setValue(NSNumber(value: lift), forKey: "gLift")
                material.setValue(NSNumber(value: flag), forKey: "gDonor")
            }
        }
    }

    /// The box around every piece of geometry under a node, in another node's space.
    static func bounds(of node: SCNNode, in space: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var lo = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        var found = false
        node.enumerateHierarchy { child, _ in
            guard let box = GarageSceneController.geometryBounds(of: child, in: space) else { return }
            lo = simd_min(lo, box.min)
            hi = simd_max(hi, box.max)
            found = true
        }
        return found ? (lo, hi) : nil
    }

    /// The box around one node's own geometry, in another node's space.
    static func geometryBounds(of node: SCNNode, in space: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        guard let geometry = node.geometry else { return nil }
        let (a, b) = geometry.boundingBox
        if a.x > b.x { return nil }
        var lo = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        for x in [a.x, b.x] {
            for y in [a.y, b.y] {
                for z in [a.z, b.z] {
                    let p = node.convertPosition(SCNVector3(x, y, z), to: space)
                    let v = SIMD3<Float>(p.x, p.y, p.z)
                    lo = simd_min(lo, v)
                    hi = simd_max(hi, v)
                }
            }
        }
        return (lo, hi)
    }

    private func matches(_ keys: [String], _ names: [String]) -> Bool {
        for key in keys {
            for name in names where name.contains(key) { return true }
        }
        return false
    }

    /// Sorts the model's materials into paint, glass, wheels and calipers by their names.
    private func collectMaterials(_ car: GarageCar) {
        var seen = Set<ObjectIdentifier>()
        modelNode.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            let nodeName = (node.name ?? "").lowercased()
            let parentName = (node.parent?.name ?? "").lowercased()
            let grandName = (node.parent?.parent?.name ?? "").lowercased()
            for material in geometry.materials {
                let id = ObjectIdentifier(material)
                if seen.contains(id) { continue }
                seen.insert(id)
                self.allMaterials.append(material)
                self.originals[id] = Original(
                    diffuse: material.diffuse.contents,
                    multiply: material.multiply.contents,
                    metalness: material.metalness.contents,
                    roughness: material.roughness.contents,
                    transparency: material.transparency,
                    lightingModel: material.lightingModel
                )
                let names = [(material.name ?? "").lowercased(), nodeName, parentName, grandName]
                if self.matches(car.paintExclude, names) {
                    continue
                }
                if self.matches(car.paintKeys, names) {
                    self.paintMaterials.append(material)
                } else if self.matches(car.glassKeys, names) {
                    self.glassMaterials.append(material)
                } else if self.matches(car.caliperKeys, names) {
                    self.caliperMaterials.append(material)
                } else if self.matches(car.rimKeys, names) {
                    self.rimMaterials.append(material)
                }
            }
        }
        knowsPaint = !paintMaterials.isEmpty
    }

    /// Moves each wheel's pieces under a pivot at the wheel's centre, so ride height, camber,
    /// track and tire size can be set without touching the body.
    private func separateWheels(_ car: GarageCar) {
        guard let spots = car.wheels else { return }
        let all = spots.all
        for spot in all {
            let pivot = SCNNode()
            pivot.simdPosition = SIMD3<Float>(Float(spot.x), Float(spot.radius), Float(spot.z))
            carRoot.addChildNode(pivot)
            pivots.append(pivot)
        }
        var parts: [(node: SCNNode, wheel: Int)] = []
        modelNode.enumerateHierarchy { node, _ in
            guard let box = GarageSceneController.geometryBounds(of: node, in: self.carRoot) else { return }
            let centre = (box.min + box.max) / 2
            let half = (box.max - box.min) / 2
            for (index, spot) in all.enumerated() {
                let r = Float(spot.radius)
                let side: Float = spot.x > 0 ? 1 : -1
                if abs(centre.z - Float(spot.z)) > r * 0.5 { continue }
                if abs(centre.y - r) > r * 0.5 { continue }
                if centre.x * side < Float(abs(spot.x)) - 0.35 { continue }
                if half.y > r * 1.25 || half.z > r * 1.25 || half.x > 0.45 { continue }
                parts.append((node, index))
                break
            }
        }
        let chosen = Set(parts.map { ObjectIdentifier($0.node) })
        for part in parts {
            // A piece under another wheel piece moves with it.
            var ancestor = part.node.parent
            var nested = false
            while let current = ancestor {
                if chosen.contains(ObjectIdentifier(current)) {
                    nested = true
                    break
                }
                ancestor = current.parent
            }
            if nested { continue }
            let world = part.node.simdWorldTransform
            pivots[part.wheel].addChildNode(part.node)
            part.node.simdWorldTransform = world
            stockWheelParts[part.wheel].append(part.node)
        }
    }

    /// True when the car's wheels could be told from its body, so stance and wheel swaps work.
    var hasSeparateWheels: Bool {
        if pivots.count != 4 { return false }
        return !stockWheelParts.contains(where: { $0.isEmpty })
    }

    // MARK: - Applying a build

    func apply(_ build: GarageBuild) {
        guard loaded, let car else { return }
        applyPaint(build)
        applyWheelColors(build)
        applyTint(build)
        applyStance(build, car: car)
        applyFrontEnd(build, car: car)
        applyPaint(build)
        applyAero(build, car: car)
        lastBuild = build
    }

    private func applyPaint(_ build: GarageBuild) {
        var targets = paintMaterials + donorPaint
        if !build.paintMaterials.isEmpty {
            for material in allMaterials where build.paintMaterials.contains(material.name ?? "") {
                if !targets.contains(where: { $0 === material }) { targets.append(material) }
            }
        }
        var color = UIColor(garageHex: build.paintHex)
        var metal: Double = 0
        var rough: Double = 0.28
        var coat: Double = 1
        switch build.finish {
        case .gloss:
            break
        case .metallic:
            metal = 0.6
            rough = 0.32
        case .satin:
            rough = 0.55
            coat = 0.25
        case .matte:
            rough = 0.9
            coat = 0
        case .chrome:
            color = UIColor(white: 0.92, alpha: 1)
            metal = 1
            rough = 0.04
            coat = 0
        }
        for material in targets {
            material.lightingModel = .physicallyBased
            material.diffuse.contents = color
            material.metalness.contents = NSNumber(value: metal)
            material.roughness.contents = NSNumber(value: rough)
            material.clearCoat.contents = NSNumber(value: coat)
            material.clearCoatRoughness.contents = NSNumber(value: 0.06)
        }
    }

    private func applyWheelColors(_ build: GarageBuild) {
        for material in rimMaterials {
            if let hex = build.rimHex {
                material.multiply.contents = UIColor(garageHex: hex)
            } else if let original = originals[ObjectIdentifier(material)] {
                material.multiply.contents = original.multiply
            }
        }
        for material in caliperMaterials {
            if let hex = build.caliperHex {
                material.diffuse.contents = UIColor(garageHex: hex)
            } else if let original = originals[ObjectIdentifier(material)] {
                material.diffuse.contents = original.diffuse
            }
        }
    }

    private func applyTint(_ build: GarageBuild) {
        for material in glassMaterials {
            guard let original = originals[ObjectIdentifier(material)] else { continue }
            if build.tint > 0 {
                material.multiply.contents = UIColor(white: CGFloat(1 - 0.85 * build.tint), alpha: 1)
                material.transparency = min(1, original.transparency + CGFloat(build.tint) * (1 - original.transparency))
            } else {
                material.multiply.contents = original.multiply
                material.transparency = original.transparency
            }
        }
    }

    private func applyStance(_ build: GarageBuild, car: GarageCar) {
        guard let spots = car.wheels, hasSeparateWheels else {
            bodyNode.simdPosition = SIMD3<Float>(0, 0, 0)
            return
        }
        let all = spots.all
        let tire = Float(build.tireScale)
        let grow = Float(spots.frontRadius) * (tire - 1)
        bodyNode.simdPosition = SIMD3<Float>(0, Float(build.rideHeight) + grow, 0)
        for (index, pivot) in pivots.enumerated() {
            let spot = all[index]
            let side: Float = spot.x > 0 ? 1 : -1
            pivot.simdPosition = SIMD3<Float>(Float(spot.x) + side * Float(build.track), Float(spot.radius) * tire, Float(spot.z))
            pivot.simdScale = SIMD3<Float>(repeating: tire)
            pivot.simdEulerAngles = SIMD3<Float>(0, 0, side * Float(-build.camber) * Float.pi / 180)
            let custom = build.wheelStyle != .stock
            for part in stockWheelParts[index] { part.isHidden = custom }
            let styleChanged = lastBuild?.wheelStyle != build.wheelStyle || lastBuild?.rimHex != build.rimHex || lastBuild?.caliperHex != build.caliperHex
            if styleChanged || (custom && customWheels[index] == nil) {
                customWheels[index]?.removeFromParentNode()
                customWheels[index] = nil
                if custom {
                    let wheel = GarageParts.wheel(
                        style: build.wheelStyle,
                        radius: Float(spot.radius),
                        width: Float(spot.width),
                        side: side,
                        rim: UIColor(garageHex: build.rimHex ?? 0xC9CCD1),
                        caliper: UIColor(garageHex: build.caliperHex ?? 0xC8102E)
                    )
                    pivot.addChildNode(wheel)
                    customWheels[index] = wheel
                }
            }
        }
    }

    private func applyAero(_ build: GarageBuild, car: GarageCar) {
        let changed = lastBuild == nil
            || lastBuild?.wing != build.wing
            || lastBuild?.splitter != build.splitter
            || lastBuild?.skirts != build.skirts
            || lastBuild?.diffuser != build.diffuser
        if !changed { return }
        for child in addOns.childNodes { child.removeFromParentNode() }
        if let wing = GarageParts.wing(build.wing, car: car) { addOns.addChildNode(wing) }
        if build.splitter { addOns.addChildNode(GarageParts.splitter(car: car)) }
        if build.skirts { addOns.addChildNode(GarageParts.skirts(car: car)) }
        if build.diffuser { addOns.addChildNode(GarageParts.diffuser(car: car)) }
    }

    // MARK: - Picking paint by touch

    /// The name of the material under a point of the view, for a car whose paint is not known.
    func materialName(at point: CGPoint) -> String? {
        guard let view else { return nil }
        let hits = view.hitTest(point, options: [SCNHitTestOption.searchMode: NSNumber(value: SCNHitTestSearchMode.closest.rawValue)])
        guard let hit = hits.first, let geometry = hit.node.geometry else { return nil }
        let materials = geometry.materials
        if materials.isEmpty { return nil }
        let index = min(max(hit.geometryIndex, 0), materials.count - 1)
        return materials[index].name
    }

    // MARK: - Camera

    enum ViewPoint: String, CaseIterable {
        case front
        case side
        case rear
        case top

        var displayName: String { rawValue.uppercased() }
    }

    func look(_ point: ViewPoint, animated: Bool = true) {
        let position: SIMD3<Float>
        switch point {
        case .front: position = SIMD3<Float>(-4.6, 1.55, 6.2)
        case .side: position = SIMD3<Float>(-8.2, 1.25, 0.2)
        case .rear: position = SIMD3<Float>(4.4, 1.7, -6.4)
        case .top: position = SIMD3<Float>(-0.6, 9.4, -0.4)
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.6 : 0
        cameraNode.simdPosition = position
        cameraNode.simdLook(at: SIMD3<Float>(0, 0.55, 0))
        SCNTransaction.commit()
        view?.pointOfView = cameraNode
    }

    // MARK: - The road picture

    /// The car as the tunnel's chase view sees it: from behind and to one side, on nothing.
    func bakeSprite() -> UIImage? {
        guard loaded else { return nil }
        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = scene
        let node = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 24
        camera.zNear = 0.1
        camera.zFar = 100
        node.camera = camera
        let distance: Float = 10.5
        node.simdPosition = SIMD3<Float>(-0.663 * distance, 1.45, -0.749 * distance)
        scene.rootNode.addChildNode(node)
        node.simdLook(at: SIMD3<Float>(0, 0.6, 0))
        renderer.pointOfView = node
        let background = scene.background.contents
        scene.background.contents = UIColor.clear
        floorNode.isHidden = true
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 900, height: 600), antialiasingMode: .multisampling4X)
        floorNode.isHidden = false
        scene.background.contents = background
        node.removeFromParentNode()
        return GarageSprite.trimmed(image)
    }
}

/// The SceneKit view in SwiftUI: drag to orbit, pinch to zoom.
struct GarageSceneContainer: UIViewRepresentable {
    let controller: GarageSceneController
    var onTap: ((CGPoint) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = controller.scene
        view.pointOfView = controller.cameraNode
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor(red: 0.016, green: 0.024, blue: 0.039, alpha: 1)
        view.defaultCameraController.maximumVerticalAngle = 85
        view.defaultCameraController.minimumVerticalAngle = 2
        view.isAccessibilityElement = true
        view.accessibilityLabel = "The car, in 3D. Drag to turn it."
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        view.addGestureRecognizer(tap)
        controller.view = view
        return view
    }

    func updateUIView(_: SCNView, context: Context) {
        context.coordinator.onTap = onTap
    }

    final class Coordinator: NSObject {
        var onTap: ((CGPoint) -> Void)?

        init(onTap: ((CGPoint) -> Void)?) {
            self.onTap = onTap
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            onTap?(recognizer.location(in: view))
        }
    }
}
