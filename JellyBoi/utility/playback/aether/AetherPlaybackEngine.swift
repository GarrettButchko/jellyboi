//
//  AetherPlaybackEngine.swift
//  JellyBoi
//
//  AetherEngine-backed playback used by PlayerViewModel.
//

import AetherEngine
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import LoggingKit
import Observation

/// The playback states the player chrome understands.
enum PlaybackStatus: Sendable, Equatable {
    case idle
    case opening
    case buffering
    case playing
    case paused
    case stopped
    case ended
    case error(String)
}

/// A selectable audio or subtitle stream.
struct PlaybackTrack: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String?
    let codec: String?
    let isSelected: Bool
    let isDefault: Bool
    let isForced: Bool

    var codecString: String? { codec }
}

/// Owns the app-wide `AetherEngine` and republishes the small playback surface
/// the player UI and telemetry consume.
@MainActor
@Observable
final class AetherPlaybackEngine {

    // MARK: - Published State

    private(set) var state: PlaybackStatus = .idle
    private(set) var isPlaying: Bool = false
    private(set) var isBuffering: Bool = false
    private(set) var isSeekable: Bool = false
    private(set) var canPause: Bool = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var bufferedFraction: Double = 0
    private(set) var videoSize: CGSize = .zero
    private(set) var videoAspectRatio: CGFloat? = nil
    private(set) var isZoomedToFill: Bool = false
    private(set) var hasVideo: Bool = false
    private(set) var audioTracks: [PlaybackTrack] = []
    private(set) var textTracks: [PlaybackTrack] = []
    private(set) var selectedAudioTrackID: String?
    private(set) var selectedTextTrackIDs: Set<String> = []
    private(set) var lastErrorMessage: String?
    /// Active bitmap and text cues, on the source timeline.
    private(set) var subtitleCues: [SubtitleCue] = []
    /// The picture's presentation size, used by the subtitle overlay.
    private(set) var presentationSize: CGSize = .zero
    /// Source-axis time that subtitle cues are stamped against.
    private(set) var sourceTime: Double = 0

    // MARK: - Callbacks

    @ObservationIgnored var onTimeUpdate: ((_ current: Double, _ duration: Double, _ isPaused: Bool) -> Void)?
    @ObservationIgnored var onStateChange: ((PlaybackStatus) -> Void)?
    @ObservationIgnored var onFirstFrame: (() -> Void)?
    @ObservationIgnored var onEnded: (() -> Void)?
    @ObservationIgnored var onTracksChanged: (() -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    // MARK: - AetherEngine

    /// AetherEngine is one engine per app. Every playback session reuses it.
    @ObservationIgnored let player: AetherEngine

    private static let sharedPlayer: AetherEngine = {
        do {
            return try AetherEngine()
        } catch {
            fatalError("AetherEngine could not be created: \(error)")
        }
    }()

    // MARK: - Private

    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var didFireFirstFrame = false
    @ObservationIgnored private var lastPublishedTime: Double = -1
    @ObservationIgnored private var lastTrackRefresh: Date = .distantPast
    @ObservationIgnored private var isTearingDown = false

    init() {
        player = Self.sharedPlayer
        player.videoGravity = .resizeAspect
        startObserving()
    }

    // MARK: - Loading

    func load(url: URL, startAt seconds: Double) {
        AppLogger.info("[AetherEngine] Loading media: \(url.absoluteString) (start: \(String(format: "%.2f", seconds))s)")
        resetForNewMedia()
        isTearingDown = false

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.player.load(url: url, startPosition: max(0, seconds))
            } catch is CancellationError {
                AppLogger.info("[AetherEngine] Load cancelled (a newer load replaced it)")
            } catch {
                let message = "Unable to start playback: \(error.localizedDescription)"
                self.lastErrorMessage = message
                self.state = .error(message)
                AppLogger.error("[AetherEngine] \(message)")
                self.onError?(message)
            }
        }
    }

    // MARK: - Transport

    func play() {
        player.play()
    }

    func pause() {
        player.pause()
    }

    func togglePlayPause() {
        player.togglePlayPause()
    }

    func stop() {
        player.stop()
        isPlaying = false
        isBuffering = false
        state = .idle
    }

    func seek(to seconds: Double) {
        let target = max(0, seconds)
        currentTime = target
        sourceTime = target
        Task { @MainActor [weak self] in
            await self?.player.seek(to: target)
        }
    }

    func seek(by delta: Double) {
        seek(to: currentTime + delta)
    }

    // MARK: - Video Fit

    func setZoomToFill(_ fill: Bool) {
        isZoomedToFill = fill
    }

    // MARK: - Tracks

    func refreshTracks() {
        audioTracks = Self.mapTracks(player.audioTracks, selected: player.activeAudioTrackIndex)
        textTracks = Self.mapTracks(player.subtitleTracks, selected: player.activeSubtitleTrackIndex)
        selectedAudioTrackID = player.activeAudioTrackIndex.map(String.init)
        selectedTextTrackIDs = player.activeSubtitleTrackIndex.map { [String($0)] } ?? []
        refreshGeometry()
        onTracksChanged?()
    }

    func selectAudioTrack(_ track: PlaybackTrack?) {
        guard let index = track.flatMap({ Int($0.id) }) else { return }
        player.selectAudioTrack(index: index)
        selectedAudioTrackID = track?.id
        refreshTracks()
    }

    func selectTextTrack(_ track: PlaybackTrack?) {
        if let track, let index = Int(track.id) {
            AppLogger.debug("[AetherEngine] Selecting subtitle \(index) codec=\(track.codec ?? "?")")
            player.selectSubtitleTrack(index: index)
            selectedTextTrackIDs = [track.id]
        } else {
            player.clearSubtitle()
            selectedTextTrackIDs = []
        }
        refreshTracks()
    }

    // MARK: - Teardown

    func teardown() {
        guard !isTearingDown else { return }
        isTearingDown = true
        AppLogger.info("[AetherEngine] Tearing down engine")
        player.stop()
        cancellables.removeAll()
        state = .stopped
        isPlaying = false
        isBuffering = false
        audioTracks = []
        textTracks = []
        selectedAudioTrackID = nil
        selectedTextTrackIDs = []
        subtitleCues = []
        lastErrorMessage = nil
    }

    // MARK: - Observation

    private func startObserving() {
        player.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] newState in
                self?.handle(Self.map(newState))
            }
            .store(in: &cancellables)

        player.clock.$currentTime
            .receive(on: RunLoop.main)
            .sink { [weak self] time in
                self?.handleTick(time)
            }
            .store(in: &cancellables)

        player.clock.$sourceTime
            .receive(on: RunLoop.main)
            .sink { [weak self] time in
                self?.sourceTime = time
            }
            .store(in: &cancellables)

        player.$duration
            .receive(on: RunLoop.main)
            .sink { [weak self] duration in
                self?.duration = duration
            }
            .store(in: &cancellables)

        player.$isBuffering
            .receive(on: RunLoop.main)
            .sink { [weak self] buffering in
                guard let self else { return }
                self.isBuffering = buffering
            }
            .store(in: &cancellables)

        player.$hasFirstFrameReadyForDisplay
            .receive(on: RunLoop.main)
            .sink { [weak self] ready in
                guard let self, ready else { return }
                self.fireFirstFrameIfNeeded()
            }
            .store(in: &cancellables)

        player.$subtitleCues
            .receive(on: RunLoop.main)
            .sink { [weak self] cues in
                self?.subtitleCues = cues
            }
            .store(in: &cancellables)

        player.$audioTracks
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshTracks()
            }
            .store(in: &cancellables)

        player.$subtitleTracks
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshTracks()
            }
            .store(in: &cancellables)

        player.$softwareDisplaySize
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshGeometry()
            }
            .store(in: &cancellables)
    }

    private func handle(_ newState: PlaybackStatus) {
        switch newState {
        case .idle:
            state = .idle
            isPlaying = false
        case .opening:
            state = .opening
            isPlaying = false
        case .playing:
            state = .playing
            isPlaying = true
            isBuffering = false
            refreshTracks()
        case .paused:
            state = .paused
            isPlaying = false
        case .buffering:
            state = .buffering
            isBuffering = true
        case .stopped:
            state = .stopped
            isPlaying = false
        case .ended:
            state = .ended
            isPlaying = false
            onEnded?()
        case .error(let message):
            state = .error(message)
            isPlaying = false
            lastErrorMessage = message
            AppLogger.error("[AetherEngine] Playback failed: \(message)")
            onError?(message)
        }
        onStateChange?(state)
    }

    private func handleTick(_ time: Double) {
        currentTime = time
        isSeekable = player.isSourceSeekable ?? false
        canPause = player.state == .playing || player.state == .paused
        bufferedFraction = duration > 0
            ? min(1, max(0, player.bufferedPosition / duration))
            : 0

        if abs(time - lastPublishedTime) >= 0.2 {
            lastPublishedTime = time
            onTimeUpdate?(time, duration, !isPlaying)
        }

        if Date().timeIntervalSince(lastTrackRefresh) >= 2 {
            lastTrackRefresh = Date()
            refreshTracks()
        }
    }

    private func fireFirstFrameIfNeeded() {
        guard !didFireFirstFrame else { return }
        didFireFirstFrame = true
        onFirstFrame?()
    }

    private func refreshGeometry() {
        let size: CGSize
        if let software = player.softwareDisplaySize, software.width > 0, software.height > 0 {
            size = software
        } else {
            let width = CGFloat(player.sourceVideoWidth) * player.sourceVideoPixelAspectRatio
            let height = CGFloat(player.sourceVideoHeight)
            size = CGSize(width: width, height: height)
        }
        guard size.width > 0, size.height > 0 else {
            videoSize = .zero
            presentationSize = .zero
            videoAspectRatio = nil
            hasVideo = false
            return
        }
        presentationSize = size
        videoSize = size
        videoAspectRatio = size.width / size.height
        hasVideo = true
    }

    private func resetForNewMedia() {
        state = .opening
        isPlaying = false
        isBuffering = true
        isSeekable = false
        canPause = false
        currentTime = 0
        sourceTime = 0
        duration = 0
        bufferedFraction = 0
        hasVideo = false
        videoSize = .zero
        presentationSize = .zero
        videoAspectRatio = nil
        isZoomedToFill = false
        audioTracks = []
        textTracks = []
        selectedAudioTrackID = nil
        selectedTextTrackIDs = []
        subtitleCues = []
        lastErrorMessage = nil
        didFireFirstFrame = false
        lastPublishedTime = -1
        lastTrackRefresh = .distantPast
        player.videoGravity = .resizeAspect
    }

    private static func map(_ state: PlaybackState) -> PlaybackStatus {
        switch state {
        case .idle: return .idle
        case .loading: return .opening
        case .playing: return .playing
        case .paused: return .paused
        case .seeking: return .buffering
        case .ended: return .ended
        case .error(let message): return .error(message)
        }
    }

    private static func mapTracks(_ infos: [TrackInfo], selected: Int?) -> [PlaybackTrack] {
        infos.map { info in
            PlaybackTrack(
                id: String(info.id),
                name: info.name,
                language: info.language,
                codec: info.codec,
                isSelected: info.id == selected,
                isDefault: info.isDefault,
                isForced: info.isForced
            )
        }
    }
}
