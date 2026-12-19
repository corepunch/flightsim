import simd

extension CityBatch {
    func deck(_ plan: RegionalBuilding, at height: Float, slot: Int, color: SIMD4<Float>, underside: Bool = false) {
        let start = vertexCount
        let normal = SIMD3<Float>(0,underside ? -1 : 1,0)
        for p in plan.outline { vertex([p.x,height,p.y],normal,p,color) }
        if underside { appendTriangles(plan.roof.reversed(),slot:slot,offset:start) }
        else { appendTriangles(plan.roof,slot:slot,offset:start) }
    }

    /// Input triangles are CCW in XZ, with height relative to the eaves.
    func pitchedRoof(_ points: [SIMD3<Float>], eaves: Float, slot: Int, color: SIMD4<Float>, gable: Int) {
        let offset = SIMD3<Float>(0,eaves,0)
        for i in stride(from:0,to:points.count,by:3) {
            let a = points[i], b = points[i+2], c = points[i+1]
            let normal = simd_cross(b-a,c-a)
            guard simd_length_squared(normal)>1e-10 else { continue }
            let n = simd_normalize(normal)
            let end = abs(n.y)<0.001
            let along = end ? simd_normalize(SIMD2(-n.z,n.x)) : .zero
            for point in [a,b,c] {
                let xz = SIMD2(point.x,point.z)
                let uv = end ? SIMD2(simd_dot(xz,along),-point.y) : xz
                vertex(point+offset,n,uv,end ? .one : color)
            }
            triangle(end ? gable : slot)
        }
    }
}

/// Resolve exposed courses once for both the window meshes and distant photo
/// strips. Blind bands opposite a lower roof must never contain a window.
extension RegionalBuilding {
    func elevation(_ runs: [Run], floors: Range<Int>, blind: Range<Int>?,
                                    distant: Bool, splitGround: Bool,
                                    masonry: (Float,Float,Range<Int>) -> Void,
                                    covered: (Range<Int>) -> Void,
                                    strip: (Run,Range<Int>) -> Void,
                                    row: (Run,Int) -> Void) {
        func courses(_ range: Range<Int>) {
            guard !range.isEmpty else { return }
            for run in runs {
                if run.count == 0 {
                    masonry(run.left,run.right,range)
                } else if distant {
                    if splitGround && range.lowerBound == 0 && range.count > 1 {
                        strip(run,1..<range.upperBound)
                        strip(run,0..<1)
                    } else {
                        strip(run,range)
                    }
                } else {
                    for floor in range { row(run,floor) }
                }
            }
        }
        guard let band = blind?.clamped(to:floors), !band.isEmpty else {
            courses(floors)
            return
        }
        courses(floors.lowerBound..<band.lowerBound)
        covered(band)
        courses(band.upperBound..<floors.upperBound)
    }
}
