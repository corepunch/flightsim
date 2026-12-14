import Foundation
import SceneKit
import CoreGraphics
import simd

/// Batches the authored road graph into a small set of static meshes.
enum HarborRoadRenderer {
    private struct Mesh {
        var points = [SCNVector3]()
        var normals = [SCNVector3]()
        var uvs = [CGPoint]()
        var indices = [UInt32]()

        mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                           normal: SIMD3<Float>, uv: (Float,Float,Float,Float)) {
            let first = UInt32(points.count)
            let cross = simd_cross(b-a,c-a)
            let order: [Int] = simd_dot(cross,normal) >= 0 ? [0,1,2,0,2,3] : [0,3,2,0,2,1]
            for (index,point) in [a,b,c,d].enumerated() {
                points.append(SCNVector3(point.x,point.y,point.z))
                normals.append(SCNVector3(normal.x,normal.y,normal.z))
                let (u0,u1,v0,v1) = uv
                let coords: [(Float,Float)] = [(u0,v0),(u1,v0),(u1,v1),(u0,v1)]
                uvs.append(CGPoint(x:CGFloat(coords[index].0),y:CGFloat(coords[index].1)))
            }
            if c == d {
                indices += (simd_dot(cross,normal) >= 0 ? [first,first+1,first+2] : [first,first+2,first+1])
            } else {
                indices += order.map { first + UInt32($0) }
            }
        }

        func node(_ material: SCNMaterial, name: String, order: Int = 0) -> SCNNode? {
            guard !indices.isEmpty else { return nil }
            let geometry = SCNGeometry(sources:[.init(vertices:points),.init(normals:normals),
                                                  .init(textureCoordinates:uvs)],
                                       elements:[SCNGeometryElement(indices:indices,primitiveType:.triangles)])
            geometry.firstMaterial = material
            geometry.name = name
            let node = SCNNode(geometry:geometry)
            node.name = name
            node.renderingOrder = order
            node.castsShadow = true
            return node
        }
    }

    private static let asphalt = StreetBlockRenderer.ribbonAsphalt
    private static let sidewalk = StreetBlockRenderer.concrete
    private static let curb = StreetBlockRenderer.curb
    private static let edgePaint: SCNMaterial = {
        let m = SCNMaterial()
        m.name = "HarborRoad:paint"
        m.lightingModel = .lambert
        m.diffuse.contents = paint(0xD4D0C6)
        return m
    }()
    private static let centerPaint: SCNMaterial = {
        let m = SCNMaterial()
        m.name = "HarborRoad:center-paint"
        m.lightingModel = .lambert
        m.diffuse.contents = paint(0xC8A95B)
        return m
    }()
    private static let bridgeConcrete: SCNMaterial = {
        let m = SCNMaterial()
        m.name = "HarborRoad:bridge-concrete"
        m.lightingModel = .lambert
        m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/Architecture/concrete_wall_006.jpg",
                                                          tilePixels:ArchitecturePhotos.tilePixels)
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        SurfaceTile.apply(to:m)
        return m
    }()

    private static let up = SIMD3<Float>(0,1,0)
    private static let asphaltHalfWidth: Float = 4.25
    private static let lineOffset: Float = 3.96
    private static let dashPeriod: Float = 8
    private static let dashLength: Float = 3

    private static func point(_ section: HarborRoads.Section, lateral: Float, yOffset: Float = 0) -> SIMD3<Float> {
        let p = section.center + section.right*lateral
        return SIMD3<Float>(p.x,section.height+yOffset,p.y)
    }

    private static func interpolate(_ a: HarborRoads.Section, _ b: HarborRoads.Section, at distance: Float) -> HarborRoads.Section {
        let span = b.distance-a.distance
        let t = span > 0 ? clamp((distance-a.distance)/span,0,1) : 0
        let center = a.center+(b.center-a.center)*t
        let right = simd_normalize(a.right+(b.right-a.right)*t)
        return HarborRoads.Section(center:center,right:right,height:a.height+(b.height-a.height)*t,
                                   distance:distance,bridge:a.bridge && b.bridge)
    }

    private static func appendRibbon(_ mesh: inout Mesh, _ a: HarborRoads.Section, _ b: HarborRoads.Section,
                                     low: Float, high: Float, lift: Float = 0, normal: SIMD3<Float> = up) {
        guard b.distance > a.distance else { return }
        mesh.quad(point(a,lateral:low,yOffset:lift),point(a,lateral:high,yOffset:lift),
                  point(b,lateral:high,yOffset:lift),point(b,lateral:low,yOffset:lift),normal:normal,
                  uv:(low,high,a.distance,b.distance))
    }

    private static func markings(_ edges: inout Mesh, _ center: inout Mesh,
                                 a: HarborRoads.Section, b: HarborRoads.Section) {
        let stride = b.distance-a.distance
        guard stride > 0 else { return }
        for side: Float in [-1,1] {
            appendRibbon(&edges,a,b,low:side*(lineOffset+0.025),high:side*(lineOffset-0.025),lift:0.023)
        }
        let firstDash = Int(floor(a.distance/dashPeriod))
        let lastDash = Int(floor(max(a.distance,b.distance-0.0001)/dashPeriod))
        for dash in firstDash...lastDash {
            let start = max(a.distance,Float(dash)*dashPeriod)
            let end = min(b.distance,Float(dash)*dashPeriod+dashLength)
            guard end-start > 0.001 else { continue }
            let startSection = interpolate(a,b,at:start), endSection = interpolate(a,b,at:end)
            appendRibbon(&center,startSection,endSection,low:-0.045,high:0.045,lift:0.024)
        }
    }

    private static func addRailPost(_ mesh: inout Mesh, section: HarborRoads.Section, side: Float,
                                    halfThickness: Float = 0.075, top: Float = 0.95) {
        let center = point(section,lateral:side)
        let across = SIMD3<Float>(section.right.x,0,section.right.y)*halfThickness
        let tangent = simd_normalize(SIMD3<Float>(-section.right.y,0,section.right.x))*halfThickness
        let bottom = center
        let upper = SIMD3<Float>(center.x,center.y+top,center.z)
        let corners: [SIMD3<Float>] = [bottom-across-tangent,bottom+across-tangent,
                                       bottom+across+tangent,bottom-across+tangent,
                                       upper-across-tangent,upper+across-tangent,
                                       upper+across+tangent,upper-across+tangent]
        let faces = [(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7),(4,5,6,7),(3,2,1,0)]
        for face in faces {
            let (i,j,k,l) = face
            let normal = simd_normalize(simd_cross(corners[j]-corners[i],corners[k]-corners[i]))
            mesh.quad(corners[i],corners[j],corners[k],corners[l],normal:normal,uv:(0,1,0,1))
        }
    }

    private static func addRailBeam(_ mesh: inout Mesh, a: HarborRoads.Section, b: HarborRoads.Section,
                                    lateral: Float, side: Float, y: Float, height: Float = 0.12) {
        let halfHeight = height/2
        let inside = lateral-side*0.07, outside = lateral+side*0.07
        let insideA = point(a,lateral:inside,yOffset:y-halfHeight)
        let outsideA = point(a,lateral:outside,yOffset:y-halfHeight)
        let insideB = point(b,lateral:inside,yOffset:y-halfHeight)
        let outsideB = point(b,lateral:outside,yOffset:y-halfHeight)
        let insideTopA = point(a,lateral:inside,yOffset:y+halfHeight)
        let outsideTopA = point(a,lateral:outside,yOffset:y+halfHeight)
        let insideTopB = point(b,lateral:inside,yOffset:y+halfHeight)
        let outsideTopB = point(b,lateral:outside,yOffset:y+halfHeight)
        let outward = SIMD3<Float>(side*a.right.x,0,side*a.right.y)
        mesh.quad(outsideA,outsideB,outsideTopB,outsideTopA,normal:outward,uv:(0,b.distance-a.distance,0,height))
        mesh.quad(insideB,insideA,insideTopA,insideTopB,normal:-outward,uv:(0,b.distance-a.distance,0,height))
        let topNormal = SIMD3<Float>(0,1,0)
        mesh.quad(insideTopA,outsideTopA,outsideTopB,insideTopB,normal:topNormal,uv:(0,0.14,a.distance,b.distance))
    }

    /// Join the cut ends of all approaches, leaving the outside of a
    /// T junction flush with the through road.
    private static func junctionHull(_ points: [Vec]) -> [Vec] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func chain(_ points: [Vec]) -> [Vec] {
            var hull = [Vec]()
            for p in points {
                while hull.count >= 2 {
                    let a = hull[hull.count-2], b = hull[hull.count-1]
                    let u = b-a, v = p-b
                    if u.x*v.y > u.y*v.x { break }
                    hull.removeLast()
                }
                hull.append(p)
            }
            return Array(hull.dropLast())
        }
        return chain(sorted)+chain(sorted.reversed())
    }

    /// Builds the road, accessible sidewalks, markings and bridge structures in batched meshes.
    static func make(_ roads: HarborRoads) -> SCNNode {
        let root = SCNNode()
        root.name = "HarborRoad:network"
        var carriageway = Mesh(), walks = Mesh(), curbs = Mesh(), edgeStripes = Mesh(), centerStripes = Mesh()
        var bridge = Mesh(), rail = Mesh(), apron = Mesh()

        // Pave the gaps between trimmed ribbons at shared junctions. World
        // space UVs keep the asphalt continuous across every approach.
        var mouths = [Vec:[Vec]]()
        for link in roads.links {
            func mouth(_ p: Vec, _ section: HarborRoads.Section) {
                guard distance(p,section.center) > 0.1 else { return }
                let span = section.right*(link.halfWidth+0.12)
                mouths[p,default:[]] += [section.center-span,section.center+span]
            }
            mouth(link.sections.first!.center,link.roadway.first!)
            mouth(link.sections.last!.center,link.roadway.last!)
        }
        for center in mouths.keys.sorted(by:{ $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }) {
            var ends = mouths[center]!
            let radius: Float = center == HarborCircle.market.center ? 10.65 : 5.55
            for i in 0..<24 {
                let t = Float(i)*Float.pi/12
                ends.append(center+Vec(cos(t),sin(t))*radius)
            }
            let hull = junctionHull(ends)
            func point(_ p: Vec) -> SIMD3<Float> { [p.x,0.002,p.y] }
            for i in 1..<(hull.count-1) {
                let a = point(hull[0]), b = point(hull[i]), c = point(hull[i+1])
                apron.quad(a,b,c,c,normal:up,uv:(0,1,0,1))
            }
        }
        apron.uvs = apron.points.map { CGPoint(x:CGFloat($0.x),y:CGFloat($0.z)) }
        if let node = apron.node(StreetBlockRenderer.asphalt,name:"HarborRoad:intersections") {
            root.addChildNode(node)
        }

        for link in roads.links {
            if link.surface == .street {
                let half = link.halfWidth+0.12
                for (a,b) in zip(link.roadway,link.roadway.dropFirst()) {
                    appendRibbon(&carriageway,a,b,low:-half,high:half,lift:0.003)
                }
                continue
            }
            guard link.roadway.count >= 2, link.halfWidth > 4.5 else { continue }
            let sections = link.roadway
            let walkHalf = min(1.05,max(0.85,link.halfWidth-asphaltHalfWidth))
            let asphaltEdge = link.halfWidth-walkHalf-0.12
            let curbOuter = asphaltEdge+0.07
            for (a,b) in zip(sections,sections.dropFirst()) where b.distance > a.distance {
                appendRibbon(&carriageway,a,b,low:-asphaltEdge,high:asphaltEdge)
                for side: Float in [-1,1] {
                    appendRibbon(&walks,a,b,low:side*curbOuter,high:side*link.halfWidth)
                    appendRibbon(&curbs,a,b,low:side*asphaltEdge,high:side*curbOuter)
                }
                markings(&edgeStripes,&centerStripes,a:a,b:b)
            }

            // Treat each contiguous flagged run as an independent deck span.
            guard link.surface == .bridge else { continue }
            for (a,b) in zip(sections,sections.dropFirst()) where !(a.bridge && b.bridge) {
                for side: Float in [-1,1] {
                    let outer = side*link.halfWidth
                    let baseA = point(a,lateral:outer,yOffset:-0.62)
                    let baseB = point(b,lateral:outer,yOffset:-0.62)
                    let topA = point(a,lateral:outer)
                    let topB = point(b,lateral:outer)
                    bridge.quad(baseA,topA,topB,baseB,
                                normal:SIMD3<Float>(side*a.right.x,0,side*a.right.y),
                                uv:(0,0.5,a.distance,b.distance))
                }
            }
            var start: Int? = nil
            func finishBridge(_ first: Int, _ last: Int) {
                guard last > first else { return }
                let span = Array(sections[first...last])
                for (a,b) in zip(span,span.dropFirst()) {
                    let bottomOffset: Float = -0.62
                    appendRibbon(&bridge,a,b,low:-link.halfWidth,high:link.halfWidth,lift:bottomOffset,normal:-up)
                    for side: Float in [-1,1] {
                        let outer = side*link.halfWidth
                        let lowerA = point(a,lateral:outer,yOffset:bottomOffset)
                        let lowerB = point(b,lateral:outer,yOffset:bottomOffset)
                        let upperA = point(a,lateral:outer)
                        let upperB = point(b,lateral:outer)
                        bridge.quad(lowerA,upperA,upperB,lowerB,normal:SIMD3<Float>(side*a.right.x,0,side*a.right.y),
                                    uv:(0,0.52,a.distance,b.distance))
                        // Continuous guard rails, with posts added at fixed world-distance intervals.
                        let railIn = side*(link.halfWidth-0.18)
                        addRailBeam(&rail,a:a,b:b,lateral:railIn,side:side,y:0.24,height:0.12)
                        addRailBeam(&rail,a:a,b:b,lateral:railIn,side:side,y:0.82,height:0.14)
                    }
                }
                let firstSection = sections[first], lastSection = sections[last]
                // Regular spans avoid dense supports on long sampled centerlines; both ends always get one.
                func stations(spacing: Float) -> [HarborRoads.Section] {
                    let run = lastSection.distance-firstSection.distance
                    let count = max(1,Int(ceil(run/spacing)))
                    return (0...count).map { link.sample(firstSection.distance+run*Float($0)/Float(count)) }
                }
                for section in stations(spacing:15) {
                    let center = section.center
                    let right = section.right
                    let yTop = section.height-0.62
                    let yBottom: Float = -4.5
                    let thickness: Float = 0.34
                    let center3 = SIMD3<Float>(center.x,(yTop+yBottom)/2,center.y)
                    let along = SIMD3<Float>(right.y,0,-right.x)*thickness
                    let across = SIMD3<Float>(right.x,0,right.y)*(link.halfWidth-0.35)
                    let halfY = (yTop-yBottom)/2
                    let c = center3
                    let p = [c-along-across-SIMD3<Float>(0,halfY,0),c+along-across-SIMD3<Float>(0,halfY,0),
                             c+along+across-SIMD3<Float>(0,halfY,0),c-along+across-SIMD3<Float>(0,halfY,0),
                             c-along-across+SIMD3<Float>(0,halfY,0),c+along-across+SIMD3<Float>(0,halfY,0),
                             c+along+across+SIMD3<Float>(0,halfY,0),c-along+across+SIMD3<Float>(0,halfY,0)]
                    for face in [(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7),(4,5,6,7),(3,2,1,0)] {
                        let n = simd_normalize(simd_cross(p[face.1]-p[face.0],p[face.2]-p[face.0]))
                        bridge.quad(p[face.0],p[face.1],p[face.2],p[face.3],normal:n,uv:(0,1,0,1))
                    }
                }
                for section in stations(spacing:2.4) {
                    for side: Float in [-1,1] {
                        addRailPost(&rail,section:section,side:side*(link.halfWidth-0.18))
                    }
                }
                start = nil
            }

            for index in sections.indices {
                if sections[index].bridge {
                    if start == nil { start = index }
                } else if let first = start {
                    finishBridge(first,index-1)
                }
            }
            if let first = start { finishBridge(first,sections.count-1) }
        }

        // World-space tiling keeps the concrete continuous across path joins.
        var promenade = Mesh()
        for path in roads.walks {
            let right = path.indices.map { i -> Vec in
                let t = normalize(path[min(path.count-1,i+1)]-path[max(0,i-1)])
                return Vec(-t.y,t.x)*1.25
            }
            for i in 1..<path.count {
                let a = path[i-1], b = path[i]
                promenade.quad(SIMD3<Float>(vec(a-right[i-1],0.006)),SIMD3<Float>(vec(a+right[i-1],0.006)),
                               SIMD3<Float>(vec(b+right[i],0.006)),SIMD3<Float>(vec(b-right[i],0.006)),
                               normal:up,uv:(0,1,0,1))
            }
        }
        promenade.uvs = promenade.points.map { CGPoint(x:CGFloat($0.x),y:CGFloat($0.z)) }
        for (mesh,mat,name,order) in [(promenade,sidewalk,"promenade",0),(carriageway,asphalt,"asphalt",0),(walks,sidewalk,"sidewalk",0),
                                      (curbs,curb,"curb",0),(edgeStripes,edgePaint,"edge-markings",1),
                                      (centerStripes,centerPaint,"center-markings",1),
                                      (bridge,bridgeConcrete,"bridge-deck",0),(rail,bridgeConcrete,"bridge-rails",0)] {
            if let node = mesh.node(mat,name:"HarborRoad:\(name)",order:order) { root.addChildNode(node) }
        }
        return root
    }
}
