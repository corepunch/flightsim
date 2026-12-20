import SceneKit
import CoreGraphics
import ImageIO
import Foundation
#if os(macOS)
import AppKit
typealias Paint = NSColor
#else
import UIKit
typealias Paint = UIColor
#endif

/// Tiled meshes supply metres. One texel covers the same distance on each
/// axis, even for rectangular images. Fitted artwork keeps its authored UVs.
enum SurfaceTile {
    static let texelsPerMetre: Float = 128

    static func apply(to material: SCNMaterial, metresPerUV: Vec = [1,1]) {
        let map = material.diffuse
        let image = map.contents as! CGImage
        let scale = metresPerUV * texelsPerMetre / Vec(Float(image.width),Float(image.height))
        map.wrapS = .repeat
        map.wrapT = .repeat
        map.contentsTransform = SCNMatrix4(simd_float4x4(diagonal:[scale.x,scale.y,1,1]))
    }

    // A strip repeats in metres along its length. Its transverse coordinate
    // stays inside one course, including the two different edges.
    static let stripSampler = """
    constexpr sampler stripTile(filter::linear,mip_filter::linear,s_address::repeat,t_address::clamp_to_edge,max_anisotropy(8));
    """

    static let stripGeometry = """
    #pragma varyings
    float profile;
    float laneWeight;
    #pragma body
    out.profile = _geometry.color.g;
    out.laneWeight = _geometry.color.g > 0.0 ? _geometry.color.a : 0.0;
    _geometry.color = float4(_geometry.color.rrr,1.0);
    """

    static let walkGeometry = """
    #pragma varyings
    float lawnDepth;
    float vergeDepth;
    float course;
    #pragma body
    out.lawnDepth = _geometry.color.g;
    out.vergeDepth = _geometry.color.b;
    out.course = _geometry.color.a;
    _geometry.color = float4(_geometry.color.rrr,1.0);
    """

    // One joint every slab, with coverage reduced beyond pixel resolution.
    static let slabJoint = """
    float joint = abs(fract(uv.x/1.6+0.5)-0.5)*1.6;
    float pixel = max(0.002,fwidth(uv.x));
    float cut = (1.0-smoothstep(0.005,0.013+pixel,joint))*min(1.0,0.024/pixel);
    """

    static func isTiled(_ material: SCNMaterial) -> Bool {
        material.diffuse.wrapS == .repeat && material.diffuse.wrapT == .repeat
    }

}

/// Shared photographic materials for exteriors and trim.
/// All shared materials are immutable once constructed. UVs are in metres
/// except for the storefront and pane atlas.
enum ArchitecturePhotos {
    /// Bind the whole set to the survey before any material can cache an image.
    struct MapImages {
        let chart, landCover: CGImage
        let prints, storefronts, districtSigns, localSigns, streetArt, capitalSigns, streetTags: CGImage?
        let shelterPosters: CGImage?

        init(directory: URL) throws {
            func image(_ name: String) throws -> CGImage {
                let url = directory.appendingPathComponent(name)
                guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                      let image = CGImageSourceCreateImageAtIndex(source,0,nil)
                else { throw CocoaError(.fileReadCorruptFile,userInfo:[NSFilePathErrorKey:url.path]) }
                return image
            }
            chart = try image("radar.jpg")
            landCover = try image("landcover.png")
            func optional(_ name: String) -> CGImage? {
                guard FileManager.default.fileExists(atPath:ArchitectureCatalog.file(name).path) else { return nil }
                return ArchitecturePhotos.building(name)
            }
            prints = optional("street-prints.jpg")
            storefronts = optional("storefronts.jpg")
            districtSigns = optional("district-signs.jpg")
            localSigns = optional("local-signs.jpg")
            streetArt = optional("street-art.png")
            capitalSigns = optional("capital-signs.jpg")
            streetTags = optional("street-tags.png")
            shelterPosters = FileManager.default.fileExists(atPath:directory.appendingPathComponent("shelter-posters.jpg").path)
                ? try image("shelter-posters.jpg") : nil
        }
    }

    static let mapImages = CityResources.selected.flatMap { survey in
        Result { try MapImages(directory:survey.directory) }
    }
    static let map = try! mapImages.get()

    static func require(_ path: String, tilePixels: Int? = nil, roots: [URL] = CityResources.current.dataDirectories) -> CGImage {
        for root in roots {
            if let result = read(root.appendingPathComponent(path),tilePixels) { return result }
        }
        fatalError("Missing required texture: \(path)")
    }

    private static func read(_ url: URL,_ tilePixels: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
        if let tilePixels {
            let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                           kCGImageSourceThumbnailMaxPixelSize:tilePixels]
            return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
        }
        return CGImageSourceCreateImageAtIndex(source,0,nil)
    }

    static func building(_ file: String, tilePixels: Int? = nil) -> CGImage {
        let url = ArchitectureCatalog.file(file)
        guard let image = read(url,tilePixels) else { fatalError("Missing building texture: \(url.path)") }
        return image
    }

    static let tilePixels = 256
    private static func photo(_ name: String, tilePixels: Int? = tilePixels) -> SCNMaterial {
        let path = name + ".jpg"
        let image = building(path,tilePixels:tilePixels)
        let m = SCNMaterial()
        m.name = ArchitectureCatalog.file(path).path
        m.lightingModel = .lambert
        m.locksAmbientWithDiffuse = true
        m.diffuse.contents = image
        if tilePixels != nil { SurfaceTile.apply(to:m) }
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        return m
    }

    static let steel = photo("metal_plate_02")
    static let shopSigns = photo("shop-signs",tilePixels:nil)
    static let cinemaFascias = photo("cinema-fascias",tilePixels:nil)
    static let cornerFascias = photo("corner-fascias",tilePixels:nil)
    static let hotelFascias = photo("hotel-fascias",tilePixels:nil)
    /// The row preview grades facade photos warm. Keep trim and decks alone.
    private static func warm(_ material: SCNMaterial) -> SCNMaterial {
        material.multiply.contents = Paint(red:0.94, green:0.92, blue:0.87, alpha:1)
        return material
    }

    static let bays = ArchitectureCatalog.shared.bays.map { warm(photo($0.name,tilePixels:nil)) }
    static let panels = ArchitectureCatalog.shared.panels.map { panel in
        let tile = warm(photo(panel.name,tilePixels:nil))
        tile.diffuse.wrapS = .repeat
        tile.diffuse.wrapT = .repeat
        tile.diffuse.contentsTransform = SCNMatrix4MakeScale(0.5,0.5,1)
        return tile
    }
    static let glazing = photo("panes",tilePixels:nil)
    static let brick = photo("red_brick_03")
    static let facades = FacadeImage.allCases.map { image in
        let tile = warm(photo(image.fit.name,tilePixels:nil))
        tile.diffuse.wrapS = .repeat
        tile.diffuse.wrapT = .repeat
        return tile
    }

    static let plaster = photo("plastered_wall_02")
    static let cast = photo("concrete_wall_006")
    static let deck = photo("concrete_floor_02")
    static let roofs = [cast,deck,cast]

}

/// Regional cells own all static surfaces.
final class CityScenery: NSObject, WorldRenderer {
    let node = SCNNode()
    let coast = CoastRenderer()

    override init() {
        super.init()
        node.name = "City"
        node.addChildNode(coast.root)
    }

    func update(forCamera camera: SCNNode!, viewport: CGSize, time: Double) {
        coast.region.update(node.simdConvertPosition(.zero,from:camera))
    }
}

extension CityScenery {
    static func lettering(_ parent: SCNNode, _ words: String, center: SIMD3<Float>,
                          width: Float, height: Float, color: UInt32 = 0xF5DFB0) {
        let text=SCNText(string:words,extrusionDepth:0)
        #if os(macOS)
        text.font=NSFont(name:"HelveticaNeue-CondensedBlack",size:16)
        #else
        text.font=UIFont(name:"HelveticaNeue-CondensedBlack",size:16)
        #endif
        text.flatness=0.25
        text.firstMaterial=material(color)
        let bounds=text.boundingBox
        let min=SIMD3<Float>(bounds.min), max=SIMD3<Float>(bounds.max)
        let span=max-min
        guard span.x>0,span.y>0 else { return }
        let scale=Swift.min(width/span.x,height/span.y)
        let node=SCNNode(geometry:text)
        node.simdScale=SIMD3<Float>(repeating:scale)
        node.simdPosition=center-(min+max)*(scale/2)
        node.castsShadow=false
        parent.addChildNode(node)
    }

}

extension CityScenery {
    struct PanelMesh {
        typealias V = SIMD3<Float>
        var points = [SCNVector3](), normals = [SCNVector3](), uv = [CGPoint](), colors = [Float]()
        var materials = [SCNMaterial](), triangles = [[UInt32]]()
        var slots = [ObjectIdentifier:Int]()
        var maxStep: Float = 0.55
        let shade: (V,V) -> Float

        mutating func panel(origin: V, across: V, up: V, material: SCNMaterial) {
            let key=ObjectIdentifier(material)
            let slot: Int
            if let i=slots[key] { slot=i }
            else {
                slot=materials.count
                slots[key]=slot
                materials.append(material)
                triangles.append([])
            }
            let n=simd_normalize(simd_cross(across,up))
            let metric = SurfaceTile.isTiled(material)
            let uAxis = simd_normalize(across), vAxis = simd_normalize(up)
            let columns=max(1,Int(ceil(simd_length(across)/maxStep)))
            let rows=max(1,Int(ceil(simd_length(up)/maxStep)))
            let start=UInt32(points.count), stride=UInt32(columns+1)
            for row in 0...rows {
                let v=Float(row)/Float(rows)
                for col in 0...columns {
                    let u=Float(col)/Float(columns)
                    let p=origin+across*u+up*v
                    points.append(SCNVector3(p)); normals.append(SCNVector3(n))
                    let texel = metric ? Vec(dot(p,uAxis),-dot(p,vAxis)) : Vec(u,1-v)
                    uv.append(CGPoint(x:CGFloat(texel.x),y:CGFloat(texel.y)))
                    colors.append(shade(p,n))
                }
            }
            for row in 0..<rows {
                for col in 0..<columns {
                    let a=start+UInt32(row)*stride+UInt32(col)
                    let b=a+1, c=b+stride, d=a+stride
                    triangles[slot] += [a,b,c,a,c,d]
                }
            }
        }

        mutating func box(center: V, size: V, surfaces: [SCNMaterial],
                          exteriorHalfWidth: Float? = nil) {
            let l=center-size/2, h=center+size/2
            let x: V = [size.x,0,0], y: V = [0,size.y,0], z: V = [0,0,size.z]
            panel(origin:[l.x,l.y,h.z],across:x,up:y,material:surfaces[0]) // front
            if h.x < (exteriorHalfWidth ?? .infinity)-0.001 {
                panel(origin:[h.x,l.y,h.z],across:-z,up:y,material:surfaces[1])
            }
            panel(origin:[h.x,l.y,l.z],across:-x,up:y,material:surfaces[2])
            if l.x > -(exteriorHalfWidth ?? .infinity)+0.001 {
                panel(origin:l,across:z,up:y,material:surfaces[3])
            }
            panel(origin:[l.x,h.y,h.z],across:x,up:-z,material:surfaces[4])
            panel(origin:l,across:x,up:z,material:surfaces[5])
        }

        func node() -> SCNNode {
            let g=SCNGeometry(sources:[.init(vertices:points),.init(normals:normals),.init(textureCoordinates:uv),
                                       HarborVertexAO.source(colors)],
                              elements:triangles.map { SCNGeometryElement(indices:$0,primitiveType:.triangles) })
            g.materials=materials
            return SCNNode(geometry:g)
        }
    }

}
