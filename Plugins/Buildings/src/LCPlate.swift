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
            case inset(Photo,lining: Int)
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
    func plate(in area: FacadeRect, slot: Int, lining: Int, row: Int = 0,
               reserved: [FacadeRect] = [], replaceDoors: Bool = false,
               replaceSigns: Bool = false, replaceGarage: Bool = false,
               tile: Float = 1, canopy: Int = 3, skyline: Bool = false) -> LCPlate {
        let count = Float(rows), v0 = 1-Float(row+1)/count
        let photo = LCPlate.Photo(slot:slot,origin:[1,Float(row)/count],size:[-1,1/count])
        var plate = LCPlate(photo:photo)
        for i in 0..<featureCount {
            let mark = feature(at:i)
            let kind = LCFeatureKind(rawValue:mark.kind)
            let mid = (mark.v0+mark.v1)/2
            guard mid>=v0, mid<v0+1/count, !skyline || kind == .balcony else { continue }
            let box = FacadeRect(l:area.l+area.width*(1-mark.u1),r:area.l+area.width*(1-mark.u0),
                                 b:area.b+area.height*(mark.v0-v0)*count,t:area.b+area.height*(mark.v1-v0)*count)
            guard box.width>0.2, box.height>0.1 else { continue }
            if kind == .balcony {
                // A balcony mark spans the slab width from threshold to lintel.
                plate.balconies.append((box,mark.depth))
                continue
            }
            let crop = photo.crop(box,within:area)
            if kind == .door { plate.doorPrint = crop }
            if kind == .marquee { plate.signPrint = crop }
            if (kind == .door && replaceDoors) || (kind == .marquee && replaceSigns) ||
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
                plate.insert(box,depth:kind == .door ? 0.34 : 0.28,photo:crop,lining:lining,area:area)
            }
        }
        return plate
    }
}

extension LCPlate {
    mutating func insert(_ rect: FacadeRect,depth: Float,photo: Photo,lining: Int,area: FacadeRect) {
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
                if depth>0 { lining(bay.cut(),batch,trim,contact:0.36) }
                if let damage = broken[bay.id(wall)] {
                    for piece in bay.panes() {
                        if damage.contains(piece) {
                            panel(batch,CityMesh.windowRecess,piece.l,piece.r,piece.b,piece.t,depth)
                        } else {
                            let crop = photo.crop(piece,within:r)
                            panel(batch,crop.slot,piece.l,piece.r,piece.b,piece.t,depth,crop.size,crop.origin)
                        }
                    }
                    bay.bars { bar,_ in panel(batch,trim,bar.l,bar.r,bar.b,bar.t,depth-0.01) }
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
