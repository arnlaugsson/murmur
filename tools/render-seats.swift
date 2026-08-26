// Offline render of the room graph, one file per seat, so seat differences can be
// measured instead of guessed at. Compiles against the app's real RoomDSP.swift:
//
//   swiftc -O murmur/RoomDSP.swift tools/render-seats.swift -o /tmp/render-seats
//   /tmp/render-seats cafe.m4a /tmp/out            # seats, with the recording
//   /tmp/render-seats cafe.m4a /tmp/out --bleed    # street bleed alone
import AVFoundation

@main
struct RenderSeats {
    @MainActor
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            FileHandle.standardError.write(Data("usage: render-seats <input> <outDir> [--bleed]\n".utf8))
            exit(64)
        }
        let input = URL(fileURLWithPath: args[1])
        let outDir = URL(fileURLWithPath: args[2])
        // --bleed renders with the recording never started, so whatever comes out
        // is the generated street noise on its own.
        let bleedOnly = args.contains("--bleed")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        for seat in Seat.allCases {
            let slug = seat.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            let out = outDir.appendingPathComponent("\(bleedOnly ? "bleed" : "seat")-\(slug).wav")
            try render(seat: seat, input: input, output: out, seconds: 8, bleedOnly: bleedOnly)
            print("✅ \(out.lastPathComponent)")
        }
    }

    @MainActor
    static func render(seat: Seat, input: URL, output: URL,
                       seconds: Double, bleedOnly: Bool) throws {
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let room = RoomDSP()
        engine.attach(player)
        room.install(in: engine, source: player, format: format)
        room.apply(seat)

        let renderFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate,
                                         channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: renderFormat,
                                             maximumFrameCount: 4096)
        try engine.start()

        if !bleedOnly {
            player.scheduleSegment(file, startingFrame: 0,
                                   frameCount: AVAudioFrameCount(file.length), at: nil)
            player.play()
        }

        let outFile = try AVAudioFile(forWriting: output, settings: renderFormat.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                      frameCapacity: engine.manualRenderingMaximumFrameCount)!
        var remaining = AVAudioFramePosition(seconds * format.sampleRate)
        while remaining > 0 {
            let frames = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), remaining))
            guard try engine.renderOffline(frames, to: buffer) == .success else { break }
            try outFile.write(from: buffer)
            remaining -= AVAudioFramePosition(frames)
        }
        engine.stop()
    }
}
