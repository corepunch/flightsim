import AppKit
import SceneKit
import simd

struct Placement {
    let model: String, dictionary: String
    let position: SIMD3<Float>
    let rotation: simd_quatf
    let scale: SIMD3<Float>
}

final class Viewer: SCNView {
    let directory: URL
    private(set) var city = "San Andreas"
    let cameraNode = SCNNode()
    var placements: [Placement] = []
    var shown: [Int: SCNNode] = [:]
    var models: [String: SCNNode] = [:]
    var keys = Set<UInt16>()
    var wireframe = false
    var yaw: Float = 0, pitch: Float = -0.15
    var location = SIMD3<Float>(2495, -1685, 35)
    var lastTime = ProcessInfo.processInfo.systemUptime
    var lastStream: TimeInterval = 0
    var timer: Timer?
    let radius: Float = 350

    init(directory: URL) throws {
        self.directory = directory
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), options: nil)
        let data = try Data(contentsOf: directory.appendingPathComponent("world.plist"))
        guard let world = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let raw = world["instances"] as? [[Any]] else { throw ViewerError.invalidWorld }
        placements = raw.compactMap { row in
            guard row.count == 9 || row.count == 12, let name = row[0] as? String, let txd = row[1] as? String else { return nil }
            let n = row.dropFirst(2).compactMap { ($0 as? NSNumber)?.floatValue }
            guard n.count == row.count-2 else { return nil }
            return Placement(model: name, dictionary: txd, position: SIMD3(n[0], n[1], n[2]),
                             rotation: simd_quatf(ix: -n[3], iy: -n[4], iz: -n[5], r: n[6]),
                             scale: n.count == 10 ? SIMD3(n[7], n[8], n[9]) : SIMD3(repeating:1))
        }
        guard !placements.isEmpty else { throw ViewerError.invalidWorld }
        city = world["city"] as? String ?? city
        if let spawn = world["spawn"] as? [NSNumber], spawn.count == 3 {
            location = SIMD3(spawn[0].floatValue, spawn[1].floatValue, spawn[2].floatValue)
        } else if let area = world["area"] as? Int, area != 0, let first = placements.first {
            location = first.position + SIMD3(0, -20, 10)
        }
        let scene = SCNScene()
        scene.background.contents = NSColor(calibratedRed: 0.63, green: 0.76, blue: 0.88, alpha: 1)
        self.scene = scene
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.zNear = 0.2
        cameraNode.camera?.zFar = 1800
        cameraNode.camera?.fieldOfView = 65
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        let ambient = SCNLight(); ambient.type = .ambient; ambient.color = NSColor(white: 0.8, alpha: 1)
        let light = SCNNode(); light.light = ambient; scene.rootNode.addChildNode(light)
        antialiasingMode = .multisampling4X
        isPlaying = true
        rendersContinuously = true
        updateCamera()
        stream()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var acceptsFirstResponder: Bool { true }
    override func resignFirstResponder() -> Bool { keys.removeAll(); return super.resignFirstResponder() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 48 {
            if !event.isARepeat { toggleWireframe() }
        } else {
            keys.insert(event.keyCode)
        }
    }
    func toggleWireframe() {
        wireframe.toggle()
        let mode: SCNFillMode = wireframe ? .lines : .fill
        for root in Array(models.values) + Array(shown.values) {
            root.enumerateChildNodes { node, _ in
                node.geometry?.materials.forEach { $0.fillMode = mode }
            }
        }
    }
    override func keyUp(with event: NSEvent) { keys.remove(event.keyCode) }
    override func flagsChanged(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) { keys.insert(56) } else { keys.remove(56) }
    }
    override func mouseDragged(with event: NSEvent) {
        yaw += Float(event.deltaX) * 0.004
        pitch = max(-1.5, min(1.5, pitch - Float(event.deltaY) * 0.004))
        updateCamera()
    }
    override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    var forward: SIMD3<Float> { SIMD3(sin(yaw) * cos(pitch), cos(yaw) * cos(pitch), sin(pitch)) }
    func updateCamera() {
        cameraNode.simdPosition = location
        cameraNode.simdLook(at: location + forward, up: SIMD3(0, 0, 1), localFront: SIMD3(0, 0, -1))
    }
    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = Float(min(now - lastTime, 0.1)); lastTime = now
        let right = SIMD3<Float>(cos(yaw), -sin(yaw), 0)
        var motion = SIMD3<Float>.zero
        if keys.contains(13) { motion += forward }; if keys.contains(1) { motion -= forward }
        if keys.contains(2) { motion += right }; if keys.contains(0) { motion -= right }
        if keys.contains(14) || keys.contains(49) { motion.z += 1 }
        if keys.contains(12) { motion.z -= 1 }
        if simd_length_squared(motion) > 0 {
            location += simd_normalize(motion) * dt * (keys.contains(56) ? 160 : 35)
            updateCamera()
        }
        if now - lastStream > 0.5 { stream(); lastStream = now }
    }
    func stream() {
        let wanted = Set(placements.indices.filter { i in
            let delta = placements[i].position - location
            return delta.x * delta.x + delta.y * delta.y < radius * radius && abs(delta.z) < 400
        })
        for (i, node) in shown where !wanted.contains(i) { node.removeFromParentNode(); shown.removeValue(forKey: i) }
        for i in wanted where shown[i] == nil {
            let item = placements[i]
            guard let template = model(item.model, txd: item.dictionary) else { continue }
            let node = template.clone()
            node.simdPosition = item.position
            node.simdOrientation = item.rotation
            node.simdScale = item.scale
            scene?.rootNode.addChildNode(node)
            shown[i] = node
        }
        if models.count > 800 {
            let nearby = Set(wanted.map { placements[$0].model + ":" + placements[$0].dictionary })
            models = models.filter { nearby.contains($0.key) }
        }
        window?.subtitle = String(format: "%.0f, %.0f, %.0f  •  %d objects", location.x, location.y, location.z, shown.count)
    }
    func model(_ name: String, txd: String) -> SCNNode? {
        let key = name + ":" + txd
        if let cached = models[key] { return cached }
        let path = directory.appendingPathComponent("models/\(name).plist")
        guard let data = try? Data(contentsOf: path),
              let meshes = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else { return nil }
        let root = SCNNode()
        for mesh in meshes {
            guard let vertices = mesh["positions"] as? Data, let indices = mesh["indices"] as? Data,
                  vertices.count % 12 == 0, indices.count % 12 == 0 else { continue }
            let count = vertices.count / 12
            var sources = [SCNGeometrySource(data: vertices, semantic: .vertex, vectorCount: count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)]
            if let normals = mesh["normals"] as? Data, normals.count == count * 12 {
                sources.append(SCNGeometrySource(data: normals, semantic: .normal, vectorCount: count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12))
            }
            if let uv = mesh["uv"] as? Data, uv.count == count * 8 {
                sources.append(SCNGeometrySource(data: uv, semantic: .texcoord, vectorCount: count, usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8))
            }
            if let colors = mesh["colors"] as? Data, colors.count == count * 4 {
                // Liberty City's prelights are additive. Supply a neutral
                // daylight base for inspection and preserve vertex opacity.
                let ambient: Float = city == "Liberty City" ? 0.62 : 0
                let values = colors.enumerated().map { i, byte in
                    min(1, Float(byte)/255 + (i%4 == 3 ? 0 : ambient))
                }
                let floatColors = values.withUnsafeBufferPointer { Data(buffer: $0) }
                sources.append(SCNGeometrySource(data: floatColors, semantic: .color, vectorCount: count, usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
            }
            let element = SCNGeometryElement(data: indices, primitiveType: .triangles, primitiveCount: indices.count / 12, bytesPerIndex: 4)
            let geometry = SCNGeometry(sources: sources, elements: [element])
            let material = SCNMaterial(); material.lightingModel = .constant; material.isDoubleSided = true
            material.fillMode = wireframe ? .lines : .fill
            if let texture = mesh["texture"] as? String, !texture.isEmpty {
                for dictionary in [txd, "_shared"] {
                    let file = directory.appendingPathComponent("textures/\(dictionary)/\(texture).png")
                    if let image = NSImage(contentsOf: file) {
                        material.diffuse.contents = image
                        break
                    }
                }
            }
            material.diffuse.wrapS = .repeat; material.diffuse.wrapT = .repeat
            if material.diffuse.contents == nil, let color = mesh["color"] as? [NSNumber], color.count == 4 {
                material.diffuse.contents = NSColor(red: CGFloat(color[0].floatValue / 255), green: CGFloat(color[1].floatValue / 255), blue: CGFloat(color[2].floatValue / 255), alpha: CGFloat(color[3].floatValue / 255))
            }
            geometry.materials = [material]
            let part = SCNNode(geometry: geometry)
            if let m = mesh["transform"] as? [NSNumber], m.count == 16 {
                part.simdTransform = simd_float4x4(columns: (SIMD4(m[0].floatValue,m[1].floatValue,m[2].floatValue,m[3].floatValue), SIMD4(m[4].floatValue,m[5].floatValue,m[6].floatValue,m[7].floatValue), SIMD4(m[8].floatValue,m[9].floatValue,m[10].floatValue,m[11].floatValue), SIMD4(m[12].floatValue,m[13].floatValue,m[14].floatValue,m[15].floatValue)))
            }
            root.addChildNode(part)
        }
        models[key] = root
        return root
    }
    func screenshot() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = city + ".png"; panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url,
              let bitmap = NSBitmapImageRep(data: snapshot().tiffRepresentation ?? Data()),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        do { try png.write(to: url) } catch { NSAlert(error: error).runModal() }
    }
}

enum ViewerError: LocalizedError {
    case invalidWorld
    var errorDescription: String? { "The selected folder does not contain a valid viewer world." }
}

final class App: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    var viewer: Viewer?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem); let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Quit San Andreas Viewer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let fileItem = NSMenuItem(); main.addItem(fileItem); let fileMenu = NSMenu(title: "File"); fileItem.submenu = fileMenu
        let build = Bundle.main.bundleURL.deletingLastPathComponent()
        var worlds = [URL]()
        for (city, folder, key) in [("San Andreas","SanAndreasWorld","1"), ("Liberty City","GTAIIIWorld","2")] {
            let url = build.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath:url.appendingPathComponent("world.plist").path) {
                let item = fileMenu.addItem(withTitle:city, action:#selector(switchCity(_:)), keyEquivalent:key)
                item.representedObject = url
                worlds.append(url)
            }
        }
        fileMenu.addItem(withTitle: "Save Screenshot…", action: #selector(saveScreenshot), keyEquivalent: "s")
        NSApplication.shared.mainMenu = main
        let directory: URL
        if CommandLine.arguments.count > 1 { directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) }
        else if let first = worlds.first { directory = first }
        else {
            let panel = NSOpenPanel(); panel.message = "Select a prepared viewer folder"; panel.canChooseDirectories = true; panel.canChooseFiles = false
            guard panel.runModal() == .OK, let url = panel.url else { NSApp.terminate(nil); return }; directory = url
        }
        do {
            let view = try Viewer(directory: directory); viewer = view
            let w = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = view.city; w.contentView = view; w.center(); w.makeKeyAndOrderFront(nil); w.makeFirstResponder(view); window = w
            NSApp.activate(ignoringOtherApps: true)
            if CommandLine.arguments.count == 4 && CommandLine.arguments[2] == "--capture" {
                let output = URL(fileURLWithPath: CommandLine.arguments[3])
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if let image = view.snapshot().tiffRepresentation,
                       let bitmap = NSBitmapImageRep(data: image),
                       let data = bitmap.representation(using: .png, properties: [:]) {
                        try? data.write(to: output)
                    }
                    NSApp.terminate(nil)
                }
            }
        } catch { NSAlert(error: error).runModal(); NSApp.terminate(nil) }
    }
    @objc func switchCity(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL, let window, let current = viewer,
              current.directory.standardizedFileURL != url.standardizedFileURL else { return }
        do {
            let next = try Viewer(directory:url)
            current.timer?.invalidate()
            next.frame = current.frame
            window.contentView = next
            window.title = next.city
            window.makeFirstResponder(next)
            viewer = next
        } catch { NSAlert(error:error).runModal() }
    }
    @objc func saveScreenshot() { viewer?.screenshot() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = App(); app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
