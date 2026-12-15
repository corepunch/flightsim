import Foundation
import SceneKit
import CoreGraphics
import simd

extension BuildingSolid {
    func project(_ v: Vec) -> Vec {
        guard let frame else { return v }
        return Vec(dot(v,frame.axisX),dot(v,frame.axisZ))
    }

    func relativeBounds(_ origin: Vec) -> (Vec,Vec) {
        guard let frame else { return (lower-origin,upper-origin) }
        let delta = project(frame.center-origin)
        return (delta-frame.half,delta+frame.half)
    }
}

/// Static visibility, sampled when the block mesh is assembled. This is a
/// bounded approximation to sky occlusion, not a directional shadow map.
extension HarborVertexAO {
    static let reach: Float = 8
    private static func awayFromZero(_ x: Float) -> Float { abs(x) > 1e-7 ? x : (x < 0 ? -1e-7 : 1e-7) }

    // Midpoints avoid axis-parallel rays. Integrate the elevation arc
    // analytically for each azimuth, clipping it to the local AO sphere.
    private static let rays: [Vec] = (0..<32).map { i in
        let a = (Float(i)+0.5)*Float.pi/16
        return Vec(cos(a),sin(a))
    }

    static func field(for lots: [Lot], excluding owner: Lot? = nil) -> (SIMD3<Float>) -> Float {
        // Only the exterior silhouette matters here. Keep the raised porch
        // and its side walls separate so daylight reaches under the lintel.
        let obstacles = lots.filter { $0 != owner }.flatMap { lot -> [BuildingSolid] in
            if lot.southPorch != nil || lot.arc != nil { return lot.solids }
            return [.oriented(placementID:lot.placementID,center:lot.center,half:lot.size/2,
                              axisX:lot.transform.rotate([1,0]),axisZ:lot.transform.rotate([0,1]),
                              base:0,height:lot.height)]
        }
        let directions = obstacles.map { box in
            rays.map { ray -> Vec in
                let v = box.project(ray)
                return Vec(1/awayFromZero(v.x),1/awayFromZero(v.y))
            }
        }
        let radius2 = reach*reach
        return { point in
            let p = Vec(point.x,point.z)
            let local = obstacles.indices.filter {
                let box = obstacles[$0]
                return box.height > point.y && simd_length_squared(p-simd_clamp(p,box.lower,box.upper)) < radius2
            }
            guard !local.isEmpty else { return 1 }
            var blocked: Float = 0
            for i in rays.indices {
                var horizon: Float = 0
                var soffit: Float = 0, underside: Float = 1
                for j in local {
                    let box = obstacles[j], inverse = directions[j][i]
                    let (lo,hi) = box.relativeBounds(p)
                    let a = lo*inverse, b = hi*inverse
                    let near = max(0,simd_reduce_max(simd_min(a,b)))
                    let far = simd_reduce_min(simd_max(a,b))
                    guard far > near, near < reach else { continue }
                    // Cosine-weighted solid angle from horizontal to elevation
                    // theta is sin²(theta). Overlapping walls share a horizon.
                    let h = box.height-point.y, d2 = near*near
                    let top = min(h*h/(h*h+d2),1-d2/radius2)
                    let base = box.base-point.y
                    if base <= 0 {
                        horizon = max(horizon,top)
                    } else if base < reach {
                        let bottom = max(base*base/(base*base+far*far),base*base/radius2)
                        if top > bottom {
                            soffit = max(soffit,top)
                            underside = min(underside,bottom)
                        }
                    }
                }
                blocked += horizon + max(0,soffit-max(horizon,underside))
            }
            // Match the diffuse bounce floor of the vertical receivers.
            return 1-0.895*blocked/Float(rays.count)
        }
    }

    static func nearby(_ lots: [Lot], low: Vec, high: Vec, range: Float = reach) -> [Lot] {
        lots.filter {
            $0.upper.x >= low.x-range && $0.lower.x <= high.x+range &&
            $0.upper.y >= low.y-range && $0.lower.y <= high.y+range
        }
    }
}
