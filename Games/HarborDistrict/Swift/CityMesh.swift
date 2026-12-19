import Foundation
import simd

/// Little-endian, tightly packed data from the offline city compiler.
struct MeshReader {
    let data: Data
    var offset = 0

    mutating func read<T>(_ type:T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard size <= data.count-offset else { throw CocoaError(.fileReadCorruptFile) }
        defer { offset += size }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:offset,as:T.self) }
    }

    mutating func take(_ size: Int) throws -> Data {
        guard size >= 0, size <= data.count-offset else { throw CocoaError(.fileReadCorruptFile) }
        defer { offset += size }
        return data.subdata(in:offset..<offset+size)
    }

    mutating func point() throws -> SIMD3<Float> {
        let p = try SIMD3(read(Float.self),read(Float.self),read(Float.self))
        guard p.x.isFinite && p.y.isFinite && p.z.isFinite else { throw CocoaError(.fileReadCorruptFile) }
        return p
    }
}

extension MeshReader {
    mutating func byte() throws -> Int { try Int(read(UInt8.self)) }
    mutating func short() throws -> Int { try Int(read(UInt16.self)) }
    mutating func meters() throws -> Float {
        let value = try read(Float.self)
        guard abs(value)<10000 else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
    mutating func position() throws -> Vec { try Vec(meters(),meters()) }
}

/// A draw packet can be passed directly to SceneKit with no vertex conversion.
struct CityMesh {
    struct Group {
        let slot: Int
        let indices: Data
    }
    let vertices, colors: Data
    let groups: [Group]
    static let stride = 32
    static let stone = 33
    static let sidewalk = 2
    static let pavers = 35
    static let cycleway = 37
    static let windowRecess = 28
    static let entrance = windowRecess+1
    static let streetWindow = 49
    // Slot 51 is reserved in cooked terrain. Shutters now use the bay materials.
    static let orange = streetWindow+3
    static let groundConcrete = orange+1
    static let yellowPaint = groundConcrete+1
    static let warning = yellowPaint+1
    static let soil = warning+1
    static let letters = soil+1
    static let hand = letters+1
    static let walk = hand+1
    static let brick = walk+1
    static let paverWalk = brick+1
    static let woodWalk = paverWalk+1
    static let aggregate = woodWalk+1
    static let joint = aggregate+1
    static let asphaltWalk = joint+2
    static let slabWalk = asphaltWalk+1
    static let asphaltLot = slabWalk+1
    static let naturalWalk = asphaltLot+1
    static let verge = naturalWalk+1
    static let streetPrint = verge+1
    static let storefront = streetPrint+1
    static let districtSign = storefront+1
    static let localSign = districtSign+1
    static let streetArt = localSign+1
    static let capitalSign = streetArt+1
    static let streetTags = capitalSign+1
    // Keep retired slots 78–80 and 83–85 reserved in cooked terrain.
    static let shelterPoster = streetTags+4
    static let deckLight = shelterPoster+1
    static let redAwning = deckLight+4
    static let blueAwning = redAwning+1
    static let ochreAwning = blueAwning+1
    static let hotelSkyline = ochreAwning+1
    static let bikeLane = hotelSkyline+1
    // Retired slots stay reserved so cooked material indices remain stable.
    static let greenAwning = bikeLane+6
    static let guardCap = greenAwning+1
    static let bistroAwning = guardCap+1
    static let shopPrint = bistroAwning+1
    static func isStorefront(_ slot: Int) -> Bool { (bayStart..<panelStart).contains(slot) }
    static let historicBrickSkyline = shopPrint+1
    static let apartmentSkyline = historicBrickSkyline+3
    // Cooked map slots above stay fixed. Runtime elevations share two
    // contiguous ranges in texture order, independent of style and LOD.
    static let fittedFacadeStart = apartmentSkyline+1
    static let fittedWindowStart = fittedFacadeStart+FacadeImage.allCases.count
    static let bayStart = fittedWindowStart+FacadeImage.allCases.count
    static let panelStart = bayStart+ArchitectureCatalog.shared.bays.count
    static let weatheredPlaster = panelStart+ArchitectureCatalog.shared.panels.count
    static let materialCount = weatheredPlaster+1

    static func isFittedFacade(_ slot: Int) -> Bool { (fittedFacadeStart..<fittedWindowStart).contains(slot) }
    static func isFittedWindow(_ slot: Int) -> Bool { (fittedWindowStart..<bayStart).contains(slot) }

    static func footway(_ slot: Int) -> Bool { slot == sidewalk || slot == pavers }

    static func raised(_ slot: Int) -> Bool {
        slot == sidewalk || slot == warning || (paverWalk...joint).contains(slot) ||
            slot == asphaltWalk || slot == slabWalk || slot == naturalWalk || slot == verge
    }

    init(vertices: Data, colors: Data, groups: [Group]) {
        self.vertices = vertices
        self.colors = colors
        self.groups = groups
    }

}

/// Packed position, normal and UV match CityMesh's SceneKit vertex layout.
final class CityBatch {
    private var vertices = [SIMD8<Float>]()
    private var colors = [SIMD4<Float>]()
    private var indices = [[UInt32]](repeating:[],count:CityMesh.materialCount)

    @discardableResult
    func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: Vec, _ light: Float) -> UInt32 {
        vertex(p,n,uv,[light,light,light,1])
    }

    // Surface shaders unpack their own attributes before SceneKit lights the mesh.
    @discardableResult
    func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: Vec, _ color: SIMD4<Float>) -> UInt32 {
        vertices.append([p.x,p.y,p.z,n.x,n.y,n.z,uv.x,uv.y])
        colors.append(color)
        return UInt32(vertices.count-1)
    }

    // Strip UVs run along and across. Green holds the lane count and
    // alpha fades directional wear near an intersection.
    @discardableResult
    func stripVertex(_ p: SIMD3<Float>,_ n: SIMD3<Float>,_ uv: Vec,_ light: Float,_ profile: Float) -> UInt32 {
        vertex(p,n,uv,[light,profile,light,1])
    }

    // Keep the joint station in UVs and the photographic course in alpha.
    func walkVertex(_ p: SIMD3<Float>,_ n: SIMD3<Float>,_ uv: Vec,_ light: Float,
                    lawn: Float, verge: Float, course: Float) -> UInt32 {
        vertex(p,n,uv,[light,lawn,verge,course])
    }

    // Road materials use vertex alpha for the strength of directional wear.
    // Shared vertices fade adjacent triangles toward the same intersection.
    func junction(_ a: UInt32,_ b: UInt32,_ c: UInt32) {
        colors[Int(a)].w = 0
        colors[Int(b)].w = 0
        colors[Int(c)].w = 0
    }

    var vertexCount: UInt32 { UInt32(vertices.count) }

    func appendTriangles(_ faces: some Sequence<UInt16>,slot: Int,offset: UInt32) {
        for index in faces { indices[slot].append(offset+UInt32(index)) }
    }

    func triangle(_ slot: Int) {
        let i = UInt32(vertices.count-3)
        triangle(slot,i,i+1,i+2)
    }

    func triangle(_ slot: Int,_ a: UInt32,_ b: UInt32,_ c: UInt32) {
        indices[slot].append(a)
        indices[slot].append(b)
        indices[slot].append(c)
    }

    func quad(_ slot: Int) {
        let i = UInt32(vertices.count-4)
        indices[slot].append(contentsOf:[i,i+1,i+2,i,i+2,i+3])
    }

    func mesh() -> CityMesh? {
        guard !vertices.isEmpty else { return nil }
        let groups = indices.indices.compactMap { slot -> CityMesh.Group? in
            guard !indices[slot].isEmpty else { return nil }
            return CityMesh.Group(slot:slot,indices:indices[slot].withUnsafeBytes { Data($0) })
        }
        return CityMesh(vertices:vertices.withUnsafeBytes { Data($0) },
                        colors:colors.withUnsafeBytes { Data($0) },groups:groups)
    }
}

/// The same triangle handles ground contact and layered bridge decks.
struct CityTriangle {
    let a,b,c: SIMD3<Float>
    var lower: Vec { simd_min(a.xz,simd_min(b.xz,c.xz)) }
    var upper: Vec { simd_max(a.xz,simd_max(b.xz,c.xz)) }

    func height(at p: Vec) -> Float? {
        let u = b.xz-a.xz, v = c.xz-a.xz, d = p-a.xz
        let det = u.x*v.y-u.y*v.x
        guard abs(det) > 0.000001 else { return nil }
        let s = (d.x*v.y-d.y*v.x)/det, t = (u.x*d.y-u.y*d.x)/det
        guard s >= -0.00001, t >= -0.00001, s+t <= 1.00001 else { return nil }
        return a.y+(b.y-a.y)*s+(c.y-a.y)*t
    }
}

extension SIMD3 where Scalar == Float {
    var xz: Vec { Vec(x,z) }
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
