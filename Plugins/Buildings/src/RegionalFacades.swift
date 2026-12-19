import Foundation
import simd

/// A tile repeats on pier and floor boundaries. The opening is measured
/// from the top left of one cell, with equal margins on both sides.
struct FacadeFit: Decodable {
    enum Family: String, Decodable {
        case poor, mid, rich, industrial, photo

        // Two rows of eight window variants per family in panes.jpg.
        // Photo finishes borrow the mid row when a repeated bay swaps its sash.
        var firstWindow: Int {
            switch self {
            case .poor: return 0
            case .mid, .photo: return 16
            case .rich: return 32
            case .industrial: return 48
            }
        }
    }
    let name: String
    let family: Family
    let columns, rows: Int
    let ornament: Bool
    let left, head, sill: Float
    var right: Float { 1-left }
    var grid: Vec { [Float(columns),Float(rows)] }

    /// The two halves of the wide photo contain the original windows and
    /// eight more from the family sheet. The third pair uses the remaining
    /// eight panes. Cycle by pairs to vary narrow towers as well as long rows.
    func windowCell(origin: Vec, column: Int, row: Int) -> Vec {
        let pair = columns/2
        let x = (column+Int(origin.x)) % pair
        let y = (row+Int(origin.y)) % rows
        let across = column/pair, down = row/rows
        let group = (across+2*down+Int(origin.x)/pair)%3
        let count = pair*rows
        let local = (y*pair+x+3*down+across/3)%count
        if group<2 { return Vec(Float(group*pair+local%pair),Float(local/pair)) }
        let index = family.firstWindow+count+local
        return Vec(Float(index%8),Float(rows+index/8))
    }
}

/// The catalogue and all building photographs share one fixed directory.
/// An asset name can never redirect a lookup to a map or a source library.
struct ArchitectureCatalog: Decodable {
    struct Bay: Decodable {
        enum Kind: String, Decodable { case shop, service, shutter }
        let name: String
        let kind: Kind
        let size: Vec
        let frame, glass, opening: SIMD4<Float>?
        let aspect: Float?
        let trades: [String]?
        let sign: ShopPrint.Face?
    }
    struct Choice: Decodable {
        enum Use: String, Decodable {
            case mid, stucco, office, industrial, poor, rich, modern, historic
            case tower, hotel, apartments, brick
        }
        let use: Use
        let names: [String]
    }
    let choices: [Choice]
    struct Panel: Decodable {
        enum Finish: String, Decodable { case mineral, metal }
        let name: String
        let finish: Finish

        static let groups = Dictionary(grouping:ArchitectureCatalog.shared.panels.indices) {
            ArchitectureCatalog.shared.panels[$0].finish
        }
    }
    let facades: [FacadeFit]
    let bays: [Bay]
    let panels: [Panel]

    static let directory = LCBuildingResources.directory
    static func file(_ name: String) -> URL {
        precondition(!name.isEmpty && !name.contains("/") && name != "." && name != "..")
        return directory.appendingPathComponent(name)
    }

    static let shared: ArchitectureCatalog = {
        do {
            return try JSONDecoder().decode(Self.self,from:Data(contentsOf:file("catalog.json")))
        } catch { fatalError("Invalid architecture catalogue: \(error)") }
    }()
}

/// Each texture owns one wall and one glazing material across all styles and distances.
struct FacadeImage: Hashable, CaseIterable {
    let rawValue: Int
    private static let fits = ArchitectureCatalog.shared.facades
    static let allCases = fits.indices.map { Self(rawValue:$0) }
    private static let byName = Dictionary(uniqueKeysWithValues:allCases.map { ($0.fit.name,$0) })

    var fit: FacadeFit { Self.fits[rawValue] }
    var wallSlot: Int { CityMesh.fittedFacadeStart + rawValue }
    var windowSlot: Int { CityMesh.fittedWindowStart + rawValue }

    static func named(_ name: String) -> Self { byName[name+"-facade"]! }

    private static let groups = Dictionary(uniqueKeysWithValues:ArchitectureCatalog.shared.choices.map { choice in
        (choice.use,choice.names.map { byName[$0]! })
    })

    static func use(_ skyline: Int, floors: Int) -> ArchitectureCatalog.Choice.Use {
        switch skyline {
        case CityMesh.hotelSkyline: return floors >= 8 ? .tower : .hotel
        case CityMesh.apartmentSkyline: return .apartments
        case CityMesh.historicBrickSkyline: return .brick
        default:
            switch RegionalBuilding.Style(rawValue:skyline-12)! {
            case .tenement: return .mid
            case .weathered: return .poor
            case .historic: return .historic
            case .stucco: return .stucco
            case .villa: return .rich
            case .office: return .office
            case .modern: return .modern
            case .factory: return .industrial
            }
        }
    }

    static func choices(_ skyline: Int, floors: Int = 0) -> [FacadeImage] {
        groups[use(skyline,floors:floors)]!
    }

    /// The parcel seed is a product of grid coordinates. Along a straight
    /// street those products share their low bits, so `seed >> 1` selects
    /// one photo for the whole block.
    static func mix(_ seed: Int) -> UInt32 {
        var code = UInt32(truncatingIfNeeded:seed)
        code = (code ^ (code >> 16)) &* 0x7feb352d
        code = (code ^ (code >> 15)) &* 0x846ca68b
        code ^= code >> 16
        return code
    }

    /// Houses, tenements and stucco blocks share one compiled finish.
    /// Keep offices and hotels on their own lists, and let a residential
    /// street draw brick, concrete and darker stone as well as its plaster.
    static func row(_ skyline: Int, floors: Int = 0) -> [FacadeImage] {
        let primary = choices(skyline,floors:floors)
        switch use(skyline,floors:floors) {
        case .office, .modern, .industrial, .tower, .hotel:
            return primary
        default:
            break
        }
        let breaks = ["course-facade","pier-facade","shaft-facade","claret-facade",
                      "dock-facade","concrete-facade","oxide-facade","slate-facade"]
        var seen = Set(primary.map(\.fit.name))
        var mixed = primary
        for name in breaks {
            guard let image = byName[name], seen.insert(name).inserted else { continue }
            mixed.append(image)
        }
        return mixed
    }
}

extension RegionalBuilding {
    var baseSkyline: Int {
        if use == .hotel { return CityMesh.hotelSkyline }
        if usesHistoricBrick { return CityMesh.historicBrickSkyline }
        if use == .apartments && wear > 0 && floors > 1 { return CityMesh.apartmentSkyline }
        return 12+style.rawValue
    }

    /// Only unglazed surfaces use a material tile. Keep the wall finish
    /// on the end wall even when the street façade has a different trim.
    var blindWallSlot: Int {
        switch facade?.profile {
        case .metal: return panelSlot
        case .masonry: return CityMesh.brick
        case .paint: return CityMesh.weatheredPlaster
        case .standard, nil:
            if style == .factory || style == .modern { return panelSlot }
            if use == .garage { return 8 }
            if usesHistoricBrick { return CityMesh.brick }
            if style == .stucco || style == .villa { return CityMesh.weatheredPlaster }
            return 8
        }
    }

    // Broad bands above shop windows need visible joints at street distance.
    // Keep the photographed cladding continuous across lintels and piers.
    var storefrontWallSlot: Int {
        switch facade?.profile {
        case .metal: return panelSlot
        case .masonry: return CityMesh.brick
        default: return style == .office || style == .modern || style == .factory ? panelSlot : CityMesh.brick
        }
    }

    private var panelSlot: Int {
        let industrial = facade?.profile == .metal || style == .factory
        let options = ArchitectureCatalog.Panel.groups[industrial ? .metal : .mineral]!
        return CityMesh.panelStart+options[(seed >> 8)%options.count]
    }

    var facadeImage: FacadeImage {
        let options = FacadeImage.row(baseSkyline,floors:floors)
        return options[Int(FacadeImage.mix(seed) % UInt32(options.count))]
    }
    var facadeFit: FacadeFit { facadeImage.fit }

    /// The last course of a carved facade belongs just above the shops.
    /// Wrap the plain courses independently, including on partial walls.
    func facadeCell(for image: FacadeImage, floor: Int) -> Vec {
        let start = facadeOrigin(for:image)
        let fit = image.fit
        if !fit.ornament { return start+Vec(0,Float(floors-1-floor)) }
        let plain = fit.rows-1
        let row = floor == 1 ? plain : (plain+1-floor%plain)%plain
        return [start.x,Float(row)]
    }

    func facadeOrigin(for image: FacadeImage) -> Vec {
        let fit = image.fit
        let code = FacadeImage.mix(seed ^ 0x51ed15ed)
        let courses = floors-1
        let row = courses>fit.rows ? (fit.rows-courses%fit.rows)%fit.rows : Int(code >> 8)%fit.rows
        return [Float(Int(code) % fit.columns),Float(row)]
    }
}

extension RegionalBuilding.Wall {
    struct Mural {
        let index: Int
        let left, bottom, width, height: Float
    }

    /// Keep a full piece on one uninterrupted wall, at the same position
    /// and scale across streaming boundaries and changes of detail.
    func mural(_ plan: RegionalBuilding) -> Mural? {
        guard !plan.use.open, plan.use != .garage, plan.use != .skybridge,
              !utilityWall, advertising == nil, width>=4.6 else { return nil }
        let roof = facingRoof ?? (base>plan.street+1 && top==plan.top ? base : nil)
        let band = roofBand(plan)
        guard runs.isEmpty || band != nil else { return nil }
        let floor = max(roof ?? plan.street,base)
        let ceiling = band.map { plan.floorBase($0.upperBound) } ?? top
        let bottom = floor + (roof == nil ? 0.30 : 0.22)
        let height = min(3.35,plan.storey,ceiling-bottom-0.10)
        guard height>=2.35, !hasBase(plan) || bottom>=plan.floorBase(1) else { return nil }

        // Mix the building seed with the wall bearing. Aligned grid lots
        // otherwise share low bits and produce long rows of identical art.
        let bearing = Int((atan2(along.y,along.x)+Float.pi)*100)
        var code = UInt32(plan.seed) ^ (UInt32(bearing) &* 0x9e3779b9)
        code = (code ^ (code >> 16)) &* 0x7feb352d
        code = (code ^ (code >> 15)) &* 0x846ca68b
        code ^= code >> 16
        let chance = roof == nil ? 48 : (top-floor>=6 ? 42 : 12)
        guard Int(code%100)<chance else { return nil }
        let span = min(width-0.6,4.6+Float((code >> 10)%15)*0.1)
        let fraction = 0.22+Float((code >> 16)%57)*0.01
        let left = 0.3+(width-span-0.6)*fraction
        return Mural(index:Int(code >> 29),left:left,bottom:bottom,width:span,height:height)
    }

    func hasBase(_ plan: RegionalBuilding) -> Bool {
        !runs.isEmpty && base<=plan.street && top==plan.top && (front != nil || plan.bottom<plan.street) &&
            plan.use != .skybridge && plan.use != .garage && !plan.use.open
    }

}

/// Each column of the shop sheet is one collection in reading order.
/// Keep the trade supplied by the survey and select fictional artwork for it.
struct ShopPrint: Equatable {
    enum Collection: Int, Decodable { case restaurants, counters, merchants, hotels, services, local, badges }
    enum Badge: Int { case plate, cup, burger, sandwich, beer, pastry, pizza, cone,
                          key, ring, beauty, hat, parcel, pharmacy, bank, stars }
    struct Face: Decodable, Equatable {
        let collection: Collection
        let row: Int
    }
    let face: Face
    var collection: Collection { face.collection }
    var row: Int { face.row }
    let badge: Badge
    static let badgeStart = Float(Collection.badges.rawValue*320)/2048
    // Four pixels of extrusion on each edge of a 320 x 64 sign cell.
    static let aspect: Float = 312/56

    // Display windows without a surveyed tenant use the general merchant prints.
    init(_ shop: RegionalBuilding.Shop?,seed: Int,ordinal: Int,printed: Face? = nil) {
        let collection: Collection
        let options: [Int]
        switch shop?.name.lowercased() ?? "" {
        case "cafe","coffee":
            (collection,options,badge) = (.counters,[0,1,2,3,4,5,6,7,14],.cup)
        case "fast food","burger":
            (collection,options,badge) = (.counters,[8,9,10,11,12,13,15],.burger)
        case "sandwich","deli":
            (collection,options,badge) = (.local,[10,11,12,13],.sandwich)
        case "bar","pub":
            (collection,options,badge) = (.local,[6,7,8,9],.beer)
        case "pizza":
            (collection,options,badge) = (.local,[0,1],.pizza)
        case "sushi":
            (collection,options,badge) = (.local,[14,15],.plate)
        case "ice cream","chocolate","confectionery":
            (collection,options,badge) = (.local,[4,5],.cone)
        case "bakery","pastry":
            (collection,options,badge) = (.local,[2,3,5],.pastry)
        case "bank":
            (collection,options,badge) = (.hotels,[8,9,10,11],.bank)
        case "copy center","stationery":
            (collection,options,badge) = (.services,[0,1,3],.parcel)
        case "pharmacy":
            (collection,options,badge) = (.services,[4,5],.pharmacy)
        case "market","supermarket":
            (collection,options,badge) = (.services,[6,7],.parcel)
        case "newsstand":
            (collection,options,badge) = (.services,[8],.parcel)
        case "books":
            (collection,options,badge) = (.services,[9,14,15],.parcel)
        case "mobile":
            (collection,options,badge) = (.services,[10,11],.stars)
        case "video","video rental":
            (collection,options,badge) = (.merchants,[10,12],.stars)
        case "electronics","camera":
            (collection,options,badge) = (.merchants,[8,12,14],.stars)
        case "beauty":
            (collection,options,badge) = (.services,[12,13],.beauty)
        case "cosmetics","hairdresser","florist":
            (collection,options,badge) = (.merchants,[0,1,2,7],.beauty)
        case "variety store","department store","shopping center","shop":
            (collection,options,badge) = (.services,[2,14,15],.parcel)
        case "jewelry","watches":
            (collection,options,badge) = (.merchants,[3,5,6,11],.ring)
        case "clothes","shoes","fabric","tailor":
            (collection,options,badge) = (.merchants,[0,1,2,4,7,8,11],.hat)
        default:
            switch shop?.kind ?? .retail {
            case .dining, .bakery:
                (collection,options,badge) = (.restaurants,Array(0..<16),.plate)
            case .hotel:
                (collection,options,badge) = (.hotels,Array(0..<8),.key)
            case .services:
                (collection,options,badge) = (.hotels,Array(12..<16),.stars)
            case .retail:
                (collection,options,badge) = (.merchants,[4,7,8,9,10,11,12,13,14,15],.parcel)
            }
        }
        // The ordinal covers every wall of the building, including side
        // entrances. The same tenant keeps its print through LOD changes.
        // Use different bits from the masonry choice on the same parcel.
        let index = (Int(FacadeImage.mix(seed) >> 16)+ordinal)%options.count
        face = printed ?? Face(collection:collection,row:options[index])
    }

    var paint: Int {
        let red = CityMesh.redAwning, blue = CityMesh.blueAwning, green = CityMesh.greenAwning
        let black = CityMesh.blackAwning, gold = CityMesh.ochreAwning
        switch collection {
        case .restaurants:
            return [red,black,green,red,black,blue,red,blue,black,green,blue,red,red,blue,green,black][row]
        case .counters:
            return [red,green,black,blue,gold,red,green,black,red,blue,green,gold,blue,red,red,black][row]
        case .merchants:
            return [black,red,green,black,red,green,black,black,red,gold,blue,black,black,green,black,green][row]
        case .hotels:
            return [green,blue,red,black,green,black,green,red,blue,blue,black,green,black,red,red,green][row]
        case .services:
            return [blue,gold,red,blue,green,blue,red,black,blue,green,gold,black,black,red,blue,red][row]
        case .local:
            return [red,green,black,red,blue,red,black,green,green,blue,red,black,green,blue,red,green][row]
        case .badges: return black
        }
    }

    // The packer extrudes four pixels around each face. Wall X increases
    // towards the viewer's left, so U runs backwards.
    func uv(side: Bool) -> (Vec,Vec) {
        let column = side ? Collection.badges : collection
        let index = side ? badge.rawValue : row
        let width = side ? 64 : 320
        let sheet = Vec(2048,1024)
        return (Vec(Float(8-width),56)/sheet,
                Vec(Float(column.rawValue*320+width-4),Float(index*64+4))/sheet)
    }
}

extension ElevationBuilder {
    func printSign(_ art: ShopPrint,_ start: Vec,_ end: Vec,_ b: Float,_ t: Float,side: Bool = false) {
        let delta = simd_normalize(end-start)
        let normal = Point(delta.y,0,-delta.x)
        func point(_ p: Vec,_ y: Float) -> Point { [p.x,y,p.y] }
        let (size,origin) = art.uv(side:side)
        let light: SIMD4<Float> = side ? [0.78,0.66,0.66,0.78] : [1,0.84,0.84,1]
        face(upper,CityMesh.shopPrint,point(start,b),point(start,t),point(end,t),point(end,b),
             normal,size,origin,light)
    }
}
