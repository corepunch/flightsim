import SceneKit
import simd

extension CityMesh {
    static func sources(_ stream: Data) -> [SCNGeometrySource] {
        func source(_ semantic: SCNGeometrySource.Semantic,_ offset: Int,_ n: Int) -> SCNGeometrySource {
            SCNGeometrySource(data:stream,semantic:semantic,vectorCount:stream.count/stride,
                usesFloatComponents:true,componentsPerVector:n,bytesPerComponent:4,dataOffset:offset,dataStride:stride)
        }
        return [source(.vertex,0,3),source(.normal,12,3),source(.texcoord,24,2)]
    }

    static func element(_ indices: Data) -> SCNGeometryElement {
        SCNGeometryElement(data:indices,primitiveType:.triangles,primitiveCount:indices.count/12,bytesPerIndex:4)
    }

    func node(_ palette: [SCNMaterial]) -> SCNNode {
        let ambient = SCNGeometrySource(data:colors,semantic:.color,vectorCount:colors.count/16,
            usesFloatComponents:true,componentsPerVector:4,bytesPerComponent:4,dataOffset:0,dataStride:16)
        let geometry = SCNGeometry(sources:Self.sources(vertices)+[ambient],elements:groups.map { Self.element($0.indices) })
        geometry.materials = groups.map { palette[$0.slot] }
        return SCNNode(geometry:geometry)
    }
}

/// Batch heads with identical timing and reuse the survey sign geometry.
/// Override the decorative shader clock only on simulation-controlled lights.
final class SignalDisplay {
    private struct Bank {
        let cycle: SignalCycle
        let stage: Int
        let lamps: [(SignalCycle.Aspect,SCNMaterial,UInt32)]
        var shown: SignalCycle.Aspect?
    }
    private var banks = [Bank]()

    init(city: CityMap, palette: [SCNMaterial], parent: SCNNode) {
        for junction in city.routes.signals {
            for (stage,heads) in Dictionary(grouping:junction.heads,by:{ $0.stage }) {
                let batch = CityBatch()
                for head in heads {
                    let face = RoadFace(signal:head)
                    let base = SIMD3<Float>(head.point.x,city.bed(head.point),head.point.y)
                    let level: Float = stage < 0 ? 2.15 : 3.25
                    let center = base + SIMD3<Float>(0,level,0)
                    batch.member(base-[0,0.12,0],center,0.065,11)
                    batch.member(center,center+face.normal*0.18,0.055,11)
                    face.draw(batch,center+face.normal*0.25)
                }
                var colors = palette
                let lenses: [(Int,SignalCycle.Aspect,UInt32)] = stage < 0
                    ? [(CityMesh.hand,.red,0xFF2519),(CityMesh.walk,.walk,0x36FF92)]
                    : [(42,.red,0xFF2519),(43,.amber,0xFF9010),(44,.green,0x00FF79)]
                let lamps = lenses.map { slot,aspect,rgb in
                    let lens = material(0x343A3F,flat:true)
                    colors[slot] = lens
                    return (aspect,lens,rgb)
                }
                banks.append(Bank(cycle:junction.cycle,stage:stage,lamps:lamps))
                if let mesh = batch.mesh() { parent.addChildNode(mesh.node(colors)) }
            }
        }
        update(time:0)
    }

    func update(time: Float) {
        for i in banks.indices {
            let aspect = banks[i].cycle.aspect(stage:banks[i].stage,at:time)
            guard banks[i].shown != aspect else { continue }
            banks[i].shown = aspect
            for (state,lens,color) in banks[i].lamps {
                lens.diffuse.contents = paint(state == aspect ? color : 0x343A3F)
                lens.emission.contents = paint(state == aspect ? color : 0x000000)
            }
        }
    }
}

/// Terrain and street fixtures stream by cell. Each house chooses its own
/// detail by distance to the closest point of its three-dimensional bounds.
final class CityMapRenderer {
    private let archive = CityMap.shared.archive
    private let buildings = CityMap.shared.architecture
    private let streets = StreetStream()
    private var loaded = [Int:SCNNode]()
    private let housing = HousingStream()
    private var fragments: SCNNode?
    private var impacts = [WindowDamage.Hit]()
    private var seen = 0
    var buildingsReady: Bool { housing.ready }
    private var close = [Int:SCNNode]()
    private var last: SIMD2<Int>?
    let vehicleOcclusion = VehicleOcclusion()
    let palette: [SCNMaterial]
    private let streetPalette: [SCNMaterial]
    private let buildingPalette: [SCNMaterial]
    private var props = [Int:[Int]]()
    private var kit = [String:SCNGeometry]()
    let root = SCNNode()
    let signals: SignalDisplay

    init(earth: SCNMaterial) {
        var materials = CityMaterials.palette(earth:earth)
        buildingPalette = BuildingLight.palette(materials,city:CityMap.shared)
        palette = materials
        vehicleOcclusion.bind(to:&materials)
        streetPalette = materials
        signals = SignalDisplay(city:CityMap.shared,palette:materials,parent:root)
        for (i,p) in CityMap.shared.fixtures.enumerated() {
            let c = archive.cell(p.center)
            props[archive.grid.key(c.x,c.y),default:[]].append(i)
        }
    }

    private func prop(_ name: String) -> SCNGeometry {
        if let model = kit[name] { return model }
        let mesh = StreetPropRenderer.Mesh(name)
        if let far = mesh.far {
            mesh.near.levelsOfDetail = [SCNLevelOfDetail(geometry:far,worldSpaceDistance:22)]
        }
        kit[name] = mesh.near
        return mesh.near
    }

    private func fixtures(_ key: Int,_ parent: SCNNode) throws {
        func place(_ p: CityMap.Fixture,_ model: SCNGeometry) {
            let node = SCNNode(geometry:model)
            node.simdPosition = p.position
            node.simdEulerAngles.y = p.yaw
            node.simdScale = SIMD3(repeating:p.scale)
            parent.addChildNode(node)
        }
        let furniture = CityBatch()
        for i in props[key] ?? [] {
            let p = CityMap.shared.fixtures[i]
            switch p.kind {
            case .post: continue
            case .bollard: furniture.member(p.position,p.position+[0,0.9,0],0.1*p.scale,7,capped:true)
            case .shelter: furniture.transitShelter(p)
            case .bench where p.seat != nil: furniture.streetBench(p)
            case .tree: place(p,BlockPlantRenderer.streetTree(p.treeModel))
            case .palm: place(p,BlockPlantRenderer.streetTree(i%3+3))
            case .lamp: place(p,prop(p.lamp.prefab))
            default: place(p,prop(String(describing:p.kind)))
            }
        }
        if let mesh = furniture.mesh() { parent.addChildNode(mesh.node(palette)) }
        for lamp in try archive.streetlights(key) { place(lamp,prop(lamp.lamp.prefab)) }
    }

    func updateGlass(_ damage: WindowDamage,time: Float) {
        if seen<damage.hits.count {
            let newHits = damage.hits[seen...]
            impacts.append(contentsOf:newHits)
            housing.invalidate(Set(newHits.map(\.cell)),damage.cells)
            seen = damage.hits.count
        }
        guard !impacts.isEmpty else { return }
        fragments?.removeFromParentNode()
        impacts.removeAll { time-$0.time>=0.9 }
        let batch = CityBatch()
        for hit in impacts { hit.debris(batch,age:time-hit.time) }
        fragments = batch.mesh()?.node(palette)
        if let fragments {
            fragments.castsShadow = false
            root.addChildNode(fragments)
        }
    }

    func update(_ eye: SIMD3<Float>) {
        defer { housing.update(eye,buildingPalette) }
        let center = archive.cell([eye.x,eye.z])
        guard center != last else { return }
        last = center
        var visible = Set<Int>(), detailed = Set<Int>()
        for x in center.x-7...center.x+7 where (0..<archive.grid.columns).contains(x) {
            for z in center.y-7...center.y+7 where (0..<archive.grid.rows).contains(z) {
                let delta = SIMD2<Float>(Float(x-center.x),Float(z-center.y))
                let key = archive.grid.key(x,z)
                let radius = simd_length_squared(delta)
                if radius>43 {
                    if simd_length_squared(simd_max(.zero,simd_abs(delta)-1))<=43 { streets.prepare(key,.base) }
                    continue
                }
                visible.insert(key)
                do {
                    if loaded[key] == nil {
                        guard let ground = try streets.take(key,.base) else { throw CocoaError(.fileReadCorruptFile) }
                        let node = ground.node(streetPalette)
                        node.name = "CityMap:terrain"
                        node.castsShadow = false
                        if let bridges = CityMap.shared.bridgeGeometry(key) {
                            let spans = bridges.node(streetPalette)
                            spans.name = "CityMap:bridges"
                            node.addChildNode(spans)
                        }
                        try housing.load(key,plans:buildings.plans(key),parent:node,palette:buildingPalette,eye:eye)
                        root.addChildNode(node)
                        loaded[key] = node
                    }
                    if radius>8 {
                        if simd_length_squared(simd_max(.zero,simd_abs(delta)-1))<=8 { streets.prepare(key,.detail) }
                        continue
                    }
                    detailed.insert(key)
                    if close[key] == nil {
                        let node = SCNNode()
                        if let controls = try streets.take(key,.detail) {
                            node.addChildNode(controls.node(streetPalette))
                        }
                        try fixtures(key,node)
                        node.name = "CityMap:fixtures"
                        loaded[key]?.addChildNode(node)
                        close[key] = node
                    }
                } catch { preconditionFailure("Invalid map cell \(key): \(error)") }
            }
        }
        streets.discardUnused()
        for key in close.keys where !detailed.contains(key) {
            close.removeValue(forKey:key)?.removeFromParentNode()
        }
        for key in loaded.keys where !visible.contains(key) {
            housing.unload(key)
            loaded.removeValue(forKey:key)?.removeFromParentNode()
        }
    }
}

/// Prepare the outer row of each visibility range before the camera
/// crosses a cell boundary. Only the render thread creates SceneKit objects.
private final class StreetStream {
    private struct Request: Hashable {
        let key: Int
        let layer: TerrainPlan.Layer
    }

    private final class Job: Operation, @unchecked Sendable {
        let key: Int
        let layer: TerrainPlan.Layer
        private(set) var result: Result<CityMesh?,Error>?

        init(_ key: Int,_ layer: TerrainPlan.Layer) {
            self.key = key
            self.layer = layer
        }

        override func main() {
            if !isCancelled { result = Result { try CityMap.shared.archive.mesh(key,layer) } }
        }
    }

    private var jobs = [Request:Job]()
    private var requested = Set<Request>()
    private let queue = OperationQueue()

    init() { queue.maxConcurrentOperationCount = 2 }
    deinit { queue.cancelAllOperations() }

    func prepare(_ key: Int,_ layer: TerrainPlan.Layer) {
        let request = Request(key:key,layer:layer)
        requested.insert(request)
        if jobs[request] == nil {
            let job = Job(key,layer)
            jobs[request] = job
            queue.addOperation(job)
        }
    }

    func take(_ key: Int,_ layer: TerrainPlan.Layer) throws -> CityMesh? {
        if let job = jobs.removeValue(forKey:Request(key:key,layer:layer)) {
            if job.isFinished, let result = job.result { return try result.get() }
            job.cancel()
        }
        // Spawn and teleports can expose cells outside the previous ring.
        return try CityMap.shared.archive.mesh(key,layer)
    }

    func discardUnused() {
        for request in jobs.keys where !requested.contains(request) {
            jobs.removeValue(forKey:request)?.cancel()
        }
        requested.removeAll(keepingCapacity:true)
    }
}

/// Generate value buffers off the render thread. A job owns no SceneKit
/// objects. The previous cell remains visible until its replacement is ready.
private final class HousingStream {
    private static let garages = try! HarborData.survey.get().layout.garages ?? []
    private final class Cell {
        let key: Int
        let plans: [RegionalBuilding]
        var dirty = false
        var levels: [BuildingDetail]
        var requested: [BuildingDetail]
        var distance: Float = .infinity
        let node = SCNNode()
        var job: Job?

        init(_ key: Int,_ plans: [RegionalBuilding]) {
            self.key = key
            self.plans = plans
            levels = Array(repeating:.skyline,count:plans.count)
            requested = levels
        }

        func install(_ geometry: DistrictBuildings.Output,_ palette: [SCNMaterial]) {
            node.childNodes.forEach { $0.removeFromParentNode() }
            for mesh in [geometry.shell,geometry.upper,geometry.street].compactMap({ $0 }) {
                node.addChildNode(mesh.node(palette))
            }
        }

        func measure(_ eye: SIMD3<Float>) {
            distance = .infinity
            for (i,p) in plans.enumerated() {
                let d = simd_distance(eye,simd_clamp(eye,p.low,p.high))
                distance = min(distance,d)
                requested[i] = requested[i].level(distance:d)
            }
        }
    }

    private final class Job: Operation, @unchecked Sendable {
        let plans: [RegionalBuilding]
        let levels: [BuildingDetail]
        let broken: WindowDamage.Broken
        private(set) var result: DistrictBuildings.Output?

        init(_ plans: [RegionalBuilding],_ levels: [BuildingDetail],_ broken: WindowDamage.Broken) {
            self.broken = broken
            self.plans = plans
            self.levels = levels
        }

        override func main() {
            if !isCancelled { result = DistrictBuildings.generate(plans,levels:levels,broken:broken,garages:HousingStream.garages) }
        }
    }

    private var cells = [Int:Cell]()
    private var broken = [Int:WindowDamage.Broken]()

    func invalidate(_ keys: Set<Int>,_ damage: [Int:WindowDamage.Broken]) {
        broken = damage
        for key in keys {
            guard let cell = cells[key] else { continue }
            // Never install a queued LOD that predates the impact.
            cell.job?.cancel()
            cell.job = nil
            cell.dirty = true
            lastEye = nil
        }
    }

    private let queue = OperationQueue()
    private var lastEye: SIMD3<Float>?
    private var pending = [Cell]()
    var ready: Bool { pending.isEmpty }

    init() { queue.maxConcurrentOperationCount = 2 }

    func load(_ key: Int,plans: [RegionalBuilding],parent: SCNNode,palette: [SCNMaterial],eye: SIMD3<Float>) {
        guard !plans.isEmpty else { return }
        let cell = Cell(key,plans)
        cell.node.name = "CityMap:buildings"
        // At spawn, generate the near geometry once instead of showing
        // skyline textures while a second copy queues on the workers.
        cell.measure(eye)
        if cell.requested.contains(.close) { cell.levels = cell.requested }
        cell.install(DistrictBuildings.generate(plans,levels:cell.levels,broken:broken[key] ?? [:],garages:Self.garages),palette)
        parent.addChildNode(cell.node)
        cells[key] = cell
        lastEye = nil
    }

    func unload(_ key: Int) {
        cells.removeValue(forKey:key)?.job?.cancel()
        lastEye = nil
    }

    func update(_ eye: SIMD3<Float>,_ palette: [SCNMaterial]) {
        if lastEye.map({ simd_distance_squared($0,eye)>=16 }) ?? true {
            lastEye = eye
            pending.removeAll(keepingCapacity:true)
            for cell in cells.values {
                cell.measure(eye)
                if cell.dirty || cell.requested != cell.levels || cell.job != nil { pending.append(cell) }
            }
            pending.sort { $0.distance < $1.distance }
        }
        // Limit uploads per frame even after a teleport or a slow frame.
        var uploads = 0
        for cell in pending {
            if let job = cell.job {
                guard job.isFinished else { continue }
                cell.job = nil
                if let geometry = job.result, job.levels == cell.requested {
                    cell.install(geometry,palette)
                    cell.levels = job.levels
                    cell.dirty = false
                    uploads += 1
                    if uploads==2 { break }
                }
            }
            if (cell.dirty || cell.levels != cell.requested) && queue.operationCount<2 {
                let job = Job(cell.plans,cell.requested,broken[cell.key] ?? [:])
                cell.job = job
                queue.addOperation(job)
            }
        }
        pending.removeAll { !$0.dirty && $0.job == nil && $0.levels == $0.requested }
    }
}

private extension CityMap.Fixture {
    func local(_ x: Float,_ y: Float,_ z: Float) -> SIMD3<Float> {
        position + SIMD3(x*cos(yaw)+z*sin(yaw),y,z*cos(yaw)-x*sin(yaw))
    }
}

private extension CityBatch {
    func streetBench(_ p: CityMap.Fixture) {
        guard let seat = p.seat else { return }
        let finish: Int
        switch seat.finish {
        case .wood: finish = CityMesh.woodWalk
        case .stone: finish = CityMesh.stone
        case .concrete: finish = 8
        }
        let support = seat.finish == .wood ? 7 : finish
        for x: Float in [-0.69,0.69] {
            member(p.local(x,0,0),p.local(x,0.4,0),0.08,support,capped:true)
            if seat.backrest {
                member(p.local(x,0.4,-0.2),p.local(x,0.9,-0.2),0.04,support,capped:true)
            }
        }
        func slat(_ y: Float,_ z: Float) {
            member(p.local(-0.94,y,z),p.local(0.94,y,z),0.05,finish,capped:true)
        }
        let pitch: Float = seat.finish == .wood ? 0.115 : 0.1
        for i in -2...2 { slat(0.44,Float(i)*pitch) }
        if seat.backrest {
            for i in 0..<3 { slat(0.63+Float(i)*pitch,-0.14) }
        }
    }

    func transitShelter(_ p: CityMap.Fixture) {
        guard let size = p.canopy else { return }
        let w = size.x/2
        for x in [-w+0.06,w-0.06] {
            member(p.local(x,0,0),p.local(x,2.4,0),0.06,7,capped:true)
        }
        func sheet(_ points: [SIMD3<Float>],_ normal: SIMD3<Float>,_ slot: Int) {
            for n in [normal,-normal] {
                for i in points.indices {
                    let v = points[n == normal ? i : 3-i]
                    vertex(v,n,v.xz+Vec(0,v.y),1)
                }
                quad(slot)
            }
        }
        let front = size.y-0.06
        sheet([p.local(-w,2.4,-0.06),p.local(-w,2.4,front),p.local(w,2.4,front),p.local(w,2.4,-0.06)],
              [0,1,0],7)
        sheet([p.local(-w,0.15,0),p.local(-w,2.4,0),p.local(w,2.4,0),p.local(w,0.15,0)],
              [-sin(p.yaw),0,-cos(p.yaw)],5)
    }
}
