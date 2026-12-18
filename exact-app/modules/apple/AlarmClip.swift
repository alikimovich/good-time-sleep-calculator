import AVFoundation
import Foundation

enum AlarmClip {
    // A library asset can use the ipod-library scheme. Export only an
    // unprotected intro, then decode the intermediate file to a PCM WAV.
    @available(iOS 18, macOS 15, *)
    static func write(from url: URL, to destination: URL) async throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        if url.isFileURL {
            try convert(url, to: destination)
            return
        }
        let asset = AVURLAsset(url: url)
        guard try await !asset.load(.hasProtectedContent),
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A)
        else { throw CocoaError(.fileReadUnsupportedScheme) }
        export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 25, preferredTimescale: 44100))
        try await export.export(to: temporary, as: .m4a)
        try convert(temporary, to: destination)
    }

    static func convert(_ url: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        guard (1...2).contains(format.channelCount), (8000...48000).contains(format.sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(25 * format.sampleRate))
        else { throw CocoaError(.fileReadCorruptFile) }
        try input.read(into: buffer)
        guard Double(buffer.frameLength) >= format.sampleRate, let channels = buffer.floatChannelData,
              (0..<Int(format.channelCount)).contains(where: { channel in
                  // Ignore a click or a few peaks in an otherwise silent intro.
                  var audible = 0
                  for sample in UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)) where abs(sample) > 0.015 {
                      audible += 1
                      if audible >= Int(format.sampleRate / 4) { return true }
                  }
                  return false
              }) else { throw CocoaError(.fileReadCorruptFile) }

        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        do {
            let output = try AVAudioFile(forWriting: wav, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            try output.write(from: buffer)
        }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: wav).write(to: destination, options: .atomic)
    }
}
