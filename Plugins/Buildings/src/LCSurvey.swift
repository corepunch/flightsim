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

/// A neighbouring roof divides an elevation into independent photographic
/// surfaces. Collision queries must use the same bounds as the mesh.
extension RegionalBuilding.Wall {
    func exposure(_ plan: RegionalBuilding, at floor: Int) -> Range<Int>? {
        let first = hasBase(plan) ? 1 : firstFloor(plan)
        let range = first..<plan.floors
        guard range.contains(floor) else { return nil }
        guard let band = roofBand(plan)?.clamped(to:range), !band.isEmpty else { return range }
        if floor<band.lowerBound { return first..<band.lowerBound }
        if floor>=band.upperBound { return band.upperBound..<plan.floors }
        return nil
    }
}
