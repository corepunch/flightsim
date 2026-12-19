import simd

/// A measured display bay. Pixel rectangles are local to a 256 px photo
/// or one cell of the street sheet, with the origin at top left.
struct StorefrontPhoto: Equatable {
    let name: String
    let slot: Int
    let outer, glass: SIMD4<Float>
    private var cell: Int?

    static let arcade = Self(name:"restaurant_window",slot:CityMesh.storefrontStart,
                             outer:[2,3,254,254],glass:[28,104,228,246])
    static let green = Self(name:"shop_front12",slot:CityMesh.storefrontStart+1,
                            outer:[2,3,186,254],glass:[22,73,174,230])
    static let white = Self(name:"shop_front3",slot:CityMesh.storefrontStart+2,
                            outer:[153,128,254,254],glass:[176,147,244,225])
    static let red = Self(name:"shop_front15",slot:CityMesh.storefrontStart+3,
                          outer:[85,101,244,254],glass:[101,109,232,204])
    static let standalone: [Self] = [.arcade,.green,.white,.red]
    static let allCases = standalone + UrbanCatalog.shared.bays.enumerated().compactMap { i,bay -> Self? in
        guard bay.kind == .shop else { return nil }
        return Self(name:bay.name,slot:CityMesh.streetAtlas,outer:[2,2,254,254],glass:bay.glass!,cell:i)
    }

    enum Part { case bay, head, pier, foot }

    /// Full bays retain the entire photograph. Cut surrounds need square
    /// texels and at least 32 pixels per metre (half a 256 px bay over 4 m).
    func uv(_ part: Part, span: Vec) -> (size: Vec,origin: Vec)? {
        let o = outer, g = glass
        let box: SIMD4<Float>
        switch part {
        case .bay: box = o
        case .head: box = [o.x,o.y,o.z,g.y-1]
        case .pier: box = [o.x,g.y,g.x-3,g.w]
        case .foot: box = [o.x,g.w+2,o.z,o.w]
        }
        let pixels = Vec(box.z-box.x,box.w-box.y)
        var crop = pixels
        if part != .bay {
            let density = min(pixels.x/span.x,pixels.y/span.y)
            guard density >= 32 else { return nil }
            crop = span*density
        }
        let size = Vec(-crop.x,crop.y)/256
        let origin = (Vec(box.x,box.y)+pixels/2)/256-size/2
        guard let cell else { return (size,origin) }
        return StreetBay.uv(cell,size,origin)
    }
}

/// Keep solid doors and painted shutter details in the same UV frame.
/// Wall X increases towards the viewer's left.
enum StreetBay {
    static let shutters = cells(.shutter)
    static let services = cells(.service)

    private static func cells(_ kind: UrbanCatalog.Bay.Kind) -> [Int] {
        let bays = UrbanCatalog.shared.bays
        return bays.indices.filter { bays[$0].kind == kind }
    }

    static func uv(_ cell: Int,_ size: Vec = [-0.96875,0.96875],
                   _ origin: Vec = [0.984375,0.015625]) -> (size: Vec,origin: Vec) {
        let grid = Vec(8,4)
        return (size/grid,(origin+Vec(Float(cell%8),Float(cell/8)))/grid)
    }
}

extension RegionalBuilding {
    var storefrontPhoto: StorefrontPhoto {
        let photos: [StorefrontPhoto] = use == .hotel || style == .villa ? [.arcade,.white] : StorefrontPhoto.allCases
        return photos[(seed >> 1)%photos.count]
    }
}
