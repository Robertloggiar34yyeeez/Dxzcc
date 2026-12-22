import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI

/// Independent of the video pool: audio persists when the feed changes or
/// iOS backgrounds the app. A single shared instance owns the current track.
@MainActor final class BackgroundAudioPlayer: ObservableObject {
    @Published private(set) var currentPost: Post?
    @Published private(set) var isPlaying = false {
        didSet { if oldValue != isPlaying { onPlayingChanged?(isPlaying) } }
    }
    var onPlayingChanged: ((Bool) -> Void)?
    var shouldDeactivateSession: (() -> Bool)?
    @Published private(set) var elapsed = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var error: String?
    @Published private(set) var isLoading = false
    private var preparation: Task<Void, Never>?
    private var statusObservation: NSKeyValueObservation?
    private var endObservation: NSObjectProtocol?
    private var playbackGeneration = UUID()
    @Published var volume: Float = 1 { didSet { player?.volume = volume } }
    private var player: AVPlayer?
    private var observer: Any?
    private var remoteInstalled = false

    func togglePreferred(_ post: Post, downloads: DownloadManager?) {
        let local = downloads?.records.first(where: { $0.key == post.stableID })?.offlinePost
        toggle(local?.isAudio == true ? (local ?? post) : post)
    }

    func toggle(_ post: Post) {
        guard post.isAudio else { return }
        if currentPost?.stableID == post.stableID, currentPost?.mediaUrl == post.mediaUrl, error == nil {
            if !isLoading { isPlaying ? pause() : resume() }
            return
        }
        stop(deactivateSession: false)
        currentPost = post
        isLoading = true
        preparation = Task { [weak self] in
            do {
                let media = URL(string: post.mediaUrl)?.isFileURL == true
                    ? ResolvedMedia(mediaUrl: post.mediaUrl, type: post.type)
                    : try await QuicktickAPIClient().resolveMedia(post)
                guard !Task.isCancelled, let self else { return }
                self.start(post, address: media.mediaUrl)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isLoading = false
                self.error = error.localizedDescription
            }
        }
    }

    private func start(_ post: Post, address: String) {
        guard let url = URL(string: address), url.isFileURL || url.scheme == "https",
              !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else {
            isLoading = false; error = "Audio file is not accessible."; return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playback || session.mode != .default {
                try session.setCategory(.playback, mode: .default)
            }
            try session.setActive(true)
            installRemoteCommands()
            let player = AVPlayer(url: url)
            player.volume = volume
            player.automaticallyWaitsToMinimizeStalling = true
            self.player = player
            isLoading = false
            let generation = playbackGeneration
            statusObservation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let failed = item.status == .failed
                let message = item.error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard self?.playbackGeneration == generation else { return }
                    if failed {
                        self?.error = message ?? "Audio playback failed."
                        self?.pause()
                    }
                }
            }
            endObservation = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                object: player.currentItem, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.playbackGeneration == generation else { return }
                        self.pause()
                        self.seek(to: 0)
                    }
                }
            currentPost = post
            error = nil
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                       queue: .main) { [weak self] time in
                Task { @MainActor [weak self] in
                    guard let self, self.playbackGeneration == generation, let current = self.player else { return }
                    if time.seconds.isFinite { self.elapsed = max(0, time.seconds) }
                    let length = current.currentItem?.duration.seconds ?? 0
                    if length.isFinite && length > 0 { self.duration = length }
                    self.updateNowPlaying()
                }
            }
            resume()
        } catch {
            stop(clearError: false)
            currentPost = post
            self.error = error.localizedDescription
        }
    }

    func resume() { player?.play(); isPlaying = player != nil; updateNowPlaying() }
    func pause() { player?.pause(); isPlaying = false; updateNowPlaying() }
    func skip(_ seconds: Double) { seek(to: elapsed + seconds) }
    func seek(to seconds: Double) {
        guard let player, seconds.isFinite else { return }
        let target = max(0, duration > 0 ? min(duration, seconds) : seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        elapsed = target; updateNowPlaying()
    }
    func stop(clearError: Bool = true, deactivateSession: Bool = true) {
        let hadPlayer = player != nil
        playbackGeneration = UUID()
        preparation?.cancel(); preparation = nil; statusObservation = nil; isLoading = false
        if let endObservation { NotificationCenter.default.removeObserver(endObservation) }
        endObservation = nil
        if let observer, let player { player.removeTimeObserver(observer) }
        observer = nil
        player?.pause(); player = nil
        currentPost = nil; isPlaying = false; elapsed = 0; duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if clearError { error = nil }
        if deactivateSession, hadPlayer, (shouldDeactivateSession?() ?? true) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    private func installRemoteCommands() {
        guard !remoteInstalled else { return }
        remoteInstalled = true
        let remote = MPRemoteCommandCenter.shared()
        remote.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.resume() }; return .success
        }
        remote.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }; return .success
        }
        remote.skipForwardCommand.preferredIntervals = [15]
        remote.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.skip(15) }; return .success
        }
        remote.skipBackwardCommand.preferredIntervals = [15]
        remote.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.skip(-15) }; return .success
        }
    }
    private func updateNowPlaying() {
        guard let post = currentPost else { return }
        var metadata: [String: Any] = [
            MPMediaItemPropertyTitle: post.caption?.isEmpty == false ? (post.caption ?? "Audio") : "Audio · \(post.provider)",
            MPMediaItemPropertyArtist: post.creator ?? post.provider,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if duration > 0 { metadata[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = metadata
    }
}

struct AudioPostPlayButton: View {
    @ObservedObject var audio: BackgroundAudioPlayer
    let post: Post
    var manager: DownloadManager? = nil
    var labeled = false
    private var active: Bool { audio.currentPost?.stableID == post.stableID }
    private var playing: Bool { active && audio.isPlaying }
    private var loading: Bool { active && audio.isLoading }
    var body: some View {
        Button { audio.togglePreferred(post, downloads: manager) } label: {
            if labeled {
                Label(loading ? "Loading audio…" : playing ? "Pause audio" : "Play audio",
                      systemImage: playing ? "pause.fill" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                    .background(.black.opacity(0.82), in: Capsule())
            } else {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 50, height: 50)
                    .foregroundStyle(.white)
                    .background(AppTheme.accent, in: Circle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(active && audio.isPlaying ? "Pause audio" : "Play audio")
        .accessibilityIdentifier("audio-play-\(post.stableID)")
    }
}

/// An actual audio attachment is a native playback action, never a web link.
struct AudioAttachmentRow: View {
    @ObservedObject var audio: BackgroundAudioPlayer
    let post: Post
    let name: String
    var manager: DownloadManager? = nil

    private var active: Bool { audio.currentPost?.stableID == post.stableID && audio.isPlaying }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                audio.togglePreferred(post, downloads: manager)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "music.note")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).lineLimit(2)
                        Text("AUDIO").font(.caption).foregroundStyle(AppTheme.secondaryLabel)
                    }
                    Spacer()
                    Image(systemName: active ? "pause.fill" : "play.fill")
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(active ? "Pause audio: \(name)" : "Play audio: \(name)")
            .accessibilityIdentifier("attachment-audio-\(post.stableID)")
            if let manager {
                FeedDownloadControl(manager: manager, post: post)
                    .frame(width: 50)
            }
        }
    }
}

struct BackgroundAudioMiniPlayer: View {
    @ObservedObject var audio: BackgroundAudioPlayer
    @State private var volumeVisible = false
    var body: some View {
        if let post = audio.currentPost {
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(post.caption?.isEmpty == false ? (post.caption ?? "Audio") : "Audio")
                            .font(.caption.weight(.semibold)).lineLimit(1)
                        Text(post.creator ?? post.provider)
                            .font(.system(size: 10)).foregroundStyle(AppTheme.secondaryLabel).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Button { volumeVisible.toggle() } label: {
                        Image(systemName: audio.volume <= 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .foregroundStyle(volumeVisible ? AppTheme.accent : .white)
                    }
                    .accessibilityLabel("Audio volume")
                    Button { audio.skip(-15) } label: { Image(systemName: "gobackward.15") }
                        .accessibilityLabel("Back 15 seconds")
                    Button { audio.isPlaying ? audio.pause() : audio.resume() } label: {
                        Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill").frame(width: 35, height: 35)
                    }.accessibilityLabel(audio.isPlaying ? "Pause audio" : "Play audio")
                    Button { audio.stop() } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                        .accessibilityLabel("Close audio player")
                }
                .buttonStyle(.plain)
                if audio.isLoading { ProgressView("Loading audio…").font(.caption) }
                if let error = audio.error {
                    HStack {
                        Text(error).font(.caption).lineLimit(2)
                        Button("Retry") { audio.stop(); audio.toggle(post) }
                    }
                }
                if volumeVisible {
                    Slider(value: Binding(get: { Double(audio.volume) },
                                          set: { audio.volume = Float($0) }), in: 0...1)
                        .tint(AppTheme.accent)
                        .accessibilityLabel("Volume")
                }
                if audio.duration > 0 {
                    Slider(value: Binding(get: { audio.elapsed }, set: { audio.seek(to: $0) }),
                           in: 0...max(0.1, audio.duration))
                        .tint(AppTheme.accent).accessibilityLabel("Audio progress")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(AppTheme.navigationSurface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(AppTheme.border))
            .accessibilityIdentifier("background-audio-controls")
        }
    }
}

