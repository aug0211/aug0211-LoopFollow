// LoopFollow
// HorizonCamera.swift

import CoreGraphics
import simd

/// The tunnel's space: x across the road, y up (glucose above the low line), z minutes from now.
typealias HorizonPoint = SIMD3<Double>

/// A pinhole camera for the tunnel, with clipping at a near plane so lines that pass the
/// viewer are cut instead of flipping.
struct HorizonCamera {
    let position: HorizonPoint
    let forward: HorizonPoint
    let right: HorizonPoint
    let up: HorizonPoint
    let focal: Double
    let centerX: Double
    let centerY: Double
    let near: Double

    init(position: HorizonPoint, target: HorizonPoint, focal: Double, centerX: Double, centerY: Double, near: Double = 5) {
        self.position = position
        self.focal = focal
        self.centerX = centerX
        self.centerY = centerY
        self.near = near
        let f = simd_normalize(target - position)
        let r = simd_normalize(simd_cross(HorizonPoint(0, 1, 0), f))
        forward = f
        right = r
        up = simd_cross(f, r)
    }

    /// Behind and beside the marker, a little above it, looking down the road: the chase view.
    static func chase(markerHeight y: Double, width: Double, height: Double, centerYFraction: Double = 0.6) -> HorizonCamera {
        HorizonCamera(
            position: HorizonPoint(46, y + 2.5, -52),
            target: HorizonPoint(-22, y - 4, 80),
            focal: 430 * width / 390,
            centerX: width * 0.5,
            centerY: height * centerYFraction
        )
    }

    /// Camera space: x right, y up, z depth.
    func cameraSpace(_ p: HorizonPoint) -> HorizonPoint {
        let d = p - position
        return HorizonPoint(simd_dot(d, right), simd_dot(d, up), simd_dot(d, forward))
    }

    func screen(_ q: HorizonPoint) -> CGPoint {
        CGPoint(x: centerX + focal * q.x / q.z, y: centerY - focal * q.y / q.z)
    }

    /// The point on screen and its depth; nil when it is behind the near plane.
    func project(_ p: HorizonPoint) -> (point: CGPoint, depth: Double)? {
        let q = cameraSpace(p)
        if q.z < near { return nil }
        return (screen(q), q.z)
    }

    /// A segment cut at the near plane; nil when all of it is behind.
    func segment(_ a: HorizonPoint, _ b: HorizonPoint) -> (from: CGPoint, to: CGPoint, depth: Double)? {
        var qa = cameraSpace(a)
        var qb = cameraSpace(b)
        if qa.z < near, qb.z < near { return nil }
        if qa.z < near {
            let t = (near - qa.z) / (qb.z - qa.z)
            qa = qa + (qb - qa) * t
        }
        if qb.z < near {
            let t = (near - qb.z) / (qa.z - qb.z)
            qb = qb + (qa - qb) * t
        }
        return (screen(qa), screen(qb), (qa.z + qb.z) / 2)
    }

    /// A polygon cut at the near plane.
    func polygon(_ points: [HorizonPoint]) -> [CGPoint] {
        let qs = points.map { cameraSpace($0) }
        var out: [CGPoint] = []
        let count = qs.count
        if count < 3 { return out }
        for i in 0 ..< count {
            let a = qs[i]
            let b = qs[(i + 1) % count]
            let aIn = a.z >= near
            let bIn = b.z >= near
            if aIn { out.append(screen(a)) }
            if aIn != bIn {
                let t = (near - a.z) / (b.z - a.z)
                out.append(screen(a + (b - a) * t))
            }
        }
        return out
    }

    /// Screen y of the horizon line.
    var horizonY: Double {
        let far = HorizonPoint(position.x + forward.x * 1e5, 0, position.z + forward.z * 1e5)
        return Double(screen(cameraSpace(far)).y)
    }
}
