import Foundation
import SceneKit
import simd

/// Cooked art never owns a world actor's position, collision, or route.
final class HarborPeople {
    typealias Motion = MotionLibrary.Motion
    typealias Take = MotionLibrary.Take

    struct Recipe {
        let template: SCNNode
        let clips: [Motion:SCNAnimation]
        let scale, floor: Float
        let motions: MotionLibrary.MotionSet
    }

    static let bundled = HarborPeople()
    private var recipes: [Appearance:Recipe] = [:]
    private var tried = Set<Appearance>()

    func make(_ appearance: Appearance) -> HarborPedestrian? {
        if tried.insert(appearance).inserted {
            do {
                recipes[appearance] = try load(appearance)
            } catch {
                NSLog("Harbor character %@: %@",appearance.rawValue,String(describing:error))
            }
        }
        return recipes[appearance].flatMap(HarborPedestrian.init)
    }

    // Load each motion once. All four models use the same joint paths and bind.
    private static let library = Result { try MotionLibrary.load(from:resourceDirectory()) }
    private var clips: [Take:SCNAnimation] = [:]

    private static func resourceDirectory() throws -> URL {
        let relative = "Games/HarborDistrict/Data/People"
        let roots = [Bundle.main.resourceURL,URL(fileURLWithPath:FileManager.default.currentDirectoryPath)]
        guard let directory = roots.compactMap({$0?.appendingPathComponent(relative)})
            .first(where:{FileManager.default.fileExists(atPath:$0.appendingPathComponent("motions.json").path)})
        else { throw CocoaError(.fileNoSuchFile) }
        return directory
    }

    private func clip(_ motion: Take, in directory: URL) throws -> SCNAnimation {
        if let clip = clips[motion] { return clip }
        let driving = motion.isCarTransition
        let prefix = driving ? "" : "mixamo-"
        let world = try SCNScene(url:directory.appendingPathComponent("\(prefix)\(motion.rawValue).usdz"),options:[
            .animationImportPolicy:SCNSceneSource.AnimationImportPolicy.playUsingSceneTimeBase.rawValue
        ])
        guard let rig = world.rootNode.childNode(withName:"Armature",recursively:true),
              let key = rig.animationKeys.first,
              let clip = rig.animationPlayer(forKey:key)?.animation, clip.duration > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        clip.repeatCount = motion == .jump || driving ? 1 : .infinity
        if driving {
            clip.isRemovedOnCompletion = false
            clip.fillsForward = true
        }
        // Blend complete independently clocked players ourselves. An
        // animation's built-in fade can blend against the bind T-pose.
        clip.blendInDuration = 0
        clip.blendOutDuration = 0
        // The host leaves sceneTime at zero. Idle uses the render clock,
        // while walking and running sample the distance clock below.
        clip.usesSceneTimeBase = false
        clips[motion] = clip
        return clip
    }

    private func load(_ appearance: Appearance) throws -> Recipe {
        let directory = try Self.resourceDirectory()
        let library = try Self.library.get()
        let motions = library.motions(for:appearance)
        var imported: [Motion:SCNAnimation] = [:]
        imported[.idle] = try clip(motions.idle,in:directory)
        imported[.walk] = try clip(motions.walk.take,in:directory)
        imported[.run] = try clip(motions.run.take,in:directory)
        if appearance == .player {
            imported[.jump] = try clip(library.jump,in:directory)
            for side in CarTransition.Side.allCases {
                imported[.car(side,.entry)] = try clip(side.entryTake,in:directory)
                imported[.car(side,.exit)] = try clip(side.exitTake,in:directory)
            }
        }
        let model = directory.appendingPathComponent("\(appearance.rawValue).usdz")
        let template = try SCNScene(url:model).rootNode
        guard let skeleton = template.childNode(withName:"Armature",recursively:true),
              skeleton.childNode(withName:"LeftFoot",recursively:true) != nil
        else { throw CocoaError(.fileReadCorruptFile) }
        // Uniform scale is a world-space presentation choice. It does not
        // change joint proportions or edit the clip. All soles bind at y=0.
        let height: Float = switch appearance {
        case .player: 1.79
        case .street: 1.83
        case .woman: 1.67
        case .local: 1.74
        }
        let scale = height / 1.82
        return Recipe(template:template,clips:imported,scale:scale,floor:0,motions:motions)
    }
}

/// Each instance clones the rig before installing an independent animation player.
final class HarborPedestrian {
    let node: SCNNode
    let skeleton: SCNNode
    private let clips: [HarborPeople.Motion:SCNAnimation]
    private let motions: MotionLibrary.MotionSet
    private var current: HarborPeople.Motion?
    private typealias Motion = HarborPeople.Motion
    private var players: [Motion:SCNAnimationPlayer] = [:]
    private var startWeights: [Motion:Float] = [:]
    private var weights: [Motion:Float] = [:]
    private static let fadeDuration: Float = 0.14
    private var fadeElapsed = fadeDuration
    private var visible = true
    private var phase: Double = 0

    init?(_ recipe: HarborPeople.Recipe) {
        node = recipe.template.clone()
        guard let rig = node.childNode(withName:"Armature",recursively:true) else { return nil }
        skeleton = rig
        clips = recipe.clips
        motions = recipe.motions
        node.simdScale = SIMD3<Float>(repeating:recipe.scale)
        node.simdPosition.y = recipe.floor
        node.simdEulerAngles.y = .pi // Mixamo forward +Z, Harbor actor forward -Z.
        node.name = "Harbor:character"
        apply(gait:.idle,speed:0)
    }

    private func key(_ motion: Motion) -> String { "Harbor:locomotion:" + motion.name }

    private func transition(to motion: Motion) {
        guard let clip = clips[motion] else { return }
        if case .car(let nextSide,_) = motion,
           case .car(let previousSide,_) = current, nextSide != previousSide {
            // Both clips meet in the same world pose. Their inward-facing
            // door frames differ, so blending joint rotations here would twist the driver.
            for state in players.keys { skeleton.removeAnimation(forKey:key(state)) }
            players.removeAll()
            weights.removeAll()
        }
        let first = players.isEmpty
        if players[motion] == nil {
            // The library is shared. Only this instance should inherit the
            // outgoing foot contact, including during an interrupted fade.
            let animation = clip.copy() as! SCNAnimation
            let player = SCNAnimationPlayer(animation:animation)
            if motion != .idle { player.speed = 0 }
            player.blendFactor = first ? 1 : 0
            skeleton.addAnimationPlayer(player,forKey:key(motion))
            player.play()
            player.paused = !visible
            players[motion] = player
            weights[motion] = first ? 1 : 0
        }
        // If a second transition interrupts the first, start from the exact
        // current weights: no joint is ever weighted back toward the rest pose.
        startWeights = weights
        fadeElapsed = first ? Self.fadeDuration : 0
        current = motion
    }

    private func advanceBlend(dt: Float, motion: Motion) {
        fadeElapsed = min(Self.fadeDuration,fadeElapsed + max(0,dt))
        let t = fadeElapsed/Self.fadeDuration
        let smooth = t*t*(3 - 2*t)
        var finished: [Motion] = []
        for (state,player) in players {
            let initial = startWeights[state,default:0]
            let target: Float = state == motion ? 1 : 0
            let weight = initial*(1-smooth) + target*smooth
            player.blendFactor = CGFloat(weight)
            weights[state] = weight
            if t >= 1 && state != motion { finished.append(state) }
        }
        for state in finished {
            skeleton.removeAnimation(forKey:key(state))
            players.removeValue(forKey:state)
            weights.removeValue(forKey:state)
        }
    }

    private var punchPose: PunchPose?

    func apply(gait: Pedestrian.Gait, speed: Float, jump: Pedestrian.Jump? = nil,
               swing: Pedestrian.Swing? = nil, driver: CarTransition.Pose? = nil, dt: Float = 0) {
        if let swing {
            if punchPose == nil {
                for motion in players.keys { skeleton.removeAnimation(forKey:key(motion)) }
                players.removeAll()
                weights.removeAll()
                current = nil
                punchPose = PunchPose(skeleton)
            }
            punchPose?.pose(swing)
            return
        }
        if let punchPose {
            punchPose.restore()
            self.punchPose = nil
        }
        let (ground,rate) = motions.playback(for:gait,speed:speed,scale:node.simdScale.x)
        let motion: Motion = driver.map { .car($0.side,$0.direction) } ?? (jump == nil ? ground : .jump)
        if current != motion { transition(to:motion) }
        if fadeElapsed < Self.fadeDuration { advanceBlend(dt:dt,motion:motion) }
        guard visible else { return }
        if let driver, let player = players[motion] {
            player.animation.timeOffset = Double(driver.progress) * player.animation.duration
        } else if let jump, let player = players[.jump] {
            player.animation.timeOffset = Double(jump.progress) * player.animation.duration
        } else if let movement = motions.movement(motion), let clip = clips[motion] {
            let strides = Double(rate) * Double(movement.strides) * Double(max(0,dt)) / clip.duration
            // Keep the whole stride count for multi-stride clips. Each
            // player wraps its offset at its own loop length.
            phase += strides
            for (slot,player) in players {
                if let source = motions.movement(slot) {
                    player.animation.timeOffset = source.offset(phase:phase,duration:player.animation.duration)
                }
            }
        } else if players.count == 1 {
            phase = 0
        }
    }

    func setVisible(_ next: Bool) {
        if visible != next {
            visible = next
            for player in players.values { player.paused = !next }
        }
    }
}

/// Temporarily override locomotion while throwing a punch.
private final class PunchPose {
    private var joints = [String:(node:SCNNode,rest:simd_quatf)]()

    init(_ skeleton: SCNNode) {
        skeleton.enumerateChildNodes { node,_ in
            if let name = node.name { self.joints[name] = (node,node.simdOrientation) }
        }
    }

    func restore() {
        for joint in joints.values { joint.node.simdOrientation = joint.rest }
    }

    func pose(_ swing: Pedestrian.Swing) {
        let reach = swing.extensionRatio
        let turn = 0.48*reach
        let twist = simd_quatf(angle:turn,axis:[0,1,0])
        joints["Spine"]?.node.simdOrientation = twist * simd_quatf(angle:0.16*reach,axis:[1,0,0])
        joints["Head"]?.node.simdOrientation = twist.inverse
        for (prefix,side) in [("Left",Float(1)),("Right",Float(-1))] {
            let t: Float = side<0 ? reach : 0
            let aim = SIMD3<Float>(0.22*side,-0.83+0.78*t,0.22+0.78*t)
            let arm = simd_quatf(from:SIMD3<Float>(side,0,0),to:simd_normalize(aim))
            let bend = simd_quatf(angle:-1.22*(1-t),axis:[1,0,0])
            joints[prefix+"Arm"]?.node.simdOrientation = twist.inverse * arm
            joints[prefix+"ForeArm"]?.node.simdOrientation = arm.inverse * bend * arm
            for finger in ["Index","Middle","Ring","Pinky"] {
                for i in 1...3 {
                    let name = prefix+"Hand"+finger+String(i)
                    if let joint = joints[name] {
                        joint.node.simdOrientation = joint.rest * simd_quatf(angle:-side*1.1,axis:[0,0,1])
                    }
                }
            }
        }
    }
}
