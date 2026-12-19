import Foundation
import func simd.simd_cross
import func simd.simd_dot
import func simd.simd_length
@testable import HarborSimulation

enum GlassTests {
    struct Site {
        let key: Int
        let plan: RegionalBuilding
        let wall: RegionalBuilding.Wall
        let bay: WindowBay
        let piece: WindowBay.Rect
        let near,axle,normal: Vec
    }

    static func site(_ world: World) throws -> Site {
        let map = world.city
        let cell = map.archive.cell(world.player.position)
        // Find an accessible, subdivided opening in the actual starting district.
        for dz in -1...1 {
            for dx in -1...1 {
                guard (0..<map.archive.grid.columns).contains(cell.x+dx),
                      (0..<map.archive.grid.rows).contains(cell.y+dz) else { continue }
                let key = map.archive.grid.key(cell.x+dx,cell.y+dz)
                for plan in try map.architecture.plans(key) {
                    for wall in plan.walls {
                        guard let front = wall.front, front.recess != .arcade else { continue }
                        let normal = Vec(wall.along.y,-wall.along.x)
                        for opening in front.openings where opening.layout<12 {
                            let bay = WindowBay.front(opening,front.lintel)
                            let pieces = bay.panes()
                            guard pieces.count>1 else { continue }
                            for piece in pieces where piece.width>0.35 {
                                // The side scrape needs a straight wall under both bumpers
                                // for the full nine frames of travel at 12 m/s.
                                let half = CarModel.sedan.halfSize.y
                                guard piece.center.x>=half, wall.width-piece.center.x>=half+12*9/60 else { continue }
                                let contact = wall.start+wall.along*piece.center.x-normal*(front.recess.depth-wall.shopProjection(plan))
                                let near = contact+normal*0.57
                                let shoulder = map.bed(near)+1.32
                                let axle = contact+normal*2.39
                                guard world.clear(near,radius:0.38), world.clear(axle,radius:1.04),
                                      world.clear(axle-normal*1.43,radius:0.9),
                                      world.clear(axle+normal*1.43,radius:0.9),
                                      piece.contains([piece.center.x,shoulder]),
                                      piece.contains([piece.center.x,map.bed(axle)+1.05]) else { continue }
                                return Site(key:key,plan:plan,wall:wall,bay:bay,piece:piece,
                                            near:near,axle:axle,normal:normal)
                            }
                        }
                    }
                }
            }
        }
        preconditionFailure("Missing accessible split window")
    }

    // One wall with a window, an open arch and a garage. Measure the actual
    // triangles so a covered aperture or a reversed reveal fails the check.
    private static func checkCuts(_ plan: RegionalBuilding,_ wall: RegionalBuilding.Wall) {
        let batch = CityBatch()
        let builder = ElevationBuilder(plan:plan,wall:wall,detail:.close,
            shell:batch,upper:batch,street:batch,broken:[:],contacts:nil)
        var band = FacadeBand(FacadeCutFixture.wall)
        for cut in FacadeCutFixture.cuts {
            builder.subtract(cut,from:&band)
            builder.lining(cut,batch,8)
        }
        builder.masonryPanel(band.remaining)
        let mesh = batch.mesh()!
        let vertices = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
        func p(_ index: UInt32) -> SIMD3<Float> {
            let v = vertices[Int(index)]
            return [v[0],v[1],v[2]]
        }
        var front: Float = 0, lining: Float = 0
        for group in mesh.groups {
            let ids = group.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
            for i in stride(from:0,to:ids.count,by:3) {
                let v = vertices[Int(ids[i])], a = p(ids[i])
                let cross = simd_cross(p(ids[i+1])-a,p(ids[i+2])-a)
                precondition(simd_dot(cross,[v[3],v[4],v[5]])>0)
                if v[3] == wall.along.y && v[5] == -wall.along.x {
                    precondition(group.slot == plan.blindWallSlot)
                    front += simd_length(cross)/2
                } else { lining += simd_length(cross)/2 }
            }
        }
        // Twelve chords span the unit semicircle.
        let archArea = 6*sin(Float.pi/12)
        let archLength = 24*sin(Float.pi/24)
        precondition(abs(front-(40-2-4-archArea-12))<0.003)
        precondition(abs(lining-(6*0.22+(6+archLength)*2.55+14*11.5))<0.01)
    }

    // Isolate one upper window so both jambs have the same wall light at
    // their front and back edges. Only local occlusion should change it.
    private static func checkRecess(_ plan: RegionalBuilding,_ wall: RegionalBuilding.Wall) {
        let b = plan.floorBase(1)+0.2
        let rect = WindowBay.Rect(l:0,r:1.2,b:b,t:b+2)
        for depth: Float in [0,1] {
            let bay = WindowBay(rect:rect,depth:depth)
            let inset = bay.inset(plan.style,ground:false)
            let span = inset>0 ? Vec(rect.width,rect.height)/inset : .zero
            for level in [BuildingDetail.close,.flat] {
                let batch = CityBatch()
                let builder = ElevationBuilder(plan:plan,wall:wall,detail:level,
                    shell:CityBatch(),upper:batch,street:CityBatch(),broken:[:],contacts:nil)
                builder.window(batch,bay,0,4,4)
                let mesh = batch.mesh()!
                // Two sheets and four returns form the recessed window.
                // The distant window needs only its photo.
                let triangles = mesh.groups.reduce(0) { $0 + $1.indices.count/12 }
                precondition(triangles == (level == .flat ? 2 : depth>0 ? 12 : 4))
                let photo = mesh.groups.first { $0.slot == builder.windowPhoto(bay.layout) }!
                precondition(CityMesh.isFittedWindow(photo.slot))
                mesh.vertices.withUnsafeBytes { bytes in
                    let vertices = bytes.bindMemory(to:SIMD8<Float>.self)
                    photo.indices.withUnsafeBytes { indices in
                        for i in indices.bindMemory(to:UInt32.self) {
                            precondition(Int(vertices[Int(i)][6]) == 4)
                        }
                    }
                }
                let colors = mesh.colors.withUnsafeBytes { Array($0.bindMemory(to:SIMD4<Float>.self)) }
                for slot in level == .close ? [photo.slot,45] : [photo.slot] {
                    let group = mesh.groups.first { $0.slot==slot }!
                    group.indices.withUnsafeBytes { bytes in
                        let ids = bytes.bindMemory(to:UInt32.self)
                        precondition(ids.count==6)
                        for i in ids {
                            let c = colors[Int(i)]
                            precondition(Vec(c.y,c.z)==span && (0...1).contains(c.x))
                        }
                    }
                }
                guard level == .close else { continue }
                if inset>0 {
                    let returns = mesh.groups.first { $0.slot==builder.masonrySlot }!
                    precondition(returns.indices.count==8*3*MemoryLayout<UInt32>.stride)
                    // Opposite winding puts the inner vertices last on the left and first on the right.
                    precondition(colors[3].x < colors[0].x && colors[4].x < colors[7].x)
                    let front = builder.shade([rect.l,rect.t,0],[0,-1,0])
                    precondition(abs(colors[9].x-front)<0.0001)
                    precondition(colors[8].x < colors[9].x)
                    // The base closes the recess with ordinary wall lighting.
                    for (i,x) in [rect.l,rect.r].enumerated() {
                        let light = builder.shade([x,rect.b,0],[0,1,0])
                        for c in colors[12+i*2 ..< 14+i*2] {
                            precondition(abs(c.x-light)<0.0001)
                        }
                    }
                }
                // Every remaining fragment samples the original sheet at its wall position.
                let intact = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let intactGlass = mesh.groups.first { $0.slot==45 }!
                let topLeft = intactGlass.indices.withUnsafeBytes { intact[Int($0.bindMemory(to:UInt32.self)[1])] }
                let origin = Vec(topLeft[6],topLeft[7])
                let damaged = CityBatch()
                let panes = bay.panes()
                let damagedBuilder = ElevationBuilder(plan:plan,wall:wall,detail:level,
                    shell:CityBatch(),upper:damaged,street:CityBatch(),
                    broken:[bay.id(wall):[panes[0]]],contacts:nil)
                damagedBuilder.window(damaged,bay,0,4,4)
                let remaining = damaged.mesh()!
                let vertices = remaining.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let lighting = remaining.colors.withUnsafeBytes { Array($0.bindMemory(to:SIMD4<Float>.self)) }
                remaining.groups.first { $0.slot==45 }!.indices.withUnsafeBytes { bytes in
                    let ids = bytes.bindMemory(to:UInt32.self)
                    precondition(ids.count>panes.count*6)
                    for id in ids {
                        let point = vertices[Int(id)], color = lighting[Int(id)]
                        let x = dot(Vec(point[0],point[2])-wall.start,wall.along)
                        let uv = origin+Vec(x-rect.l,rect.t-point[1])/Vec(rect.width,rect.height)*0.75
                        let light = builder.shade([x,point[1],inset-0.008],[0,0,-1])
                        precondition(length(Vec(point[6],point[7])-uv)<0.0002)
                        precondition(Vec(color.y,color.z)==span && abs(color.x-light)<0.0002)
                    }
                }
            }
        }
    }

    static func check(_ missions: Data) throws {
        let world = try World(content:missions)
        let site = try site(world)
        let key = site.key, plan = site.plan, wall = site.wall, bay = site.bay, piece = site.piece
        checkCuts(plan,wall)
        checkRecess(plan,wall)
        let near = site.near, axle = site.axle, normal = site.normal
        let dt: Float = 1/60
        func tap(_ intent: Intent) {
            _ = world.tick(intent,dt:dt)
            for _ in 0..<26 { _ = world.tick(Intent(),dt:dt) }
        }
        let split = WindowBay(rect:.init(l:0,r:2,b:0,t:1.6),depth:1)
        let panes = split.panes()
        precondition(panes.count==2 && !panes.contains { $0.contains([1,0.8]) })
        world.player.position = axle
        world.cameraYaw = bearing(-normal)
        tap(Intent(shutter:true))
        precondition(world.windows.hits.isEmpty)
        world.player.position = near
        world.cameraYaw = bearing(normal)
        tap(Intent(shutter:true))
        world.cameraYaw = bearing(-normal)
        world.photoMode = true
        precondition(world.tick(Intent(shutter:true),dt:dt).photoTaken)
        world.photoMode = false
        tap(Intent(shutter:true,jump:true))
        for _ in 0..<36 { _ = world.tick(Intent(),dt:dt) }
        precondition(world.windows.hits.isEmpty)
        _ = world.tick(Intent(shutter:true),dt:dt)
        precondition(world.player.swing != nil && world.windows.hits.isEmpty)
        for _ in 0..<26 { _ = world.tick(Intent(),dt:dt) }
        let id = bay.id(wall)
        let front = wall.front!
        let index = front.openings.firstIndex { WindowBay.front($0,front.lintel).rect == bay.rect }!
        let slot = plan.storefrontPhoto(at:index).slot
        guard let damage = world.windows.cells[key] else { fatalError("Miss at \(near)") }
        precondition(damage[id]==[piece] && world.windows.hits.count==1)
        tap(Intent(shutter:true))
        precondition(world.windows.hits.count==1 && world.player.swing==nil)
        let hit = world.windows.hits[0]
        let chips = CityBatch()
        hit.debris(chips,age:0.16)
        precondition(chips.mesh()?.groups.first?.indices.count == 24*2*12)
        for level in [BuildingDetail.close,.flat] {
            let intact = LCBuildingGenerator.generate([plan],detail:level)
            let broken = LCBuildingGenerator.generate([plan],levels:[level],broken:damage)
            let groups = broken.street!.groups
            precondition(groups.contains { $0.slot==CityMesh.windowRecess })
            precondition(groups.contains {
                level == .flat ? $0.slot==slot : $0.slot==45
            })
            precondition(broken.street!.vertices != intact.street!.vertices)
        }
        // Break a second pane in the same frame and check that both holes
        // survive a fresh decode from the map archive.
        let adjacent = bay.panes().first { $0 != piece && $0.width>0.05 && $0.height>0.05 }!
        let start = near+wall.along*(adjacent.center.x-piece.center.x)
        var accumulated = world.windows
        accumulated.strike(city:world.city,origin:start,direction:-normal,reach:0.95,
                           height:adjacent.center.y,time:world.elapsed)
        precondition(accumulated.cells[key]?[id] == [piece,adjacent])
        let reloaded = try world.city.architecture.plans(key)
        let reload = LCBuildingGenerator.generate(reloaded,levels:Array(repeating:.close,count:reloaded.count),
                                      broken:accumulated.cells[key]!)
        precondition(reload.street!.groups.contains { $0.slot==CityMesh.windowRecess })
        let car = Car(id:"kuruma",position:axle,yaw:bearing(-normal),style:0)
        let other = try World(content:missions)
        other.cars = [car]
        other.player.enter(.driving(car.id),at:axle)
        other.cars[0].speed = 2
        for _ in 0..<4 { _ = other.tick(Intent(),dt:dt) }
        precondition(other.windows.hits.isEmpty)
        other.cars[0].position = axle
        other.cars[0].speed = 9
        _ = other.tick(Intent(),dt:dt)
        precondition(other.cars[0].speed<0 && other.windows.cells[key]?[id]==[piece])
        let along = wall.along, scrape = near+normal*0.49
        other.cars[0].position = scrape
        other.cars[0].yaw = bearing(along-normal*0.1)
        other.cars[0].speed = 12
        for _ in 0..<9 { _ = other.tick(Intent(),dt:dt) }
        let travel = other.cars[0].position-scrape
        precondition(dot(travel,along)>1.5 && dot(travel,normal) > -0.025 && other.cars[0].speed>10)
        print("PASS: range, frame, two panes, repeat, photo, jump, LODs, reload and car at \(near)")
    }
}
