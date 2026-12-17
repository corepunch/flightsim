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
        let pitch: Float
        let bogies: [Float]
        let parts, farParts: [Part]
    }

    static let loaded = Result {
        try RailCoachArt(vehicles:HarborData.dataDirectory().appendingPathComponent("Vehicles"))
    }

    let pitch: Float
    let firstBogie, lastBogie: Float
    private let geometry: [SCNGeometry]

    private init(vehicles: URL) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        let folder = vehicles.appendingPathComponent("Rail")
        let profile = try JSONDecoder().decode(Profile.self,from:Data(contentsOf:folder.appendingPathComponent("loop-coach.json")))
        guard profile.version==1, (12...19).contains(profile.pitch), profile.bogies.count==2,
              (-profile.pitch/2 ... -2).contains(profile.bogies[0]),
              (2 ... profile.pitch/2).contains(profile.bogies[1]) else { throw invalid }
        pitch = profile.pitch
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

        func build(_ parts: [Part]) throws -> [Surface:SCNGeometry] {
            let slots = Set(parts.map(\.material))
            guard parts.count==Surface.allCases.count, slots==Set(Surface.allCases) else { throw invalid }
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

        let near = try build(profile.parts)
        let far = try build(profile.farParts)
        geometry = Surface.allCases.compactMap { surface in
            guard let detailed = near[surface], let distant = far[surface] else { return nil }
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
            detailed.firstMaterial = paint
            distant.firstMaterial = paint
            detailed.levelsOfDetail = [SCNLevelOfDetail(geometry:distant,worldSpaceDistance:42)]
            return detailed
        }
    }

    func node() -> SCNNode {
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
        return coach
    }
}
