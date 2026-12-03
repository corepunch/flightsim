import AVFoundation
import Foundation
import ImageIO

private struct PreviewError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct Clip {
    var file: String
    var start: Double
    var duration: Double
}

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

private func encodeSoundtrack(_ soundtrack: AVMutableComposition, mix: AVAudioMix, to url: URL) async throws {
    let reader = try AVAssetReader(asset: soundtrack)
    let tracks = try await soundtrack.loadTracks(withMediaType: .audio)
    let samples = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
    ])
    samples.audioMix = mix
    let writer = try AVAssetWriter(url: url, fileType: .m4a)
    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVEncoderBitRateKey: 256_000,
        AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
    ])
    guard reader.canAdd(samples), writer.canAdd(input) else { throw PreviewError("Cannot configure the soundtrack") }
    reader.add(samples)
    writer.add(input)
    guard reader.startReading(), writer.startWriting() else {
        throw reader.error ?? writer.error ?? PreviewError("Cannot start the soundtrack")
    }
    writer.startSession(atSourceTime: .zero)
    while let sample = samples.copyNextSampleBuffer() {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? PreviewError("Soundtrack encoding stopped") }
            try await Task.sleep(for: .milliseconds(5))
        }
        guard input.append(sample) else { throw writer.error ?? PreviewError("Cannot append soundtrack audio") }
    }
    guard reader.status == .completed else { throw reader.error ?? PreviewError("Incomplete soundtrack") }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? PreviewError("Cannot write the soundtrack") }
}

private func combine(video: URL, audio: URL, to output: URL) async throws {
    let composition = AVMutableComposition()
    for (url, kind) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
        let asset = AVURLAsset(url: url)
        guard let source = try await asset.loadTracks(withMediaType: kind).first,
              let destination = composition.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw PreviewError("Cannot combine App Preview tracks") }
        let duration = try await asset.load(.duration)
        try destination.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: .zero)
    }
    guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
    else { throw PreviewError("Cannot package App Preview") }
    session.shouldOptimizeForNetworkUse = true
    try await session.export(to: output, as: .mp4)
}

private func makePreview(from directory: URL, to output: URL, size: CGSize) async throws {
    let clips = [
        Clip(file: "action", start: 0.4, duration: 5.2),
        Clip(file: "story", start: 1.8, duration: 3.8),
        Clip(file: "patrol", start: 0.7, duration: 4.5),
        Clip(file: "action", start: 5.6, duration: 3.0),
    ]
    let composition = AVMutableComposition()
    let soundtrack = AVMutableComposition()
    guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
          let audio = soundtrack.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { throw PreviewError("Cannot create the preview tracks") }
    var cursor = CMTime.zero
    var instructions: [AVVideoCompositionInstructionProtocol] = []

    for clip in clips {
        let asset = AVURLAsset(url: directory.appendingPathComponent(clip.file + ".mp4"))
        guard let source = try await asset.loadTracks(withMediaType: .video).first
        else { throw PreviewError("No video track in \(clip.file).mp4") }
        let dimensions = try await source.load(.naturalSize)
        let orientation = try await source.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: dimensions).applying(orientation).standardized
        let available = try await source.load(.timeRange).duration.seconds - clip.start
        guard available >= clip.duration else {
            throw PreviewError("\(clip.file).mp4 needs at least \(clip.start + clip.duration) seconds")
        }
        let range = CMTimeRange(start: seconds(clip.start), duration: seconds(clip.duration))
        try video.insertTimeRange(range, of: source, at: cursor)
        // The landscape game is centered on the simulator display when its shell is portrait.
        let scale = size.width / bounds.width
        let transform = orientation
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: 0, y: (size.height - scale * bounds.height) / 2))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        layer.setTransform(transform, at: cursor)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: cursor, duration: range.duration)
        instruction.layerInstructions = [layer]
        instructions.append(instruction)
        cursor = cursor + range.duration
    }

    let music = AVURLAsset(url: URL(fileURLWithPath: "Resources/Audio/lancer-flight.mp3"))
    guard let source = try await music.loadTracks(withMediaType: .audio).first
    else { throw PreviewError("Cannot load Lancer Flight") }
    try audio.insertTimeRange(CMTimeRange(start: seconds(36.5), duration: cursor), of: source, at: .zero)
    let level: Float = 0.72
    let volume = AVMutableAudioMixInputParameters(track: audio)
    volume.setVolumeRamp(fromStartVolume: 0, toEndVolume: level,
                         timeRange: CMTimeRange(start: .zero, duration: seconds(0.18)))
    volume.setVolumeRamp(fromStartVolume: level, toEndVolume: 0,
                         timeRange: CMTimeRange(start: cursor - seconds(0.75), duration: seconds(0.75)))
    let mix = AVMutableAudioMix()
    mix.inputParameters = [volume]

    let layout = AVMutableVideoComposition()
    layout.renderSize = size
    layout.frameDuration = CMTime(value: 1, timescale: 30)
    layout.instructions = instructions
    guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
    else { throw PreviewError("Cannot create App Preview export") }
    session.videoComposition = layout
    let temp = output.deletingLastPathComponent().appendingPathComponent(".preview-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let picture = temp.appendingPathComponent("picture.mp4")
    let musicTrack = temp.appendingPathComponent("soundtrack.m4a")
    try await session.export(to: picture, as: .mp4)
    try await encodeSoundtrack(soundtrack, mix: mix, to: musicTrack)
    try await combine(video: picture, audio: musicTrack, to: output)
    print("Wrote \(cursor.seconds)s to \(output.path)")
}

private func saveFrame(from input: URL, at time: Double, to output: URL) async throws {
    let asset = AVURLAsset(url: input)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = seconds(0.1)
    generator.requestedTimeToleranceAfter = seconds(0.1)
    let frame = try await generator.image(at: seconds(time)).image
    guard let jpeg = CGImageDestinationCreateWithURL(output as CFURL, "public.jpeg" as CFString, 1, nil)
    else { throw PreviewError("Cannot create \(output.path)") }
    CGImageDestinationAddImage(jpeg, frame, [kCGImageDestinationLossyCompressionQuality: 0.91] as CFDictionary)
    guard CGImageDestinationFinalize(jpeg) else { throw PreviewError("Cannot write \(output.path)") }
}

private func inspect(_ input: URL) async throws {
    let asset = AVURLAsset(url: input)
    guard let video = try await asset.loadTracks(withMediaType: .video).first
    else { throw PreviewError("No video track in \(input.lastPathComponent)") }
    let length = try await video.load(.timeRange).duration.seconds
    let size = try await video.load(.naturalSize)
    let fps = try await video.load(.nominalFrameRate)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    print("\(input.lastPathComponent): \(Int(size.width))×\(Int(size.height)), \(fps) fps, \(length)s, \(audioTracks.count) audio tracks")
}

@main
struct StorePreview {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            if args.count == 2, args[0] == "--inspect" {
                try await inspect(URL(fileURLWithPath: args[1]))
            } else if args.count == 4, args[0] == "--frame", let time = Double(args[2]) {
                try await saveFrame(from: URL(fileURLWithPath: args[1]), at: time, to: URL(fileURLWithPath: args[3]))
            } else if args.count == 3, args[2] == "ipad" || args[2] == "iphone" {
                let size = args[2] == "ipad" ? CGSize(width: 1600, height: 1200) : CGSize(width: 1920, height: 886)
                try await makePreview(from: URL(fileURLWithPath: args[0]), to: URL(fileURLWithPath: args[1]), size: size)
            } else {
                throw PreviewError("StorePreview <capture directory> <output.mp4> <ipad|iphone>, --frame <input.mp4> <seconds> <output.jpg>, or --inspect <input.mp4>")
            }
        } catch {
            fputs("StorePreview: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
