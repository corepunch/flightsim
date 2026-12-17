import Foundation
import SceneKit
import CoreGraphics
import ImageIO

private enum VehicleMaterial: String, Decodable, Hashable {
    case body, ivory, amber, window, interior, rubber, engine, underbody, chrome, molding, fascia, tail, spare

    var textured: Bool { self == .interior || self == .engine || self == .underbody || self == .fascia || self == .tail || self == .spare }
}

private struct VehicleMesh: Decodable {
    struct WheelSegments: Decodable {
        let near, far: Int
    }
    struct PanelRange: Decodable {
        let name: VehicleArt.Panel
        let start, end: Int
    }
    struct Hinge: Decodable {
        let name: VehicleArt.Panel
        let pivot, axis: SIMD3<Float>
        let radians: Float
    }
    let hinges: [Hinge]
    struct Part: Decodable {
        let material: VehicleMaterial
        let panels: [PanelRange]?
        let cabinStart: Int?
        let trimIndexCount: Int?
        let positions, normals: [Float]
        let uvs: [Float]?
        let indices: [UInt32]
        let ambientOcclusion: [Float]?
    }
    let version: Int
    let atlas: String
    let smokedGlass: Bool?
    struct Finish: Decodable {
        let shade, detail: String
        let floor: Float
    }
    let finish: Finish?
    let sideGraphic: SIMD3<Float>?
    let wheelRadius, wheelWidth: Float
    let wheelSegments: WheelSegments
    let wheelCenters: [[Float]]
    let reflectionMap: String
    let solidPanelFinish: Bool
    let parts: [Part]
    let farParts: [Part]
}

private enum VehicleArtError: Error {
    case malformedMesh, missingAtlas
}

final class VehicleArt {
    /// Streamed cars share one mesh per body and one set of source maps.
    final class Library {
        private var models = [String:VehicleArt]()
        fileprivate var images = [URL:CGImage]()
        fileprivate var stamps: ImpactStamps?
        fileprivate var signs: [SCNMaterialProperty]?

        func required(_ model: CarModel) -> VehicleArt {
            if let art = models[model.id] { return art }
            do {
                let directory = try HarborData.dataDirectory().appendingPathComponent("Vehicles")
                let art = try VehicleArt(directory:directory,profile:model,library:self)
                models[model.id] = art
                return art
            } catch { fatalError("Invalid vehicle \(model.id): \(error)") }
        }
    }

    enum Panel: String, Decodable, CaseIterable {
        case hood, frontLeft, frontRight, rearLeft, rearRight
    }

    private let impact: ImpactStamps
    private let glassTint: CGColor
    private let roofCrown: SIMD3<Float>
    private let hinges: [Panel:VehicleMesh.Hinge]
    private let nearCuts, farCuts: [PanelCut?]
    private let nearSkin, farSkin: [VehicleDent.Skin]
    let radius, wheelbase, wheelWidth: Float
    let nearTrim, farTrim: Int
    let floorPan: VehicleOcclusion.Pan
    fileprivate let wheelCenters: [SIMD3<Float>]
    fileprivate let body, distantBody: [SCNGeometry]
    static let discCount = 10
    private let wheelStyles: [SCNGeometry]
    private let finishMaps: FinishMaps?
    private let signs: [SCNMaterialProperty]
    private let sideGraphic: SIMD3<Float>?
    private struct FinishKey: Hashable {
        let color: UInt32
        let livery: Livery?
        let wear: Wear
    }
    private var paintedBodies: [FinishKey: (near:[SCNGeometry], far:[SCNGeometry])] = [:]

    convenience init(directory: URL, profile: CarModel = .sedan, library: Library = Library()) throws {
        let sedan = profile.id == CarModel.sedan.id
        let folder = sedan ? directory : directory.appendingPathComponent("Lineup")
        try self.init(model:folder.appendingPathComponent(profile.id+".json"),materials:directory,library:library)
        guard radius == profile.radius, wheelCenters == profile.centers,
              let pivot = hinges[profile.hinge.x>0 ? .frontRight : .frontLeft]?.pivot, distance(Vec(pivot.x,pivot.z),profile.hinge)<0.001,
              !sedan || hinges.count == Panel.allCases.count
        else { throw VehicleArtError.malformedMesh }
    }

    /// Independent body profiles reuse the same material library.
    convenience init(model: URL, materials: URL, library: Library = Library()) throws {
        let data = try Data(contentsOf:model)
        try self.init(mesh:JSONDecoder().decode(VehicleMesh.self,from:data),directory:materials,modelFolder:model.deletingLastPathComponent(),library:library)
    }

    private init(mesh: VehicleMesh, directory: URL, modelFolder: URL, library: Library) throws {
        let panels = Set(mesh.hinges.map(\.name))
        let doors = panels.subtracting([.hood])
        let bus = panels == [.frontRight]
        let segments = mesh.wheelSegments
        guard (10...24).contains(segments.near), (8...segments.near).contains(segments.far),
              segments.near.isMultiple(of:2), segments.far.isMultiple(of:2),
              mesh.version == 4, bus || doors == [.frontLeft,.frontRight] || doors == [.frontLeft,.frontRight,.rearLeft,.rearRight],
              mesh.hinges.count == panels.count,
              mesh.hinges.allSatisfy({ simd_length($0.pivot) < (bus ? 4.5 : 3) && abs(simd_length($0.axis)-1) < 0.001 && abs($0.radians) < .pi }), (0.18...0.6).contains(mesh.wheelRadius),
              (0.1...0.44).contains(mesh.wheelWidth), mesh.wheelCenters.count == 4,
              mesh.solidPanelFinish,
              !mesh.atlas.isEmpty, mesh.atlas == URL(fileURLWithPath: mesh.atlas).lastPathComponent,
              mesh.wheelCenters.allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.isFinite && abs($0) < 4 } }),
              mesh.wheelCenters.filter({ $0[2] < 0 }).count == 2 else { throw VehicleArtError.malformedMesh }
        guard let roof = mesh.parts.first(where:{ $0.material == .ivory }) ?? mesh.parts.first(where:{ $0.material == .body }),
              roof.positions.count.isMultiple(of:3),
              let crown = stride(from:0,to:roof.positions.count,by:3).filter({ roof.positions[$0] == 0 })
                .max(by:{ roof.positions[$0+1] < roof.positions[$1+1] }) else { throw VehicleArtError.malformedMesh }
        roofCrown = [0,roof.positions[crown+1],roof.positions[crown+2]]
        hinges = Dictionary(uniqueKeysWithValues:mesh.hinges.map { ($0.name,$0) })
        nearTrim = mesh.parts.reduce(0) { $0 + ($1.trimIndexCount ?? 0)/3 }
        farTrim = mesh.farParts.reduce(0) { $0 + ($1.trimIndexCount ?? 0)/3 }
        radius = mesh.wheelRadius
        wheelWidth = mesh.wheelWidth
        let zs = mesh.wheelCenters.map { $0[2] }
        wheelbase = zs.max()! - zs.min()!
        wheelCenters = mesh.wheelCenters.map { [$0[0], $0[1], $0[2]] }
        let url = directory.appendingPathComponent(mesh.atlas)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == 256, image.height == 128
        else { throw VehicleArtError.missingAtlas }
        let environment: [CGImage] = {
            let name = mesh.reflectionMap
            guard name == URL(fileURLWithPath:name).lastPathComponent,
                  let probe = CGImageSourceCreateWithURL(directory.appendingPathComponent(name) as CFURL, nil),
                  let strip = CGImageSourceCreateImageAtIndex(probe, 0, nil),
                  strip.height == 64, strip.width == 6 * strip.height else { return [] }
            return (0..<6).compactMap { strip.cropping(to:CGRect(x:$0*strip.height,y:0,width:strip.height,height:strip.height)) }
        }()
        guard environment.count == 6 else { throw VehicleArtError.missingAtlas }
        // Coaches retain their separate lamp strips. The car maps wrap
        // their lamps around the corners of the painted shell.
        let fascia = image.cropping(to:CGRect(x:4,y:4,width:248,height:40))
        let tail = image.cropping(to:CGRect(x:4,y:52,width:248,height:40))
        // Load once for every paint, panel and level of detail in the fleet.
        let shared = directory.appendingPathComponent("Shared")
        func sharedMap(_ name: String, width: Int, height: Int = 256) throws -> CGImage {
            let path = shared.appendingPathComponent(name)
            if let map = library.images[path] { return map }
            guard let source = CGImageSourceCreateWithURL(path as CFURL, nil),
                  let map = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  map.width == width, map.height == height else { throw VehicleArtError.missingAtlas }
            library.images[path] = map
            return map
        }
        guard bus == (mesh.finish == nil) else { throw VehicleArtError.malformedMesh }
        finishMaps = try mesh.finish.map { try FinishMaps($0, folder:modelFolder) }
        sideGraphic = mesh.sideGraphic
        if let rect = mesh.sideGraphic {
            guard abs(rect.x)<3, (0...2).contains(rect.y), (0.25...3).contains(rect.z)
            else { throw VehicleArtError.malformedMesh }
        }
        impact = try library.stamps ?? ImpactStamps(sharedMap("impact.png",width:256,height:128))
        library.stamps = impact
        let sheet = try sharedMap("Logos.png",width:512,height:1024)
        signs = try library.signs ?? Livery.allCases.map { livery in
            let i = livery.rawValue
            let cell = CGRect(x:i%2*256,y:i/2*128,width:256,height:128)
            guard let image = sheet.cropping(to:cell) else { throw VehicleArtError.missingAtlas }
            let map = SCNMaterialProperty(contents:image)
            map.mipFilter = .linear
            return map
        }
        library.signs = signs
        var textures: [VehicleMaterial:CGImage] = [
            .interior:try sharedMap("upholstery.jpg",width:128,height:128),
            .underbody:try sharedMap("underbody.jpg",width:128)
        ]
        if bus {
            guard let fascia, let tail else { throw VehicleArtError.missingAtlas }
            textures[.fascia] = fascia
            textures[.tail] = tail
        } else {
            textures[.rubber] = try sharedMap("window-trim.png",width:32,height:4)
        }
        if panels.contains(.hood) {
            textures[.engine] = try sharedMap("engine-bay.jpg",width:256)
        }
        if mesh.parts.contains(where: { $0.material == .spare }) {
            // The tailgate carries a factory steel spare even on alloy wheels.
            textures[.spare] = try sharedMap("Wheels/0.png",width:128,height:128)
        }
        let tint = Paint.color(mesh.smokedGlass == true ? 0x304352 : (bus ? 0xA7BEC7 : 0x637F91))
        glassTint = tint
        var palette: [VehicleMaterial: SCNMaterial] = [:]
        func geometrySet(_ parts: [VehicleMesh.Part]) throws -> [SCNGeometry] {
            let moving = Set(parts.flatMap { $0.panels?.map(\.name) ?? [] })
            let materials = Set(parts.map(\.material))
            guard moving == panels, parts.count <= 16, materials.contains(.engine) == panels.contains(.hood),
                  materials.isSuperset(of:[.body,.window,.interior,.underbody]),
                  bus ? materials.isSuperset(of:[.fascia,.tail]) : materials.isSuperset(of:[.molding,.rubber])
            else { throw VehicleArtError.malformedMesh }
            return try parts.map { part in
                let count = part.positions.count / 3
                let textured = part.material.textured || (!bus && (part.material == .rubber || part.material == .body))
                guard count > 0, count <= 65_536,
                      part.positions.count == 3 * count, part.normals.count == 3 * count,
                      (textured ? part.uvs?.count == 2 * count : part.uvs == nil),
                      part.material != .body || part.ambientOcclusion != nil,
                      !part.indices.isEmpty, part.indices.count.isMultiple(of: 3), part.indices.count <= 196_608,
                      part.indices.allSatisfy({ $0 < count }),
                      part.positions.allSatisfy({ abs($0) < 12 }), part.normals.allSatisfy({ abs($0) <= 1.01 }),
                      part.uvs?.allSatisfy({ (0...1).contains($0) }) ?? true else { throw VehicleArtError.malformedMesh }
                func xyz(_ values: [Float], at i: Int) -> SCNVector3 {
                    SCNVector3(SIMD3<Float>(values[3*i], values[3*i+1], values[3*i+2]))
                }
                let positions = (0..<count).map { xyz(part.positions, at: $0) }
                let normals = (0..<count).map { xyz(part.normals, at: $0) }
                let index = SCNGeometryElement(indices: part.indices.map(UInt16.init), primitiveType: .triangles)
                var sources = [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals)]
                if let uv = part.uvs {
                    let tex = (0..<count).map { CGPoint(x:CGFloat(uv[2*$0]),y:CGFloat(uv[2*$0+1])) }
                    sources.append(SCNGeometrySource(textureCoordinates:tex))
                } else if part.material == .window {
                    sources.append(VehicleDent.glassCoordinates(positions,normals))
                } else if bus && part.material == .body {
                    // Coaches have a solid base color. Project the same side
                    // and end charts as the painted cars onto the factory mesh.
                    let bounds = positions.map { SIMD3<Float>($0) }
                    let low = bounds.reduce(bounds[0],simd_min)
                    let high = bounds.reduce(bounds[0],simd_max)
                    let uv = zip(bounds,normals).map { point,normal -> CGPoint in
                        let t = (point-low)/simd_max(high-low,SIMD3<Float>(repeating:0.001))
                        let v = 2+92*CGFloat(1-t.y)
                        if abs(normal.z)>0.7 {
                            let u = normal.z>0 ? 130+124*CGFloat(t.x) : 2+124*CGFloat(1-t.x)
                            return CGPoint(x:u/256,y:(160+v)/256)
                        }
                        return CGPoint(x:(2+252*CGFloat(t.z))/256,y:v/256)
                    }
                    sources.append(SCNGeometrySource(textureCoordinates:uv))
                }
                if let ao = part.ambientOcclusion {
                    guard ao.count == count, ao.allSatisfy({ (0.88...1).contains($0) }) else {
                        throw VehicleArtError.malformedMesh
                    }
                    // Store object-space contact shade at the vertices rather than
                    // breaking the shared paint atlas into unique per-panel islands.
                    let color = ao.map { SIMD4<Float>($0,$0,$0,1) }
                    let data = color.withUnsafeBufferPointer { Data(buffer:$0) }
                    sources.append(SCNGeometrySource(data:data, semantic:.color, vectorCount:count,
                        usesFloatComponents:true, componentsPerVector:4, bytesPerComponent:4,
                        dataOffset:0, dataStride:MemoryLayout<SIMD4<Float>>.stride))
                }
                let geometry = SCNGeometry(sources:sources,elements:[index])
                let material = palette[part.material] ?? Self.surface(part.material, textures:textures, environment:environment, tint:tint, smoked:mesh.smokedGlass == true)
                palette[part.material] = material
                geometry.firstMaterial = material
                geometry.name = "Vehicle:\(part.material.rawValue)"
                return geometry
            }
        }
        body = try geometrySet(mesh.parts)
        distantBody = try geometrySet(mesh.farParts)
        guard let floor = body.first(where: { $0.name == "Vehicle:underbody" }) else {
            throw VehicleArtError.malformedMesh
        }
        floorPan = VehicleOcclusion.Pan(bounds:floor.boundingBox)
        nearSkin = mesh.parts.map { VehicleDent.Skin(positions:$0.positions,normals:$0.normals) }
        farSkin = mesh.farParts.map { VehicleDent.Skin(positions:$0.positions,normals:$0.normals) }
        nearCuts = try mesh.parts.map { try PanelCut($0) }
        farCuts = try mesh.farParts.map { try PanelCut($0) }
        let discs = try (0..<Self.discCount).map { try sharedMap("Wheels/\($0).png",width:128,height:128) }
        let materials = discs.map { image in
            let material = Self.vehicleMaterial()
            material.diffuse.contents = image
            material.diffuse.mipFilter = .linear
            material.diffuse.wrapS = .clamp
            material.diffuse.wrapT = .clamp
            material.specular.contents = CGColor(gray:0.10,alpha:1)
            material.shininess = 0.35
            return material
        }
        let near = Self.makeWheels(mesh,detail:true,materials:materials)
        let far = Self.makeWheels(mesh,detail:false,materials:materials)
        for (wheel,distant) in zip(near,far) {
            wheel.levelsOfDetail = [SCNLevelOfDetail(geometry:distant,worldSpaceDistance:28)]
        }
        wheelStyles = near
    }

    // Sunny midday object fill is warmer than the ambient sky. Keep this
    // response separate from the direct sun and the paint reflection.
    private static func vehicleMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.locksAmbientWithDiffuse = false
        material.ambient.contents = CGColor(gray:1,alpha:1)
        material.shaderModifiers = [.surface:"""
        #pragma body
        _surface.ambient.rgb = _surface.diffuse.rgb * float3(0.824, 0.761, 0.714);
        """]
        return material
    }

    private static func surface(_ surface: VehicleMaterial, textures: [VehicleMaterial:CGImage], environment: [CGImage], tint: CGColor, smoked: Bool) -> SCNMaterial {
        let material = vehicleMaterial()
        // The cabin must also see the inner surface when looking out.
        let painted = surface == .body || surface == .ivory
        let hasTrim = textures[.rubber] != nil
        material.isDoubleSided = painted || surface == .window || surface == .rubber || surface == .underbody
        // Open sky lights the crown. Near the road less light reaches the
        // rocker panels, including when the car is already in cast shadow.
        if painted || surface == .fascia || surface == .tail {
            material.shaderModifiers?[.surface]?.append("""

            float up = (scn_frame.inverseViewTransform * float4(_surface.normal,0.0)).y;
            float height = (scn_node.inverseModelViewTransform * float4(_surface.position,1.0)).y;
            float sky = smoothstep(-0.15,1.0,up);
            float clearance = smoothstep(0.19,1.13,height);
            float exposure = mix(0.40,0.94,clearance) + 0.30*sky;
            _surface.diffuse.rgb *= exposure;
            _surface.ambient.rgb *= exposure * (0.78+0.65*sky);
            """)
        }
        let diffuse = material.diffuse
        switch surface {
        case .amber:
            diffuse.contents = Paint.color(0xFFAB32)
            material.emission.contents = Paint.color(0xFF951B)
        case .ivory: diffuse.contents = Paint.color(0xE8E3D4)
        case .body: diffuse.contents = Paint.color(Paint.defaultColor)
        case .window: diffuse.contents = tint
        case .rubber:
            if let trim = textures[.rubber] {
                diffuse.contents = trim
                diffuse.mipFilter = .linear
            } else {
                diffuse.contents = Paint.color(0x31373B)
            }
        case .molding: diffuse.contents = Paint.color(Wear.clean.molding)
        case .chrome: diffuse.contents = Paint.color(0xA4ADB2)
        case .interior, .engine, .underbody, .fascia, .tail, .spare:
            diffuse.contents = textures[surface]
            diffuse.mipFilter = .linear
            diffuse.minificationFilter = .linear
            diffuse.magnificationFilter = .linear
            diffuse.maxAnisotropy = 4
        }
        let (level, tightness): (CGFloat, CGFloat)
        switch surface {
        case .body, .ivory: (level, tightness) = (0.26, 0.60)
        case .window:
            (level, tightness) = (0.59, 0.89)
            material.blendMode = .alpha
            material.transparencyMode = .aOne
            material.transparency = smoked ? 0.43 : (hasTrim ? 0.32 : 0.19)
            material.writesToDepthBuffer = false
            material.readsFromDepthBuffer = true
        case .interior: (level, tightness) = (0.08, 0.23)
        case .fascia, .tail: (level, tightness) = (0.32, 0.67)
        case .amber, .rubber, .engine, .underbody, .spare: (level, tightness) = (0.11, 0.37)
        case .molding: (level, tightness) = (0.012, 0.25)
        case .chrome: (level, tightness) = (0.53, 0.82)
        }
        if painted || surface == .window || surface == .chrome {
            // SceneKit samples this cube by reflected direction, so the
            // painted shell stays independent of texture coordinates.
            material.reflective.contents = environment
            material.reflective.mipFilter = .linear
            if surface == .window {
                material.reflective.intensity = smoked ? 0.24 : 0.075
                material.fresnelExponent = 2.8
            } else if surface == .chrome {
                material.shaderModifiers?[.fragment] = """
                #pragma body
                _output.color.rgb = _output.color.rgb*0.19 + 0.60*_surface.reflective.rgb;
                """
            } else {
                // Composite the clear coat after lighting. Reflect less of
                // the pavement than the skyline to preserve the shaded sills.
                material.shaderModifiers?[.surface]?.append("""

                _surface.reflective.rgb *= mix(0.08,1.0,clearance);
                """)
                material.shaderModifiers?[.fragment] = """
                #pragma body
                float3 eyeDir = normalize(_surface.view);
                float3 coatNormal = normalize(_surface.normal);
                float3 ray = reflect(-eyeDir,coatNormal);
                float elevation = (scn_frame.inverseViewTransform * float4(ray,0.0)).y;
                float skyWeight = smoothstep(-0.32,0.12,elevation);
                float grazing = 1.0-saturate(dot(eyeDir,coatNormal));
                float fresnel = 0.065 + 0.48*pow(grazing,5.0);
                float gloss = fresnel*mix(0.13,1.0,skyWeight);
                _output.color.rgb = mix(_output.color.rgb,_surface.reflective.rgb,gloss);
                """
            }
        }
        material.specular.contents = CGColor(gray: level, alpha: 1)
        material.shininess = tightness
        return material
    }

    /// Spend the near wheel's extra bands on a pressed cover. The tire,
    /// sloped rubber bead and inset disc still share one material and draw.
    private static func makeWheels(_ mesh: VehicleMesh, detail: Bool, materials: [SCNMaterial]) -> [SCNGeometry] {
        let radius = mesh.wheelRadius, h = mesh.wheelWidth / 2
        let n = detail ? mesh.wheelSegments.near : mesh.wheelSegments.far
        // Centre a tread segment over the contact patch at rest. The tread
        // and every ring use exactly the same samples at their shared edges.
        let directions = (0..<n).map { i -> SIMD3<Float> in
            let a = 2*Float.pi*(Float(i)+0.5)/Float(n)
            return [0,-cos(a),-sin(a)]
        }
        var pos: [SCNVector3] = [], norms: [SCNVector3] = [], uv: [CGPoint] = []
        var indices: [UInt16] = []
        func add(_ point: SIMD3<Float>, _ normal: SIMD3<Float>, texel: CGPoint? = nil) -> UInt16 {
            let index = UInt16(pos.count)
            pos.append(SCNVector3(point))
            norms.append(SCNVector3(normal))
            let pixel = texel ?? CGPoint(x:64+CGFloat(point.z/radius)*62,y:64-CGFloat(point.y/radius)*62)
            uv.append(CGPoint(x:pixel.x/128,y:pixel.y/128))
            return index
        }
        func ring(_ x: Float, _ scale: Float, _ axial: Float, inward: Bool = false, uvRadius: Float? = nil) -> [UInt16] {
            directions.map { radial in
                let normal = SIMD3<Float>(axial,0,0) + radial*(inward ? -1 : 1)*sqrt(1-axial*axial)
                let texel = uvRadius.map { r in
                    CGPoint(x:64+CGFloat(radial.z*r)*62,y:64-CGFloat(radial.y*r)*62)
                }
                return add(SIMD3<Float>(x,0,0)+radial*(radius*scale),normal,texel:texel)
            }
        }
        // The narrow tread uses the corner of the same map. Duplicate
        // only its UV seams. A full face uses the central 124 px disc.
        let shoulder: Float = detail ? h*0.74 : h
        func tread(_ i: Int,_ v: CGFloat,_ outside: Bool) -> UInt16 {
            let radial = directions[i%n]
            let axial: Float = outside ? 0.30 : -0.23
            return add([outside ? shoulder : -h,0,0]+radial*radius,
                       [axial,0,0]+radial*sqrt(1-axial*axial),texel:CGPoint(x:outside ? 17 : 2,y:v))
        }
        for i in 0..<n {
            let a = tread(i,2,false), b = tread(i+1,18,false)
            let c = tread(i,2,true), d = tread(i+1,18,true)
            indices += [a,b,c,b,d,c]
        }
        var previous = [UInt16]()
        func band(_ next: [UInt16]) {
            for i in 0..<n {
                let j = (i+1)%n
                indices += [previous[i],previous[j],next[i],previous[j],next[j],next[i]]
            }
            previous = next
        }
        let cover: Float = 0.62
        let recess = h*0.68
        if detail {
            previous = ring(shoulder,1,0.3)
            band(ring(h,0.90,0.91))
            // Roll the rubber in toward the recessed face. Stop its UVs
            // inside the dark bead, clear of the silver rim even at mid-chord.
            let bead: Float = 0.73
            let slope = simd_normalize(SIMD2<Float>((bead-cover)*radius,h-recess))
            let roll = simd_normalize(slope + SIMD2<Float>(1,0))
            band(ring(h,bead,roll.x,inward:true))
            band(ring(recess,cover,slope.x,inward:true,uvRadius:0.67))
        }
        for side: Float in [-1,1] {
            let dish = detail && side > 0
            let x = dish ? recess : h*side
            let center = add([x,0,0],[side,0,0])
            let rim = ring(x,dish ? cover : 1,side)
            for i in 0..<n {
                let j = (i+1)%n
                indices += side>0 ? [center,rim[i],rim[j]] : [center,rim[j],rim[i]]
            }
        }
        let sources = [SCNGeometrySource(vertices:pos),SCNGeometrySource(normals:norms),
                       SCNGeometrySource(textureCoordinates:uv)]
        let element = SCNGeometryElement(indices:indices,primitiveType:.triangles)
        return materials.map { finish in
            let geometry = SCNGeometry(sources:sources,elements:[element])
            geometry.firstMaterial = finish
            geometry.name = "Vehicle:wheel"
            return geometry
        }
    }

    /// Row-major slots in Shared/Logos.png. A company owns its paint
    /// independently of the wheel style and the vehicle model.
    enum Livery: Int, CaseIterable {
        case transport, plumbing, pizza, shuttle, police, taxi, electric, courier
        case florist, laundry, tow, ice, hotel, radio, repair, news

        var paint: UInt32 {
            switch self {
            case .transport: return 0x22658B
            case .plumbing: return 0x8AC6CE
            case .pizza: return 0xBE352B
            case .shuttle: return 0xF0B61D
            case .police: return 0x0B0D11
            case .taxi: return 0xFFCA12
            case .electric: return 0xCB602B
            case .courier: return 0x287562
            case .florist: return 0x9E3D59
            case .laundry: return 0x307FA7
            case .tow: return 0x8D2728
            case .ice: return 0x52B9B0
            case .hotel: return 0x254E3E
            case .radio: return 0x653E76
            case .repair: return 0x42495B
            case .news: return 0xC0C6C5
            }
        }
    }

    enum Wear: Int, CaseIterable {
        case clean, dusty, worn, rusty

        // Unpainted plastic chalks in the sun, independently of the tires.
        var molding: UInt32 {
            switch self {
            case .clean: return 0x070709
            case .dusty: return 0x303134
            case .worn: return 0x545557
            case .rusty: return 0x737475
            }
        }

        func allowed(for livery: Livery?) -> Wear {
            switch livery {
            case .taxi, .police, .hotel, .shuttle: return .clean
            default: return self
            }
        }
    }

    /// Both LODs and all finishes share the relief and untinted lighting.
    private struct FinishMaps {
        let shade, detail: SCNMaterialProperty
        let floor: Float

        init(_ spec: VehicleMesh.Finish, folder: URL) throws {
            func map(_ file: String) throws -> SCNMaterialProperty {
                let url = folder.appendingPathComponent(file)
                guard url.lastPathComponent == file,
                      let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                      let image = CGImageSourceCreateImageAtIndex(source,0,nil),
                      image.width == 256, image.height == 256 else { throw VehicleArtError.missingAtlas }
                let result = SCNMaterialProperty(contents:image)
                result.mipFilter = .linear
                return result
            }
            shade = try map(spec.shade)
            detail = try map(spec.detail)
            guard (0.1...0.6).contains(spec.floor) else { throw VehicleArtError.malformedMesh }
            floor = spec.floor
        }
    }

    private func apply(_ finish: FinishKey, to material: SCNMaterial, trimOnly: Bool = false) {
        var uniforms = ""
        var graphics = ""
        if !trimOnly, let livery = finish.livery, var rect = sideGraphic {
            if livery == .police { rect.z = min(rect.z,0.42) }
            // Reverse the far side so both signs read left to right.
            material.setValue(signs[livery.rawValue],forKey:"companySign")
            material.setValue(NSValue(scnVector3:SCNVector3(rect)),forKey:"signRect")
            uniforms += """
            texture2d<float> companySign;
            float3 signRect;

            """
            graphics = """
            float2 signUV = (panelPoint.zy-signRect.xy)*float2(-sign(panelPoint.x),-2.0)/signRect.z + 0.5;
            constexpr sampler signSampler(filter::linear,mip_filter::linear,address::clamp_to_zero);
            float4 ink = companySign.sample(signSampler,signUV);
            if (abs(panelPoint.x)>0.68) {
                _surface.diffuse.rgb = mix(_surface.diffuse.rgb,ink.rgb,ink.a*printOpacity);
            }

            """
        }
        // The print receives the same relief as the paint. Hardware sits
        // above it and weathering is applied last.
        if let maps = finishMaps {
            material.setValue(maps.shade,forKey:"panelShade")
            uniforms += "texture2d<float> panelShade;\n"
        }
        let detail = finishMaps?.detail ?? SCNMaterialProperty(contents:ImpactStamps.canvas(1,1).makeImage()!)
        material.setValue(detail,forKey:"panelDetail")
        uniforms += "texture2d<float> panelDetail;\n"
        graphics += """
        constexpr sampler paintSampler(filter::linear,mip_filter::linear,address::clamp_to_edge);
        float2 paintUV = _surface.diffuseTexcoord;
        \(finishMaps == nil ? "" : "_surface.diffuse.rgb *= panelShade.sample(paintSampler,paintUV).r*1.35;")
        // The lower copy only supplies the right side and right half-decks.
        float2 detailUV = paintUV;
        if (panelDetail.get_height() == 512) { detailUV.y *= 0.5; }
        // Take derivatives before switching halves. A discontinuity would
        // select the smallest mip and draw a line down the car's center.
        auto footprint = gradient2d(dfdx(detailUV),dfdy(detailUV));
        if (panelDetail.get_height() == 512 && paintUV.y < 0.625 && panelPoint.x > 0.0) {
            detailUV.y += 0.5;
        }
        float4 hardware = panelDetail.sample(paintSampler,detailUV,footprint);
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb,hardware.rgb,hardware.a);

        """
        var layers = ""
        if !trimOnly && finish.wear != .clean {
            // Use the same fine mineral grain as the street materials.
            // One model-space sample field follows the hinges and both LODs.
            let axles = wheelCenters.map(\.z)
            let age = Float(finish.wear.rawValue)/3
            material.setValue(NSNumber(value:finishMaps?.floor ?? floorPan.center.y),forKey:"sillHeight")
            let profile = SIMD4<Float>(axles.min()!,axles.max()!,radius,age)
            material.setValue(NSValue(scnVector4:SCNVector4(profile)),forKey:"roadProfile")
            material.setValue(ArchitecturePhotos.cast.diffuse,forKey:"roadGrain")
            uniforms += """
            texture2d<float> roadGrain;
            float4 roadProfile;
            float sillHeight;

            """
            layers = """
            constexpr sampler roadSampler(filter::linear,mip_filter::linear,address::repeat);
            float age = roadProfile.w;
            float r = roadProfile.z;
            float2 offsets = abs(panelPoint.z-roadProfile.xy);
            float nearest = min(offsets.x,offsets.y);
            float sill = panelPoint.y-sillHeight;
            float lip = length(float2(nearest,max(0.0,panelPoint.y-r)))-1.13235*r;
            float side = smoothstep(0.65,0.82,abs(panelPoint.x));
            float arch = side*(1.0-smoothstep(0.0,0.11,abs(lip)));
            float low = 1.0-smoothstep(0.0,0.55,sill);
            float edge = max(arch,1.0-smoothstep(0.0,0.10,sill));
            float2 uv = float2(panelPoint.z + 0.63*panelPoint.x,panelPoint.y);
            // Cross the grain at different angles so the mineral streaks
            // cannot line up into stripes on long, flat doors.
            float2 coarseUV = float2(0.8*uv.x-0.6*uv.y,0.6*uv.x+0.8*uv.y);
            float2 fineUV = float2(0.6*uv.x+0.8*uv.y,0.6*uv.y-0.8*uv.x);
            float broad = roadGrain.sample(roadSampler,coarseUV*1.35).g;
            float fine = roadGrain.sample(roadSampler,fineUV*3.1).g;
            float grit = saturate(0.5+3.0*(broad-fine)/max(0.08,broad+fine));
            float flakes = roadGrain.sample(roadSampler,uv*float2(6.7,5.3)).g;
            float pits = saturate(0.5+2.2*(fine-flakes)/max(0.08,fine+flakes));
            float chips = smoothstep(0.56,0.80,0.6*pits+0.4*grit);
            printOpacity = 1.0-smoothstep(0.15,1.0,age)*(0.28+0.72*chips);
            \(graphics)
            float spray = side*(1.0-smoothstep(0.0,0.34,abs(lip)));
            float dirt = 0.30*age*saturate(0.64*low+0.38*spray+0.24*edge)*(0.18+0.78*grit);
            float3 dust = mix(float3(0.075,0.052,0.033),float3(0.37,0.29,0.19),grit);
            _surface.diffuse.rgb = mix(_surface.diffuse.rgb,dust,dirt);
            float corrosion = edge*0.55*smoothstep(0.48,1.0,age)*smoothstep(0.69,0.92,grit*0.40+edge*0.47+pits*0.18);
            float3 oxide = mix(float3(0.052,0.016,0.006),float3(0.34,0.078,0.015),pits);
            _surface.diffuse.rgb = mix(_surface.diffuse.rgb,oxide,corrosion);
            float polish = (1.0-0.32*age)*(1.0-saturate(dirt+corrosion));
            _surface.specular.rgb *= polish;
            _surface.reflective.rgb *= polish;

            """
        } else {
            layers = graphics
        }
        guard !layers.isEmpty else { return }
        material.shaderModifiers?[.surface] = material.shaderModifiers?[.surface]?.replacingOccurrences(
            of:"#pragma body",with:"""
            #pragma arguments
            \(uniforms)
            #pragma body
            float3 panelPoint = (scn_node.inverseModelViewTransform * float4(_surface.position,1.0)).xyz;
            float printOpacity = 1.0;
            \(layers)
            """)
    }

    struct Finish {
        private static func services(for model: CarModel) -> [Livery] {
            switch model.id {
            case "regent": return [.taxi,.police,.radio,.news]
            case "marlin","sirocco": return [.radio,.pizza,.news]
            case "pico","coral": return [.florist,.pizza,.courier]
            case "estero": return [.news,.courier,.florist,.transport]
            case "muelle": return [.transport,.plumbing,.electric,.laundry,.ice]
            case "bahia": return [.shuttle,.hotel,.transport,.courier]
            case "cayo","sierra": return [.repair,.tow,.electric]
            default: return Livery.allCases
            }
        }

        let paint: UInt32
        let disc: Int
        let livery: Livery?
        let wear: Wear

        // Keep a mix of private and service finishes even on a short block.
        private static let mix: [(wear: Wear, marked: Bool)] = [
            (.rusty,false), (.worn,true), (.dusty,false), (.clean,false),
            (.dusty,false), (.worn,false), (.rusty,true), (.clean,true)
        ]

        // Swift seeds its hash per process. A streamed car recovers the
        // same finish for this session, even after leaving view.
        init(car: Car) {
            if car.bus != nil {
                paint = car.style == 1 ? 0x008C94 : 0xD54D2C
                disc = 6
                livery = nil
                wear = .clean
                return
            }
            var hash = Hasher()
            hash.combine(car.id)
            hash.combine(car.style)
            let seed = UInt(bitPattern:hash.finalize())
            if car.style<2 {
                livery = nil
                wear = car.style==0 ? .dusty : .worn
            } else {
                let slot = Self.mix[(car.style-2) % Self.mix.count]
                wear = slot.wear
                if slot.marked {
                    let jobs = Self.services(for:car.model).filter { slot.wear.allowed(for:$0) == slot.wear }
                    livery = jobs[Int((seed >> 16) % UInt(jobs.count))]
                } else {
                    livery = nil
                }
            }
            paint = livery?.paint ?? Paint.traffic[Int(seed % UInt(Paint.traffic.count))]
            disc = Int((seed / UInt(Paint.traffic.count)) % UInt(VehicleArt.discCount))
        }
    }

    enum Paint {
        static let defaultColor: UInt32 = 0x407786
        fileprivate static let traffic: [UInt32] = [
            defaultColor, 0x733E45, 0x898273, 0x445C6E, 0x667454, 0xBF4B39,
            0xD6CAAC, 0x267B78, 0xD58B32, 0x35415B, 0x343338, 0xA7B4B8,
            0x22658B, 0xBE352B, 0xFFCA12, 0x254E3E
        ]
        static func color(_ rgb: UInt32) -> CGColor {
            CGColor(red:CGFloat((rgb >> 16) & 255)/255,
                    green:CGFloat((rgb >> 8) & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:1)
        }
    }

    private func surfaces(paint rgb: UInt32, livery: Livery? = nil, wear: Wear) -> (near:[SCNGeometry], far:[SCNGeometry]) {
        let color = livery?.paint ?? (rgb & 0xFFFFFF)
        let key = FinishKey(color:color,livery:livery,wear:wear)
        if let pair = paintedBodies[key] { return pair }
        func recolor(_ geometries: [SCNGeometry], cuts: [PanelCut?]) -> [SCNGeometry] {
            zip(geometries,cuts).map { src,cut in
                let faded = src.name == "Vehicle:molding" && wear != .clean
                guard faded || src.name == "Vehicle:body", let old = src.firstMaterial,
                      let material = old.copy() as? SCNMaterial else { return src }
                if faded {
                    let trim = SCNGeometry(sources:src.sources,elements:src.elements)
                    trim.name = src.name
                    material.diffuse.contents = Paint.color(wear.molding)
                    trim.firstMaterial = material
                    return trim
                }
                let patrol = livery == .police ? cut?.twoTone : nil
                let geometry = SCNGeometry(sources:src.sources,elements:patrol ?? src.elements)
                material.diffuse.contents = Paint.color(color)
                geometry.name = src.name
                if patrol != nil {
                    apply(key,to:material,trimOnly:true)
                    let cabin = old.copy() as! SCNMaterial
                    cabin.diffuse.contents = Paint.color(0xF5F6F5)
                    apply(key,to:cabin)
                    geometry.materials = [material,cabin]
                } else {
                    apply(key,to:material)
                    geometry.firstMaterial = material
                }
                return geometry
            }
        }
        let pair=(recolor(body,cuts:nearCuts),recolor(distantBody,cuts:farCuts))
        // Bound cached material variants even if someone scrubs a color picker.
        if paintedBodies.count >= 32 { paintedBodies.removeAll(keepingCapacity:true) }
        paintedBodies[key]=pair
        return pair
    }

    /// Index ranges reference the welded surface. Leave every parked and
    /// traffic car batched until a panel actually needs its own transform.
    private struct PanelCut {
        struct Group: Hashable {
            let panel: Panel?
            let cabin: Bool
        }
        let triangles: [Group:[UInt16]]
        let twoTone: [SCNGeometryElement]?

        init?(_ part: VehicleMesh.Part) throws {
            guard let ranges = part.panels else { return nil }
            var groups: [Group:[UInt16]] = [:]
            var cursor = 0
            let indices = part.indices.map(UInt16.init)
            let split = part.cabinStart ?? indices.count
            if part.material == .body {
                guard split > 0, split < indices.count, split.isMultiple(of:3) else {
                    throw VehicleArtError.malformedMesh
                }
                twoTone = [indices[..<split],indices[split...]].map {
                    SCNGeometryElement(indices:Array($0),primitiveType:.triangles)
                }
            } else {
                twoTone = nil
            }
            // The fixed roof and the decks have no hinge, but retain
            // different paint even when the moving panels are detached.
            func append(_ start: Int,_ end: Int,_ panel: Panel?) {
                if start < min(end,split) {
                    groups[Group(panel:panel,cabin:false),default:[]] += indices[start..<min(end,split)]
                }
                if max(start,split) < end {
                    groups[Group(panel:panel,cabin:true),default:[]] += indices[max(start,split)..<end]
                }
            }
            for range in ranges {
                guard range.start >= cursor, range.end > range.start, range.end <= indices.count,
                      range.start.isMultiple(of:3), range.end.isMultiple(of:3) else {
                    throw VehicleArtError.malformedMesh
                }
                append(cursor,range.start,nil)
                append(range.start,range.end,range.name)
                cursor = range.end
            }
            append(cursor,indices.count,nil)
            triangles = groups
        }

        func split(for open: Set<Panel>, twoTone: Bool) -> [Group:[UInt16]]? {
            guard triangles.keys.contains(where: { key in key.panel.map { open.contains($0) } ?? false }) else { return nil }
            var batches: [Group:[UInt16]] = [:]
            for (group,indices) in triangles {
                let panel = group.panel.flatMap { open.contains($0) ? $0 : nil }
                batches[Group(panel:panel,cabin:twoTone && group.cabin),default:[]] += indices
            }
            return batches
        }
    }

    final class Mounted {
        let wheels: [SCNNode]
        let near, far: SCNNode
        let livery: Livery?
        let wear: Wear
        fileprivate var dent: VehicleDent?
        fileprivate var paint: UInt32
        fileprivate var panels: [Panel:[SCNNode]] = [:]
        fileprivate var open: [Panel:Float] = [:]

        fileprivate init(wheels: [SCNNode], near: SCNNode, far: SCNNode, paint: UInt32, livery: Livery?, wear: Wear) {
            self.wear = wear
            self.livery = livery
            self.wheels = wheels
            self.paint = paint
            self.near = near
            self.far = far
        }
    }

    /// A restored or newly streamed car starts in its saved shape. Only
    /// live transitions hand the departing panel to the debris effect.
    func setDamage(_ damage: CarDamage, model: CarModel, on mounted: Mounted,
                   release: ((Panel,SCNNode) -> Void)? = nil) {
        let old = mounted.dent?.damage ?? CarDamage()
        guard old != damage else { return }
        mounted.dent = damage.rawValue == 0 ? nil : VehicleDent(
            damage:damage,model:model,crown:roofCrown.y,
            finish:ImpactFinish(impact,damage:damage,model:model,tint:glassTint))
        if mounted.livery == .police {
            let beacon = mounted.near.parent?.childNode(withName:"Vehicle:beacon",recursively:false)
            beacon?.simdPosition = mounted.dent?.point(roofCrown) ?? roofCrown
        }
        let pair = surfaces(paint:mounted.paint,livery:mounted.livery,wear:mounted.wear)
        for (root,skins,base) in [(mounted.near,nearSkin,pair.near),(mounted.far,farSkin,pair.far)] {
            for (node,(skin,original)) in zip(root.childNodes,zip(skins,base)) {
                if let dent = mounted.dent {
                    let bent = skin.bent(original,by:dent)
                    bent.materials = dent.finish.materials(for:original)
                    node.geometry = bent
                } else {
                    node.geometry = original
                }
            }
        }
        var departing = [Panel:SCNNode]()
        if release != nil, let dent = mounted.dent {
            for (panel,hinge) in hinges where panel.level(old)<7 && panel.level(damage)==7 {
                let piece = SCNNode()
                let offset: SIMD3<Float> = panel == .hood ? [0,0,-0.65] : [0,0,0.52]
                let center = dent.point(hinge.pivot+offset)
                var pivot = matrix_identity_float4x4
                pivot.columns.3 = SIMD4(center,1)
                piece.simdPivot = pivot
                piece.simdPosition = center
                departing[panel] = piece
            }
        }
        separate(mounted,departing:departing)
        for (panel,node) in departing { release?(panel,node) }
    }

    /// Keep closed panels batched. A missing panel contributes no indices
    /// to either body, even when another door starts or stops moving.
    private func separate(_ mounted: Mounted, departing: [Panel:SCNNode] = [:]) {
        let damage = mounted.dent?.damage ?? CarDamage()
        let split = Set(hinges.keys.filter { mounted.open[$0] != nil || $0.level(damage) >= 4 })
        mounted.panels.removeAll(keepingCapacity:true)
        for (root,cuts) in [(mounted.near,nearCuts),(mounted.far,farCuts)] {
            for node in root.childNodes.dropFirst(cuts.count) { node.removeFromParentNode() }
            for (node,cut) in zip(root.childNodes,cuts) {
                guard let source = node.geometry else { continue }
                node.isHidden = source.name == "Vehicle:engine" && !split.contains(.hood)
                guard let cut, let groups = cut.split(for:split,twoTone:source.materials.count == 2) else { continue }
                node.isHidden = true
                for (group,indices) in groups {
                    let missing = group.panel.map { $0.level(damage) == 7 } ?? false
                    let debris = group.panel.flatMap { departing[$0] }
                    if missing && (root !== mounted.near || debris == nil) { continue }
                    let element = SCNGeometryElement(indices:indices,primitiveType:.triangles)
                    let geometry = SCNGeometry(sources:source.sources,elements:[element])
                    geometry.name = source.name
                    let material = (group.cabin ? source.materials.last : source.firstMaterial)?.copy() as? SCNMaterial
                    material?.isDoubleSided = true
                    geometry.firstMaterial = material
                    let piece = SCNNode(geometry:geometry)
                    piece.renderingOrder = node.renderingOrder
                    piece.castsShadow = node.castsShadow
                    if let debris {
                        debris.addChildNode(piece)
                        continue
                    }
                    if let panel = group.panel, let hinge = hinges[panel] {
                        var pivot = matrix_identity_float4x4
                        let anchor = mounted.dent?.point(hinge.pivot) ?? hinge.pivot
                        pivot.columns.3 = SIMD4<Float>(anchor,1)
                        piece.simdPivot = pivot
                        piece.simdPosition = anchor
                        mounted.panels[panel, default:[]].append(piece)
                    }
                    root.addChildNode(piece)
                }
            }
        }
        pose(mounted)
    }

    func setOpening(_ fraction: Float, for panel: Panel, on mounted: Mounted) {
        guard hinges[panel] != nil, fraction.isFinite else { return }
        let amount = min(1,max(0,fraction))
        let previous = mounted.open[panel] ?? 0
        guard previous != amount else { return }
        mounted.open[panel] = amount > 0 ? amount : nil
        if previous == 0 || amount == 0 { separate(mounted) }
        else { pose(mounted) }
    }

    private func pose(_ mounted: Mounted) {
        let damage = mounted.dent?.damage ?? CarDamage()
        for (part,nodes) in mounted.panels {
            guard let hinge = hinges[part] else { continue }
            let loose = Float(max(0,part.level(damage)-3)) * (part == .hood ? 0.055 : 0.13)
            let value = max(loose,mounted.open[part] ?? 0)
            let rotation = simd_quatf(angle:hinge.radians*value,axis:hinge.axis)
            for node in nodes { node.simdOrientation = rotation }
        }
    }

    func repaint(_ mounted: Mounted, to rgb: UInt32) {
        guard mounted.livery == nil else { return }
        mounted.paint = rgb
        let pair = surfaces(paint:rgb,wear:mounted.wear)
        for (root,geometries) in [(mounted.near,pair.near),(mounted.far,pair.far)] {
            for (node,geometry) in zip(root.childNodes,geometries) where geometry.name == "Vehicle:body" {
                if let dent = mounted.dent { node.geometry?.materials = dent.finish.materials(for:geometry) }
                else { node.geometry = geometry }
            }
        }
        separate(mounted)
    }

    // A compact revolving-light housing on the actual crown of the roof.
    // The same mount stays visible across the body LOD switch.
    private lazy var beacon: SCNNode = {
        // The light has a straight base and a domed cap above the roof.
        let profile: [(radius: Float, y: Float, slope: Float)] = [
            (0.131,-0.009,0), (0.131,0.038,0), (0.119,0.132,0.52)
        ]
        let sides = 6
        var points = [SCNVector3](), normals = [SCNVector3]()
        var bands = [[UInt16](),[UInt16]()]
        for (row,ring) in profile.enumerated() {
            for i in 0..<sides {
                let angle = Float(i)*2*Float.pi/Float(sides)
                let radial = SIMD3<Float>(cos(angle),0,sin(angle))
                points.append(SCNVector3(radial*ring.radius + [0,ring.y,0]))
                normals.append(SCNVector3(radial*sqrt(1-ring.slope*ring.slope) + [0,ring.slope,0]))
                guard row > 0 else { continue }
                let a = UInt16((row-1)*sides+i), b = UInt16((row-1)*sides+(i+1)%sides)
                let n = UInt16(sides)
                bands[row == 1 ? 0 : 1] += [a,a+n,b,b,a+n,b+n]
            }
        }
        let top = UInt16(points.count)
        points.append(SCNVector3(0,0.176,0))
        normals.append(SCNVector3(0,1,0))
        for i in 0..<sides {
            let start = top-UInt16(sides)
            bands[1] += [top,start+UInt16((i+1)%sides),start+UInt16(i)]
        }
        let geometry = SCNGeometry(sources:[SCNGeometrySource(vertices:points),SCNGeometrySource(normals:normals)],
                                   elements:bands.map { SCNGeometryElement(indices:$0,primitiveType:.triangles) })
        geometry.materials = [UInt32(0x24262A),0xD50916].map { color in
            let material = Self.vehicleMaterial()
            material.diffuse.contents = Paint.color(color)
            material.specular.contents = CGColor(gray:0.65,alpha:1)
            material.shininess = 0.65
            return material
        }
        let assembly = SCNNode(geometry:geometry)
        assembly.name = "Vehicle:beacon"
        assembly.simdPosition = roofCrown
        return assembly
    }()

    /// Each wheel receives its complete transform from the vehicle solver.
    func mount(on root: SCNNode, paint: UInt32 = Paint.defaultColor, disc: Int = 0, livery: Livery? = nil, wear: Wear = .clean) -> Mounted {
        func install(_ geo: [SCNGeometry], as name: String) -> SCNNode {
            let group = SCNNode()
            group.name = name
            for geometry in geo {
                let node = SCNNode(geometry:geometry)
                if geometry.name == "Vehicle:engine" { node.isHidden = true }
                if geometry.name == "Vehicle:window" {
                    // Draw glass after the opaque cabin, without casting a solid shadow.
                    node.renderingOrder = 8
                    node.castsShadow = false
                }
                group.addChildNode(node)
            }
            root.addChildNode(group)
            return group
        }
        let condition = wear.allowed(for:livery)
        let surfaces = surfaces(paint:paint,livery:livery,wear:condition)
        let near = install(surfaces.near,as:"Vehicle:near")
        let far = install(surfaces.far,as:"Vehicle:far")
        far.isHidden = true
        if livery == .police { root.addChildNode(beacon.clone()) }
        let wheel = wheelStyles[disc]
        let wheels = wheelCenters.map { center in
            let pivot = SCNNode()
            pivot.simdPosition = center
            let tire = SCNNode(geometry:wheel)
            if center.x < 0 { tire.simdEulerAngles.y = .pi }
            pivot.addChildNode(tire)
            root.addChildNode(pivot)
            return pivot
        }
        return Mounted(wheels:wheels,near:near,far:far,paint:paint,livery:livery,wear:condition)
    }
}
