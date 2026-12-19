import simd

/// Pixel rectangles are local to the photograph, with the origin at top left.
struct StorefrontPhoto: Equatable {
    let name: String
    let slot: Int
    let frame, glass: SIMD4<Float>
    // Restore the original proportions after power-of-two packing.
    let sourceAspect: Float
    let size: Vec
    var fullWidthHeader = false
    var pixelAspect: Float { sourceAspect*size.y/size.x }

    static let arcade = Self(name:"restaurant_window",slot:CityMesh.storefrontStart,
                             frame:[2,3,254,254],glass:[28,104,228,246],sourceAspect:512/733.0,size:[256,256])
    static let white = Self(name:"shop_front3",slot:CityMesh.storefrontStart+2,
                            frame:[153,128,254,254],glass:[176,147,244,225],sourceAspect:1024/762.0,size:[256,256])
    static let standalone: [Self] = [.arcade,.white]
    static let street = ArchitectureCatalog.shared.bays.enumerated().compactMap { i,bay -> Self? in
        guard bay.kind == .shop else { return nil }
        return Self(name:bay.name,slot:CityMesh.bayStart+i,frame:bay.frame!,glass:bay.glass!,
                    sourceAspect:bay.aspect!,size:bay.size,fullWidthHeader:true)
    }

    enum Part { case bay, glass, head, pier, foot }

    /// Fit whole photographs between corners, including the last repeat.
    func repeats(width: Float, height: Float) -> Int {
        max(1,Int((width/(height*sourceAspect)).rounded()))
    }

    /// The street fascia spans the shops above their doors and glass.
    /// Standalone entrances use the lintel of the measured frame.
    var header: SIMD4<Float> {
        fullWidthHeader ? [0,0,size.x,glass.y-1] : [frame.x,frame.y,frame.z,glass.y-1]
    }

    /// Full bays retain the entire photograph. Cut surrounds need square
    /// texels and at least 32 pixels per metre (half a 256 px bay over 4 m).
    func uv(_ part: Part, span: Vec) -> (size: Vec,origin: Vec)? {
        let o = frame, g = glass
        let box: SIMD4<Float>
        switch part {
        case .bay: return ([-1,1],[1,0])
        case .glass: box = g
        case .head: box = header
        case .pier: box = [o.x,g.y,g.x-3,g.w]
        case .foot: box = [o.x,g.w+2,o.z,o.w]
        }
        let pixels = Vec(box.z-box.x,box.w-box.y)
        var crop = pixels
        if part == .glass {
            let ratio = (span.x/span.y)/(pixelAspect*pixels.x/pixels.y)
            crop *= Vec(min(1,ratio),min(1,1/ratio))
        } else {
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
struct StreetBay {
    let slot: Int
    let size, origin: Vec
    static let shutters = photos(.shutter)
    static let services = photos(.service)

    private static func photos(_ kind: ArchitectureCatalog.Bay.Kind) -> [Self] {
        ArchitectureCatalog.shared.bays.enumerated().compactMap { i,bay -> Self? in
            guard bay.kind == kind else { return nil }
            let box = bay.opening ?? [0,0,bay.size.x,bay.size.y]
            let span = Vec(box.z-box.x,box.w-box.y)/bay.size
            // Keep the same inset relative to the opening on full photos and door tiles.
            let uv = Vec(-1,1)*span
            let origin = Vec(box.z,box.y)/bay.size + uv/64
            return Self(slot:CityMesh.bayStart+i,size:uv*(62.0/64),origin:origin)
        }
    }
}

extension RegionalBuilding {
    var storefrontPhoto: StorefrontPhoto {
        let photos = use == .hotel || style == .villa ? StorefrontPhoto.standalone : StorefrontPhoto.street
        return photos[(seed >> 1)%photos.count]
    }
}
