import Foundation

typealias Vec = SIMD2<Float>

enum MissionKind: String, Codable { case talk, drive, arrive, board, photo }
struct MissionDefinition: Codable {
    let id: String
    let title: String
    let steps: [MissionStep]
}
struct MissionStep: Codable {
    let kind: MissionKind
    let objective: String
    var showPrompt: Bool?
    var target: String?
    var zone: Vec?
    var radius: Float?
    var requireVehicle: Bool?
    var requirePassenger: String?
    var stop: Bool?
    var boardOnComplete: String?
    var dropOnComplete: String?
}
enum WorldEvent {
    case talked(String)
    case entered(String)
    case positioned(Vec, inVehicle: Bool, speed: Float, passengers: Set<String>)
    case boarded(String)
    case photographed(Set<String>)
}
struct MissionLog {
    let definitions: [MissionDefinition]
    private(set) var missionIndex = 0
    private(set) var stepIndex = 0
    private(set) var stepBeganAt: Float = 0
    var mission: MissionDefinition? { definitions.indices.contains(missionIndex) ? definitions[missionIndex] : nil }
    var step: MissionStep? { mission.flatMap { $0.steps.indices.contains(stepIndex) ? $0.steps[stepIndex] : nil } }

    func prompt(at time: Float) -> String? {
        guard let step, step.showPrompt == true, time - stepBeganAt < 4 else { return nil }
        return step.objective
    }

    mutating func record(_ event: WorldEvent, at time: Float) -> Bool {
        guard let step else { return false }
        let matches: Bool
        switch (step.kind, event) {
        case (.talk, .talked(let id)): matches = id == step.target
        case (.drive, .entered(let id)): matches = step.target == nil || step.target == id
        case (.arrive, .positioned(let p, let driving, let speed, let passengers)):
            matches = (step.requireVehicle == nil || step.requireVehicle == driving)
                && step.zone.map { distance(p, $0) <= (step.radius ?? 5) } == true
                && (step.stop != true || abs(speed) < 2)
                && (step.requirePassenger.map(passengers.contains) ?? true)
        case (.board, .boarded(let id)): matches = id == step.target
        case (.photo, .photographed(let seen)):
            matches = step.target.map(seen.contains) ?? false
        default: matches = false
        }
        guard matches else { return false }
        stepBeganAt = time
        stepIndex += 1
        if let mission, stepIndex == mission.steps.count { stepIndex = 0; missionIndex += 1 }
        return true
    }
}
enum MissionContentError: Error { case duplicateOrEmpty, invalidStep(String) }
func decodeMissions(_ data: Data, actors: Set<String>, cars: Set<String>, allowEmpty: Bool = false) throws -> [MissionDefinition] {
    let missions = try JSONDecoder().decode([MissionDefinition].self, from: data)
    guard allowEmpty || !missions.isEmpty, Set(missions.map(\.id)).count == missions.count,
          missions.allSatisfy({ !$0.id.isEmpty && !$0.title.isEmpty && !$0.steps.isEmpty })
    else { throw MissionContentError.duplicateOrEmpty }
    for mission in missions {
        for step in mission.steps {
            let valid: Bool
            switch step.kind {
            case .talk, .board, .photo: valid = step.target.map(actors.contains) ?? false
            case .drive: valid = step.target.map(cars.contains) ?? true
            case .arrive: valid = step.zone.map { $0.x.isFinite && $0.y.isFinite } == true
                && step.radius.map { $0.isFinite && $0 > 0 } != false
            }
            let references = [step.requirePassenger,step.boardOnComplete,step.dropOnComplete].compactMap { $0 }
            guard valid && !step.objective.isEmpty && references.allSatisfy(actors.contains) else { throw MissionContentError.invalidStep(mission.id) }
        }
    }
    return missions
}
