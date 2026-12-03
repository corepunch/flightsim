import AppKit
import ImageIO

private struct CaptionedFrame {
    let source: String
    let portrait: String
    let speaker: String
    let line: String
    let file: String
}

private enum GalleryError: Error {
    case cannotRead(URL)
    case cannotWrite(URL)
}

private let frames = [
    CaptionedFrame(source: "02-kite.jpg", portrait: "MiraCaptain", speaker: "CAPTAIN ELARA SEN",
                   line: "“Someone just tried\nto cancel our escort…”", file: "03-captain-sen.jpg"),
    CaptionedFrame(source: "varn-strike.jpg", portrait: "Varn", speaker: "COMMANDER VARN",
                   line: "“Find the corvette\nand destroy it.”", file: "04-commander-varn.jpg"),
]

private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

private func read(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw GalleryError.cannotRead(url) }
    return image
}

private func drawText(_ text: String, in rect: CGRect, size: CGFloat, color: NSColor, name: String) {
    let font = NSFont(name: name, size: size) ?? .systemFont(ofSize: size)
    (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: [.font: font, .foregroundColor: color])
}

private func compose(_ frame: CaptionedFrame, source: URL, to output: URL) throws {
    let base = try read(source.appendingPathComponent(frame.source))
    let portrait = try read(URL(fileURLWithPath: "Games/KestrelFrontier/Briefing/\(frame.portrait).webp"))
    let width = CGFloat(base.width)
    let height = CGFloat(base.height)
    let pad = width / height < 1.5
    guard let canvas = CGContext(data: nil, width: base.width, height: base.height,
                                 bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw GalleryError.cannotWrite(output) }
    canvas.interpolationQuality = .high
    canvas.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))

    // Stage the portrait at the edge, with the original flight image still visible behind it.
    let side = height * (pad ? 0.71 : 0.82)
    let position = CGRect(x: width - side * 0.88, y: -height * 0.055, width: side, height: side)
    canvas.draw(portrait, in: position)

    let area = CGRect(x: width * (pad ? 0.55 : 0.65), y: height * 0.051,
                      width: width * (pad ? 0.414 : 0.314), height: height * 0.191)
    canvas.saveGState()
    let clip = CGPath(roundedRect: area, cornerWidth: height * 0.011, cornerHeight: height * 0.011, transform: nil)
    canvas.addPath(clip)
    canvas.clip()
    canvas.setFillColor(CGColor(srgbRed: 0.023, green: 0.035, blue: 0.056, alpha: 0.89))
    canvas.fill(area)
    let accent = NSColor(srgbRed: 0.55, green: 0.9, blue: 0.85, alpha: 1)
    canvas.setFillColor(accent.cgColor)
    canvas.fill(CGRect(x: area.minX, y: area.minY, width: height * 0.004, height: area.height))
    canvas.restoreGState()

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
    let inset = area.insetBy(dx: height * 0.025, dy: height * 0.014)
    drawText(frame.speaker, in: CGRect(x: inset.minX, y: inset.maxY - height * 0.037,
                                     width: inset.width, height: height * 0.037),
             size: height * 0.027, color: accent, name: "AvenirNext-DemiBold")
    drawText(frame.line, in: CGRect(x: inset.minX, y: inset.minY, width: inset.width, height: height * 0.125),
             size: height * (pad ? 0.041 : 0.052), color: .white, name: "AvenirNext-Medium")
    NSGraphicsContext.restoreGraphicsState()

    guard let result = canvas.makeImage(),
          let jpg = CGImageDestinationCreateWithURL(output.appendingPathComponent(frame.file) as CFURL, "public.jpeg" as CFString, 1, nil)
    else { throw GalleryError.cannotWrite(output) }
    CGImageDestinationAddImage(jpg, result, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
    guard CGImageDestinationFinalize(jpg) else { throw GalleryError.cannotWrite(output) }
}

do {
    let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }
    guard paths.count == 2 else {
        fputs("Usage: StoreDialogue <raw screenshot directory> <output directory>\n", stderr)
        exit(2)
    }
    try FileManager.default.createDirectory(at: paths[1], withIntermediateDirectories: true)
    for frame in frames { try compose(frame, source: paths[0], to: paths[1]) }
} catch {
    fputs("StoreDialogue: \(error)\n", stderr)
    exit(1)
}
