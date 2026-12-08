import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Core Text shapes scripts that require contextual glyphs or bidirectional layout.
let arguments = CommandLine.arguments
guard arguments.count == 4, let size = Double(arguments[2]), size > 0 else {
    fatalError("Usage: render-headline FONT SIZE TEXT")
}
let font = NSFont(name: arguments[1], size: size)
    ?? NSFont.systemFont(ofSize: size, weight: .heavy)
let line = CTLineCreateWithAttributedString(NSAttributedString(
    string: arguments[3],
    attributes: [.font: font, .foregroundColor: NSColor.white]
))
let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).integral
guard bounds.width > 0, bounds.height > 0,
      let context = CGContext(data: nil, width: Int(bounds.width) + 4,
                              height: Int(bounds.height) + 4, bitsPerComponent: 8,
                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Could not measure the headline")
}
context.textPosition = CGPoint(x: 2 - bounds.minX, y: 2 - bounds.minY)
CTLineDraw(line, context)
let data = NSMutableData()
guard let image = context.makeImage(),
      let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Could not create the headline image")
}
CGImageDestinationAddImage(output, image, nil)
guard CGImageDestinationFinalize(output) else { fatalError("Could not encode the headline image") }
FileHandle.standardOutput.write(data as Data)
