// Run from Games/HarborDistrict with the extracted CC0 PNG directory.
// Measurements refer to the imported JPEGs, with Y increasing down the photo.
import Foundation
import CoreGraphics
import ImageIO

let inputs = URL(fileURLWithPath:CommandLine.arguments[1])
let output = URL(fileURLWithPath:"Data/Architecture/Urban",isDirectory:true)
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
let rgb = CGColorSpace(name:CGColorSpace.sRGB)!

func records(_ name: String) throws -> [[String]] {
    try String(contentsOfFile:"Tools/Textures/urban-\(name).csv",encoding:.utf8)
        .split(separator:"\n").dropFirst().map {
            $0.split(separator:",",omittingEmptySubsequences:false).map(String.init)
        }
}

func read(_ url: URL) -> CGImage {
    let source = CGImageSourceCreateWithURL(url as CFURL,nil)!
    return CGImageSourceCreateImageAtIndex(source,0,nil)!
}

func imported(_ name: String) -> CGImage {
    read(URL(fileURLWithPath:"Art/UrbanTextures/\(name).jpg"))
}

func canvas(_ w: Int,_ h: Int) -> CGContext {
    let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                           space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.interpolationQuality = .high
    return context
}

func save(_ context: CGContext,_ name: String) {
    let url = output.appendingPathComponent(name+".jpg")
    let target = CGImageDestinationCreateWithURL(url as CFURL,"public.jpeg" as CFString,1,nil)!
    CGImageDestinationAddImage(target,context.makeImage()!,[kCGImageDestinationLossyCompressionQuality:name.hasSuffix("-facade") ? 1.0 : 0.94] as CFDictionary)
    precondition(CGImageDestinationFinalize(target))
}

// Align every pier, head and sill to the same fractions of a bay. Keep
// variation within the whole measured grid when the original pitch varies.
struct Axis {
    let count: Int
    let margin: Double
    let samples: [Double]

    init(_ intervals: String,_ pixels: Int) {
        let spans = intervals.split(separator:" ").map { $0.split(separator:":").map { Double($0)! } }
        let n = spans.count, length = Double(pixels)
        precondition(n>0 && spans.allSatisfy { $0.count==2 && $0[0]>0 && $0[0]<$0[1] && $0[1]<length })
        let gaps = zip(spans,spans.dropFirst()).map { $1[0]-$0[1] }
        precondition(gaps.allSatisfy { $0>0 })
        let widths = spans.map { $0[1]-$0[0] }
        let opening = widths.sorted()[n/2]
        let gap = gaps.isEmpty ? min(opening,2*min(spans[0][0],length-spans[0][1])) : gaps.sorted()[gaps.count/2]
        let m = min(0.35,max(0.055,0.5*gap/(gap+opening)))
        count = n
        margin = m
        // At the outer edges stop within the last half-pier. Never include a
        // clipped neighbouring window just because the source has spare space.
        let start = max(0,spans[0][0]-gap/2)
        let end = min(length,spans[n-1][1]+gap/2)
        var knots = [(0.0,start)]
        for (i,pair) in spans.enumerated() {
            knots.append((Double(i)+m,pair[0]))
            knots.append((Double(i)+1-m,pair[1]))
        }
        knots.append((Double(n),end))
        var k = 0
        samples = (0..<pixels).map { pixel in
            let u = (Double(pixel)+0.5)*Double(n)/length
            while knots[k+1].0<u { k += 1 }
            let (a,l) = knots[k], (b,r) = knots[k+1]
            return min(length-1,max(0,l+(r-l)*(u-a)/(b-a)-0.5))
        }
    }
}

func tile(_ image: CGImage,_ x: Axis,_ y: Axis) -> CGContext {
    let w = image.width, h = image.height
    let src = canvas(w,h), dst = canvas(w,h)
    src.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    let from = src.data!.assumingMemoryBound(to:UInt8.self)
    let to = dst.data!.assumingMemoryBound(to:UInt8.self)
    for (j,v) in y.samples.enumerated() {
        let a = Int(v)*src.bytesPerRow, b = min(h-1,Int(v)+1)*src.bytesPerRow
        let t = v-Double(Int(v))
        for (i,u) in x.samples.enumerated() {
            let l = Int(u)*4, r = min(w-1,Int(u)+1)*4
            let s = u-Double(Int(u))
            for c in 0..<3 {
                func line(_ p: Int) -> Double { Double(from[p+l+c])*(1-s)+Double(from[p+r+c])*s }
                to[j*dst.bytesPerRow+4*i+c] = UInt8((line(a)*(1-t)+line(b)*t).rounded())
            }
        }
    }
    // Join opposite edges in the masonry, outside the measured glass.
    func join(_ axis: Axis,_ repeatCount: Int,_ stride: Int,_ offset: Int) {
        let length = axis.samples.count
        let band = max(1,min(4,Int(Double(length)*axis.margin/Double(axis.count))))
        for j in 0..<repeatCount {
            for i in 0..<band {
                let a = j*offset+i*stride, b = j*offset+(length-1-i)*stride
                for c in 0..<3 {
                    let l = Int(to[a+c]), r = Int(to[b+c])
                    let delta = (r-l)*(band-i)/(2*band)
                    to[a+c] = UInt8(l+delta)
                    to[b+c] = UInt8(r-delta)
                }
            }
        }
    }
    join(x,h,4,dst.bytesPerRow)
    join(y,w,dst.bytesPerRow,4)
    return dst
}

var elevations = [[String:Any]]()
for row in try records("windows") {
    let name = row[0], image = imported(name)
    let x = Axis(row[2],image.width), y = Axis(row[3],image.height)
    save(tile(image,x,y),name+"-facade")
    elevations.append(["style":row[1],"name":"Urban/"+name,"columns":x.count,"rows":y.count,
                       "left":x.margin,"head":y.margin,"sill":1-y.margin])
}

func rect(_ text: String) -> CGRect {
    let p = text.split(separator:":").map { CGFloat(Int($0)!) }
    return CGRect(x:p[0],y:p[1],width:p[2]-p[0],height:p[3]-p[1])
}

let atlas = canvas(2048,1024)
let displays = read(URL(fileURLWithPath:"Data/Architecture/shop-windows.jpg"))
var panels = [String](), bays = [[String:Any]]()
for row in try records("street") {
    let name = row[0], kind = row[1], photo = imported(name)
    let outer = rect(row[2])
    if kind == "panel" {
        let panel = canvas(photo.width,photo.height)
        panel.draw(photo.cropping(to:outer)!,in:CGRect(x:0,y:0,width:photo.width,height:photo.height))
        save(panel,name)
        panels.append(name)
        continue
    }
    // Street bays retain 256 texels vertically. Use the same normalized
    // measurements on the original PNG to keep the near trim sharp.
    let original = read(inputs.appendingPathComponent(name+".png"))
    let source = CGAffineTransform(scaleX:CGFloat(original.width)/CGFloat(photo.width),
                                   y:CGFloat(original.height)/CGFloat(photo.height))
    let index = bays.count, shop = kind=="shop"
    let opening = rect(row[3])
    precondition(index<32 && outer.contains(opening))
    let frame = CGRect(x:(index%8)*256,y:768-index/8*256,width:256,height:256)
    let bounds = shop ? outer : opening
    atlas.draw(original.cropping(to:bounds.applying(source))!,in:frame)
    var entry: [String:Any] = ["name":name,"kind":kind]
    if shop {
        let l = (opening.minX-outer.minX)*256/outer.width
        let t = (opening.minY-outer.minY)*256/outer.height
        let w = opening.width*256/outer.width, h = opening.height*256/outer.height
        let glass = CGRect(x:l,y:t,width:w,height:h).integral
        let view = CGRect(x:index%4*512,y:index%8/4*256,width:512,height:256)
        let aspect = glass.width/glass.height
        let crop = view.insetBy(dx:max(0,(512-256*aspect)/2),dy:max(0,(256-512/aspect)/2))
        atlas.draw(displays.cropping(to:crop)!,in:CGRect(x:frame.minX+glass.minX,y:frame.maxY-glass.maxY,
                                                       width:glass.width,height:glass.height))
        entry["glass"] = [glass.minX,glass.minY,glass.maxX,glass.maxY]
    }
    bays.append(entry)
}
save(atlas,"street")
let catalog: [String:Any] = ["elevations":elevations,"bays":bays,"panels":panels]
try JSONSerialization.data(withJSONObject:catalog,options:[.sortedKeys,.prettyPrinted,.withoutEscapingSlashes])
    .write(to:output.appendingPathComponent("catalog.json"))
