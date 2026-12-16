import SceneKit
import Metal

/// The road frame follows the surveyed street or bridge in CityRenderer.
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
    private let height: Float
    private let model: CarModel
    private static let curbMass: Float = 1450

    init(_ car: Car, scene: SCNScene, driver: CarPhysics.Driver?, replacing previous: Chassis?) {
        hasDriver = driver != nil
        model = car.model
        height = 0.52+model.lift
        let box = SCNBox(width:CGFloat(2*model.halfSize.x-0.08),height:0.68,
                         length:CGFloat(2*model.halfSize.y-0.38),chamferRadius:0.12)
        body = SCNPhysicsBody(type:.dynamic,shape:SCNPhysicsShape(geometry:box,options:nil))
        let mass = Self.curbMass + (driver?.mass ?? 0)
        body.mass = CGFloat(mass)
        if let driver {
            massOffset = (driver.center - [0,height,0])*(driver.mass/mass)
        } else {
            massOffset = .zero
        }
        body.centerOfMassOffset = SCNVector3(massOffset)
        body.damping = 0.02
        body.angularDamping = 0.6
        body.allowsResting = false
        body.categoryBitMask = 2
        body.collisionBitMask = 1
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
        let velocity = forward(yaw)*speed
        body.velocity = SCNVector3(SIMD3<Float>(velocity.x,0,velocity.y))
        body.angularVelocity = SCNVector4Zero
    }

    func stop() {
        // Parking from a slow roll must preserve the loaded ride height.
        speed = 0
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
        speed = dot(Vec(Float(v.x),Float(v.z)),forward(yaw))
    }

    func update(_ car: inout Car) {
        // Ignore small changes in velocity as the brakes settle at rest.
        if controls.drive == 0 && abs(speed) < 0.015 {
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
final class CarPhysics: NSObject, SCNSceneRendererDelegate {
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

    func ride(for id: String) -> CarRide? { chassisByID[id]?.ride }

    override init() {
        super.init()
        let road = SCNNode(geometry:SCNFloor())
        road.physicsBody = .static()
        scene.rootNode.addChildNode(road)
        scene.physicsWorld.timeStep = 1/60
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

    func step(_ cars: inout [Car], dt: Float, driver: Driver? = nil, controls: (inout Car) -> CarControls?) {
        guard dt > 0 else { return }
        var changed = false
        for i in cars.indices {
            guard let input = controls(&cars[i]) else { continue }
            let car = cars[i]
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
            chassis.controls = input
            chassis.index = i
        }
        for (id,chassis) in chassisByID where chassis.index == nil {
            chassis.remove(from:scene)
            chassisByID.removeValue(forKey:id)
            changed = true
        }
        // Publish new bodies and collision corrections before the wheel rays run.
        if changed { SCNTransaction.flush() }
        time += Double(dt)
        renderer.update(atTime:time)
        for chassis in chassisByID.values {
            if let i = chassis.index { chassis.update(&cars[i]) }
            chassis.index = nil
        }
    }
}
