// LoopFollow
// HorizonRoadGeometry.swift

#if !os(watchOS)

    import CoreGraphics
    import Foundation

    /// Where things stand on the Horizon style's lock screen road. The road is seen from ahead
    /// and to the side: the marker at now stands near the right, the readings behind it recede
    /// to the left, smaller the older they are, and the little that shows ahead of the marker
    /// comes toward the viewer. Times are minutes from now, glucose is mg/dL.
    struct HorizonRoadGeometry {
        let width: Double
        let height: Double
        /// The glucose at the bottom and at the top of the strip, where the marker stands.
        let bottom: Double
        let top: Double

        /// How far away now is, in minutes of road: smaller closes the distance in faster.
        static let depth: Double = 150
        /// The history shown, in minutes.
        static let window: Double = 180
        /// The vanishing point and the marker, as parts of the width and the height.
        private static let vanishX = -0.5
        private static let markerX = 0.76
        private static let vanishY = 0.5
        private static let bottomY = 0.90
        private static let topY = 0.12

        /// The strip always spans the low and high lines, and every value drawn.
        init(width: Double, height: Double, low: Double, high: Double, values: [Double]) {
            self.width = width
            self.height = height
            var bottom = low - 8
            var top = high + 8
            for value in values {
                bottom = min(bottom, value - 6)
                top = max(top, value + 6)
            }
            self.bottom = bottom
            self.top = top
        }

        /// Size at a time, 1 at now: under 1 behind the marker, over 1 ahead of it.
        func scale(_ t: Double) -> Double {
            HorizonRoadGeometry.depth / max(HorizonRoadGeometry.depth - t, 1)
        }

        func x(_ t: Double) -> Double {
            let vanish = width * HorizonRoadGeometry.vanishX
            return vanish + (width * HorizonRoadGeometry.markerX - vanish) * scale(t)
        }

        func y(_ t: Double, _ mgdl: Double) -> Double {
            let span = height * (HorizonRoadGeometry.bottomY - HorizonRoadGeometry.topY)
            let near = height * HorizonRoadGeometry.bottomY - (mgdl - bottom) / max(top - bottom, 1) * span
            let vanish = height * HorizonRoadGeometry.vanishY
            return vanish + (near - vanish) * scale(t)
        }

        func point(_ t: Double, _ mgdl: Double) -> CGPoint {
            CGPoint(x: x(t), y: y(t, mgdl))
        }

        /// Minutes ahead of now at the strip's right edge.
        var edgeMinutes: Double {
            let size = (1 - HorizonRoadGeometry.vanishX) / (HorizonRoadGeometry.markerX - HorizonRoadGeometry.vanishX)
            return HorizonRoadGeometry.depth - HorizonRoadGeometry.depth / size
        }
    }

#endif
