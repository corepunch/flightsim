import Foundation
import JavaScriptCore

private struct QuestCookError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@main
struct CookQuests {
    static func main() {
        do {
            let args = CommandLine.arguments
            guard args.count == 3 else { throw QuestCookError("Expected author.js and stock missions JSON") }
            let source = URL(fileURLWithPath: args[1])
            guard let context = JSContext() else { throw QuestCookError("Could not start JavaScriptCore") }
            var exception: String?
            context.exceptionHandler = { _, value in exception = value?.toString() ?? "Unknown JavaScript error" }
            let stringify = context.evaluateScript("JSON.stringify")
            guard let script = String(data: try readBounded(source, limit: 65_536), encoding: .utf8) else {
                throw QuestCookError("Quest script must use UTF-8")
            }
            // No host objects, filesystem, network, or import callbacks.
            let value = context.evaluateScript(script, withSourceURL: source)
            if let exception { throw QuestCookError("JavaScript: \(exception)") }
            guard let value, value.isArray,
                  let json = stringify?.call(withArguments: [value]),
                  !json.isUndefined, let encoded = json.toString() else {
                throw QuestCookError("The script's final value must be an array of quest definitions")
            }
            if let exception { throw QuestCookError("JavaScript: \(exception)") }
            let input = Data(encoded.utf8)
            guard input.count <= 131_072 else { throw QuestCookError("Quest output exceeds 128 KiB") }
            guard let custom = try JSONSerialization.jsonObject(with: input) as? [[String:Any]],
                  !custom.isEmpty, custom.count <= 32 else {
                throw QuestCookError("A quest pack needs 1–32 quests")
            }
            let missionKeys: Set<String> = ["id", "title", "steps"]
            let stepKeys: Set<String> = ["kind", "objective", "showPrompt", "target", "zone", "radius",
                "requireVehicle", "requirePassenger", "stop", "boardOnComplete", "dropOnComplete"]
            for mission in custom {
                let id = (mission["id"] as? String) ?? "<missing id>"
                guard Set(mission.keys) == missionKeys,
                      let steps = mission["steps"] as? [[String:Any]], !steps.isEmpty, steps.count <= 48 else {
                    throw QuestCookError("\(id): expected id, title and 1–48 steps")
                }
                for (i,step) in steps.enumerated() {
                    let unknown = Set(step.keys).subtracting(stepKeys).sorted()
                    if !unknown.isEmpty { throw QuestCookError("\(id), step \(i+1): unknown field(s) \(unknown.joined(separator: ", "))") }
                }
            }
            let stock = try readBounded(URL(fileURLWithPath: args[2]), limit: 131_072)
            do {
                let world = try World(content: stock)
                try world.installQuestPack(input)
            }
            catch { throw QuestCookError("Game rejected quest content: \(error)") }
            let canonical = try JSONSerialization.data(withJSONObject: custom, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            FileHandle.standardOutput.write(canonical + Data([10]))
        } catch {
            FileHandle.standardError.write(Data("Quest pack: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func readBounded(_ url: URL, limit: Int) throws -> Data {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw QuestCookError("Expected a regular file: \(url.lastPathComponent)")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw QuestCookError("\(url.lastPathComponent) exceeds \(limit) bytes") }
        return data
    }
}
