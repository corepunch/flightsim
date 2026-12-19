import Foundation
import simd

/// Building data is partitioned like the terrain. Only visible cells need decoding.
struct RegionalPlans {
    let low: Vec
    private let bytes: Data
    private let cells: [Range<Int>]

    init(data: Data) throws {
        var reader = MeshReader(data:data)
        guard try reader.read(UInt32.self)==0x36504256 else { throw corruptPlan }
        low = try Vec(Float(reader.read(Int32.self)),Float(reader.read(Int32.self)))
        var ranges = [Range<Int>]()
        let grid = try SurveyGrid(origin:low)
        var end = 12+grid.count*4
        for _ in 0..<grid.count {
            let size = try Int(reader.read(UInt32.self))
            guard size <= data.count-end else { throw corruptPlan }
            ranges.append(end..<end+size)
            end += size
        }
        guard end == data.count else { throw corruptPlan }
        bytes = data
        cells = ranges
    }

    func plans(_ key: Int) throws -> [RegionalBuilding] {
        let range = cells[key]
        guard !range.isEmpty else { return [] }
        let block = bytes.subdata(in:range) as NSData
        var reader = MeshReader(data:try block.decompressed(using:.zlib) as Data)
        var plans = [RegionalBuilding]()
        while reader.offset < reader.data.count {
            plans.append(try RegionalBuilding(&reader))
        }
        return plans
    }
}

private let corruptPlan = CocoaError(.fileReadCorruptFile)

/// Each column shares its footprint clearance across all storeys.
struct RegionalBuilding {
    enum Use: Int {
        case enclosed, retail, shelter, fuel, garage, hotel = 6, skybridge, apartments
        var open: Bool { self == .shelter || self == .fuel }
    }
    struct Support {
        let center,along,extent: Vec
        let ground: Float
        init(_ reader: inout MeshReader) throws {
            along = try reader.position()
            center = try reader.position()
            ground = try reader.meters()
            extent = try reader.position()
            guard abs(simd_length_squared(along)-1)<0.001, extent.x>0, extent.y>0 else { throw corruptPlan }
        }
    }
    enum Style: Int, CaseIterable {
        case tenement, stucco, office, factory, weathered, modern, villa, historic
    }
    struct Run {
        let left,right: Float
        let clearance: [UInt8]
        let count: Int
        init(_ reader: inout MeshReader, width: Float, secondary: Bool) throws {
            left = try reader.meters()
            right = try reader.meters()
            count = try reader.short()
            guard left>=0, right>=left, right<=width+0.002, count<=Int(width)+1 else { throw corruptPlan }
            clearance = Array(try reader.take(secondary ? count*2 : count))
        }
    }
    struct Opening {
        static let service = 30 // Door.SERVICE in the entrance atlas.
        static let shopShutter = 33
        static let revolving = 34
        static let openPassage = 35
        static let sliding = 36
        let left,right,sill: Float
        let layout,room,tile: Int
        let depth: Float
        init(_ reader: inout MeshReader) throws {
            left = try reader.meters()
            right = try reader.meters()
            sill = try reader.meters()
            layout = try reader.byte()
            room = try reader.byte()
            tile = try reader.byte()
            depth = try Float(reader.byte())/80
            guard right>left, layout<=Self.sliding, room<32, tile<128 else { throw corruptPlan }
        }
    }
    struct Front {
        let core: Vec
        let lintel: Float
        enum Recess: Int {
            case flush, arcade, inset
            var depth: Float {
                switch self {
                case .flush: return 0
                case .arcade: return 2.6
                case .inset: return 1.15
                }
            }
        }
        let recess: Recess
        let openings: [Opening]
        // A projecting display needs a continuous street wall. Keep service
        // access, passages, arcades and residential windows on the survey line.
        var displayRow: Bool {
            recess == .flush && openings.contains { (1...9).contains($0.layout) } &&
            openings.allSatisfy { (1...9).contains($0.layout) || (12...14).contains($0.layout) }
        }
        var hasCore: Bool { core.y>core.x }
        init(_ reader: inout MeshReader, width: Float) throws {
            core = try reader.position()
            lintel = try reader.meters()
            guard let kind = try Recess(rawValue:reader.byte()) else { throw corruptPlan }
            recess = kind
            // VBP6 stores legacy canopy hints. Only storefronts choose shelter.
            let canopy = try reader.byte()
            _ = try reader.meters()
            let n = try reader.short()
            guard n>0, core.x>=0, core.y<=width, [0,6,7,11,38,40,50,52].contains(canopy),
                  recess == .flush || width>9 else { throw corruptPlan }
            openings = try (0..<n).map { _ in try Opening(&reader) }
        }
    }
    /// The cooker chooses a trim and an optional pair of photo and sign
    /// tiles. Signs 0–15 share the photo sheet, then three sheets hold 64, 32 and 128 signs.
    struct Frontage {
        let trim: Int
        let shop: (photo: Int, sign: Int)?
        init(_ reader: inout MeshReader) throws {
            trim = try reader.byte()
            let photo = try reader.byte(), sign = try reader.byte()
            guard [6,7,11,38,40,50,52].contains(trim),
                  (photo==255 && sign==255) || (photo<12 && sign<240) else { throw corruptPlan }
            shop = photo==255 ? nil : (photo,sign)
        }
    }
    struct Wall {
        enum Advertising { case mapped, streetFacing }
        let start,along: Vec
        let width,base,top: Float
        let facingRoof: Float?
        let light: SIMD4<Float>
        let serviceWall, utilityWall, mainFront: Bool
        let advertising: Advertising?
        let frontage: Frontage?
        let shops: [Shop]
        let front: Front?
        let runs: [Run]

        /// A measured plate can cover several storeys. A grid uses runs
        /// instead, so no wall has to guess a photo's window locations.
        var plate: LCPlate?

        func shopProjection(_ plan: RegionalBuilding) -> Float {
            guard plan.floors>1, hasBase(plan), let front, front.displayRow,
                  front.openings.count>1 else { return 0 }
            let scale = Float(FacadeImage.mix(plan.seed) & 255)/255
            return min(width*0.08,0.36+0.48*scale)
        }

        init(start: Vec, end: Vec, base: Float, top: Float, plate: LCPlate) {
            self.start = start
            width = length(end-start)
            along = (end-start)/width
            self.base = base
            self.top = top
            self.plate = plate
            light = .one
            facingRoof = nil
            serviceWall = false
            utilityWall = false
            mainFront = false
            advertising = nil
            frontage = nil
            shops = []
            front = nil
            runs = []
        }

        /// A lower neighbour can conceal part of a storey. Start glazing
        /// on the next complete floor in the building's common grid.
        func firstFloor(_ plan: RegionalBuilding) -> Int {
            if front != nil { return 1 }
            if base <= plan.street { return 0 }
            let level = plan.floorIndex(at:base)
            return min(plan.floors,level + (base>plan.floorBase(level)+0.001 ? 1 : 0))
        }

        /// Leave a storey for paint above the parapet and cover the row
        /// immediately against its lower lip. Never displace the street floor.
        func roofBand(_ plan: RegionalBuilding) -> Range<Int>? {
            guard let roof = facingRoof else { return nil }
            let start = max(1,firstFloor(plan),plan.floorIndex(at:roof-0.75))
            let end = min(plan.floors,plan.floorIndex(at:roof+min(3.2,plan.storey)-0.001)+1)
            return start<end ? start..<end : nil
        }

        init(_ reader: inout MeshReader) throws {
            start = try reader.position()
            let delta = try reader.position()-start
            width = simd_length(delta)
            base = try reader.meters()
            top = try reader.meters()
            let flags = try reader.byte(), kind = flags & 127
            guard width>0, top>base, kind<=9 else { throw corruptPlan }
            serviceWall = kind==4
            utilityWall = (4...7).contains(kind)
            // A side wall carries its own tenants after a corner or a garage cut.
            mainFront = kind==1 || kind==3
            advertising = kind==6 ? .mapped : (kind==7 ? .streetFacing : nil)
            along = delta/width
            light = try SIMD4<Float>(reader.read(SIMD4<UInt8>.self))/255
            facingRoof = flags & 128 != 0 ? try reader.meters() : nil
            if let roof = facingRoof, roof<base || roof>=top { throw corruptPlan }
            frontage = kind==3 ? try Frontage(&reader) : nil
            let count = kind==9 ? try reader.byte() : 0
            shops = try (0..<count).map { _ in try Shop(&reader) }
            front = mainFront || kind==8 || kind==9 ? try Front(&reader,width:width) : nil
            runs = front != nil || kind==2 ? [try Run(&reader,width:width,secondary:kind==2)] : []
        }
    }
    struct Shop {
        enum Kind: Int { case retail, dining, hotel, bakery, services }
        let kind: Kind
        let name: String
        let end: Float

        init(_ reader: inout MeshReader) throws {
            let code = try reader.byte(), size = try reader.byte()
            end = try reader.meters()
            guard (0...1).contains(end) else { throw corruptPlan }
            guard let kind = Kind(rawValue:code),
                  let name = String(data:try reader.take(size),encoding:.utf8) else { throw corruptPlan }
            self.kind = kind
            self.name = name
        }
    }
    struct Roof {
        enum Finish: Int { case unknown, zinc, slate, tile, glass, planted }
        let finish: Finish
        let vertices: [SIMD3<Float>]

        init(_ reader: inout MeshReader) throws {
            guard let material = try Finish(rawValue:reader.byte()) else { throw corruptPlan }
            finish = material
            let count = try reader.short()
            guard try reader.byte() == 0 else { throw corruptPlan } // Reserved in VBP6.
            vertices = try (0..<(count*3)).map { _ in try reader.point() }
        }
    }
    struct Facade {
        enum Profile: Int { case standard, metal, masonry, paint }
        let profile: Profile
        let color: SIMD3<Float>
        let shops: [Shop]

        init(_ reader: inout MeshReader) throws {
            guard let profile = try Profile(rawValue:reader.byte()) else { throw corruptPlan }
            self.profile = profile
            let bytes = try reader.take(3)
            color = SIMD3(Float(bytes[bytes.startIndex]),Float(bytes[bytes.startIndex+1]),
                          Float(bytes[bytes.startIndex+2]))/255
            let size = try reader.byte(), tenants = try reader.byte()
            // Older VBP6 plans put a building label before the tenant records.
            _ = try reader.take(size)
            shops = try (0..<tenants).map { _ in try Shop(&reader) }
        }
    }

    let roofDetails: Roof?
    let facade: Facade?
    let bottom,top,street: Float
    let seed,floors,wear: Int
    let style: Style
    let use: Use
    let supports: [Support]
    let stripe: Int
    let outline: [Vec]
    let roof: [UInt16]
    let walls: [Wall]
    let low,high: SIMD3<Float>
    // The street floor and the equal upper floors share one roof height.
    let streetHeight, storey: Float

    func floorBase(_ level: Int) -> Float {
        if level == 0 { return street }
        if level >= floors { return top }
        return street+streetHeight+Float(level-1)*storey
    }

    func floorIndex(at y: Float) -> Int {
        let first = floorBase(1)
        if y<first { return 0 }
        if y>=top { return floors }
        return 1+Int((y-first)/storey)
    }

    var usesHistoricBrick: Bool {
        style == .historic && use == .retail && (facade == nil || facade?.profile == .standard)
    }

    /// Catalogue placements supply the same world-space elevations and
    /// roof contours as a map. Bands may span several floors of one photo.
    init(contour: [Vec], walls: [Wall], height: Float, floors: Int, ground: Float, seed: Int) {
        outline = contour
        self.walls = walls
        self.seed = seed
        self.floors = floors
        top = height
        bottom = 0
        street = 0
        let layout = LCLayoutStoreys(height,Int32(floors),ground)
        streetHeight = layout.street
        storey = layout.upperCount == 0 ? layout.street : layout.upper
        roof = SurfaceContour.triangles(contour)!.flatMap { $0.map(UInt16.init) }
        let a = contour.reduce(contour[0],simd_min), b = contour.reduce(contour[0],simd_max)
        low = [a.x,0,a.y]
        high = [b.x,height,b.y]
        roofDetails = nil
        facade = nil
        wear = 0
        style = .tenement
        use = .enclosed
        supports = []
        stripe = 0
    }

    init(_ reader: inout MeshReader) throws {
        bottom = try reader.meters()
        top = try reader.meters()
        street = try reader.meters()
        seed = try Int(reader.read(UInt32.self))
        guard let finish = try Style(rawValue:reader.byte()) else { throw corruptPlan }
        style = finish
        floors = try reader.byte()
        wear = try reader.byte()
        // Optional supplements precede the VBP6 contours.
        let code = try reader.byte()
        guard code & 128 == 0, let kind = Use(rawValue:code & 31) else { throw corruptPlan }
        use = kind
        let contours = try reader.short(), sides = try reader.short()
        guard contours>0, floors>0, wear<=3, top>street, top>bottom else { throw corruptPlan }
        roofDetails = code & 32 == 0 ? nil : try Roof(&reader)
        facade = code & 64 == 0 ? nil : try Facade(&reader)
        var vertices = [Vec](), indices = [UInt16]()
        for _ in 0..<contours {
            let count = try reader.short()
            guard count>=3, vertices.count+count<=65536 else { throw corruptPlan }
            let ring = try (0..<count).map { _ in try reader.position() }
            guard let faces = SurfaceContour.triangles(ring), !faces.isEmpty else { throw corruptPlan }
            for face in faces {
                for i in face { indices.append(UInt16(vertices.count+i)) }
            }
            vertices.append(contentsOf:ring)
        }
        outline = vertices
        roof = indices
        let accent = kind == .fuel ? try reader.byte() : 0
        guard accent<=3 else { throw corruptPlan }
        stripe = [7,CityMesh.orange,40,38][accent]
        if kind.open {
            let count = try reader.short()
            supports = try (0..<count).map { _ in try Support(&reader) }
        } else {
            supports = []
        }
        let elevations = try (0..<sides).map { _ in try Wall(&reader) }
        walls = elevations
        let height = top-street, mean = height/Float(floors)
        // Recess ceilings and elevated connections are fixed by the district
        // collision mesh. Only redistribute height on unrestricted fronts.
        let grade = street, roof = top
        let flexible = floors>1 && kind != .garage && elevations.contains { $0.mainFront } &&
            !elevations.contains { wall in
                if let front = wall.front { return front.recess != .flush }
                return wall.base>grade && wall.top<roof
            }
        var groundHeight = mean
        if flexible {
            let spare = max(0,(mean-2.69)*Float(floors-1))
            let variation = Float((seed >> 8) & 255)/255
            groundHeight += variation*min(1.25,mean*0.35,spare)
        }
        let layout = LCLayoutStoreys(height,Int32(floors),groundHeight)
        streetHeight = layout.street
        storey = layout.upperCount == 0 ? layout.street : layout.upper
        let a = outline.reduce(outline[0],simd_min), b = outline.reduce(outline[0],simd_max)
        low = [a.x,min(bottom,supports.map(\.ground).min() ?? bottom),a.y]
        high = [b.x,top+(roofDetails?.vertices.map(\.y).max() ?? 0),b.y]
    }
}
