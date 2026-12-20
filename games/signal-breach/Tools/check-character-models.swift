import AppKit
import Foundation
import SceneKit
import simd

let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Models", isDirectory: true)

func hierarchy(_ root: SCNNode) -> [SCNNode] {
    [root] + root.childNodes.flatMap(hierarchy)
}

for (actor, boneCount) in [("Skitter", 5), ("Sentry", 5), ("Titan", 13), ("Roller", 1)] {
    let url = directory.appendingPathComponent(actor).appendingPathExtension("usdz")
    let source = try SCNScene(url: url)
    let nodeIDs = Set(hierarchy(source.rootNode).map(ObjectIdentifier.init))
    guard let armor = source.rootNode.childNode(withName: "Armor", recursively: true), let skin = armor.skinner else {
        fatalError("Missing skinned armor: \(actor)")
    }
    precondition(skin.bones.count == boneCount && skin.bones.allSatisfy { nodeIDs.contains(ObjectIdentifier($0)) },
                 "Unexpected skeleton: \(actor)")
    precondition(armor.geometry?.firstMaterial?.diffuse.contents != nil, "Missing atlas: \(actor)")
    print("\(actor): \(boneCount) bones and diffuse atlas")
}
