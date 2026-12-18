import Foundation
@testable import HarborSimulation

struct FlightChecks {
    static func check() {
        let dt: Float = 1 / 60
        let spawn = HarborRunway.start
        var trainer = HarborAircraft(position: spawn, yaw: HarborRunway.heading)

        func demand(_ condition: @autoclosure () -> Bool, _ why: String) {
            guard condition() else {
                fatalError("\(why); pos=\(trainer.position) height=\(trainer.height) yaw=\(trainer.yaw) speed=\(trainer.speed) pitch=\(trainer.pitch) bank=\(trainer.roll)")
            }
        }
        func wait(_ ticks: Int, for condition: () -> Bool, intent: () -> Intent) -> Bool {
            for _ in 0..<ticks {
                if condition() { return true }
                trainer.step(intent(), dt: dt)
            }
            return condition()
        }
        func flight(heading: Float, altitude: Float, power: Float = 0) -> Intent {
            let error = shortAngle(heading + HarborRunway.heading - trainer.yaw)
            let steer = clamp(error * 2.8, -1, 1)
            let pitch = clamp((altitude - trainer.height) * 0.19, -0.75, 0.75)
            return Intent(move: Vec(steer, pitch), gas: max(power, 0), brake: max(-power, 0))
        }

        for _ in 0..<120 { trainer.step(Intent(), dt: dt) }
        demand(trainer.grounded && trainer.speed == 0 && trainer.position == spawn, "Parked aircraft crept")

        demand(wait(350, for: { !trainer.grounded }, intent: { Intent(move: Vec(0, 0.58), gas: 1) }), "No runway takeoff")
        let wheelsUp = trainer.position
        demand(trainer.speed >= HarborRunway.takeoffSpeed && trainer.speed < 21, "Takeoff reset taxi momentum")
        demand(dot(wheelsUp-spawn,HarborRunway.along) > 20 && HarborRunway.contains(wheelsUp), "Takeoff was not a runway roll")
        var ahead: Float { dot(trainer.position-spawn,HarborRunway.along) }
        var lateral: Float { dot(trainer.position-spawn,HarborRunway.across) }
        var turn: Float { trainer.yaw-HarborRunway.heading }
        demand(wait(750, for: { ahead > 114 && trainer.height > 32 }, intent: { flight(heading:0, altitude:41, power:0.14) }), "Shared flight did not climb above the skyline")

        demand(wait(550, for: { abs(shortAngle(turn - .pi/2)) < 0.045 }, intent: { flight(heading:.pi/2, altitude:41) }), "Could not bank right")
        demand(wait(650, for: { lateral > 134 }, intent: { flight(heading:.pi/2, altitude:41) }), "Did not reach crosswind leg")
        demand(trainer.height > 34, "Lost roof clearance over the city")
        demand(wait(550, for: { abs(shortAngle(turn - .pi)) < 0.045 }, intent: { flight(heading:.pi, altitude:41) }), "Could not turn downwind")
        demand(wait(1050, for: { ahead < -39 }, intent: { flight(heading:.pi, altitude:39) }), "Did not return downwind of runway")
        demand(wait(550, for: { abs(shortAngle(turn + .pi/2)) < 0.045 }, intent: { flight(heading:-.pi/2, altitude:24) }), "Could not turn onto base")
        demand(wait(600, for: { lateral < 45 }, intent: { flight(heading:-.pi/2, altitude:16) }), "Could not set up final")
        demand(wait(550, for: { abs(shortAngle(turn)) < 0.055 }, intent: { flight(heading:0, altitude:13, power:-0.17) }), "Could not line up on final")
        demand(wait(550, for: { ahead > -13 }, intent: {
            let correction = clamp(-lateral * 0.048, -0.3, 0.3)
            return flight(heading: correction, altitude: 10, power: -0.16)
        }), "Did not enter final approach")
        demand(wait(600, for: { trainer.grounded }, intent: {
            let correction = clamp(-lateral * 0.06, -0.29, 0.29)
            return flight(heading: correction, altitude: -0.2, power: -0.18)
        }), "Touchdown was not accepted")
        demand(HarborRunway.contains(trainer.position) && trainer.height == 0 && trainer.speed > 5, "Touchdown did not preserve rollout")
        demand(wait(220, for: { trainer.speed < 0.08 }, intent: { Intent(brake: 1) }), "Unable to brake after landing")
        demand(HarborRunway.contains(trainer.position), "Runway overrun after touchdown")
        print("PASS: runway taxi, momentum-preserving liftoff, shared-ShipMove circuit, aligned touchdown, grounded rollout and brake.")

        var offStrip = HarborAircraft(position: Vec(0, 25), yaw: 0)
        for _ in 0..<280 { offStrip.step(Intent(move: Vec(0, 1), gas: 1), dt:dt) }
        demand(offStrip.grounded && offStrip.height == 0, "Off-strip rotation got airborne")
        var blocked = HarborAircraft(position: spawn, yaw: HarborRunway.heading)
        for _ in 0..<160 {
            blocked.step(Intent(gas: 1), dt:dt, canOccupy: { _, _ in false })
        }
        demand(blocked.position == spawn && blocked.speed == 0, "Ground collision leaked motion")
        print("PASS: off-strip rotation rejected and world collision callback honored.")
    }
}
