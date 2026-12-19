import Foundation
@testable import HarborSimulation

enum DistrictTests {
    static func check() throws {
        // Reversing the source or splitting it at a cell edge preserves the
        // station and lane centre. A walk is measured from the nearest curb.
        func axis(_ a: Vec,_ b: Vec,_ cross: Vec,_ widths: Vec? = nil) throws -> RoadAxis {
            var data = [a,b,cross].withUnsafeBytes { Data($0) }
            data.append(2)
            if let widths { withUnsafeBytes(of:widths) { data.append(contentsOf:$0) } }
            var reader = MeshReader(data:data)
            return try RoadAxis(&reader,hasSidewalks:widths != nil)
        }
        let along = Vec(0.8,0.6), normal = Vec(-0.6,0.8)
        let mid = along*125
        for line in [try axis(.zero,mid,normal/4),try axis(mid+along*50,mid,-normal/4)] {
            precondition(abs(line.station(mid+normal*2)-100)<0.001)
            precondition(abs(abs(line.lateral(mid+normal*2))-0.5)<0.001)
            let curb = line.walk(mid+normal*4)
            let back = line.walk(mid+normal*6)
            precondition(abs(curb.x-back.x)<0.001 && abs(curb.y)<0.001 && abs(back.y-2)<0.001)
        }
        // The entire strip fits once on either side, including walks wider
        // than the five-metre grass search, regardless of axis direction.
        for line in [try axis(.zero,mid,normal/4,[2,8]),try axis(mid,.zero,-normal/4,[8,2])] {
            for (side,width) in [(-normal,Float(2)),(normal,Float(8))] {
                let edge = mid+side*4
                precondition(line.sidewalkWidth(at:edge)==width)
                let walk = CityBatch()
                for fraction: Float in [0,0.5,1] {
                    let p = edge+side*(width*fraction)
                    let i = walk.walkVertex([p.x,0,p.y],[0,1,0],line.walk(p),1,lawn:5,verge:5,width:width)
                    precondition(abs(walk.colors[Int(i)].w-line.walk(edge).x)<0.001)
                }
                let mesh = walk.mesh()!
                mesh.vertices.withUnsafeBytes { data in
                    for (i,v) in data.bindMemory(to:SIMD8<Float>.self).enumerated() {
                        precondition(abs(v[6]-Float(i)/2)<0.001 && abs(v[7]-width*Float(i)/2)<0.001)
                    }
                }
            }
        }
        // Both approaches to this bend use the same metre scale, including
        // when the second source axis is reversed.
        let turn = Vec(-2211,288)
        let incoming = normalize(Vec(11.5,14)), outgoing = normalize(Vec(37,32))
        let aCenter = turn-incoming*4, bCenter = turn-outgoing*4
        let approach = try axis(aCenter+Vec(14,-11.5),aCenter,incoming/4)
        let departure = try axis(bCenter+Vec(-32,37),bCenter,outgoing/4)
        let stationAtTurn = approach.walk(turn)
        let pastTurn = departure.walk(turn+normalize(Vec(-32,37)))
        precondition(abs(abs(pastTurn.x-stationAtTurn.x)-1)<0.02)
        // A straight sidewalk edge may coincide with the terrain grid. Its
        // shared interior edge must disappear while its road-facing edge stays.
        var borders = CurbEdges()
        let a = SIMD3<Float>(5,0.13,5), b = SIMD3<Float>(5,0.13,10)
        let c = SIMD3<Float>(10,0.13,10), d = SIMD3<Float>(10,0.13,5)
        let e = SIMD3<Float>(15,0.13,10), f = SIMD3<Float>(15,0.13,5)
        for (start,end) in [(a,b),(b,c),(c,d),(d,a),(d,c),(c,e),(e,f),(f,d)] {
            borders.add(start,end,origin:.zero)
        }
        precondition(borders.edges.count==6)
        precondition(borders.edges.contains(.init(start:a,end:b)))
        precondition(!borders.edges.contains(.init(start:c,end:d)))
        // A strip with grass at both sides must fade to plain paving in
        // the middle. Neither the street nor a shared diagonal is a lawn.
        let left = CityTriangle(a:a,b:b,c:c), right = CityTriangle(a:a,b:c,c:d)
        let lawn = GroundFace(slot:0,triangle:CityTriangle(a:b,b:a,c:[0,0,5]))
        let verge = GroundFace(slot:CityMesh.verge,triangle:CityTriangle(a:d,b:c,c:e))
        let street = GroundFace(slot:1,triangle:CityTriangle(a:c,b:b,c:[5,0,15]))
        let walk = FootwayEdges([lawn,verge,street,GroundFace(slot:2,triangle:left),
                                GroundFace(slot:2,triangle:right)])
        precondition(CityMesh.raised(CityMesh.verge))
        precondition(walk.bordersGround(a.xz,b.xz) && walk.bordersGround(c.xz,d.xz))
        precondition(!walk.bordersGround(b.xz,c.xz) && !walk.bordersGround(a.xz,c.xz))
        // Without traffic axes, bike lanes and crossings still give the
        // paving strip a curb, distinct from the lawn and verge edges.
        precondition(CityMesh.bikeLane==90 && !CityMesh.raised(CityMesh.bikeLane))
        for slot in [1,9,CityMesh.bikeLane] {
            let edges = FootwayEdges([GroundFace(slot:slot,triangle:street.triangle),
                                      GroundFace(slot:2,triangle:left)],useCurbs:true)
            let curb = edges.curb(at:(b.xz+c.xz)/2)!
            precondition(curb.origin==b.xz && curb.heading==Vec(1,0))
        }
        // A vertex belongs to both triangles even when only one triangle
        // has a complete grass edge. Depth stays continuous across a-c.
        for point in [a,b,c,d,(a+c)/2] {
            let depth = walk.depths(point.xz,onVerge:false)
            precondition(abs(depth.lawn-(point.x-5))<0.001)
            precondition(abs(depth.verge-(10-point.x))<0.001)
        }
        precondition(walk.depths(c.xz,onVerge:true).verge==0)
        precondition(walk.depths((c.xz+e.xz)/2,onVerge:true).verge == -2.5)
        let island = FootwayEdges([lawn,GroundFace(slot:0,triangle:verge.triangle),
                                   GroundFace(slot:2,triangle:left),GroundFace(slot:2,triangle:right)])
        var area: Float = 0
        for t in [left,right] {
            island.draw(t) { p,q,r in
                let depths = [p,q,r].map { island.depths($0.xz,onVerge:false).lawn }
                precondition(depths.max()==2.5 && depths.min()==0)
                area += cross(q-p,r-p).y/2
            }
        }
        precondition(abs(area-25)<0.001)
        // A shared survey tag must not carry soil across paint or traffic.
        // On the grass section both banks can belong to the same lawn.
        let route = [lawn, GroundFace(slot:CityMesh.cycleway,triangle:left),
                     GroundFace(slot:CityMesh.cycleway,triangle:right),
                     GroundFace(slot:0,triangle:verge.triangle),
                     GroundFace(slot:9,triangle:street.triangle),
                     GroundFace(slot:CityMesh.cycleway,triangle:CityTriangle(a:c,b:[5,0,15],c:[10,0,15]))]
        let trails = FootwayEdges.trails(route) { _ in false }
        precondition(trails == [1,2])
        precondition(FootwayEdges.trails(route) { _ in true }.isEmpty)
        precondition(FootwayEdges.trails(Array(route.prefix(3))) { _ in false } == [1,2])
        let banks = FootwayEdges(route,trails:trails)
        let l = banks.depths(a.xz,onVerge:false), r = banks.depths(c.xz,onVerge:false)
        precondition(min(l.lawn,l.verge)==0 && min(r.lawn,r.verge)==0)
        precondition(min(l.lawn+r.lawn,l.verge+r.verge)==5, "Grass must not cross a trail diagonal")
        let landing = GroundFace(slot:CityMesh.sidewalk,triangle:street.triangle)
        let trailBanks = FootwayEdges(Array(route.prefix(4))+[landing],trails:trails)
        precondition(trailBanks.bordersPath(c.xz,b.xz))
        let end = trailBanks.depths((b.xz+c.xz)/2,onVerge:false)
        precondition(end.lawn==2.5 && end.verge==2.5, "Keep the trail centred up to the sidewalk")
        var strip = TrailStrip(banks)
        var dirtArea: Float = 0, lawnArea: Float = 0
        for t in [left,right] {
            strip.draw(t.a,t.b,t.c) { x,y,z,heading in
                let area = cross(y.p-x.p,z.p-x.p).y/2
                precondition(area > 0)
                guard let h = heading else { lawnArea += area; return }
                dirtArea += area
                for v in [x,y,z] {
                    let uv = v.uv(h)
                    precondition((0...1).contains(uv.x))
                    precondition(abs((v.p.x-7.5)/0.9+0.5-uv.x) < 0.001)
                    precondition(abs(uv.y-v.p.z/3.6) < 0.001)
                }
            }
        }
        precondition(abs(dirtArea-4.5) < 0.001 && abs(dirtArea+lawnArea-25) < 0.001)
        let people = URL(fileURLWithPath:"Games/harbor-district/Data/People")
        let library = try MotionLibrary.load(from:people)
        precondition(library.jump == .jump)
        for appearance in Appearance.allCases {
            let set = library.motions(for:appearance)
            let woman = appearance == .woman
            precondition(set.idle == (woman ? .idleFemale : .idleMale))
            precondition(set.walk.take == (woman ? .walk : .walkMale))
            precondition(set.playback(for:.idle,speed:0,scale:1) == (.idle,1))
            precondition(set.run.take == (woman ? .runFemale : .runMale))
            let run = set.playback(for:.run,speed:6.5,scale:1)
            precondition(run.motion == .run && run.rate <= 1.6)
            if !woman {
                for speed: Float in [0.4,1.5,2,2.5,4.5,6.5] {
                    let gait = Pedestrian.Gait.idle.moving(at:speed)
                    let (motion,rate) = set.playback(for:gait,speed:speed,scale:1.79/1.82)
                    let travel = rate * set.movement(motion)!.metresPerSecond * (1.79/1.82)
                    precondition(abs(speed-travel) < 0.0001)
                }
            }
            for movement in [set.walk,set.run] {
                for phase in [0.0,0.3,0.5,0.95] {
                    let offset = movement.offset(phase:phase,duration:2)
                    let restored = (offset/2 - movement.leftStance) * Double(movement.strides)
                    precondition(abs(restored-phase-(restored-phase).rounded()) < 1e-6)
                }
            }
            let pace = set.playback(for:.walk,speed:set.walk.metresPerSecond,scale:0.8)
            precondition(pace.motion == .walk && abs(pace.rate - 1.25) < 0.0001)
        }
        let manifest = try String(contentsOf:people.appendingPathComponent("motions.json"),encoding:.utf8)
        for (old,new) in [("walk-male","walk"),("idle-female","idle-male"),("run-male","run-female"),("1.087918","0"),("0.39692","1"),("\"jump\": \"jump\"","\"jump\": \"walk\"")] {
            let invalid = Data(manifest.replacingOccurrences(of:old,with:new).utf8)
            do {
                _ = try MotionLibrary.decode(invalid)
                preconditionFailure("Accepted an invalid motion set")
            } catch CocoaError.fileReadCorruptFile {}
        }
        let data = try HarborData.missions()
        let world = try World(content:data)
        precondition(world.layout.city == .smena && world.city.elevatedRail != nil)
        precondition(world.player.position == world.layout.player.position)
        precondition(world.clear(world.player.position,radius:0.38))
        precondition(world.cars.contains { $0.id == "parked-0" && world.clear($0.position,radius:$0.model.halfSize.x) })
        precondition(!world.npcs.isEmpty && world.npcs.allSatisfy { world.city.contains($0.position,margin:0) })
        try checkRoads(world)
        SectorTests.check(world)
        checkParkingGenerators(world)
    }

    private static func checkParkingGenerators(_ world: World) {
        let spot = world.parkedCar(0)
        func position(_ distance: Float) -> Vec {
            (0..<32).lazy.map { spot.position+forward(Float($0)*(.pi/16))*distance }
                .first { world.clear($0,radius:0.38) }!
        }
        world.player.position = position(225)
        _ = world.tick(Intent(),dt:1/60)
        precondition(!world.cars.contains { $0.id == spot.id })
        let blocker = Car(id:"parking-test-blocker",position:spot.position,yaw:spot.yaw,style:0,model:spot.model)
        world.cars.append(blocker)
        world.player.position = position(60)
        _ = world.tick(Intent(),dt:1/60)
        precondition(!world.cars.contains { $0.id == spot.id })
        world.cars.removeAll { $0.id == blocker.id }
        for _ in 0..<34 { _ = world.tick(Intent(),dt:1/30) }
        let parked = world.cars.filter { $0.id == spot.id }
        precondition(parked.count==1 && parked.first?.position == spot.position)
    }

    // A trench crossing a tile boundary must carry the original dimensions
    // and interpolate the shading of the road under every clipped corner.
    private static func checkRoadRepair() throws {
        var bytes = Data([46])
        [Float(0),0,1,0,0,0.25].withUnsafeBytes { bytes.append(contentsOf:$0) }
        var reader = MeshReader(data:bytes)
        let repair = try RoadStamp(&reader)
        precondition(repair.applies(to:1) && !repair.applies(to:CityMesh.sidewalk))
        precondition(!repair.applies(to:9) && !repair.applies(to:CityMesh.yellowPaint))
        let batch = CityBatch()
        let triangle = CityTriangle(a:[-1,0,-3],b:[-1,0,3],c:[1,0,-3])
        repair.draw(triangle,batch) { 0.5 + 0.2*$0.x + 0.05*$0.y }
        let mesh = batch.mesh()!
        let vertices = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
        mesh.colors.withUnsafeBytes { data in
            let colors = data.bindMemory(to:SIMD4<Float>.self)
            for (i,p) in vertices.enumerated() {
                let c = colors[i]
                precondition(c.y == 1 && c.z == 4 && c.w == 1)
                precondition(abs(c.x - (0.5 + 0.2*p[0] + 0.05*p[2])) < 0.0001)
                precondition(abs(p[0]) <= 0.501 && abs(p[2]) <= 2.001)
            }
        }
    }

    private static func checkRoads(_ world: World) throws {
        try checkRoadRepair()
        let map = world.city
        precondition(map.low == Vec(repeating:-500) && map.high == Vec(repeating:500))
        precondition(map.buildings.count>450 && map.fixtures.count>500)
        precondition(!map.routes.signals.isEmpty && !map.routes.crossings.isEmpty)
        let court = CityMap.Building(points:[[0,0],[10,0],[10,10],[0,10],[3,3],[3,7],[7,7],[7,3]],
                                      ends:[4,8],bottom:0,top:10,low:.zero,high:[10,10])
        precondition(!court.blocks([5,5],radius:0.4) && court.blocks([3.2,5],radius:0.4))
        precondition(court.blocks([1,5],radius:0.4))
        precondition(map.buildings.contains { $0.ends.count > 1 })
        let lot = map.buildings.first { $0.bottom <= 0.1 && $0.top > 5 && all(simd_abs($0.low) .< 450) }!
        let p = lot.points[0]
        precondition(map.blocks(p,radius:0.38) && !world.clear(p,radius:0.38))
        precondition(!world.city.canFly(at:p,height:lot.top-1))
        precondition(world.city.canFly(at:p,height:300))
        for edge in [map.low,map.high] {
            precondition(!world.clear(edge,radius:1) && !world.city.canFly(at:edge,height:300))
        }
        precondition(map.fixtures.prefix(20).allSatisfy { map.blocks($0.center,radius:0.2) })
        var materials = Set<Int>()
        for key in [44,45,54,55,59] {
            let ground = try map.archive.mesh(key,.base)!
            materials.formUnion(ground.groups.map(\.slot))
            var area: Double = 0
            ground.vertices.withUnsafeBytes { positions in
                let v = positions.bindMemory(to:Float.self)
                func point(_ i: UInt32) -> Vec { [v[Int(i)*8],v[Int(i)*8+2]] }
                for group in ground.groups where group.slot != 3 {
                    group.indices.withUnsafeBytes { data in
                        let ix = data.bindMemory(to:UInt32.self)
                        if CityMesh.footway(group.slot) || group.slot == CityMesh.verge {
                            // Even at a heading change, a metre of mesh can
                            // never span more than a metre of grass or slab.
                            ground.colors.withUnsafeBytes { bytes in
                                let colors = bytes.bindMemory(to:SIMD4<Float>.self)
                                for i in ix.indices {
                                    let a = ix[i], b = ix[i%3 == 2 ? i-2 : i+1]
                                    let span = abs(colors[Int(a)].w-colors[Int(b)].w)
                                    precondition(span <= distance(point(a),point(b))+0.001)
                                }
                            }
                        }
                        for i in stride(from:0,to:ix.count,by:3) {
                            let a = point(ix[i])
                            let u = point(ix[i+1])-a, w = point(ix[i+2])-a
                            area += Double(u.y*w.x-u.x*w.y)*0.5
                        }
                    }
                }
            }
            precondition(abs(area-10000)<0.001)
        }
        precondition(materials.isSuperset(of:[1,2,3,9]))
        try GroundTests.check(map)
        do {
            _ = try CityMap(data:Data("VIL2".utf8),routes:map.routes,solids:Data(),archive:map.archive,architecture:map.architecture,
                             traffic:map.traffic)
            preconditionFailure("Accepted truncated terrain")
        } catch CocoaError.fileReadCorruptFile {}
        print("PASS: District bounds, street surfaces, rail and collision.")
    }
}
