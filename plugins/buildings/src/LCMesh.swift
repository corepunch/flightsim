import Foundation
import simd

typealias Vec = SIMD2<Float>

func length(_ v: Vec) -> Float { sqrt(v.x*v.x + v.y*v.y) }
func distance(_ a: Vec, _ b: Vec) -> Float { length(a-b) }
func dot(_ a: Vec, _ b: Vec) -> Float { a.x*b.x+a.y*b.y }
func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(high, max(low, x)) }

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
    static func isStorefront(_ slot: Int) -> Bool { slot >= fittedFacadeStart && (bayStart..<panelStart).contains(slot) }
    static let historicBrickSkyline = shopPrint+1
    static let apartmentSkyline = historicBrickSkyline+3
    // Cooked map slots above stay fixed. Runtime elevations share two
    // contiguous ranges in texture order, independent of style and LOD.
    static let fittedFacadeStart = apartmentSkyline+1
    static let fittedWindowStart = fittedFacadeStart+FacadeImage.allCases.count
    static let bayStart = fittedWindowStart+FacadeImage.allCases.count
    static let panelStart = bayStart+ArchitectureCatalog.shared.bays.count
    static let weatheredPlaster = panelStart+ArchitectureCatalog.shared.panels.count
    static let blackAwning = weatheredPlaster+1
    static let marqueeRoof = blackAwning+1
    static let cinemaPrint = marqueeRoof+1
    static let theatrePrint = cinemaPrint+1
    static let litPrint = theatrePrint+1
    static let fadedPrint = litPrint+1
    static let hotelFascia = fadedPrint+1
    static let elevationStart = hotelFascia+1
    static let materialCount = elevationStart+PhotoElevation.catalog.count
    static func isElevation(_ slot: Int) -> Bool { slot>=fittedFacadeStart && (elevationStart..<materialCount).contains(slot) }

    static func isFittedFacade(_ slot: Int) -> Bool { slot >= fittedFacadeStart && (fittedFacadeStart..<fittedWindowStart).contains(slot) }
    static func isFittedWindow(_ slot: Int) -> Bool { (fittedWindowStart..<bayStart).contains(slot) }

    init(vertices: Data, colors: Data, groups: [Group]) {
        self.vertices = vertices
        self.colors = colors
        self.groups = groups
    }

}

/// Packed position, normal and UV match CityMesh's SceneKit vertex layout.
final class CityBatch {
    private var vertices = [SIMD8<Float>]()
    var colors = [SIMD4<Float>]()
    private var indices = [[UInt32]]()

    private func reserve(_ slot: Int) {
        if slot>=indices.count { indices.append(contentsOf:repeatElement([],count:slot+1-indices.count)) }
    }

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

    var vertexCount: UInt32 { UInt32(vertices.count) }

    func appendTriangles(_ faces: some Sequence<UInt16>,slot: Int,offset: UInt32) {
        reserve(slot)
        for index in faces { indices[slot].append(offset+UInt32(index)) }
    }

    func triangle(_ slot: Int) {
        let i = UInt32(vertices.count-3)
        triangle(slot,i,i+1,i+2)
    }

    func triangle(_ slot: Int,_ a: UInt32,_ b: UInt32,_ c: UInt32) {
        reserve(slot)
        indices[slot].append(a)
        indices[slot].append(b)
        indices[slot].append(c)
    }

    func quad(_ slot: Int) {
        let i = UInt32(vertices.count-4)
        reserve(slot)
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

/// Clip ears in XZ, keeping the top face toward +Y for either input winding.
enum SurfaceContour {
    static func triangles(_ points: [Vec]) -> [[Int]]? {
        guard points.count >= 3 else { return nil }
        func turn(_ a: Int,_ b: Int,_ c: Int) -> Float {
            let u = points[b]-points[a], v = points[c]-points[a]
            return u.x*v.y-u.y*v.x
        }
        var ring = Array(points.indices)
        var area: Float = 0
        for i in 2..<points.count { area += turn(0,i-1,i) }
        guard area != 0 else { return nil }
        if area > 0 { ring.reverse() }
        var faces = [[Int]]()
        while ring.count > 3 {
            var clipped = false
            for i in ring.indices {
                let a = ring[(i+ring.count-1)%ring.count], b = ring[i], c = ring[(i+1)%ring.count]
                let bend = turn(a,b,c)
                if bend > 0 { continue }
                if bend < 0 {
                    if ring.contains(where:{ j in
                        j != a && j != b && j != c &&
                        turn(a,b,j) <= 0 && turn(b,c,j) <= 0 && turn(c,a,j) <= 0
                    }) { continue }
                    faces.append([a,b,c])
                }
                ring.remove(at:i)
                clipped = true
                break
            }
            if !clipped { return nil }
        }
        if turn(ring[0],ring[1],ring[2]) < 0 { faces.append(ring) }
        return faces
    }
}

/// Both plan files describe a centred survey in 100 m cells. The west and
/// north coordinates determine the dimensions without rescaling the streets.
struct SurveyGrid {
    let columns, rows: Int
    var count: Int { columns*rows }
    var stride: Int { columns*20+1 }
    var samples: Int { stride*(rows*20+1) }

    init(origin: Vec) throws {
        columns = Int(-origin.x)/50
        rows = Int(-origin.y)/50
        guard (1...100).contains(columns), (1...100).contains(rows),
              origin == Vec(Float(columns),Float(rows)) * -50
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    func key(_ x: Int,_ z: Int) -> Int { z*columns+x }
}
