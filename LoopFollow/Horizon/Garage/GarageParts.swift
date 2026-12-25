// LoopFollow
// GarageParts.swift

import SceneKit
import simd
import UIKit

/// The Garage's own bolt-on parts, built from simple shapes so they fit any car: wheels,
/// wings, a splitter, side skirts and a diffuser.
enum GarageParts {
    private static func material(_ color: UIColor, metal: Double, rough: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = NSNumber(value: metal)
        m.roughness.contents = NSNumber(value: rough)
        return m
    }

    private static var carbon: SCNMaterial {
        material(UIColor(white: 0.035, alpha: 1), metal: 0.2, rough: 0.38)
    }

    private static func box(_ width: Float, _ height: Float, _ length: Float, at position: SIMD3<Float>, pitch: Float = 0, material: SCNMaterial) -> SCNNode {
        let geometry = SCNBox(width: CGFloat(width), height: CGFloat(height), length: CGFloat(length), chamferRadius: CGFloat(min(width, min(height, length)) * 0.3))
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = position
        node.simdEulerAngles = SIMD3<Float>(pitch, 0, 0)
        return node
    }

    // MARK: - Wheels

    /// A wheel centred on its hub, the axle along x, the face toward `side`.
    static func wheel(style: GarageWheelStyle, radius r: Float, width w: Float, side: Float, rim: UIColor, caliper: UIColor) -> SCNNode {
        let root = SCNNode()
        let rubber = material(UIColor(white: 0.02, alpha: 1), metal: 0, rough: 0.9)
        let metal = material(rim, metal: 0.85, rough: 0.28)
        let dark = material(UIColor(white: 0.05, alpha: 1), metal: 0.5, rough: 0.5)
        let steel = material(UIColor(white: 0.45, alpha: 1), metal: 0.9, rough: 0.35)

        // Everything is built along y and then laid on its side.
        let axle = SCNNode()
        axle.simdEulerAngles = SIMD3<Float>(0, 0, Float.pi / 2)
        root.addChildNode(axle)

        let rimRadius = r * 0.70
        let tire = SCNTube(innerRadius: CGFloat(rimRadius), outerRadius: CGFloat(r), height: CGFloat(w))
        tire.materials = [rubber]
        axle.addChildNode(SCNNode(geometry: tire))

        let barrel = SCNTube(innerRadius: CGFloat(rimRadius * 0.93), outerRadius: CGFloat(rimRadius * 1.01), height: CGFloat(w * 0.96))
        barrel.materials = [metal]
        axle.addChildNode(SCNNode(geometry: barrel))

        let disc = SCNCylinder(radius: CGFloat(rimRadius * 0.80), height: CGFloat(0.024))
        disc.materials = [steel]
        let discNode = SCNNode(geometry: disc)
        discNode.simdPosition = SIMD3<Float>(0, -side * w * 0.05, 0)
        axle.addChildNode(discNode)

        let caliperBox = SCNBox(width: CGFloat(rimRadius * 0.34), height: CGFloat(0.07), length: CGFloat(rimRadius * 0.62), chamferRadius: 0.012)
        caliperBox.materials = [material(caliper, metal: 0.2, rough: 0.35)]
        let caliperNode = SCNNode(geometry: caliperBox)
        caliperNode.simdPosition = SIMD3<Float>(rimRadius * 0.62, -side * w * 0.10, 0)
        axle.addChildNode(caliperNode)

        // The face. In the axle's frame the outside of the car is toward -side on y.
        let depth: Float = style == .deepDish ? 0.04 : 0.36
        let faceY = -side * w * depth
        let spokes: Int
        let spokeWidth: Float
        switch style {
        case .fiveSpoke:
            spokes = 5
            spokeWidth = rimRadius * 0.24
        case .multiSpoke:
            spokes = 14
            spokeWidth = rimRadius * 0.075
        case .deepDish:
            spokes = 6
            spokeWidth = rimRadius * 0.17
        case .stock:
            spokes = 5
            spokeWidth = rimRadius * 0.24
        }
        let reach = style == .deepDish ? rimRadius * 0.72 : rimRadius * 0.95
        for index in 0 ..< spokes {
            let spoke = SCNBox(width: CGFloat(reach), height: 0.028, length: CGFloat(spokeWidth), chamferRadius: 0.006)
            spoke.materials = [metal]
            let node = SCNNode(geometry: spoke)
            let holder = SCNNode()
            holder.simdPosition = SIMD3<Float>(0, faceY, 0)
            holder.simdEulerAngles = SIMD3<Float>(0, Float(index) * 2 * Float.pi / Float(spokes), 0)
            node.simdPosition = SIMD3<Float>(reach / 2, 0, 0)
            holder.addChildNode(node)
            axle.addChildNode(holder)
        }
        let hub = SCNCylinder(radius: CGFloat(rimRadius * 0.20), height: 0.05)
        hub.materials = [dark]
        let hubNode = SCNNode(geometry: hub)
        hubNode.simdPosition = SIMD3<Float>(0, faceY - side * 0.008, 0)
        axle.addChildNode(hubNode)
        if style == .deepDish {
            let lip = SCNTube(innerRadius: CGFloat(rimRadius * 0.74), outerRadius: CGFloat(rimRadius * 1.0), height: 0.02)
            lip.materials = [metal]
            let lipNode = SCNNode(geometry: lip)
            lipNode.simdPosition = SIMD3<Float>(0, -side * w * 0.47, 0)
            axle.addChildNode(lipNode)
        }
        return root
    }

    // MARK: - Aero

    static func wing(_ kind: GarageWing, car: GarageCar) -> SCNNode? {
        if kind == .none { return nil }
        let root = SCNNode()
        let a = car.anchors
        let width = Float(a.halfWidth) * 2
        let deck = Float(a.deckY)
        let tail = Float(a.tailZ)
        let m = carbon
        switch kind {
        case .none:
            return nil
        case .lip:
            root.addChildNode(box(width * 0.80, 0.035, 0.09, at: SIMD3<Float>(0, deck + 0.018, tail + 0.10), pitch: -0.25, material: m))
        case .ducktail:
            root.addChildNode(box(width * 0.82, 0.022, 0.24, at: SIMD3<Float>(0, deck + 0.055, tail + 0.14), pitch: -0.42, material: m))
        case .gt, .swanNeck:
            let planeY = deck + 0.30
            let planeZ = tail + 0.16
            root.addChildNode(box(width * 0.90, 0.026, 0.28, at: SIMD3<Float>(0, planeY, planeZ), pitch: -0.14, material: m))
            root.addChildNode(box(width * 0.90, 0.012, 0.07, at: SIMD3<Float>(0, planeY + 0.045, planeZ - 0.13), pitch: -0.55, material: m))
            for side in [Float(-1), Float(1)] {
                root.addChildNode(box(0.012, 0.17, 0.36, at: SIMD3<Float>(side * width * 0.45, planeY - 0.01, planeZ), material: m))
                let x = side * width * 0.26
                if kind == .swanNeck {
                    root.addChildNode(box(0.03, 0.36, 0.05, at: SIMD3<Float>(x, deck + 0.18, planeZ + 0.16), pitch: 0.15, material: m))
                    root.addChildNode(box(0.03, 0.028, 0.24, at: SIMD3<Float>(x, planeY + 0.05, planeZ + 0.06), material: m))
                } else {
                    root.addChildNode(box(0.03, 0.30, 0.09, at: SIMD3<Float>(x, deck + 0.15, planeZ + 0.02), pitch: -0.10, material: m))
                }
            }
        }
        return root
    }

    static func splitter(car: GarageCar) -> SCNNode {
        let root = SCNNode()
        let a = car.anchors
        let width = Float(a.halfWidth) * 2
        let y = Float(a.noseY)
        let z = Float(a.noseZ)
        let m = carbon
        root.addChildNode(box(width * 0.88, 0.018, 0.34, at: SIMD3<Float>(0, y + 0.006, z - 0.08), material: m))
        for side in [Float(-1), Float(1)] {
            root.addChildNode(box(0.010, 0.10, 0.13, at: SIMD3<Float>(side * width * 0.42, y + 0.06, z + 0.02), material: m))
        }
        return root
    }

    static func skirts(car: GarageCar) -> SCNNode {
        let root = SCNNode()
        let a = car.anchors
        let m = carbon
        guard let wheels = car.wheels else { return root }
        let length = Float(wheels.frontZ - wheels.rearZ) - Float(wheels.frontRadius + wheels.rearRadius) - 0.16
        let mid = Float(wheels.frontZ + wheels.rearZ) / 2
        for side in [Float(-1), Float(1)] {
            root.addChildNode(box(0.07, 0.045, max(length, 0.5), at: SIMD3<Float>(side * (Float(a.halfWidth) - 0.01), Float(a.sillY) + 0.02, mid), material: m))
        }
        return root
    }

    static func diffuser(car: GarageCar) -> SCNNode {
        let root = SCNNode()
        let a = car.anchors
        let m = carbon
        let spread = Float(a.halfWidth) * 0.55
        for index in 0 ..< 5 {
            let x = -spread + spread * 2 * Float(index) / 4
            root.addChildNode(box(0.012, 0.12, 0.34, at: SIMD3<Float>(x, Float(a.tailBottomY) + 0.05, Float(a.tailZ) + 0.15), pitch: 0.18, material: m))
        }
        return root
    }
}
