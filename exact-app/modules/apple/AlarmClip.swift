import AVFoundation
import Foundation
import Combine
import OSLog

enum AlarmClip {
    // Keep device diagnostics free of track metadata, persistent IDs and URLs.
    static let log = Logger(subsystem: "com.alikimovich.good-time-to-sleep", category: "AlarmMusic")
    enum Failure: String, Error { case protected, quiet, format, unplayable }
    static let seconds = 25.0

    // The row chooses the preference even if preparing its sound fails.
    // Scheduling then gets nil for the song and uses the user's tone.
    @available(iOS 18, macOS 15, *)
    static func prepare(_ song: AlarmSong, from url: URL, in directory: URL) async -> AlarmSong {
        var picked = song
        do {
            try await write(from: url, to: directory.appending(path: song.filename))
            picked.failure = nil
        } catch {
            let native = error as NSError
            if native.code == Int(kAudioFormatUnsupportedDataFormatError) ||
               (native.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == Int(kAudioFormatUnsupportedDataFormatError) {
                picked.failure = Failure.format.rawValue
            } else {
                picked.failure = (error as? Failure ?? .unplayable).rawValue
            }
        }
        if let failure = picked.failure {
            log.error("Clip preparation failed: \(failure, privacy: .public)")
        }
        return picked
    }

    // A library asset can use the ipod-library scheme. Export only an
    // unprotected intro, then decode the intermediate file to a PCM WAV.
    @available(iOS 18, macOS 15, *)
    private static func write(from url: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: url)
        do {
            guard try await !asset.load(.hasProtectedContent) else { throw Failure.protected }
        } catch {
            log.error("Picker asset protection check failed, code \((error as NSError).code)")
            throw error
        }
        // AAC purchases can be copied without an encoder. Other formats
        // (including MP3) may require the Apple M4A preset.
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            guard let export = AVAssetExportSession(asset: asset, presetName: preset),
                  export.supportedFileTypes.contains(.m4a) else {
                log.notice("Picker asset does not support M4A with \(preset, privacy: .public)")
                continue
            }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
            defer { try? FileManager.default.removeItem(at: temporary) }
            export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 44100))
            var stage = "export"
            do {
                try await export.export(to: temporary, as: .m4a)
                stage = "convert"
                try convert(temporary, to: destination)
                return
            } catch Failure.quiet {
                throw Failure.quiet
            } catch {
                let code = (error as NSError).code
                log.error("\(stage, privacy: .public) failed for \(preset, privacy: .public), code \(code)")
                if preset == AVAssetExportPresetAppleM4A { throw error }
            }
        }
        throw Failure.unplayable
    }

    static func convert(_ url: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        guard (1...2).contains(format.channelCount), (8000...48000).contains(format.sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * format.sampleRate))
        else { throw Failure.format }
        try input.read(into: buffer)
        guard Double(buffer.frameLength) >= format.sampleRate, let channels = buffer.floatChannelData else { throw Failure.unplayable }
        guard (0..<Int(format.channelCount)).contains(where: { channel in
            // Ignore a click or a few peaks in an otherwise silent intro.
            var audible = 0
            for sample in UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)) where abs(sample) > 0.015 {
                audible += 1
                if audible >= Int(format.sampleRate / 4) { return true }
            }
            return false
        }) else { throw Failure.quiet }

        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        do {
            let output = try AVAudioFile(forWriting: wav, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            try output.write(from: buffer)
            if #available(iOS 18, macOS 15, *) { output.close() }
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
                guard let self, self.player === source else { return }
                if source.timeControlStatus == .playing {
                    AlarmClip.log.notice("Library preview playing")
                } else if source.timeControlStatus == .paused {
                    if let error = source.currentItem?.error ?? source.error {
                        AlarmClip.log.error("Library preview failed, code \((error as NSError).code)")
                    }
                    self.stop()
                }
            }
        }
    }

    func stop() {
        if active != nil { AlarmClip.log.notice("Library preview stopped") }
        observation = nil
        player?.pause()
        player = nil
        active = nil
    }
}
