import Foundation
import func simd.simd_dot
import func simd.simd_cross
@testable import HarborSimulation

enum BuildingTests {
    private static func checkShopShutters(_ plans: [RegionalBuilding]) -> Int {
        var shuttered = 0
        for plan in plans {
            for wall in plan.walls {
                guard let front = wall.front else { continue }
                let bays = front.openings
                let shutters = bays.filter { $0.layout == RegionalBuilding.Opening.shopShutter }
                guard let bay = shutters.first else { continue }
                precondition(shutters.count==1 && plan.floors==1 && plan.wear>0 && wall.width<=20)
                precondition(bays.contains { (1...9).contains($0.layout) } &&
                             bays.contains { (12...31).contains($0.layout) })
                let nearShop = LCBuildingGenerator.generate([plan],detail:.close)
                let farShop = LCBuildingGenerator.generate([plan],detail:.flat)
                let slot = StreetBay.shutters[plan.seed%StreetBay.shutters.count].slot
                for mesh in [nearShop.shell,farShop.shell] {
                    precondition(mesh?.groups.first { $0.slot==slot }?.indices.count == 6*4)
                }
                guard let paint = nearShop.street,
                      let strokes = paint.groups.first(where:{ $0.slot==slot }) else {
                    preconditionFailure("Missing shutter paint")
                }
                precondition(farShop.street?.groups.contains { $0.slot==slot } != true)
                paint.vertices.withUnsafeBytes { bytes in
                    let vertices = bytes.bindMemory(to:Float.self)
                    strokes.indices.withUnsafeBytes { indices in
                        for index in indices.bindMemory(to:UInt32.self) {
                            let i = Int(index)*8
                            let x = simd_dot(Vec(vertices[i],vertices[i+2])-wall.start,wall.along)
                            precondition(x>bay.left && x<bay.right && vertices[i+1]>bay.sill && vertices[i+1]<front.lintel)
                        }
                    }
                }
                shuttered += 1
            }
        }
        return shuttered
    }

    private static func checkStreetPrints() throws {
        // A single shop on a wall facing -Z. Walking along +X moves
        // left across the photo and the lettering above it.
        var data = Data()
        func floats(_ values: Float...) { values.withUnsafeBytes { data.append(contentsOf:$0) } }
        func bytes(_ values: UInt8...) { data.append(contentsOf:values) }
        func building(_ trim: UInt8,sign: UInt8? = nil,hood: UInt8 = 0,shutter: Bool = false) throws -> RegionalBuilding {
            data.removeAll(keepingCapacity:true)
            floats(-1,4,0)
            bytes(0,0,0,0, 1,1,shutter ? 1 : 0,1, 1,0,1,0, 4,0)
            floats(0,0, 6,0, 6,5, 0,5)
            floats(0,0,6,0,-1,4)
            bytes(3,255,255,255,255)
            bytes(trim,sign == nil ? 255 : 1,sign ?? 255)
            floats(0,0,2.45)
            bytes(0,hood)
            floats(hood == 0 ? 0 : 0.64)
            bytes(shutter ? 3 : 1,0)
            if shutter {
                floats(0.25,2,0.3)
                bytes(3,0,0,80)
                floats(2.2,3.3,0.1)
                bytes(16,0,0,80)
                floats(3.5,5.75,0.15)
                bytes(UInt8(RegionalBuilding.Opening.shopShutter),0,0,80)
            } else {
                floats(1,4,sign == nil ? 0.9 : 0.3)
                bytes(sign == nil ? 0 : 3,0,0,80)
            }
            floats(0,6)
            bytes(0,0)
            var reader = MeshReader(data:data)
            let plan = try RegionalBuilding(&reader)
            precondition(reader.offset==data.count)
            return plan
        }
        let closedShop = try building(40,sign:10,shutter:true)
        precondition(checkShopShutters([closedShop]) == 1)
        for sign: UInt8 in [10,16,79] {
            let shop = try building(40,sign:sign)
            for level in [BuildingDetail.close,.flat] {
                let model = LCBuildingGenerator.generate([shop],detail:level)
                if sign == 10 {
                    let upper = model.upper!
                    let vertices = upper.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                    func points(_ slot: Int) -> [SIMD8<Float>] {
                        guard let group = upper.groups.first(where:{ $0.slot==slot }) else { return [] }
                        return group.indices.withUnsafeBytes { bytes in
                            bytes.bindMemory(to:UInt32.self).map { vertices[Int($0)] }
                        }
                    }
                    let fabric = points(CityMesh.redAwning)
                    precondition(fabric.count==12 && fabric.allSatisfy { abs($0[4])<1 })
                    let arms = points(CityMesh.guardCap)
                    if level == .close {
                        precondition(arms.count==60)
                        for x: Float in [0.14,3,5.86] {
                            let end = arms.filter { abs($0[0]-x)<0.04 }
                            precondition(end.contains { $0[2]==0 && abs($0[1]-2.57)<0.001 })
                            precondition(end.contains { $0[2] == -1.48 && abs($0[1]-2.32)<0.001 })
                        }
                    } else { precondition(arms.isEmpty) }
                }
                precondition(model.upper!.groups.contains { $0.slot==CityMesh.redAwning })
                let street = model.street!
                precondition(!street.groups.contains { $0.slot==CityMesh.storefront })
                precondition(street.groups.contains { CityMesh.isStorefront($0.slot) })
                precondition(street.groups.contains { $0.slot==45 } == (level == .close))
                let slot = sign<16 ? CityMesh.storefront : CityMesh.districtSign
                let mesh = model.upper!
                let printGroup = mesh.groups.first { $0.slot==slot }!
                let ids = printGroup.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                let v = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
                let a = Int(ids.min()!)*8, b = Int(ids.max()!)*8
                precondition(ids.count==6 && v[a]<v[b] && v[a+6]>v[b+6])
                precondition(abs(v[a+2]+0.26)<0.001 && v[b+2] == v[a+2])
                // The photograph sits on a closed box at both street LODs.
                for nx: Float in [-1,1] {
                    precondition(stride(from:0,to:v.count,by:8).contains { v[$0+3]==nx && v[$0+2]==v[a+2] })
                }
            }
        }

        let shopFront = try building(40,sign:10).walls[0].front!
        for kind: UInt8 in [0,4] {
            var bytes = Data([kind,0])
            var end: Float = 1
            withUnsafeBytes(of:&end) { bytes.append(contentsOf:$0) }
            var reader = MeshReader(data:bytes)
            let shop = try RegionalBuilding.Shop(&reader)
            for seed in [0,16] {
                let sign = ShopFront.layout([shop],ends:[6],front:shopFront,seed:seed)[0]
                precondition(sign.sign == .board)
                precondition(sign.frame == CityMesh.guardCap)
            }
        }

        // Old plans can carry canopy hints even on residential windows.
        for (accent,hood): (UInt8,UInt8) in [(38,0),(40,0),(40,38),(38,52),(7,7)] {
            let home = try building(accent,hood:hood)
            for level in [BuildingDetail.close,.flat] {
                let model = LCBuildingGenerator.generate([home],detail:level)
                if level == .flat {
                    precondition(model.upper == nil)
                    continue
                }
                let upper = model.upper!
                let slots = Set(upper.groups.map(\.slot))
                precondition(slots.isDisjoint(with:[38,40,CityMesh.redAwning,CityMesh.blueAwning,CityMesh.ochreAwning]))
                let edges = upper.vertices.withUnsafeBytes {
                    let vertices = $0.bindMemory(to:SIMD8<Float>.self)
                    precondition(vertices.allSatisfy { $0[2] >= -0.07 })
                    return vertices.filter { $0[1]<2.4 && $0[2]<0 }.map { $0[0] }
                }
                precondition((0.92..<1).contains(edges.min()!))
                precondition((4.01...4.08).contains(edges.max()!))
            }
        }
    }

    // A fully exposed 12 m wall facing -Z.
    // Sample the triangles the renderer receives so a dark soffit, a change
    // of paint or a missing row of wall vertices cannot stand in for contact AO.
    /// A seed whose mixed low bits select this facade on that skyline.
    private static func seedMatching(_ image: FacadeImage, skyline: Int, floors: Int) -> (UInt8, UInt8) {
        let options = FacadeImage.row(skyline,floors:floors)
        for value in 0..<8192 {
            if options[Int(FacadeImage.mix(value) % UInt32(options.count))] == image {
                return (UInt8(value & 255), UInt8((value >> 8) & 255))
            }
        }
        preconditionFailure("No seed selects \(image.fit.name)")
    }

    private static func checkWallContacts() throws {
        func building(_ style: RegionalBuilding.Style,_ use: RegionalBuilding.Use,
                      roof: [UInt8] = [], shops: [UInt8] = [],
                      floors: UInt8 = 2, seed: UInt8 = 1, wear: UInt8 = 0,
                      profile: UInt8? = nil, blank: Bool = false, opening: UInt8 = 3,
                      openingWidth: Float = 2, coreWidth: Float = 0, seedHigh: UInt8 = 0,
                      row: [UInt8] = [], facingRoof: Float? = nil, bays: UInt8 = 2,
                      width: Float = 12) throws -> RegionalBuilding {
            var data = Data()
            func floats(_ values: Float...) { values.withUnsafeBytes { data.append(contentsOf:$0) } }
            func bytes(_ values: UInt8...) { data.append(contentsOf:values) }
            floats(-1,Float(floors)*4,0)
            let hasFacade = profile != nil || !shops.isEmpty
            let code = UInt8(use.rawValue) | (roof.isEmpty ? 0 : 32) | (hasFacade ? 64 : 0)
            bytes(seed,seedHigh,0,0, UInt8(style.rawValue),floors,wear,code, 1,0,1,0)
            data.append(contentsOf:roof)
            if hasFacade {
                bytes(profile ?? 0,212,212,212,0)
                data.append(contentsOf:shops.isEmpty ? [0] : shops)
            }
            bytes(4,0)
            floats(0,0, width,0, width,5, 0,5)
            floats(0,0,width,0,-1,Float(floors)*4)
            bytes((blank ? 0 : 1) | (facingRoof == nil ? 0 : 128),255,255,255,255)
            if let roof = facingRoof { floats(roof) }
            if blank {
                var reader = MeshReader(data:data)
                return try RegionalBuilding(&reader)
            }
            let core = coreWidth>0 ? Vec(6-coreWidth/2,6+coreWidth/2) : .zero
            floats(core.x,core.y,2.4)
            bytes(0,0)
            floats(0)
            if row.isEmpty {
                bytes(1,0)
                floats(2,2+openingWidth,0.3)
                bytes(opening,0,0,80)
            } else {
                bytes(UInt8(row.count),0)
                let pitch = width/Float(row.count)
                for (i,layout) in row.enumerated() {
                    floats(Float(i)*pitch+0.1,Float(i+1)*pitch-0.1,0.3)
                    bytes(layout,0,0,80)
                }
            }
            floats(0,width)
            bytes(bays,0)
            data.append(Data(repeating:212,count:Int(bays)))
            var reader = MeshReader(data:data)
            return try RegionalBuilding(&reader)
        }
        func checkBalconies(_ batch: CityMesh?,_ plate: LCPlate,_ level: BuildingDetail) {
            guard let batch else { precondition(plate.balconies.isEmpty); return }
            let vertices = batch.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
            var corners = Set<SIMD3<Float>>()
            for group in batch.groups {
                let finish = BalconyFinish(rawValue:group.slot)!
                let ids = group.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                if finish == .concrete { precondition(ids.count==30*plate.balconies.count) }
                for i in stride(from:0,to:ids.count,by:3) {
                    let a = vertices[Int(ids[i])], b = vertices[Int(ids[i+1])], c = vertices[Int(ids[i+2])]
                    func xyz(_ v: SIMD8<Float>) -> SIMD3<Float> { [v[0],v[1],v[2]] }
                    let n = simd_cross(xyz(b)-xyz(a),xyz(c)-xyz(a))
                    precondition(simd_dot(n,[a[3],a[4],a[5]])>0 && a[2]<=0)
                    precondition(abs((b[6]-a[6])*(c[7]-a[7])-(b[7]-a[7])*(c[6]-a[6]))>0)
                    if finish == .concrete && a[4]==1 { corners.formUnion([xyz(a),xyz(b),xyz(c)]) }
                }
            }
            precondition(batch.groups.count==(level == .skyline ? 1 : 2))
            for (door,depth) in plate.balconies {
                for x in [door.l,door.r] {
                    precondition(corners.contains([x,door.b,0]) && corners.contains([x,door.b,-depth]))
                }
                precondition(plate.openings.allSatisfy { !LCPanelValid(LCOverlap(door.panel,$0.bay.rect.panel)) })
            }
        }
        // Project samples back to metres on the tile that owns them. The outer
        // lip must be continuous with the wall, and each inner edge must sample
        // adjacent masonry. A cropped tile uses only part of the photograph.
        func checkSample(_ v: SIMD8<Float>,_ elevation: PhotoElevation) {
            let x = v[0], y = v[1]
            let tile = elevation.tiles.min { lhs,rhs in
                func error(_ tile: PhotoElevation.Tile) -> Float {
                    let face = tile.area
                    let sampledX = face.l+(tile.anchor-v[6])/tile.coverage*face.width
                    let sampledY = face.t-v[7]/tile.vertical*face.height
                    let outside = max(face.l-x,x-face.r,face.b-y,y-face.t,0)
                    return outside*1000+abs(sampledX-x)+abs(sampledY-y)
                }
                return error(lhs)<error(rhs)
            }!
            let face = tile.area, c = tile.coverage
            let sampled = Vec(face.l+(tile.anchor-v[6])/c*face.width,face.t-v[7]/tile.vertical*face.height)
            let delta = Vec(v[0],v[1])-sampled
            let normal = Vec(v[3],v[4])
            let travel = simd_dot(delta,normal)
            precondition(length(delta-normal*travel)<0.0001)
            precondition(travel >= -0.0001 && travel<=max(0,v[2])+0.0001)
            if v[5]==0 && v[2]>0 {
                // Two texels of the full photograph, measured in image space.
                // A crop ends on the tile edge, so that reveal has no further surround.
                let offset = length(delta / Vec(face.width/c,face.height/tile.vertical))
                let edge = min(abs(sampled.x-face.l),abs(sampled.x-face.r),abs(sampled.y-face.b),abs(sampled.y-face.t))
                precondition((edge<0.001 || travel>0) && offset<=2.0/512+0.00001)
            }
            precondition(v[6] >= -0.0001 && v[6]<=1.0001 && v[7] >= -0.0001 && v[7]<=tile.vertical+0.0001)
        }
        // Each tile keeps the photograph's pixel aspect. The same marks must
        // also locate the damage panes inside that tile's UV frame.
        func checkPlate(_ block: RegionalBuilding,_ elevation: PhotoElevation) {
            let wall = block.walls[0], plate = elevation.plate()
            precondition(!plate.openings.isEmpty && !elevation.tiles.isEmpty)
            var leastBalconies = 0, mostBalconies = 0
            for tile in elevation.tiles {
                if tile.vertical>0.999 {
                    let natural = tile.area.height*tile.source.aspect
                    precondition(abs(tile.area.width-natural*tile.coverage)<0.02)
                }
                precondition(tile.coverage>0 && tile.coverage<=1.0001)
                precondition(tile.vertical>0 && tile.vertical<=1.001)
                precondition(tile.anchor+0.001>=tile.coverage && tile.anchor<=1.001)
                let record = tile.source.record
                let marks = (0..<record.featureCount).filter { record.feature(at:$0).kind==LCFeatureKind.balcony.rawValue }.count
                if tile.coverage>0.999 && tile.vertical>0.999 { leastBalconies += marks }
                mostBalconies += marks
            }
            // Columns share one plate. Rows advance through the series.
            // Together the tiles cover the wall, and only the top band is short.
            var columns = [Float:[PhotoElevation.Tile]]()
            for tile in elevation.tiles {
                let key = (tile.area.l*64).rounded()/64
                columns[key,default:[]].append(tile)
            }
            for column in columns.values {
                precondition(Set(column.map(\.source.slot)).count==1)
                let height = column.reduce(Float(0)) { $0+$1.area.height }
                precondition(abs(height-elevation.area.height)<0.05)
                let partial = column.filter { $0.vertical<0.999 }
                precondition(partial.count<=1)
                if let top = partial.first { precondition(abs(top.area.t-elevation.area.t)<0.05) }
            }
            var rows = [Float:[PhotoElevation.Tile]]()
            for tile in elevation.tiles {
                let key = (tile.area.b*64).rounded()/64
                rows[key,default:[]].append(tile)
            }
            for row in rows.values {
                let ordered = row.sorted { $0.area.l<$1.area.l }
                let width = ordered.reduce(Float(0)) { $0+$1.area.width }
                precondition(abs(width-elevation.area.width)<0.05)
                if ordered.count>1 {
                    precondition(ordered.allSatisfy { abs($0.anchor-1)<0.001 })
                    if elevation.choices.count>1 {
                        precondition(zip(ordered,ordered.dropFirst()).allSatisfy { $0.source.slot != $1.source.slot })
                    }
                } else if let tile = ordered.first, tile.coverage<0.999 {
                    let record = tile.source.record
                    let a = tile.anchor-tile.coverage, b = tile.anchor
                    var overlap: Float = 0, any = false
                    for i in 0..<record.featureCount {
                        let mark = record.feature(at:i)
                        guard mark.kind==LCFeatureKind.window.rawValue else { continue }
                        any = true
                        overlap += max(0,min(b,mark.u1)-max(a,mark.u0))
                    }
                    if any { precondition(overlap>0) }
                }
            }
            precondition(plate.balconies.count>=leastBalconies)
            precondition(plate.balconies.count<=mostBalconies)
            for opening in plate.openings {
                let box = opening.bay.rect
                precondition(wall.window(at:box.center,plan:block)?.rect == box)
                precondition(wall.window(at:[box.l-0.01,box.center.y],plan:block)==nil)
            }
            func checkUV(_ mesh: CityMesh,_ depth: Float, shell: Bool = false) -> Int {
                let vertices = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let slots = Set(elevation.tiles.map(\.source.slot))
                let indices = mesh.groups.filter { slots.contains($0.slot) }.flatMap { group in
                    group.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                }
                precondition(!indices.isEmpty)
                var minU: Float = 2, maxU: Float = -1, minV: Float = 2, maxV: Float = -1
                for index in indices {
                    let v = vertices[Int(index)]
                    let uv = Vec(v[6],v[7])
                    checkSample(v,elevation)
                    precondition(v[2]==depth || (v[5]==0 && v[2]==0))
                    minU = min(minU,uv.x); maxU = max(maxU,uv.x)
                    minV = min(minV,uv.y); maxV = max(maxV,uv.y)
                }
                if shell {
                    let low = elevation.tiles.map { $0.anchor-$0.coverage }.min()!
                    let high = elevation.tiles.map(\.anchor).max()!
                    let top = elevation.tiles.map(\.vertical).max()!
                    precondition(abs(minU-low)<0.002 && abs(maxU-high)<0.002)
                    precondition(abs(minV)<0.002 && abs(maxV-top)<0.002)
                }
                return indices.count
            }
            for level in [BuildingDetail.close,.flat,.skyline] {
                let mesh = LCBuildingGenerator.generate([block],detail:level)
                let shell = mesh.shell!
                precondition(!shell.groups.contains { CityMesh.isFittedFacade($0.slot) })
                checkBalconies(mesh.balconies,plate,level)
                let count = checkUV(shell,0,shell:true)
                if level == .skyline { precondition(count==6*elevation.tiles.count) }
                else {
                    precondition(count>6)
                    let faces = level == .close ? 5 : 1
                    precondition(checkUV(mesh.upper!,level == .close ? 0.28 : 0)==plate.openings.count*faces*6)
                }
            }
        }
        var plates = Set<Int>()
        for floors: UInt8 in [5,6,7,9,13] {
            for seed: UInt8 in 1...4 {
                let sample = try building(.historic,.hotel,floors:floors,seed:seed,width:20)
                let wall = sample.walls[0]
                let elevation = PhotoElevation(sample,run:wall.runs[0],floors:1..<sample.floors)
                checkPlate(sample,elevation)
                plates.formUnion(elevation.tiles.map(\.source.slot))
            }
        }
        let office = try building(.office,.enclosed,floors:6,width:24)
        let officeFace = PhotoElevation(office,run:office.walls[0].runs[0],floors:1..<office.floors)
        checkPlate(office,officeFace)
        plates.formUnion(officeFace.tiles.map(\.source.slot))
        let wide = try building(.office,.enclosed,floors:6,width:160)
        let wideFace = PhotoElevation(wide,run:wide.walls[0].runs[0],floors:1..<wide.floors)
        precondition(Set(wideFace.tiles.map(\.source.slot)).count==wideFace.choices.count)
        plates.formUnion(wideFace.tiles.map(\.source.slot))
        for seed: UInt8 in 0..<16 {
            let block = try building(.historic,.hotel,floors:6,seed:seed,width:160)
            let face = PhotoElevation(block,run:block.walls[0].runs[0],floors:1..<block.floors)
            plates.formUnion(face.tiles.map(\.source.slot))
        }
        var expected = Set<Int>()
        for family in Dictionary(grouping:PhotoElevation.catalog, by:{ PhotoElevation.series($0.record.name) }).values {
            expected.formUnion(PhotoElevation.rhythm(family).map(\.slot))
        }
        precondition(plates==expected)

        // Break one pane and verify the remaining patches stay in that tile's UV frame.
        for use in [RegionalBuilding.Use.enclosed,.hotel] {
            let block = try building(.modern,use,floors:5,seed:1,bays:6)
            let panel = block.storefrontWallSlot-CityMesh.panelStart
            precondition(ArchitectureCatalog.shared.panels[panel].finish == .mineral)
            let wall = block.walls[0]
            let front = PhotoElevation(block,run:wall.runs[0],floors:1..<block.floors)
            checkPlate(block,front)
            let plate = front.plate()
            let bay = plate.openings[0].bay, hit = bay.panes()[0]
            for detail in [BuildingDetail.close,.flat] {
                let mesh = LCBuildingGenerator.generate([block],detail:detail,broken:[bay.id(wall):[hit]]).upper!
                let points = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let slots = Set(front.tiles.map(\.source.slot))
                let ids = mesh.groups.filter { slots.contains($0.slot) }.flatMap { group in
                    group.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                }
                var bars = 0
                bay.bars { _,_ in bars += 1 }
                let reveals = detail == .close ? 4*plate.openings.count : 0
                let backs = plate.openings.count-1+bay.panes().count-1
                precondition(ids.count==6*(backs+bars+reveals))
                for i in ids { checkSample(points[Int(i)],front) }
                precondition(mesh.groups.contains { $0.slot==CityMesh.windowRecess })
            }
        }
        // A roof aligned with a sill and one crossing a storey boundary.
        // The shop photograph stays at every detail: the glass at street
        // distance, the cropped bay on the skyline. The fascia is masonry.
        for roof: Float in [12,13.5] {
            var painted = 0
            for seed in UInt8(0)..<12 {
                let block = try building(.stucco,.retail,floors:6,seed:seed,facingRoof:roof)
                let wall = block.walls[0]
                let band = wall.roofBand(block)!
                precondition(band == (roof==12 ? 2..<4 : 3..<5))
                for range in [1..<band.lowerBound,band.upperBound..<block.floors] {
                    let plate = PhotoElevation(block,run:wall.runs[0],floors:range).plate()
                    for opening in plate.openings {
                        let box = opening.bay.rect
                        precondition(wall.window(at:box.center,plan:block)?.rect == box)
                    }
                }
                precondition(wall.window(at:[3,14],plan:block) == nil)
                guard let art = wall.mural(block) else { continue }
                painted += 1
                precondition(art.bottom>roof && art.bottom+art.height<block.floorBase(band.upperBound))
                precondition(art.left>0 && art.left+art.width<wall.width && (4...6).contains(art.width))
                let finish = block.blindWallSlot
                precondition(finish == CityMesh.weatheredPlaster)
                for level in [BuildingDetail.close,.flat,.skyline] {
                    let model = LCBuildingGenerator.generate([block],detail:level)
                    let mesh = model.shell!
                    let batches = [mesh,model.street].compactMap { $0 }
                    precondition(batches.contains { $0.groups.contains { CityMesh.isStorefront($0.slot) } })
                    precondition(mesh.groups.contains { $0.slot==finish })
                    let print = mesh.groups.first { $0.slot==CityMesh.streetArt }!
                    let points = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                    let corners = print.indices.withUnsafeBytes { $0.bindMemory(to:UInt32.self).map { points[Int($0)] } }
                    precondition(corners.count==6 && corners[0][6]>corners[2][6])
                    precondition(corners.allSatisfy { $0[2]<0 && $0[1]>roof && $0[1]<block.floorBase(band.upperBound) })
                }
            }
            precondition(painted>0 && painted<12)
        }
        let empty = LCBuildingGenerator.generate([],detail:.close)
        precondition(empty.shell == nil && empty.upper == nil && empty.street == nil)
        let example = try building(.office,.enclosed)
        let tall = try building(.office,.enclosed,seedHigh:255)
        let shop = try building(.tenement,.retail,floors:5,seedHigh:128)
        precondition(tall.streetHeight > shop.streetHeight && shop.streetHeight > example.streetHeight)
        for block in [tall,shop] {
            let first = block.floorBase(1), wall = block.walls[0]
            precondition(block.storey>=2.69 && abs(first+Float(block.floors-1)*block.storey-block.top)<0.001)
            precondition(block.floorIndex(at:first-0.01)==0 && block.floorIndex(at:first)==1)
            let elevation = PhotoElevation(block,run:wall.runs[0],floors:1..<block.floors)
            checkPlate(block,elevation)
            for detail in [BuildingDetail.close,.flat,.skyline] {
                let shell = LCBuildingGenerator.generate([block],detail:detail).shell!
                let indices = shell.groups.first { $0.slot==elevation.source.slot }!.indices
                let v = shell.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let ys = indices.withUnsafeBytes { $0.bindMemory(to:UInt32.self).map { v[Int($0)][1] } }
                precondition(ys.min()==first && ys.max()==block.top)
            }
        }
        let mixed = LCBuildingGenerator.generate([example,example],levels:[.close,.skyline])
        let near = LCBuildingGenerator.generate([example],detail:.close)
        let far = LCBuildingGenerator.generate([example],detail:.skyline)
        func batch(_ mesh: CityMesh?) -> Data { mesh?.vertices ?? Data() }
        precondition(mixed.shell!.vertices == near.shell!.vertices + far.shell!.vertices)
        precondition(batch(mixed.upper) == batch(near.upper)+batch(far.upper))
        precondition(batch(mixed.street) == batch(near.street)+batch(far.street))
        // The 12 m wall has a masonry fascia, a sill crop and two wide piers.
        // Names are shop-sign banners, so the fascia photograph is not a slot.
        func streetSlots(_ block: RegionalBuilding,_ level: BuildingDetail) -> Set<Int> {
            let photo = block.storefrontPhoto
            let finish = block.storefrontWallSlot
            precondition(finish == CityMesh.brick || (CityMesh.panelStart..<CityMesh.materialCount).contains(finish))
            let o = photo.frame, g = photo.glass
            // The 12 × 1 m foundation takes a single crop at 32 px per metre.
            let foundation = o.z-o.x >= 384 && o.w-g.w-2 >= 32 ? photo.slot : finish
            if level == .skyline {
                let bays = block.storefrontRun(width:12,height:block.streetHeight)
                return Set(bays.map { $0.photo.slot }).union([foundation,finish])
            }
            let sill = o.z-o.x >= 64 && o.w-g.w-2 >= 42
            return sill ? [photo.slot,finish] : [finish]
        }
        for style in RegionalBuilding.Style.allCases {
            let block = try building(style,.enclosed,seed:UInt8(style.rawValue))
            let front = PhotoElevation(block,run:block.walls[0].runs[0],floors:1..<block.floors)
            let upper = Set(front.tiles.map(\.source.slot))
            for level in [BuildingDetail.close,.flat,.skyline] {
                let mesh = LCBuildingGenerator.generate([block],detail:level).shell!
                let vertices = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                var slots = Set<Int>()
                for group in mesh.groups {
                    group.indices.withUnsafeBytes { bytes in
                        for i in bytes.bindMemory(to:UInt32.self) {
                            let p = vertices[Int(i)]
                            guard p[2]==0 && p[5] == -1 else { continue }
                            slots.insert(group.slot)
                            if CityMesh.isStorefront(group.slot) {
                                precondition(p[1]<=4 && (0...1).contains(p[6]) && (0...1).contains(p[7]))
                            } else if group.slot == block.storefrontWallSlot {
                                precondition(p[1]<=4 && abs(p[6]-p[0])<0.001 && abs(p[7]+p[1]-block.top)<0.001)
                            } else {
                                precondition(p[1]>=4 && upper.contains(group.slot))
                            }
                        }
                    }
                }
                precondition(slots == streetSlots(block,level).union(upper))
            }
        }
        // A pitched roof carries one dormer over each bay and a stack above the ridge.
        // The same frontage under glass or a flat deck must stay clear.
        let slope: [Float] = [0,0,0, 12,0,0, 12,2.4,5, 0,0,0, 12,2.4,5, 0,2.4,5]
        let pitched = [UInt8(1),2,0,0]+slope.withUnsafeBytes { Array($0) }
        let glass: [UInt8] = [4]+pitched.dropFirst()
        for roof: [UInt8] in [pitched,glass,[1,0,0,0]] {
            let block = try building(.stucco,.enclosed,roof:roof)
            for detail in [BuildingDetail.close,.flat,.skyline] {
                let mesh = LCBuildingGenerator.generate([block],detail:detail).shell!
                let vertices = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let visible = detail != .skyline && roof == pitched
                var bays = Set<Int>()
                for group in mesh.groups where CityMesh.isFittedFacade(group.slot) {
                    group.indices.withUnsafeBytes { bytes in
                        for i in bytes.bindMemory(to:UInt32.self) {
                            let p = vertices[Int(i)]
                            if p[1]>block.top { bays.insert(Int(p[0]/6)) }
                        }
                    }
                }
                precondition(bays == (visible ? [0,1] : []))
                precondition(vertices.contains { $0[1]>block.high.y } == visible)
            }
        }
        // A rooftop stair or lift enclosure cannot interrupt the upper window grid.
        for (width,seed) in [(Float(2.14),UInt8(0)),(3.3,8)] {
            let block = try building(.modern,.hotel,floors:9,seed:seed,coreWidth:width)
            let wall = block.walls[0]
            precondition(wall.runs.count==1 && wall.runs[0].count==2)
            let elevation = PhotoElevation(block,run:wall.runs[0],floors:1..<block.floors)
            checkPlate(block,elevation)
            for detail in [BuildingDetail.close,.flat,.skyline] {
                let model = LCBuildingGenerator.generate([block],detail:detail)
                let shell = model.shell!
                let batches = [shell,model.street].compactMap { $0 }
                precondition(batches.contains { $0.groups.contains { $0.slot==block.storefrontPhoto.slot } })
                precondition(!shell.groups.contains { (12...27).contains($0.slot) })
                let used = Set(elevation.tiles.map(\.source.slot))
                precondition(Set(shell.groups.filter { CityMesh.isElevation($0.slot) }.map(\.slot))==used)
            }
        }
        for seed: UInt8 in [0,132] {
            let block = try building(.tenement,.enclosed,floors:4,seed:seed)
            let wall = block.walls[0]
            let elevation = PhotoElevation(block,run:wall.runs[0],floors:1..<block.floors)
            checkPlate(block,elevation)
            precondition(wall.window(at:[3,4.25],plan:block) == nil)
            precondition(wall.window(at:[9,4.25],plan:block) == nil)
            for detail in [BuildingDetail.close,.flat] {
                let mesh = LCBuildingGenerator.generate([block],detail:detail).shell!
                let vertices = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                for slot in streetSlots(block,detail) {
                    let base = mesh.groups.first { $0.slot==slot }!
                    base.indices.withUnsafeBytes { bytes in
                        for i in bytes.bindMemory(to:UInt32.self) {
                            let v = vertices[Int(i)]
                            precondition(v[1]<=4 && v[2]==0)
                        }
                    }
                }
                precondition(vertices.contains { $0[1]>4 && $0[2]==0 && $0[5] == -1 })
            }
        }
        for profile: UInt8 in [1,2] {
            let surveyed = try building(.office,.enclosed,profile:profile)
            let blank = try building(.office,.enclosed,profile:profile,blank:true)
            let photo = PhotoElevation(surveyed,run:surveyed.walls[0].runs[0],floors:1..<surveyed.floors)
            for detail in [BuildingDetail.close,.flat,.skyline] {
                let geometry = LCBuildingGenerator.generate([surveyed],detail:detail)
                let facadeSlot = photo.source.slot
                precondition(geometry.shell!.groups.contains { $0.slot==facadeSlot })
                if detail != .skyline {
                    precondition(geometry.upper!.groups.contains { $0.slot==photo.source.slot })
                }
                let blankGeometry = LCBuildingGenerator.generate([blank],detail:detail)
                let blind = blankGeometry.shell!
                let finish = blank.blindWallSlot
                if profile == 1 {
                    precondition((CityMesh.panelStart..<CityMesh.materialCount).contains(finish))
                    precondition(ArchitectureCatalog.shared.panels[finish-CityMesh.panelStart].finish == .metal)
                } else { precondition(finish == CityMesh.brick) }
                precondition(surveyed.storefrontWallSlot == finish)
                let panel = blind.groups.first { $0.slot==finish }!
                let points = blind.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                panel.indices.withUnsafeBytes { bytes in
                    let wall = bytes.bindMemory(to:UInt32.self).map { points[Int($0)] }
                    // One UV unit per metre, including intermediate AO vertices.
                    precondition(wall.allSatisfy { abs($0[6]-$0[0])<0.001 && abs($0[7]+$0[1]-blank.top)<0.001 })
                    precondition(wall.map { $0[6] }.max()==12 && wall.map { $0[6] }.min()==0)
                }
                precondition(!blind.groups.contains { CityMesh.isStorefront($0.slot) || CityMesh.isFittedFacade($0.slot) || CityMesh.isElevation($0.slot) || $0.slot==14 })
            }
        }
        let plan = try building(.stucco,.enclosed)
        let hotel = try building(.modern,.hotel)
        for block in [plan,hotel] {
            checkPlate(block,PhotoElevation(block,run:block.walls[0].runs[0],floors:1..<block.floors))
        }
        let hotelTrade: [UInt8] = [1,2,5,0,0,128,63]+Array("HOTEL".utf8)
        let namedHotel = try building(.historic,.hotel,roof:[1,0,0,0],shops:hotelTrade)
        // Equal hotel fronts used to hit the same width and projection caps.
        // Measure the actual lid, including the two corners against the wall.
        var sizes = Set<SIMD3<Float>>()
        for seed: UInt8 in [1,2,5,6] {
            let block = try building(.historic,.hotel,shops:hotelTrade,seed:seed,row:[3,13,3],width:24)
            let wall = block.walls[0]
            var near: SIMD3<Float>?
            for level in [BuildingDetail.close,.flat] {
                let b = ElevationBuilder(plan:block,wall:wall,detail:level,shell:CityBatch(),
                                         upper:CityBatch(),street:CityBatch(),broken:[:])
                _ = b.storefronts(wall.front!,block.floorBase(1))
                let mesh = b.upper.mesh()!
                let points = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                precondition(mesh.groups.contains { $0.slot==CityMesh.marqueeRoof })
                let art = ShopPrint(block.facade!.shops[0],seed:block.seed,ordinal:0)
                let fascia = mesh.groups.first { $0.slot==CityMesh.hotelFascia }!
                let strip = fascia.indices.withUnsafeBytes { $0.bindMemory(to:UInt32.self).map { points[Int($0)] } }
                let y = Float(art.row*64+4)
                precondition(Set(strip.map { $0[7]*512 }) == [y,y+56])
                precondition(strip.count==18 && !mesh.groups.contains { $0.slot==CityMesh.shopPrint })
                // Each return starts at the same texel as the adjacent end of the front.
                for side: Float in [-1,1] {
                    let end = strip.filter { $0[3]==side }
                    let joint = end.filter { $0[2]<0 }
                    precondition(end.count==6 && joint.count==3)
                    precondition(joint.allSatisfy { $0[6]*512 == (side<0 ? 508 : 4) })
                    precondition(end.allSatisfy { side<0 ? $0[6]*512>=396 : $0[6]*512<=116 })
                }
                let lid = points.filter { $0[4] > 0 }
                let xs = Set(lid.map { $0[0] }), zs = Set(lid.map { $0[2] })
                precondition(lid.count == 4 && xs.count == 2 && zs.count == 2 && zs.contains(0))
                precondition(lid.allSatisfy { $0[4] == 1 && $0[1] == lid[0][1] })
                let base = points.first { $0[4] == -1 }![1]
                let size = SIMD3(xs.max()!-xs.min()!,lid[0][1]-base,-zs.min()!)
                if let near { precondition(near == size) }
                near = size
                sizes.insert(size)
            }
        }
        for axis in 0..<3 { precondition(Set(sizes.map { $0[axis] }).count == 4) }
        let worn = try building(.weathered,.retail,shops:[1,0,5,0,0,128,63]+Array("Books".utf8),row:[3,13,3])
        let bookshop = LCBuildingGenerator.generate([worn],detail:.close).upper!
        precondition(bookshop.groups.first { $0.slot==CityMesh.fadedPrint }?.indices.count == 6*4)
        let towers: [FacadeImage] = ["ivory","blinds","ribbon","dock","buff","limestone","jade","inlay","alabaster","azure","granite","shaft"].map(FacadeImage.named)
        let hotelPhotos = towers + ["cream","claret"].map(FacadeImage.named)
        precondition(Set(hotelPhotos).isDisjoint(with:FacadeImage.choices(CityMesh.apartmentSkyline)))
        var hotels = [RegionalBuilding]()
        for floors in [7,8,24] {
            let photos = floors < 8 ? hotelPhotos : towers
            precondition(FacadeImage.choices(CityMesh.hotelSkyline,floors:floors) == photos)
            let samples = try photos.enumerated().map { index, image in
                let (low, high) = seedMatching(image, skyline:CityMesh.hotelSkyline, floors:floors)
                return try building(index.isMultiple(of:2) ? .modern : .historic,.hotel,
                                    floors:UInt8(floors),seed:low,wear:1,seedHigh:high)
            }
            precondition(samples.map(\.facadeImage) == photos)
            let families: [FacadeFit.Family] = [.rich,.mid,.rich,.rich,.mid,.rich,.rich,.mid,
                                                .rich,.rich,.rich,.photo,.mid,.mid]
            precondition(samples.map { $0.facadeImage.fit.family } == Array(families.prefix(photos.count)))
            for sample in samples {
                precondition(StorefrontPhoto.byTrade["entrance"]!.contains(sample.storefrontPhoto))
            }
            hotels += samples
        }
        let apartmentOptions = FacadeImage.row(CityMesh.apartmentSkyline,floors:2)
        let apartments = try apartmentOptions.map { image in
            let (low, high) = seedMatching(image, skyline:CityMesh.apartmentSkyline, floors:2)
            return try building(.weathered,.apartments,floors:2,seed:low,wear:1,seedHigh:high)
        }
        let apartmentPhotos = apartments.map(\.facadeImage)
        precondition(FacadeImage.choices(CityMesh.apartmentSkyline).starts(with:["gallery","loggia","terrace","balcony","pebble","slate","court"].map(FacadeImage.named)))
        precondition(apartmentPhotos == apartmentOptions)
        let sound = try building(.weathered,.apartments)
        let unclassified = try building(.weathered,.enclosed,wear:1)
        precondition(sound.baseSkyline != CityMesh.apartmentSkyline && unclassified.baseSkyline == sound.baseSkyline)
        for sample in hotels + apartments + [hotel,namedHotel] {
            let full = PhotoElevation(sample,run:sample.walls[0].runs[0],floors:1..<sample.floors)
            for detail in [BuildingDetail.close,.flat] {
                let upper = LCBuildingGenerator.generate([sample],detail:detail).upper!
                precondition(upper.groups.contains { $0.slot==full.source.slot })
                upper.vertices.withUnsafeBytes { bytes in
                    let vertices = bytes.bindMemory(to:SIMD8<Float>.self)
                    precondition(vertices.allSatisfy { $0[1] < sample.floorBase(1) || $0[2] >= 0 },
                                 "Window geometry projects beyond the upper wall")
                }
            }
        }
        let storefronts = StorefrontPhoto.byTrade["entrance"]!.enumerated().map { (RegionalBuilding.Use.hotel,$0.offset,$0.element) } +
            StorefrontPhoto.street.enumerated().map { (RegionalBuilding.Use.retail,$0.offset,$0.element) }
        for (use,index,photo) in storefronts {
            let block = try building(.tenement,use,seed:UInt8(index*2))
            precondition(block.storefrontPhoto == photo)
            for part in [StorefrontPhoto.Part.bay,.glass,.head,.pier,.foot] {
                if part == .head {
                    precondition(photo.uv(part,span:[0.05,0.05]) == nil)
                    continue
                }
                let (size,start) = photo.uv(part,span:[0.05,0.05])!
                precondition(size.x<0 && size.y>0 && start.x<=1 && start.y>=0)
                precondition(start.x+size.x>=0 && start.y+size.y<=1)
                if part == .bay {
                    precondition(size == [-1,1] && start == [1,0])
                    precondition(photo.repeats(width:8*photo.sourceAspect,height:4)==2)
                    precondition(photo.repeats(width:1,height:4)==1)
                }
                if part == .glass {
                    for span: Vec in [[1,2],[4,2]] {
                        let (uv,origin) = photo.uv(.glass,span:span)!
                        let sheet = photo.size
                        let crop = abs(uv*sheet)
                        precondition(abs(crop.x/crop.y*photo.pixelAspect-span.x/span.y)<0.001)
                        let full = photo.glass
                        let center = Vec(full.x+full.z,full.y+full.w)/(2*sheet)
                        let fullUV = photo.uv(.glass,span:[photo.pixelAspect*(full.z-full.x),full.w-full.y])!
                        let packedCenter = fullUV.origin+fullUV.size/2
                        precondition(length(origin+uv/2-packedCenter)<0.0001)
                        precondition(length(packedCenter-center)<0.0001)
                    }
                } else if part != .bay {
                    let sheet = photo.size
                    let span: Vec = part == .pier ? [0.35,2] : [3.45,1]
                    if let uv = photo.uv(part,span:span) {
                        let density = uv.size*sheet/span
                        precondition(abs(density.x+density.y)<0.001 && density.y>=32)
                    }
                }
            }
            for level in [BuildingDetail.close,.flat,.skyline] {
                let shell = LCBuildingGenerator.generate([block],detail:level).shell!
                let slots = shell.groups.map(\.slot).filter { CityMesh.isStorefront($0) || $0==block.storefrontWallSlot }
                precondition(Set(slots) == streetSlots(block,level), "\(photo.name) \(level) \(slots) expected \(streetSlots(block,level))")
                if level == .skyline {
                    let run = block.storefrontRun(width:12,height:4)
                    let base = shell.groups.filter { slots.contains($0.slot) }
                    let bytes = base.reduce(0) { $0+$1.indices.count }
                    var quads = 1, x: Float = 0
                    for bay in run {
                        let w = min(bay.width,12-x)
                        guard w>0.02 else { break }
                        let fraction = bay.photo.fasciaFraction
                        if 4*(1-fraction)>0.02 { quads += 1 }
                        if 4*fraction>0.02 { quads += 1 }
                        x += w
                    }
                    if 12-x>0.02 { quads += 1 }
                    precondition(bytes == quads*6*MemoryLayout<UInt32>.stride)
                    precondition(run.first?.photo == photo)
                }
            }
        }
        for seed: UInt8 in [2,4] {
            let block = try building(.office,.retail,seed:seed,row:[3,3,13,3,3])
            let projection = block.walls[0].shopProjection(block)
            precondition((0.36...0.84).contains(projection))
            for level in [BuildingDetail.close,.flat,.skyline] {
                let mesh = LCBuildingGenerator.generate([block],detail:level).shell!
                let points = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                for normal: Float in [-1,1] {
                    precondition(points.contains { $0[2] == -projection && $0[3] == normal && $0[1]==4 })
                }
                precondition(points.contains { $0[2] == -projection && $0[4] == 1 && $0[1]==4 })
            }
            let run = block.storefrontRun(width:48,height:4)
            precondition(run.count>3)
            var placed: Float = 0
            for (i,bay) in run.enumerated() {
                let natural = 4*bay.photo.sourceAspect
                precondition(bay.width<=natural+0.001)
                if i+1<run.count { precondition(abs(bay.width-natural)<0.001) }
                else { precondition(bay.width>natural*0.5-0.001) }
                placed += bay.width
                if i>0 { precondition(bay.photo != run[i-1].photo) }
            }
            precondition(placed<=48.001)
            let gap = 48-placed
            if gap>0.02 {
                let next = 4*block.storefrontPhoto(at:run.count).sourceAspect
                precondition(gap<next/2+0.001)
            }
            for level in [BuildingDetail.close,.flat] {
                let mesh = LCBuildingGenerator.generate([block],detail:level)
                let displays = mesh.street!.groups.filter { CityMesh.isStorefront($0.slot) }
                let expected = block.walls[0].front!.openings.indices.map { block.storefrontPhoto(at:$0).slot }
                precondition(Set(displays.map(\.slot)) == Set(expected))
                let upper = mesh.upper!
                precondition(!upper.groups.contains { $0.slot==CityMesh.letters })
                let points = upper.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                let art = ShopPrint(nil,seed:block.seed,ordinal:0)
                precondition(art.collection == .merchants && art != ShopPrint(nil,seed:block.seed,ordinal:1))
                let prints = upper.groups.first { $0.slot==CityMesh.shopPrint }!
                let ids = prints.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                let board = ids.map { points[Int($0)] }.filter { $0[5] < -0.99 }
                let (size,origin) = art.uv()
                precondition(board.count==6 && board.allSatisfy { abs($0[2]+projection+0.28)<0.001 })
                precondition(board.map { $0[6] }.min()==origin.x+size.x && board.map { $0[6] }.max()==origin.x)
                precondition(board.map { $0[7] }.min()==origin.y && board.map { $0[7] }.max()==origin.y+size.y)
                precondition(ids.count==6 && !upper.groups.contains { $0.slot==CityMesh.marqueeRoof })
                precondition(points.contains { $0[2] == board[0][2] && $0[4] == -1 })
                precondition(points.contains { $0[2] == board[0][2] && abs($0[3])>0.5 })
            }
        }
        // Five 2.4 m tenants have room for projecting plaques only.
        var tenants: [UInt8] = [5]
        for i in 1...5 {
            tenants += [0,0]
            withUnsafeBytes(of:Float(i)/5) { tenants.append(contentsOf:$0) }
        }
        let narrow = try building(.historic,.retail,shops:tenants,row:[3,3,3,3,3])
        for detail in [BuildingDetail.close,.flat] {
            let upper = LCBuildingGenerator.generate([narrow],detail:detail).upper!
            let points = upper.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
            let prints = upper.groups.first { $0.slot==CityMesh.shopPrint }!
            let ids = prints.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
            precondition(ids.count==5*6 && ids.allSatisfy { points[Int($0)][2] < -0.2 })
            precondition(points.contains { $0[2] < -0.2 && $0[4] == -1 })
            precondition(points.contains { $0[2] < -0.2 && abs($0[3]) == 1 })
        }
        let service = try building(.office,.enclosed,row:[3,30,3])
        precondition(service.walls[0].shopProjection(service)==0)
        precondition(LCBuildingGenerator.generate([service],detail:.flat).upper?.groups.contains {
            $0.slot==CityMesh.guardCap
        } != true)
        for layout: UInt8 in [1,2] {
            let block = try building(.tenement,.retail,opening:layout,openingWidth:layout == 1 ? 4 : 2)
            let front = block.walls[0].front!
            let glass = WindowBay.front(front.openings[0],front.lintel).rect
            for level in [BuildingDetail.close,.flat] {
                let mesh = LCBuildingGenerator.generate([block],detail:level)
                let shell = mesh.shell!
                let canopy = mesh.upper!.groups.map(\.slot)
                precondition(!canopy.contains(CityMesh.marqueeRoof))
                precondition(canopy.contains(CityMesh.shopPrint) == (layout == 1))
                precondition(!shell.groups.contains { $0.slot == 5 }, "Transom surround uses opaque door glass")
                let vertices = shell.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                var area: Float = 0
                for group in shell.groups where CityMesh.isStorefront(group.slot) || group.slot == block.storefrontWallSlot {
                    let ids = group.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
                    for i in stride(from:0,to:ids.count,by:3) {
                        let a = vertices[Int(ids[i])], b = vertices[Int(ids[i+1])], c = vertices[Int(ids[i+2])]
                        let ab = b-a, ac = c-a
                        area += abs(ab[0]*ac[1]-ab[1]*ac[0])/2
                    }
                }
                precondition(abs(area+glass.width*glass.height-12*5)<0.001)
            }
        }
        let oldCafe = try building(.historic,.retail,shops:[1,1,0,0,0,128,63])
        let historicShop = try building(.historic,.retail)
        for style in [RegionalBuilding.Style.office,.modern] {
            let entrance = try building(style,.enclosed,opening:13)
            for detail in [BuildingDetail.close,.flat] {
                let mesh = LCBuildingGenerator.generate([entrance],detail:detail)
                precondition(!mesh.upper!.groups.contains { $0.slot == CityMesh.ochreAwning })
            }
        }
        func checkFacade(_ example: RegionalBuilding,_ image: FacadeImage) {
            precondition(example.facadeImage == image)
            precondition(CityMesh.isFittedFacade(image.wallSlot) && CityMesh.isFittedWindow(image.windowSlot))
            let front = PhotoElevation(example,run:example.walls[0].runs[0],floors:1..<example.floors)
            checkPlate(example,front)
        }
        var used = Set<FacadeImage>()
        for style in [RegionalBuilding.Style.tenement,.stucco,.office,.factory,.weathered,.modern,.villa,.historic] {
            let options = FacadeImage.row(12+style.rawValue,floors:2)
            precondition(Set(options).count == options.count && options.count>=3)
            for image in options {
                let fit = image.fit
                precondition(fit.left>=0.03 && fit.left<fit.right && fit.head>0 && fit.head<fit.sill && fit.sill<1)
                let (low, high) = seedMatching(image, skyline:12+style.rawValue, floors:2)
                let sample = try building(style,.enclosed,seed:low,seedHigh:high)
                precondition(fit.columns>=2 && fit.rows>=4)
                checkFacade(sample,image)
                used.insert(image)
            }
        }
        for sample in hotels + apartments {
            checkFacade(sample,sample.facadeImage)
            used.insert(sample.facadeImage)
        }
        precondition(used == Set(FacadeImage.allCases))
        precondition(historicShop.baseSkyline == CityMesh.historicBrickSkyline)
        precondition(oldCafe.baseSkyline == historicShop.baseSkyline)
        precondition(namedHotel.baseSkyline == CityMesh.hotelSkyline)
        checkFacade(historicShop,historicShop.facadeImage)
        checkFacade(oldCafe,oldCafe.facadeImage)
        checkFacade(namedHotel,namedHotel.facadeImage)
        // Centroids one parcel apart share the low bits of the spatial seed.
        // Twelve of those used to select a single facade.
        let block = (0..<12).map { parcel -> FacadeImage in
            let x = 400+parcel*22, z = 180
            let seed = ((x*32 &* 73856093) ^ (z*32 &* 19349663)) & 0x7fffffff
            let options = FacadeImage.row(12+RegionalBuilding.Style.stucco.rawValue,floors:6)
            return options[Int(FacadeImage.mix(seed) % UInt32(options.count))]
        }
        precondition(Set(block).count >= 5, "A straight block still wears one facade")
        let brickHouse = try building(.tenement,.enclosed,profile:2)
        precondition(brickHouse.blindWallSlot == CityMesh.brick)
        precondition(namedHotel.roofDetails?.finish == .zinc)
        precondition(namedHotel.facade?.shops.first?.kind == .hotel && oldCafe.facade?.shops.first?.kind == .dining)
        precondition(namedHotel.facadeImage != oldCafe.facadeImage)
        for detail in [BuildingDetail.close,.flat] {
            let smallHotel = LCBuildingGenerator.generate([namedHotel],detail:detail).upper!
            precondition(smallHotel.groups.contains { $0.slot==CityMesh.blueAwning })
            precondition(!smallHotel.groups.contains { $0.slot==CityMesh.marqueeRoof })
            let masonry = LCBuildingGenerator.generate([brickHouse],detail:detail).shell!
            let slots = masonry.groups.map(\.slot).filter { CityMesh.isStorefront($0) || $0==brickHouse.storefrontWallSlot }
            precondition(Set(slots) == streetSlots(brickHouse,detail))
        }
        for trade in ["Pharmacy","Books","Video"] {
            let photos = StorefrontPhoto.byTrade[trade.lowercased()]!
            precondition(photos.count>=2)
            for i in photos.indices {
                let tenant: [UInt8] = [1,0,UInt8(trade.utf8.count),0,0,128,63]+Array(trade.utf8)
                let shop = try building(.tenement,.retail,shops:tenant,seed:UInt8(i*2))
                let photo = photos[i]
                precondition(shop.storefrontPhoto(at:0,trade:trade)==photo)
                for detail in [BuildingDetail.close,.flat,.skyline] {
                    let model = LCBuildingGenerator.generate([shop],detail:detail)
                    let mesh = detail == .skyline ? model.shell! : model.street!
                    precondition(mesh.groups.contains { $0.slot==photo.slot })
                }
            }
        }
        let namedCafe = try building(.historic,.retail,shops:[1,1,4,0,0,128,63]+Array("CAFE".utf8))
        let cafePhoto = namedCafe.storefrontPhoto(at:0,trade:"Cafe")
        let front = namedCafe.walls[0].front!
        let opening = WindowBay.front(front.openings[0],front.lintel).rect
        let (crop,origin) = cafePhoto.uv(.glass,span:[opening.width,opening.height])!
        for detail in [BuildingDetail.close,.flat] {
            let model = LCBuildingGenerator.generate([namedCafe],detail:detail)
            let panes = model.street!.groups.filter { $0.slot==cafePhoto.slot }
            precondition(panes.count==1 && panes[0].indices.count==6*4)
            let colors = model.street!.colors.withUnsafeBytes { Array($0.bindMemory(to:SIMD4<Float>.self)) }
            let vertices = model.street!.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
            panes[0].indices.withUnsafeBytes { bytes in
                for index in bytes.bindMemory(to:UInt32.self) {
                    let light = colors[Int(index)]
                    let vertex = vertices[Int(index)]
                    let expected = origin+Vec((vertex[0]-opening.l)/opening.width,(opening.t-vertex[1])/opening.height)*crop
                    precondition(light.x==light.y && light.x==light.z && (0...1).contains(light.x))
                    precondition(length(Vec(vertex[6],vertex[7])-expected)<0.0001)
                }
            }
            let lobby = LCBuildingGenerator.generate([namedHotel],detail:detail)
            precondition(lobby.street!.groups.contains { $0.slot==namedHotel.storefrontPhoto.slot })
            let unnamedLobby = try building(.modern,.hotel,opening:13)
            let entrance = LCBuildingGenerator.generate([unnamedLobby],detail:detail)
            precondition(entrance.street!.groups.contains { $0.slot==unnamedLobby.storefrontPhoto.slot })
            for layout: UInt8 in [30,32] {
                let factory = try building(.factory,.enclosed,opening:layout)
                let mesh = LCBuildingGenerator.generate([factory],detail:detail).shell!
                let door = factory.walls[0].front!.openings[0]
                let photos = layout == 30 ? StreetBay.services : StreetBay.shutters
                let photo = photos[(factory.seed >> 1)%photos.count]
                let group = mesh.groups.first { $0.slot==photo.slot }!
                let parts = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                precondition(group.indices.withUnsafeBytes { ids in
                    ids.bindMemory(to:UInt32.self).contains { i in
                        let point = parts[Int(i)]
                        let uv = Vec(point[6],point[7])
                        return point[0]==door.left && point[1]==door.sill &&
                            length(uv-(photo.origin+Vec(0,photo.size.y)))<0.0001
                    }
                })
            }
            let signs = model.upper!.groups.first { $0.slot==CityMesh.shopPrint }!
            let signVertices = model.upper!.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
            let ids = signs.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
            let board = ids.map { signVertices[Int($0)] }
            precondition(board.count==6 && board.first![6]>board.last![6])
            let height = board.map { $0[1] }.max()! - board.map { $0[1] }.min()!
            let width = board.map { $0[0] }.max()! - board.map { $0[0] }.min()!
            precondition(abs(board[0][2]+0.28)<0.001 && abs(width/height-312/56.0)<0.01)
            let nose = signVertices.filter { $0[2] == board[0][2] }
            precondition(nose.contains { $0[4] == -1 } && nose.contains { $0[4] == 1 })
            let cafe = namedCafe.facade!.shops[0]
            let art = ShopPrint(cafe,seed:namedCafe.seed,ordinal:0)
            precondition(art.collection == .counters && [0,1,2,3,4,5,6,7,14].contains(art.row))
            precondition(art != ShopPrint(cafe,seed:namedCafe.seed,ordinal:1))
            for v in board {
                let (size,origin) = art.uv()
                precondition((origin.x+size.x...origin.x).contains(v[6]))
                precondition((origin.y...origin.y+size.y).contains(v[7]))
            }
            for trade in ["Cinema","Theatre"] {
                let tenant: [UInt8] = [1,4,UInt8(trade.utf8.count),0,0,128,63]+Array(trade.utf8)
                let venue = try building(.historic,.retail,shops:tenant,row:[3,13,3])
                let mesh = LCBuildingGenerator.generate([venue],detail:detail).upper!
                let points = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                func vertices(_ slot: Int) -> [SIMD8<Float>] {
                    let group = mesh.groups.first { $0.slot==slot }!
                    return group.indices.withUnsafeBytes { $0.bindMemory(to:UInt32.self).map { points[Int($0)] } }
                }
                let faces = vertices(CityMesh.cinemaPrint)
                let front = faces.filter { $0[5] < -0.99 }
                precondition(faces.count==18 && front.count==6)
                let row = Int(FacadeImage.mix(venue.seed)>>8)%4
                let y = Float(row*64+4)
                precondition(Set(faces.map { $0[7]*512 }) == [y,y+56])
                precondition(faces.allSatisfy { (4...508).contains($0[6]*512) })
                let lid = vertices(CityMesh.marqueeRoof).filter { $0[4] == 1 }
                precondition(lid.count==6 && lid.map { $0[6] }.max()!>10 && lid.map { $0[7] }.max()!>2)
                precondition(vertices(CityMesh.blackAwning).contains { $0[4] == -1 && $0[2]==front[0][2] })
            }
            let home = LCBuildingGenerator.generate([brickHouse],detail:detail)
            precondition(home.street!.groups.contains { $0.slot==brickHouse.storefrontPhoto.slot })
            precondition(home.upper?.groups.contains { $0.slot==CityMesh.guardCap } != true)
        }
        let distant = LCBuildingGenerator.generate([namedCafe],detail:.skyline)
        precondition(distant.street == nil)
        precondition(distant.upper!.groups.contains { $0.slot==CityMesh.shopPrint })
        precondition(distant.shell!.groups.contains { $0.slot==cafePhoto.slot })
        let skyline = LCBuildingGenerator.generate([brickHouse],detail:.skyline).shell!
        precondition(skyline.groups.contains { CityMesh.isElevation($0.slot) })
        for level in [BuildingDetail.close,.flat,.skyline] {
            let mesh = LCBuildingGenerator.generate([plan],detail:level).shell!
            let v = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
            let colors = mesh.colors.withUnsafeBytes { Array($0.bindMemory(to:SIMD4<Float>.self)) }
            let ids = mesh.groups.filter {
                CityMesh.isStorefront($0.slot) || CityMesh.isElevation($0.slot) || $0.slot==plan.storefrontWallSlot
            }.flatMap {
                $0.indices.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
            }
            for i in ids {
                let c = colors[Int(i)]
                precondition(c.x==c.y && c.y==c.z && c.w==1)
            }
            // In the facade plane, use CityTriangle to interpolate visibility as height.
            func sample(_ i: Int) -> SIMD3<Float> {
                let j = Int(ids[i])
                return [v[8*j],colors[j].x,v[8*j+1]]
            }
            func light(_ x: Float,_ y: Float) -> Float {
                for i in stride(from:0,to:ids.count,by:3) {
                    let tri = CityTriangle(a:sample(i),b:sample(i+1),c:sample(i+2))
                    if let value = tri.height(at:[x,y]) { return value }
                }
                preconditionFailure("Missing wall at \(x), \(y)")
            }
            if level == .close {
                precondition(light(3,7.8)>0.95, "Removed cornice still shades the wall")
                precondition(light(3,3.9)>0.95 && light(9,3.9)>0.95, "Removed balconies still shade the wall")
                precondition(light(9,0.05)<0.75 && light(9,0.85)>0.95, "Lost pavement contact")
            } else {
                precondition(light(3,7.8)>0.95 && light(3,3.9)>0.95, "Absent ledges still shade the wall")
            }
        }
    }

    private static func checkStreetBays() {
        let shops = StorefrontPhoto.street.map(\.slot)
        let doors = StreetBay.shutters + StreetBay.services
        let slots = shops + doors.map(\.slot)
        precondition(slots.sorted() == Array(CityMesh.bayStart..<CityMesh.panelStart))
        for door in doors {
            let bay = ArchitectureCatalog.shared.bays[door.slot-CityMesh.bayStart]
            let box = bay.opening ?? [0,0,bay.size.x,bay.size.y]
            for uv in [door.origin,door.origin+door.size] {
                let p = uv*bay.size
                precondition(p.x>box.x && p.x<box.z && p.y>box.y && p.y<box.w)
            }
        }
        precondition(!shops.isEmpty && !StreetBay.shutters.isEmpty && !StreetBay.services.isEmpty)
    }

    private static func checkMarquees() throws {
        let path = LCBuildingResources.directory.deletingLastPathComponent().appendingPathComponent("facades")
        var depths = Set<Float>()
        for photo in LCPhotoRecord.records(in:path.path) where photo.hasFeatureKind(.marquee) {
            for row in 0..<Int(photo.rows) {
                let plate = photo.plate(in:.init(l:0,r:8,b:0,t:4),slot:0,row:row)
                let marks = (0..<photo.featureCount).map { photo.feature(at:$0) }.filter {
                    $0.kind==LCFeatureKind.marquee.rawValue && Int((1-($0.v0+$0.v1)/2)*Float(photo.rows))==row
                }
                precondition(plate.signs.map(\.depth) == marks.map(\.depth))
                depths.formUnion(marks.map(\.depth))
            }
        }
        precondition(depths.count>=2)
        for example in MarqueeFixture.allCases {
            for mirrored in (example == .deli ? [false,true] : [false]) {
                let plan = try example.plan(mirrored:mirrored)
                let wall = plan.walls[0]
                var nose: Float?
                var triangles = [Int]()
                for level in [BuildingDetail.close,.flat,.skyline] {
                    let b = ElevationBuilder(plan:plan,wall:wall,detail:level,shell:CityBatch(),
                                             upper:CityBatch(),street:CityBatch(),broken:[:],
                                             projection:wall.shopProjection(plan))
                    _ = b.storefronts(wall.front!,plan.floorBase(1))
                    let mesh = b.upper.mesh()!
                    let points = mesh.vertices.withUnsafeBytes { Array($0.bindMemory(to:SIMD8<Float>.self)) }
                    func vertices(_ slot: Int) -> [SIMD8<Float>] {
                        let group = mesh.groups.first { $0.slot==slot }!
                        return group.indices.withUnsafeBytes { $0.bindMemory(to:UInt32.self).map { points[Int($0)] } }
                    }
                    triangles.append(mesh.groups.reduce(0) { $0+$1.indices.count/12 })
                    let front = points.map { $0[2] }.min()!
                    if let nose { precondition(abs(nose-front)<0.02) }
                    nose = front
                    for group in mesh.groups {
                        let v = vertices(group.slot)
                        for i in stride(from:0,to:v.count,by:3) {
                            func p(_ index: Int) -> SIMD3<Float> {
                                let x = v[i+index]
                                return [x[0],x[1],x[2]]
                            }
                            let n = SIMD3(v[i][3],v[i][4],v[i][5])
                            precondition(simd_dot(simd_cross(p(1)-p(0),p(2)-p(0)),n)>0)
                        }
                    }
                    switch example {
                    case .cinema,.theatre:
                        let faces = vertices(CityMesh.cinemaPrint)
                        let rounded = example == .theatre
                        let panels = rounded ? 6 : 3
                        precondition(front < -2 && faces.count==panels*6)
                        precondition(Set(faces.map { $0[3] }).count==panels)
                        let row = Int(FacadeImage.mix(plan.seed)>>8)%4 + (rounded ? 4 : 0)
                        let y = Float(row*64+4)
                        precondition(Set(faces.map { $0[7]*512 }) == [y,y+56])
                        precondition(faces[0][6]*512 == 508 && abs(faces.last![6]*512-4)<0.001)
                        for i in stride(from:6,to:faces.count,by:6) {
                            precondition(abs(faces[i-1][6]-faces[i][6])<0.0001)
                        }
                    case .deli:
                        let faces = vertices(CityMesh.cornerFascia)
                        precondition(faces.count==36 && Set(faces.map { $0[7] }).count==2)
                        let flank: Float = mirrored ? -1 : 1
                        precondition(faces.contains { $0[3] == flank } && faces.contains { $0[5] == -1 })
                        // Each street reads the same print right to left in wall space.
                        for i in 0..<18 {
                            precondition(faces[i][6] == faces[i+18][6])
                        }
                        for i in [6,12,24,30] {
                            precondition(abs(faces[i-1][6]-faces[i][6])<0.0001)
                        }
                        precondition(faces[6][6]-faces[11][6]>0.12)
                    case .hotel:
                        let face = vertices(CityMesh.hotelFascia).filter { $0[5] == -1 }
                        precondition(front < -3 && face.count==6 && Set(face.map { $0[6]*512 }) == [4,508])
                        precondition(!mesh.groups.contains { $0.slot==CityMesh.ochreAwning || $0.slot==CityMesh.shopPrint })
                        if level == .close { precondition(vertices(CityMesh.deckLight).count>=24) }
                    case .market:
                        let depth = -front-wall.shopProjection(plan)
                        let face = vertices(CityMesh.fadedPrint)
                        precondition((0.3...0.5).contains(depth) && face.count==6)
                        precondition(Set(face.map { $0[6] }).count==2 && Set(face.map { $0[7] }).count==2)
                        precondition(!vertices(CityMesh.blackAwning).contains { $0[5] == -1 })
                    }
                }
                switch example {
                case .hotel: precondition(triangles[0]>10 && triangles.suffix(2)==[10,10])
                case .market: precondition(triangles == [22,22,10])
                case .cinema: precondition(triangles == [16,10,10])
                case .theatre: precondition(triangles == [34,22,22])
                case .deli: precondition(triangles == [22,22,22])
                }
            }
        }
    }

    static func checkGeometry() throws {
        precondition(RegionalBuilding.Use(rawValue:5) == nil)
        precondition(RegionalBuilding.Use(rawValue:6) == .hotel)
        try checkWallContacts()
        checkStreetBays()
        try checkStreetPrints()
        try checkMarquees()
        // The same distance either side of a turn must not churn geometry.
        let approach: [Float] = [250,140,60,48,60,95,170,210]
        var level = BuildingDetail.skyline
        let levels = approach.map { d in
            level = level.level(distance:d)
            return level
        }
        precondition(levels == [.skyline,.flat,.flat,.close,.close,.flat,.flat,.skyline])
        print("PASS: wall contacts, street bays, storefronts and detail transitions.")
    }

    static func check() throws {
        let map = CityMap.shared
        let world = try World(content:HarborData.missions())
        precondition(world.layout.city == .smena && map.elevatedRail != nil)
        precondition(world.clear(world.player.position,radius:0.38))
        precondition(!world.npcs.isEmpty && !world.cars.isEmpty && map.routes.parked.count>100)
        precondition(!map.routes.signals.isEmpty && !map.routes.crossings.isEmpty)
        for key in [44,55,56] {
            let ground = try map.archive.mesh(key,.base)
            precondition(ground != nil)
            let plans = try map.architecture.plans(key).filter { !$0.use.open }
            precondition(!plans.isEmpty && plans.allSatisfy { !$0.roof.isEmpty && $0.roof.count%3==0 })
            _ = checkShopShutters(plans)
            let sample = Array(plans.prefix(12))
            let close = LCBuildingGenerator.generate(sample,detail:.close)
            let flat = LCBuildingGenerator.generate(sample,detail:.flat)
            let skyline = LCBuildingGenerator.generate(sample,detail:.skyline)
            precondition(skyline.street == nil)
            for mesh in [close.shell,flat.shell,skyline.shell] {
                precondition(mesh!.groups.allSatisfy { (0..<CityMesh.materialCount).contains($0.slot) })
            }
            func fronts(_ mesh: CityMesh?) -> Set<Int> {
                Set(mesh!.groups.map(\.slot).filter(CityMesh.isElevation))
            }
            precondition(!fronts(flat.upper).isEmpty && fronts(flat.upper)==fronts(close.upper))
            precondition(fronts(close.shell)==fronts(flat.shell) && fronts(flat.shell)==fronts(skyline.shell))
            precondition(fronts(flat.upper).isSubset(of:fronts(flat.shell)))
            precondition(flat.upper!.groups.reduce(0) { $0+$1.indices.count } <
                         close.upper!.groups.reduce(0) { $0+$1.indices.count })
        }
        try InteriorTests.check()
        try PlacementTests.check()
        print("PASS: generated buildings, glazing and three levels of detail.")
    }
}
