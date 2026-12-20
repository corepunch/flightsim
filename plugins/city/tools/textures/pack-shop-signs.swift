// Pack regular grids or a list of masters with measured row boundaries.
// Input order matches the ShopPrint catalogue in RegionalFacades.swift.
import CoreGraphics
import Foundation
import ImageIO

let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath:$0) }
let inputs = files.dropLast()
let sheets: [(url: URL, edges: [Int])]
if inputs.count == 1, let list = inputs.first, list.pathExtension == "txt" {
    let lines = try String(contentsOf:list,encoding:.utf8).split(separator:"\n")
    sheets = lines.map { line in
        let fields = line.split(separator:" ")
        let url = list.deletingLastPathComponent().appendingPathComponent(String(fields[0]))
        return (url,fields.dropFirst().map { Int($0)! })
    }
} else {
    sheets = inputs.map { ($0,[]) }
}
precondition([1,6,7].contains(sheets.count))
let wide = sheets.count == 1
let rows = wide ? 8 : 16
let atlas = CGContext(data:nil,width:wide ? 512 : 2048,height:rows*64,bitsPerComponent:8,bytesPerRow:0,
                      space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
atlas.interpolationQuality = .high
for (column,sheet) in sheets.enumerated() {
    let source = CGImageSourceCreateWithURL(sheet.url as CFURL,nil)!
    let image = CGImageSourceCreateImageAtIndex(source,0,nil)!
    let badge = column == 6
    let across = wide ? 1 : (badge ? 4 : 2)
    let w = image.width/across, bands = rows/across
    let edges = sheet.edges.isEmpty ? (0...bands).map { $0*image.height/bands } : sheet.edges
    precondition(edges.count == bands+1 && edges.first == 0 && edges.last == image.height)
    for row in 0..<rows {
        let band = row/across
        let rect = CGRect(x:(row%across)*w,y:edges[band],width:w,height:edges[band+1]-edges[band])
        precondition(rect.height>4)
        let cell = image.cropping(to:rect.insetBy(dx:2,dy:2))!
        let frame = CGRect(x:column*320,y:(rows-row-1)*64,width:wide ? 512 : (badge ? 64 : 320),height:64)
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
