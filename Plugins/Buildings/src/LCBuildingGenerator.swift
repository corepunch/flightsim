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

/// The two hosts supply the same immutable plan. No SceneKit objects,
/// material lookups or node allocation are needed on streaming workers.
@objc(LCBuildingGenerator) final class LCBuildingGenerator: NSObject {
    typealias Damage = [WindowBay.ID:Set<WindowBay.Rect>]
    struct Output {
        let shell,upper,street: CityMesh?
    }

    static func generate(_ plans: [RegionalBuilding],detail: BuildingDetail,
                         broken: Damage = [:],garages: [LCGarage] = []) -> Output {
        generate(plans,levels:Array(repeating:detail,count:plans.count),broken:broken,garages:garages)
    }

    static func generate(_ plans: [RegionalBuilding],levels: [BuildingDetail],
                         broken: Damage = [:],garages: [LCGarage] = []) -> Output {
        precondition(levels.count == plans.count)
        let shell = CityBatch(), upper = CityBatch(), street = CityBatch()
        for (plan,detail) in zip(plans,levels) {
            shell.roof(plan)
            if plan.use == .garage { shell.parkingColumns(plan,detail,garages) }
            for post in plan.supports { shell.support(post,plan,detail) }
            var ordinal = 0
            for wall in plan.walls {
                let builder = ElevationBuilder(plan:plan,wall:wall,detail:detail,
                                               shell:shell,upper:upper,street:street,broken:broken,
                                               contacts:detail == .skyline ? nil : WallContacts(),shopOffset:ordinal)
                builder.build()
                if wall.front != nil { ordinal += max(1,builder.tenants.count) }
            }
        }
        return Output(shell:shell.mesh(),upper:upper.mesh(),street:street.mesh())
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
    /// Panel cuts already land on the head and sill. Map those edges
    /// into the tile even when guest-room glazing is capped in height.
    struct FacadeBay {
        let image: FacadeImage
        let cell: Vec
        let left, pitch, bottom, top, sill, head: Float

        func uv(_ x: Float,_ y: Float) -> Vec {
            let fit = image.fit
            let v: Float
            if y >= head { v = fit.head*(top-y)/(top-head) }
            else if y <= sill { v = 1-(1-fit.sill)*(y-bottom)/(sill-bottom) }
            else { v = fit.head+(fit.sill-fit.head)*(head-y)/(head-sill) }
            return (cell+Vec((x-left)/pitch,v))/fit.grid
        }
    }
    var facadeBay: FacadeBay?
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
                    if run.count>0 { shop.row(run,0) }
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
        plan.elevation(wall.runs,floors:first..<plan.floors,blind:wall.roofBand(plan),
                       distant:detail == .skyline,splitGround:plan.streetHeight != plan.storey) { l,r,range in
            facadePanel(l,r,plan.floorBase(range.lowerBound),plan.floorBase(range.upperBound))
        } covered: { band in
            facadePanel(0,width,plan.floorBase(band.lowerBound),plan.floorBase(band.upperBound))
            streetArt()
        } strip: { run,range in
            let image = plan.facadeImage, grid = image.fit.grid
            // Keep each distant strip continuous until a carved row must
            // be skipped. Ordinary facades still need only one quad.
            var top = range.upperBound
            while top>range.lowerBound {
                let cell = plan.facadeCell(for:image,floor:top-1)
                var bottom = range.lowerBound
                if image.fit.ornament {
                    bottom = top-1
                    while bottom>range.lowerBound {
                        let next = plan.facadeCell(for:image,floor:bottom-1)
                        guard next.y == cell.y+Float(top-bottom) else { break }
                        bottom -= 1
                    }
                }
                panel(shell,image.wallSlot,run.left,run.right,
                      plan.floorBase(bottom),plan.floorBase(top),0,
                      Vec(Float(run.count),Float(top-bottom))/grid,cell/grid)
                top = bottom
            }
        } row: { run,floor in
            row(run,floor)
        }
    }
}

extension ElevationBuilder {
    func row(_ run: RegionalBuilding.Run,_ floor: Int) {
        let l = run.left, r = run.right, n = run.count
        let row = WindowBay.Row(plan,run,floor,secondary:wall.front==nil)
        let pitch = row.pitch, sill = row.sill, head = row.head
        let y = plan.floorBase(floor), top = plan.floorBase(floor+1)
        let batch = wall.front == nil ? street : upper
        var wallBuilder = self
        let image = plan.facadeImage
        let start = plan.facadeOrigin(for:image), course = plan.floors-1-floor
        let cell = plan.facadeCell(for:image,floor:floor)
        wallBuilder.facadeBay = FacadeBay(image:image,cell:cell,left:l,pitch:pitch,
                                           bottom:y,top:top,sill:sill,head:head)
        var plate = LCPlate()
        for j in 0..<n {
            guard let bay = row.bay(j) else { continue }
            let seed = plan.seed+17*floor+5*j
            let backing = image.fit.windowCell(origin:start,column:j,row:course)
            plate.openings.append(.init(bay:bay,finish:.glazing(index:j,seed:seed,cell:backing)))
        }
        wallBuilder.surface(plate,area:.init(l:l,r:r,b:y,t:top),batch:batch,course:[sill,head])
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
