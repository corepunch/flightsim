import SceneKit
import simd

/// Translate the standalone catalogue's bottom-up UV marks to the wall's
/// right-to-left metre frame. The mesh generator consumes only values.
private extension LCPhotoLayout {
    func plan(spec: LCBuildingSpec?, podium: LCTexture?, shaft: LCTexture?, side: LCTexture?) -> RegionalBuilding {
        let half = width/2, height = ground + Float(copies)*band
        let lip = ground == height || (ground == 0 && copies == 1) ? projection : 0
        let corners: [Vec] = [[half,lip],[-half,lip],[-half,-depth],[half,-depth]]
        var walls = [RegionalBuilding.Wall]()
        let tile = max(1,side?.tileMeters ?? 4)
        for i in 1...3 {
            let start = corners[i], end = corners[(i+1)%4]
            let size = Vec(-length(end-start),height*(side?.aspect ?? 1))/tile
            let plate = LCPlate(photo:.init(slot:2,size:size))
            walls.append(.init(start:start,end:end,base:0,top:height,plate:plate))
        }

        func record(_ texture: LCTexture?,slot: Int,x: Float,w: Float,y: Float,h: Float,row: Int) {
            let rows = Float(texture?.rows ?? 1)
            let v0 = 1-Float(row+1)/rows
            let photo = LCPlate.Photo(slot:slot,origin:[1,Float(row)/rows],size:[-1,1/rows])
            var plate = LCPlate(photo:photo)
            let area = FacadeRect(l:0,r:w,b:y,t:y+h)
            let street = y == 0
            let doorSpecs = street ? spec?.doors : nil
            let signs = street ? spec?.marquees : nil
            var doorPrint: LCPlate.Photo?, signPrint: LCPlate.Photo?
            let z: Float = street ? projection : 0
            let opening = FacadeRect(l:x-garage.r,r:x-garage.l,b:garage.b,t:garage.t)
            let gate = street && LCPanelValid(garage)
            let doors = (doorSpecs ?? []).map { door -> FacadeRect in
                let center = x-door.x, radius = max(0.25,door.width/2)
                return FacadeRect(l:center-radius,r:center+radius,b:0,t:door.height)
            }
            let reserved = doors + (gate ? [opening] : [])
            func insert(_ rect: FacadeRect,_ inset: Float,_ print: LCPlate.Photo) {
                guard !gate || !LCPanelValid(LCOverlap(rect.panel,opening.panel)) else { return }
                let cut = LCOverlap(rect.panel,area.panel)
                guard LCPanelValid(cut) else { return }
                let box = FacadeRect(l:cut.l,r:cut.r,b:cut.b,t:cut.t)
                plate.openings.append(.init(bay:.init(rect:box,depth:inset),finish:.inset(print,lining:2)))
            }
            // Caller cuts take precedence. Keep surrounding print flush when
            // a new entrance straddles the original window reveal.
            func erase(_ rect: FacadeRect) {
                var pieces = [rect]
                for cut in reserved {
                    pieces = pieces.flatMap { $0.excluding(cut) }
                }
                for piece in pieces { insert(piece,0,.init(slot:2,size:Vec(-piece.width,piece.height)/tile)) }
            }
            if let texture {
                let key = texture.name.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
                let seed = FacadeImage.mix(Int(key))
                let size = LCMarqueeDimensions(seed,UInt32(walls.count-3))
                if street && awning >= 0 && signs == nil {
                    let inset = max(0.1*w,(w-size.width)/2)
                    let rect = FacadeRect(l:inset,r:w-inset,b:h-0.16-size.height,t:h-0.16)
                    plate.signs.append((rect,LCPlate.Sign.boardDepth(rect.height),.photo(.init(slot:6),3,0)))
                }
                for i in 0..<texture.featureCount {
                    let mark = texture.feature(at:i)
                    let kind = LCFeatureKind(rawValue:mark.kind)
                    let mid = (mark.v0+mark.v1)/2
                    guard mid>=v0, mid<v0+1/rows, kind != .balcony else { continue }
                    let box = FacadeRect(l:w*(1-mark.u1),r:w*(1-mark.u0),
                                         b:y+h*(mark.v0-v0)*rows,t:y+h*(mark.v1-v0)*rows)
                    guard box.width>0.2, box.height>0.1 else { continue }
                    let crop = photo.crop(box,within:area)
                    if kind == .door { doorPrint = crop }
                    if kind == .marquee { signPrint = crop }
                    if (kind == .door && doorSpecs != nil) || (kind == .marquee && signs != nil) ||
                        (kind == .garage && gate) {
                        erase(box)
                    } else if kind == .marquee {
                        plate.signs.append((box,LCPlate.Sign.boardDepth(box.height),.photo(crop,3,0)))
                    } else if !reserved.contains(where:{ LCPanelValid(LCOverlap(box.panel,$0.panel)) }) {
                        insert(box,kind == .door ? 0.34 : 0.28,crop)
                    }
                }
            }
            for rect in doors {
                insert(rect,0.34,doorPrint ?? .init(slot:5))
            }
            for sign in signs ?? [] {
                let center = x-sign.x, radius = max(0.4,sign.width/2)
                let top = h-0.06, cap = min(max(0,sign.rise),height+parapet-top)
                let rect = FacadeRect(l:max(0,center-radius),r:min(w,center+radius),b:top-0.62,t:top+cap)
                if rect.width>0.4 {
                    plate.signs.append((rect,max(0.3,sign.depth),.photo(signPrint ?? photo,3,cap)))
                }
            }
            if gate { plate.openings.append(.init(bay:.init(rect:opening,depth:depth),finish:.through)) }
            walls.append(.init(start:[x,z],end:[x-w,z],base:y,top:y+h,plate:plate))
        }
        if let podium, bays>0 {
            let w = width/Float(bays)
            for i in 0..<Int(bays) {
                let row = (Int(firstRow)+i)%Int(podium.rows)
                record(podium,slot:0,x:half-Float(i)*w,w:w,y:0,h:ground,row:row)
            }
        }
        for i in 0..<Int(copies) {
            record(shaft,slot:1,x:half,w:width,y:ground+Float(i)*band,h:band,row:0)
        }
        let count = max(1,spec.map { Int($0.floors) } ?? (Int(copies)+(bays>0 ? 1 : 0)))
        return RegionalBuilding(contour:corners,walls:walls,height:height,floors:count,
                                ground:ground>0 ? ground : height/Float(count),seed:Int(spec?.seed ?? 1))
    }
}

extension LCBuildingGenerator {
    @objc(nodeForLayout:spec:podium:shaft:side:palette:)
    static func node(for layout: LCPhotoLayout,spec: LCBuildingSpec?,podium: LCTexture?,
                     shaft: LCTexture?,side: LCTexture?,palette: LCPalette) -> SCNNode {
        let plan = layout.plan(spec:spec,podium:podium,shaft:shaft,side:side)
        let mesh = generate([plan],detail:.close)
        var materials = [podium?.material ?? palette.fallback,shaft?.material ?? palette.fallback,
                         side?.material ?? palette.concrete,palette.canopy,palette.tar,palette.door]
        if layout.awning >= 0 { materials.append(palette.awnings[Int(layout.awning)]) }
        let root = SCNNode()
        for (name,part) in [("shell",mesh.shell),("features",mesh.upper),("street",mesh.street)] {
            if let node = part?.node(materials) {
                node.name = name
                root.addChildNode(node)
            }
        }
        return root
    }
}
