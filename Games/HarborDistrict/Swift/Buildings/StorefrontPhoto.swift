import simd

/// Pixel rectangles are local to the photograph, with the origin at top left.
struct StorefrontPhoto: Equatable {
    let name: String
    let slot: Int
    let outer, glass: SIMD4<Float>
    // Restore the original proportions after power-of-two packing.
    let sourceAspect: Float
    let size: Vec
    var pixelAspect: Float { sourceAspect*size.y/size.x }

    static let arcade = Self(name:"restaurant_window",slot:CityMesh.storefrontStart,
                             outer:[2,3,254,254],glass:[28,104,228,246],sourceAspect:512/733.0,size:[256,256])
    static let white = Self(name:"shop_front3",slot:CityMesh.storefrontStart+2,
                            outer:[153,128,254,254],glass:[176,147,244,225],sourceAspect:1024/762.0,size:[256,256])
    static let standalone: [Self] = [.arcade,.white]
    static let street = ArchitectureCatalog.shared.bays.enumerated().compactMap { i,bay -> Self? in
        guard bay.kind == .shop else { return nil }
        return Self(name:bay.name,slot:CityMesh.bayStart+i,outer:[2,2,bay.size.x-2,bay.size.y-2],glass:bay.glass!,
                    sourceAspect:bay.aspect!,size:bay.size)
    }

    enum Part { case bay, glass, head, pier, foot }

    /// Full bays retain the entire photograph. Cut surrounds need square
    /// texels and at least 32 pixels per metre (half a 256 px bay over 4 m).
    func uv(_ part: Part, span: Vec) -> (size: Vec,origin: Vec)? {
        let o = outer, g = glass
        let box: SIMD4<Float>
        switch part {
        case .bay: box = o
        case .glass: box = g
        case .head: box = [o.x,o.y,o.z,g.y-1]
        case .pier: box = [o.x,g.y,g.x-3,g.w]
        case .foot: box = [o.x,g.w+2,o.z,o.w]
        }
        let pixels = Vec(box.z-box.x,box.w-box.y)
        var crop = pixels
        if part == .glass {
            let ratio = (span.x/span.y)/(pixelAspect*pixels.x/pixels.y)
            crop *= Vec(min(1,ratio),min(1,1/ratio))
        } else if part != .bay {
            let density = min(pixels.x/span.x,pixels.y/span.y)
            guard density >= 32 else { return nil }
            crop = span*density
        }
        let uv = Vec(-crop.x,crop.y)/size
        return (uv,(Vec(box.x,box.y)+pixels/2)/size-uv/2)
    }
}

/// Keep solid doors and painted shutter details in the same UV frame.
/// Wall X increases towards the viewer's left.
enum StreetBay {
    static let shutters = slots(.shutter)
    static let services = slots(.service)
    static let size: Vec = [-0.96875,0.96875]
    static let origin: Vec = [0.984375,0.015625]

    private static func slots(_ kind: ArchitectureCatalog.Bay.Kind) -> [Int] {
        let bays = ArchitectureCatalog.shared.bays
        return bays.indices.filter { bays[$0].kind == kind }.map { CityMesh.bayStart+$0 }
    }
}

extension RegionalBuilding {
    var storefrontPhoto: StorefrontPhoto {
        let photos = use == .hotel || style == .villa ? StorefrontPhoto.standalone : StorefrontPhoto.street
        return photos[(seed >> 1)%photos.count]
    }
}
