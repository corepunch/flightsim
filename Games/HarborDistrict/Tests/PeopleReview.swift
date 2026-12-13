import Foundation
import SceneKit
import Metal
import AppKit

@main struct ReviewPeople {
    static func main() throws {
        let w = try World(content: Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let v = CityRenderer(world:w)
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal required for character review") }
        let r = SCNRenderer(device:device,options:nil)
        r.isPlaying=true
        r.scene=v.scene
        r.pointOfView=v.camera
        let output=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "/tmp",isDirectory:true)
        w.cars.removeAll()
        w.npcs = [
            Pedestrian(id:"street-review",position:Vec(-7.3,-4.3),yaw:.pi,appearance:.street),
            Pedestrian(id:"woman-review",position:Vec(-3.9,-4.2),yaw:.pi-0.18,appearance:.woman),
            Pedestrian(id:"local-review",position:Vec(-2.2,-4.7),yaw:.pi+0.22,appearance:.local),
        ]
        w.npcs[0].speed = 1.55
        w.npcs[1].speed = 4.5
        w.player.position=Vec(-5.6,-4.0)
        w.player.yaw = .pi+0.12
        w.player.speed=0
        // Establish steady gaits before measuring locomotion. The later
        // per-frame loop explicitly drives the transitions.
        v.update(world:w,dt:0.16)
        v.camera.simdPosition=[-5,1.9,1.8]
        v.camera.simdLook(at:[-5,1.15,-4.5],up:[0,1,0],localFront:[0,0,-1])
        v.camera.camera?.fieldOfView=38
        var rigs = [SCNNode]()
        v.scene.rootNode.enumerateChildNodes { n,_ in
            if n.name == "Harbor:character", let rig=n.childNode(withName:"Armature",recursively:true) { rigs.append(rig) }
        }
        precondition(rigs.count == 4,"The original Harbor mesh must load for every actor")
        precondition(Set(rigs.map(ObjectIdentifier.init)).count == 4)
        var published: [SCNNode] = []
        for rig in rigs {
            let joints = ["LeftFoot","LeftUpLeg","Hips"].compactMap { rig.childNode(withName:$0,recursively:true) }
            guard let joint = joints.first else { fatalError("Missing animated joint") }
            published.append(joint)
        }
        func frame(at time: TimeInterval, size: CGSize = CGSize(width:1360,height:768)) -> NSImage {
            // Match the live SCNView: render time advances, sceneTime does not.
            // Explicitly driving sceneTime here masked frozen T-poses in-game.
            r.sceneTime=0
            r.update(atTime:time)
            return r.snapshot(atTime:time,with:size,antialiasingMode:.multisampling4X)
        }
        _=frame(at:0)
        v.update(world:w,dt:0.21)
        _=frame(at:0.21)
        for rig in rigs {
            let hand = rig.childNode(withName:"LeftHand",recursively:true)!
            let shoulder = rig.childNode(withName:"LeftArm",recursively:true)!
            precondition(shoulder.presentation.simdWorldPosition.y - hand.presentation.simdWorldPosition.y > 0.1,
                         "A character is still in its bind T-pose")
        }
        let start=published.map { $0.presentation.simdWorldPosition }
        v.update(world:w,dt:0.42)
        _=frame(at:0.63)
        let end=published.map { $0.presentation.simdWorldPosition }
        let displacement=zip(start,end).map(simd_distance)
        print("Independent skin motion (m): \(displacement).")
        precondition(displacement.filter{ $0 > 0.045 }.count >= 2,"Walk and jog must both animate their skeletons")
        let playerRig = rigs[0]
        let womanRig = rigs[2]
        let shoulder = playerRig.childNode(withName:"LeftArm",recursively:true)!
        let hand = playerRig.childNode(withName:"LeftHand",recursively:true)!
        let speeds: [Float] = [1.55,4.5,1.55,0,4.5,0,1.55,0,4.5,0]
        let startTime = 0.65
        let tick = 1.0/60
        var sample = 0
        var minimumDrop: Float = 100
        for (i,speed) in speeds.enumerated() {
            w.player.speed = speed
            w.npcs[1].speed = speed
            // Alternate completed and rapidly interrupted fades, including
            // three different source clips contributing to one transition.
            for _ in 0..<(i < 4 ? 18 : (i.isMultiple(of:2) ? 2 : 3)) {
                sample += 1
                v.update(world:w,dt:Float(tick))
                _=frame(at:startTime + Double(sample)*tick)
                let drop=shoulder.presentation.simdWorldPosition.y-hand.presentation.simdWorldPosition.y
                minimumDrop=min(minimumDrop,drop)
                precondition(drop > 0.10,"T-pose during locomotion transition, frame \(sample), speed \(speed), drop \(drop)")
                for rig in [playerRig,womanRig] {
                    let shoulder = rig.childNode(withName:"LeftArm",recursively:true)!
                    let hand = rig.childNode(withName:"LeftHand",recursively:true)!
                    precondition(shoulder.presentation.simdWorldPosition.y - hand.presentation.simdWorldPosition.y > 0.1)
                    let weights=rig.animationKeys.compactMap { rig.animationPlayer(forKey:$0)?.blendFactor }
                    precondition(abs(weights.reduce(0,+)-1)<0.001 && weights.count<=3,
                                 "Incomplete or unbounded animation blend at frame \(sample)")
                }
                if let run = playerRig.animationPlayer(forKey:"Harbor:locomotion:run") {
                    precondition(abs(run.animation.duration - 22.0/30) < 0.001,"Wrong player run")
                }
            }
        }
        print("PASS: \(sample) idle/walk/run transition frames never reach T-pose; minimum arm drop \(minimumDrop) m.")
        func save(_ img: NSImage, _ name: String) throws {
            guard let tiff=img.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),
                  let png=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to:output.appendingPathComponent(name))
        }
        // A completed handoff must leave exactly the intended take on each rig.
        w.player.speed = 1.3
        w.npcs[1].speed = 0
        w.cameraYaw = w.player.yaw
        v.update(world:w,dt:0.2)
        func verify(_ rig: SCNNode, _ slot: String, _ intervals: Int) {
            let key = "Harbor:locomotion:" + slot
            precondition(rig.animationKeys == [key])
            let clip = rig.animationPlayer(forKey:key)!.animation
            precondition(abs(clip.duration - Double(intervals)/30) < 0.001,"Wrong take for \(slot), duration \(clip.duration)")
        }
        verify(playerRig,"walk",37)
        verify(rigs[1],"walk",37)
        verify(womanRig,"idle",300)
        verify(rigs[3],"idle",133)
        let settled = startTime + Double(sample)*tick + 0.2
        _ = frame(at:settled)
        let idleHand = womanRig.childNode(withName:"LeftHand",recursively:true)!
        let initialHand = idleHand.presentation.simdWorldPosition
        // Check the silhouette at the production camera distance before close-ups.
        try save(frame(at:settled+0.3),"Harbor-Third-Person.png")
        v.camera.simdPosition=[-5,1.9,1.8]
        v.camera.simdLook(at:[-5,1.15,-4.5],up:[0,1,0],localFront:[0,0,-1])
        v.camera.camera?.fieldOfView=38
        try save(frame(at:settled+0.6),"Harbor-Pedestrian-Cast.png")
        precondition(simd_distance(initialHand,idleHand.presentation.simdWorldPosition) > 0.001,
                     "Female idle is frozen")
        v.camera.simdPosition=[-5,1.9,-10.1]
        v.camera.simdLook(at:[-5,1.15,-4.5],up:[0,1,0],localFront:[0,0,-1])
        try save(frame(at:settled+0.9),"Harbor-Pedestrian-Cast-Back.png")

        // Use the same clear stretch of road for every angle of the turntable.
        w.player.speed = 0
        w.player.yaw = .pi
        for index in w.npcs.indices {
            w.npcs[index].speed = 0
            w.npcs[index].position = w.player.position
            w.npcs[index].yaw = .pi
        }
        v.update(world:w,dt:0.25)
        _ = frame(at:settled+1.15)
        try saveCastSheets(renderer:r, world:w, output:output, at:settled+1.35, frame:frame)

        w.player.speed = 1.3
        for index in w.npcs.indices { w.npcs[index].speed = 1.3 }
        v.update(world:w,dt:0.25)
        _ = frame(at:settled+1.6)
        try saveCastSheets(renderer:r, world:w, output:output, at:settled+1.6, walking:true, frame:frame)
        w.player.speed = 0
        for index in w.npcs.indices { w.npcs[index].speed = 0 }
        w.npcs[0].speed = 4.5
        for (i,site) in [Vec(-5.6,-4),Vec(50,-88)].enumerated() {
            w.player.position = site
            for range: Float in [3,80,40,3] {
                w.npcs[0].position = site + Vec(-1,-range)
                w.npcs[1].position = site + Vec(1,-range)
                v.update(world:w,dt:0.2)
                verify(rigs[1],"run",22)
                for rig in [rigs[1],womanRig] {
                    let player = rig.animationPlayer(forKey:rig.animationKeys[0])!
                    precondition(player.paused == (range > 64),"Wrong animation LOD at site \(i)")
                }
            }
        }
        let reactionSite = Vec(-5.6,-4)
        w.player.position = reactionSite
        w.npcs[0].position = reactionSite+Vec(-1,-3)
        w.npcs[0].yaw = .pi
        w.npcs[0].speed = 0
        w.npcs[0].react(.bumped)
        for _ in 0..<5 { _ = w.tick(Intent(),dt:1.0/30) }
        let reactionRoot = v.scene.rootNode.childNode(withName:"Harbor:pedestrian:street-review",recursively:true)!
        v.update(world:w,dt:0.16)
        let facingYaw = bearing(w.player.position-w.npcs[0].position)
        precondition(abs(shortAngle(bearing(Vec(-reactionRoot.simdTransform.columns.2.x,-reactionRoot.simdTransform.columns.2.z))-facingYaw)) < 0.5,
                     "A reacting pedestrian did not turn toward the player")
        verify(rigs[1],"idle",133)
        w.player.position = Vec(500,500)
        for _ in 0..<45 {
            _ = w.tick(Intent(),dt:1.0/30)
            v.update(world:w,dt:1.0/30)
        }
        precondition(w.npcs[0].reaction == nil,"A culled reaction did not expire in the simulation")
        precondition(reactionRoot.isHidden,"The reaction actor should be culled at this distance")
        w.player.position = reactionSite
        v.update(world:w,dt:0.2)
        precondition(!reactionRoot.isHidden,"The reacted pedestrian did not become visible again")
        precondition(abs(shortAngle(bearing(Vec(-reactionRoot.simdTransform.columns.2.x,-reactionRoot.simdTransform.columns.2.z))-w.npcs[0].yaw)) < 0.03,
                     "The visual turn did not reset after reaction expiry and culling")
        verify(rigs[1],"idle",133)
        print("PASS: male run and female idle play, pause and resume at Mercer and the clinic.")
        print("PASS: pedestrians face the player during reactions, keep the authored idle take and reset after culled expiry.")
        checkFootContact(device)
    }

    /// Render front, side and rear character checks from the active game scene.
    static func saveCastSheets(renderer: SCNRenderer, world: World, output: URL,
                               at time: TimeInterval, walking: Bool = false,
                               frame: (TimeInterval, CGSize) -> NSImage) throws {
        let names = ([world.player] + world.npcs).map(\.id)
        let labels = ["Player", "Street", "Woman", "Local"]
        precondition(labels.count == names.count)
        var actors = [SCNNode]()
        for name in names {
            guard let actor = renderer.scene?.rootNode.childNode(withName:"Harbor:pedestrian:\(name)",recursively:true),
                  let character = actor.childNode(withName:"Harbor:character",recursively:true) else {
                fatalError("Missing rendered cast member \(name)")
            }
            actors.append(character)
        }

        let tile = 448
        func sheet(columns: Int, rows: Int, heading: String) -> NSBitmapImageRep {
            let header = 44
            let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:columns*tile,pixelsHigh:header+rows*tile,
                                       bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
                                       isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            let context = NSGraphicsContext(bitmapImageRep:rep)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor(calibratedWhite:0.08,alpha:1).setFill()
            NSRect(x:0,y:0,width:columns*tile,height:header+rows*tile).fill()
            (heading as NSString).draw(at:NSPoint(x:14,y:header+12),withAttributes:[.font:NSFont.boldSystemFont(ofSize:18),.foregroundColor:NSColor.white])
            NSGraphicsContext.restoreGraphicsState()
            return rep
        }
        func place(_ image: NSImage, in rep: NSBitmapImageRep, column: Int, row: Int, caption: String) {
            guard let context = NSGraphicsContext(bitmapImageRep:rep) else { fatalError("Cannot compose review sheet") }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            let y = rep.pixelsHigh - (row+1)*tile
            image.draw(in:NSRect(x:column*tile,y:y,width:tile,height:tile))
            (caption as NSString).draw(at:NSPoint(x:column*tile+8,y:y+8),withAttributes:[.font:NSFont.boldSystemFont(ofSize:15),.foregroundColor:NSColor.white])
            NSGraphicsContext.restoreGraphicsState()
        }
        func write(_ rep: NSBitmapImageRep, _ name: String) throws {
            guard let png=rep.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to:output.appendingPathComponent(name))
        }

        let views = ["Front", "Left profile", "Right profile", "Back"]
        let camera = renderer.pointOfView!
        let originalTransform = camera.simdTransform
        let originalFOV = camera.camera!.fieldOfView
        let visibility = actors.map { $0.isHidden }
        defer {
            for (actor,hidden) in zip(actors,visibility) { actor.isHidden = hidden }
            camera.simdTransform = originalTransform
            camera.camera!.fieldOfView = originalFOV
        }
        let passes: [(String,String,Float,Float,Float)] = [
            ("Face","face, neckline and shoulders",1.49,1.25,0.03),
            ("Full-Body","full body in game lighting",0.91,3.55,0.12),
            ("Trousers","waistband and pocket placement",0.86,1.12,0.04),
            ("Legs","knee folds and drape over the shoes",0.41,1.44,0.03),
            ("Footwear","shoe profiles and heels",0.16,1.03,0.0),
            ("Hands","palms, fingers and cuffs",0.84,0.62,0.01)
        ]
        camera.camera!.fieldOfView = 34
        for (name,heading,height,distance,rise) in passes where !walking || name == "Hands" || name == "Legs" {
            let result = sheet(columns:views.count,rows:actors.count,heading:"Harbor District cast — "+heading+(walking ? " in stride" : ""))
            for (row,character) in actors.enumerated() {
                // A neighbouring pedestrian can stand between the camera and a profile.
                for actor in actors { actor.isHidden = actor !== character }
                var center = character.simdWorldPosition + SIMD3<Float>(0,height,0)
                let front = simd_normalize(character.simdConvertVector([0,0,1],to:nil))
                let right = simd_normalize(character.simdConvertVector([1,0,0],to:nil))
                for (column,direction) in [front,-right,right,-front].enumerated() {
                    var label = views[column]
                    if name == "Hands" {
                        // Frame the near hand so the opposite thigh never obscures the profile.
                        let side = column == 1 ? "Right" : "Left"
                        let hand = character.childNode(withName:side+"Hand",recursively:true)!
                        let knuckle = character.childNode(withName:side+"HandMiddle1",recursively:true)!
                        center = knuckle.presentation.simdWorldPosition
                        precondition(simd_distance(hand.presentation.simdWorldPosition,center)<0.12)
                        if column == 1 || column == 2 { label = side+" hand" }
                    }
                    // The leveled heel view grazes the pavement and can
                    // cull the skinned mesh. Keep the front at ankle height.
                    let elevation: Float = name=="Footwear" && column==3 ? 0.38 : rise
                    camera.simdPosition = center+direction*distance+SIMD3<Float>(0,elevation,0)
                    camera.simdLook(at:center,up:[0,1,0],localFront:[0,0,-1])
                    place(frame(time,CGSize(width:tile,height:tile)),in:result,column:column,row:row,
                          caption:"\(labels[row]) · \(label)")
                }
            }
            let suffix = walking ? "-Walk" : ""
            try write(result,"Harbor-Cast-\(name)\(suffix)-Review.png")
        }
    }

    /// Measure rendered motion relative to the ground during the flat part
    /// of stance, avoiding the heel lift and toe-off at either end.
    static func checkFootContact(_ device: MTLDevice) {
        let scene = SCNScene()
        let renderer = SCNRenderer(device:device,options:nil)
        renderer.isPlaying = true
        renderer.scene = scene
        let actor = HarborPeople.bundled.make(.player)!
        let root = SCNNode()
        scene.rootNode.addChildNode(root)
        root.addChildNode(actor.node)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.simdPosition = [0,1,4]
        root.addChildNode(camera)
        renderer.pointOfView = camera
        let toe = actor.skeleton.childNode(withName:"LeftToeBase",recursively:true)!
        let ankle = actor.skeleton.childNode(withName:"LeftFoot",recursively:true)!
        let tick = 1.0/60
        var now = 0.0
        for speed: Float in [1.1,1.65,4.5,6.5] {
            var samples = 0
            var plant: Float?
            var drift: Float = 0
            for i in 0..<110 {
                now += tick
                root.simdPosition.z -= speed*Float(tick)
                actor.apply(gait:.idle.moving(at:speed),speed:speed,dt:Float(tick))
                // SceneKit publishes presentation transforms only on a render.
                _ = renderer.snapshot(atTime:now,with:CGSize(width:32,height:32),antialiasingMode:.none)
                precondition(abs(root.presentation.simdPosition.z-root.simdPosition.z) < 0.001)
                let foot = toe.presentation.simdWorldPosition
                let z = ankle.presentation.simdWorldPosition.z-root.presentation.simdWorldPosition.z
                guard i > 14 && foot.y < 0.035 && abs(z) < 0.2 else { plant = nil; continue }
                if let plant {
                    samples += 1
                    drift = max(drift,abs(foot.z-plant))
                } else { plant = foot.z }
            }
            print("Left toe at \(speed) m/s, \(samples) contact intervals, maximum drift \(drift) m")
            precondition(samples >= 3 && samples < 80 && drift < 0.015,"Planted foot drift at \(speed) m/s")
        }
    }
}
