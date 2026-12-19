import Foundation
import SceneKit

let args = Array(CommandLine.arguments.dropFirst())
guard let path = args.first, args.count == 1 || (args.count == 2 && args[1] == "--require-combat") else {
    fatalError("Usage: swift check-tactics-soldier.swift MODEL_DIRECTORY [--require-combat]")
}
let directory = URL(fileURLWithPath: path, isDirectory: true)
let standard = ["idle", "move", "attack"]
let additional = ["ready", "hit", "death"]
let requireCombat = args.contains("--require-combat")
let poses = standard + additional.filter {
    requireCombat || FileManager.default.fileExists(atPath: directory.appendingPathComponent("tactics-soldier-\($0).usdz").path)
}

func descendants(_ node: SCNNode) -> [SCNNode] {
    [node] + node.childNodes.flatMap(descendants)
}

var armatureNames: [String?]?
let bodies = ["idle", "corporal", "Bulwark", "Relay", "Riptide", "Warden"]
for pose in poses + Array(bodies.dropFirst()) {
    let source = try SCNScene(url: directory.appendingPathComponent("tactics-soldier-\(pose).usdz"), options: [
        .animationImportPolicy: SCNSceneSource.AnimationImportPolicy.playUsingSceneTimeBase.rawValue
    ])
    guard let rig = source.rootNode.childNode(withName: "Armature", recursively: true) else {
        fatalError("Missing Armature in \(pose)")
    }
    let names = descendants(rig).map(\.name)
    precondition(names.count == 66, "Inconsistent clip hierarchy")
    if let reference = armatureNames {
        precondition(names == reference, "Clip joint names or order do not match the armor")
    } else {
        armatureNames = names
    }
    if poses.contains(pose) {
        guard let key = rig.animationKeys.first,
              let animation = rig.animationPlayer(forKey: key)?.animation,
              animation.duration > 0.2 else {
            fatalError("Invalid motion in \(pose)")
        }
        if pose == "move" {
            precondition(abs(animation.duration - 22.0 / 30.0) < 0.001, "Expected the Standard Run cycle")
        }
        print("\(pose): \(animation.duration)s")
    }
    if bodies.contains(pose) {
        for root in [source.rootNode, source.rootNode.clone()] {
            let ids = Set(descendants(root).map(ObjectIdentifier.init))
            guard let mesh = root.childNode(withName: "Armor", recursively: true),
                  let skin = mesh.skinner, skin.bones.count == 65,
                  skin.bones.allSatisfy({ ids.contains(ObjectIdentifier($0)) }),
                  mesh.geometry?.firstMaterial?.diffuse.contents != nil
            else {
                fatalError("Incomplete armor skin or atlas")
            }
            precondition(root.childNode(withName: "Shoulder_R", recursively: true) != nil)
            precondition(root.childNode(withName: "RightHand", recursively: true) != nil)
        }
        print("\(pose) armor and clone passed")
    }
}
