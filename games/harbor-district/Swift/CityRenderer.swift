import SceneKit
import CoreGraphics
import Foundation

/// Converts simulation state to a scene; it never owns gameplay or input.
final class CityRenderer {
    let scene: SCNScene
    let camera: SCNNode
    let worldScene: WorldScene
    private let moving = SCNNode()
    private let elevatedRail: ElevatedRailRenderer?
    private let garages: [GarageRenderer]
    private let scenery: CityScenery
    private let player: Person
    private var people: [String: Person] = [:]
    private var vehicles: [String: Vehicle] = [:]
    private let vehicleArt = VehicleArt.Library()
    private let debris = PanelDebris()
    private weak var openDoor: Vehicle?
    private var openPanel: VehicleArt.Panel?
    private let objective = SCNNode()
    private let zone = SCNNode()
    private var markerTime: Float = 0

    /// Pull the coastal panorama toward the row preview's pale sky
    /// (154, 183, 207) and leave the clouds lighter than the blue.
    private static func previewSky(_ image: CGImage) -> CGImage {
        let w = image.width
        let h = image.height
        let row = w * 4
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let raw = ctx.data else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.bindMemory(to: UInt8.self, capacity: row * h)
        let target: (Float, Float, Float) = (154, 183, 207)
        for i in 0..<(w * h) {
            let o = i * 4
            let alpha = Float(px[o + 3])
            if alpha < 1 { continue }
            let scale = alpha / 255
            let r = Float(px[o]) / scale
            let g = Float(px[o + 1]) / scale
            let b = Float(px[o + 2]) / scale
            // Dark blue zenith moves toward the preview. Bright clouds stay lighter.
            let luma = min(1, (r + g + b) / (3 * 255))
            let lift = 0.52 + 0.42 * (1 - luma)
            let nr = r + (target.0 - r) * lift
            let ng = g + (target.1 - g) * lift
            let nb = b + (target.2 - b) * lift
            px[o] = UInt8(min(255, max(0, nr * scale)))
            px[o + 1] = UInt8(min(255, max(0, ng * scale)))
            px[o + 2] = UInt8(min(255, max(0, nb * scale)))
        }
        return ctx.makeImage() ?? image
    }

    convenience init(world: World) {
        let scene = SCNScene()
        let camera = SCNNode()
        scene.rootNode.addChildNode(camera)
        self.init(world:world,scene:scene,camera:camera,parent:scene.rootNode,worldScene:WorldScene(parent:scene.rootNode))
    }

    init(world: World, scene: SCNScene, camera: SCNNode, parent: SCNNode, worldScene: WorldScene) {
        self.scene = scene
        self.camera = camera
        self.worldScene = worldScene
        player = Person(appearance:world.player.appearance,id:world.player.id)
        scene.background.contents = CityRenderer.previewSky(CoastRenderer.sky)
        // Same grade as the row preview: a pale horizon, not a green fog bank.
        scene.fogColor = paint(0xB2C2CC)
        scene.fogDensityExponent = 1.22
        let scenery = CityScenery()
        self.scenery = scenery
        garages = world.gates.map(GarageRenderer.init)
        for garage in garages { parent.addChildNode(garage.root) }
        elevatedRail = world.city.elevatedRail.map { ElevatedRailRenderer($0,palette:scenery.coast.region.palette) }
        worldScene.renderer = scenery
        parent.addChildNode(moving)
        if let elevatedRail {
            scenery.coast.region.vehicleOcclusion.shadeRail(elevatedRail.overheadCover)
            parent.addChildNode(elevatedRail.root)
        }

        // SceneKit sums ambient lights even across category masks. Use one
        // sky fill and control the vehicle response on its materials.
        // Intensities match the row preview: cool ambient, warm sun, cool fill.
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = paint(0xA3ADB8)
        ambient.light?.intensity = 700
        parent.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.color = paint(0xFFF7E6)
        sun.light?.intensity = 1040
        sun.light?.castsShadow = true
        sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.light?.shadowSampleCount = 8
        sun.light?.shadowRadius = 3.5
        sun.light?.shadowBias = 1.2
        sun.light?.maximumShadowDistance = 110
        sun.light?.orthographicScale = 72
        sun.light?.shadowColor = paint(0x000000, alpha: 0.38)
        // Match the northwest sun in the coastal panorama.
        sun.eulerAngles = SCNVector3(-0.84, -2.15, 0)
        parent.addChildNode(sun)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.color = paint(0xB2C2D6)
        fill.light?.intensity = 320
        fill.light?.castsShadow = false
        fill.eulerAngles = SCNVector3(-0.35, 0.9, 0)
        parent.addChildNode(fill)

        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.1
        camera.camera?.zFar = 900
        camera.camera?.wantsHDR = false
        camera.camera?.wantsExposureAdaptation = false
        camera.camera?.bloomIntensity = 0
        camera.camera?.projectionDirection = .vertical
        camera.camera?.fieldOfView = 57
        moving.addChildNode(player.root)
        for actor in world.npcs { addPerson(actor) }
        for actor in world.cars { addCar(actor) }

        let jewel = SCNNode(geometry: SCNPyramid(width: 0.34, height: 0.37, length: 0.34))
        jewel.geometry?.firstMaterial = material(0xFFE082, flat: true)
        jewel.eulerAngles.x = .pi
        objective.addChildNode(jewel)
        moving.addChildNode(objective)
        let torus = SCNTorus(ringRadius: 2.15, pipeRadius: 0.055)
        torus.ringSegmentCount = 32
        torus.pipeSegmentCount = 5
        torus.firstMaterial = material(0x5DFAE3, flat: true)
        zone.addChildNode(SCNNode(geometry: torus))
        moving.addChildNode(zone)
        update(world: world, dt: 0)
    }

    private func addPerson(_ actor: Pedestrian) {
        let model = Person(appearance:actor.appearance,id:actor.id)
        people[actor.id] = model
        moving.addChildNode(model.root)
    }

    private func addCar(_ actor: Car) {
        let model = Vehicle(finish:VehicleArt.Finish(car:actor),art:vehicleArt.required(actor.model))
        model.art.setDamage(actor.damage,model:actor.model,on:model.mounted)
        vehicles[actor.id] = model
        moving.addChildNode(model.root)
    }

    func update(world: World, dt: Float, viewport: CGSize = .zero, cameraPose: simd_float4x4? = nil) {
        if let cameraPose { camera.simdTransform = cameraPose }
        else { updateCamera(world) }
        let eye = camera.simdPosition
        let actors = world.npcs.filter { simd_distance_squared(eye.xz,$0.position) < 80*80 }
        let ids = Set(actors.map(\.id))
        for id in people.keys.filter({ !ids.contains($0) }) {
            people.removeValue(forKey: id)?.root.removeFromParentNode()
        }
        // Through routes span the entire map. Only mount models within the street view.
        let cars = world.cars.filter { $0.flow == nil || simd_distance_squared(eye.xz,$0.position) < 205*205 }
        let carIDs = Set(cars.map(\.id))
        for id in vehicles.keys.filter({ !carIDs.contains($0) }) {
            vehicles.removeValue(forKey: id)?.root.removeFromParentNode()
        }
        debris.update(dt:dt)
        for car in cars {
            if vehicles[car.id] == nil { addCar(car) }
            guard let vehicle = vehicles[car.id] else { continue }
            vehicle.apply(car,ride:world.physics.ride(for:car.id))
            vehicle.art.setDamage(car.damage,model:car.model,on:vehicle.mounted) { panel,node in
                self.debris.launch(panel,node:node,car:car,chassis:vehicle.root,parent:self.moving)
            }
        }
        scenery.coast.region.vehicleOcclusion.update(poses:vehicles.values.map { ($0.bodyPose,$0.art.floorPan) })
        for actor in actors {
            if people[actor.id] == nil { addPerson(actor) }
            let point = actor.visiblePosition(from:eye,height:world.city.bed(actor.position))
            people[actor.id]?.apply(actor,at:point,dt:dt)
        }
        let driver = world.driverPose
        let opening = driver.flatMap { $0.sample.opening > 0 ? $0 : nil }
        let door = opening.flatMap { vehicles[$0.id] }
        let panel: VehicleArt.Panel? = opening.map { $0.side == .left ? .frontLeft : .frontRight }
        if let previous = openDoor, let openPanel, previous !== door || openPanel != panel {
            previous.art.setOpening(0,for:openPanel,on:previous.mounted)
        }
        openDoor = door
        openPanel = panel
        if let door, let panel, let opening {
            door.art.setOpening(opening.sample.opening,for:panel,on:door.mounted)
        }
        if let driver, let vehicle = vehicles[driver.id] {
            player.drive(in:vehicle.bodyPose,driver:driver,dt:dt)
        } else {
            let point = world.photoMode ? nil : world.player.visiblePosition(from:eye,
                height:world.playerBase + (world.player.jump?.height ?? 0))
            player.apply(world.player,at:point,dt:dt)
        }
        markerTime += dt
        if let target = world.npcs.first(where: { $0.id == world.targetID && $0.activity == .onFoot }),
           !world.photoMode {
            objective.isHidden = false
            objective.position = vec(target.position, world.city.bed(target.position) + 2.48 + 0.13*sin(markerTime*4))
            objective.eulerAngles.y = CGFloatOrFloat(markerTime*1.65)
        } else {
            objective.isHidden = true
        }
        if let target = world.targetZone, !world.photoMode {
            zone.position = vec(target, world.city.bed(target) + 0.075)
            zone.isHidden = false
        } else {
            zone.isHidden = true
        }
        let openness = CGFloat(clamp((eye.y-world.city.bed([eye.x,eye.z]))/45,0,1))
        scene.fogStartDistance = 55 + 48*openness
        scene.fogEndDistance = 175 + 400*openness
        for (garage,gate) in zip(garages,world.gates) { garage.update(gate,eye:eye) }
        elevatedRail?.update(time:world.elapsed)
        scenery.coast.region.signals.update(time:world.elapsed)
        scenery.coast.region.updateGlass(world.windows,time:world.elapsed)
        worldScene.update(forCamera:camera,viewport:viewport,time:Double(world.elapsed))
        for vehicle in vehicles.values { vehicle.selectLOD(for:eye) }
    }

    private func updateCamera(_ w: World) {
        let origin = w.player.position
        let forward = SIMD3<Float>(sin(w.cameraYaw), 0, -cos(w.cameraYaw))
        let base = SIMD3<Float>(origin.x, w.playerBase, origin.y)
        let desired: SIMD3<Float>
        let target: SIMD3<Float>
        if w.photoMode {
            let pitch = w.cameraPitch
            let direction = forward*cos(pitch) + SIMD3<Float>(0, sin(pitch), 0)
            desired = base + SIMD3<Float>(0, 1.62, 0)
            target = desired + direction
            camera.camera?.fieldOfView = 53
        } else {
            let frame = w.followCamera.frame(player:base,forward:forward,pitch:w.cameraPitch)
            desired = followEye(frame,in:w.city)
            target = frame.target
            camera.camera?.fieldOfView = CGFloat(frame.fieldOfView)
        }
        // Direct pose prevents lag from moving the shot's view cone out of sync with photo objectives.
        let p = Vec(desired.x,desired.z)
        let floor = w.city.bed(p)
        camera.simdPosition = SIMD3<Float>(desired.x,max(floor+0.27,desired.y),desired.z)
        // Do not inherit roll while orbiting: align to world up every frame.
        camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
    }

    func followEye(_ frame: FollowCamera.Frame,in city: CityMap) -> SIMD3<Float> {
        let boom = elevatedRail?.cameraClearance.fit(focus:frame.focus,boom:frame.boom) ?? frame.boom
        return frame.focus+boom*city.cameraScale(focus:frame.focus,boom:boom)
    }
}

#if os(macOS)
func CGFloatOrFloat(_ x: Float) -> CGFloat { CGFloat(x) }
#else
func CGFloatOrFloat(_ x: Float) -> Float { x }
#endif

func vec(_ p: Vec, _ y: Float) -> SCNVector3 {
    SCNVector3(CGFloatOrFloat(p.x), CGFloatOrFloat(y), CGFloatOrFloat(p.y))
}

func paint(_ rgb: UInt32, alpha: CGFloat = 1) -> Paint {
    Paint(red: CGFloat((rgb >> 16) & 255)/255, green: CGFloat((rgb >> 8) & 255)/255,
          blue: CGFloat(rgb & 255)/255, alpha: alpha)
}

func material(_ rgb: UInt32, flat: Bool = false) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = flat ? .constant : .lambert
    m.diffuse.contents = paint(rgb)
    m.specular.contents = paint(0x000000)
    return m
}

final class Person {
    let root = SCNNode()
    private let skinned: HarborPedestrian?

    init(appearance: Appearance, id: String) {
        skinned = HarborPeople.bundled.make(appearance)
        // Missing authored art is logged by HarborPeople, never substituted
        // with the retired primitive character.
        if let skinned {
            root.addChildNode(skinned.node)
        }
        root.name = "Harbor:pedestrian:\(id)"
    }

    func drive(in body: simd_float4x4, driver: CarTransition.Pose, dt: Float) {
        var anchor = simd_float4x4(simd_quatf(angle:-driver.side.facing,axis:[0,1,0]))
        let offset = driver.sample.offset
        anchor.columns.3 = SIMD4<Float>(offset.x,driver.sample.lift,offset.y,1)
        root.simdTransform = body * anchor
        root.isHidden = false
        skinned?.setVisible(true)
        skinned?.apply(gait:.idle,speed:0,driver:driver,dt:dt)
    }

    func apply(_ actor: Pedestrian, at point: SIMD3<Float>?, dt: Float) {
        if root.isHidden != (point == nil) { root.isHidden = point == nil }
        if let point {
            root.simdPosition = point
            root.simdEulerAngles = [0,-actor.yaw,0]
        }
        skinned?.setVisible(point != nil)
        skinned?.apply(gait:actor.gait,speed:actor.speed,jump:actor.jump,swing:actor.swing,dt:dt)
    }
}

/// Fit the body to the four tire contacts. On a diagonal curb the fourth
/// contact can lie off the plane, so each hub takes up the remaining travel.
struct CarGround {
    let pose: simd_float4x4
    let travel: SIMD4<Float>

    init(_ car: Car, wheelWidth: Float, surface: (Vec) -> Float) {
        let wheels = car.model.centers
        let nose = forward(car.yaw)
        let tread = Vec(-nose.y,nose.x)*(wheelWidth*0.4)
        var heights = SIMD4<Float>()
        for i in wheels.indices {
            let p = car.worldPoint(wheels[i].xz)
            heights[i] = max(surface(p),surface(p-tread),surface(p+tread))
        }
        let front = (heights[0]+heights[1])/2, rear = (heights[2]+heights[3])/2
        let track = wheels[1].x-wheels[0].x
        let rise = (heights[1]-heights[0]+heights[3]-heights[2])/2
        let pitch = atan2(front-rear,car.model.wheelbase)
        let roll = atan2(rise*cos(pitch),track)
        let heading = simd_quatf(angle:-car.yaw,axis:[0,1,0])
        let slope = simd_quatf(angle:pitch,axis:[1,0,0]) * simd_quatf(angle:roll,axis:[0,0,1])
        var frame = simd_float4x4(heading*slope)
        let height = rear+(front-rear)*car.model.rearOffset/car.model.wheelbase
        frame.columns.3 = [car.position.x,height,car.position.y,1]
        pose = frame
        var residual = SIMD4<Float>()
        for i in wheels.indices {
            let ground = frame * SIMD4<Float>(wheels[i].x,0,wheels[i].z,1)
            residual[i] = (heights[i]-ground.y)/frame.columns.1.y
        }
        travel = residual
    }
}

final class Vehicle {
    let root = SCNNode()
    let mounted: VehicleArt.Mounted
    var bodyPose: simd_float4x4 { mounted.near.simdWorldTransform }
    private var isDistant = false
    let art: VehicleArt
    init(finish: VehicleArt.Finish, art: VehicleArt) {
        mounted = art.mount(on:root,paint:finish.paint,disc:finish.disc,livery:finish.livery,wear:finish.wear)
        self.art = art
    }

    func selectLOD(for eye: SIMD3<Float>) {
        let squared = simd_distance_squared(eye,root.simdPosition)
        let next = isDistant ? squared > 26*26 : squared > 30*30
        guard next != isDistant else { return }
        isDistant = next
        mounted.near.isHidden = next
        mounted.far.isHidden = !next
    }

    private struct Contact: Equatable {
        let position: Vec
        let yaw: Float
        let deck: Float?
    }
    private var contact: Contact?
    private var travel = SIMD4<Float>.zero

    func apply(_ actor: Car, ride: CarRide?) {
        if let bus = actor.bus { art.setOpening(bus.opening,for:.frontRight,on:mounted) }
        let next = Contact(position:actor.position,yaw:actor.yaw,deck:actor.travelHeight)
        if contact != next {
            let ground = CarGround(actor,wheelWidth:art.wheelWidth) {
                CityMap.shared.surface($0,from:actor.travelHeight)
            }
            root.simdTransform = ground.pose
            travel = ground.travel
            contact = next
        }
        mounted.near.simdTransform = ride?.body ?? matrix_identity_float4x4
        mounted.far.simdTransform = ride?.body ?? matrix_identity_float4x4
        for (i,wheel) in mounted.wheels.enumerated() {
            var hub = ride?.wheels[i] ?? matrix_identity_float4x4
            if ride == nil { hub.columns.3 = SIMD4(actor.model.centers[i],1) }
            hub.columns.3.y += travel[i]
            wheel.simdTransform = hub
        }
    }
}
