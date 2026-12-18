// Pack the printed area of each sign into a padded 256 by 128 cell.
// Source gutters vary by row. Crop each cell before filtering its alpha.
import CoreGraphics
import Foundation
import ImageIO

let tools = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
let base = tools.deletingLastPathComponent().deletingLastPathComponent()
let atlas = CGContext(data:nil,width:512,height:1024,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpace(name:CGColorSpace.sRGB)!,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
atlas.interpolationQuality = .high
func place(_ name:String,_ start:Int,_ rows:[Int],_ split:[Int]) {
    let source = tools.appendingPathComponent("VehicleSource/Logos/\(name).png")
    let sheet = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(source as CFURL,nil)!,0,nil)!
    for r in split.indices {
        for col in 0...1 {
            let left = col==0 ? 0 : split[r]
            let right = col==0 ? split[r] : sheet.width
            let cell = sheet.cropping(to:CGRect(x:left,y:rows[r],width:right-left,height:rows[r+1]-rows[r]))!
            let scale = min(248/CGFloat(cell.width),124/CGFloat(cell.height))
            let w = CGFloat(cell.width)*scale, h = CGFloat(cell.height)*scale
            let center = CGPoint(x:128+256*col,y:960-128*(start+r))
            atlas.draw(cell,in:CGRect(x:center.x-w/2,y:center.y-h/2,width:w,height:h))
        }
    }
}
place("Fleet",0,[0,352,708,1024],[768,765,755])
place("Services",3,[10,327,604,866,1155,1402],[558,561,554,557,550])
let output = base.appendingPathComponent("Data/Vehicles/Shared/Logos.png")
let dest = CGImageDestinationCreateWithURL(output as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dest,atlas.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dest))
