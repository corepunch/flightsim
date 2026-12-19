import Foundation

/// A motion set translates simulation gait into playback slots. The cooker
/// records the source distance and stride markers before stripping root travel.
struct MotionLibrary: Decodable {
    enum Motion: Hashable {
        case idle, walk, run, jump
        case car(CarTransition.Side, CarTransition.Direction)

        var name: String {
            switch self {
            case .idle: "idle"
            case .walk: "walk"
            case .run: "run"
            case .jump: "jump"
            case let .car(side,direction): (direction == .entry ? side.entryTake : side.exitTake).rawValue
            }
        }
    }
    enum Take: String, Decodable {
        case idleMale = "idle-male", idleFemale = "idle-female"
        case jump, carEntry = "car-entry", carExit = "car-exit"
        case carEntryRight = "car-entry-right", carExitRight = "car-exit-right"
        case walk, walkMale = "walk-male", runFemale = "run-female", runMale = "run-male"

        var isCarTransition: Bool {
            switch self {
            case .carEntry, .carExit, .carEntryRight, .carExitRight: true
            default: false
            }
        }
    }

    struct Movement: Decodable {
        let take: Take
        let metresPerSecond: Float
        let strides: Int
        let leftStance: Double

        /// Phase zero is left mid-stance, even for clips with several strides.
        func offset(phase: Double, duration: Double) -> Double {
            (leftStance + phase/Double(strides)).truncatingRemainder(dividingBy:1) * duration
        }
    }

    struct MotionSet: Decodable {
        let idle: Take
        let walk, run: Movement

        func movement(_ motion: Motion) -> Movement? {
            switch motion {
            case .idle, .jump, .car: nil
            case .walk: walk
            case .run: run
            }
        }

        func playback(for gait: Pedestrian.Gait, speed: Float, scale: Float) -> (motion: Motion, rate: Float) {
            switch gait {
            case .idle: return (.idle,1)
            case .run: return (.run,min(1.6,abs(speed)/(scale*run.metresPerSecond)))
            case .walk: return (.walk,abs(speed)/(scale*walk.metresPerSecond))
            }
        }
    }

    let male, female: MotionSet
    let jump: Take

    func motions(for appearance: Appearance) -> MotionSet {
        switch appearance {
        case .player, .street, .local: return male
        case .woman: return female
        }
    }

    static func load(from directory: URL) throws -> Self {
        let data = try Data(contentsOf:directory.appendingPathComponent("motions.json"))
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Self {
        let library = try JSONDecoder().decode(Self.self,from:data)
        guard library.jump == .jump,
              library.male.idle == .idleMale, library.male.walk.take == .walkMale, library.male.run.take == .runMale,
              library.female.idle == .idleFemale, library.female.walk.take == .walk, library.female.run.take == .runFemale,
              [library.male.walk,library.male.run,library.female.walk,library.female.run].allSatisfy({
                  $0.metresPerSecond > 0 && $0.strides > 0 && (0..<1).contains($0.leftStance)
              })
        else { throw CocoaError(.fileReadCorruptFile) }
        return library
    }
}
