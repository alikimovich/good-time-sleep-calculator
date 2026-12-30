import AVFoundation
import Foundation
import Combine
import OSLog

enum AlarmClip {
    // Keep device diagnostics free of track metadata, persistent IDs and URLs.
    static let log = Logger(subsystem: "com.alikimovich.good-time-to-sleep", category: "AlarmMusic")
    enum Failure: String, Error { case protected, quiet, format, unplayable }
    static let seconds = 25.0

    static let scanSeconds = 60.0

    static func validate(playable: Bool, protected: Bool, hasAudio: Bool) throws {
        if protected { throw Failure.protected }
        guard playable && hasAudio else { throw Failure.unplayable }
    }

    static func validate(_ asset: AVURLAsset) async throws {
        let (playable, protected, tracks) = try await asset.load(.isPlayable, .hasProtectedContent, .tracks)
        try validate(playable: playable, protected: protected, hasAudio: tracks.contains { $0.mediaType == .audio })
    }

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
    static func previewData(from url: URL) async throws -> Data {
        try Task.checkCancellation()
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await write(from: url, to: wav)
        return try Data(contentsOf: wav)
    }

    @available(iOS 18, macOS 15, *)
    private static func write(from url: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: url)
        try await validate(asset)
        // AAC purchases can be copied without an encoder. Other formats
        // (including MP3) may require the Apple M4A preset.
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            try Task.checkCancellation()
            guard let export = AVAssetExportSession(asset: asset, presetName: preset),
                  export.supportedFileTypes.contains(.m4a) else {
                log.notice("Picker asset does not support M4A with \(preset, privacy: .public)")
                continue
            }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
            defer { try? FileManager.default.removeItem(at: temporary) }
            export.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: scanSeconds + seconds, preferredTimescale: 44100))
            var stage = "export"
            do {
                try await export.export(to: temporary, as: .m4a)
                try Task.checkCancellation()
                stage = "convert"
                try convert(temporary, to: destination)
                return
            } catch is CancellationError {
                throw CancellationError()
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

    // Find a quarter second of above-threshold samples within one second
    // on either channel. A stray click far before the music must not set the start.
    static func firstAudibleFrame(_ buffer: AVAudioPCMBuffer) -> Int? {
        guard let channels = buffer.floatChannelData else { return nil }
        let rate = Int(buffer.format.sampleRate)
        var earliest: Int?
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channels[channel]
            var start = 0
            var audible = 0
            for end in 0..<Int(buffer.frameLength) {
                if abs(samples[end]) > 0.015 { audible += 1 }
                if end >= rate {
                    if abs(samples[start]) > 0.015 { audible -= 1 }
                    start += 1
                }
                if audible >= rate / 4 {
                    while abs(samples[start]) <= 0.015 { start += 1 }
                    if start < Int(scanSeconds * buffer.format.sampleRate) {
                        earliest = min(earliest ?? start, start)
                    }
                    break
                }
            }
        }
        return earliest
    }

    static func convert(_ url: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        let rate = format.sampleRate
        guard (1...2).contains(format.channelCount), (8000...48000).contains(rate),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount((scanSeconds + 1) * rate))
        else { throw Failure.format }
        try input.read(into: buffer)
        guard Double(buffer.frameLength) >= rate else { throw Failure.unplayable }
        guard let onset = firstAudibleFrame(buffer) else { throw Failure.quiet }
        input.framePosition = AVAudioFramePosition(onset)
        try input.read(into: buffer, frameCount: AVAudioFrameCount(seconds * rate))
        guard Double(buffer.frameLength) >= rate else { throw Failure.unplayable }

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

// Audition the same WAV the alarm would install, without touching a scheduled file.
@MainActor
final class SongPreview: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var active: UInt64?
    @Published private(set) var failed: Set<UInt64> = []
    @Published private(set) var preparation: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var interruption: AnyCancellable?
    private let interruptions: AnyPublisher<Void, Never>

    init(interruptions: AnyPublisher<Void, Never> = SongPreview.sessionInterruptions) {
        self.interruptions = interruptions
        super.init()
    }

    private nonisolated static var sessionInterruptions: AnyPublisher<Void, Never> {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            return NotificationCenter.default.publisher(for: AVAudioSession.didBecomeInactiveNotification, object: session)
                .map { _ in () }.eraseToAnyPublisher()
        }
        return NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification, object: session)
            .filter { $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue }
            .map { _ in () }.eraseToAnyPublisher()
        #else
        return Empty().eraseToAnyPublisher()
        #endif
    }

    @available(iOS 18, macOS 15, *)
    func toggle(id: UInt64, url: URL) {
        let wasPlaying = active == id
        stop()
        guard !wasPlaying else { return }
        active = id
        // Interruptions skip the player delegate. Cancel queued deliveries with
        // this preview, even when the next tap restarts the same song.
        interruption = interruptions.receive(on: DispatchQueue.main).sink { [weak self] in
            self?.stop()
        }
        preparation = Task { [weak self] in
            do {
                let data = try await AlarmClip.previewData(from: url)
                guard !Task.isCancelled, let self else { return }
                let next = try AVAudioPlayer(data: data)
                next.delegate = self
                player = next
                guard next.play() else { throw AlarmClip.Failure.unplayable }
                preparation = nil
            } catch is CancellationError {
                // A cancelled task may already have been replaced by a new preview.
                if !Task.isCancelled { self?.stop() }
            } catch {
                guard !Task.isCancelled, let self else { return }
                AlarmClip.log.error("Library preview failed, code \((error as NSError).code)")
                failed.insert(id)
                stop()
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player === player else { return }
            if !flag, let active { failed.insert(active) }
            stop()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(player, successfully: false)
    }

    func stop() {
        interruption = nil
        preparation?.cancel()
        preparation = nil
        player?.stop()
        player = nil
        active = nil
    }
}

struct LibrarySong: Identifiable, Sendable {
    let song: AlarmSong
    let artist: String
    let url: URL
    var id: UInt64 { song.id }

    func matches(_ query: String) -> Bool {
        query.isEmpty || song.title.localizedStandardContains(query) || artist.localizedStandardContains(query)
    }

    static func matching(_ songs: [LibrarySong], query: String) async -> [LibrarySong] {
        guard !query.isEmpty else { return songs }
        var matches: [LibrarySong] = []
        for entry in songs {
            if Task.isCancelled { break }
            if entry.matches(query) { matches.append(entry) }
        }
        return matches
    }
}

// One cache per sheet. The lazy stack's loading indicator drives the scan,
// so rejected candidates never need a row to trigger the next batch.
@MainActor
final class SongResults: ObservableObject {
    private var checked: [UInt64: Bool] = [:]
    private var remaining: ArraySlice<LibrarySong> = []
    @Published private(set) var query: String?
    @Published private(set) var complete = false
    @Published private var accepted: [LibrarySong] = []

    func visible(for search: String, excluding failed: Set<UInt64>) -> [LibrarySong] {
        guard query == search else { return [] }
        return failed.isEmpty ? accepted : accepted.filter { !failed.contains($0.id) }
    }

    func scan(_ songs: [LibrarySong], search: String) async {
        guard !Task.isCancelled else { return }
        if query != search {
            let matches = await LibrarySong.matching(songs, query: search)
            guard !Task.isCancelled else { return }
            remaining = matches[...]
            accepted = []
            complete = false
            query = search
        }
        while !remaining.isEmpty {
            guard !Task.isCancelled else { return }
            let batch = remaining.prefix(6)
            let unknown = batch.filter { checked[$0.id] == nil }
            await withTaskGroup(of: (UInt64, Bool).self) { group in
                for entry in unknown {
                    group.addTask {
                        let valid = (try? await AlarmClip.validate(AVURLAsset(url: entry.url))) != nil
                        return (entry.id, valid)
                    }
                }
                for await (id, valid) in group where !Task.isCancelled {
                    checked[id] = valid
                }
            }
            guard !Task.isCancelled else { return }
            remaining.removeFirst(batch.count)
            let valid = batch.filter { checked[$0.id] == true }
            if !valid.isEmpty { accepted.append(contentsOf: valid) }
            await Task.yield()
        }
        if !Task.isCancelled { complete = true }
    }
}
