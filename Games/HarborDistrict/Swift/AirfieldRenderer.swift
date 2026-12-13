import Foundation
import SceneKit
import simd
#if os(macOS)
import AppKit
private typealias AirfieldColor = NSColor
#else
import UIKit
private typealias AirfieldColor = UIColor
#endif

/// Render-only adapter; aircraft dynamics and control ownership stay in the world.
final class AirfieldRenderer {
    let aircraft = SCNNode()
    private let attitude = SCNNode()
    private let propeller = SCNNode()
    private let propBlur: SCNNode

    init() {
        aircraft.name = "Civilian trainer"
        aircraft.addChildNode(attitude)
        attitude.addChildNode(Self.trainer())

        let spinner = Self.material(0xE2B55B)
        let prop = Self.material(0x303B45)
        let tips = Self.material(0xF5D385)
        propeller.simdPosition = SIMD3(0, 1.18, -3.09)
        attitude.addChildNode(propeller)
        Self.box(propeller, SIMD3(0,0,0), SIMD3(0.13,1.88,0.07), prop, bevel:0.03)
        for end: Float in [-0.88,0.88] {
            Self.box(propeller, SIMD3(0,end,-0.005), SIMD3(0.136,0.16,0.073), tips)
        }
        let hub = SCNCone(topRadius:0.045,bottomRadius:0.16,height:0.25)
        hub.radialSegmentCount = 10
        hub.firstMaterial = spinner
        let hubNode = SCNNode(geometry:hub)
        hubNode.simdPosition = SIMD3(0,1.18,-3.18)
        hubNode.simdEulerAngles.x = -.pi/2
        attitude.addChildNode(hubNode)

        let blurMaterial = Self.material(0xF5D9A2, unlit:true)
        blurMaterial.transparency = 0.19
        blurMaterial.isDoubleSided = true
        blurMaterial.writesToDepthBuffer = false
        let blur = SCNCylinder(radius:0.98,height:0.015)
        blur.radialSegmentCount = 16
        blur.firstMaterial = blurMaterial
        propBlur = SCNNode(geometry:blur)
        propBlur.simdPosition = SIMD3(0,1.18,-3.10)
        propBlur.simdEulerAngles.x = .pi/2
        propBlur.isHidden = true
        propBlur.castsShadow = false
        attitude.addChildNode(propBlur)
    }

    func update(position:SIMD2<Float>, yaw:Float, height:Float,
                pitch:Float, roll:Float, speed:Float) {
        aircraft.simdPosition = SIMD3(position.x, height, position.y)
        aircraft.simdEulerAngles.y = -yaw
        attitude.simdEulerAngles = SIMD3(pitch,0,roll)
        let spinning = abs(speed) > 0.35
        if spinning && propeller.action(forKey:"spin") == nil {
            propeller.runAction(.repeatForever(.rotateBy(x:0,y:0,z:2 * .pi,duration:0.10)),
                                forKey:"spin")
        } else if !spinning {
            propeller.removeAction(forKey:"spin")
        }
        propBlur.isHidden = abs(speed) < 14
    }

    private static func material(_ rgb:UInt32, unlit:Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = unlit ? .constant : .lambert
        m.diffuse.contents = AirfieldColor(red:CGFloat((rgb >> 16) & 255)/255,
                                            green:CGFloat((rgb >> 8) & 255)/255,
                                            blue:CGFloat(rgb & 255)/255,alpha:1)
        return m
    }

    @discardableResult
    private static func box(_ parent:SCNNode, _ origin:SIMD3<Float>, _ size:SIMD3<Float>,
                            _ paint:SCNMaterial, bevel:CGFloat = 0) -> SCNNode {
        let geometry = SCNBox(width:CGFloat(size.x), height:CGFloat(size.y), length:CGFloat(size.z),
                              chamferRadius:bevel)
        geometry.chamferSegmentCount = 1
        geometry.firstMaterial = paint
        let n = SCNNode(geometry:geometry)
        n.simdPosition = origin
        parent.addChildNode(n)
        return n
    }

    private static func checkedMesh(_ faces:[[SIMD3<Float>]], _ paint:SCNMaterial) -> SCNNode {
        var positions:[SCNVector3] = []
        var normals:[SCNVector3] = []
        func scn(_ v:SIMD3<Float>) -> SCNVector3 {
#if os(macOS)
            return SCNVector3(CGFloat(v.x),CGFloat(v.y),CGFloat(v.z))
#else
            return SCNVector3(v.x,v.y,v.z)
#endif
        }
        for f in faces where f.count >= 3 {
            for i in 1..<(f.count - 1) {
                let v0 = f[0], v1 = f[i], v2 = f[i+1]
                let n = simd_cross(v1-v0,v2-v0)
                guard simd_length_squared(n) > 0.00001 else { continue }
                positions.append(contentsOf:[scn(v0),scn(v1),scn(v2)])
                normals.append(contentsOf:Array(repeating:scn(simd_normalize(n)),count:3))
            }
        }
        let geometry = SCNGeometry(sources:[SCNGeometrySource(vertices:positions),
                                            SCNGeometrySource(normals:normals)],
                                   elements:[SCNGeometryElement(indices:positions.indices.map(UInt32.init),
                                                                primitiveType:.triangles)])
        geometry.firstMaterial = paint
        return SCNNode(geometry:geometry)
    }

    /// Oval cross-sections, ordered rear to front, with individual facets.
    private static func shell(_ rings:[(z:Float,y:Float,w:Float,h:Float)], _ paint:SCNMaterial) -> SCNNode {
        let count = 10
        let sections = rings.map { ring in
            (0..<count).map { side in
                let t = -Float(side) * 2 * .pi / Float(count)
                return SIMD3<Float>(cos(t)*ring.w,ring.y+sin(t)*ring.h,ring.z)
            }
        }
        guard let rear = sections.first, let front = sections.last else { return SCNNode() }
        var faces = [Array(rear.reversed()),front]
        for (a,b) in zip(sections,sections.dropFirst()) {
            for i in 0..<count {
                let j = (i+1)%count
                faces.append([a[i],a[j],b[j],b[i]])
            }
        }
        return checkedMesh(faces,paint)
    }

    /// Polygon outline in X/Z, each vertex carrying a little aerodynamic dihedral.
    private static func airfoil(_ points:[SIMD3<Float>], depth:Float, paint:SCNMaterial) -> SCNNode {
        let rim = Array(points.reversed())
        let low = rim.map { $0 - SIMD3<Float>(0,depth/2,0) }
        let top = rim.map { $0 + SIMD3<Float>(0,depth/2,0) }
        var faces = [top, Array(low.reversed())]
        for i in top.indices {
            let j = (i+1)%top.count
            faces.append([top[j],top[i],low[i],low[j]])
        }
        return checkedMesh(faces,paint)
    }

    private static func trainer() -> SCNNode {
        let root = SCNNode()
        let cream = material(0xE9E0C8)
        let crimson = material(0xC64937)
        let trim = material(0x773629)
        let canopy = material(0x315A6B)
        let glassLight = material(0x7295A1)
        let tire = material(0x26323A)
        let hub = material(0xA0A7A1)

        root.addChildNode(shell([(3.12,1.35,0.10,0.12),(2.47,1.29,0.24,0.25),
                                 (0.73,1.16,0.51,0.40),(-0.74,1.16,0.58,0.46),
                                 (-1.68,1.16,0.48,0.39),(-2.10,1.17,0.44,0.34)],cream))
        root.addChildNode(shell([(-2.095,1.17,0.45,0.345),(-2.77,1.19,0.40,0.32),
                                 (-3.04,1.18,0.265,0.245)],crimson))
        root.addChildNode(shell([(0.86,1.52,0.29,0.05),(0.37,1.61,0.43,0.31),
                                 (-0.55,1.60,0.43,0.31),(-1.28,1.51,0.32,0.06)],canopy))
        root.addChildNode(shell([(-0.63,1.59,0.437,0.319),(-0.71,1.585,0.434,0.294)],glassLight))

        root.addChildNode(airfoil([
            SIMD3(-4.5,1.0,0.45), SIMD3(-3.95,0.97,-0.65), SIMD3(-0.4,0.84,-1.35),
            SIMD3(0.4,0.84,-1.35), SIMD3(3.95,0.97,-0.65), SIMD3(4.5,1.0,0.45),
            SIMD3(0.4,0.85,0.58), SIMD3(-0.4,0.85,0.58)
        ],depth:0.18,paint:cream))

        for side:Float in [-1,1] {
            let points:[SIMD3<Float>] = [
                SIMD3(3.82,1.00,0.464), SIMD3(3.55,0.992,-0.723),
                SIMD3(3.96,0.984,-0.662), SIMD3(4.51,1.014,0.454)
            ]
            root.addChildNode(airfoil(side > 0 ? points : points.reversed().map {
                SIMD3(-$0.x,$0.y,$0.z)
            },depth:0.187,paint:crimson))
            let wingLamp = material(side > 0 ? 0xA1E697 : 0xED6F53,unlit:true)
            box(root,SIMD3(side*4.32,1.01,0.24),SIMD3(0.14,0.082,0.10),wingLamp,bevel:0.024)
        }

        root.addChildNode(airfoil([SIMD3(-1.55,1.39,3.21),SIMD3(-1.36,1.39,2.77),
                                   SIMD3(-0.12,1.38,2.06),SIMD3(0.12,1.38,2.06),
                                   SIMD3(1.36,1.39,2.77),SIMD3(1.55,1.39,3.21)],
                                  depth:0.12,paint:crimson))
        let fin:[SIMD3<Float>] = [SIMD3(0,1.42,2),SIMD3(0,2.39,2.69),
                                 SIMD3(0,2.40,3.15),SIMD3(0,1.43,3.43)]
        let right = fin.map { $0 + SIMD3<Float>(0.065,0,0) }
        let left = fin.map { $0 - SIMD3<Float>(0.065,0,0) }
        var finFaces = [right,Array(left.reversed())]
        for i in fin.indices {
            let j = (i+1)%fin.count
            finFaces.append([right[j],right[i],left[i],left[j]])
        }
        root.addChildNode(checkedMesh(finFaces,crimson))

        for (x,z) in [(Float(-0.84),Float(-0.13)),(Float(0.84),Float(-0.13)),(Float(0),Float(-2.19))] {
            let wheelR:CGFloat = x == 0 ? 0.16 : 0.24
            let wheelY = Float(wheelR) + 0.045
            box(root, SIMD3(x*0.79,(0.79+wheelY)/2,z), SIMD3(0.09,0.79-wheelY,0.11), hub)
            let wheel = SCNCylinder(radius:wheelR,height:x == 0 ? 0.14 : 0.19)
            wheel.radialSegmentCount = 10
            wheel.firstMaterial = tire
            let node = SCNNode(geometry:wheel)
            node.simdEulerAngles.z = .pi/2
            node.simdPosition = SIMD3(x,wheelY,z)
            root.addChildNode(node)
            box(root,SIMD3(x+(x < 0 ? -0.10 : 0.10),wheelY,z),SIMD3(0.014,0.14,0.14),hub,bevel:0.007)
        }
        for side:Float in [-1,1] {
            let stripe = box(root,SIMD3(side*0.48,1.18,0.02),SIMD3(0.032,0.083,1.38),trim,bevel:0.012)
            stripe.simdEulerAngles.y = -side*0.075
        }
        return root
    }

    struct GroundSurface {
        let center, size: SIMD3<Float>
        let color: UInt32

        var low: Vec { Vec(center.x-size.x/2,center.z-size.z/2) }
        var high: Vec { Vec(center.x+size.x/2,center.z+size.z/2) }
        var height: Float { center.y+size.y/2 }
    }

    private static let runwayX: Float = -109
    /// The rendered, drivable floor is also the contact-decal receiver.
    static let groundSurfaces: [GroundSurface] = [
        .init(center:[runwayX-1,0.028,-8.5],size:[24,0.059,209],color:0x677752),
        .init(center:[runwayX,0.066,-8.5],size:[15,0.031,203],color:0x373E46),
        .init(center:[-101.2,0.074,75],size:[18,0.03,10],color:0x60646A),
        .init(center:[-117.4,0.071,72],size:[7.5,0.03,26],color:0x60646A)
    ]

    static func field() -> SCNNode {
        let root = SCNNode()
        root.name = "Harbor Airstrip"
        let line = material(0xD5D0B7,unlit:true)
        let caution = material(0xEDBA5C,unlit:true)
        let towerBase = material(0xAC9D80)
        let towerFrame = material(0x384554)
        let glass = material(0x597886)
        let clay = material(0xA5593D)
        let rest = material(0x78797A)
        for surface in groundSurfaces {
            box(root,surface.center,surface.size,material(surface.color))
        }
        for side:Float in [-1,1] {
            box(root,SIMD3(runwayX + side*6.92,0.089,-8.5),SIMD3(0.20,0.013,195),line)
        }
        for i in -10...8 {
            box(root,SIMD3(runwayX,0.092,Float(i)*9),SIMD3(0.24,0.014,3.3),line)
        }
        for end:Float in [-103,87] {
            for i in -3...3 where i != 0 {
                box(root,SIMD3(runwayX+Float(i)*1.44,0.092,end),
                    SIMD3(0.61,0.012,4.7),line)
            }
        }
        box(root,SIMD3(-101.35,0.095,75),SIMD3(0.31,0.015,7.7),caution)
        box(root,SIMD3(-97.6,0.095,75),SIMD3(0.17,0.015,3.2),caution)
        let safety:Float = 20
        let sideLamps = [material(0xE5C88A,unlit:true),material(0x73A5CC,unlit:true)]
        for i in -5...4 {
            for side:Float in [-1,1] {
                let p = SIMD3(runwayX+side*7.58,0.20,Float(i)*safety)
                box(root,p,SIMD3(0.23,0.22,0.23),towerFrame,bevel:0.04)
                box(root,p+SIMD3(0,0.136,0),SIMD3(0.15,0.058,0.15),sideLamps[i == 4 ? 1 : 0],bevel:0.026)
            }
        }

        box(root,SIMD3(-121,2.39,71),SIMD3(3.8,4.78,4.0),towerBase,bevel:0.06)
        box(root,SIMD3(-121,4.83,71),SIMD3(4.9,0.28,5.15),towerFrame,bevel:0.09)
        box(root,SIMD3(-121,5.65,71),SIMD3(4.32,1.42,4.53),glass,bevel:0.12)
        for x:Float in [-123.09,-121,-118.91] {
            for z:Float in [68.78,73.22] {
                box(root,SIMD3(x,5.65,z),SIMD3(0.12,1.48,0.14),towerFrame)
            }
        }
        box(root,SIMD3(-121,6.45,71),SIMD3(4.9,0.26,5.18),towerFrame,bevel:0.08)
        box(root,SIMD3(-121,7.02,71),SIMD3(0.11,1.02,0.11),towerFrame)
        box(root,SIMD3(-121,7.56,71),SIMD3(0.15,0.16,0.15),material(0xFF7667,unlit:true),bevel:0.035)
        box(root,SIMD3(-119,1.02,71),SIMD3(0.18,2.04,1.04),towerFrame,bevel:0.045)
        box(root,SIMD3(-122.4,1.49,58),SIMD3(8.9,2.98,13.4),rest,bevel:0.12)
        box(root,SIMD3(-118.02,1.57,58),SIMD3(0.14,2.54,10.06),towerFrame,bevel:0.04)
        box(root,SIMD3(-122.4,3.12,58),SIMD3(9.4,0.34,14),clay,bevel:0.07)

        let sockPole = SIMD3<Float>(-118.4,2.24,91)
        box(root,sockPole,SIMD3(0.11,4.48,0.11),towerFrame)
        let sockAxis = simd_normalize(SIMD3<Float>(0.95,-0.23,0.22))
        let sockAnchor = sockPole + SIMD3<Float>(0,2.18,0)
        var old:CGFloat = 0.44
        for i in 0..<5 {
            let next = old - 0.065
            let section = SCNCone(topRadius:next,bottomRadius:old,height:0.39)
            section.radialSegmentCount = 10
            section.firstMaterial = i % 2 == 0 ? clay : line
            let n = SCNNode(geometry:section)
            n.simdOrientation = simd_quatf(from:SIMD3<Float>(0,1,0),to:sockAxis)
            n.simdPosition = sockAnchor + sockAxis*((Float(i)+0.5)*0.39)
            root.addChildNode(n)
            old = next
        }
        for x:Float in [-119.0,-117.8] {
            box(root,SIMD3(x,0.12,90),SIMD3(0.40,0.24,0.42),towerFrame,bevel:0.035)
        }
        // All field geometry is static; the aircraft stays in its own subtree.
        return root.flattenedClone()
    }
}
