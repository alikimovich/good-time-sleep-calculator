#if os(iOS)
import AlarmKit
import AppIntents
import MediaPlayer
import UIKit

@MainActor
final class AlarmMusic: NSObject, @preconcurrency MPMediaPickerControllerDelegate, UIAdaptivePresentationControllerDelegate {
    static let playbackChanged = Notification.Name("goodtime.songPlayback")
    static private(set) var playing = false
    static private var observer: NSObjectProtocol?

    static func play(_ player: MPMusicPlayerController) {
        if observer == nil {
            player.beginGeneratingPlaybackNotifications()
            observer = NotificationCenter.default.addObserver(forName: .MPMusicPlayerControllerPlaybackStateDidChange,
                                                               object: player, queue: .main) { _ in
                Task { @MainActor in
                    playing = MPMusicPlayerController.applicationQueuePlayer.playbackState == .playing
                    NotificationCenter.default.post(name: playbackChanged, object: nil)
                }
            }
        }
        player.repeatMode = .none
        player.play()
    }

    private let key = "goodtime.alarmSong"
    private var pending: CheckedContinuation<MPMediaItem?, Never>?
    private static var sounds: URL { URL.libraryDirectory.appending(path: "Sounds") }

    var selection: AlarmSong? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(AlarmSong.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }

    static func item(_ id: UInt64) -> MPMediaItem? {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaItemPropertyPersistentID))
        return query.items?.first
    }

    var available: AlarmSong? {
        guard let song = selection else { return nil }
        return song.available(hasItem: Self.item(song.id) != nil,
                              hasClip: FileManager.default.isReadableFile(atPath: Self.sounds.appending(path: song.filename).path))
    }

    // Never remove the file of an alarm that survived a failed replacement.
    func prune(keeping scheduled: AlarmSong?) {
        let keep = [scheduled, selection].compactMap { $0?.filename }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Self.sounds.path)) ?? [] {
            if name.hasPrefix("goodtime-song-"), name.hasSuffix(".wav"), !keep.contains(name) {
                try? FileManager.default.removeItem(at: Self.sounds.appending(path: name))
            }
        }
    }

    @available(iOS 26.0, *)
    func pick() async -> String {
        guard Bundle.main.object(forInfoDictionaryKey: "NSAppleMusicUsageDescription") != nil,
              pending == nil else { return "failed" }
        guard await MPMediaLibrary.requestAuthorization() == .authorized else { return "denied" }
        guard var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController else { return "failed" }
        while let next = presenter.presentedViewController { presenter = next }
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.showsCloudItems = true
        picker.allowsPickingMultipleItems = false
        picker.delegate = self
        picker.presentationController?.delegate = self
        guard let item = await withCheckedContinuation({ continuation in
            pending = continuation
            presenter.present(picker, animated: true)
        }) else { return "cancelled" }
        guard item.persistentID != 0, let title = item.title, !title.isEmpty else { return "failed" }
        let song = AlarmSong(id: item.persistentID, title: title, clip: true)
        if !item.hasProtectedAsset, let url = item.assetURL,
           (try? await AlarmClip.write(from: url, to: Self.sounds.appending(path: song.filename))) != nil {
            selection = song
        } else {
            selection = AlarmSong(id: song.id, title: title, clip: false)
        }
        return "changed"
    }

    private func finish(_ item: MPMediaItem?) {
        pending?.resume(returning: item)
        pending = nil
    }
    func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems items: MPMediaItemCollection) {
        mediaPicker.dismiss(animated: true)
        finish(items.items.first)
    }
    func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) {
        mediaPicker.dismiss(animated: true)
        finish(nil)
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
}

/// This action belongs to the scheduled alarm, even if a later settings change failed.
/// Stop remains the normal system action and never launches a player.
@available(iOS 26.0, *)
struct PlayAlarmSong: LiveActivityIntent {
    static var title: LocalizedStringResource = "Play Song"
    static var isDiscoverable: Bool = false
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "Library ID") var libraryID: String
    @Parameter(title: "Alarm ID") var alarmID: String

    init() {}
    init(song: AlarmSong, alarm: UUID) {
        libraryID = String(song.id)
        alarmID = alarm.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UInt64(libraryID), let item = AlarmMusic.item(id),
              let alarm = UUID(uuidString: alarmID) else { return .result() }
        // App-local playback leaves the Music app's queue alone. Prepare before
        // stopping the tone so unavailable streams don't preempt a ringing alarm.
        let player = MPMusicPlayerController.applicationQueuePlayer
        player.setQueue(with: MPMediaItemCollection(items: [item]))
        try await player.prepareToPlay()
        try? AlarmManager.shared.stop(id: alarm)
        AlarmMusic.play(player)
        return .result()
    }
}
#endif
