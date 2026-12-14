import SceneKit
import simd

/// The front is built around the door and glazed openings. None of the
/// facade, sill or base trim extends across the walkable threshold.
struct RoomRenderer {
    private static func tint(_ base: SCNMaterial,_ rgb: UInt32) -> SCNMaterial {
        let m = base.copy() as! SCNMaterial
        m.multiply.contents = paint(rgb)
        return m
    }
    private static let oak = tint(ArchitecturePhotos.cornice[2],0xB17A52)
    private static let dark = tint(ArchitecturePhotos.cornice[2],0x383740)
    private static let cream = tint(ArchitecturePhotos.cornice[2],0xFFF4DC)
    private static let green = tint(ArchitecturePhotos.cornice[2],0x1B655D)
    private static let brass = tint(ArchitecturePhotos.cornice[2],0xE2B064)
    private static let rug = tint(ArchitecturePhotos.cornice[2],0xA13F2B)
    private static let screen = tint(ArchitecturePhotos.cornice[2],0x36505C)
    private static let furniture: [GroundFloor.Fixture:SCNGeometry] = {
        var result = [GroundFloor.Fixture:SCNGeometry]()
        for kind in GroundFloor.Fixture.allCases where kind != .reception {
            let mesh = StreetPropRenderer.Mesh(kind.rawValue)
            if let far = mesh.far {
                mesh.near.levelsOfDetail = [SCNLevelOfDetail(geometry:far,worldSpaceDistance:18)]
            }
            result[kind] = mesh.near
        }
        result[.reception] = result[.counter]
        return result
    }()
    private static let lamp: SCNMaterial = {
        let m = tint(ArchitecturePhotos.cornice[2],0xFFEAB3)
        m.emission.contents = paint(0xE0C89C)
        return m
    }()
    private static let note = tint(ArchitecturePhotos.cornice[2],0x96D884)
    struct Wall {
        let solid: HarborAOBox
        let origin, across: SIMD3<Float>
    }
    private var mesh = CityScenery.PanelMesh(maxStep:0.36) { _,_ in 1 }
    private var exteriorHalfWidth: Float?
    private mutating func block(_ p: SIMD3<Float>,_ size: SIMD3<Float>,_ m: SCNMaterial) {
        mesh.box(center:p,size:size,surfaces:Array(repeating:m,count:6),exteriorHalfWidth:exteriorHalfWidth)
    }

    mutating func build(_ room: GroundFloor, visibility: HarborVertexAO.WallField, walls: [Wall],
                        rooms: inout WindowRooms) -> SCNNode {
        let h = room.half, w = GroundFloor.wall, door = GroundFloor.door
        let z = h.y-w/2, top = GroundFloor.ceiling
        let wall = ArchitecturePhotos.wall(for:room.lot)
        let accent = room.bank ? Self.green : Self.oak
        let sash = room.bank ? Self.brass : Self.cream
        let length = 2*h.y-2*w
        exteriorHalfWidth = h.x
        let x = h.x-w, d = h.y-w
        let floor = GroundFloor.floor
        // The facade owns the perimeter. Single inward-facing surfaces
        // avoid exposed slab ends coplanar with the exterior brick.
        mesh.panel(origin:[-x,floor,d],across:[2*x,0,0],up:[0,0,-length],material:ArchitecturePhotos.roofs[1])
        mesh.panel(origin:[-door,floor,h.y],across:[2*door,0,0],up:[0,0,-w],material:ArchitecturePhotos.roofs[1])
        mesh.panel(origin:[-x,top,-d],across:[2*x,0,0],up:[0,0,length],material:Self.cream)
        mesh.solids.append(.init(low:[-x,0,-d],high:[x,floor,d]))
        mesh.solids.append(.init(low:[-x,top,-d],high:[x,top+0.12,d]))
        for lining in walls {
            let height = lining.solid.high.y-lining.solid.low.y
            mesh.panel(origin:lining.origin,across:lining.across,up:[0,height,0],material:Self.cream)
            mesh.solids.append(lining.solid)
        }
        // Side and rear walls come from the same cutouts as the exterior.
        // A mural occupies a solid wall and needs a lining of its own.
        if let mural = room.lot.transform.muralSide {
            let side = (mural-room.side+4)%4
            if side == 2 { block([0,1.7,-z],[2*h.x,3.2,0.12],Self.cream) }
            if side == 1 || side == 3 {
                block([side == 1 ? h.x-w : w-h.x,1.7,0],[0.085,3.2,length],Self.cream)
            }
        }
        let outward = [Vec(0,1),[1,0],[0,-1],[-1,0]][room.side]
        let exposure = HarborVertexAO.wallSamples(field:visibility,center:room.lot.center+outward*h.y,
                                                  normal:outward,width:2*h.x,bottom:0,top:top)
        block([0,3.02,z],[2*h.x,0.76,w],wall)
        block([0,2.60,z],[2*door+0.26,0.13,w+0.18],accent)
        let center = room.furnishingCenter, depth = room.straightDepth
        let joint = room.lot.arc?.junction(side:room.side)
        for side: Float in [-1,1] {
            block([side*(door+0.086),1.37,z],[0.172,2.54,w+0.15],accent)
            let jamb = door+0.17, end = h.x-0.53
            var begin = jamb
            if let joint, joint*side > 0 {
                begin = abs(joint)+BuildingPlan.pierHalf
                block([side*(begin+jamb)/2,1.37,z],[begin-jamb,2.54,w],wall)
            }
            let mid = side*(begin+end)/2, span = end-begin
            block([side*(h.x-0.265),1.37,z],[0.53,2.54,w],wall)
            block([mid,0.45,z],[span,0.70,w],wall)
            block([mid,0.82,z+0.03],[span+0.16,0.10,w+0.28],sash)
            block([mid,2.55,z],[span,0.18,w],accent)
            let bays = max(2,Int(round(span/1.26)))
            for j in 0...bays {
                let frame = side*(begin+span*Float(j)/Float(bays))
                block([frame,1.66,z],[0.075,1.62,0.14],accent)
            }
            block([mid,2.11,z],[span,0.08,0.14],accent)
            let glass = WindowBay(side:room.side,offset:z,center:mid,half:span/2,sill:0.86,head:2.46,
                                  floor:0,ceiling:top,pitch:span,depth:length,
                                  exposure:[exposure(mid-span/2,1.66),exposure(mid+span/2,1.66)])
            rooms.add(glass,index:0,walkIn:true)
            block([side*1.63,3.18,center],[0.46,0.095,depth*0.52],Self.brass)
            block([side*1.63,3.12,center],[0.34,0.052,depth*0.50],Self.lamp)
        }
        block([0,0.128,h.y-1.11],[2.12,0.024,1.63],accent)
        if !room.bank && room.lot.business?.sign == nil {
            let rugLength = min(4.8,depth-0.60)
            // A thin rug leaves the low sled runners and pedestal feet visible.
            block([0,floor+0.002,center],[4.4,0.004,rugLength],Self.rug)
            block([0,floor+0.006,center],[4.05,0.004,rugLength-0.34],Self.oak)
        }
        var furnishings = [SCNNode]()
        for item in room.fixtures {
            let x = item.center.x, z = item.center.y, width = item.size.x, depth = item.size.y
            let side: Float = x < 0 ? 1 : -1
            let geometry = Self.furniture[item.kind]!
            let bounds = geometry.boundingBox
            let span = SIMD3<Float>(bounds.max)-SIMD3<Float>(bounds.min)
            func place(_ center: Vec, _ length: Float, _ reach: Float, yaw: Float = 0) {
                let part = SCNNode(geometry:geometry)
                part.name = "Fixture:"+item.kind.rawValue
                part.simdScale = SIMD3<Float>(length,item.height,reach)/span
                part.simdEulerAngles.y = yaw
                part.simdPosition = [center.x,floor-Float(bounds.min.y)*part.simdScale.y,center.y]
                furnishings.append(part)
            }
            let extent = SIMD3<Float>(width,0,depth)*0.5
            let base = SIMD3<Float>(x,floor,z)
            mesh.solids.append(.init(low:base-extent,high:base+extent+[0,item.height,0]))
            switch item.kind {
            case .sofa,.loungeSofa,.clubSofa,.table,.tulipTable,.ovalTable,.sledTable,.cabinet:
                place(item.center,depth,width,yaw:side * .pi/2)
            case .bench:
                for end: Float in [-1,1] {
                    place(item.center+[0,end*depth/4],depth/2-0.045,width,yaw:side * .pi/2)
                }
            case .armchair,.loungeChair,.clubChair,.desk,.booth:
                place(item.center,width,depth)
            case .counter,.reception:
                let top = floor+item.height
                let count = max(1,Int(round(width/2)))
                let step = width/Float(count)
                for i in 0..<count {
                    place([x-width/2+(Float(i)+0.5)*step,z],step,depth)
                }
                // Place registers on the actual counter height. A continuous
                // brass rail separates teller windows on the bank run only.
                if room.bank {
                    for dx: Float in [-3.88,0,3.88] {
                        block([x+dx,(top+2.72)/2,z],[0.085,2.72-top,0.085],Self.brass)
                    }
                    block([x,2.72,z],[width,0.10,0.12],Self.brass)
                }
                for dx: Float in [-width*0.28,width*0.28] {
                    block([x+dx,top+0.022,z],[0.34,0.044,0.24],Self.dark)
                    block([x+dx,top+0.132,z],[0.095,0.18,0.08],Self.brass)
                    block([x+dx,top+0.32,z],[0.52,0.33,0.095],Self.dark)
                    block([x+dx,top+0.325,z+0.05],[0.46,0.265,0.008],Self.screen)
                }
            }
        }
        mesh.bakeContacts()
        let root = mesh.node()
        furnishings.forEach { root.addChildNode($0) }
        root.name = "Interior:"+room.lot.placementID
        root.simdEulerAngles.y = Float(room.side)*Float.pi/2
        if let shop = room.lot.business, let sign = shop.sign {
            WaterfrontSigns.mount(sign,shop:shop,room:room,on:root)
        } else if let shop = room.lot.business {
            let board = SCNBox(width:6.8,height:0.73,length:0.12,chamferRadius:0.02)
            board.firstMaterial = accent
            let sign = SCNNode(geometry:board)
            sign.simdPosition = [0,2.99,h.y+0.1]
            root.addChildNode(sign)
            CityScenery.lettering(sign,shop.title,center:[0,0,0.068],width:6.4,height:0.48)
            CityScenery.lettering(root,shop.title,center:[0,2.4,-h.y+0.49],width:3.4,height:0.32)
        }
        return root
    }

    static func cash() -> SCNNode {
        var bundles = RoomRenderer()
        for i in 0..<3 {
            let y = Float(i)*0.065
            bundles.block([0,y,0],[0.34,0.061,0.18],note)
            bundles.block([0,y+0.03,0],[0.33,0.006,0.17],green)
            bundles.block([0,y,0],[0.071,0.069,0.19],cream)
        }
        return bundles.mesh.node()
    }
}

/// Crop each painted strip before mip generation so neighbouring signs
/// cannot bleed into a storefront at the other end of the street.
private enum WaterfrontSigns {
    typealias Sign = HarborBusinessDefinition.Sign
    private static let panels: [Sign:SCNMaterial] = {
        let photo = ArchitecturePhotos.require("Games/HarborDistrict/Data/Waterfront/signs.jpg")
        let rows: [Sign] = [.maris,.redClaw,.tideway,.palmCourt,.luna,.bay]
        let height = photo.height/rows.count
        return Dictionary(uniqueKeysWithValues:rows.enumerated().map { row, id in
            let rect = CGRect(x:2,y:row*height+4,width:photo.width-4,height:height-8)
            let m = SCNMaterial()
            m.name = "Waterfront:"+id.rawValue
            m.lightingModel = .lambert
            m.diffuse.contents = photo.cropping(to:rect)!
            m.diffuse.mipFilter = .linear
            m.diffuse.maxAnisotropy = 8
            return (id,m)
        })
    }()

    static func mount(_ id: Sign, shop: HarborBusinessDefinition, room: GroundFloor, on root: SCNNode) {
        let hotel = id.use == .hotel
        let paint = CityScenery.paintedSign(shop.color)
        let ivory = CityScenery.paintedSign(0xF5E9C9)
        let width = min(hotel ? 7.2 : 6.25,room.half.x*2-0.72)
        let height = width/6.25
        let z = room.half.y
        let reach: Float = hotel ? 1.75 : (id.use == .restaurant ? 1.10 : 0.46)
        var frame = CityScenery.PanelMesh(maxStep:0.45) { _,_ in 1 }
        func beam(_ p: SIMD3<Float>,_ size: SIMD3<Float>,_ m: SCNMaterial) {
            frame.box(center:p,size:size,surfaces:Array(repeating:m,count:6))
        }
        let boardZ: Float = hotel ? reach-0.1 : 0.21
        let mid = 2.66+height/2
        beam([0,mid,z+boardZ-0.10],[width+0.14,height+0.10,0.21],paint)
        if id.use == .restaurant {
            let count = 15, stripe = width/Float(count)
            for i in 0..<count {
                let left = Float(i)*stripe-width/2
                let cloth = i.isMultiple(of:2) ? paint : ivory
                frame.panel(origin:[left,2.38,z+reach],across:[stripe,0,0],up:[0,0.26,-reach],material:cloth)
                beam([left+stripe/2,2.31,z+reach],[stripe,0.14,0.04],cloth)
            }
        } else {
            beam([0,2.55,z+reach/2],[width+0.30,0.14,reach],paint)
            beam([0,2.48,z+reach-0.025],[width+0.31,0.045,0.065],ivory)
            if hotel {
                for x: Float in [-2.7,-1.35,0,1.35,2.7] {
                    beam([x,2.46,z+reach*0.56],[0.44,0.045,0.21],ivory)
                }
            }
        }
        frame.bakeContacts()
        root.addChildNode(frame.node())
        let face = SCNPlane(width:CGFloat(width),height:CGFloat(height))
        face.firstMaterial = panels[id]
        let sign = SCNNode(geometry:face)
        sign.name = "Sign:"+id.rawValue
        sign.simdPosition = [0,mid,z+boardZ+0.012]
        root.addChildNode(sign)
    }
}
