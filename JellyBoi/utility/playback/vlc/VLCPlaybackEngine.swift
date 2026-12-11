//
//  VLCPlaybackEngine.swift
//  JellyBoi
//
//  libVLC-backed playback engine used by PlayerViewModel.
//

import Foundation
import Observation
import UIKit
import VLCKit
import LoggingKit

/// Owns a single `VLCMediaPlayer` instance and publishes the state the player UI needs.
///
/// VLCKit delivers delegate callbacks on libVLC's internal threads by default, so every
/// callback hops to the main actor before touching observable state.
@MainActor
@Observable
final class VLCPlaybackEngine: NSObject {

    // MARK: - Published State

    private(set) var state: VLCMediaPlayerState = .nothingSpecial
    private(set) var isPlaying: Bool = false
    private(set) var isBuffering: Bool = false
    private(set) var isSeekable: Bool = false
    private(set) var canPause: Bool = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var bufferedFraction: Double = 0
    private(set) var videoSize: CGSize = .zero
    private(set) var hasVideo: Bool = false
    private(set) var audioTracks: [VLCMediaPlayer.Track] = []
    private(set) var textTracks: [VLCMediaPlayer.Track] = []
    private(set) var selectedAudioTrackID: String?
    private(set) var selectedTextTrackIDs: Set<String> = []
    private(set) var lastErrorMessage: String?
    private(set) var volume: Float = 1.0

    /// The view libVLC renders into.
    let surfaceView = VLCSurfaceView()

    // MARK: - Callbacks

    @ObservationIgnored var onTimeUpdate: ((_ current: Double, _ duration: Double, _ isPaused: Bool) -> Void)?
    @ObservationIgnored var onStateChange: ((VLCMediaPlayerState) -> Void)?
    @ObservationIgnored var onFirstFrame: (() -> Void)?
    @ObservationIgnored var onEnded: (() -> Void)?
    @ObservationIgnored var onTracksChanged: (() -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    // MARK: - Private

    @ObservationIgnored private let player: VLCMediaPlayer
    @ObservationIgnored private var pendingStartTime: Double = 0
    @ObservationIgnored private var didFireFirstFrame = false
    @ObservationIgnored private var lastPublishedTime: Double = -1
    @ObservationIgnored private var lastTrackRefresh: Date = .distantPast
    @ObservationIgnored private var lastKnownTime: Double = 0
    @ObservationIgnored private var isTearingDown = false
    @ObservationIgnored private var isSurfaceAttached = false
    @ObservationIgnored private var pendingLoad: (url: URL, startAt: Double, options: [String: Any])?
    @ObservationIgnored private static var didConfigureLibrary = false

    override init() {
        player = VLCMediaPlayer()
        super.init()

        Self.configureLibraryIfNeeded()

        player.delegate = self
        player.videoFitMode = .smaller
        player.minimalTimePeriod = 500_000
        player.timeChangeUpdateInterval = 0.5
        player.audio?.volume = 100
        volume = 1.0

        surfaceView.backgroundColor = .black
        surfaceView.clipsToBounds = true
        surfaceView.onAttachedToWindow = { [weak self] view in
            self?.attachSurface(view)
        }
    }

    // MARK: - Loading

    func load(url: URL, startAt seconds: Double, options: [String: Any] = [:]) {
        guard isSurfaceAttached else {
            AppLogger.info("[VLC] Deferring load until the drawable is on screen: \(url.lastPathComponent)")
            pendingLoad = (url, seconds, options)
            resetForNewMedia()
            return
        }
        performLoad(url: url, startAt: seconds, options: options)
    }

    private func attachSurface(_ view: UIView) {
        guard !isSurfaceAttached else { return }
        isSurfaceAttached = true
        AppLogger.info("[VLC] Drawable attached to window")
        player.drawable = view

        if let pending = pendingLoad {
            pendingLoad = nil
            performLoad(url: pending.url, startAt: pending.startAt, options: pending.options)
        }
    }

    private func performLoad(url: URL, startAt seconds: Double, options: [String: Any]) {
        AppLogger.info("[VLC] Loading media: \(url.absoluteString) (start: \(String(format: "%.2f", seconds))s)")
        resetForNewMedia()

        guard let media = VLCMedia(url: url) else {
            AppLogger.error("[VLC] Could not create media for \(url.absoluteString)")
            return
        }
        var mergedOptions: [String: Any] = [
            "network-caching": 1500,
            "live-caching": 1500,
            "clock-jitter": 0,
            "clock-synchro": 0
        ]
        for (key, value) in options {
            mergedOptions[key] = value
        }
        media.addOptions(mergedOptions)

        pendingStartTime = max(0, seconds)
        player.media = media
        player.play()
    }

    func play() {
        guard player.media != nil else { return }
        player.play()
    }

    func pause() {
        guard player.canPause else { return }
        player.pause()
    }

    func togglePlayPause() {
        if player.isPlaying {
            pause()
        } else {
            play()
        }
    }

    func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        player.audio?.volume = Int32(clamped * 100)
    }

    func toggleMute() {
        setVolume(volume > 0 ? 0 : 1)
    }

    func stop() {
        player.stop()
        isPlaying = false
        isBuffering = false
    }

    func seek(to seconds: Double) {
        guard player.isSeekable else { return }
        let target = max(0, seconds)
        if duration > 0 {
            player.position = min(1, target / duration)
        } else {
            player.time = VLCTime(number: NSNumber(value: Int(target * 1000)))
        }
        currentTime = target
    }

    func seek(by delta: Double) {
        seek(to: currentTime + delta)
    }

    // MARK: - Tracks

    func refreshTracks() {
        let audio = player.audioTracks
        let text = player.textTracks
        let video = player.videoTracks

        audioTracks = audio
        textTracks = text
        hasVideo = !video.isEmpty
        if !video.isEmpty {
            videoSize = player.videoSize
        }

        selectedAudioTrackID = audio.first(where: { $0.isSelectedExclusively })?.trackId
            ?? audio.first(where: { $0.isSelected })?.trackId
        selectedTextTrackIDs = Set(text.filter { $0.isSelected }.map(\.trackId))

        onTracksChanged?()
    }

    func selectAudioTrack(_ track: VLCMediaPlayer.Track?) {
        guard let track, let index = audioTracks.firstIndex(where: { $0.trackId == track.trackId }) else {
            return
        }
        player.selectTrack(at: index, type: .audio)
        selectedAudioTrackID = track.trackId
    }

    func selectTextTrack(_ track: VLCMediaPlayer.Track?) {
        guard let track else {
            player.deselectAllTextTracks()
            selectedTextTrackIDs = []
            return
        }
        player.selectTextTracks([track])
        selectedTextTrackIDs = [track.trackId]
    }

    func deselectAllTextTracks() {
        player.deselectAllTextTracks()
        selectedTextTrackIDs = []
    }

    // MARK: - Teardown

    func teardown() {
        AppLogger.info("[VLC] Tearing down engine")
        isTearingDown = true
        isSurfaceAttached = false
        pendingLoad = nil
        player.delegate = nil
        player.pause()
        player.stop()
        player.drawable = nil
        player.media = nil
        surfaceView.removeFromSuperview()
        isPlaying = false
        isBuffering = false
        state = .stopped
    }

    // MARK: - Private Helpers

    private func resetForNewMedia() {
        state = .opening
        isPlaying = false
        isBuffering = true
        isSeekable = false
        canPause = false
        currentTime = 0
        duration = 0
        bufferedFraction = 0
        hasVideo = false
        videoSize = .zero
        audioTracks = []
        textTracks = []
        selectedAudioTrackID = nil
        selectedTextTrackIDs = []
        lastErrorMessage = nil
        didFireFirstFrame = false
        lastPublishedTime = -1
        lastKnownTime = 0
        isTearingDown = false
    }

    private func handleTimeChanged() {
        let seconds = Double(player.time.intValue) / 1000.0
        let mediaDuration = Double(player.media?.length.intValue ?? 0) / 1000.0
        if mediaDuration > 0 {
            duration = mediaDuration
        }
        guard seconds.isFinite, seconds >= 0 else { return }

        currentTime = seconds
        lastKnownTime = seconds
        isSeekable = player.isSeekable
        canPause = player.canPause

        if pendingStartTime > 1, duration > 0 {
            let target = min(pendingStartTime, max(0, duration - 1))
            pendingStartTime = 0
            seek(to: target)
            return
        }

        if abs(seconds - lastPublishedTime) >= 0.2 {
            lastPublishedTime = seconds
            onTimeUpdate?(seconds, duration, !player.isPlaying)
        }

        // Track lists populate asynchronously after playback starts.
        if Date().timeIntervalSince(lastTrackRefresh) >= 2 {
            lastTrackRefresh = Date()
            refreshTracks()
        }
    }

    private func handleState(_ newState: VLCMediaPlayerState) {
        state = newState
        isPlaying = (newState == .playing)
        isSeekable = player.isSeekable
        canPause = player.canPause

        switch newState {
        case .opening:
            isBuffering = true
        case .playing:
            isBuffering = false
            refreshTracks()
            fireFirstFrameIfNeeded()
        case .paused:
            isBuffering = false
        case .stopped, .stopping:
            isBuffering = false
            if !isTearingDown, duration > 1, lastKnownTime >= duration - 1.5 {
                AppLogger.info("[VLC] Media reached end at \(String(format: "%.1f", lastKnownTime))s / \(String(format: "%.1f", duration))s")
                onEnded?()
            }
        case .error:
            isBuffering = false
            lastErrorMessage = VLCLibrary.currentErrorMessage ?? "Playback failed."
            AppLogger.error("[VLC] Player error: \(lastErrorMessage ?? "unknown")")
            onError?(lastErrorMessage ?? "Playback failed.")
        case .nothingSpecial:
            break
        @unknown default:
            break
        }

        onStateChange?(newState)
    }

    private func fireFirstFrameIfNeeded() {
        guard !didFireFirstFrame else { return }
        didFireFirstFrame = true
        onFirstFrame?()
    }

    private static func configureLibraryIfNeeded() {
        guard !didConfigureLibrary else { return }
        didConfigureLibrary = true

        let library = VLCLibrary.shared()
        #if DEBUG
        let logger = VLCConsoleLogger()
        logger.level = .error
        library.loggers = [logger]
        #endif
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        library.setHumanReadableName("JellyBoi", withHTTPUserAgent: "JellyBoi/\(version)")
        AppLogger.info("[VLC] libVLC \(library.version) configured")
    }
}

// MARK: - VLCMediaPlayerDelegate

extension VLCPlaybackEngine: @preconcurrency VLCMediaPlayerDelegate {

    nonisolated func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        Task { @MainActor [weak self] in
            self?.handleState(newState)
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            self?.handleTimeChanged()
        }
    }

    nonisolated func mediaPlayerLengthChanged(_ length: Int64) {
        Task { @MainActor [weak self] in
            guard let self, length > 0 else { return }
            let seconds = Double(length) / 1000.0
            if seconds.isFinite, seconds > 0 {
                self.duration = seconds
            }
        }
    }

    nonisolated func mediaPlayerBufferingChanged(_ progress: Float) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.bufferedFraction = Double(progress)
            if progress < 1, self.state == .opening {
                self.isBuffering = true
            }
        }
    }

    nonisolated func mediaPlayerTrackSelected(
        _ trackType: VLCMedia.TrackType,
        trackId: String,
        trackName: String?
    ) {
        Task { @MainActor [weak self] in
            self?.refreshTracks()
        }
    }
}


/// UIView subclass that reports when it is attached to a window so libVLC's
/// drawable is created only after the surface has a real backing window.
final class VLCSurfaceView: UIView {
    var onAttachedToWindow: ((UIView) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onAttachedToWindow?(self)
        }
    }
}
