import AppKit
import Metal
import SceneKit

/// Check the playable district. Only the image modes capture a view.
@main struct SurveyReview {
    struct View {
        let name: String
        let eye, target: SIMD3<Float>
        let fov: CGFloat
        init(_ name: String,_ eye: SIMD3<Float>,_ target: SIMD3<Float>,_ fov: CGFloat = 62) {
            self.name = name
            self.eye = eye
            self.target = target
            self.fov = fov
        }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count>=3 else { throw CocoaError(.fileReadUnknown) }
        try HarborData.selectMap(URL(fileURLWithPath:args[1],isDirectory:true))
        _ = try ArchitecturePhotos.mapImages.get()
        let world = try World(content:HarborData.missions())
        if args[2] == "--drive" {
            try checkDrive(world)
            try checkGarages(World(content:HarborData.missions()))
            return
        }
        guard args.count == 4 || (args.count>4 && args[2]=="--marquees"), let device = MTLCreateSystemDefaultDevice() else {
            throw CocoaError(.fileReadUnknown)
        }
        let output = URL(fileURLWithPath:args[3],isDirectory:true)
        let renderer = SCNRenderer(device:device,options:nil)
        func save(_ file: String, size: CGSize = CGSize(width:1920,height:1200)) throws {
            let image = renderer.snapshot(atTime:0,with:size,antialiasingMode:.multisampling4X)
            guard let tiff = image.tiffRepresentation,let rep = NSBitmapImageRep(data:tiff),
                  let data = rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to:output.appendingPathComponent(file))
        }
        switch args[2] {
        case "--garages":
            let game = HarborRenderer(world:world)
            renderer.scene = game.scene
            renderer.pointOfView = game.camera
            try checkGarages(world) { name,eye,target in
                try shot(game,world,View(name,eye,target,44),save)
            }
        case "--stations","--murals","--storefronts","--facades":
            let game = HarborRenderer(world:world)
            renderer.scene = game.scene
            renderer.pointOfView = game.camera
            guard let rail = world.city.elevatedRail, let first = rail.stations.first,
                  let stair = first.stairs.first else { throw CocoaError(.fileReadCorruptFile) }
            try checkSteel(game,rail)
            let station = rail.stations[rail.stations.count/2], deck = station.platforms[0]
            func platform(_ x: Float,_ y: Float,_ z: Float) -> SIMD3<Float> {
                let p = station.center+station.along*z+Vec(station.along.y,-station.along.x)*x
                return [p.x,rail.height+1.02+y,p.y]
            }
            if args[2]=="--storefronts" || args[2]=="--murals" {
                try shot(game,world,View("Overview",platform(-15,12,deck.start-13),
                                        platform(0,0,-8),48),save)
            }
            if args[2]=="--storefronts" || args[2]=="--facades" {
                try shot(game,world,View("Shops",platform(-9,0,deck.start-5),
                                        platform(-17,-4,deck.start+12),48),save)
                if args[2]=="--facades" {
                    try shot(game,world,View("Upper",platform(-7.5,2,-20),platform(-17,2,0),43),save)
                    return
                }
                try shot(game,world,View("Row",platform(-9.5,-2,deck.start-76),
                                        platform(-17,-3,deck.start-53),46),save)
                return
            }
            if args[2]=="--murals" {
                for view in try muralViews(world.city,near:station.center) {
                    try shot(game,world,view,save)
                }
                return
            }
            let axis = normalize(stair.high-stair.low)
            func entrance(_ x: Float,_ y: Float,_ z: Float) -> SIMD3<Float> {
                let p = stair.low+axis*z+Vec(axis.y,-axis.x)*x
                return [p.x,y,p.y]
            }
            try shot(game,world,View("Entrance",entrance(0.55,1.64,-3.85),entrance(0,2.03,1.2),56),save)
            try shot(game,world,View("Tile",entrance(-7.3,1.68,3.1),entrance(0,2.52,5.1),50),save)
            try shot(game,world,View("Platform",platform(deck.offset,1.62,deck.start+13),
                                    platform(0,1.32,deck.start-3),49),save)
            try shot(game,world,View("Canopy",platform(deck.offset,1.6,-7),
                                    platform(deck.offset*0.78,1.57,5),55),save)
            try shot(game,world,View("Overview",platform(-15,12,deck.start-13),
                                    platform(0,0,-8),48),save)
        case "--streets":
            let game = HarborRenderer(world:world)
            renderer.scene = game.scene
            renderer.pointOfView = game.camera
            let p = world.player.position
            let q = p+forward(world.player.yaw)*24
            let ground = world.city.bed(p)
            try shot(game,world,View("Street",[p.x,ground+2,p.y],[q.x,ground+4,q.y]),save)
            if let station = world.city.elevatedRail?.stations.first {
                let t = station.center, eye = t-station.along*52
                try shot(game,world,View("Station",[eye.x,2,eye.y],[t.x,6,t.y]),save)
                try shot(game,world,View("District",[p.x,145,p.y],[t.x,0,t.y]),save)
            }
        case "--facade-cuts","--marquees":
            let scene = SCNScene(), camera = SCNNode(), sun = SCNNode(), fill = SCNNode()
            camera.camera = SCNCamera()
            camera.camera!.zFar = 4000
            sun.light = SCNLight()
            sun.light!.type = .directional
            sun.light!.intensity = 1150
            sun.light!.castsShadow = true
            sun.light!.shadowMapSize = CGSize(width:4096,height:4096)
            sun.light!.shadowColor = NSColor.black.withAlphaComponent(0.55)
            sun.light!.shadowRadius = 2
            sun.light!.zFar = 3000
            sun.light!.automaticallyAdjustsShadowProjection = false
            sun.light!.orthographicScale = 790
            sun.light!.maximumShadowDistance = 2500
            sun.simdPosition = [-520,1300,360]
            sun.simdLook(at:.zero)
            fill.light = SCNLight()
            fill.light!.type = .ambient
            fill.light!.intensity = 610
            for node in [camera,sun,fill] { scene.rootNode.addChildNode(node) }
            renderer.scene = scene
            renderer.pointOfView = camera
            let palette = CityMaterials.palette(earth:SCNMaterial())
            if args[2] == "--marquees" {
                let selection = try args.dropFirst(4).map { name in
                    guard let sample = MarqueeFixture(rawValue:name) else { throw CocoaError(.fileReadUnknown) }
                    return sample
                }
                try marquees(selection.isEmpty ? MarqueeFixture.allCases : selection,scene,camera,sun,palette,save)
            } else {
                try facadeCuts(world.city.architecture,scene,camera,sun,palette,save)
            }
        default:
            throw CocoaError(.fileReadUnknown)
        }
    }

    private static func marquees(_ samples: [MarqueeFixture],_ scene: SCNScene,_ camera: SCNNode,_ sun: SCNNode,
                                 _ palette: [SCNMaterial],_ save: (String,CGSize) throws -> Void) throws {
        scene.background.contents = NSColor(calibratedRed:0.62,green:0.74,blue:0.8,alpha:1)
        sun.light!.orthographicScale = 16
        sun.light!.maximumShadowDistance = 60
        sun.light!.zFar = 65
        sun.light!.shadowColor = NSColor.black.withAlphaComponent(0.78)
        for sample in samples {
            let plan = try sample.plan()
            let root = SCNNode()
            scene.rootNode.addChildNode(root)
            defer { root.removeFromParentNode() }
            let mesh = LCBuildingGenerator.generate([plan],detail:.close)
            mesh.install(in:root,materials:palette)
            let floor = CityBatch()
            let builder = ElevationBuilder(plan:plan,wall:plan.walls[0],detail:.close,
                shell:floor,upper:floor,street:floor,broken:[:])
            builder.slab(floor,CityMesh.pavers,-25,45,0,-25,25)
            root.addChildNode(floor.mesh()!.node(palette))
            let center = SIMD3<Float>(plan.walls[0].width/2,2.62,-2.35)
            sun.simdPosition = center+[13,19,-18]
            sun.simdLook(at:center)
            let corner = sample == .deli
            camera.simdPosition = corner ? [14,1.7,-8] : center+[6,-0.97,-11.2]
            camera.simdLook(at:corner ? [5.4,2.55,0.9] : center)
            camera.camera!.fieldOfView = sample == .market ? 26 : 36
            try save(sample.rawValue+".png",CGSize(width:1440,height:840))
        }
    }

    private static func muralViews(_ city: CityMap,near center: Vec) throws -> [View] {
        let buildings = city.architecture
        var sites = [View](), entrances = [SIMD3<Float>:View](), roofs = 0, streets = 0, pieces = Set<Int>()
        for key in 0..<(try SurveyGrid(origin:buildings.low)).count {
            for plan in try buildings.plans(key) {
                for wall in plan.walls {
                    guard let art = wall.mural(plan) else { continue }
                    let roof = art.bottom>plan.street+1
                    if roof { roofs += 1 } else { streets += 1 }
                    pieces.insert(art.index)
                    let p = wall.start+wall.along*(art.left+art.width/2)
                    let n = Vec(wall.along.y,-wall.along.x)
                    let eye = p+n*8+wall.along*2
                    if !roof && (1...12).contains(where:{ city.blocks(p+n*Float($0),radius:0.6) }) { continue }
                    let y = roof ? art.bottom+2.7 : city.bed(eye)+1.7
                    let target = SIMD3<Float>(p.x,art.bottom+art.height/2,p.y)
                    sites.append(View(roof ? "Roof" : "Street",[eye.x,y,eye.y],target,42))
                    if roof, let front = plan.walls.first(where: { $0.mainFront }) {
                        let door = front.start+front.along*(front.width/2)
                        let q = door+Vec(front.along.y,-front.along.x)*7+front.along*2
                        entrances[target] = View("Ground",[q.x,city.bed(q)+1.70,q.y],[door.x,plan.street+2.5,door.y],56)
                    }
                }
            }
        }
        print("Street pieces \(streets), roofs \(roofs), prints \(pieces.count)")
        let sorted = sites.sorted { distance($0.target.xz,center)<distance($1.target.xz,center) }
        guard let street = sorted.first(where:{ $0.name=="Street" }),
              let roof = sorted.first(where:{ $0.name=="Roof" }) else { throw CocoaError(.fileReadCorruptFile) }
        print("Street \(street.target), roof \(roof.target)")
        return [street,roof]+[entrances[roof.target]].compactMap { $0 }
    }

    private static func shot(_ game: HarborRenderer,_ world: World,_ pose: View,
                             _ save: (String,CGSize) throws -> Void) throws {
        let size = CGSize(width:1600,height:960)
        let view = SCNNode()
        view.simdPosition = pose.eye
        view.simdLook(at:pose.target,up:[0,1,0],localFront:[0,0,-1])
        game.camera.camera?.fieldOfView = pose.fov
        for _ in 0..<300 {
            game.update(world:world,dt:1/60,viewport:size,cameraPose:view.simdTransform)
            if let scenery = game.worldScene.renderer as? CityScenery, scenery.coast.buildingsReady {
                try save(pose.name+".png",size)
                return
            }
            Thread.sleep(forTimeInterval:0.02)
        }
        throw CocoaError(.fileReadUnknown)
    }

    // Use a real wall's finish and light samples, with the mixed test
    // profile in its local frame. The upper windows give a second sightline.
    private static func facadeCuts(_ buildings: RegionalPlans,_ scene: SCNScene,
                                   _ camera: SCNNode,_ sun: SCNNode,_ palette: [SCNMaterial],
                                   _ save: (String,CGSize) throws -> Void) throws {
        for key in 0..<(try SurveyGrid(origin:buildings.low)).count {
            for plan in try buildings.plans(key) where plan.style == .tenement || plan.style == .historic {
                guard let wall = plan.walls.first(where: { $0.width>=12 && $0.front == nil &&
                    $0.top-$0.base>8 && $0.base<1 }) else { continue }
                let batch = CityBatch()
                let b = ElevationBuilder(plan:plan,wall:wall,detail:.close,
                    shell:batch,upper:batch,street:batch,broken:[:],contacts:nil)
                func window(_ cut: FacadeCut,_ room: Int) {
                    b.window(batch,WindowBay(rect:cut.rect,depth:cut.depth),0,room,room)
                }
                var band = FacadeBand(FacadeCutFixture.wall)
                for cut in FacadeCutFixture.cuts { b.subtract(cut,from:&band) }
                b.masonryPanel(band.remaining)
                window(FacadeCutFixture.window,3)
                b.lining(FacadeCutFixture.arch,batch,8)
                let garage = FacadeCutFixture.garage
                b.lining(garage,batch,8,contact:0.28)
                b.panel(batch,8,garage.rect.l,garage.rect.r,0,garage.rect.t,garage.depth)
                b.facadePanel(-5,0,0,4)
                b.facadePanel(10,16,0,4)
                var upper = FacadeBand(.init(l:-5,r:16,b:4,t:8))
                for i in -2...6 {
                    let x = Float(i)*2
                    let cut = FacadeCut(rect:.init(l:x,r:x+1.15,b:4.65,t:6.95),depth:0.22)
                    b.subtract(cut,from:&upper)
                    window(cut,i+5)
                }
                b.masonryPanel(upper.remaining)
                b.ledge(batch,-5,16,4,0.19,0.13)
                b.ledge(batch,-5,16,7.85,0.32,0.2)
                b.slab(batch,8,-50,50,-0.01,-20,50)
                let origin = SIMD3<Float>(wall.start.x,0,wall.start.y)
                guard let mesh = batch.mesh() else { throw CocoaError(.fileReadCorruptFile) }
                scene.rootNode.addChildNode(mesh.node(palette))
                sun.light!.orthographicScale = 14
                sun.light!.maximumShadowDistance = 60
                sun.light!.zFar = 65
                sun.light!.shadowColor = NSColor.black.withAlphaComponent(0.82)
                sun.simdPosition = origin+b.world([24,20,-11])
                sun.simdLook(at:origin+b.world([4,2,0]))
                for view in [View("Facade",[10.5,2.4,-12.4],[4.9,3.87,0],42),
                             View("Arch",[6.9,1.35,-5.8],[2.45,1.84,0],34)] {
                    camera.simdPosition = origin+b.world(view.eye)
                    camera.simdLook(at:origin+b.world(view.target))
                    camera.camera!.fieldOfView = view.fov
                    try save(view.name+".png",CGSize(width:1600,height:1000))
                }
                return
            }
        }
        throw CocoaError(.fileReadUnknown)
    }

    private static func checkGarages(_ world: World,
        shot: ((String,SIMD3<Float>,SIMD3<Float>) throws -> Void)? = nil) throws {
        guard !world.gates.isEmpty, !world.city.routes.parked.isEmpty else {
            throw NSError(domain:"Missing garage or starter car in \(world.layout.city)",code:1)
        }
        let starter = world.parkedCar(0)
        for i in world.gates.indices {
            let gate = world.gates[i], bay = gate.bay
            guard gate.blocks(bay.center,radius:0.35),
                  world.city.blocks(bay.center+bay.inward*bay.depth,radius:0.15),
                  world.city.blocks(bay.center+bay.inward*3+bay.across*bay.width/2,radius:0.15)
            else { throw NSError(domain:"Missing garage wall at \(bay.center)",code:1) }
            // Isolate this manoeuvre from through traffic. Only the starting
            // pose is scripted. Both crossings use the normal driver controls.
            var car = starter
            car.position = bay.center-bay.inward*10
            car.yaw = bearing(bay.inward)
            if bay.restricted {
                var restricted = gate
                car.position = bay.center-bay.inward*3
                restricted.update(cars:[car],pedestrian:bay.center,dt:2)
                guard restricted.lift == 0 && !gate.admits(car.model) else {
                    throw NSError(domain:"Restricted garage opened for public traffic",code:1)
                }
                continue
            }
            if i == 0 {
                // Reach the door before it can lift. The bumper must stop
                // against the moving gate even though the building is open.
                var near = car
                near.position = bay.center-bay.inward*(car.model.halfSize.y+0.45)
                near.speed = 3
                world.cars = [near]
                world.player.enter(.driving(car.id),at:near.position)
                for _ in 0..<24 { _ = world.tick(Intent(gas:0.2),dt:1/60) }
                guard dot(world.player.position-bay.center,bay.inward) < -car.model.halfSize.y+0.15
                else { throw NSError(domain:"Car passed through closed gate",code:1) }
            }
            world.cars = [car]
            world.player.enter(.driving(car.id),at:car.position)
            world.cameraYaw = car.yaw
            func depth() -> Float { dot(world.player.position-bay.center,bay.inward) }
            func drive(to end: Float) throws {
                for _ in 0..<420 {
                    if end>0 ? depth()>=end : depth()<=end { return }
                    // Limit the approach speed so the rear wall is outside
                    // the stopping distance when the driver selects reverse.
                    let speed = world.currentCar?.speed ?? 0
                    let input = end>0 ? Intent(gas:speed<4 ? 0.23 : 0) : Intent(brake:speed > -4 ? 0.65 : 0)
                    _ = world.tick(input,dt:1/60)
                }
                throw NSError(domain:"Garage \(bay.center) stalled at \(depth()) toward \(end)",code:1)
            }
            let eye = bay.center-bay.inward*10+bay.across*3
            if i == 0 {
                // The bumper test already started the lift. Observe the actual halfway point.
                for _ in 0..<120 {
                    if world.gates[i].lift >= 0.5 { break }
                    _ = world.tick(Intent(gas:0.23),dt:1/60)
                }
                guard (0.25...0.75).contains(world.gates[i].lift) else {
                    throw NSError(domain:"Shutter did not partially open",code:1)
                }
                try shot?("Opening",[eye.x,1.9,eye.y],[bay.center.x,1.8,bay.center.y])
            }
            try drive(to:0.3)
            try shot?("Garage-\(i)",[eye.x,2.4,eye.y],[bay.center.x,2.2,bay.center.y])
            try drive(to:5)
            guard world.gates[i].lift == 1, abs(world.playerBase-gate.floor)<0.02,
                  world.currentCar?.damage.rawValue == 0
            else { throw NSError(domain:"Garage clearance or floor at \(bay.center)",code:1) }
            // Leave room for the rear bumper and braking distance opposite
            // the gate. Keep the full 13 m reverse where the road allows it.
            let narrow = (10...18).contains { metres in
                world.city.blocks(bay.center-bay.inward*Float(metres),radius:car.model.halfSize.x)
            }
            try drive(to:narrow ? -7 : -13)
            for _ in 0..<230 {
                let stopping = (world.currentCar?.speed ?? 0) < -0.35
                _ = world.tick(Intent(gas:stopping ? 1 : 0),dt:1/60)
            }
            guard world.gates[i].lift == 0, world.currentCar?.damage.rawValue == 0 else {
                let damage = world.currentCar?.damage.rawValue ?? 0
                throw NSError(domain:"Garage \(bay.center) lift \(world.gates[i].lift), damage \(damage), depth \(depth())",code:1)
            }
            print("PASS garage \(bay.center) drove in, reversed out and closed")
        }
    }

    private static func checkSteel(_ game: HarborRenderer,_ rail: ElevatedRail) throws {
        guard let steel = game.scene.rootNode.childNode(withName:"Elevated steelwork",recursively:true)
        else { throw CocoaError(.fileReadCorruptFile) }
        let sectionsOfSteel = steel.childNodes.compactMap(\.geometry)
        if !rail.stations.isEmpty {
            let finishes = sectionsOfSteel.flatMap(\.materials)
            let sheets = ["deck":256,"wall":512,"steel":128,"tile":256,"roof":256]
            for (name,size) in sheets {
                guard let pixels = finishes.first(where:{ $0.name=="Station "+name })?.diffuse.contents,
                      CFGetTypeID(pixels as CFTypeRef)==CGImage.typeID else {
                    throw NSError(domain:"Missing station texture " + name,code:1)
                }
                let image = pixels as! CGImage
                guard image.width==size && image.height==size else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
        var darkest: Float = 1, brightest: Float = 0
        var deckEdges = 0
        for section in sectionsOfSteel {
            guard let colors = section.sources(for:.color).first,
                  let vertices = section.sources(for:.vertex).first else { throw CocoaError(.fileReadCorruptFile) }
            colors.data.withUnsafeBytes { bytes in
                for i in 0..<colors.vectorCount {
                    let shade = bytes.loadUnaligned(fromByteOffset:colors.dataOffset+i*colors.dataStride,as:Float.self)
                    darkest = min(darkest,shade)
                    brightest = max(brightest,shade)
                }
            }
            vertices.data.withUnsafeBytes { bytes in
                for i in 0..<vertices.vectorCount {
                    let y = bytes.loadUnaligned(fromByteOffset:vertices.dataOffset+i*vertices.dataStride+4,as:Float.self)
                    if y>rail.height+0.50 { deckEdges += 1 }
                }
            }
        }
        guard darkest<0.58, brightest>0.97, deckEdges>100 else { throw CocoaError(.fileReadCorruptFile) }
        let steelTriangles = sectionsOfSteel.flatMap(\.elements).reduce(0) { $0+$1.primitiveCount }
        print("Elevated steelwork: \(steelTriangles) triangles, AO \(darkest)–\(brightest).")
    }

    private static func checkDrive(_ world: World) throws {
        guard let rail = world.city.elevatedRail, rail.tracks.count==2,
              world.city.routes.flows.count>=2,
              let foot = rail.portals.first?.first, world.city.blocks(foot,radius:0.1)
        else { throw CocoaError(.fileReadCorruptFile) }
        let art = try RailCoachArt.loaded.get()
        let game = HarborRenderer(world:world)
        guard let coach = game.scene.rootNode.childNode(withName:"Loop coach",recursively:true),
              let skin = coach.childNodes.compactMap(\.geometry).first(where:{ $0.name=="Rail coach atlas" }),
              let far = skin.levelsOfDetail?.first?.geometry,
              [skin,far].allSatisfy({ geometry in
                  guard let contents = geometry.firstMaterial?.diffuse.contents,
                        CFGetTypeID(contents as CFTypeRef)==CGImage.typeID else { return false }
                  let map = contents as! CGImage
                  return map.width==1024 && map.height==512 && !geometry.sources(for:.texcoord).isEmpty
              }) else { throw CocoaError(.fileReadCorruptFile) }
        let trucks = coach.childNodes.filter { $0.name=="Loop coach truck" }
        let runningGear = trucks.flatMap(\.childNodes).compactMap(\.geometry)
        let wheels = runningGear.filter { $0.name=="Rail coach chrome" }
        let wheelLODs = wheels + wheels.compactMap { $0.levelsOfDetail?.first?.geometry }
        guard trucks.count==2, wheelLODs.count==4,
              wheelLODs.allSatisfy({ abs($0.boundingBox.min.y)<0.001 })
        else { throw CocoaError(.fileReadCorruptFile) }
        let sections = coach.childNodes.compactMap(\.geometry)+runningGear
        let nearCount = sections.flatMap(\.elements).reduce(0) { $0+$1.primitiveCount }
        let farCount = sections.compactMap { $0.levelsOfDetail?.first?.geometry }.flatMap(\.elements)
            .reduce(0) { $0+$1.primitiveCount }
        guard nearCount<=2200, farCount<=1100, farCount<nearCount else { throw CocoaError(.fileReadCorruptFile) }
        var worst: Float = 0
        for track in rail.tracks {
            let path = RailTrackPath(track.points,halfGauge:art.halfGauge)
            for station in stride(from:Float(1),to:path.length-1,by:0.25) {
                let truck = path.truck(station,axleSpacing:art.axleSpacing)
                let across = Vec(-truck.travel.y,truck.travel.x)
                for axle in [-art.axleSpacing/2,art.axleSpacing/2] {
                    for (side,sign) in [Float(-1),1].enumerated() {
                        let at = station+axle
                        let fore = path.head(at+0.12,side:side), aft = path.head(at-0.12,side:side)
                        let center = truck.center+truck.travel*axle+across*(art.halfGauge*sign)
                        let span = fore-aft
                        let closest = aft+span*clamp(dot(center-aft,span)/dot(span,span),0,1)
                        worst = max(worst,distance(center,closest))
                    }
                }
            }
        }
        guard worst<0.05 else { throw NSError(domain:"District wheel tread misses rail by \(worst) m",code:1) }
        print("District wheel contact: maximum lateral offset \(worst) m.")
        try checkSteel(game,rail)
        let nearby = world.cars.filter { $0.flow != nil && distance($0.position,world.player.position)<110 }
        let origins = Dictionary(uniqueKeysWithValues:nearby.map { ($0.id,$0.position) })
        _ = world.tick(Intent(interact:true),dt:1/60)
        for _ in 0..<420 where world.carTransition != nil { _ = world.tick(Intent(),dt:1/60) }
        guard world.occupiedCar=="parked-0" else {
            throw NSError(domain:"District playtest could not enter the starter car",code:1)
        }
        let start = world.player.position
        for _ in 0..<120 { _ = world.tick(Intent(gas:1),dt:1/60) }
        guard distance(world.player.position,start)>6, world.cars.contains(where:{ car in
            origins[car.id].map { distance($0,car.position)>3 } ?? false
        }) else { throw NSError(domain:"District playtest could not move both the player and street traffic",code:1) }
        print("PASS: District loads, rail footings collide, the starter car boards and drives, and nearby traffic advances.")
    }

}
