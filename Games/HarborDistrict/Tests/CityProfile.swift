import Foundation
import SceneKit
import Metal
import AppKit
import Darwin

/// Bounded manual timing of the production CityRenderer on an offscreen Metal target.
@main struct ProfileCity {
    static let tick: Float = 1.0 / 60
    static let warmupFrames = 30
    static let defaultFrames = 180
    static let maximumFrames = 600
    static let defaultSize = CGSize(width:1280,height:720)

    struct Shot {
        let eye: SIMD3<Float>
        let target: SIMD3<Float>
    }

    struct Route {
        let name: String
        let points: [Shot]
        let elevated: Bool
    }

    static func main() throws {
        let options = try Options(Array(CommandLine.arguments.dropFirst()))
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal device required") }
        let commandQueue = device.makeCommandQueue()!
        let texture = try makeTarget(device, size:options.size)
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = texture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        let renderer = SCNRenderer(device:device,options:nil)
        renderer.isPlaying = true

        let world = try World(content:Data(contentsOf:URL(fileURLWithPath:"Games/HarborDistrict/Data/missions.json")))
        let cityRenderer = CityRenderer(world:world)
        renderer.scene = cityRenderer.scene
        renderer.pointOfView = cityRenderer.camera

        var extraScenery = [CityScenery]()
        if options.expanded {
            // Copies touch at the authored city's 240 m bounds. Each gets its
            // own generated SceneKit nodes and meshes; cached image contents may be shared.
            for offset in [Vec(240,0),Vec(0,240),Vec(240,240)] {
                let scenery = CityScenery(world.city)
                scenery.node.simdPosition = [offset.x,0,offset.y]
                cityRenderer.scene.rootNode.addChildNode(scenery.node)
                extraScenery.append(scenery)
            }
        }

        let routes = [
            Route(name:"street-Mercer",points:[
                Shot(eye:[-6.7,1.85,-17],target:[-7.1,1,-11.85]),
                Shot(eye:[-6.7,1.85,-10],target:[-9,1,-11.85]),
                Shot(eye:[-6.7,1.85,-17],target:[-7.1,1,-11.85])],elevated:false),
            Route(name:"street-clinic",points:[
                Shot(eye:[63,1.85,-54.7],target:[63,2,-63]),
                Shot(eye:[69,1.85,-54.7],target:[64,2,-63]),
                Shot(eye:[63,1.85,-54.7],target:[63,2,-63])],elevated:false),
            Route(name:"high-speed-flyover",points:[
                Shot(eye:[-109,60,90],target:[-90,35,30]),
                Shot(eye:[-82,72,30],target:[-45,52,-12]),
                Shot(eye:[-35,85,-12],target:[5,65,-40]),
                Shot(eye:[42,80,-67],target:[60,60,-78]),
                Shot(eye:[78,65,-84],target:[64,45,-62])],elevated:true),
        ]

        print("CityProfile: renderer=production CityRenderer + CityScenery; target=\(Int(options.size.width))x\(Int(options.size.height)) Metal BGRA8; warmup=\(warmupFrames); samples=\(options.frames); copies=\(extraScenery.count + 1)")
        print("Notes: Mercer and clinic shots use sidewalk camera positions aimed at their buildings; flyover is a high-speed camera path at 60–85 m. World simulation is not advanced. Expanded copies instantiate separate scenery nodes/meshes while image caches may share resources; this is a scenery scale comparison, not four independent worlds.")

        var sceneTime = 0.0
        for route in routes {
            let updates = try run(route:route,frames:options.frames,world:world,view:cityRenderer,
                                  renderer:renderer,queue:commandQueue,descriptor:descriptor,
                                  texture:texture,extraScenery:extraScenery,size:options.size,sceneTime:&sceneTime)
            print(String(format:"route=%@ update_ms p50=%.3f p95=%.3f render_ms p50=%.3f p95=%.3f resident_MiB start=%.1f peak=%.1f end=%.1f",
                         route.name,percentile(updates.update,0.50),percentile(updates.update,0.95),
                         percentile(updates.render,0.50),percentile(updates.render,0.95),
                         updates.memoryStart,updates.memoryPeak,updates.memoryEnd))
        }
    }

    static func run(route:Route,frames:Int,world:World,view:CityRenderer,renderer:SCNRenderer,
                    queue:MTLCommandQueue,descriptor:MTLRenderPassDescriptor,texture:MTLTexture,
                    extraScenery:[CityScenery],size:CGSize,sceneTime:inout Double) throws -> (update:[Double],render:[Double],memoryStart:Double,memoryPeak:Double,memoryEnd:Double) {
        let start = residentMiB()
        var peak = start
        var updateTimes = [Double](), renderTimes = [Double]()
        updateTimes.reserveCapacity(frames); renderTimes.reserveCapacity(frames)
        let poseNode = SCNNode()
        for frame in 0..<(warmupFrames+frames) {
            let frameTime = sceneTime
            try autoreleasepool {
                let measured = frame >= warmupFrames
                let routeFrame = measured ? frame-warmupFrames : 0
                let progress = Double(routeFrame) / Double(max(1,frames-1)) * Double(route.points.count-1)
                let segment = min(route.points.count-2,Int(progress))
                let fraction = Float(progress-Double(segment))
                let startPoint = route.points[segment], endPoint = route.points[segment+1]
                poseNode.simdPosition = startPoint.eye + (endPoint.eye-startPoint.eye)*fraction
                let target = startPoint.target + (endPoint.target-startPoint.target)*fraction
                poseNode.simdLook(at:target,up:[0,1,0],localFront:[0,0,-1])
                world.player.position = Vec(poseNode.simdPosition.x,poseNode.simdPosition.z)
                world.photoMode = route.elevated
                let t0 = DispatchTime.now().uptimeNanoseconds
                view.update(world:world,dt:tick,viewport:size,cameraPose:poseNode.simdTransform)
                for scenery in extraScenery {
                    scenery.update(forCamera:view.camera,viewport:size,time:frameTime)
                }
                let t1 = DispatchTime.now().uptimeNanoseconds
                guard let command = queue.makeCommandBuffer() else { throw ProfileError.commandBuffer }
                renderer.render(atTime:frameTime,viewport:CGRect(origin:.zero,size:size),
                                commandBuffer:command,passDescriptor:descriptor)
                command.commit()
                command.waitUntilCompleted()
                guard command.status == .completed else { throw ProfileError.render(command.error?.localizedDescription ?? "Metal command failed") }
                let t2 = DispatchTime.now().uptimeNanoseconds
                if measured {
                    updateTimes.append(Double(t1-t0)/1_000_000)
                    renderTimes.append(Double(t2-t1)/1_000_000)
                }
                peak = max(peak,residentMiB())
            }
            sceneTime += Double(tick)
        }
        // A cleared target can have nonzero alpha. Verify spatial variation
        // in the actual frame outside the timed interval.
        let row = MTLRegionMake2D(0,texture.height/2,texture.width,1)
        var pixels = [UInt32](repeating:0,count:texture.width)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!,bytesPerRow:bytes.count,from:row,mipmapLevel:0)
        }
        let first = pixels[0] & 0x00ffffff
        guard pixels.contains(where:{ ($0 & 0x00ffffff) != first }) else {
            throw ProfileError.blankFrame(route.name)
        }
        return (updateTimes,renderTimes,start,peak,residentMiB())
    }

    static func makeTarget(_ device:MTLDevice,size:CGSize) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:Int(size.width),height:Int(size.height),mipmapped:false)
        descriptor.usage = [.renderTarget,.shaderRead]
        guard let texture = device.makeTexture(descriptor:descriptor) else { throw ProfileError.texture }
        return texture
    }

    static func residentMiB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size)/1_048_576
    }

    static func percentile(_ values:[Double],_ fraction:Double) -> Double {
        let sorted = values.sorted()
        return sorted[min(sorted.count-1,Int(ceil(Double(sorted.count)*fraction))-1)]
    }

    enum ProfileError: Error, CustomStringConvertible {
        case texture, commandBuffer, render(String), blankFrame(String)
        var description:String {
            switch self {
            case .texture: "Could not allocate offscreen Metal texture"
            case .commandBuffer: "Could not create Metal command buffer"
            case .render(let message): "Offscreen render failed: \(message)"
            case .blankFrame(let route): "Offscreen target remained blank on \(route)"
            }
        }
    }

    struct Options {
        let frames:Int
        let size:CGSize
        let expanded:Bool
        init(_ args:[String]) throws {
            var frames = defaultFrames, size = defaultSize, expanded = false, i = 0
            while i < args.count {
                switch args[i] {
                case "--expanded": expanded = true; i += 1
                case "--frames":
                    guard i+1 < args.count,let n=Int(args[i+1]),(30...maximumFrames).contains(n) else { throw Usage.error }
                    frames=n; i += 2
                case "--resolution":
                    guard i+1 < args.count else { throw Usage.error }
                    let parts=args[i+1].split(separator:"x",omittingEmptySubsequences:false)
                    guard parts.count==2, let width=Int(parts[0]), let height=Int(parts[1]),
                          (320...2560).contains(width), (240...1600).contains(height) else { throw Usage.error }
                    size=CGSize(width:width,height:height); i += 2
                default: throw Usage.error
                }
            }
            self.frames=frames; self.size=size; self.expanded=expanded
        }
    }
    enum Usage:Error { case error }
}
