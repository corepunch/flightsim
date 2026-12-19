import Foundation
import simd

/// Hysteresis keeps a stationary street corner from changing detail as the
/// camera moves around the player. Height counts when flying over rooftops.
enum BuildingDetail: Int {
    case skyline, flat, close

    func level(distance: Float) -> Self {
        if distance < (self == .close ? 72 : 56) { return .close }
        if distance < (self == .skyline ? 155 : 180) { return .flat }
        return .skyline
    }
}

/// Generate directly from immutable plans. No SceneKit objects,
/// material lookups or node allocation are needed on streaming workers.
@objc(LCBuildingGenerator) final class LCBuildingGenerator: NSObject {
    typealias Damage = [WindowBay.ID:Set<WindowBay.Rect>]
    struct Output {
        let shell,upper,street,balconies: CityMesh?
    }

    static func generate(_ plans: [RegionalBuilding],detail: BuildingDetail,
                         broken: Damage = [:],garages: [LCGarage] = []) -> Output {
        generate(plans,levels:Array(repeating:detail,count:plans.count),broken:broken,garages:garages)
    }

    static func generate(_ plans: [RegionalBuilding],levels: [BuildingDetail],
                         broken: Damage = [:],garages: [LCGarage] = []) -> Output {
        precondition(levels.count == plans.count)
        let shell = CityBatch(), upper = CityBatch(), street = CityBatch(), balconies = CityBatch()
        for (plan,detail) in zip(plans,levels) {
            shell.roof(plan)
            if plan.use == .garage { shell.parkingColumns(plan,detail,garages) }
            for post in plan.supports { shell.support(post,plan,detail) }
            var ordinal = 0
            for wall in plan.walls {
                let builder = ElevationBuilder(plan:plan,wall:wall,detail:detail,
                                               shell:shell,upper:upper,street:street,broken:broken,
                                               contacts:detail == .skyline ? nil : WallContacts(),shopOffset:ordinal,
                                               balconies:balconies)
                builder.build()
                if wall.front != nil { ordinal += max(1,builder.tenants.count) }
            }
        }
        return Output(shell:shell.mesh(),upper:upper.mesh(),street:street.mesh(),balconies:balconies.mesh())
    }
}

private extension CityBatch {
    /// Build in the local frame of the island between the surveyed drive aisles.
    func support(_ post: RegionalBuilding.Support,_ plan: RegionalBuilding,_ detail: BuildingDetail) {
        let u = post.along, v = Vec(-u.y,u.x)
        func block(_ slot: Int,_ extent: Vec,_ base: Float,_ top: Float,
                   offset: Float = 0, cap: Bool = false) {
            guard top>base else { return }
            let center = post.center+u*offset
            let a = u*extent.x, b = v*extent.y
            let ring: [Vec] = [center-a-b,center+a-b,center+a+b,center-a+b]
            for i in 0..<4 {
                let p = ring[i], q = ring[(i+1)%4]
                let d = simd_normalize(q-p)
                let n = SIMD3<Float>(d.y,0,-d.x)
                let width = simd_distance(p,q)
                vertex([p.x,base,p.y],n,[0,top-base],0.62)
                vertex([p.x,top,p.y],n,[0,0],0.85)
                vertex([q.x,top,q.y],n,[width,0],0.85)
                vertex([q.x,base,q.y],n,[width,top-base],0.62)
                quad(slot)
            }
            if cap {
                for p in ring.reversed() { vertex([p.x,top,p.y],[0,1,0],p,0.8) }
                quad(slot)
            }
        }
        let base = post.ground
        guard plan.use == .fuel else {
            block(8,post.extent,base-0.3,plan.bottom)
            return
        }
        let scale = post.extent.x/1.45
        let island = base+0.18
        block(7,Vec(repeating:0.23)*scale,base-0.3,plan.bottom,offset:-0.68*scale)
        guard detail != .skyline else { return }
        block(8,post.extent,base-0.3,island,cap:true)
        let offset = 0.48*scale
        block(plan.stripe,Vec(0.52,0.32)*scale,island,island+0.96,offset:offset)
        block(39,Vec(0.54,0.33)*scale,island+0.96,island+1.85,offset:offset,cap:true)
        if detail == .close {
            block(41,Vec(0.38,0.345)*scale,island+1.13,island+1.57,offset:offset)
            block(40,Vec(0.56,0.35)*scale,island+1.72,island+1.83,offset:offset)
            // Double-sided strips keep the two hanging hoses readable
            // against the sky without cylinders around every bend.
            let hose: [Vec] = [[0.5,1.66],[0.69,1.5],[0.78,0.36],[0.7,0.18],[0.55,0.24],[0.46,1.02]]
            for sign: Float in [-1,1] {
                let normal = SIMD3<Float>(v.x*sign,0,v.y*sign)
                func point(_ p: Vec) -> SIMD3<Float> {
                    let q = post.center+u*(offset+p.x*scale)+v*(sign*0.36*scale)
                    return [q.x,island+p.y,q.y]
                }
                for (p,q) in zip(hose,hose.dropFirst()) {
                    let side = simd_normalize(Vec(q.y-p.y,p.x-q.x))*0.026
                    for end in [p-side,q-side,q+side,p+side] {
                        vertex(point(end),normal,.zero,0.8)
                    }
                    quad(41)
                }
            }
        }
    }
}

/// X runs along the boundary, Y is absolute elevation and positive Z points inward.
struct ElevationBuilder {
    typealias Point = SIMD3<Float>
    let plan: RegionalBuilding
    let wall: RegionalBuilding.Wall
    let detail: BuildingDetail
    let shell,upper,street: CityBatch
    let broken: LCBuildingGenerator.Damage
    var contacts: WallContacts?
    var shopOffset = 0
    var balconies = CityBatch()
    var projection: Float = 0
    var origin: Point { Point(wall.start.x,0,wall.start.y)+world([0,0,-projection]) }
    private(set) var storefront: StorefrontPhoto?
    func shopBuilder(_ index: Int = 0,trade: String = "") -> Self {
        var shop = self
        shop.storefront = plan.storefrontPhoto(at:index,trade:trade)
        return shop
    }
    var close: Bool { detail == .close }
    var recessed: Bool {
        guard let front = wall.front else { return false }
        return front.recess == .inset || (close && front.recess == .arcade)
    }
    var width: Float { wall.width }
    var floorHeight: Float { plan.streetHeight }

    func build() {
        defer { finishWall() }
        if let plate = wall.plate {
            surface(plate,area:.init(l:0,r:width,b:wall.base,t:wall.top),batch:upper)
            return
        }
        if plan.use.open {
            // Only the edge of the roof slab encloses a shelter.
            let band = (wall.top-wall.base)*0.25
            if plan.use == .fuel {
                panel(shell,40,0,width,wall.base,wall.base+band)
                panel(shell,7,0,width,wall.base+band,wall.base+band*2)
                panel(shell,plan.stripe,0,width,wall.base+band*2,wall.top)
            } else {
                panel(shell,8,0,width,wall.base,wall.top)
            }
            return
        }
        if plan.use == .garage {
            parkingBays()
            return
        }
        guard !wall.runs.isEmpty else {
            facadePanel(0,width,wall.base,wall.top)
            streetArt()
            return
        }
        let streetFloor = wall.hasBase(plan)
        let first = streetFloor ? 1 : wall.firstFloor(plan)
        let base = plan.floorBase(first)
        if streetFloor {
            if let front = wall.front {
                ground(front,base)
            } else if detail == .skyline {
                shopBuilder().shopBays(base)
            } else {
                let shop = shopBuilder()
                shop.facadePanel(0,width,wall.base,plan.street,part:.foot)
                for run in wall.runs {
                    if run.count>0 { shop.shopRow(run) }
                    else { shop.facadePanel(run.left,run.right,plan.street,base,part:.bay) }
                }
            }
        } else {
            facadePanel(0,width,wall.base,base)
        }
        guard first<plan.floors else { return }
        upperFloors(first)
    }

    private func streetArt() {
        guard let print = wall.mural(plan) else { return }
        let cell = Vec(Float(print.index%2),Float(print.index/2))
        // Viewed from outside, the boundary runs from right to left.
        panel(shell,CityMesh.streetArt,print.left,print.left+print.width,print.bottom,
              print.bottom+print.height,-0.024,[-0.5,0.25],(cell+[1,0])/[2,4])
    }

    private func upperFloors(_ first: Int) {
        if close, let front = wall.front, front.hasCore { roofAccess(front.core) }
        if detail != .skyline, let front = wall.front, let roof = plan.roofDetails,
           !roof.vertices.isEmpty, roof.finish != .glass, roof.finish != .planted {
            roofFittings(roof,front)
        }
        var floor = first
        while floor<plan.floors {
            guard let range = wall.exposure(plan,at:floor) else {
                let end = wall.roofBand(plan)!.upperBound
                facadePanel(0,width,plan.floorBase(floor),plan.floorBase(end))
                streetArt()
                floor = end
                continue
            }
            for run in wall.runs {
                if run.count == 0 {
                    facadePanel(run.left,run.right,plan.floorBase(floor),plan.floorBase(range.upperBound))
                } else {
                    let front = PhotoElevation(plan,run:run,floors:range)
                    let batch = wall.front == nil ? street : upper
                    for tile in front.tiles {
                        surface(front.plate(for:tile,detail),area:tile.area,batch:batch)
                    }
                }
            }
            floor = range.upperBound
        }
    }

    private func shopRow(_ run: RegionalBuilding.Run) {
        let row = WindowBay.ShopRow(plan,run)
        var band = windowBand(run.left,run.right,plan.floorBase(0),plan.floorBase(1),row.sill,row.head)
        var shop = self
        for j in 0..<run.count {
            guard let bay = row.bay(j) else { continue }
            shop = shopBuilder(j)
            shop.subtract(bay.cut(),from:&band)
            let seed = plan.seed+5*j
            shop.window(street,bay,0,seed%32,seed%32,ground:true,privacy:seed%7==0)
        }
        shop.masonryPanel(band.remaining)
    }

    func roofAccess(_ core: Vec) {
        let l = core.x, r = core.y
        let crest = plan.top+(r-l>3 ? 1.65 : 0.85)
        // The rooftop enclosure shares the surveyed stair core's collider.
        post(l,r,plan.top,crest,0.28,1.92)
        slab(shell,34,l-0.08,r+0.08,crest,0.2,2)
        panel(shell,32,l+0.38,r-0.38,plan.top+0.22,plan.top+0.64,0.25,[1,1])
    }
}
