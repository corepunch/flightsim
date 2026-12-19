import Accelerate
import Metal
import simd

/// One world-space mask keeps the shade continuous across street tiles and paint.
struct RailGroundLight {
    let texture: MTLTexture
    let origin, size: Vec

    init?(_ covers: [RailCameraClearance.Cover],device: MTLDevice) {
        guard let first = covers.first else { return nil }
        let blur: UInt32 = 9
        let padding = Float(blur/2+1)
        var low = first.center-first.extent, high = first.center+first.extent
        for cover in covers.dropFirst() {
            low = simd_min(low,cover.center-cover.extent)
            high = simd_max(high,cover.center+cover.extent)
        }
        origin = low.rounded(.down)-padding
        size = high.rounded(.up)+padding-origin
        let width = Int(size.x), height = Int(size.y)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r8Unorm,width:width,height:height,mipmapped:false)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor:desc) else { return nil }
        self.texture = texture

        // Rasterize the union before softening its edges. A deck split
        // into several members then casts the same shade as one piece.
        var footprint = [UInt8](repeating:0,count:width*height)
        for cover in covers {
            let center = cover.center-origin
            let a = (center-cover.extent).rounded(.down), b = (center+cover.extent).rounded(.up)
            let across = Vec(cover.along.y,-cover.along.x)
            for z in Int(a.y)..<Int(b.y) {
                for x in Int(a.x)..<Int(b.x) {
                    let delta = Vec(Float(x)+0.5,Float(z)+0.5)-center
                    if abs(dot(delta,across))<=cover.half.x && abs(dot(delta,cover.along))<=cover.half.y {
                        footprint[z*width+x] = 255
                    }
                }
            }
        }
        var shade = [UInt8](repeating:0,count:footprint.count)
        let result = footprint.withUnsafeMutableBytes { source in
            shade.withUnsafeMutableBytes { destination in
                var src = vImage_Buffer(data:source.baseAddress,height:UInt(height),width:UInt(width),rowBytes:width)
                var dst = vImage_Buffer(data:destination.baseAddress,height:UInt(height),width:UInt(width),rowBytes:width)
                return vImageTentConvolve_Planar8(&src,&dst,nil,0,0,blur,blur,0,vImage_Flags(kvImageEdgeExtend))
            }
        }
        guard result == kvImageNoError else { return nil }
        shade.withUnsafeBytes { bytes in
            texture.replace(region:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,
                            withBytes:bytes.baseAddress!,bytesPerRow:width)
        }
    }
}
