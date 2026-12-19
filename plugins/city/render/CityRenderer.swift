import SceneKit
import CoreGraphics
import Foundation

/// A game supplies the surveyed bays and animates their shutters.
protocol CityGarage {
    var bay: LCGarage { get }
    var floor: Float { get }
    var lift: Float { get }
}

/// Mount the city on the engine scene and advance its visible state on the game clock.
final class CityRenderer {
    private let scene: SCNScene
    let worldScene: WorldScene
    private let elevatedRail: ElevatedRailRenderer?
    private let garages: [GarageRenderer]
    private let scenery: CityScenery

    static func validateResources(for map: CityMap) throws {
        _ = try ArchitecturePhotos.mapImages.get()
        if map.elevatedRail != nil { _ = try RailCoachArt.loaded.get() }
    }

    /// Pull the coastal panorama toward the row preview's pale sky
    /// (154, 183, 207) and leave the clouds lighter than the blue.
    private static func previewSky(_ image: CGImage) -> CGImage {
        let w = image.width
        let h = image.height
        let row = w * 4
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let raw = ctx.data else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.bindMemory(to: UInt8.self, capacity: row * h)
        let target: (Float, Float, Float) = (154, 183, 207)
        for i in 0..<(w * h) {
            let o = i * 4
            let alpha = Float(px[o + 3])
            if alpha < 1 { continue }
            let scale = alpha / 255
            let r = Float(px[o]) / scale
            let g = Float(px[o + 1]) / scale
            let b = Float(px[o + 2]) / scale
            // Dark blue zenith moves toward the preview. Bright clouds stay lighter.
            let luma = min(1, (r + g + b) / (3 * 255))
            let lift = 0.52 + 0.42 * (1 - luma)
            let nr = r + (target.0 - r) * lift
            let ng = g + (target.1 - g) * lift
            let nb = b + (target.2 - b) * lift
            px[o] = UInt8(min(255, max(0, nr * scale)))
            px[o + 1] = UInt8(min(255, max(0, ng * scale)))
            px[o + 2] = UInt8(min(255, max(0, nb * scale)))
        }
        return ctx.makeImage() ?? image
    }

    init<Gate: CityGarage>(scene: SCNScene, parent: SCNNode, worldScene: WorldScene, gates: [Gate]) {
        self.scene = scene
        self.worldScene = worldScene
        scene.background.contents = CityRenderer.previewSky(CoastRenderer.sky)
        // Same grade as the row preview: a pale horizon, not a green fog bank.
        scene.fogColor = paint(0xB2C2CC)
        scene.fogDensityExponent = 1.22
        let scenery = CityScenery()
        self.scenery = scenery
        garages = gates.map { GarageRenderer($0) }
        elevatedRail = CityMap.shared.elevatedRail.map { ElevatedRailRenderer($0,palette:scenery.coast.region.palette) }
        for garage in garages { parent.addChildNode(garage.root) }
        worldScene.renderer = scenery
        if let elevatedRail {
            scenery.coast.region.vehicleOcclusion.shadeRail(elevatedRail.overheadCover)
            parent.addChildNode(elevatedRail.root)
        }

        // SceneKit sums ambient lights even across category masks. Use one
        // sky fill and control the vehicle response on its materials.
        // Intensities match the row preview: cool ambient, warm sun, cool fill.
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = paint(0xA3ADB8)
        ambient.light?.intensity = 700
        parent.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.color = paint(0xFFF7E6)
        sun.light?.intensity = 1040
        sun.light?.castsShadow = true
        sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.light?.shadowSampleCount = 8
        sun.light?.shadowRadius = 3.5
        sun.light?.shadowBias = 1.2
        sun.light?.maximumShadowDistance = 110
        sun.light?.orthographicScale = 72
        sun.light?.shadowColor = paint(0x000000, alpha: 0.38)
        // Match the northwest sun in the coastal panorama.
        sun.eulerAngles = SCNVector3(-0.84, -2.15, 0)
        parent.addChildNode(sun)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.color = paint(0xB2C2D6)
        fill.light?.intensity = 320
        fill.light?.castsShadow = false
        fill.eulerAngles = SCNVector3(-0.35, 0.9, 0)
        parent.addChildNode(fill)
    }

    func fitCamera(focus: SIMD3<Float>, boom: SIMD3<Float>) -> SIMD3<Float> {
        elevatedRail?.cameraClearance.fit(focus:focus,boom:boom) ?? boom
    }

    func update<Gate: CityGarage>(camera: SCNNode, viewport: CGSize, time: Float, gates: [Gate],
                                  windows: WindowDamage, vehicles: [(simd_float4x4,VehicleOcclusion.Pan)]) {
        let eye = camera.simdPosition
        scenery.coast.region.vehicleOcclusion.update(poses:vehicles)
        let openness = CGFloat(clamp((eye.y-CityMap.shared.bed([eye.x,eye.z]))/45,0,1))
        scene.fogStartDistance = 55 + 48*openness
        scene.fogEndDistance = 175 + 400*openness
        for (garage,gate) in zip(garages,gates) { garage.update(gate,eye:eye) }
        elevatedRail?.update(time:time)
        scenery.coast.region.signals.update(time:time)
        scenery.coast.region.updateGlass(windows,time:time)
        worldScene.update(forCamera:camera,viewport:viewport,time:Double(time))
    }
}

#if os(macOS)
func CGFloatOrFloat(_ x: Float) -> CGFloat { CGFloat(x) }
#else
func CGFloatOrFloat(_ x: Float) -> Float { x }
#endif

func vec(_ p: Vec, _ y: Float) -> SCNVector3 {
    SCNVector3(CGFloatOrFloat(p.x), CGFloatOrFloat(y), CGFloatOrFloat(p.y))
}

func paint(_ rgb: UInt32, alpha: CGFloat = 1) -> Paint {
    Paint(red: CGFloat((rgb >> 16) & 255)/255, green: CGFloat((rgb >> 8) & 255)/255,
          blue: CGFloat(rgb & 255)/255, alpha: alpha)
}

func material(_ rgb: UInt32, flat: Bool = false) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = flat ? .constant : .lambert
    m.diffuse.contents = paint(rgb)
    m.specular.contents = paint(0x000000)
    return m
}
