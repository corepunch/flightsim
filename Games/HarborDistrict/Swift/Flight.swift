import Foundation

enum HarborRunway {
    static let centerX: Float = -109
    static let halfWidth: Float = 6.5
    static let halfLength: Float = 108
    static let takeoffSpeed: Float = 20

    static func contains(_ point: Vec, margin: Float = 0) -> Bool {
        abs(point.x - centerX) <= halfWidth + margin && abs(point.y) <= halfLength + margin
    }
}

struct HarborAircraft {
    private(set) var position: Vec
    private(set) var yaw: Float
    private(set) var height: Float = 0
    private(set) var pitch: Float = 0
    private(set) var roll: Float = 0
    private(set) var speed: Float = 0
    private(set) var grounded = true
    private(set) var landingAssist = false
    private var airborne: ShipMoveState?
    private static let rotateHeight: Float = 0.14
    private static let touchdownSpeed: Float = 30
    private static let alignmentCos: Float = 0.94

    init(position: Vec, yaw: Float) {
        self.position = position
        self.yaw = yaw
    }

    /// The local mode can supply a clearance test against its own terrain and
    /// building footprints. No aircraft construct depends on the map renderer.
    mutating func step(_ intent: Intent, dt: Float, canOccupy: ((Vec, Float) -> Bool)? = nil) {
        guard dt.isFinite, dt > 0 else { return }
        let dt = min(dt, 1.0 / 30)
        let steer = clamp(intent.move.x, -1, 1)
        let climb = clamp(intent.move.y, -1, 1)
        let gas = clamp(intent.gas, 0, 1)
        let brake = clamp(intent.brake, 0, 1)
        landingAssist = false
        if var state = airborne {
            let trim = clamp(0.65 + gas * 0.35 - brake * 0.39, 0, 1)
            HarborFlightAdvance(&state, steer, climb, trim, dt)
            let frame = HarborFlightRead(&state)
            let destination = Vec(frame.x, frame.z)
            if frame.height <= 0 {
                let gentle = frame.climbRate >= -5.8 && abs(frame.roll) < 0.23 &&
                    abs(frame.pitch) < 0.23 && frame.speed <= Self.touchdownSpeed
                let aligned = abs(cos(frame.yaw)) > Self.alignmentCos
                if gentle && aligned && HarborRunway.contains(destination) &&
                    (canOccupy?(destination, 0) ?? true) {
                    position = destination
                    yaw = frame.yaw
                    speed = frame.speed
                    height = 0
                    pitch = 0
                    roll = 0
                    airborne = nil
                    grounded = true
                    return
                }
                // The arcade trainer prevents an off-strip touchdown. It leaves
                // horizontal position/heading intact so the pilot must realign.
                state.origin.y = 0.62
                state.velocity.y = max(1.7, state.velocity.y)
                landingAssist = true
            }
            if canOccupy?(destination, state.origin.y) == false {
                // Refuse the obstructed step, but keep the integrator's current
                // orientation so the player can climb or turn away.
                state.origin = SIMD3(position.x, height, position.y)
                state.velocity *= 0.28
                state.velocity.y = max(state.velocity.y, 0)
            }
            let accepted = HarborFlightRead(&state)
            position = Vec(accepted.x, accepted.z)
            yaw = accepted.yaw
            height = accepted.height
            pitch = accepted.pitch
            roll = accepted.roll
            speed = accepted.speed
            airborne = state
            return
        }

        let onStrip = HarborRunway.contains(position, margin: 0.4)
        let traction: Float = onStrip ? 1 : 0.55
        speed = clamp(speed + (gas * 9.3 * traction - brake * 15 - 1.2 - speed * 0.045) * dt, 0, 32)
        yaw = shortAngle(yaw + steer * min(1, speed / 3) * (1.35 / (1 + speed * 0.13)) * dt)
        let destination = position + forward(yaw) * speed * dt
        if canOccupy?(destination, 0) == false {
            speed = 0
        } else {
            position = destination
        }

        if HarborRunway.contains(position) && abs(cos(yaw)) > Self.alignmentCos &&
            speed >= HarborRunway.takeoffSpeed && climb >= 0.20 {
            height = Self.rotateHeight
            pitch = 0.17
            airborne = HarborFlightBegin(position.x, position.y, height, yaw, pitch, speed)
            grounded = false
        }
    }
}
