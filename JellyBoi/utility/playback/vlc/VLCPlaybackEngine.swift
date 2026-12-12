//
//  VLCPlaybackEngine.swift
//  JellyBoi
//
//  SwiftVLC-backed playback engine used by PlayerViewModel.
//

import AVFoundation
import CoreGraphics
import Foundation
import Observation
import SwiftVLC
import LoggingKit

/// Owns a single SwiftVLC `Player` and republishes the small slice of playback
/// state the player UI needs.
///
/// SwiftVLC already publishes its own `@Observable` state, but the app's view
/// model and telemetry are written against this engine's simple seconds-based
/// surface. Keeping that surface also keeps the rest of the player stack
/// independent of the libVLC binding.
@MainActor
@Observable
final class VLCPlaybackEngine {

    // MARK: - Published State

    private(set) var state: PlayerState = .idle
    private(set) var isPlaying: Bool = false
    private(set) var isBuffering: Bool = false
    private(set) var isSeekable: Bool = false
    private(set) var canPause: Bool = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var bufferedFraction: Double = 0
    private(set) var videoSize: CGSize = .zero
    private(set) var videoAspectRatio: CGFloat? = nil
    /// Fraction of the decoded height that libVLC's native sample-buffer output
    /// wrongly treats as a top crop. Zero when the picture is not cropped.
    private(set) var videoCropTopFraction: CGFloat = 0
    private(set) var isZoomedToFill: Bool = false
    private(set) var hasVideo: Bool = false
    private(set) var audioTracks: [Track] = []
    private(set) var textTracks: [Track] = []
    private(set) var selectedAudioTrackID: String?
    private(set) var selectedTextTrackIDs: Set<String> = []
    private(set) var lastErrorMessage: String?

    // MARK: - Callbacks

    @ObservationIgnored var onTimeUpdate: ((_ current: Double, _ duration: Double, _ isPaused: Bool) -> Void)?
    @ObservationIgnored var onStateChange: ((PlayerState) -> Void)?
    @ObservationIgnored var onFirstFrame: (() -> Void)?
    @ObservationIgnored var onEnded: (() -> Void)?
    @ObservationIgnored var onTracksChanged: (() -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    // MARK: - SwiftVLC

    /// The underlying SwiftVLC player. `VLCPlayerSurface` hosts its output.
    @ObservationIgnored let player: Player

    /// SwiftVLC's vmem-backed renderer. Its layer delivers the cropped visible
    /// picture, which keeps the movie's metadata crop intact.
    @ObservationIgnored let pipController: PiPController

    /// Source dimensions supplied by the Jellyfin media stream.
    ///
    /// libVLC reports the decoded, already-cropped size through
    /// ``videoSize``. The native sample-buffer output positions that cropped
    /// picture as if the crop offset were part of the picture, which shifts
    /// and stretches cropped movies. This hint lets the engine restore the
    /// real display aspect ratio.
    @ObservationIgnored var videoDisplayHint: VideoDisplayHint?

    // MARK: - Private

    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var healthTask: Task<Void, Never>?
    @ObservationIgnored private var terminalTask: Task<Void, Never>?
    @ObservationIgnored private var pendingStartTime: Double = 0
    @ObservationIgnored private var didFireFirstFrame = false
    @ObservationIgnored private var lastPublishedTime: Double = -1
    @ObservationIgnored private var lastTrackRefresh: Date = .distantPast
    @ObservationIgnored private var isTearingDown = false

    /// A single libVLC instance shared by every player this app creates.
    ///
    /// The app owns `AVAudioSession` activation, so the instance is created in
    /// application-managed mode. If the bundled libVLC is too old to support
    /// that mode, fall back to the shared library-managed instance rather than
    /// failing playback outright.
    private static let vlcInstance: VLCInstance = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        do {
            return try VLCInstance(
                applicationName: "JellyBoi",
                httpUserAgent: "JellyBoi/\(version)",
                appleAudioSessionPolicy: .applicationManaged
            )
        } catch {
            AppLogger.error("[SwiftVLC] Could not create an application-managed VLC instance: \(error). Falling back to the shared instance.")
            return VLCInstance.shared
        }
    }()

    // MARK: - Lifecycle

    init() {
        player = Player(instance: Self.vlcInstance)
        pipController = PiPController(player: player)
        player.aspectRatio = .default
        pipController.layer.videoGravity = .resizeAspect
        startObserving()
    }

    // MARK: - Loading

    func load(url: URL, startAt seconds: Double, options: [String: Any] = [:]) {
        AppLogger.info("[SwiftVLC] Loading media: \(url.absoluteString) (start: \(String(format: "%.2f", seconds))s)")
        resetForNewMedia()

        do {
            let media = try Media(url: url)
            var mergedOptions: [String: Any] = [
                "network-caching": 1500,
                "live-caching": 1500,
                "clock-jitter": 0,
                "clock-synchro": 0
            ]
            for (key, value) in options {
                mergedOptions[key] = value
            }
            for (key, value) in mergedOptions {
                media.addOption(":\(key)=\(value)")
            }

            player.load(media)
            pendingStartTime = max(0, seconds)
            player.aspectRatio = .default
            try player.play()
        } catch {
            let message = "Unable to start playback: \(error)"
            lastErrorMessage = message
            AppLogger.error("[SwiftVLC] \(message)")
            onError?(message)
        }
    }

    // MARK: - Transport

    func play() {
        guard player.currentMedia != nil else { return }
        do {
            try player.play()
        } catch {
            let message = "Unable to resume playback: \(error)"
            lastErrorMessage = message
            AppLogger.error("[SwiftVLC] \(message)")
            onError?(message)
        }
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
    }

    func seek(to seconds: Double) {
        guard player.isSeekable else { return }
        let target = max(0, seconds)
        do {
            try player.seek(to: .seconds(target))
            currentTime = target
        } catch {
            AppLogger.debug("[SwiftVLC] Seek to \(target)s was rejected: \(error)")
        }
    }

    func seek(by delta: Double) {
        seek(to: currentTime + delta)
    }

    // MARK: - Video Fit

    func setZoomToFill(_ fill: Bool) {
        isZoomedToFill = fill
        pipController.layer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    // MARK: - Tracks

    func refreshTracks() {
        player.refreshTracks()

        audioTracks = player.audioTracks
        textTracks = player.subtitleTracks
        selectedAudioTrackID = player.selectedAudioTrack?.id
        selectedTextTrackIDs = player.selectedSubtitleTrack.map { [$0.id] } ?? []
        updateVideoGeometry()
        onTracksChanged?()
    }

    func selectAudioTrack(_ track: Track?) {
        player.selectedAudioTrack = track
        selectedAudioTrackID = track?.id
    }

    func selectTextTrack(_ track: Track?) {
        player.selectedSubtitleTrack = track
        selectedTextTrackIDs = track.map { [$0.id] } ?? []
    }

    // MARK: - Teardown

    func teardown() {
        guard !isTearingDown else { return }
        isTearingDown = true
        AppLogger.info("[SwiftVLC] Tearing down engine")

        eventTask?.cancel()
        healthTask?.cancel()
        terminalTask?.cancel()
        eventTask = nil
        healthTask = nil
        terminalTask = nil

        player.stop()
        let player = self.player
        Task { await player.shutdown() }

        state = .stopped
        isPlaying = false
        isBuffering = false
        audioTracks = []
        textTracks = []
        selectedAudioTrackID = nil
        selectedTextTrackIDs = []
        lastErrorMessage = nil
    }

    // MARK: - Observation

    private func startObserving() {
        eventTask = Task { @MainActor [weak self, player] in
            for await event in player.events {
                guard let self, !self.isTearingDown else { break }
                self.handle(event)
            }
        }

        healthTask = Task { @MainActor [weak self, player] in
            for await event in player.playbackHealthEvents {
                guard let self, !self.isTearingDown else { break }
                if case .firstPresentedFrame = event.kind {
                    self.fireFirstFrameIfNeeded()
                }
            }
        }

        terminalTask = Task { @MainActor [weak self, player] in
            for await outcome in player.terminalOutcomes {
                guard let self, !self.isTearingDown else { break }
                self.handleTerminalOutcome(outcome)
            }
        }
    }

    private func handle(_ event: PlayerEvent) {
        switch event {
        case .stateChanged(let newState):
            handleState(newState)
        case .timeChanged(let time):
            handleTime(time)
        case .lengthChanged(let length):
            duration = seconds(from: length)
        case .seekableChanged(let seekable):
            isSeekable = seekable
        case .pausableChanged(let pausable):
            canPause = pausable
        case .tracksChanged:
            refreshTracks()
        case .voutChanged:
            updateVideoGeometry()
        case .bufferingProgress(let progress):
            bufferedFraction = Double(progress)
        case .mediaChanged:
            updateVideoGeometry()
        case .encounteredError:
            AppLogger.error("[SwiftVLC] Player reported an error")
        default:
            break
        }
    }

    private func handleState(_ newState: PlayerState) {
        state = newState
        isPlaying = newState == .playing
        isBuffering = newState == .opening || newState == .buffering
        isSeekable = player.isSeekable
        canPause = player.isPausable

        switch newState {
        case .playing:
            refreshTracks()
        default:
            break
        }

        onStateChange?(newState)
    }

    private func handleTime(_ time: Duration) {
        let seconds = seconds(from: time)
        currentTime = seconds
        bufferedFraction = Double(player.bufferFill)

        if pendingStartTime > 0, player.isSeekable, duration > 0 {
            let target = min(pendingStartTime, max(0, duration - 1))
            pendingStartTime = 0
            try? player.seek(to: .seconds(target))
        }

        if abs(seconds - lastPublishedTime) >= 0.2 {
            lastPublishedTime = seconds
            onTimeUpdate?(seconds, duration, !player.isPlaying)
        }

        if videoAspectRatio == nil {
            updateVideoGeometry()
        }

        if Date().timeIntervalSince(lastTrackRefresh) >= 2 {
            lastTrackRefresh = Date()
            refreshTracks()
        }
    }

    private func handleTerminalOutcome(_ outcome: PlaybackTerminalOutcome) {
        switch outcome.cause {
        case .naturalEnd:
            AppLogger.info("[SwiftVLC] Media reached the end")
            onEnded?()
        case .failure(let kind):
            let message = message(for: kind)
            lastErrorMessage = message
            AppLogger.error("[SwiftVLC] Playback failed: \(message)")
            onError?(message)
        case .requestedStop, .replacement, .cancellation, .unknownNativeStop:
            break
        }
    }

    private func fireFirstFrameIfNeeded() {
        guard !didFireFirstFrame else { return }
        didFireFirstFrame = true
        onFirstFrame?()
    }

    private func updateVideoGeometry() {
        let size = player.videoSize ?? .zero
        if size != videoSize {
            videoSize = size
        }
        hasVideo = player.hasVideoOutput || !player.videoTracks.isEmpty

        let aspect = displayAspect(for: size)
        if aspect != videoAspectRatio {
            videoAspectRatio = aspect
        }
        updateSubtitleCropFraction(for: size)
    }

    /// Tracks the fraction of the decoded height that libVLC's subpicture blend
    /// leaves uninitialized at the bottom of a cropped picture. The view paints
    /// that band black so image subtitles stay cropped with the movie.
    private func updateSubtitleCropFraction(for size: CGSize) {
        guard let hint = videoDisplayHint,
              size.width > 0, size.height > 0,
              Int(size.width.rounded()) <= hint.codedWidth,
              hint.codedHeight > Int(size.height.rounded()) + 1 else {
            if videoCropTopFraction != 0 {
                videoCropTopFraction = 0
            }
            return
        }
        let cropRows = CGFloat(hint.codedHeight - Int(size.height.rounded())) / 2
        let fraction = max(0, min(0.9, cropRows / size.height))
        if fraction != videoCropTopFraction {
            videoCropTopFraction = fraction
        }
    }

    /// The picture's on-screen aspect ratio.
    ///
    /// `size` is libVLC's decoded (visible) size in stored pixels. For
    /// anamorphic sources those pixels are not square, so the stream's display
    /// aspect ratio from Jellyfin is combined with the visible size.
    private func displayAspect(for size: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0 else { return nil }
        let storedAspect = size.width / size.height
        guard let hint = videoDisplayHint,
              hint.codedWidth > 0,
              hint.codedHeight > 0,
              Int(size.width.rounded()) <= hint.codedWidth,
              Int(size.height.rounded()) <= hint.codedHeight else {
            return storedAspect
        }
        let pixelAspect = hint.displayAspect
            * Double(hint.codedHeight)
            / Double(hint.codedWidth)
        guard pixelAspect.isFinite, pixelAspect > 0 else { return storedAspect }
        return CGFloat(Double(size.width) * pixelAspect / Double(size.height))
    }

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
        videoAspectRatio = nil
        videoCropTopFraction = 0
        isZoomedToFill = false
        player.aspectRatio = .default
        pipController.layer.videoGravity = .resizeAspect
        audioTracks = []
        textTracks = []
        selectedAudioTrackID = nil
        selectedTextTrackIDs = []
        lastErrorMessage = nil
        didFireFirstFrame = false
        lastPublishedTime = -1
        lastTrackRefresh = .distantPast
        pendingStartTime = 0
    }

    private func seconds(from duration: Duration) -> Double {
        Double(duration.milliseconds) / 1000.0
    }

    private func message(for failure: PlaybackFailureKind) -> String {
        switch failure {
        case .source:
            "The video source could not be reached."
        case .demux:
            "The video stream could not be read."
        case .decoder:
            "This video codec is not supported."
        case .renderer:
            "The video could not be rendered."
        case .output:
            "The audio or video output failed."
        case .unknown:
            "Playback failed."
        }
    }
}

/// Source geometry for a directly played video stream.
///
/// Jellyfin reports the coded frame dimensions and the coded frame's display
/// aspect ratio. libVLC reports the decoded, cropped size separately, so the
/// two combine into the visible picture's true shape.
struct VideoDisplayHint: Sendable, Equatable {
    let codedWidth: Int
    let codedHeight: Int
    /// Display aspect ratio of the coded frame (`width / height`).
    let displayAspect: Double
}
