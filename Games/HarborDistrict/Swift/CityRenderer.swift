import SceneKit
import Foundation

/// Converts simulation state to a scene; it never owns gameplay or input.
final class CityRenderer {
    let scene: SCNScene
    let camera: SCNNode
    let worldScene: WorldScene
    private let moving = SCNNode()
    private let ships: FleetRenderer
    private let airfield = AirfieldRenderer()
    private let scenery: CityScenery
    private let bundles = [RoomRenderer.cash(),RoomRenderer.cash()]
    private let player: Person
    private var people: [String: Person] = [:]
    private var vehicles: [String: Vehicle] = [:]
    private let vehicleArt = VehicleArt.requiredSedan()
    private let objective = SCNNode()
    private let zone = SCNNode()
    private var markerTime: Float = 0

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
        ships = FleetRenderer(world.fleet)
        player = Person(appearance:world.player.appearance,id:world.player.id)
        scene.background.contents = CoastRenderer.sky
        // Match the blue-grey haze just above the waterline in Coast/sky.jpg.
        // A whole street should still have contrast at the opposite waterfront.
        scene.fogColor = paint(0x828698)
        scene.fogDensityExponent = 1.45
        scenery = CityScenery(world.city)
        worldScene.renderer = scenery
        parent.addChildNode(moving)
        moving.addChildNode(airfield.aircraft)
        moving.addChildNode(ships.root)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = paint(0xBCD7FC)
        ambient.light?.intensity = 485
        parent.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.color = paint(0xFFDCAC)
        sun.light?.intensity = 1_025
        sun.light?.castsShadow = true
        sun.light?.shadowMapSize = CGSize(width: 1024, height: 1024)
        sun.light?.shadowSampleCount = 4
        sun.light?.shadowRadius = 2
        sun.light?.maximumShadowDistance = 70
        sun.light?.orthographicScale = 58
        sun.light?.shadowColor = paint(0x243450, alpha: 0.62)
        // Match the northwest sun in the coastal panorama.
        sun.eulerAngles = SCNVector3(-0.84, -2.15, 0)
        parent.addChildNode(sun)

        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.1
        camera.camera?.zFar = 1500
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
        let model = Vehicle(style:actor.style,art:vehicleArt)
        vehicles[actor.id] = model
        moving.addChildNode(model.root)
    }

    func update(world: World, dt: Float, viewport: CGSize = .zero, cameraPose: simd_float4x4? = nil) {
        let actors = world.npcs + (world.bank?.people ?? [])
        let ids = Set(actors.map(\.id))
        for id in people.keys.filter({ !ids.contains($0) }) {
            people.removeValue(forKey: id)?.root.removeFromParentNode()
        }
        let carIDs = Set(world.cars.map(\.id))
        for id in vehicles.keys.filter({ !carIDs.contains($0) }) {
            vehicles.removeValue(forKey: id)?.root.removeFromParentNode()
        }
        for car in world.cars {
            if vehicles[car.id] == nil { addCar(car) }
            vehicles[car.id]?.apply(car,roads:world.roads,dt:dt)
        }
        for actor in actors {
            if people[actor.id] == nil { addPerson(actor) }
            people[actor.id]?.apply(actor,dt:dt)
            people[actor.id]?.root.simdPosition.y = world.roads.surface(at:actor.position)?.height ?? sidewalkHeight(actor.position, in: world)
        }
        if let bank = world.bank {
            for (i,bundle) in bundles.enumerated() {
                let x: Float = i == 0 ? -0.85 : 1.73
                let from = SIMD3<Float>(vec(bank.room.world([x,-1.42]),1.26))
                if bank.phase == .gone {
                    bundle.removeFromParentNode()
                } else if bank.carrying, let runner = people[bank.people[i].id] {
                    runner.carry(bundle)
                } else {
                    if bundle.parent !== moving { moving.addChildNode(bundle) }
                    bundle.simdPosition = from
                    if bank.collection > 0, let runner = people[bank.people[i].id],
                       let hand = runner.hand {
                        let t = bank.collection
                        let to = moving.presentation.simdConvertPosition([-0.08,-0.05,0],from:hand.presentation)
                        bundle.simdPosition = from+(to-from)*t + SIMD3<Float>(0,0.28*sin(t*Float.pi),0)
                    }
                }
            }
        }
        let blend = world.swimming ? Coast.swimBlend(world.player.position) : 0
        player.apply(world.player,dt:dt,firstPerson:world.photoMode,swim:blend,sitting:world.resting,time:world.elapsed)
        let ground = sidewalkHeight(world.player.position,in:world)
        let bob = blend*(0.035*sin(world.elapsed*4.5) + 0.075*min(1,world.player.speed/2))
        player.root.simdPosition.y = world.playerBase + max(0,ground) + bob + (world.player.jump?.height ?? 0)
        markerTime += dt
        if let target = world.npcs.first(where: { $0.id == world.targetID && $0.activity == .onFoot }),
           !world.photoMode {
            objective.isHidden = false
            objective.position = vec(target.position, 2.48 + 0.13*sin(markerTime*4))
            objective.eulerAngles.y = CGFloatOrFloat(markerTime*1.65)
        } else {
            objective.isHidden = true
        }
        if let target = world.targetZone, !world.photoMode {
            zone.position = vec(target, 0.075)
            zone.isHidden = false
        } else {
            zone.isHidden = true
        }
        let plane = world.aircraft
        airfield.update(position:plane.position,yaw:plane.yaw,height:plane.height,
                         pitch:plane.pitch,roll:plane.roll,speed:plane.speed)
        if let cameraPose { camera.simdTransform = cameraPose }
        else { updateCamera(world, dt: dt) }
        let eye = camera.simdPosition
        let openness = CGFloat(clamp((max(abs(eye.x),abs(eye.z))+eye.y-80)/45,0,1))
        scene.fogStartDistance = 70 + 45*openness
        scene.fogEndDistance = 340 + 162*openness
        ships.update(world,eye:eye)
        scenery.coast.setSwimmer(world.swimming ? world.player.position : nil)
        worldScene.update(forCamera:camera,viewport:viewport,time:Double(world.elapsed))
        for vehicle in vehicles.values { vehicle.selectLOD(for:eye) }
        player.selectLOD(for:eye)
        for person in people.values { person.selectLOD(for:eye) }
    }

    private func sidewalkHeight(_ p: Vec, in w: World) -> Float {
        if Coast.outsideCity(p) > 0 { return Coast.bed(p) }
        for block in w.roads.blocks {
            let height = block.height(at:p)
            if height > 0 { return height }
        }
        return 0
    }

    private func updateCamera(_ w: World, dt: Float) {
        let origin = w.player.position
        let forward = SIMD3<Float>(sin(w.cameraYaw), 0, -cos(w.cameraYaw))
        let base = SIMD3<Float>(origin.x, w.playerBase, origin.y)
        let desired: SIMD3<Float>
        let target: SIMD3<Float>
        if let boat = w.vessel {
            let focus = SIMD3<Float>(origin.x,Coast.seaLevel+(boat.large ? 8 : 1.45),origin.y)
            let radius: Float = boat.large ? 93 : 12.5
            let pitch = clamp(0.38-w.cameraPitch,0.16,1.14)
            desired = focus - forward*(radius*cos(pitch)) + SIMD3<Float>(0,radius*sin(pitch),0)
            target = focus + forward*(boat.large ? 13 : 3)
            camera.camera?.fieldOfView = 57
        } else if w.aircraftOccupied {
            let plane = w.aircraft
            let focus = SIMD3<Float>(plane.position.x,plane.height+1.35,plane.position.y)
            desired = focus - forward*(13.8*cos(w.cameraPitch)) + SIMD3<Float>(0,5.1-9*sin(w.cameraPitch),0)
            target = focus + forward*8.5
            camera.camera?.fieldOfView = 64
        } else if w.photoMode {
            let pitch = w.cameraPitch
            let direction = forward*cos(pitch) + SIMD3<Float>(0, sin(pitch), 0)
            desired = base + SIMD3<Float>(0, 1.62, 0)
            target = desired + direction
            camera.camera?.fieldOfView = 53
        } else {
            let mounted = w.occupiedCar != nil
            let inside = w.indoors
            let distance: Float = mounted ? 8.7 : (inside ? 2.45 : 5.2)
            let focus = base + SIMD3<Float>(0, mounted ? 1.05 : 1.44, 0)
            let boom = -forward * (distance*cos(w.cameraPitch)) +
                SIMD3<Float>(0, (mounted ? 3.65 : (inside ? 0.79 : 2.05)) - distance*sin(w.cameraPitch), 0)
            desired = focus + boom*w.city.cameraScale(focus:focus,boom:boom)
            target = focus + forward*(mounted ? 5.4 : 2.3)
            camera.camera?.fieldOfView = mounted ? 60 : 56
        }
        // Direct pose prevents lag from moving the shot's view cone out of sync with photo objectives.
        let p = Vec(desired.x,desired.z)
        let floor = max(Coast.seaLevel,w.roads.surface(at:p)?.height ?? Coast.bed(p))
        camera.simdPosition = SIMD3<Float>(desired.x,max(floor+0.27,desired.y),desired.z)
        // Do not inherit roll while orbiting: align to world up every frame.
        camera.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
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

private final class Person {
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

    func apply(_ actor: Pedestrian, dt: Float, firstPerson: Bool = false,
               swim: Float = 0, sitting: Bool = false, time: Float = 0) {
        root.isHidden = actor.activity != .onFoot || firstPerson
        root.position = vec(actor.position, 0)
        root.simdEulerAngles.y = -actor.yaw
        skinned?.apply(gait:actor.gait,speed:actor.speed,jump:actor.jump,dt:dt,swim:swim,sitting:sitting,time:time)
    }

    private(set) lazy var hand = skinned?.skeleton.childNode(withName:"RightHand",recursively:true)

    func carry(_ bundle: SCNNode) {
        guard let hand, bundle.parent !== hand else { return }
        hand.addChildNode(bundle)
        bundle.simdPosition = [-0.08,-0.05,0]
    }

    func selectLOD(for eye: SIMD3<Float>) {
        let d2 = simd_length_squared(eye-root.simdPosition)
        root.isHidden = root.isHidden || d2 >= 64*64
        skinned?.setVisible(!root.isHidden)
    }
}

private final class Vehicle {
    let root = SCNNode()
    private let axles: [(steer: SCNNode, spin: SCNNode, front: Bool)]
    private let nearBody, farBody: SCNNode
    private var isDistant = false
    private let wheelRadius, wheelbase: Float
    private var roll: Float = 0
    private var steering: Float = 0
    private var lastYaw: Float?
    init(style: Int, art: VehicleArt) {
        let mounted = art.mount(on:root,paint:VehicleArt.Paint.trafficColor(style:style))
        axles = mounted.wheels
        nearBody = mounted.near
        farBody = mounted.far
        wheelRadius = art.radius
        wheelbase = art.wheelbase
    }

    func selectLOD(for eye: SIMD3<Float>) {
        let squared = simd_distance_squared(eye,root.simdPosition)
        let next = isDistant ? squared > 26*26 : squared > 30*30
        guard next != isDistant else { return }
        isDistant = next
        nearBody.isHidden = next
        farBody.isHidden = !next
    }

    func apply(_ actor: Car, roads: HarborRoads, dt: Float) {
        let nose = forward(actor.yaw)*(wheelbase/2)
        let front = roads.surface(at:actor.position+nose)?.height ?? 0
        let back = roads.surface(at:actor.position-nose)?.height ?? 0
        root.position = vec(actor.position,(front+back)/2)
        root.simdEulerAngles = [atan2(front-back,wheelbase),-actor.yaw,0]
        roll = (roll - actor.speed*dt/wheelRadius).truncatingRemainder(dividingBy: 2 * .pi)
        // Traffic supplies the front wheel angle. The player's speed-sensitive
        // steering specifies a yaw rate, so infer its equivalent wheel angle.
        if case .patrol = actor.objective {
            steering = actor.steering
        } else if dt > 0 {
            let change = lastYaw.map { shortAngle(actor.yaw-$0) } ?? 0
            let target = abs(actor.speed) > 0.5 ? clamp(atan(wheelbase*change/(dt*actor.speed)),-0.47,0.47) : 0
            steering += (target-steering)*(1-exp(-dt*12))
        }
        lastYaw = actor.yaw
        for wheel in axles {
            wheel.spin.simdEulerAngles.x = roll
            if wheel.front { wheel.steer.simdEulerAngles.y = -steering }
        }
    }
}
