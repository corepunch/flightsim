// Bake the grass banks and worn centre from three tileable CC0 photos.
// Take a full-height crop from each so only the short ends have to meet.
import AppKit
import simd

let source = URL(fileURLWithPath:CommandLine.arguments[1])
let output = URL(fileURLWithPath:CommandLine.arguments[2])
typealias RGB = SIMD3<Double>
func photo(_ url: URL) throws -> NSBitmapImageRep {
    let image = NSBitmapImageRep(data:try Data(contentsOf:url))!
    precondition(image.pixelsWide == 256 && image.pixelsHigh == 256)
    return image
}
let soil = try photo(source.appendingPathComponent("dirt.jpg"))
let stones = try photo(source.appendingPathComponent("grit.jpg"))
let lawn = try photo(output.appendingPathComponent("grass.jpg"))
let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:64,pixelsHigh:256,
                            bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,
                            colorSpaceName:.deviceRGB,bytesPerRow:64*3,bitsPerPixel:24)!

func sample(_ photo: NSBitmapImageRep,_ x: Int,_ y: Int) -> RGB {
    let c = photo.colorAt(x:x,y:y)!.usingColorSpace(.sRGB)!
    return pow(RGB(c.redComponent,c.greenComponent,c.blueComponent),RGB(repeating:2.2))
}

for y in 0..<256 {
    for x in 0..<64 {
        let blades = sample(lawn,96+x,y)
        let grain = sample(soil,32+x,y)
        let grit = sample(stones,144+x,y)
        // More soil in the worn centre, loose gravel at the shoulders.
        let inset = min(x,63-x)
        let wear = min(1,Double(inset)/24)
        let dirt = grain*RGB(1.34,1.58,2.1)*wear + grit*RGB(0.5,0.74,1.15)*(1-0.64*wear)
        let grass = blades*RGB(0.39,0.59,0.31)
        // Keep whole tufts and exposed stones along each five-texel bank.
        // The neighbourhood wraps at the repeat seam, independently per side.
        var surface = dirt
        if inset < 10 {
            var patch = 0.0
            for j in -2...2 {
                for i in -1...1 {
                    let leaf = sample(lawn,96+x+i,(y+j+256)%256)
                    patch += leaf.y-leaf.z
                }
            }
            let clump = (patch/15-0.14)*42
            let tuft = (blades.y-blades.z-0.14)*16
            let stone = (grit.y-0.16)*12
            if inset == 0 || Double(inset)+0.5 < 5+clump+tuft-stone {
                surface = grass
            }
        }
        let rgb = pow(surface,RGB(repeating:1/2.2))
        for i in 0..<3 {
            image.bitmapData![y*image.bytesPerRow+x*3+i] = UInt8(clamping:Int((rgb[i]*255).rounded()))
        }
    }
}
try image.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("trail.png"))
