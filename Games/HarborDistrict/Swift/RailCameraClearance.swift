import simd

/// Keep the camera under the rail structure by lowering the boom at its
/// existing reach. The approach starts outside each member's footprint.
struct RailCameraClearance {
    struct Cover {
        let center, along, half: Vec
        let underside: Float

        private var across: Vec { Vec(along.y,-along.x) }
        var extent: Vec { simd_abs(along)*half.y+simd_abs(across)*half.x }

        func distanceOutside(_ p: Vec) -> Float {
            let d = p-center
            let local = Vec(dot(d,across),dot(d,along))
            return length(simd_max(.zero,simd_abs(local)-half))
        }
    }

    static let margin: Float = 0.38
    private static let approach: Float = 3
    private static let reach = approach+margin
    private let cells: [SIMD2<Int>:[Cover]]

    private static func cell(_ p: Vec) -> SIMD2<Int> {
        SIMD2(Int(floor(p.x/24)),Int(floor(p.y/24)))
    }

    init(_ covers: [Cover]) {
        var bins = [SIMD2<Int>:[Cover]]()
        for cover in covers {
            let extent = cover.extent+Self.reach
            let low = Self.cell(cover.center-extent), high = Self.cell(cover.center+extent)
            for x in low.x...high.x {
                for z in low.y...high.y {
                    bins[[x,z],default:[]].append(cover)
                }
            }
        }
        cells = bins
    }

    func fit(focus: SIMD3<Float>, boom: SIMD3<Float>) -> SIMD3<Float> {
        guard boom.y>0 else { return boom }
        let steps = max(1,Int(ceil(length(boom.xz)*2.5)))
        var rise = boom.y
        for i in 1...steps {
            let t = Float(i)/Float(steps)
            let p = focus.xz+boom.xz*t
            for cover in cells[Self.cell(p)] ?? [] where cover.underside>focus.y {
                let limit = max(0,(cover.underside-Self.margin-focus.y)/t)
                guard limit<rise else { continue }
                let edge = clamp((cover.distanceOutside(p)-Self.margin)/Self.approach,0,1)
                let eased = edge*edge*(3-2*edge)
                rise = min(rise,limit+(boom.y-limit)*eased)
            }
        }
        return [boom.x,rise,boom.z]
    }
}
