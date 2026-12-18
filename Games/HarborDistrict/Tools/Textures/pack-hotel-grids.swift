// Run from Games/HarborDistrict. Keep full sills and divide each image at
// the measured heads and sills so the two floors have equal glass heights.
import Foundation
import CoreGraphics
import ImageIO

func sheet(_ name: String) -> CGImage {
    let source = URL(fileURLWithPath:"Art/Facades/hotels-\(name).png")
    let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(source as CFURL,nil)!,0,nil)!
    precondition(image.width == 1254 && image.height == 1254)
    return image
}

func pack(_ image: CGImage,_ name: String,_ left: Int,_ right: Int,_ y: [Int]) {
    let tile = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:0,
                         space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    tile.interpolationQuality = .high
    // Each bay is 128 px. These cuts match the hotel's measured FacadeFit.
    let rows = [0,36,106,164,234,256]
    precondition(y.count == rows.count)
    for i in 1..<rows.count {
        let strip = CGRect(x:left,y:y[i-1],width:right-left,height:y[i]-y[i-1])
        tile.draw(image.cropping(to:strip)!,in:CGRect(x:0,y:256-rows[i],width:256,height:rows[i]-rows[i-1]))
    }
    let file = URL(fileURLWithPath:"Data/Architecture/hotel-\(name)-facade.jpg")
    let output = CGImageDestinationCreateWithURL(file as CFURL,"public.jpeg" as CFString,1,nil)!
    CGImageDestinationAddImage(output,tile.makeImage()!,[kCGImageDestinationLossyCompressionQuality:0.94] as CFDictionary)
    precondition(CGImageDestinationFinalize(output))
}

let a = sheet("a"), b = sheet("b")
pack(a,"ivory",646,924,[3,39,139,197,298,311])
pack(a,"rose",952,1242,[2,34,136,198,298,311])
pack(a,"bronze",12,304,[315,353,450,505,604,625])
pack(a,"jade",325,615,[315,358,450,506,599,625])
pack(a,"linen",636,931,[315,354,450,506,602,625])
pack(a,"claret",951,1244,[315,356,452,512,609,625])
pack(a,"sandstone",321,621,[629,668,762,828,922,938])
pack(a,"onyx",947,1247,[629,669,756,822,912,938])
pack(b,"travertine",333,610,[2,33,134,199,296,311])
pack(b,"slate",645,923,[2,48,138,208,298,311])
pack(b,"archbrick",330,610,[315,355,451,516,610,625])
pack(b,"shutters",948,1250,[315,353,450,511,610,625])
pack(b,"emerald",647,921,[629,667,760,823,916,938])
pack(b,"garland",957,1244,[629,677,758,821,920,938])
pack(b,"limestone",332,611,[942,977,1062,1134,1221,1252])
pack(b,"faience",959,1243,[942,977,1071,1136,1231,1252])
