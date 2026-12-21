#if os(iOS)
import AVFoundation
import MediaPlayer
import OSLog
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

    static func find(_ id: UInt64) -> MPMediaItem? {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaItemPropertyPersistentID))
        if let match = query.items?.first(where: { $0.persistentID == id }) { return match }
        // Before replacing a scheduled song with a tone, check the same collection
        // the picker used. Compare the full UInt64 without a predicate conversion.
        let fallback = MPMediaQuery.songs().items?.first { $0.persistentID == id }
        AlarmClip.log.notice("Persistent ID predicate missed. Found in picker query: \(fallback != nil)")
        return fallback
    }
}

struct SongLabels {
    let title, search, close, preview, stop, unavailable: String

    init(_ request: [String: Any]) {
        title = request["pickerTitle"] as? String ?? ""
        search = request["search"] as? String ?? ""
        close = request["close"] as? String ?? ""
        preview = request["preview"] as? String ?? ""
        unavailable = request["unavailable"] as? String ?? ""
        stop = request["stop"] as? String ?? ""
    }
}

// The native sheet doesn't inherit Exact's app.forma tokens.
private struct SongColors {
    let background, card, text1, text3, accent: Color

    init(_ scheme: ColorScheme) {
        func token(_ light: Int, _ dark: Int) -> Color {
            let rgb = scheme == .dark ? dark : light
            return Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                         blue: Double(rgb & 255) / 255)
        }
        background = token(0xf3f3f4, 0x14110f)
        card = token(0xe2e2e3, 0x272422)
        text1 = token(0x14110f, 0xf3f3f4)
        text3 = token(0x43413f, 0xc2c2c3)
        accent = token(0x738ee3, 0x90e0d1)
    }
}

@available(iOS 26.0, *)
private struct SongList: View {
    let labels: SongLabels
    let songs: [LibrarySong]
    let choose: (LibrarySong?) -> Void
    @Environment(\.colorScheme) private var scheme
    @StateObject private var preview = SongPreview()
    @State private var playable: [UInt64: Bool] = [:]
    @State private var search = ""
    private var colors: SongColors { SongColors(scheme) }

    private var results: [LibrarySong] {
        search.isEmpty ? songs : songs.filter {
            $0.song.title.localizedStandardContains(search) || $0.artist.localizedStandardContains(search)
        }
    }

    private func finish(_ song: LibrarySong?) {
        AlarmClip.log.notice("Picker finished with selection: \(song != nil)")
        preview.stop()
        choose(song)
    }

    private func row(_ entry: LibrarySong) -> some View {
        let playing = preview.active == entry.id
        let checked = playable[entry.id]
        let unavailable = checked == false || preview.failed.contains(entry.id)
        return Button { finish(entry) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: entry.song.title).font(.body.weight(.medium))
                if unavailable {
                    Text(verbatim: labels.unavailable).font(.subheadline).foregroundStyle(colors.text3)
                } else if !entry.artist.isEmpty {
                    Text(verbatim: entry.artist).font(.subheadline).foregroundStyle(colors.text3)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.leading, 16)
            .padding(.trailing, 60)
            .contentShape(Rectangle())
        }
        .overlay(alignment: .trailing) {
            if checked == nil {
                ProgressView().padding(.trailing, 20)
            } else if !unavailable {
                Button {
                    AlarmClip.log.notice("Picker preview requested, stopping: \(playing)")
                    preview.toggle(id: entry.id, url: entry.url)
                } label: {
                    Group {
                        if playing && preview.preparation != nil {
                            ProgressView()
                        } else {
                            Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                                .font(.title).foregroundStyle(colors.accent)
                        }
                    }
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(Text("\(playing ? labels.stop : labels.preview) \(entry.song.title) \(entry.artist)"))
                .padding(.trailing, 8)
            }
        }
        .disabled(checked != true || unavailable)
        .opacity(unavailable ? 0.65 : 1)
        .task(id: entry.url) {
            guard playable[entry.id] == nil else { return }
            let valid = (try? await AlarmClip.validate(AVURLAsset(url: entry.url))) != nil
            if !Task.isCancelled { playable[entry.id] = valid }
        }
    }

    var body: some View {
        let matches = results
        VStack(alignment: .leading, spacing: 16) {
            Button { finish(nil) } label: {
                Image(systemName: "xmark").font(.headline)
                    .frame(width: 44, height: 44).background(colors.card, in: Circle())
            }
            .accessibilityLabel(Text(labels.close))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(labels.title)
                        .font(.system(.largeTitle, design: .serif, weight: .bold).italic())
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(colors.text3)
                        TextField(labels.search, text: $search)
                            .frame(minHeight: 44).textFieldStyle(.plain).autocorrectionDisabled().submitLabel(.search)
                        if !search.isEmpty {
                            Button { search = "" } label: {
                                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                            }
                        }
                    }
                    .padding(.leading, 16)
                    .frame(minHeight: 48)
                    .background(colors.card, in: Capsule())
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { entry in
                            if entry.id != matches.first?.id { Divider().padding(.horizontal, 16) }
                            row(entry)
                        }
                    }
                    .background(colors.card, in: RoundedRectangle(cornerRadius: 20))
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding([.horizontal, .top], 16)
        .background(colors.background.ignoresSafeArea())
        .foregroundStyle(colors.text1)
        .buttonStyle(.plain)
        .tint(colors.accent)
        .onChange(of: search) {
            if let active = preview.active, !matches.contains(where: { $0.id == active }) {
                preview.stop()
            }
        }
        .onDisappear { preview.stop() }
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

    func problem(_ song: AlarmSong) -> String? {
        let reason = availabilityProblem(song)
        if let reason {
            AlarmClip.log.notice("Library validation failed: \(reason, privacy: .public)")
        }
        return reason
    }

    private func availabilityProblem(_ song: AlarmSong) -> String? {
        guard MPMediaLibrary.authorizationStatus() == .authorized else { return "denied" }
        // Access or download state can change between listing and export.
        // Prefer the current library reason over a generic conversion error.
        guard let item = LibrarySong.find(song.id) else { return "missing" }
        if item.hasProtectedAsset { return "protected" }
        if item.isCloudItem { return "cloud" }
        if let failure = song.failure { return failure }
        let clip = Self.sounds.appending(path: song.filename)
        guard song.available(hasItem: item.assetURL != nil, hasClip: FileManager.default.isReadableFile(atPath: clip.path)) != nil
        else { return "unplayable" }
        return nil
    }

    func available(_ song: AlarmSong) -> AlarmSong? {
        problem(song) == nil ? song : nil
    }

    func stopPreview() {
        preview?.stop()
        preview = nil
    }

    func previewSong() -> Bool {
        stopPreview()
        guard let song = selection.flatMap(available) else { return false }
        do {
            let player = try AVAudioPlayer(contentsOf: Self.sounds.appending(path: song.filename))
            guard player.play() else {
                AlarmClip.log.error("Saved clip preview could not start")
                return false
            }
            preview = player
            AlarmClip.log.notice("Saved clip preview started")
            return true
        } catch {
            AlarmClip.log.error("Saved clip preview failed to open, code \((error as NSError).code)")
            return false
        }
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
    func pick(labels: SongLabels) async -> String {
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
        let picker = UIHostingController(rootView: SongList(labels: labels, songs: songs) { [weak self, weak presenter] item in
            presenter?.dismiss(animated: true)
            self?.finish(item)
        })
        picker.presentationController?.delegate = self
        guard let item = await withCheckedContinuation({ continuation in
            pending = continuation
            presenter.present(picker, animated: true)
        }) else { return "cancelled" }
        // Use the exact asset the row preview used. A second query by persistent
        // ID can fail independently and used to discard the tap and retain the old title.
        let previous = selection
        let replacing = previous != nil && previous?.id != item.id
        AlarmClip.log.notice("Preparing picker choice. Replacing saved song: \(replacing), had selection: \(previous != nil)")
        let picked = await AlarmClip.prepare(item.song, from: item.url, in: Self.sounds)
        selection = picked
        guard selection == picked else {
            AlarmClip.log.error("Picker choice did not persist")
            return "failed"
        }
        AlarmClip.log.notice("Saved picker choice. Clip ready: \(picked.failure == nil)")
        return "changed"
    }

    private func finish(_ item: LibrarySong?) {
        pending?.resume(returning: item)
        pending = nil
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
}
#endif
