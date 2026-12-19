import AppKit
import Metal
import SceneKit
import simd

/// Compare the same surveyed elevation, lighting and glazing on a single
/// camera. Only the front masonry switches between triangles and stencil.
@main struct StencilReview {
    typealias V = SIMD3<Float>
    static let width = 1440, height = 900
    static let fov: CGFloat = 39
    enum Mode: String, CaseIterable { case mesh, stencil, flat, solid }

    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw NSError(domain:"Expected a map directory and an output directory",code:1)
        }
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw CocoaError(.fileReadUnknown) }
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let output = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        try HarborData.selectMap(root)
        _ = try ArchitecturePhotos.mapImages.get()
        let layout = try HarborData.survey.get().layout
        let archive = try RegionalPlans(data:Data(contentsOf:root.appendingPathComponent("buildings.plan")))
        let start = layout.player.position
        let grid = try SurveyGrid(origin:archive.low)
        let plans = try (0..<grid.count).flatMap { try archive.plans($0) }
        let fronts = plans.flatMap { plan in
            plan.walls.filter { $0.mainFront && !$0.runs.isEmpty }.map { (plan,$0) }
        }
        guard let (plan,wall) = fronts.min(by:{ distance($0.1.start,start)<distance($1.1.start,start) })
        else { throw CocoaError(.fileReadCorruptFile) }
        let palette = CityMaterials.palette(earth:SCNMaterial())
        let scene = SCNScene(), camera = SCNNode(), sun = SCNNode(), fill = SCNNode()

        func at(_ v: V) -> V {
            let p = wall.start+wall.along*v.x+Vec(-wall.along.y,wall.along.x)*v.z
            return [p.x,v.y,p.y]
        }
        camera.camera = SCNCamera()
        camera.camera!.projectionDirection = .vertical
        camera.camera!.fieldOfView = fov
        camera.camera!.zNear = 0.1
        camera.camera!.zFar = 300
        camera.simdPosition = at([wall.width/2+5,3.8,-13.8])
        camera.simdLook(at:at([wall.width/2,5.6,0]))
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.intensity = 1120
        sun.simdPosition = at([20,24,-14])
        sun.simdLook(at:at([4,3,0]))
        fill.light = SCNLight()
        fill.light!.type = .ambient
        fill.light!.intensity = 530
        for n in [camera,sun,fill] { scene.rootNode.addChildNode(n) }
        let renderer = SCNRenderer(device:device,options:nil)
        renderer.scene = scene
        renderer.isPlaying = true
        renderer.pointOfView = camera
        let target = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm_srgb,
            width:width,height:height,mipmapped:false)
        target.usage = [.renderTarget,.shaderRead]
        target.storageMode = .shared
        let colour = device.makeTexture(descriptor:target)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = colour
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.40,0.61,0.81,1)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        let permanent = CityBatch()
        permanent.roof(plan)

        for side in plan.walls where side.start != wall.start {
            ElevationBuilder(plan:plan,wall:side,detail:.close,shell:permanent,
                             upper:permanent,street:permanent,broken:[:],contacts:WallContacts()).build()
        }
        let base = ElevationBuilder(plan:plan,wall:wall,detail:.close,shell:permanent,
                                    upper:permanent,street:permanent,broken:[:],contacts:nil)
        let first = wall.firstFloor(plan)
        let bottom = plan.floorBase(first)
        if let front = wall.front {
            base.ground(front,bottom)
            if front.hasCore { base.roofAccess(front.core) }
        } else { base.masonryPanel(.init(l:0,r:wall.width,b:wall.base,t:bottom)) }
        for run in wall.runs where run.count==0 {
            base.masonryPanel(.init(l:run.left,r:run.right,b:bottom,t:plan.top))
        }
        if let mesh = permanent.mesh() { scene.rootNode.addChildNode(mesh.node(palette)) }
        let terrain = try TerrainPlan(data:Data(contentsOf:root.appendingPathComponent("terrain.plan")))
        for key in 0..<grid.count {
            let p = archive.low+Vec(Float(key%grid.columns),Float(key/grid.columns))*100
            if distance(p+[50,50],start)<110, let ground = try terrain.mesh(key,.base) {
                scene.rootNode.addChildNode(ground.node(palette))
            }
        }
        // Garage openings and collision remain structural in every variant.
        for bay in layout.garages ?? [] where distance(bay.center,start)<15 {
            var gate = GarageGate(bay,floor:plan.street)
            if bay.exit == false { gate.update(cars:[],pedestrian:bay.center,dt:2) }
            let garage = GarageRenderer(gate)
            garage.update(gate,eye:camera.simdPosition)
            scene.rootNode.addChildNode(garage.root)
        }

        // Separate batches let the comparison keep exactly the same window
        // assembly while replacing the masonry that surrounds it.
        let solid = CityBatch(), mesh = CityBatch(), glass = CityBatch()
        let flat = CityBatch(), printGlass = CityBatch()
        func builder(_ level: BuildingDetail,_ shell: CityBatch,_ windows: CityBatch) -> ElevationBuilder {
            ElevationBuilder(plan:plan,wall:wall,detail:level,shell:shell,
                             upper:windows,street:windows,broken:[:],contacts:nil)
        }
        let near = builder(.close,mesh,glass), distant = builder(.flat,flat,printGlass)
        let plain = builder(.close,solid,glass)
        var tools = [V]()
        for run in wall.runs where run.count>0 {
            for floor in first..<plan.floors {
                guard let range = wall.exposure(plan,at:floor), range.lowerBound==floor else { continue }
                let face = PhotoElevation(plan,run:run,floors:range)
                let plate = face.plate()
                for tile in face.tiles {
                    plain.surface(face.plate(for:tile,.skyline),area:tile.area,batch:glass)
                    let part = face.plate(for:tile)
                    near.surface(part,area:tile.area,batch:glass)
                    distant.surface(part,area:tile.area,batch:printGlass)
                }
                for opening in plate.openings {
                    let bay = opening.bay
                    func quad(_ a: V,_ b: V,_ c: V,_ d: V) {
                        tools.append(contentsOf:[a,b,c,a,c,d].map(at))
                    }
                    // Cross the wall plane strictly, even for flush painted panes.
                    let lip = V(0,0,0.02)
                    let volume = bay.cut(depth:bay.depth+lip.z+0.001)
                    volume.reveals { face in
                        let a = face.origin-lip, b = a+face.across
                        quad(a,b,b+face.up,a+face.up)
                    }
                    let r = bay.rect
                    for z in [-lip.z,volume.depth-lip.z] {
                        quad([r.l,r.b,z],[r.r,r.b,z],[r.r,r.t,z],[r.l,r.t,z])
                    }
                }
            }
        }
        guard let uncut = solid.mesh(), let clipped = mesh.mesh(), let far = flat.mesh(),
              let details = glass.mesh(), let prints = printGlass.mesh(), !tools.isEmpty
        else { throw CocoaError(.fileReadCorruptFile) }
        let stencil = try Mask(device,uncut,tools)
        var masked = palette
        for group in uncut.groups where CityMesh.isElevation(group.slot) {
            masked[group.slot] = stencil.material(palette[group.slot])
        }
        print(layout.city,plan.seed,wall.start,tools.count/36,"boxes")
        var frames = [Mode:Data]()
        var timings = [Mode:[Double]]()
        // Alternate approach order to spread compilation, cache and clock effects.
        let order: [Mode] = [.mesh,.stencil,.flat, .stencil,.flat,.mesh, .flat,.mesh,.stencil, .solid]
        for mode in order {
            let surface = mode == .mesh ? clipped : mode == .flat ? far : uncut
            let windows = mode == .flat ? prints : details
            let wallNode = surface.node(mode == .stencil ? masked : palette)
            let windowNode = windows.node(palette)
            scene.rootNode.addChildNode(wallNode)
            scene.rootNode.addChildNode(windowNode)
            defer { wallNode.removeFromParentNode(); windowNode.removeFromParentNode() }
            SCNTransaction.flush()
            for i in 0..<(mode == .solid ? 2 : 25) {
                let cmd = queue.makeCommandBuffer()!
                if mode == .stencil { stencil.encode(cmd,camera.simdWorldTransform.inverse) }
                renderer.render(atTime:ProcessInfo.processInfo.systemUptime,viewport:CGRect(x:0,y:0,width:width,height:height),
                                commandBuffer:cmd,passDescriptor:pass)
                cmd.commit()
                cmd.waitUntilCompleted()
                if let error = cmd.error { throw error }
                if i>=5 { timings[mode,default:[]].append((cmd.gpuEndTime-cmd.gpuStartTime)*1000) }
            }
            guard frames[mode] == nil else { continue }
            let tris = (surface.groups+windows.groups).reduce(0){ $0+$1.indices.count/12 }
            print(mode.rawValue,tris,"facade triangles +",mode == .stencil ? stencil.triangles : 0,"mask triangles")
            var pixels = Data(count:width*height*4)
            pixels.withUnsafeMutableBytes { colour.getBytes($0.baseAddress!,bytesPerRow:width*4,
                from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0) }
            frames[mode] = pixels
            let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue)],
                provider:CGDataProvider(data:pixels as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
            let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
            try png.write(to:output.appendingPathComponent(layout.city.rawValue+"-"+mode.rawValue+".png"))
        }
        for mode in [Mode.mesh,.stencil,.flat] {
            let samples = timings[mode]!.sorted()
            print(mode.rawValue,"GPU ms p50",samples[samples.count/2],"p95",samples[95*samples.count/100])
        }
        func changed(_ mode: Mode) -> Int {
            let a = frames[.mesh]!, b = frames[mode]!
            return stride(from:0,to:a.count,by:4).reduce(0){ count,i in
                count+((0..<3).contains { abs(Int(a[i+$0])-Int(b[i+$0]))>8 } ? 1 : 0)
            }
        }
        let delta = changed(.stencil), blocked = changed(.solid)
        print("Changed pixels, stencil",delta,"uncut",blocked)
        guard blocked>1000, delta<blocked/20 else { throw NSError(domain:"Stencil image mismatch",code:delta) }
    }
}

/// Resolve a real hardware stencil bit into a sampled mask. SceneKit owns
/// the material pass, so a separate Metal encoder cannot set its stencil test.
private final class Mask {
    let texture: MTLTexture
    let pass = MTLRenderPassDescriptor()
    let silent, visible: MTLRenderPipelineState
    let depth, count, resolve: MTLDepthStencilState
    let wall, cutters: MTLBuffer
    let wallCount, cutterCount: Int
    var triangles: Int { (2*wallCount+cutterCount)/3 }

    init(_ device: MTLDevice,_ front: CityMesh,_ tools: [SIMD3<Float>]) throws {
        let w = StencilReview.width, h = StencilReview.height
        func target(_ format: MTLPixelFormat,_ usage: MTLTextureUsage) -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            descriptor.usage = usage
            descriptor.storageMode = .private
            return device.makeTexture(descriptor:descriptor)!
        }
        texture = target(.r8Unorm,[.renderTarget,.shaderRead])
        let ds = target(.depth32Float_stencil8,.renderTarget)
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = ds
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.stencilAttachment.texture = ds
        pass.stencilAttachment.loadAction = .clear
        pass.stencilAttachment.storeAction = .dontCare
        let library = try device.makeLibrary(source:"""
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 project(uint i [[vertex_id]],device const float3 *v [[buffer(0)]],
                              constant float4x4 &view [[buffer(1)]],constant float2 &scale [[buffer(2)]]) {
            float3 p = (view*float4(v[i],1)).xyz;
            return float4(p.xy*scale,-p.z-0.1,-p.z);
        }
        fragment float mark() { return 1.0; }
        """,options:nil)
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = library.makeFunction(name:"project")
        pipeline.depthAttachmentPixelFormat = ds.pixelFormat
        pipeline.stencilAttachmentPixelFormat = ds.pixelFormat
        pipeline.colorAttachments[0].pixelFormat = texture.pixelFormat
        pipeline.colorAttachments[0].writeMask = []
        silent = try device.makeRenderPipelineState(descriptor:pipeline)
        pipeline.colorAttachments[0].writeMask = .red
        pipeline.fragmentFunction = library.makeFunction(name:"mark")
        visible = try device.makeRenderPipelineState(descriptor:pipeline)
        let state = MTLDepthStencilDescriptor()
        state.depthCompareFunction = .less
        state.isDepthWriteEnabled = true
        depth = device.makeDepthStencilState(descriptor:state)!
        state.isDepthWriteEnabled = false
        let parity = MTLStencilDescriptor()
        parity.writeMask = 1
        parity.depthFailureOperation = .invert
        state.frontFaceStencil = parity
        state.backFaceStencil = parity
        count = device.makeDepthStencilState(descriptor:state)!
        state.depthCompareFunction = .always
        let test = MTLStencilDescriptor()
        test.readMask = 1
        test.stencilCompareFunction = .equal
        state.frontFaceStencil = test
        state.backFaceStencil = test
        resolve = device.makeDepthStencilState(descriptor:state)!
        let points = front.vertices.withUnsafeBytes { bytes in
            let v = bytes.bindMemory(to:SIMD8<Float>.self)
            return front.groups.flatMap { group in group.indices.withUnsafeBytes {
                $0.bindMemory(to:UInt32.self).map { index -> SIMD3<Float> in
                    let point = v[Int(index)]
                    return [point[0],point[1],point[2]]
                }
            }}
        }
        wallCount = points.count
        cutterCount = tools.count
        wall = device.makeBuffer(bytes:points,length:points.count*MemoryLayout<SIMD3<Float>>.stride)!
        cutters = device.makeBuffer(bytes:tools,length:tools.count*MemoryLayout<SIMD3<Float>>.stride)!
    }

    func encode(_ command: MTLCommandBuffer,_ view: simd_float4x4) {
        let e = command.makeRenderCommandEncoder(descriptor:pass)!
        var matrix = view
        var scale = Vec(Float(texture.height)/Float(texture.width),1)/tan(Float(StencilReview.fov)*Float.pi/360)
        e.setVertexBytes(&matrix,length:MemoryLayout.size(ofValue:matrix),index:1)
        e.setVertexBytes(&scale,length:MemoryLayout.size(ofValue:scale),index:2)
        e.setCullMode(.none)
        e.setRenderPipelineState(silent)
        e.setDepthStencilState(depth)
        e.setVertexBuffer(wall,offset:0,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:wallCount)
        // Each crossing behind the wall toggles one bit. Disjoint volumes
        // leave it set exactly where the wall is inside a cutter.
        e.setDepthStencilState(count)
        e.setVertexBuffer(cutters,offset:0,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:cutterCount)
        e.setRenderPipelineState(visible)
        e.setDepthStencilState(resolve)
        e.setStencilReferenceValue(1)
        e.setVertexBuffer(wall,offset:0,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:wallCount)
        e.endEncoding()
    }

    func material(_ original: SCNMaterial) -> SCNMaterial {
        let m = original.copy() as! SCNMaterial
        m.setValue(SCNMaterialProperty(contents:texture),forKey:"apertures")
        m.shaderModifiers?[.surface] = m.shaderModifiers![.surface]!.replacingOccurrences(
            of:"#pragma arguments",with:"#pragma arguments\ntexture2d<float> apertures;") + """

        float4 clip = scn_frame.projectionTransform * float4(_surface.position,1.0);
        float2 screen = clip.xy/clip.w * float2(0.5,-0.5) + 0.5;
        if (apertures.read(uint2(screen * float2(apertures.get_width(),apertures.get_height()))).r>0.5) discard_fragment();
        """
        return m
    }
}
