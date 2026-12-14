// Cut folded blades from Mark Buckawicki's Palm fronds photograph.
// The centre vein runs from bottom to top in the finished texture.
import AppKit

let input = URL(fileURLWithPath:CommandLine.arguments[1])
let output = URL(fileURLWithPath:CommandLine.arguments[2])
let photo = NSBitmapImageRep(data:try Data(contentsOf:input))!
precondition(photo.pixelsWide == 960 && photo.pixelsHigh == 720)
let width = 128, height = 256
let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,
                             bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                             colorSpaceName:.deviceRGB,bitmapFormat:.alphaNonpremultiplied,
                             bytesPerRow:width*4,bitsPerPixel:32)!
let pixels = image.bitmapData!
typealias Point = SIMD2<Double>

// Each pair follows a ridge from the fold to the edge of the photograph.
let folds: [(Point,Point)] = [([534,321],[461,710]),([563,313],[519,710]),
                              ([593,311],[578,710]),([623,316],[634,710]),
                              ([653,327],[692,710]),([683,345],[750,710])]
func sample(_ fold: Int, _ u: Double, _ v: Double) -> SIMD3<Double> {
    let (a,b) = folds[fold]
    let p = a+(b-a)*v
    let x = Int(p.x+(u-0.42)*(28+26*v))
    let color = photo.colorAt(x:x,y:Int(p.y))!.usingColorSpace(.sRGB)!
    return [color.redComponent,color.greenComponent,color.blueComponent]
}

for y in 0..<height {
    for x in 0..<width {
        let p = Point(Double(x)+0.5,Double(y)+0.5)
        let side = x < width/2 ? 0 : 1
        let dx = abs(p.x-64)
        var rgb = SIMD3<Double>.zero
        var hits = 0
        // Supersample the cut edges to retain narrow gaps at gameplay scale.
        for j in 0..<3 {
            for k in 0..<3 {
                let d = dx+(Double(j)-1)/3
                let h = p.y+(Double(k)-1)/3
                if d < 0.6+h/125+4*pow(h/256,6) && h > 5 {
                    rgb += sample(3,0.41,h/256)
                    hits += 1
                    continue
                }
                for i in 0..<27 {
                    let t = Double(i)/26
                    let root = 22+t*216+Double(side)*2
                    let reach = (8+49*pow(sin(.pi*t),0.72))*(0.95+0.07*sin(Double(i*17+side)))
                    let v = d/reach
                    guard v < 1 else { continue }
                    let center = root-(14+36*t)*v-7*v*(1-v)
                    let breadth = (9.5+sin(Double(i*5)))*(1-pow(v,2.7))
                    let u = (h-center)/breadth+0.5
                    if u >= 0 && u < 1 {
                        rgb += sample((i+side*3)%folds.count,u,v)
                        hits += 1
                        break
                    }
                }
            }
        }
        let offset = (y*width+x)*4
        let color = hits == 0 ? [0.27,0.36,0.17] : rgb/Double(hits)*SIMD3(1.32,1.42,0.82)
        for c in 0..<3 { pixels[offset+c] = UInt8(min(255,color[c]*255)) }
        pixels[offset+3] = UInt8(hits*255/9)
    }
}
try image.representation(using:.png,properties:[:])!.write(to:output)
