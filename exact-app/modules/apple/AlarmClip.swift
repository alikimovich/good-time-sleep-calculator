import AVFoundation
import Foundation
import Combine

enum AlarmClip {
    static let seconds = 25.0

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
        export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 44100))
        try await export.export(to: temporary, as: .m4a)
        try convert(temporary, to: destination)
    }

    static func convert(_ url: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        guard (1...2).contains(format.channelCount), (8000...48000).contains(format.sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * format.sampleRate))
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

// Stream the same intro directly from the library without installing an alarm file.
@MainActor
final class SongPreview: ObservableObject {
    @Published private(set) var active: UInt64?
    private var player: AVPlayer?
    private var observation: NSKeyValueObservation?

    func toggle(id: UInt64, url: URL) {
        let wasPlaying = active == id
        stop()
        guard !wasPlaying else { return }

        let item = AVPlayerItem(url: url)
        item.forwardPlaybackEndTime = CMTime(seconds: AlarmClip.seconds, preferredTimescale: 44100)
        let next = AVPlayer(playerItem: item)
        player = next
        active = id
        next.play()
        // End, interruption or failure. A late callback must never stop a newer preview.
        observation = next.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] source, _ in
            Task { @MainActor in
                guard let self, self.player === source, source.timeControlStatus == .paused else { return }
                self.stop()
            }
        }
    }

    func stop() {
        observation = nil
        player?.pause()
        player = nil
        active = nil
    }
}
