import Foundation

/// Three bits per perimeter zone and two for the roof. Zero is intact. The
/// RawRepresentable Codable conformance encodes just the unsigned integer.
struct CarDamage: RawRepresentable, Codable, Equatable {
    enum Zone: Int {
        case nose = 0, leftFront = 3, rightFront = 6
        case tail = 9, leftRear = 12, rightRear = 15
        case frontLeftDoor = 18, frontRightDoor = 21, rearLeftDoor = 24, rearRightDoor = 27
    }

    private(set) var rawValue: UInt32

    init(rawValue: UInt32 = 0) { self.rawValue = rawValue }

    subscript(zone: Zone) -> Int { Int(rawValue >> zone.rawValue & 7) }

    var roof: Int { Int(rawValue >> 30) }

    mutating func strikeRoof(deltaSpeed: Float) {
        guard deltaSpeed >= 2.7 else { return }
        let steps = 1 + Int(min(2,(deltaSpeed-2.7)/2.3))
        rawValue += UInt32(min(3-roof,steps)) << 30
    }

    /// A crushed fender can lift the latch but leaves the cowl hinges intact.
    var hood: Int { max(self[.nose],min(6,max(self[.leftFront],self[.rightFront]))) }
    var driverDoorGone: Bool { self[.frontLeftDoor] == 7 }

    // The driver's seat is just ahead of the center pillar, even on vans.
    static func pillar(_ model: CarModel) -> Float { model.seat.z + 0.1 }

    /// Local X points right, negative Z forward. Use the face normal to
    /// distinguish hitting an end from clipping a fender broadside.
    mutating func strike(at point: Vec, normal: Vec, deltaSpeed: Float, model: CarModel) {
        guard deltaSpeed >= 2.7 else { return }
        let left = point.x < 0
        let zone: Zone
        if abs(normal.y) >= abs(normal.x) {
            let center = abs(point.x) < model.halfSize.x*0.45
            if point.y < 0 { zone = center ? .nose : left ? .leftFront : .rightFront }
            else { zone = center ? .tail : left ? .leftRear : .rightRear }
        } else if point.y < model.hinge.y {
            zone = left ? .leftFront : .rightFront
        } else if point.y < Self.pillar(model) {
            zone = left ? .frontLeftDoor : .frontRightDoor
        } else if point.y < Self.pillar(model) + 1.15 {
            zone = left ? .rearLeftDoor : .rearRightDoor
        } else {
            zone = left ? .leftRear : .rightRear
        }
        let steps = 1 + Int(min(6,(deltaSpeed-2.7)/1.15))
        // Reserve the last nose level for another heavy frontal impact
        // after the hood has already buckled. Keep the four-byte save format.
        let limit = zone == .nose && (self[zone] < 5 || deltaSpeed < 9.6) ? 6 : 7
        let increase = min(max(0,limit-self[zone]),steps)
        rawValue += UInt32(increase) << zone.rawValue
    }
}
