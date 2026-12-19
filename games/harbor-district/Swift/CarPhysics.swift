import SceneKit
import Metal

/// The road frame follows the surveyed street or bridge in HarborRenderer.
/// SceneKit supplies chassis travel and all four wheel poses in that frame.
struct CarRide {
    let body: simd_float4x4
    let wheels: [simd_float4x4]
}

struct CarControls {
    var steering: Float
    var drive: Float
    var brake: Float
    var clearance: Float = .infinity
}

private enum Layer {
    static let road = 1, barrier = 2, vehicle = 4
}

private final class Chassis {
    let node = SCNNode()
    let vehicle: SCNPhysicsVehicle
    let body: SCNPhysicsBody
    let hubs: [SCNNode]
    let hasDriver: Bool
    private let massOffset: SIMD3<Float>
    var index: Int?
    var controls = CarControls(steering:0,drive:0,brake:0)
    var position = Vec.zero
    var yaw: Float = 0, speed: Float = 0
    var colliding = false {
        didSet {
            if oldValue != colliding {
                body.contactTestBitMask = colliding ? Layer.road | Layer.barrier | Layer.vehicle : 0
                body.collisionBitMask = Layer.road | body.contactTestBitMask
            }
        }
    }
    private(set) var moving = false
    private(set) var contacts = 0
    private var before = Vec.zero
    private var verticalSpeed: Float = 0, roofImpact: Float = 0
    private var hits = [(point:Vec, normal:Vec)]()
    // SceneKit publishes the simulated velocity inside didSimulatePhysics.
    // Outside the callback the body can still report its initial velocity.
    private var velocity = Vec.zero

    func beginContacts() {
        contacts = 0
        roofImpact = 0
        hits.removeAll(keepingCapacity:true)
        if colliding { before = velocity }
    }

    func record(_ contact: SCNPhysicsContact, layer: Int) {
        contacts |= layer
        guard colliding, layer & (Layer.barrier | Layer.vehicle) != 0 else { return }
        let p = contact.contactPoint, n = contact.contactNormal
        hits.append(([Float(p.x),Float(p.z)],[Float(n.x),Float(n.z)]))
    }

    func damage(_ car: inout Car, from previous: Car) {
        if contacts & Layer.road != 0 { car.damage.strikeRoof(deltaSpeed:roofImpact) }
        guard !hits.isEmpty else { return }
        // Count a contact manifold once. A stationary victim can receive
        // a large sideways impulse without ever gaining forward speed.
        let change = velocity-before
        guard let hit = hits.max(by:{ abs(dot(change,$0.normal)) < abs(dot(change,$1.normal)) }) else { return }
        let speed = abs(dot(change,hit.normal))
        let face = hits.filter { dot($0.normal,hit.normal) > 0.95 }
        guard !face.isEmpty else { return }
        let center = face.reduce(Vec.zero) { $0+$1.point } / Float(face.count)
        let nose = forward(previous.yaw), right = Vec(-nose.y,nose.x)
        func local(_ v: Vec) -> Vec { [dot(v,right),-dot(v,nose)] }
        car.damage.strike(at:local(center-previous.position),normal:local(hit.normal),deltaSpeed:speed,model:model)
    }

    var settling: Float = 0
    private let height: Float
    private let model: CarModel
    private static let curbMass: Float = 1450

    init(_ car: Car, scene: SCNScene, driver: CarPhysics.Driver?, replacing previous: Chassis?) {
        hasDriver = driver != nil
        model = car.model
        // The collider is centred on the bumper. The actual mass sits
        // higher, so contact forces pitch the chassis on its suspension.
        height = model.radius
        let center: SIMD3<Float> = [0,0.61+model.lift,0]
        let box = SCNBox(width:CGFloat(2*model.halfSize.x),height:0.42,
                         length:CGFloat(2*model.halfSize.y),chamferRadius:0.1)
        body = SCNPhysicsBody(type:.dynamic,shape:SCNPhysicsShape(geometry:box,options:nil))
        let mass = Self.curbMass + (driver?.mass ?? 0)
        body.mass = CGFloat(mass)
        let load = driver.map { ($0.center-center)*($0.mass/mass) } ?? .zero
        massOffset = center+load-[0,height,0]
        body.centerOfMassOffset = SCNVector3(massOffset)
        body.damping = 0.02
        body.angularDamping = 0.6
        body.allowsResting = false
        body.friction = 0.1
        body.restitution = 0.25
        node.name = car.id
        body.categoryBitMask = Layer.vehicle
        body.collisionBitMask = Layer.road
        node.physicsBody = body
        scene.rootNode.addChildNode(node)
        hubs = model.centers.map { _ in SCNNode() }
        var wheels: [SCNPhysicsVehicleWheel] = []
        let stiffness: Float = 32
        // SceneKit normalizes spring and damper rates by chassis mass.
        // Keep the actual springs and their unloaded geometry unchanged.
        let rateScale = Self.curbMass/mass
        let sag = 9.81 / (4*stiffness)
        for (center,hub) in zip(model.centers,hubs) {
            hub.simdPosition = center - [0,height,0]
            node.addChildNode(hub)
            let wheel = SCNPhysicsVehicleWheel(node:hub)
            wheel.connectionPosition = SCNVector3(hub.simdPosition - massOffset + [0,0.28-sag,0])
            wheel.radius = CGFloat(model.radius)
            wheel.suspensionRestLength = 0.28
            wheel.maximumSuspensionTravel = 18
            wheel.suspensionStiffness = CGFloat(stiffness*rateScale)
            wheel.suspensionCompression = CGFloat(2.8*rateScale)
            wheel.suspensionDamping = CGFloat(3.8*rateScale)
            wheel.maximumSuspensionForce = 24_000
            wheel.frictionSlip = 3.2
            wheels.append(wheel)
        }
        vehicle = SCNPhysicsVehicle(chassisBody:body,wheels:wheels)
        scene.physicsWorld.addBehavior(vehicle)
        if let previous {
            // The new mass and wheel mounts need the same compressed chassis
            // pose. The springs release their stored energy as the driver rises.
            position = car.position
            yaw = car.yaw
            speed = car.speed
            node.simdTransform = previous.node.presentation.simdWorldTransform
            node.simdPosition += node.simdOrientation.act(massOffset)
            body.resetTransform()
            velocity = previous.velocity
            body.velocity = previous.body.velocity
            body.angularVelocity = previous.body.angularVelocity
            previous.remove(from:scene)
        } else {
            place(car)
        }
        if let driver, driver.sittingDown {
            // Apply the seat impulse once. The lever arm runs from the
            // combined center of mass to the driver in world axes.
            let arm = node.simdOrientation.act(driver.center - [0,height,0] - massOffset)
            let impulse = SIMD3<Float>(0,-driver.mass*driver.landingSpeed,0)
            body.applyForce(SCNVector3(impulse),at:SCNVector3(arm),asImpulse:true)
        }
    }

    func remove(from scene: SCNScene) {
        scene.physicsWorld.removeBehavior(vehicle)
        node.removeFromParentNode()
    }

    func place(_ car: Car) {
        position = car.position
        yaw = car.yaw
        speed = car.speed
        node.simdEulerAngles = [0,-yaw,0]
        // The solver positions the mass center. The surveyed position
        // and wheel mounts stay fixed relative to the unloaded chassis.
        node.simdPosition = SIMD3<Float>(position.x,height,position.y) + node.simdOrientation.act(massOffset)
        body.resetTransform()
        verticalSpeed = 0
        velocity = forward(yaw)*speed
        body.velocity = SCNVector3(SIMD3<Float>(velocity.x,0,velocity.y))
        body.angularVelocity = SCNVector4Zero
    }

    func stop() {
        // Parking from a slow roll must preserve the loaded ride height.
        speed = 0
        velocity = .zero
        body.velocity = SCNVector3(0,body.velocity.y,0)
        body.angularVelocity = SCNVector4Zero
    }

    func apply(step: Float) {
        // Adding a driver does not increase engine or brake force.
        for i in hubs.indices {
            let front = model.centers[i].z < 0
            vehicle.setSteeringAngle(front ? -CGFloat(controls.steering) : 0,forWheelAt:i)
            vehicle.applyEngineForce(CGFloat(-Self.curbMass*controls.drive/4),forWheelAt:i)
            let bias: Float = front ? 0.3 : 0.2
            vehicle.applyBrakingForce(CGFloat(Self.curbMass*controls.brake*step*bias),forWheelAt:i)
        }
    }

    func read() {
        let pose = node.presentation.simdWorldTransform
        position = [pose.columns.3.x,pose.columns.3.z]
        let nose = -pose.columns.2
        yaw = atan2(nose.x,-nose.z)
        let v = body.velocity
        // The upward impulse of an inverted landing loads the roof.
        if pose.columns.1.y < -0.5 && verticalSpeed < 0 {
            roofImpact = max(roofImpact,Float(v.y)-verticalSpeed)
        }
        verticalSpeed = Float(v.y)
        velocity = [Float(v.x),Float(v.z)]
        speed = dot(velocity,forward(yaw))
        if colliding { moving = length(velocity)>0.05 || abs(body.angularVelocity.w)>0.05 }
    }

    func update(_ car: inout Car) {
        // Ignore small changes in velocity as the brakes settle at rest.
        if controls.drive == 0 && abs(speed) < 0.015 && !(colliding && moving) {
            if car.speed == 0 {
                position = car.position
                yaw = car.yaw
            }
            speed = 0
        }
        // A cut-in inside the stopping distance can still reach the bumper.
        if controls.clearance.isFinite && distance(position,car.position) >= controls.clearance {
            car.position += forward(car.yaw)*controls.clearance
            car.speed = 0
            return
        }
        car.position = position
        car.speed = speed
        car.yaw = yaw
    }

    var ride: CarRide {
        var root = simd_float4x4(simd_quatf(angle:-yaw,axis:[0,1,0]))
        root.columns.3 = [position.x,0,position.y,1]
        let inverse = simd_inverse(root)
        var local = inverse * node.presentation.simdWorldTransform
        local.columns.3 -= local.columns.1 * height
        return CarRide(body:local,wheels:hubs.map { inverse * $0.presentation.simdWorldTransform })
    }
}

/// One physics-only scene advances on the same clock as the mission. Camera
/// renders, pauses and photo snapshots never step the cars a second time.
final class CarPhysics: NSObject, SCNSceneRendererDelegate, SCNPhysicsContactDelegate {
    /// The player loads a parked car at seat contact. Retain the same
    /// body through the handoff to driving until the player parks again.
    struct Driver {
        let carID: String
        let seat: SIMD3<Float>
        let sittingDown: Bool
        let mass: Float = 120
        let landingSpeed: Float = 1.35
        var center: SIMD3<Float> { seat + [0,0.14,0] }
    }

    private let scene = SCNScene()
    private let renderer = SCNRenderer(device:MTLCreateSystemDefaultDevice(),options:nil)
    private var chassisByID: [String:Chassis] = [:]
    private var time: Double = 1
    private var barriers = [CityMap.Barrier:SCNNode]()

    struct Street {
        let city: CityMap
        let driving: String?
        let level: Float?

        func reference(for car: Car) -> Float? {
            car.travelHeight ?? (car.id == driving ? level : nil)
        }
    }

    struct Strike {
        let origin, direction: Vec
        let reach: Float
    }
    private(set) var strike: Strike?

    func ride(for id: String) -> CarRide? { chassisByID[id]?.ride }

    override init() {
        super.init()
        let road = SCNNode(geometry:SCNFloor())
        road.physicsBody = .static()
        road.physicsBody?.categoryBitMask = Layer.road
        scene.rootNode.addChildNode(road)
        scene.physicsWorld.timeStep = 1/60
        scene.physicsWorld.contactDelegate = self
        renderer.scene = scene
        renderer.delegate = self
        renderer.isPlaying = true
        SCNTransaction.flush()
        renderer.update(atTime:time)
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let step = Float(scene.physicsWorld.timeStep)
        for chassis in chassisByID.values { chassis.apply(step:step) }
    }

    func renderer(_ renderer: SCNSceneRenderer, didSimulatePhysicsAtTime time: TimeInterval) {
        for chassis in chassisByID.values { chassis.read() }
    }

    func physicsWorld(_ world: SCNPhysicsWorld, didBegin contact: SCNPhysicsContact) {
        record(contact)
    }

    func physicsWorld(_ world: SCNPhysicsWorld, didUpdate contact: SCNPhysicsContact) {
        record(contact)
    }

    private func record(_ contact: SCNPhysicsContact) {
        for (node,other) in [(contact.nodeA,contact.nodeB),(contact.nodeB,contact.nodeA)] {
            guard let id = node.name, let car = chassisByID[id] else { continue }
            car.record(contact,layer:other.physicsBody?.categoryBitMask ?? 0)
        }
    }

    // The vehicle scene has a flat floor. Bring in only nearby cars and
    // static bodies on the same road level, including across bridge spans.
    private func participants(_ cars: [Car], street: Street) -> Set<String> {
        guard street.driving != nil || chassisByID.values.contains(where:{ $0.settling>0 }) else { return [] }
        var ids = Set<String>()
        for car in cars {
            let active = chassisByID[car.id]
            guard car.id == street.driving || (active?.settling ?? 0)>0 else { continue }
            ids.insert(car.id)
            let moving = abs(car.speed)>0.05 || active?.moving == true
            for other in cars where other.id != car.id && (moving || abs(other.speed)>0.05) {
                guard car.overlaps(other,margin:1.5) else { continue }
                let road = street.city.surface(car.position,from:street.reference(for:car))
                guard abs(road-street.city.surface(other.position,from:street.reference(for:other)))<2 else { continue }
                ids.insert(other.id)
            }
        }
        return ids
    }

    private func updateBarriers(_ solids: Set<CityMap.Barrier>) -> Bool {
        var changed = false
        for (solid,node) in barriers where !solids.contains(solid) {
            node.removeFromParentNode()
            barriers.removeValue(forKey:solid)
            changed = true
        }
        for solid in solids where barriers[solid] == nil {
            let box = SCNBox(width:CGFloat(2*solid.half.x),height:2,
                             length:CGFloat(2*solid.half.y),chamferRadius:0)
            let node = SCNNode(geometry:box)
            node.simdPosition = [solid.center.x,1,solid.center.y]
            node.simdEulerAngles = [0,solid.yaw,0]
            let body = SCNPhysicsBody.static()
            body.categoryBitMask = Layer.barrier
            body.collisionBitMask = Layer.vehicle
            body.friction = 0.1
            body.restitution = 0.45
            node.physicsBody = body
            scene.rootNode.addChildNode(node)
            barriers[solid] = node
            changed = true
        }
        return changed
    }

    func step(_ cars: inout [Car], dt: Float, driver: Driver? = nil, street: Street? = nil,
              gates: [GarageGate] = [], controls: (inout Car) -> CarControls?) {
        strike = nil
        guard dt > 0 else { return }
        let nearby = street.map { participants(cars,street:$0) } ?? []
        var solids = Set<CityMap.Barrier>()
        var changed = false
        for i in cars.indices {
            let input = controls(&cars[i])
            let car = cars[i]
            let colliding = nearby.contains(car.id)
            guard input != nil || colliding else { continue }
            if colliding, let street {
                let ground = street.city.surface(car.position,from:street.reference(for:car))
                street.city.barriers(near:car.position,radius:6,level:ground,into:&solids)
                for gate in gates where distance(car.position,gate.bay.center)<6 {
                    let outside = dot(car.position-gate.bay.center,gate.bay.inward)<0
                    guard gate.clearance < car.model.height || (outside && !gate.admits(car.model)) else { continue }
                    let bay = gate.bay
                    solids.insert(.init(center:bay.center,half:[bay.width/2,0.07],
                                        yaw:atan2(-bay.across.y,bay.across.x)))
                }
            }
            let chassis: Chassis
            let load = driver?.carID == car.id ? driver : nil
            let active = chassisByID[car.id]
            if let active, active.hasDriver == (load != nil) {
                chassis = active
                let moved = chassis.position != car.position || chassis.yaw != car.yaw
                if moved || chassis.speed != car.speed {
                    if !moved && car.speed == 0 { chassis.stop() }
                    else { chassis.place(car) }
                    changed = true
                }
            } else {
                chassis = Chassis(car,scene:scene,driver:load,replacing:active)
                chassisByID[car.id] = chassis
                changed = true
            }
            chassis.colliding = colliding
            chassis.beginContacts()
            // The parking brake resists rolling but cannot anchor a struck car.
            chassis.controls = input ?? CarControls(steering:0,drive:0,brake:min(4.5,abs(car.speed)/dt))
            chassis.index = i
        }
        for (id,chassis) in chassisByID where chassis.index == nil {
            chassis.remove(from:scene)
            chassisByID.removeValue(forKey:id)
            changed = true
        }
        // Publish new bodies before the wheel rays run.
        if updateBarriers(solids) || changed { SCNTransaction.flush() }
        time += Double(dt)
        renderer.update(atTime:time)
        for chassis in chassisByID.values {
            guard let i = chassis.index else { continue }
            chassis.index = nil
            let previous = cars[i]
            chassis.update(&cars[i])
            if chassis.colliding, let street {
                finish(&cars[i],from:previous,chassis:chassis,street:street,dt:dt)
            }
        }
    }

    private func finish(_ car: inout Car, from previous: Car, chassis: Chassis, street: Street, dt: Float) {
        chassis.damage(&car,from:previous)
        // Keep displaced cars in contact with the street through the
        // suspension rebound, even if the driver has already moved away.
        if car.id != street.driving {
            if chassis.moving && (car.objective == .wait || chassis.contacts & Layer.vehicle != 0) {
                chassis.settling = 0.45
            } else {
                chassis.settling = max(0,chassis.settling-dt)
            }
        }
        let radius = car.model.halfSize.x-0.05, nose = forward(car.yaw)
        let offset = car.model.halfSize.y-radius-0.07
        if car.id == street.driving && chassis.contacts & Layer.barrier != 0 && abs(previous.speed-car.speed)>=4 {
            let direction = previous.speed > 0 ? nose : -nose
            let reach = radius+0.15+distance(previous.position,car.position)
            let origin = previous.position+direction*offset
            strike = Strike(origin:origin,direction:direction,reach:reach)
        }
        // Map limits have no street colliders.
        for along in [offset,-offset,0] {
            let p = car.position+nose*along
            if !street.city.contains(p,margin:along == 0 ? radius+0.14 : radius) ||
                street.city.surface(p,from:street.reference(for:car))<0 {
                car.position = previous.position
                car.speed = 0
                break
            }
        }
    }
}
