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
            let area = FacadeRect(l:0,r:w,b:y,t:y+h)
            let street = y == 0
            let doorSpecs = street ? spec?.doors : nil
            let signs = street ? spec?.marquees : nil
            let z: Float = street ? projection : 0
            let opening = FacadeRect(l:x-garage.r,r:x-garage.l,b:garage.b,t:garage.t)
            let gate = street && LCPanelValid(garage)
            let doors = (doorSpecs ?? []).map { door -> FacadeRect in
                let center = x-door.x, radius = max(0.25,door.width/2)
                return FacadeRect(l:center-radius,r:center+radius,b:0,t:door.height)
            }
            let reserved = doors + (gate ? [opening] : [])
            var plate = texture?.plate(in:area,slot:slot,lining:2,row:row,reserved:reserved,
                                        replaceDoors:doorSpecs != nil,replaceSigns:signs != nil,
                                        replaceGarage:gate,tile:tile) ?? LCPlate(photo:.init(slot:slot))
            if let texture {
                let key = texture.name.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
                let seed = FacadeImage.mix(Int(key))
                let size = LCMarqueeDimensions(seed,UInt32(walls.count-3))
                if street && awning >= 0 && signs == nil && plate.signs.isEmpty {
                    let inset = max(0.1*w,(w-size.width)/2)
                    let rect = FacadeRect(l:inset,r:w-inset,b:h-0.16-size.height,t:h-0.16)
                    plate.signs.append((rect,LCPlate.Sign.boardDepth(rect.height),.init(print:.init(slot:6),paint:3,cap:0)))
                }
            }
            for rect in doors {
                if gate && LCPanelValid(LCOverlap(rect.panel,opening.panel)) { continue }
                plate.insert(rect,depth:0.34,photo:plate.doorPrint ?? .init(slot:5),lining:2,area:area)
            }
            for sign in signs ?? [] {
                let center = x-sign.x, radius = max(0.4,sign.width/2)
                let top = h-0.06, cap = min(max(0,sign.rise),height+parapet-top)
                let rect = FacadeRect(l:max(0,center-radius),r:min(w,center+radius),b:top-0.62,t:top+cap)
                if rect.width>0.4 {
                    plate.signs.append((rect,max(0.3,sign.depth),.init(print:plate.signPrint ?? plate.photo,paint:3,cap:cap)))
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
        // One catalogue photo per floor. Surveyed streets do the same thing
        // in PhotoElevation, using the number of storeys in the photograph.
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
        mesh.install(in:root,materials:materials)
        return root
    }
}
