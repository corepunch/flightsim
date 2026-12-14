import Foundation
import simd

enum HarborStreetSide: String, CaseIterable, Hashable { case north,east,south,west }
enum HarborStreetCorner: String, CaseIterable, Hashable { case northWest,northEast,southEast,southWest }

struct HarborPlanting: Decodable {
    enum Kind: String, Decodable { case tree,bush }
    let kind: Kind
    let x,z: Float
    let seed: UInt64
    var position: Vec { Vec(x,z) }
}

/// Building dimensions are local to the model. Placements can share a model
/// without sharing signage, pose, or architectural variation.
struct BuildingCatalog {
    struct Definition: Decodable {
        let id: String
        let kind: LotKind
        let width, depth, height: Float
        let style: Int
    }
    private struct Document: Decodable {
        let version: Int
        let definitions: [Definition]
    }
    let byID: [String:Definition]

    static func decode(_ data: Data) throws -> Self {
        let doc = try JSONDecoder().decode(Document.self,from:data)
        guard doc.version == 1, !doc.definitions.isEmpty,
              Set(doc.definitions.map(\.id)).count == doc.definitions.count,
              doc.definitions.allSatisfy({
                  !$0.id.isEmpty && $0.width > 0 && $0.depth > 0 &&
                  (3.4...240).contains($0.height) && (0..<6).contains($0.style)
              }) else { throw HarborDistrictDefinition.DefinitionError.invalidCatalog }
        return Self(byID:Dictionary(uniqueKeysWithValues:doc.definitions.map { ($0.id,$0) }))
    }
}

/// Positive yaw about +Y takes local +Z towards world +X.
struct HarborPlacementTransform: Decodable, Equatable {
    let placementID: String
    let definitionID: String
    var muralSide: Int? = nil
    let x, z, yaw: Float
    let seed: UInt32
    var frontage: Int? = nil
    var position: Vec { Vec(x,z) }
    var angle: Float { yaw }
    var isAxisAligned: Bool {
        let quarter = yaw / (.pi/2)
        return abs(quarter-quarter.rounded()) < 0.00001
    }
    func unrotate(_ p: Vec) -> Vec {
        let q = rotate(Vec(p.x,-p.y))
        return Vec(q.x,-q.y)
    }

    func rotate(_ p: Vec) -> Vec {
        let quarter = yaw / (.pi/2)
        if abs(quarter-quarter.rounded()) < 0.00001 {
            switch Int(quarter.rounded()) & 3 {
            case 1: return Vec(p.y,-p.x)
            case 2: return -p
            case 3: return Vec(-p.y,p.x)
            default: return p
            }
        }
        let c = cos(yaw), s = sin(yaw)
        return Vec(c*p.x+s*p.y,-s*p.x+c*p.y)
    }
}

struct HarborBusinessDefinition: Decodable, Equatable {
    enum Sign: String, Decodable, CaseIterable {
        case maris, redClaw, tideway, palmCourt, luna, bay
        enum Use { case hotel, restaurant, agency }
        var use: Use {
            switch self {
            case .maris, .palmCourt: .hotel
            case .redClaw, .luna: .restaurant
            case .tideway, .bay: .agency
            }
        }
    }
    let placementID: String
    let title, subtitle: String
    let color: UInt32
    let signSides: [Int]
    let sign: Sign?
    let bank: Bool?
    let cinema: Bool?
    let porch: Porch?
}

/// Merchant-kit addresses are local to the original authored square.
/// The district-wide streets and blocks live in HarborRoads.
struct HarborDistrictDefinition {
    struct Point: Hashable {
        let column,row: Int
    }
    struct Street: Hashable {
        enum Axis: Hashable { case eastWest,northSouth }
        let axis: Axis
        let line, span: Int
    }
    struct Block: Decodable {
        enum Surface: String, Decodable { case merchant }
        let id: String
        let column,row: Int
        let surface: Surface
        let plantings: [HarborPlanting]
        let furnishings: [HarborStreetFurnishing.Placement]
        var key: Point { Point(column:column,row:row) }
        var low: Vec { Vec(HarborDistrictDefinition.centers[column],HarborDistrictDefinition.centers[row]) }
        var high: Vec { Vec(HarborDistrictDefinition.centers[column+1],HarborDistrictDefinition.centers[row+1]) }

        func street(_ side: HarborStreetSide) -> Street {
            switch side {
            case .north: Street(axis:.eastWest,line:row,span:column)
            case .south: Street(axis:.eastWest,line:row+1,span:column)
            case .west: Street(axis:.northSouth,line:column,span:row)
            case .east: Street(axis:.northSouth,line:column+1,span:row)
            }
        }
        func junction(_ corner: HarborStreetCorner) -> Point {
            switch corner {
            case .northWest: Point(column:column,row:row)
            case .northEast: Point(column:column+1,row:row)
            case .southEast: Point(column:column+1,row:row+1)
            case .southWest: Point(column:column,row:row+1)
            }
        }
    }

    static let centers: [Float] = [-96,-48,0,48,96]
    static let streetWidth: Float = 11
    /// Right-hand lane center on the block-facing side of each street.
    static let laneOffset: Float = 2.8
    static let sidewalkInset: Float = 1.2

    static func loop(column:Int,row:Int,pedestrian:Bool,turnRadius:Float = 0) -> [Vec] {
        let inset = pedestrian ? streetWidth/2 + sidewalkInset : laneOffset
        let minX=centers[column]+inset, maxX=centers[column+1]-inset
        let minZ=centers[row]+inset, maxZ=centers[row+1]-inset
        let corners = [Vec(minX,minZ),Vec(maxX,minZ),Vec(maxX,maxZ),Vec(minX,maxZ)]
        return HarborCircle.market.route(corners,inset:inset,turnRadius:turnRadius)
    }
    private struct Document: Decodable {
        let version: Int
        let blocks: [Block]
        let placements: [HarborPlacementTransform]
        let businesses: [HarborBusinessDefinition]
    }
    let roads: HarborRoads
    let blocks: [Block]
    let catalog: BuildingCatalog
    let lots: [Lot]
    let furnishings: [HarborStreetFurnishing]

    func block(column:Int,row:Int) -> Block? {
        blocks.first { $0.column == column && $0.row == row }
    }

    // Shared borders resolve by a stable owner, not traversal order. The
    // renderer can assemble either block first without double-painted roads.
    func owns(_ block: Block, side: HarborStreetSide) -> Bool {
        let key = block.street(side)
        return owner(of:key)?.id == block.id
    }
    func owner(of key: Street) -> Block? {
        blocks.filter { candidate in
            HarborStreetSide.allCases.contains { candidate.street($0) == key }
        }.min(by: { $0.id < $1.id })
    }
    func owns(_ block: Block, corner: HarborStreetCorner) -> Bool {
        let key = block.junction(corner)
        return blocks.filter { candidate in
            HarborStreetCorner.allCases.contains { candidate.junction($0) == key }
        }.min(by: { $0.id < $1.id })?.id == block.id
    }

    func legacyArms(at key: Point) -> Set<HarborStreetSide> {
        let options: [(HarborStreetSide,Street)] = [
            (.north,Street(axis:.northSouth,line:key.column,span:key.row-1)),
            (.south,Street(axis:.northSouth,line:key.column,span:key.row)),
            (.west,Street(axis:.eastWest,line:key.row,span:key.column-1)),
            (.east,Street(axis:.eastWest,line:key.row,span:key.column))
        ]
        let validSpan = 0..<(Self.centers.count-1)
        return Set(options.compactMap { side,street in
            validSpan.contains(street.span) && owner(of:street) == nil ? side : nil
        })
    }

    static func decode(_ data: Data, catalog: BuildingCatalog) throws -> Self {
        let d = try JSONDecoder().decode(Document.self,from:data)
        let range = 0..<(centers.count-1)
        guard d.version == 1, d.blocks.count <= range.count * range.count,
              Set(d.blocks.map(\.id)).count == d.blocks.count,
              Set(d.blocks.map(\.key)).count == d.blocks.count,
              d.blocks.allSatisfy({ !$0.id.isEmpty && range.contains($0.column) && range.contains($0.row) })
        else { throw DefinitionError.invalidBlocks }
        guard d.blocks.allSatisfy({ block in
            block.plantings.count <= 40 && block.plantings.allSatisfy {
                $0.x.isFinite && $0.z.isFinite &&
                $0.x > block.low.x + streetWidth/2 && $0.x < block.high.x - streetWidth/2 &&
                $0.z > block.low.y + streetWidth/2 && $0.z < block.high.y - streetWidth/2
            }
        }) else { throw DefinitionError.invalidPlantings }
        return try Self(blocks:d.blocks,catalog:catalog,placements:d.placements,businesses:d.businesses)
    }

    /// Reassemble from the validated definitions when editing placements.
    func replacingPlacements(_ placements: [HarborPlacementTransform]) throws -> Self {
        try Self(blocks:blocks,catalog:catalog,placements:placements,businesses:lots.compactMap(\.business))
    }

    private init(blocks: [Block], catalog: BuildingCatalog, placements: [HarborPlacementTransform],
                 businesses: [HarborBusinessDefinition]) throws {
        roads = try HarborRoads.packaged.get()
        self.blocks = blocks
        self.catalog = catalog
        furnishings = try blocks.flatMap { block in
            let half = Self.streetWidth/2
            let pavement = HarborPavement(low:block.low+half,high:block.high-half)
            return try block.furnishings.map { try $0.resolve(from:block.low,on:pavement) }
        }
        let ids = Set(placements.map(\.placementID))
        let signs = Set(businesses.map(\.placementID))
        guard ids.count == placements.count, !ids.contains(""),
              signs.count == businesses.count, signs.isSubset(of:ids),
              businesses.filter({ $0.bank == true }).count <= 1
        else { throw DefinitionError.invalidPlacements }
        let tenants = Dictionary(uniqueKeysWithValues:businesses.map { ($0.placementID,$0) })
        lots = try placements.map { placement in
            guard placement.muralSide.map({ (0..<4).contains($0) }) ?? true,
                  placement.frontage.map({ (0..<4).contains($0) }) ?? true,
                  placement.yaw.isFinite, abs(placement.yaw) <= .pi*8,
                  let model = catalog.byID[placement.definitionID]
            else { throw DefinitionError.invalidPlacements }
            let business = tenants[placement.placementID]
            let lot = Lot(transform:placement,size:Vec(model.width,model.depth),height:model.height,
                          style:model.style,kind:model.kind,business:business)
            guard lot.lower.x >= CityLayout.low.x, lot.lower.y >= CityLayout.low.y,
                  lot.upper.x <= CityLayout.high.x, lot.upper.y <= CityLayout.high.y
            else { throw DefinitionError.invalidPlacements }
            if let business {
                guard !business.title.isEmpty, !business.subtitle.isEmpty, !business.signSides.isEmpty,
                      business.signSides.allSatisfy({ (0..<4).contains($0) }),
                      Set(business.signSides).count == business.signSides.count
                else { throw DefinitionError.invalidPlacements }
                if business.sign != nil {
                    guard let entry = GroundFloor(lot), business.signSides == [entry.side],
                          entry.side != placement.muralSide, !entry.bank, business.cinema != true
                    else { throw DefinitionError.invalidPlacements }
                }
            }
            if let porch = business?.porch {
                guard porch.halfWidth > 0, porch.halfWidth < model.width/2,
                      porch.depth > 0, porch.depth < model.depth, porch.ceiling > 0, porch.ceiling < 3.4,
                      (0...model.depth).contains(porch.overhang)
                else { throw DefinitionError.invalidPlacements }
            }
            return lot
        }
    }

    enum DefinitionError: Error { case invalidBlocks, invalidPlantings, invalidFurnishings, invalidPlacements, invalidCatalog }

    static func dataDirectory() throws -> URL {
        let relative = "Games/HarborDistrict/Data"
        let files = FileManager.default
        let roots = [Bundle.main.resourceURL,URL(fileURLWithPath:files.currentDirectoryPath)]
        guard let directory = roots.compactMap({ $0?.appendingPathComponent(relative) })
            .first(where:{ files.fileExists(atPath:$0.path) }) else { throw CocoaError(.fileNoSuchFile) }
        return directory
    }

    private static let packaged = Result<Self,Error> {
        let directory = try dataDirectory()
        let catalog = try BuildingCatalog.decode(Data(contentsOf:directory.appendingPathComponent("buildings.json")))
        return try decode(Data(contentsOf:directory.appendingPathComponent("district.json")),catalog:catalog)
    }

    static func bundled() throws -> Self { try packaged.get() }
}

/// A circular junction owns the swept approaches, planting bed and corner setbacks.
struct HarborCircle {
    let center: Vec
    let island: Float
    let curbRadius: Float
    static let market = HarborCircle(center:Vec(48,48),
                                     island:4.85,curbRadius:4.8)
    func route(_ corners: [Vec], inset: Float, turnRadius: Float) -> [Vec] {
        var path = [Vec]()
        for i in corners.indices {
            let p = corners[i]
            let radius = length(p-center) < 11 ? (inset < 5 ? 8.7 : 4.2) : turnRadius
            guard radius > 0 else { path.append(p); continue }
            let a = normalize(corners[(i+3)%4]-p), b = normalize(corners[(i+1)%4]-p)
            let pivot = p + (a+b)*radius
            for j in 0...10 {
                let angle = Float(j) * .pi / 20
                path.append(pivot-radius*(a*sin(angle)+b*cos(angle)))
            }
        }
        return path
    }

    func blocks(_ point: Vec, radius: Float) -> Bool {
        simd_length_squared(point-center) < (island+radius)*(island+radius)
    }
}

/// One closed outline drives the paving, the raised edge and the pedestrian foot height.
/// Points traverse +X towards +Z, so a top-facing fan uses reversed winding.
struct HarborPavement {
    let low, high: Vec
    static let radius: Float = 2.45
    static let width: Float = 0.14
    static let slab: Float = 0.104
    static let lip: Float = 0.135
    private static let quadrant: [Vec] = (0...6).map { step in
        let angle = Float(step) * .pi / 12
        return step == 6 ? Vec(0,1) : Vec(cos(angle),sin(angle))
    }
    private static let chordNormals = zip(quadrant,quadrant.dropFirst()).map { a,b in
        (a + b) / (1 + simd_dot(a,b))
    }

    private func radius(at sign: Vec) -> Float {
        let circle = HarborCircle.market
        let corner = center + sign * ((high-low)*0.5)
        return distance(corner,circle.center) < 9 ? circle.curbRadius : Self.radius
    }
    var center: Vec { (high+low)*0.5 }

    func height(at point: Vec) -> Float {
        let radius = radius(at:Vec(point.x > center.x ? 1 : -1,point.y > center.y ? 1 : -1))
        let q = simd_abs(point-center) - ((high-low)*0.5-radius)
        var distance = max(q.x,q.y)
        if distance > radius { return 0 }
        if min(q.x,q.y) > 0 {
            // Use the actual chord planes, not a circle that overhangs the polygon.
            for n in Self.chordNormals { distance = max(distance,simd_dot(q,n)) }
        }
        if distance > radius { return 0 }
        return distance > radius - Self.width ? Self.lip : Self.slab
    }

    func boundaries() -> ([Vec],[Vec]) {
        var outer = [Vec](), inner = [Vec]()
        for sign in [Vec(1,1),Vec(-1,1),Vec(-1,-1),Vec(1,-1)] {
            let radius = radius(at:sign)
            let origin = center + sign * ((high-low)*0.5-radius)
            for n in Self.quadrant {
                let direction = (sign.x == sign.y ? n : Vec(n.y,n.x)) * sign
                outer.append(origin + direction * radius)
                inner.append(origin + direction * (radius - Self.width))
            }
        }
        return (outer,inner)
    }
}

/// Shared by rendering and collision; visual LOD never changes these footprints.
struct HarborStreetFurnishing {
    enum Kind: String, Decodable, CaseIterable {
        case bench, pierBench, transitBench, bin, pierBin, stop, utility, crate, lamp, hydrant, phone, meter, news

        var isBench: Bool { self == .bench || self == .pierBench || self == .transitBench }
    }
    let kind: Kind
    let center, half: Vec
    let yaw, lift: Float
    var localHalf: Vec? = nil

    func worldOffset(_ local: Vec) -> Vec {
        guard localHalf != nil else { return local }
        return Vec(cos(yaw),-sin(yaw))*local.x + Vec(sin(yaw),cos(yaw))*local.y
    }

    static func streets(_ district: HarborDistrictDefinition) -> [Self] {
        district.furnishings + district.roads.blocks.flatMap { block in
            block.furniture.map { item in
                let h = item.half
                let bounds = h*abs(cos(item.yaw)) + Vec(h.y,h.x)*abs(sin(item.yaw))
                return Self(kind:item.kind,center:item.center,half:bounds,yaw:item.yaw,lift:0,localHalf:h)
            }
        }
    }

    /// Offsets are measured from the north-west road crossing. Half extents
    /// describe the footprint along the street axes after orienting the mesh.
    struct Placement: Decodable {
        let kind: Kind
        let x, z, halfWidth, halfDepth, yaw, lift: Float

        func resolve(from origin: Vec, on pavement: HarborPavement) throws -> HarborStreetFurnishing {
            let center = origin + Vec(x,z)
            let half = Vec(halfWidth,halfDepth)
            guard halfWidth > 0, halfDepth > 0, lift >= 0 else {
                throw HarborDistrictDefinition.DefinitionError.invalidFurnishings
            }
            for axis: Vec in [[-1,-1],[-1,1],[1,-1],[1,1]] {
                guard pavement.height(at:center+axis*half) == HarborPavement.slab else {
                    throw HarborDistrictDefinition.DefinitionError.invalidFurnishings
                }
            }
            return HarborStreetFurnishing(kind:kind,center:center,half:half,yaw:yaw,lift:lift)
        }
    }

    func blocks(_ point: Vec, radius: Float) -> Bool {
        guard lift == 0 else { return false }
        let d = point-center
        guard let h = localHalf else { return all(simd_abs(d) .< half+radius) }
        let local = Vec(dot(d,worldOffset([1,0])),dot(d,worldOffset([0,1])))
        return all(simd_abs(local) .< h+radius)
    }
}

// MARK: - Static city layout

/// Resolve placements once. Scenery, collision and camera queries share this value.
struct CityLayout {
    let district: HarborDistrictDefinition
    static let limit: Float = 120
    static let low = Vec(-190,-120), high = Vec(120,190)
    let extent = limit
    let lots: [Lot]
    let furnishings: [HarborStreetFurnishing]
    let interiors: [GroundFloor]
    let sectors: CitySectors

    init(district: HarborDistrictDefinition) {
        self.district = district
        furnishings = HarborStreetFurnishing.streets(district)
        lots = district.lots
        interiors = lots.compactMap(GroundFloor.init)
        sectors = CitySectors(lots:lots,furnishings:furnishings)
    }
}

enum LotKind: String, Decodable, CaseIterable {
    case terrace, commercial, warehouse, office, civic, apartment
}

/// A centered south-facing porch cut into the lot, measured from the sidewalk.
struct Porch: Decodable, Equatable {
    let halfWidth, depth, ceiling: Float
    let overhang: Float
}

struct BuildingSolid {
    struct Frame: Equatable {
        let center, half, axisX, axisZ: Vec
    }
    let placementID: String
    let lower, upper: Vec
    let base, height: Float
    let frame: Frame?

    init(placementID: String, lower: Vec, upper: Vec, base: Float, height: Float, frame: Frame? = nil) {
        self.placementID = placementID
        self.lower = lower
        self.upper = upper
        self.base = base
        self.height = height
        self.frame = frame
    }

    static func oriented(placementID: String, center: Vec, half: Vec, axisX: Vec, axisZ: Vec,
                         base: Float, height: Float) -> BuildingSolid {
        let x = normalize(axisX), z = normalize(axisZ)
        let extent = simd_abs(x)*half.x+simd_abs(z)*half.y
        return BuildingSolid(placementID:placementID,lower:center-extent,upper:center+extent,
                             base:base,height:height,frame:Frame(center:center,half:half,axisX:x,axisZ:z))
    }

    private var horizontalFrame: Frame {
        frame ?? Frame(center:(lower+upper)/2,half:(upper-lower)/2,axisX:Vec(1,0),axisZ:Vec(0,1))
    }

    func contains(_ point: Vec, margin: Float = 0) -> Bool {
        let f = horizontalFrame, d = point-f.center
        let local = Vec(dot(d,f.axisX),dot(d,f.axisZ))
        let outside = simd_max(simd_abs(local)-f.half,.zero)
        return dot(outside,outside) <= margin*margin
    }

    /// Parametric segment hit in the oriented horizontal box frame.
    func intersects(from a: Vec, to b: Vec, margin: Float = 0) -> Bool {
        let f = horizontalFrame
        let da = a-f.center, db = b-f.center
        let origin = Vec(dot(da,f.axisX),dot(da,f.axisZ))
        let finish = Vec(dot(db,f.axisX),dot(db,f.axisZ))
        let delta = finish-origin
        let half = f.half+margin
        var enter: Float = 0, exit: Float = 1
        for axis in 0..<2 {
            if abs(delta[axis]) < 0.000001 {
                if origin[axis] < -half[axis] || origin[axis] > half[axis] { return false }
                continue
            }
            let a = (-half[axis]-origin[axis])/delta[axis]
            let b = (half[axis]-origin[axis])/delta[axis]
            enter = max(enter,min(a,b))
            exit = min(exit,max(a,b))
            if enter > exit { return false }
        }
        return true
    }

    func rayEntry(from a: SIMD3<Float>, to b: SIMD3<Float>, margin: Float) -> Float? {
        let f = horizontalFrame
        let middleY = (base+height)/2
        let start = Vec(a.x-f.center.x,a.z-f.center.y)
        let end = Vec(b.x-f.center.x,b.z-f.center.y)
        let origin = SIMD3<Float>(dot(start,f.axisX),a.y-middleY,dot(start,f.axisZ))
        let finish = SIMD3<Float>(dot(end,f.axisX),b.y-middleY,dot(end,f.axisZ))
        let delta = finish-origin
        let half = SIMD3<Float>(f.half.x+margin,(height-base)/2+margin,f.half.y+margin)
        var enter: Float = 0, exit: Float = 1
        for axis in 0..<3 {
            if abs(delta[axis]) < 0.000001 {
                if origin[axis] < -half[axis] || origin[axis] > half[axis] { return nil }
                continue
            }
            let a = (-half[axis]-origin[axis])/delta[axis]
            let b = (half[axis]-origin[axis])/delta[axis]
            enter = max(enter,min(a,b))
            exit = min(exit,max(a,b))
            if enter > exit { return nil }
        }
        return exit >= 0 && enter <= 1 ? clamp(enter,0,1) : nil
    }
}

/// Two adjoining elevations supply the frontage between two anchor points.
/// The outside of a bend faces the road centre. A convex corner faces away.
struct HarborCornerArc {
    let sign, pivot: Vec
    let radius: Float
    let roadCenter: Vec?
    var concave: Bool { roadCenter != nil }
    func local(_ p: Vec) -> Vec { sign*p-pivot }
    func point(_ q: Vec) -> Vec { sign*(pivot+q) }
    /// Signed distance along an elevation to the break between straight and curved masonry.
    func junction(side: Int) -> Float? {
        let outward = [Vec(0,1),[1,0],[0,-1],[-1,0]][side]
        guard dot(sign,outward) > 0 else { return nil }
        return dot(sign*pivot,Vec(outward.y,-outward.x))
    }
    func boundary(_ t: Float) -> Vec {
        if let c = roadCenter {
            let a = c - Vec(radius,0), b = c - Vec(0,radius)
            let start = atan2(a.y,a.x), end = atan2(b.y,b.x)
            let angle = start+(end-start)*t
            let d = length(a) + (length(b)-length(a))*t
            return c - d*Vec(cos(angle),sin(angle))
        }
        let angle = t*Float.pi/2
        return radius*Vec(cos(angle),sin(angle))
    }
    func outside(_ q: Vec, margin: Float) -> Bool {
        guard min(q.x,q.y) > 0 else { return false }
        if let c = roadCenter {
            return length(c-q) < length(c-Vec(radius,0))-margin
        }
        return length(q) > radius+margin
    }
    func bend(_ p: Vec) -> Vec {
        let q = local(p)
        guard min(q.x,q.y) > 0 else { return p }
        let r = max(q.x,q.y)
        return point(boundary(0.5*(1+(q.y-q.x)/r))*(r/radius))
    }
}

struct Lot: Equatable {
    let transform: HarborPlacementTransform
    let size: Vec
    let height: Float
    let style: Int
    let kind: LotKind
    let business: HarborBusinessDefinition?
    var placementID: String { transform.placementID }
    var definitionID: String { transform.definitionID }
    var center: Vec { transform.position }
    var footprint: Vec {
        let x = simd_abs(transform.rotate([size.x/2,0]))
        let z = simd_abs(transform.rotate([0,size.y/2]))
        return (x+z)*2
    }
    var lower: Vec { center-footprint/2 }
    var upper: Vec { center+footprint/2 }
    var southPorch: Porch? { business?.porch }
    /// Distance from the seaward edge of the footprint to the promenade.
    /// Use the actual placement so a reused model takes on its neighbourhood.
    var inlandDistance: Float { CityLayout.limit-max(upper.x,-lower.y) }
    var arc: HarborCornerArc? {
        let circle = HarborCircle.market
        let delta = circle.center-center
        let localDelta = transform.unrotate(delta)
        let setback = simd_abs(localDelta)-size/2
        guard simd_reduce_min(setback) > 0, length(setback) < 14, southPorch == nil,
              kind == .warehouse || kind == .office || kind == .commercial || kind == .terrace else { return nil }
        let sign = Vec(localDelta.x > 0 ? 1 : -1,localDelta.y > 0 ? 1 : -1)
        // A symmetric setback gives an arc concentric with the road.
        let follow = (kind == .office || kind == .terrace) && abs(setback.x-setback.y) < 0.01
        var r = follow ? min(2*circle.curbRadius,simd_reduce_min(size)*0.72) :
            min(circle.curbRadius+2,simd_reduce_min(size)*0.49)
        if let room = GroundFloor(self) {
            // Leave a straight jamb and a clear route to the back of the room.
            guard dot(transform.rotate(sign),room.normal) > 0 else { return nil }
            r = min(r,room.half.x-GroundFloor.door-0.40,room.half.y-GroundFloor.wall)
        }
        let pivot = size/2-r
        return .init(sign:sign,pivot:pivot,radius:r,roadCenter:follow ? localDelta*sign-pivot : nil)
    }

    func contains(_ p: Vec) -> Bool {
        let local = transform.unrotate(p-center)
        guard simd_reduce_min(size/2-simd_abs(local)) > 0 else { return false }
        guard let arc else { return true }
        return !arc.outside(arc.local(local),margin:0)
    }

    /// A walk-in building only fills the footprint above its ceiling.
    /// The lower storey follows the same strips with a hollow centre.
    func curvedSolids(_ arc: HarborCornerArc, base: Float) -> [BuildingSolid] {
        let h = size/2
        func strip(_ a: Vec, _ b: Vec, _ bottom: Float) -> BuildingSolid {
            let p = arc.point(a), q = arc.point(b)
            return .oriented(placementID:placementID,center:center+transform.rotate((p+q)/2),
                             half:simd_abs(q-p)/2,axisX:transform.rotate([1,0]),
                             axisZ:transform.rotate([0,1]),base:bottom,height:height)
        }
        let low = -h-arc.pivot
        var parts = [strip(low,[0,arc.radius],base)]
        for i in 0..<32 {
            let a = arc.boundary(Float(32-i)/32), b = arc.boundary(Float(31-i)/32)
            let high = Vec(b.x,a.y)
            parts.append(strip([a.x,low.y],high,base))
            if base > 0 {
                let inner = Vec(a.x,b.y)*(1-GroundFloor.wall/arc.radius)
                parts.append(strip(inner,high,0))
            }
        }
        return parts
    }

    /// Cut the porch in local space, then take the bounds of each rotated slab.
    var solids: [BuildingSolid] {
        if let room = GroundFloor(self) { return room.solids }
        func wall(_ a: Vec, _ b: Vec, base: Float = 0) -> BuildingSolid {
            let localCenter = (a+b)/2
            return .oriented(placementID:placementID,center:center+transform.rotate(localCenter),
                             half:simd_abs(b-a)/2,axisX:transform.rotate([1,0]),
                             axisZ:transform.rotate([0,1]),base:base,height:height)
        }
        let low = -size/2, high = size/2
        if let arc { return curvedSolids(arc,base:0) }
        guard let porch = southPorch else { return [wall(low,high)] }
        let rear = high.y-porch.depth, half = porch.halfWidth
        return [wall(low,Vec(high.x,rear)),
                wall(Vec(low.x,rear),Vec(-half,high.y)),
                wall(Vec(half,rear),high),
                wall(Vec(-half,rear),Vec(half,high.y+porch.overhang),base:porch.ceiling)]
    }
}
