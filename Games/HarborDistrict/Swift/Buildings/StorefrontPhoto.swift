import simd

/// One complete display bay per photograph. The outer rectangle excludes
/// adjacent doors, reflective transoms and the original tenant's lettering.
enum StorefrontPhoto: String, CaseIterable {
    case arcade = "restaurant_window"
    case green = "shop_front12"
    case white = "shop_front3"
    case red = "shop_front15"

    var slot: Int { CityMesh.storefrontStart + Self.allCases.firstIndex(of:self)! }

    private var frame: (outer: SIMD4<Float>, glass: SIMD4<Float>) {
        // Left, top, right, bottom in the 256 px shop photographs.
        switch self {
        case .arcade: return ([2,3,254,254],[28,104,228,246])
        case .green:  return ([2,3,186,254],[22,73,174,230])
        case .white:  return ([153,128,254,254],[176,147,244,225])
        case .red:    return ([85,101,244,254],[101,109,232,204])
        }
    }

    enum Part { case bay, head, pier, foot }

    func uv(_ part: Part) -> (size: Vec,origin: Vec) {
        let (o,g) = frame
        let box: SIMD4<Float>
        switch part {
        case .bay: box = o
        case .head: box = [o.x,o.y,o.z,g.y-3]
        case .pier: box = [o.x,g.y,g.x-3,g.w]
        case .foot: box = [o.x,g.w+2,o.z,o.w]
        }
        // Wall X increases towards the viewer's left.
        return (Vec(box.x-box.z,box.w-box.y)/256,Vec(box.z,box.y)/256)
    }
}

extension RegionalBuilding {
    var storefrontPhoto: StorefrontPhoto {
        let photos: [StorefrontPhoto] = use == .hotel || style == .villa ? [.arcade,.white] : StorefrontPhoto.allCases
        return photos[(seed >> 1)%photos.count]
    }
}
