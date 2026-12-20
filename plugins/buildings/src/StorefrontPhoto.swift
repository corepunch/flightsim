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

    typealias Part = FacadeBand.Part

    /// Keep repeated trim at the scale of its source storefront.
    func repeats(width: Float, height: Float) -> Int {
        max(1,Int((width/(height*sourceAspect)).rounded()))
    }

    /// Share of the photograph occupied by the fascia above the glass.
    /// Names live on the shop-sign sheet, so this band is never sampled.
    var fasciaFraction: Float {
        guard size.y>0 else { return 0 }
        return min(0.9,max(0,(glass.y-frame.y)/size.y))
    }

    /// Full bays retain the photograph below the fascia. Cut surrounds need
    /// square texels and at least 32 pixels per metre (half a 256 px bay over 4 m).
    func uv(_ part: Part, span: Vec) -> (size: Vec,origin: Vec)? {
        let o = frame, g = glass
        let box: SIMD4<Float>
        switch part {
        case .bay: return ([-1,1],[1,0])
        case .glass: box = g
        case .head: return nil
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
        let photos = frontPhotos(trade)
        let step = seed & 1 == 0 ? 1 : photos.count-1
        // Shift each pass through the collection without repeating at the seam.
        let shift = photos.count>2 ? index/photos.count : 0
        return photos[((seed >> 1)+(index+shift)*step)%photos.count]
    }

    /// Trade matches lead. A short trade continues through the other shop
    /// photographs so one plate is not copied along the front. Hotel and
    /// villa entrances stay on the entrance set.
    private func frontPhotos(_ trade: String) -> [StorefrontPhoto] {
        // A venue has a continuous lobby behind the marquee, even when
        // there are more panes than lobby photographs.
        if trade == "lobby" { return StorefrontPhoto.byTrade["lobby"]! }
        if use == .hotel || style == .villa {
            return StorefrontPhoto.byTrade["entrance"]!
        }
        guard let named = StorefrontPhoto.byTrade[trade.lowercased()], !named.isEmpty else {
            return StorefrontPhoto.street
        }
        let have = Set(named.map(\.slot))
        let rest = StorefrontPhoto.street.filter { !have.contains($0.slot) }
        return named+rest
    }

    /// Place each shop at the photograph's aspect. Masonry fills a short
    /// remainder. Crop a bay only when it is wider than the opening left.
    func storefrontRun(width: Float,height: Float,trade: String = "") -> [(photo: StorefrontPhoto,width: Float)] {
        guard width>0, height>0 else { return [] }
        var bays = [(photo: StorefrontPhoto,width: Float)]()
        var total: Float = 0
        while total+0.02<width {
            let photo = storefrontPhoto(at:bays.count,trade:trade)
            let span = height*photo.sourceAspect
            let room = width-total
            if !bays.isEmpty && room<span/2 { break }
            let placed = min(span,room)
            bays.append((photo,placed))
            total += placed
            if placed<span { break }
        }
        return bays
    }
}
