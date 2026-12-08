import AppKit
import Foundation
import Metal
import SceneKit
import simd

let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Models", isDirectory: true)
let actors = ["soldier": 62]
let states = ["idle", "move", "attack"]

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

func load(_ actor: String, _ clip: String) throws -> SCNScene {
    let path = directory.appendingPathComponent("\(actor)-\(clip)").appendingPathExtension("usdz")
    return try SCNScene(url: path, options: [
        .animationImportPolicy: SCNSceneSource.AnimationImportPolicy.playUsingSceneTimeBase.rawValue
    ])
}

func armature(_ root: SCNNode) -> SCNNode {
    guard let node = root.childNode(withName: "Armature", recursively: true) else {
        fatalError("SceneKit model lacks an armature")
    }
    return node
}

func importedClip(_ scene: SCNScene) -> SCNAnimation {
    let arm = armature(scene.rootNode)
    guard let name = arm.animationKeys.first, let animation = arm.animationPlayer(forKey: name)?.animation else {
        fatalError("SceneKit skeleton lacks an imported clip")
    }
    return animation
}

for (actor, boneCount) in actors.sorted(by: { $0.key < $1.key }) {
    for clip in states {
        let scene = try load(actor, clip)
        let skin = hierarchy(scene.rootNode).compactMap(\.skinner)
        precondition(!skin.isEmpty && skin.allSatisfy { $0.bones.count == boneCount }, "Wrong skinning: \(actor)/\(clip)")
        precondition(importedClip(scene).duration > 0.2, "Empty animation: \(actor)/\(clip)")
    }
    let scene = try load(actor, "idle")
    let clone = scene.rootNode.clone()
    let nodeIDs = Set(hierarchy(clone).map(ObjectIdentifier.init))
    let skins = hierarchy(clone).compactMap(\.skinner)
    precondition(!skins.isEmpty && skins.flatMap(\.bones).allSatisfy { nodeIDs.contains(ObjectIdentifier($0)) })
    print("\(actor): \(boneCount) bones, three animations, independent clone skinning")
}

let idleScene = try load("soldier", "idle")
let moveScene = try load("soldier", "move")
let attackScene = try load("soldier", "attack")
let stage = SCNScene()
let movingRig = idleScene.rootNode.clone()
let attackingRig = idleScene.rootNode.clone()
stage.rootNode.addChildNode(movingRig)
stage.rootNode.addChildNode(attackingRig)
let movingArm = armature(movingRig)
let attackingArm = armature(attackingRig)
movingArm.removeAllAnimations()
attackingArm.removeAllAnimations()
let running = SCNAnimationPlayer(animation: importedClip(moveScene))
let attack = SCNAnimationPlayer(animation: importedClip(attackScene))
movingArm.addAnimationPlayer(running, forKey: "move")
attackingArm.addAnimationPlayer(attack, forKey: "attack")
running.play()
attack.play()
attackingRig.position.x = 2
let camera = SCNNode()
camera.camera = SCNCamera()
camera.position = SCNVector3(3, 2, 4.5)
camera.look(at: SCNVector3(0, 0.8, 0))
stage.rootNode.addChildNode(camera)
guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
let renderer = SCNRenderer(device: device, options: nil)
renderer.scene = stage
renderer.pointOfView = camera
renderer.autoenablesDefaultLighting = true
stage.background.contents = NSColor.black

func sample(at time: TimeInterval) -> (foot: SIMD3<Float>, wrist: SIMD3<Float>) {
    renderer.sceneTime = time
    renderer.update(atTime: time)
    let image = renderer.snapshot(atTime: time, with: CGSize(width: 96, height: 96), antialiasingMode: .none)
    precondition(image.tiffRepresentation != nil, "No rendered image; verify Metal access")
    let foot = movingArm.childNode(withName: "Foot_L", recursively: true)!.presentation.simdWorldPosition
    let wrist = attackingArm.childNode(withName: "Wrist_R", recursively: true)!.presentation.simdWorldPosition
    return (foot, wrist)
}

let start = sample(at: 0)
let followThrough = sample(at: 0.2)
precondition(simd_distance(start.foot, followThrough.foot) > 0.15, "Move clip didn't animate the cloned foot")
precondition(simd_distance(start.wrist, followThrough.wrist) > 0.025, "Attack clip didn't animate the other clone")
print("SceneKit rendered independent move and attack poses in two cloned soldier rigs")
