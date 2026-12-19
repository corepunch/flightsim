import Foundation
import SceneKit

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: swift check-tactics-soldier.swift MODEL_DIRECTORY")
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func descendants(_ node: SCNNode) -> [SCNNode] {
    [node] + node.childNodes.flatMap(descendants)
}

for pose in ["idle", "move", "attack"] {
    let source = try SCNScene(url: directory.appendingPathComponent("tactics-soldier-\(pose).usdz"), options: [
        .animationImportPolicy: SCNSceneSource.AnimationImportPolicy.playUsingSceneTimeBase.rawValue
    ])
    guard let rig = source.rootNode.childNode(withName: "Armature", recursively: true),
          let key = rig.animationKeys.first,
          let animation = rig.animationPlayer(forKey: key)?.animation,
          animation.duration > 0.2
    else {
        fatalError("Invalid Armature or motion in \(pose)")
    }
    precondition(descendants(rig).count == 66, "Inconsistent clip hierarchy")
    if pose == "move" {
        precondition(abs(animation.duration - 22.0 / 30.0) < 0.001, "Expected the Standard Run cycle")
    }
    if pose == "idle" {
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
        }
    }
    print("\(pose): \(animation.duration)s")
}
