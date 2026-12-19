import simd

/// One face in wall metres. Plates accept both measured marks on a photograph
/// and regular window rows. UVs retain the source orientation on every cut.
struct LCPlate {
    struct Photo {
        let slot: Int
        var origin = Vec(1,0)
        var size = Vec(-1,1)

        func crop(_ rect: FacadeRect, within area: FacadeRect) -> Self {
            let scale = size/Vec(area.width,area.height)
            return Self(slot:slot,origin:origin+Vec(rect.l-area.l,area.t-rect.t)*scale,
                        size:Vec(rect.width,rect.height)*scale)
        }
    }

    enum Sign {
        case printed(ShopPrint)
        case photo(Photo,Int,Float)
        static func boardDepth(_ height: Float) -> Float { min(0.28,height*0.65) }

        var paint: Int {
            switch self {
            case .printed(let art): return art.paint
            case .photo(_,let slot,_): return slot
            }
        }
        var roof: Int {
            if case .printed = self { return CityMesh.marqueeRoof }
            return paint
        }
        var underside: Int {
            if case .printed = self { return CityMesh.blackAwning }
            return paint
        }
    }

    struct Opening {
        enum Finish {
            case inset(Photo,lining: Int?)
            case through
        }
        let bay: WindowBay
        let finish: Finish
    }

    let photo: Photo
    var doorPrint, signPrint: Photo?
    var openings = [Opening]()
    var balconies = [(door: FacadeRect,depth: Float)]()
    var signs = [(rect: FacadeRect,depth: Float,finish: Sign)]()
}

extension LCPhotoRecord {
    /// Manifest V runs up from the bottom. Local X runs from right to left.
    /// Use the same transform for the intact wall, its openings and their backs.
    func plate(in area: FacadeRect, slot: Int, lining: Int? = nil, row: Int = 0,
               reserved: [FacadeRect] = [], replaceDoors: Bool = false,
               replaceSigns: Bool = false, replaceGarage: Bool = false,
               tile: Float = 1, canopy: Int = 3, skyline: Bool = false,
               coverage: Float = 1, anchor: Float = 1, vertical: Float = 1) -> LCPlate {
        let count = Float(rows), v0 = 1-Float(row+1)/count
        // anchor is the texture u at wall-left. coverage is the fraction
        // shown, running toward wall-right, so a short tile crops instead of stretching.
        // vertical is the fraction of this strip kept from its top edge.
        let c = min(1,max(coverage,0.0001))
        let lead = min(1,max(c,anchor))
        let v = min(1,max(vertical,0.0001))
        let photo = LCPlate.Photo(slot:slot,origin:[lead,Float(row)/count],size:[-c,v/count])
        var plate = LCPlate(photo:photo)
        func across(_ u: Float) -> Float { area.l+area.width*(lead-u)/c }
        let shown = v0+(1-v)/count
        let span = v/count
        for i in 0..<featureCount {
            let mark = feature(at:i)
            let kind = LCFeatureKind(rawValue:mark.kind)
            let mid = (mark.v0+mark.v1)/2
            guard mid>=shown, mid<span+shown, !skyline || kind == .balcony else { continue }
            var l = across(mark.u1), r = across(mark.u0)
            if r<l { swap(&l,&r) }
            guard r>area.l+0.001, l<area.r-0.001 else { continue }
            l = max(l,area.l)
            r = min(r,area.r)
            let scale = count/v
            let box = FacadeRect(l:l,r:r,
                                 b:max(area.b,area.b+area.height*(mark.v0-shown)*scale),
                                 t:min(area.t,area.b+area.height*(mark.v1-shown)*scale))
            guard box.width>0.2, box.height>0.1 else { continue }
            if kind == .balcony {
                // A balcony mark spans the slab width from threshold to lintel.
                plate.balconies.append((box,mark.depth))
                continue
            }
            let crop = photo.crop(box,within:area)
            if kind == .door { plate.doorPrint = crop }
            if kind == .marquee { plate.signPrint = crop }
            if let lining, (kind == .door && replaceDoors) || (kind == .marquee && replaceSigns) ||
                (kind == .garage && replaceGarage) {
                var pieces = [box]
                for cut in reserved { pieces = pieces.flatMap { $0.excluding(cut) } }
                for piece in pieces {
                    let patch = LCPlate.Photo(slot:lining,size:Vec(-piece.width,piece.height)/tile)
                    plate.insert(piece,depth:0,photo:patch,lining:lining,area:area)
                }
            } else if kind == .marquee {
                plate.signs.append((box,LCPlate.Sign.boardDepth(box.height),.photo(crop,canopy,0)))
            } else if !reserved.contains(where:{ LCPanelValid(LCOverlap(box.panel,$0.panel)) }) {
                plate.insert(box,depth:kind == .door ? 0.34 : 0.28,photo:crop,
                             lining:kind == .window ? nil : lining,area:area)
            }
        }
        return plate
    }
}

extension LCPlate {
    /// Extend the trim at the lip over the full depth. Two texels on a
    /// 512-wide photograph stay inside narrow stone surrounds. Measure
    /// in photo space so fitting the wall or selecting a row keeps the strip.
    func revealBounds(_ rect: FacadeRect,in area: FacadeRect) -> FacadeRect {
        let strip = Vec(area.width,area.height) / abs(photo.size) / 256
        var bounds = FacadeRect(l:max(area.l,rect.l-strip.x),r:min(area.r,rect.r+strip.x),
                                b:max(area.b,rect.b-strip.y),t:min(area.t,rect.t+strip.y))
        func limit(_ other: FacadeRect) {
            if other.b<rect.t && other.t>rect.b {
                if other.r<=rect.l { bounds.l = max(bounds.l,other.r) }
                if other.l>=rect.r { bounds.r = min(bounds.r,other.l) }
            }
            if other.l<rect.r && other.r>rect.l {
                if other.t<=rect.b { bounds.b = max(bounds.b,other.t) }
                if other.b>=rect.t { bounds.t = min(bounds.t,other.b) }
            }
        }
        for opening in openings { limit(opening.bay.rect) }
        for balcony in balconies { limit(balcony.door) }
        return bounds
    }

    mutating func insert(_ rect: FacadeRect,depth: Float,photo: Photo,lining: Int?,area: FacadeRect) {
        let cut = LCOverlap(rect.panel,area.panel)
        guard LCPanelValid(cut) else { return }
        let box = FacadeRect(l:cut.l,r:cut.r,b:cut.b,t:cut.t)
        let bay = WindowBay(rect:box,depth:depth,measured:true)
        openings.append(.init(bay:bay,finish:.inset(photo,lining:lining)))
    }
}

extension FacadeRect {
    func excluding(_ hole: Self) -> [Self] {
        let cut = LCCutPanel(panel,hole.panel)
        return [cut.left,cut.right,cut.foot,cut.head].compactMap { p in
            LCPanelValid(p) ? Self(l:p.l,r:p.r,b:p.b,t:p.t) : nil
        }
    }
}

extension ElevationBuilder {
    /// Cut the photo around every marked opening, keeping its original UVs.
    func surface(_ plate: LCPlate,area: FacadeRect,batch: CityBatch) {
        var pieces = [area]
        for opening in plate.openings {
            let bay = opening.bay
            pieces = pieces.flatMap { $0.excluding(bay.rect) }
            switch opening.finish {
            case let .inset(photo,trim):
                let r = bay.rect
                let depth = close ? bay.depth : 0
                if depth>0 {
                    if let trim {
                        lining(bay.cut(),batch,trim,contact:0.36)
                    } else {
                        let bounds = plate.revealBounds(r,in:area)
                        let scale = plate.photo.size/Vec(area.width,area.height)
                        lining(bay.cut(),batch,plate.photo.slot,contact:0.36) { point,normal in
                            let unfolded = point-normal*point.z
                            let x = clamp(unfolded.x,bounds.l,bounds.r)
                            let y = clamp(unfolded.y,bounds.b,bounds.t)
                            return plate.photo.origin+Vec(x-area.l,area.t-y)*scale
                        }
                    }
                }
                if let damage = broken[bay.id(wall)] {
                    for piece in bay.panes() {
                        if damage.contains(piece) {
                            panel(batch,CityMesh.windowRecess,piece.l,piece.r,piece.b,piece.t,depth)
                        } else {
                            let crop = photo.crop(piece,within:r)
                            panel(batch,crop.slot,piece.l,piece.r,piece.b,piece.t,depth,crop.size,crop.origin)
                        }
                    }
                    bay.bars { bar,_ in
                        let crop = photo.crop(bar,within:r)
                        panel(batch,crop.slot,bar.l,bar.r,bar.b,bar.t,depth-0.01,crop.size,crop.origin)
                    }
                } else {
                    panel(batch,photo.slot,r.l,r.r,r.b,r.t,depth,photo.size,photo.origin)
                }
            case .through: break
            }
        }
        for rect in pieces {
            let crop = plate.photo.crop(rect,within:area)
            panel(shell,crop.slot,rect.l,rect.r,rect.b,rect.t,0,crop.size,crop.origin)
        }
        for (door,depth) in plate.balconies { balcony(door,depth:depth) }
        for (r,depth,finish) in plate.signs { marquee(r.l,r.r,r.b,r.t,depth,finish) }
    }
}
