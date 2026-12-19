import simd

/// Pixel rectangles are local to the photograph, with the origin at top left.
struct StorefrontPhoto: Equatable {
    let name: String
    let slot: Int
    let frame, glass: SIMD4<Float>
    // Restore the original proportions after power-of-two packing.
    let sourceAspect: Float
    let size: Vec
    var printed: ShopPrint.Face? = nil
    var pixelAspect: Float { sourceAspect*size.y/size.x }

    static let arcade = Self(name:"restaurant_window",slot:CityMesh.storefrontStart,
                             frame:[2,3,254,254],glass:[28,104,228,246],sourceAspect:512/733.0,size:[256,256])
    static let white = Self(name:"shop_front3",slot:CityMesh.storefrontStart+2,
                            frame:[153,128,254,254],glass:[176,147,244,225],sourceAspect:1024/762.0,size:[256,256])
    static let standalone: [Self] = [.arcade,.white]
    static let street = ArchitectureCatalog.shared.bays.enumerated().compactMap { i,bay -> Self? in
        guard bay.kind == .shop else { return nil }
        return Self(name:bay.name,slot:CityMesh.bayStart+i,frame:bay.frame!,glass:bay.glass!,
                    sourceAspect:bay.aspect!,size:bay.size,printed:bay.sign)
    }

    static let byTrade: [String:[Self]] = {
        var result = [String:[Self]]()
        for photo in street {
            let bay = ArchitectureCatalog.shared.bays[photo.slot-CityMesh.bayStart]
            for trade in bay.trades ?? [] { result[trade,default:[]].append(photo) }
        }
        return result
    }()

    enum Part { case bay, glass, head, pier, foot }

    /// Keep repeated trim at the scale of its source storefront.
    func repeats(width: Float, height: Float) -> Int {
        max(1,Int((width/(height*sourceAspect)).rounded()))
    }

    // Lettering above the frame belongs to the whole shop, never to the wall trim.
    var header: SIMD4<Float> { [frame.x,frame.y,frame.z,glass.y-1] }

    /// Full bays retain the entire photograph. Cut surrounds need square
    /// texels and at least 32 pixels per metre (half a 256 px bay over 4 m).
    func uv(_ part: Part, span: Vec) -> (size: Vec,origin: Vec)? {
        let o = frame, g = glass
        let box: SIMD4<Float>
        switch part {
        case .bay: return ([-1,1],[1,0])
        case .glass: box = g
        case .head:
            // A name belongs on a whole shop or on its projecting sign.
            guard printed == nil else { return nil }
            box = header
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
    var storefrontPhoto: StorefrontPhoto { storefrontPhoto(at:0) }

    func storefrontPhoto(at index: Int, trade: String = "") -> StorefrontPhoto {
        let photos: [StorefrontPhoto]
        if use == .hotel || style == .villa {
            photos = StorefrontPhoto.standalone
        } else {
            photos = StorefrontPhoto.byTrade[trade.lowercased()] ?? StorefrontPhoto.street
        }
        let step = seed & 1 == 0 ? 1 : photos.count-1
        // Shift each pass through the collection without repeating at the seam.
        let shift = photos.count>2 ? index/photos.count : 0
        return photos[((seed >> 1)+(index+shift)*step)%photos.count]
    }

    /// Fit complete shops between corners. Scale the run as a unit so a
    /// narrow entrance and a wide shop retain their relative widths.
    func storefrontRun(width: Float,height: Float,trade: String = "") -> [(photo: StorefrontPhoto,width: Float)] {
        guard width>0, height>0 else { return [] }
        var bays = [(photo: StorefrontPhoto,width: Float)]()
        var total: Float = 0
        while total<width {
            let photo = storefrontPhoto(at:bays.count,trade:trade)
            let span = height*photo.sourceAspect
            if !bays.isEmpty && total+span/2>width { break }
            bays.append((photo,span))
            total += span
        }
        let scale = width/total
        for i in bays.indices { bays[i].width *= scale }
        return bays
    }
}
