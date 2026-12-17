import Foundation
import SceneKit
import Metal
import SpriteKit
#if os(macOS)
import AppKit
#endif

/// FlightSim's local-mode adapter. The city owns one clock; the host supplies input
/// and presentation surfaces, and never needs to know which actor is being driven.
@objc(HarborSession)
final class HarborSession: NSObject {
    private let world: World
    private let renderer: CityRenderer
    private let overlay: HUD
    private var accumulator: Float = 0
    private var pending = Intent()
    private var keyboard = false
    private var demo = false
    private var demoTime: Float = 0
    private let fixedStep: Float = 1/60

    @objc(initWithMissionData:mapDirectory:scene:camera:parent:worldScene:)
    init?(missionData: Data, mapDirectory: URL?, scene: SCNScene, camera: SCNNode, parent: SCNNode, worldScene: WorldScene) {
        do {
            try HarborData.selectMap(mapDirectory)
            _ = try ArchitecturePhotos.mapImages.get()
            world = try World(content:missionData)
            if world.city.elevatedRail != nil { _ = try RailCoachArt.loaded.get() }
        }
        catch {
            NSLog("Harbor District: could not load city or mission data: %@", String(describing:error))
            return nil
        }
        renderer = CityRenderer(world:world,scene:scene,camera:camera,parent:parent,worldScene:worldScene)
        overlay = HUD(world:world)
        overlay.update(world:world,hint:"",aspect:16/9)
        super.init()
    }

    @objc var hud: SKScene { overlay }
    @objc var aircraftOccupied: Bool { world.aircraftOccupied }
    @objc func setKeyboardHints(_ keyboard: Bool) { self.keyboard = keyboard }
    @objc func loadQuestPack(_ data: Data) -> Bool {
        do { try world.installQuestPack(data); return true }
        catch {
            NSLog("Harbor District: rejected quest pack: %@", String(describing:error))
            return false
        }
    }
    @objc func enableDemo() {
        guard world.elapsed == 0, let aircraft = world.aircraft else { return }
        demo = true
        world.player.position = aircraft.position + Vec(2.4,1)
        world.cameraYaw = aircraft.yaw
    }

    @objc(tick:moveX:moveY:lookX:lookY:deltaX:deltaY:gas:brake:interact:photo:shutter:jump:viewport:)
    func tick(_ dt: Float,moveX: Float,moveY: Float,lookX: Float,lookY: Float,
              deltaX: Float,deltaY: Float,gas: Float,brake: Float,interact: Bool,photo: Bool,shutter: Bool,
              jump: Bool,viewport: CGSize) {
        let aspect = viewport.height > 0 ? Float(viewport.width/viewport.height) : 16/9
        accumulator += clamp(dt,0,0.10)
        pending.lookDelta += Vec(deltaX,deltaY) * Vec(0.0040,0.0032)
        pending.interact = pending.interact || interact
        pending.togglePhoto = pending.togglePhoto || photo
        pending.shutter = pending.shutter || shutter
        pending.jump = pending.jump || jump
        if accumulator < fixedStep { return }
        var capture = false
        pending.move = Vec(moveX,moveY)
        pending.look = Vec(lookX,lookY)
        pending.gas = gas
        pending.brake = brake
        var elapsed: Float = 0
        while accumulator >= fixedStep {
            var frameIntent = pending.consume()
            if demo, let aircraft = world.aircraft {
                if demoTime == 0 {
                    frameIntent = Intent(interact:true)
                } else {
                    let altitude = aircraft.height
                    let pitch = clamp((19-altitude)*0.13,0,0.64)
                    let heading: Float = aircraft.grounded || altitude < 8 ? HarborRunway.heading : HarborRunway.heading+0.26
                    frameIntent = Intent(move:Vec(clamp(shortAngle(heading-aircraft.yaw)*2.5,-1,1),pitch),gas:1)
                }
                demoTime += fixedStep
            }
            let effect = world.tick(frameIntent,dt:fixedStep,aspect:aspect)
            capture = capture || effect.photoTaken
            accumulator -= fixedStep
            elapsed += fixedStep
        }
        // Keep the visual transaction outside the fixed physics steps so
        // freshly occupied cars enter SceneKit before their first tick.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        renderer.update(world:world,dt:elapsed,viewport:viewport)
        SCNTransaction.commit()
        if capture {
            if savePhoto() { world.notice("harbor.notice.photo_saved") }
            else { world.notice("harbor.notice.photo_save_failed") }
            overlay.shutter()
        }
        overlay.update(world:world,hint:controlHints,aspect:aspect)
    }
    private var controlHints: String {
        if world.aircraftOccupied {
            return keyboard
                ? L10nString("harbor.hint.aircraft_keyboard")
                : L10nString("harbor.hint.aircraft_controller")
        }
        if world.vessel != nil {
            return keyboard ? L10nString("harbor.hint.helm_keyboard") : L10nString("harbor.hint.helm_controller")
        }
        if !world.photoMode && world.boarding != nil {
            return keyboard ? L10nString("harbor.hint.board_keyboard") : L10nString("harbor.hint.board_controller")
        }
        if keyboard && world.photoMode { return L10nString("harbor.hint.photo_keyboard") }
        if !world.photoMode && world.swimming {
            return keyboard ? L10nString("harbor.hint.swim_keyboard") : L10nString("harbor.hint.swim_controller")
        }
        if !world.photoMode && world.canRest {
            return keyboard ? L10nString("harbor.hint.beach_keyboard") : L10nString("harbor.hint.beach_controller")
        }
        if keyboard && world.occupiedCar != nil { return L10nString("harbor.hint.car_keyboard") }
        return keyboard
            ? L10nString("harbor.hint.on_foot_keyboard")
            : L10nString("harbor.hint.on_foot_controller")
    }
    private func savePhoto() -> Bool {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        let r = SCNRenderer(device:device,options:nil)
        r.scene = renderer.scene
        r.pointOfView = renderer.camera
        let image = r.snapshot(atTime:Double(world.elapsed),with:CGSize(width:960,height:540),antialiasingMode:.multisampling2X)
        #if os(macOS)
        let png = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using:.png,properties:[:])
        #else
        let png = image.pngData()
        #endif
        guard let png else { return false }
        let cache = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("HarborDistrict",isDirectory:true)
        do {
            try FileManager.default.createDirectory(at:cache,withIntermediateDirectories:true)
            try png.write(to:cache.appendingPathComponent("LastPhoto.png"),options:.atomic)
            return true
        } catch {
            NSLog("Harbor District: could not save photo: %@", String(describing:error))
            return false
        }
    }
}
