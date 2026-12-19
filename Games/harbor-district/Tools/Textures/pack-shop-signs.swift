// Pack six paired columns of sign faces and one four-by-four sheet of trade badges.
// Input order matches the ShopPrint catalogue in RegionalFacades.swift.
import CoreGraphics
import Foundation
import ImageIO

let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath:$0) }
precondition(files.count == 8)
let atlas = CGContext(data:nil,width:2048,height:1024,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
atlas.interpolationQuality = .high
for (column,url) in files.dropLast().enumerated() {
    let source = CGImageSourceCreateWithURL(url as CFURL,nil)!
    let image = CGImageSourceCreateImageAtIndex(source,0,nil)!
    let badge = column == 6
    let across = badge ? 4 : 2
    let w = CGFloat(image.width)/CGFloat(across), h = CGFloat(image.height)/CGFloat(16/across)
    for row in 0..<16 {
        let rect = CGRect(x:CGFloat(row%across)*w,y:CGFloat(row/across)*h,width:w,height:h)
        let cell = image.cropping(to:rect.insetBy(dx:2,dy:2))!
        let frame = CGRect(x:column*320,y:1024-(row+1)*64,width:badge ? 64 : 320,height:64)
        // Extrude the outermost texels into a four-pixel gutter before mipmapping.
        let inner = frame.insetBy(dx:4,dy:4)
        atlas.draw(cell,in:inner)
        for edge in [0,1] {
            let x = edge*(cell.width-1), y = edge*(cell.height-1)
            atlas.draw(cell.cropping(to:CGRect(x:x,y:0,width:1,height:cell.height))!,
                       in:CGRect(x:edge==0 ? frame.minX : inner.maxX,y:inner.minY,width:4,height:inner.height))
            atlas.draw(cell.cropping(to:CGRect(x:0,y:y,width:cell.width,height:1))!,
                       in:CGRect(x:frame.minX,y:edge==0 ? inner.maxY : frame.minY,width:frame.width,height:4))
        }
    }
}
let output = CGImageDestinationCreateWithURL(files.last! as CFURL,"public.jpeg" as CFString,1,nil)!
CGImageDestinationAddImage(output,atlas.makeImage()!,[kCGImageDestinationLossyCompressionQuality:0.94] as CFDictionary)
precondition(CGImageDestinationFinalize(output))
