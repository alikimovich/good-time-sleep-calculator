#if os(iOS)
import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

private struct LibrarySong: Identifiable, Sendable {
    let song: AlarmSong
    let artist: String
    let url: URL
    var id: UInt64 { song.id }

    init?(_ item: MPMediaItem) {
        let asset = item.assetURL
        guard AlarmSong.playable(assetURL: asset, hasProtectedAsset: item.hasProtectedAsset,
                                 isCloudItem: item.isCloudItem),
              let asset, item.persistentID != 0, let title = item.title, !title.isEmpty else { return nil }
        song = AlarmSong(id: item.persistentID, title: title)
        artist = item.artist ?? ""
        url = asset
    }

    static func find(_ id: UInt64) -> LibrarySong? {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaItemPropertyPersistentID))
        return query.items?.first.flatMap(LibrarySong.init)
    }
}

@available(iOS 26.0, *)
private struct SongList: View {
    let title: String
    let songs: [LibrarySong]
    let choose: (LibrarySong?) -> Void
    @State private var search = ""

    private var results: [LibrarySong] {
        search.isEmpty ? songs : songs.filter {
            $0.song.title.localizedStandardContains(search) || $0.artist.localizedStandardContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List(results) { entry in
                Button {
                    choose(entry)
                } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: entry.song.title)
                        if !entry.artist.isEmpty {
                            Text(verbatim: entry.artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            .searchable(text: $search)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { choose(nil) }
                }
            }
        }
    }
}

@MainActor
final class AlarmMusic: NSObject, UIAdaptivePresentationControllerDelegate {
    private var preview: AVAudioPlayer?
    private let key = "goodtime.alarmSong"
    private var pending: CheckedContinuation<LibrarySong?, Never>?
    private static var sounds: URL { URL.libraryDirectory.appending(path: "Sounds") }

    var selection: AlarmSong? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(AlarmSong.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }

    func available(_ song: AlarmSong) -> AlarmSong? {
        return song.available(hasItem: LibrarySong.find(song.id) != nil,
                              hasClip: FileManager.default.isReadableFile(atPath: Self.sounds.appending(path: song.filename).path))
    }

    func stopPreview() {
        preview?.stop()
        preview = nil
    }

    func previewSong() -> Bool {
        stopPreview()
        guard let song = selection.flatMap(available),
              let player = try? AVAudioPlayer(contentsOf: Self.sounds.appending(path: song.filename)),
              player.play() else { return false }
        preview = player
        return true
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
    func pick(title: String) async -> String {
        guard Bundle.main.object(forInfoDictionaryKey: "NSAppleMusicUsageDescription") != nil,
              pending == nil else { return "failed" }
        guard await MPMediaLibrary.requestAuthorization() == .authorized else { return "denied" }
        // Keep the potentially large query and all MediaPlayer objects off the UI thread.
        let songs = await Task.detached(priority: .userInitiated) {
            (MPMediaQuery.songs().items ?? []).compactMap(LibrarySong.init)
        }.value
        guard !songs.isEmpty else { return "empty" }
        guard var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController else { return "failed" }
        while let next = presenter.presentedViewController { presenter = next }
        let picker = UIHostingController(rootView: SongList(title: title, songs: songs) { [weak self, weak presenter] item in
            presenter?.dismiss(animated: true)
            self?.finish(item)
        })
        picker.presentationController?.delegate = self
        guard let item = await withCheckedContinuation({ continuation in
            pending = continuation
            presenter.present(picker, animated: true)
        }) else { return "cancelled" }
        guard let current = LibrarySong.find(item.id) else { return "failed" }
        do {
            try await AlarmClip.write(from: current.url, to: Self.sounds.appending(path: current.song.filename))
            selection = current.song
            return "changed"
        } catch {
            return "failed"
        }
    }

    private func finish(_ item: LibrarySong?) {
        pending?.resume(returning: item)
        pending = nil
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
}
#endif
