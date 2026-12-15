import Foundation
import SceneKit
import CoreGraphics
import simd

extension HarborVertexAO {
    static let wallReach: Float = 28
    private static let skyDirections: [(Float,Float)] = (-7...7).map {
        let azimuth = Float($0) * .pi / 16
        return (cos(azimuth),sin(azimuth))
    }
    private static let skyWeight = skyDirections.reduce(Float(0)) { $0+$1.0 }

    /// The sky seen by a vertical face. Integrate the visible part of each
    /// outward azimuth's elevation arc, weighted by incidence. Unlike ground
    /// AO, a building behind the wall contributes nothing.
    static func wallField(for lots: [Lot], owner: Lot) -> WallField {
        let neighbors = nearby(lots,low:owner.lower-1,high:owner.upper+1,range:wallReach)
            .filter { $0 != owner }.flatMap { $0.solids }
        return WallField(owner:owner,neighbors:neighbors)
    }

    struct WallField {
        let owner: Lot
        let neighbors: [BuildingSolid]

        func callAsFunction(_ point: SIMD3<Float>, _ normal: Vec) -> Float {
            column(at:Vec(point.x,point.z),normal:normal)(point.y)
        }

        // Mesh builders sample in the unrotated lot frame. The occluders
        // live in world space, including those on neighboring blocks.
        func column(at point: Vec, normal localNormal: Vec) -> (Float) -> Float {
            let local = point-owner.center
            let arc = owner.arc
            let n: Vec
            if let arc {
                let tangent = Vec(localNormal.y,-localNormal.x)
                let d = arc.bend(local+0.01*tangent)-arc.bend(local-0.01*tangent)
                n = simd_normalize(Vec(-d.y,d.x))
            } else {
                n = localNormal
            }
            let normal = owner.transform.rotate(n)
            let offset = owner.transform.rotate(arc?.bend(local) ?? local)
            let origin = owner.center + offset + normal*0.02
            let tangent = Vec(normal.y,-normal.x)
            // The horizontal ray intersections are identical on every floor.
            struct Hit {
                let top, base, distance, end, fade: Float
            }
            var arcs = [[Hit]]()
            for (weight,side) in skyDirections {
                let ray = normal*weight+tangent*side
                var hits = [Hit]()
                for solid in neighbors {
                    var enter: Float = 0, exit = wallReach
                    let (lower,upper) = solid.relativeBounds(origin)
                    let localRay = solid.project(ray)
                    for axis in 0..<2 {
                        let p: Float = 0, v = localRay[axis]
                        let lo = lower[axis], hi = upper[axis]
                        if abs(v) < 0.0001 {
                            if p < lo || p > hi { exit = -1; break }
                        } else {
                            let a=(lo-p)/v, b=(hi-p)/v
                            enter=max(enter,min(a,b)); exit=min(exit,max(a,b))
                            if exit < enter { break }
                        }
                    }
                    guard exit > enter else { continue }
                    // Smoothly retire distant blockers to keep the horizon
                    // stable near the limited neighborhood boundary.
                    let fade = min(1,(wallReach-enter)/16)
                    hits.append(Hit(top:solid.height,base:solid.base,distance:max(0.10,enter),
                                    end:max(0.10,exit),fade:fade))
                }
                arcs.append(hits)
            }
            return { y in
                var sky: Float = 0
                for (i,hits) in arcs.enumerated() {
                    var slope: Float = 0
                    for hit in hits where hit.top > y {
                        // A suspended porch band leaves a slot below it.
                        let ratio = (hit.top-y)/hit.distance
                        let clearance = max(0,hit.base-y)/hit.end
                        slope = max(slope,(ratio-clearance)*hit.fade)
                    }
                    // Integrate cos²(elevation) for a vertical diffuse receiver.
                    sky += skyDirections[i].0 * (1-(atan(slope)+slope/(1+slope*slope))*2/Float.pi)
                }
                // Indirect bounce keeps the darkest alleys readable.
                return 0.105 + 0.895 * max(0,min(1,sky/skyWeight))
            }
        }
    }

    /// Sample the horizon once per metre on the facade plane. Recesses,
    /// glazing and projecting trim share this exposure and add local AO.
    static func wallSamples(field: WallField, center: Vec, normal: Vec, width: Float,
                            bottom: Float, top: Float) -> (Float,Float) -> Float {
        let tangent = Vec(normal.y,-normal.x)
        let nx = max(1,Int(ceil(width))), ny = max(1,Int(ceil(top-bottom)))
        let step = Vec(width,top-bottom)/Vec(Float(nx),Float(ny))
        var samples = [Float]()
        samples.reserveCapacity((nx+1)*(ny+1))
        for i in 0...nx {
            let p = center+tangent*(Float(i)*step.x-width/2)
            let column = field.column(at:p,normal:normal)
            for j in 0...ny { samples.append(column(bottom+Float(j)*step.y)) }
        }
        return { x,y in
            let f = simd_clamp(Vec(x+width/2,y-bottom)/step,.zero,Vec(Float(nx),Float(ny)))
            let i = min(Int(f.x),nx-1), j = min(Int(f.y),ny-1)
            let u = f.x-Float(i), v = f.y-Float(j)
            let a = i*(ny+1)+j, b = a+ny+1
            let lo = samples[a]+v*(samples[a+1]-samples[a])
            let hi = samples[b]+v*(samples[b+1]-samples[b])
            return lo+u*(hi-lo)
        }
    }

    /// One rectangular opening, expressed in the face's local frame.
    /// A ray sees outside only where it crosses the opening in the front plane.
    /// This handles window reveals and a walk-in vestibule the same way.
    struct Recess {
        let left, right, bottom, top, depth: Float
        private static let hemisphere: [SIMD3<Float>] = (0..<64).map {
            let t = (Float($0)+0.5)/64
            let azimuth = Float($0)*2.39996323
            return [sqrt(t)*cos(azimuth),sqrt(t)*sin(azimuth),sqrt(1-t)]
        }

        func visibility(_ p: SIMD3<Float>, normal: SIMD3<Float>) -> Float {
            let tolerance: Float = 0.015
            guard p.z < -0.008, p.z >= -depth-tolerance,
                  p.x >= left-tolerance, p.x <= right+tolerance,
                  p.y >= bottom-tolerance, p.y <= top+tolerance else { return 1 }
            let n = simd_normalize(normal)
            let guide: SIMD3<Float> = abs(n.z) < 0.9 ? [0,0,1] : [1,0,0]
            let a = simd_normalize(simd_cross(guide,n)), b = simd_cross(n,a)
            var seen: Float = 0, incident: Float = 0
            for sample in Self.hemisphere {
                let ray = a*sample.x+b*sample.y+n*sample.z
                let weight: Float = ray.y >= 0 ? 1 : 0.24 // ground bounce
                incident += weight
                guard ray.z > 0.0001 else { continue }
                let q = p+ray*(-p.z/ray.z)
                if q.x >= left-tolerance && q.x <= right+tolerance &&
                    q.y >= bottom-tolerance && q.y <= top+tolerance {
                    seen += weight
                }
            }
            return 0.16+0.84*seen/incident
        }
    }

    /// Local contact shade in wall metres. The underside blocks most sky at
    /// the junction and progressively less below it and near either end.
    struct Sill {
        let left, right, bottom, projection: Float

        var reach: Float { 1.6 * projection }
        var feather: Float { min(projection*0.65,(right-left)*0.25) }
        var columns: [Float] { [left,left+feather,right-feather,right] }
        var rows: [Float] { [bottom-reach,bottom-reach*0.32,bottom] }

        func visibility(x: Float, y: Float) -> Float {
            let across = clamp(min(x-left,right-x)/feather,0,1)
            let near = clamp(1-(bottom-y)/reach,0,1)
            return 1-0.60*across*near*near
        }

        static func underside(depth: Float, projection: Float) -> Float {
            0.46+0.40*clamp(depth/projection,0,1)
        }
    }
}
