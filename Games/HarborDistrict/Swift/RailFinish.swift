import CoreText
import SceneKit

/// Rail sections have their own palette. The map's saved material indices never change.
enum RailFinish: Int, CaseIterable {
    case sleeper, concrete, girder, green, cream, roof, boards, tactile, tile, wall, diffuser, tread

    static func palette(_ city: [SCNMaterial]) -> [SCNMaterial] {
        func photo(_ name: String,_ metres: SCNFloat) -> SCNMaterial {
            let m = SCNMaterial()
            m.name = "Station " + name
            m.lightingModel = .lambert
            m.locksAmbientWithDiffuse = true
            m.diffuse.contents = ArchitecturePhotos.require("Games/HarborDistrict/Data/Rail/\(name).jpg")
            m.diffuse.mipFilter = .linear
            m.diffuse.maxAnisotropy = 4
            if metres>0 {
                m.diffuse.contentsTransform = SCNMatrix4MakeScale(1/metres,1/metres,1)
                m.diffuse.wrapS = .repeat
                m.diffuse.wrapT = .repeat
            }
            return m
        }
        func tint(_ source: SCNMaterial,_ color: UInt32) -> SCNMaterial {
            let m = source.copy() as! SCNMaterial
            m.multiply.contents = paint(color)
            return m
        }
        return allCases.map { finish in
            switch finish {
            case .sleeper: return city[7]
            case .concrete, .tread: return city[8]
            case .girder: return city[11]
            case .green: return photo("steel",1)
            case .cream: return tint(ArchitecturePhotos.plaster,0xF5F1D1)
            case .roof: return photo("roof",2)
            case .boards: return photo("deck",2)
            case .tactile: return tint(city[CityMesh.warning],0x25C6FF)
            case .tile: return photo("tile",2)
            case .wall: return photo("wall",0)
            case .diffuser: return material(0xFFF3CF,flat:true)
            }
        }
    }

    /// One enamel print per stop, shared by every entrance and both platform faces.
    static func nameplate(_ name: String) -> SCNMaterial {
        let ink = CGContext(data:nil,width:512,height:128,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let navy = CGColor(red:0.045,green:0.10,blue:0.16,alpha:1)
        let blue = CGColor(red:0.16,green:0.77,blue:0.93,alpha:1)
        ink.setFillColor(navy)
        ink.fill(CGRect(x:0,y:0,width:512,height:128))
        ink.setFillColor(blue)
        ink.fill(CGRect(x:0,y:0,width:512,height:9))
        ink.fillEllipse(in:CGRect(x:18,y:24,width:88,height:88))
        func printLine(_ text: String,_ x: CGFloat,_ width: CGFloat,_ color: CGColor) {
            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString,76,nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[
                NSAttributedString.Key(kCTFontAttributeName as String):font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):color]))
            let bounds = CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
            let scale = min(1,width/max(1,bounds.width))
            ink.saveGState()
            ink.translateBy(x:x+width/2,y:68)
            ink.scaleBy(x:scale,y:scale)
            ink.textPosition = CGPoint(x:-bounds.midX,y:-bounds.midY)
            CTLineDraw(line,ink)
            ink.restoreGState()
        }
        printLine("H",18,88,navy)
        printLine(name,115,380,CGColor(gray:1,alpha:1))
        let material = SCNMaterial()
        material.name = "Station sign " + name
        material.lightingModel = .constant
        material.diffuse.contents = ink.makeImage()
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 4
        return material
    }
}
