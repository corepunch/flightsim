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
            case glazing(index: Int,seed: Int,cell: Vec)
            case inset(Photo,lining: Int)
            case through
        }
        let bay: WindowBay
        let finish: Finish
    }

    var photo: Photo?
    var openings = [Opening]()
    var signs = [(rect: FacadeRect,depth: Float,finish: Sign)]()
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
    /// An aligned row has two continuous courses. Unaligned survey marks
    /// split a panel into disjoint pieces, including around a through bay.
    func surface(_ plate: LCPlate,area: FacadeRect,batch: CityBatch,course: Vec? = nil) {
        var builder = self
        var band = course.map { windowBand(area.l,area.r,area.b,area.t,$0.x,$0.y) }
        var pieces = course == nil ? [area] : []
        for opening in plate.openings {
            let bay = opening.bay
            if band != nil {
                if storefront != nil, case let .glazing(index,_,_) = opening.finish {
                    builder = builder.shopBuilder(index)
                }
                builder.subtract(bay.cut(),from:&band!)
            } else {
                pieces = pieces.flatMap { $0.excluding(bay.rect) }
            }
            switch opening.finish {
            case let .glazing(_,seed,cell):
                builder.window(batch,bay,0,seed%32,seed%32,ground:storefront != nil,
                               privacy:seed%7==0,photoCell:cell)
            case let .inset(photo,trim):
                let r = bay.rect
                lining(bay.cut(),batch,trim,contact:0.36)
                panel(batch,photo.slot,r.l,r.r,r.b,r.t,bay.depth,photo.size,photo.origin)
            case .through: break
            }
        }
        if let band { builder.masonryPanel(band.remaining) }
        else { for rect in pieces { masonryPanel(rect) } }
        for (r,depth,finish) in plate.signs { marquee(r.l,r.r,r.b,r.t,depth,finish) }
    }
}
