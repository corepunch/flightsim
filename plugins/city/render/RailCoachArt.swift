import Foundation
import ImageIO
import SceneKit

/// One cooked coach supplies the two levels of detail for every scheduled train.
final class RailCoachArt {
    private enum Surface: String, Decodable, CaseIterable {
        case atlas, chrome, interior, rubber, window

        var textured: Bool { self == .atlas || self == .interior || self == .rubber }
    }

    private struct Part: Decodable {
        let material: Surface
        let positions, normals: [Float]
        let uvs, ambientOcclusion: [Float]?
        let indices: [UInt16]
    }

    private struct Profile: Decodable {
        let version: Int
        let pitch, axleSpacing, halfGauge: Float
        let bogies: [Float]
        let parts, farParts: [Part]
        let bogieParts, farBogieParts: [Part]
    }

    struct Mounted {
        let root: SCNNode
        let trucks: [SCNNode]
    }

    static let loaded = Result {
        let roots = try CityResources.selected.get().dataDirectories
        guard let directory = roots.first(where:{ FileManager.default.fileExists(atPath:$0.path) })
        else { throw CocoaError(.fileNoSuchFile) }
        return try RailCoachArt(vehicles:directory.appendingPathComponent("Vehicles"))
    }

    let pitch, axleSpacing, halfGauge: Float
    let firstBogie, lastBogie: Float
    private let geometry, truck: [SCNGeometry]

    private init(vehicles: URL) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        let folder = vehicles.appendingPathComponent("Rail")
        let profile = try JSONDecoder().decode(Profile.self,from:Data(contentsOf:folder.appendingPathComponent("loop-coach.json")))
        guard profile.version==2, (12...19).contains(profile.pitch), (1...3).contains(profile.axleSpacing),
              (0.65...0.8).contains(profile.halfGauge), profile.bogies.count==2,
              (-profile.pitch/2 ... -2).contains(profile.bogies[0]),
              (2 ... profile.pitch/2).contains(profile.bogies[1]) else { throw invalid }
        pitch = profile.pitch
        axleSpacing = profile.axleSpacing
        halfGauge = profile.halfGauge
        firstBogie = profile.bogies[0]
        lastBogie = profile.bogies[1]

        func image(_ url: URL,_ width: Int,_ height: Int) throws -> CGImage {
            guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                  let pixels = CGImageSourceCreateImageAtIndex(source,0,nil),
                  pixels.width==width, pixels.height==height
            else { throw CocoaError(.fileReadCorruptFile,userInfo:[NSFilePathErrorKey:url.path]) }
            return pixels
        }
        let shared = vehicles.appendingPathComponent("Shared")
        let maps: [Surface:CGImage] = [
            .atlas:try image(folder.appendingPathComponent("loop-coach.png"),1024,512),
            .interior:try image(shared.appendingPathComponent("upholstery.jpg"),128,128),
            .rubber:try image(shared.appendingPathComponent("window-trim.png"),32,4),
        ]
        let probe = try image(vehicles.appendingPathComponent("harbor-car-reflection.jpg"),384,64)
        let reflections = (0..<6).compactMap { probe.cropping(to:CGRect(x:$0*64,y:0,width:64,height:64)) }
        guard reflections.count==6 else { throw invalid }

        func build(_ parts: [Part],surfaces: Set<Surface>) throws -> [Surface:SCNGeometry] {
            let slots = Set(parts.map(\.material))
            guard parts.count==surfaces.count, slots==surfaces else { throw invalid }
            var result: [Surface:SCNGeometry] = [:]
            for part in parts {
                let count = part.positions.count/3
                let textured = part.material.textured
                guard (3...Int(UInt16.max)).contains(count), part.positions.count==3*count, part.normals.count==3*count,
                      part.positions.allSatisfy({ abs($0)<=profile.pitch/2 }),
                      part.normals.allSatisfy({ abs($0)<=1.01 }),
                      part.indices.count.isMultiple(of:3), !part.indices.isEmpty,
                      part.indices.allSatisfy({ Int($0)<count }),
                      (textured ? part.uvs?.count==2*count : part.uvs == nil),
                      part.uvs?.allSatisfy({ (0...1).contains($0) }) ?? true
                else { throw invalid }
                func vectors(_ values: [Float]) -> [SCNVector3] {
                    stride(from:0,to:values.count,by:3).map {
                        SCNVector3(SIMD3<Float>(values[$0],values[$0+1],values[$0+2]))
                    }
                }
                var sources = [SCNGeometrySource(vertices:vectors(part.positions)),
                               SCNGeometrySource(normals:vectors(part.normals))]
                if let uv = part.uvs {
                    sources.append(SCNGeometrySource(textureCoordinates:stride(from:0,to:uv.count,by:2).map {
                        CGPoint(x:CGFloat(uv[$0]),y:CGFloat(uv[$0+1]))
                    }))
                }
                if part.material != .window {
                    guard let ao = part.ambientOcclusion, ao.count==count,
                          ao.allSatisfy({ (0.88...1).contains($0) }) else { throw invalid }
                    sources.append(HarborVertexAO.source(ao))
                }
                let index = SCNGeometryElement(indices:part.indices,primitiveType:.triangles)
                let section = SCNGeometry(sources:sources,elements:[index])
                section.name = "Rail coach \(part.material.rawValue)"
                result[part.material] = section
            }
            return result
        }

        let materials = Dictionary(uniqueKeysWithValues:Surface.allCases.map { surface in
            let paint = material(surface == .window ? 0x637D83 : 0x797F81)
            paint.lightingModel = .blinn
            if let map = maps[surface] { paint.diffuse.contents = map }
            paint.diffuse.mipFilter = .linear
            paint.diffuse.maxAnisotropy = 4
            if surface == .window || surface == .atlas || surface == .chrome {
                paint.specular.contents = CGColor(gray:surface == .window ? 0.62 : 0.30,alpha:1)
                paint.shininess = 0.62
                paint.reflective.contents = reflections
                paint.reflective.intensity = surface == .window ? 0.21 : 0.12
                paint.fresnelExponent = 2.4
            }
            if surface == .window {
                paint.isDoubleSided = true
                paint.transparency = 0.38
                paint.writesToDepthBuffer = false
            }
            return (surface,paint)
        })
        func lod(_ detailed: [Part],_ distant: [Part],surfaces: Set<Surface>) throws -> [SCNGeometry] {
            let near = try build(detailed,surfaces:surfaces)
            let far = try build(distant,surfaces:surfaces)
            return Surface.allCases.filter { surfaces.contains($0) }.map { surface in
                let base = near[surface]!, fallback = far[surface]!
                base.firstMaterial = materials[surface]
                fallback.firstMaterial = materials[surface]
                base.levelsOfDetail = [SCNLevelOfDetail(geometry:fallback,worldSpaceDistance:42)]
                return base
            }
        }
        geometry = try lod(profile.parts,profile.farParts,surfaces:Set(Surface.allCases))
        truck = try lod(profile.bogieParts,profile.farBogieParts,surfaces:[.rubber,.chrome])
    }

    func mount() -> Mounted {
        let coach = SCNNode()
        coach.name = "Loop coach"
        for section in geometry {
            let node = SCNNode(geometry:section)
            if section.name == "Rail coach window" {
                node.renderingOrder = 2
                node.castsShadow = false
            }
            coach.addChildNode(node)
        }
        let trucks = (0..<2).map { _ in
            let node = SCNNode()
            node.name = "Loop coach truck"
            for section in truck { node.addChildNode(SCNNode(geometry:section)) }
            coach.addChildNode(node)
            return node
        }
        return Mounted(root:coach,trucks:trucks)
    }
}
