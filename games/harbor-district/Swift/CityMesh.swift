import Foundation
import simd

extension CityMesh {
    static func footway(_ slot: Int) -> Bool { slot == sidewalk || slot == pavers }

    static func raised(_ slot: Int) -> Bool {
        slot == sidewalk || slot == warning || (paverWalk...joint).contains(slot) ||
            slot == asphaltWalk || slot == slabWalk || slot == naturalWalk || slot == verge
    }
}

extension CityBatch {
    // Strip UVs run along and across. Green holds the lane count and
    // alpha fades directional wear near an intersection.
    @discardableResult
    func stripVertex(_ p: SIMD3<Float>,_ n: SIMD3<Float>,_ uv: Vec,_ light: Float,_ profile: Float) -> UInt32 {
        vertex(p,n,uv,[light,profile,light,1])
    }

    // Fit the photograph across the walk. Keep the inset and course in
    // metres for the edge weathering and verge grass.
    func walkVertex(_ p: SIMD3<Float>,_ n: SIMD3<Float>,_ uv: Vec,_ light: Float,
                    lawn: Float, verge: Float, width: Float) -> UInt32 {
        vertex(p,n,[uv.y/width,uv.y],[light,lawn,verge,uv.x])
    }

    // Road materials use vertex alpha for the strength of directional wear.
    // Shared vertices fade adjacent triangles toward the same intersection.
    func junction(_ a: UInt32,_ b: UInt32,_ c: UInt32) {
        colors[Int(a)].w = 0
        colors[Int(b)].w = 0
        colors[Int(c)].w = 0
    }
}

/// Only terrain near a physical query needs a triangle search index.
final class GroundPatch {
    let origin: Vec
    // A five-metre bin matches the finest ground quads. Use half-open ranges
    // so an edge on a grid line does not add the whole adjacent quad.
    private static let side = 20
    private var bins = [[CityTriangle]](repeating:[],count:side*side)

    private static func bin(_ p: Float) -> Int { min(side-1,max(0,Int(p/5))) }

    init(_ faces: [GroundFace], origin: Vec) {
        self.origin = origin
        for face in faces {
            let t = face.triangle
            let l = t.lower-origin, h = t.upper-origin
            let x0 = Self.bin(l.x), z0 = Self.bin(l.y)
            let x1 = max(x0,Self.bin(h.x.nextDown)), z1 = max(z0,Self.bin(h.y.nextDown))
            for z in z0...z1 {
                for x in x0...x1 { bins[z*Self.side+x].append(t) }
            }
        }
    }

    func height(at p: Vec) -> Float? {
        let offset = p-origin
        let index = Self.side*Self.bin(offset.y)+Self.bin(offset.x)
        for t in bins[index] {
            if let h = t.height(at:p) { return h }
        }
        // The compiler snaps intersecting street boundaries to a 1/256 m grid.
        // On a sub-grid seam, use the closest point on an actual triangle edge.
        var best: Float = .infinity
        var contact: Float?
        for triangle in bins[index] {
            func project(_ a: SIMD3<Float>,_ b: SIMD3<Float>) {
                let edge = b-a
                let l2 = simd_length_squared(edge.xz)
                guard l2 > 0 else { return }
                let t = simd_clamp(simd_dot(p-a.xz,edge.xz)/l2,0,1)
                let q = a+t*edge
                let d = simd_length_squared(p-q.xz)
                if d < best { best = d; contact = q.y }
            }
            project(triangle.a,triangle.b)
            project(triangle.b,triangle.c)
            project(triangle.c,triangle.a)
        }
        return contact
    }
}
