//
//  PlaybackManager.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/22/26.
//

import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import VLCKit
import JellyfinAPI
import LoggingKit
import SDWebImage

// MARK: - PlaybackURL Helpers

nonisolated enum PlaybackURL {

    /// Turns a stream path into an absolute URL on `client`'s server.
    static func resolved(_ path: String, client: JellyfinClient) -> URL? {
        if let url = URL(string: path), url.scheme != nil {
            return url
        }
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: relative, relativeTo: client.configuration.url)?.absoluteURL
    }

    /// Forces the bitrate cap on `url` to `maxBitrate`, or returns `url` untouched when no cap was requested.
    static func applyingBitrateCap(_ maxBitrate: Int?, to url: String) -> String {
        guard let maxBitrate, var components = URLComponents(string: url) else { return url }

        let existing = components.queryItems ?? []
        var items = existing.filter { !isBitrateKey($0.name) }
        items.append(URLQueryItem(name: "VideoBitRate", value: String(maxBitrate)))
        items.append(URLQueryItem(name: "MaxStreamingBitrate", value: String(maxBitrate)))
        components.queryItems = items

        return components.string ?? url
    }

    /// Returns `url` with this client's access token as `ApiKey`, replacing any token already there.
    static func applyingAuthentication(_ url: URL, token: String?) -> URL {
        guard let token, !token.isEmpty,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }

        let existing = components.queryItems ?? []
        var items = existing.filter { !isAuthKey($0.name) }
        items.append(URLQueryItem(name: "ApiKey", value: token))
        components.queryItems = items

        return components.url ?? url
    }

    private static func isAuthKey(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "api_key" || lower == "apikey"
    }

    private static func isBitrateKey(_ name: String) -> Bool {
        let key = name.lowercased()
        return key == "videobitrate" || key == "maxstreamingbitrate"
    }

    /// Returns the first usable container token from a Jellyfin/FFmpeg list ("mov,mp4,m4a" -> "mov").
    static func containerToken(_ container: String?) -> String? {
        guard let container else { return nil }
        let token = container
            .split(separator: ",")
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let token, !token.isEmpty else { return nil }
        return token
    }
}

// MARK: - PlaybackErrorInfo

struct PlaybackErrorInfo: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var message: String
    var retryAction: (@Sendable () -> Void)?

    init(title: String = "Playback Error", message: String, retryAction: (@Sendable () -> Void)? = nil) {
        self.title = title
        self.message = message
        self.retryAction = retryAction
    }
}

// MARK: - PlayerViewModel

@MainActor
@Observable
final class PlayerViewModel: Identifiable {
    struct UpNextState: Sendable {
        var isVisible: Bool = false
        var secondsRemaining: Int = 30
        var progressFraction: Double = 0.0

        init(isVisible: Bool = false, secondsRemaining: Int = 30, progressFraction: Double = 0.0) {
            self.isVisible = isVisible
            self.secondsRemaining = secondsRemaining
            self.progressFraction = progressFraction
        }
    }

    let id = UUID()
    let engine = VLCPlaybackEngine()
    var itemID: String
    var playbackInfo: PlaybackInfoDto
    var areControlsVisible: Bool = true
    var playbackDiagnosticSummary: String = ""
    var upNextState: UpNextState = UpNextState()
    var nextItem: BaseItemDto? = nil
    var queue: [String] = []
    var queueIndex: Int? = nil
    var isSubtitlesOn: Bool = false
    var audioTracks: [VLCMediaPlayer.Track] = []
    var textTracks: [VLCMediaPlayer.Track] = []
    private(set) var playbackRequestedAt: Date
    private(set) var preparationDuration: TimeInterval?
    private(set) var apiDuration: TimeInterval?
    private(set) var isTranscode: Bool
    private(set) var playSessionID: String?
    private(set) var playMethod: String
    private(set) var container: String
    var firstFrameRendered: Bool = false
    var readyToPlayAt: Date? = nil
    var firstFrameRenderedAt: Date? = nil
    private(set) var isCleanedUp: Bool = false
    var isDismissed: Bool = false

    var currentItem: BaseItemDto? {
        library[itemID]
    }

    // MARK: Playback state (passthrough for the controls layer)

    var isPlaying: Bool { engine.isPlaying }
    var isBuffering: Bool { engine.isBuffering }
    var currentTime: Double { engine.currentTime }
    var duration: Double { engine.duration }
    var isSeekable: Bool { engine.isSeekable }

    @ObservationIgnored var reporter: PlaybackReporter

    @ObservationIgnored private let library: LibraryViewModel
    @ObservationIgnored private weak var playbackManager: PlaybackManager?
    @ObservationIgnored private let networkMonitor: NetworkMonitor
    @ObservationIgnored private let eventBus: MediaEventBus
    @ObservationIgnored let clientReference: JellyfinClient?

    @ObservationIgnored var ttfWaitingTimerTask: Task<Void, Never>? = nil
    @ObservationIgnored var lastLoggedBufferSecond: Int = -1
    @ObservationIgnored var lastNowPlayingUpdate: Date = .distantPast
    @ObservationIgnored var nowPlayingCommandTokens: [Any] = []
    @ObservationIgnored var isTearingDown: Bool = false

    init(
        itemID: String,
        playbackInfo: PlaybackInfoDto,
        queue: [String] = [],
        queueIndex: Int? = nil,
        playbackRequestedAt: Date = Date(),
        preparationDuration: TimeInterval? = nil,
        apiDuration: TimeInterval? = nil,
        isTranscode: Bool = false,
        playSessionID: String? = nil,
        playMethod: String = "",
        container: String = "",
        client: JellyfinClient? = nil,
        userID: String? = nil,
        resolvedPlayMethod: PlayMethod = .directStream,
        resolvedMediaSourceID: String? = nil,
        initialPositionTicks: Int = 0,
        initialDurationTicks: Int = 0,
        isEpisode: Bool = false,
        library: LibraryViewModel,
        playbackManager: PlaybackManager,
        networkMonitor: NetworkMonitor,
        eventBus: MediaEventBus
    ) {
        self.itemID = itemID
        self.playbackInfo = playbackInfo
        self.queue = queue
        self.queueIndex = queueIndex
        self.playbackRequestedAt = playbackRequestedAt
        self.preparationDuration = preparationDuration
        self.apiDuration = apiDuration
        self.isTranscode = isTranscode
        self.playSessionID = playSessionID
        self.playMethod = playMethod
        self.container = container
        self.library = library
        self.playbackManager = playbackManager
        self.networkMonitor = networkMonitor
        self.eventBus = eventBus
        self.clientReference = client
        self.reporter = PlaybackReporter(
            client: client,
            userID: userID,
            itemID: itemID,
            mediaSourceID: resolvedMediaSourceID ?? playbackInfo.mediaSourceID,
            playSessionID: playSessionID,
            playMethod: resolvedPlayMethod,
            initialPositionTicks: initialPositionTicks,
            initialDurationTicks: initialDurationTicks,
            audioStreamIndex: playbackInfo.audioStreamIndex,
            subtitleStreamIndex: playbackInfo.subtitleStreamIndex,
            queue: queue,
            isEpisode: isEpisode,
            networkMonitor: networkMonitor,
            eventBus: eventBus,
            onRefreshNextUp: { [weak library] in
                await library?.refreshNextUp()
            }
        )
        AppLogger.debug("PlayerViewModel initialized for itemID: '\(itemID)', queue count: \(queue.count)")
        wireEngine()
        resolveNextItem()
        startTTFWaitingTimer()
    }

    // MARK: - Playback Lifecycle

    func beginPlayback(url: URL, startAtSeconds: Double) {
        isTearingDown = false
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        configureNowPlaying()
        Task {
            await AVAudioSession.sharedInstance().activateAsynchronously()
        }
        engine.load(url: url, startAt: startAtSeconds)
    }

    func startPlaybackIfNeeded() async {
        AppLogger.debug("startPlaybackIfNeeded invoked for itemID: '\(itemID)'")
        await AVAudioSession.sharedInstance().activateAsynchronously()
        engine.play()
    }

    func togglePlayPause() {
        engine.togglePlayPause()
    }

    func seek(to seconds: Double) {
        engine.seek(to: seconds)
        reporter.handleUserSeek(
            positionSeconds: seconds,
            durationSeconds: engine.duration,
            isPaused: !engine.isPlaying
        )
        refreshUpNextOverlayFromCurrentTime()
    }

    func seek(by delta: Double) {
        seek(to: engine.currentTime + delta)
    }

    private var resolvedQueueIndex: Int? {
        if let queueIndex, queue.indices.contains(queueIndex), queue[queueIndex] == itemID {
            return queueIndex
        }
        return queue.firstIndex(of: itemID)
    }

    func resolveNextItem() {
        guard !queue.isEmpty, let currentIndex = resolvedQueueIndex, currentIndex + 1 < queue.count else {
            self.nextItem = nil
            AppLogger.debug("No next item in queue for itemID: '\(itemID)'")
            return
        }
        let nextID = queue[currentIndex + 1]
        self.nextItem = library[nextID]
        AppLogger.debug("Resolved next item in queue: '\(self.nextItem?.name ?? nextID)' (\(nextID))")
    }

    // MARK: - Tracks

    func loadLegibleOptions() {
        refreshTrackLists()
    }

    func refreshTrackLists() {
        audioTracks = engine.audioTracks
        textTracks = engine.textTracks
        isSubtitlesOn = !engine.selectedTextTrackIDs.isEmpty
    }

    func selectSubtitleOption(_ track: VLCMediaPlayer.Track?) {
        engine.selectTextTrack(track)
        isSubtitlesOn = (track != nil)
    }

    func selectAudioTrack(_ track: VLCMediaPlayer.Track?) {
        engine.selectAudioTrack(track)
    }

    // MARK: - Queue

    func playNextItem() async {
        guard !queue.isEmpty, let currentIndex = resolvedQueueIndex, currentIndex + 1 < queue.count else {
            AppLogger.warning("playNextItem called but queue has no subsequent item for itemID: '\(itemID)'")
            return
        }
        let nextIndex = currentIndex + 1
        let nextID = queue[nextIndex]
        AppLogger.info("Advancing playback to next queued item: '\(nextID)' (index \(nextIndex))")
        playbackManager?.play(
            itemID: nextID,
            playbackInfo: PlaybackInfoDto(),
            fromBeginning: true,
            queue: queue,
            queueIndex: nextIndex
        )
    }

    func dismissUpNextOverlay() {
        AppLogger.debug("Dismissed up-next overlay for itemID: '\(itemID)'")
        isDismissed = true
        withAnimation(.easeInOut(duration: 0.25)) {
            upNextState.isVisible = false
        }
    }

    // MARK: - Transitions

    /// Stops reporting and pauses the shared engine while the next item is resolved.
    func prepareForItemTransition() {
        AppLogger.info("Preparing PlayerViewModel for item transition from '\(itemID)'")
        cancelTTFWaitingTimer()
        reporter.stop()
        logAccessSummaryIfAvailable()
        engine.pause()
        upNextState = UpNextState()
    }

    /// Reconfigures this view model for a new item loaded into the existing engine.
    func transitionToItem(
        itemID: String,
        playbackInfo: PlaybackInfoDto,
        queue: [String],
        queueIndex: Int? = nil,
        playbackRequestedAt: Date,
        preparationDuration: TimeInterval?,
        apiDuration: TimeInterval?,
        isTranscode: Bool,
        playSessionID: String?,
        playMethod: String,
        container: String,
        diagnosticSummary: String,
        client: JellyfinClient?,
        userID: String?,
        resolvedPlayMethod: PlayMethod,
        resolvedMediaSourceID: String?,
        initialPositionTicks: Int,
        initialDurationTicks: Int,
        isEpisode: Bool
    ) {
        cancelTTFWaitingTimer()
        clearNowPlaying()

        self.itemID = itemID
        self.playbackInfo = playbackInfo
        self.queue = queue
        self.queueIndex = queueIndex
        self.playbackRequestedAt = playbackRequestedAt
        self.preparationDuration = preparationDuration
        self.apiDuration = apiDuration
        self.isTranscode = isTranscode
        self.playSessionID = playSessionID
        self.playMethod = playMethod
        self.container = container
        self.playbackDiagnosticSummary = diagnosticSummary

        self.upNextState = UpNextState()
        self.areControlsVisible = true
        self.isDismissed = false
        self.isCleanedUp = false
        self.isTearingDown = false
        self.firstFrameRendered = false
        self.readyToPlayAt = nil
        self.firstFrameRenderedAt = nil
        self.lastLoggedBufferSecond = -1
        self.audioTracks = []
        self.textTracks = []
        self.isSubtitlesOn = false

        self.reporter = PlaybackReporter(
            client: client,
            userID: userID,
            itemID: itemID,
            mediaSourceID: resolvedMediaSourceID ?? playbackInfo.mediaSourceID,
            playSessionID: playSessionID,
            playMethod: resolvedPlayMethod,
            initialPositionTicks: initialPositionTicks,
            initialDurationTicks: initialDurationTicks,
            audioStreamIndex: playbackInfo.audioStreamIndex,
            subtitleStreamIndex: playbackInfo.subtitleStreamIndex,
            queue: queue,
            isEpisode: isEpisode,
            networkMonitor: networkMonitor,
            eventBus: eventBus,
            onRefreshNextUp: { [weak library] in
                await library?.refreshNextUp()
            }
        )

        resolveNextItem()
        startTTFWaitingTimer()
    }

    func cleanup() {
        guard !isCleanedUp else { return }
        isCleanedUp = true
        isTearingDown = true
        AppLogger.info("Cleaning up PlayerViewModel for itemID: '\(itemID)'")
        cancelTTFWaitingTimer(logIfUnrendered: true)

        reporter.stop()
        logAccessSummaryIfAvailable()
        clearNowPlaying()

        Task {
            await AVAudioSession.sharedInstance().deactivateAsynchronously()
        }

        engine.teardown()
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    func setPlaybackError(_ message: String) {
        playbackManager?.currentError = PlaybackErrorInfo(
            title: "Playback Error",
            message: message
        )
        // Dismiss the player so the root-level error alert is visible.
        playbackManager?.stop()
    }
}

// MARK: - PlaybackManager

@MainActor
@Observable
final class PlaybackManager {
    // MARK: - State

    var isPreparing: Bool = false
    var loadingMessage: String = "Preparing Playback..."
    var currentError: PlaybackErrorInfo? = nil
    var activePlayerViewModel: PlayerViewModel? = nil

    weak var client: JellyfinClient?
    var userID: String?

    @ObservationIgnored private let library: LibraryViewModel
    @ObservationIgnored private let downloadManager: DownloadManager
    @ObservationIgnored private let networkMonitor: NetworkMonitor
    @ObservationIgnored private let eventBus: MediaEventBus
    private var preparationTask: Task<Void, Never>?

    init(
        library: LibraryViewModel,
        downloadManager: DownloadManager,
        networkMonitor: NetworkMonitor,
        eventBus: MediaEventBus
    ) {
        self.library = library
        self.downloadManager = downloadManager
        self.networkMonitor = networkMonitor
        self.eventBus = eventBus
        AppLogger.debug("PlaybackManager initialized")
    }

    // MARK: - Stream URL Construction

    /// Builds a direct static stream URL for an item.
    /// Returns the local file URL if the media is downloaded locally, or the direct static Jellyfin stream URL.
    public func directPlayURL(itemID: String, container: String? = nil, mediaSourceID: String? = nil) -> URL? {
        if let localURL = downloadManager.localFileURL(for: itemID) {
            AppLogger.debug("directPlayURL resolved to local file for item '\(itemID)': \(localURL.path)")
            return localURL
        }

        guard let client else {
            AppLogger.warning("Cannot construct directPlayURL for item '\(itemID)': Jellyfin client is nil")
            return nil
        }

        guard var components = URLComponents(url: client.configuration.url, resolvingAgainstBaseURL: false) else {
            AppLogger.error("Failed to construct URL components from client URL: \(client.configuration.url)")
            return nil
        }

        var path = components.path
        if !path.hasSuffix("/") { path += "/" }
        if let container = PlaybackURL.containerToken(container) {
            path += "Videos/\(itemID)/stream.\(container)"
        } else {
            path += "Videos/\(itemID)/stream"
        }
        components.path = path

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "static", value: "true")
        ]

        if let sourceID = mediaSourceID {
            queryItems.append(URLQueryItem(name: "MediaSourceId", value: sourceID))
        }

        if !client.configuration.deviceID.isEmpty {
            queryItems.append(URLQueryItem(name: "DeviceId", value: client.configuration.deviceID))
        }

        if let token = client.configuration.accessToken, !token.isEmpty {
            queryItems.append(URLQueryItem(name: "ApiKey", value: token))
        }

        components.queryItems = queryItems
        let result = components.url
        AppLogger.debug("Constructed direct play URL: \(result?.absoluteString ?? "nil")")
        return result
    }

    /// Builds a transcoding / remuxing (non-direct play HLS) URL for an item.
    public func transcodingURL(
        itemID: String,
        playbackInfo: PlaybackInfoDto = PlaybackInfoDto(),
        startTimeTicks: Int? = nil,
        playSessionID: String? = nil
    ) -> URL? {
        guard let client else {
            AppLogger.warning("Cannot construct transcodingURL for item '\(itemID)': Jellyfin client is nil")
            return nil
        }

        let sourceID = playbackInfo.mediaSourceID ?? itemID
        let playSessionID = playSessionID ?? UUID().uuidString

        guard var components = URLComponents(url: client.configuration.url, resolvingAgainstBaseURL: false) else {
            AppLogger.error("Failed to construct URL components for transcoding URL from client URL: \(client.configuration.url)")
            return nil
        }

        var path = components.path
        if !path.hasSuffix("/") { path += "/" }
        path += "Videos/\(itemID)/master.m3u8"
        components.path = path

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "MediaSourceId", value: sourceID),
            URLQueryItem(name: "PlaySessionId", value: playSessionID),
            URLQueryItem(name: "VideoCodec", value: "h264,hevc"),
            URLQueryItem(name: "AudioCodec", value: "aac,mp3,ac3,eac3"),
            URLQueryItem(name: "TranscodingMaxAudioChannels", value: "6"),
            URLQueryItem(name: "SegmentContainer", value: "mp4"),
            URLQueryItem(name: "MinSegments", value: "1"),
            URLQueryItem(name: "BreakOnNonKeyFrames", value: "True")
        ]

        if !client.configuration.deviceID.isEmpty {
            queryItems.append(URLQueryItem(name: "DeviceId", value: client.configuration.deviceID))
        }

        if let ticks = startTimeTicks ?? playbackInfo.startTimeTicks, ticks > 0 {
            queryItems.append(URLQueryItem(name: "StartTimeTicks", value: String(ticks)))
        }

        if let audioIndex = playbackInfo.audioStreamIndex {
            queryItems.append(URLQueryItem(name: "AudioStreamIndex", value: String(audioIndex)))
        }

        if let subtitleIndex = playbackInfo.subtitleStreamIndex, subtitleIndex >= 0 {
            queryItems.append(URLQueryItem(name: "SubtitleStreamIndex", value: String(subtitleIndex)))
        }

        if let maxBitrate = playbackInfo.maxStreamingBitrate, maxBitrate > 0 {
            queryItems.append(URLQueryItem(name: "VideoBitRate", value: String(maxBitrate)))
            queryItems.append(URLQueryItem(name: "MaxStreamingBitrate", value: String(maxBitrate)))
        }

        if let token = client.configuration.accessToken, !token.isEmpty {
            queryItems.append(URLQueryItem(name: "ApiKey", value: token))
        }

        components.queryItems = queryItems
        let result = components.url
        AppLogger.debug("Constructed transcoding URL: \(result?.absoluteString ?? "nil") (sourceID: \(sourceID), sessionID: \(playSessionID))")
        return result
    }

    /// Codecs that libVLC decodes in software on Apple platforms. The sample-buffer
    /// video output mishandles their frame-crop offset, so they are transcoded instead.
    private static let softwareDecodedVideoCodecs: Set<String> = [
        "vc1", "mpeg2video", "mpeg4", "msmpeg4v3", "wmv3", "theora", "vp8", "vp9"
    ]

    private func requiresSoftwareVideoDecoding(itemID: String) -> Bool {
        guard let item = library[itemID] else { return false }
        let videoStreams = (item.mediaSources ?? []).flatMap { $0.mediaStreams ?? [] }
        guard let codec = videoStreams.first(where: { $0.type == .video })?.codec?.lowercased() else {
            return false
        }
        return Self.softwareDecodedVideoCodecs.contains(codec)
    }

    /// Resolves the stream URL (direct play vs non-direct play/transcoding) based on options and local media availability.
    public func streamURL(
        itemID: String,
        playbackInfo: PlaybackInfoDto = PlaybackInfoDto(),
        startTimeTicks: Int? = nil,
        playSessionID: String? = nil
    ) -> URL? {
        // If downloaded locally, always use the local file URL (direct play)
        if let localURL = downloadManager.localFileURL(for: itemID) {
            AppLogger.debug("streamURL resolved to local file for item '\(itemID)': \(localURL.path)")
            return localURL
        }

        // Check if transcoding is explicitly requested or required (bitrate cap, non-compatible subtitle, or disabled direct play)
        let hasBitrateCap = (playbackInfo.maxStreamingBitrate != nil && playbackInfo.maxStreamingBitrate! > 0)
        let forcesTranscoding = playbackInfo.enableTranscoding == true && playbackInfo.enableDirectPlay == false
        let item = library[itemID]

        if hasBitrateCap || forcesTranscoding {
            AppLogger.debug("streamURL resolving via transcoding URL for item '\(itemID)' (bitrateCap: \(hasBitrateCap), forcesTranscoding: \(forcesTranscoding))")
            return transcodingURL(itemID: itemID, playbackInfo: playbackInfo, startTimeTicks: startTimeTicks, playSessionID: playSessionID)
        } else {
            AppLogger.debug("streamURL resolving via direct play for item '\(itemID)'")
            return directPlayURL(itemID: itemID, container: item?.container, mediaSourceID: playbackInfo.mediaSourceID)
                ?? transcodingURL(itemID: itemID, playbackInfo: playbackInfo, startTimeTicks: startTimeTicks, playSessionID: playSessionID)
        }
    }

    // MARK: - Playback Engine Lifecycle

    /// Plays the requested item by presenting the player UI on demand.
    func play(
        itemID: String,
        playbackInfo: PlaybackInfoDto = PlaybackInfoDto(),
        fromBeginning: Bool = false,
        queue: [String]? = nil,
        queueIndex: Int? = nil
    ) {
        let preparationStartedAt = Date()
        AppLogger.info("Play invoked for itemID: '\(itemID)', fromBeginning: \(fromBeginning), queue count: \(queue?.count ?? 0) (Playback TTF timer started)")

        preparationTask?.cancel()
        preparationTask = nil
        activePlayerViewModel?.prepareForItemTransition()

        let resumeTicks: Int? = fromBeginning ? 0 : {
            let ticks = library[itemID]?.resumePlaybackTicks ?? 0
            return ticks > 0 ? ticks : nil
        }()
        let resumeSeconds = resumeTicks.map { BaseItemDto.seconds(fromTicks: $0) } ?? 0
        let resolvedQueue = queue ?? []

        if let resumeTicks, resumeTicks > 0 {
            AppLogger.info("Resuming item '\(itemID)' at \(String(format: "%.2f", resumeSeconds))s (\(resumeTicks) ticks)")
        } else {
            AppLogger.info("Starting item '\(itemID)' from beginning")
        }

        // 1. Instant local download playback (libVLC reads the original container).
        if let localURL = downloadManager.localFileURL(for: itemID) {
            AppLogger.info("Item '\(itemID)' is available locally at '\(localURL.path)'. Initiating local playback.")
            isPreparing = false

            let item = library[itemID]
            let containerName = localURL.pathExtension.uppercased()
            let durationTicks = item?.runTimeTicks.map { Int($0) } ?? 0
            let diagnostic = "Direct Play (Local) • \(containerName.isEmpty ? "FILE" : containerName)"

            startEnginePlayback(
                url: localURL,
                startAtSeconds: resumeSeconds,
                itemID: itemID,
                playbackInfo: playbackInfo,
                queue: resolvedQueue,
                queueIndex: queueIndex,
                playbackRequestedAt: preparationStartedAt,
                preparationDuration: 0,
                apiDuration: 0,
                isTranscode: false,
                playSessionID: nil,
                playMethod: diagnostic,
                container: containerName.isEmpty ? "FILE" : containerName,
                diagnosticSummary: diagnostic,
                resolvedPlayMethod: .directPlay,
                resolvedMediaSourceID: playbackInfo.mediaSourceID,
                initialPositionTicks: resumeTicks ?? 0,
                initialDurationTicks: durationTicks,
                isEpisode: item?.type == .episode
            )
            return
        }

        // 2. Remote playback with Jellyfin negotiation.
        isPreparing = true
        loadingMessage = "Preparing Playback..."

        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }

            guard let client = self.client else {
                AppLogger.error("Cannot start playback for item '\(itemID)': Jellyfin client is nil")
                self.isPreparing = false
                if self.activePlayerViewModel != nil {
                    self.stop()
                }
                self.currentError = PlaybackErrorInfo(
                    title: "Playback Error",
                    message: "No server connection available for playback."
                )
                return
            }

            let effectiveUserID = playbackInfo.userID ?? self.userID
            AppLogger.info("Negotiating stream resolution with Jellyfin (POST /Items/\(itemID)/PlaybackInfo, libVLC profile)")
            let negotiationStartedAt = Date()

            var negotiatedURL: URL?
            var playSessionID: String?
            var diagnosticSummary = ""
            var resolvedContainer = "unknown"
            var resolvedPlayMethod: PlayMethod = .directStream
            var resolvedMediaSourceID = playbackInfo.mediaSourceID

            var requestDto = playbackInfo
            requestDto.deviceProfile = JellyfinDeviceProfile.vlc
            requestDto.userID = effectiveUserID
            requestDto.startTimeTicks = resumeTicks
            requestDto.allowAudioStreamCopy = true
            requestDto.allowVideoStreamCopy = (playbackInfo.maxStreamingBitrate == nil)
            requestDto.enableDirectPlay = playbackInfo.enableDirectPlay ?? (playbackInfo.maxStreamingBitrate == nil)
            requestDto.enableDirectStream = playbackInfo.enableDirectStream ?? (playbackInfo.maxStreamingBitrate == nil)
            requestDto.enableTranscoding = playbackInfo.enableTranscoding ?? true

            // VLCKit's sample-buffer video output drops the frame-crop offset when it
            // converts software-decoded frames to CoreVideo buffers, so cropped legacy
            // codecs render shifted down. Ask Jellyfin to transcode those codecs to
            // H.264/HEVC, which decode through VideoToolbox and keep the crop intact.
            if requiresSoftwareVideoDecoding(itemID: itemID) {
                requestDto.enableDirectPlay = false
                requestDto.enableDirectStream = false
                requestDto.enableTranscoding = true
                requestDto.allowVideoStreamCopy = false
                requestDto.allowAudioStreamCopy = false
                AppLogger.info("Forcing transcode for software-decoded video (VLCKit crop workaround): item=\(itemID)")
            }

            let queryParams = Paths.GetPostedPlaybackInfoParameters(
                userID: effectiveUserID,
                maxStreamingBitrate: playbackInfo.maxStreamingBitrate,
                startTimeTicks: resumeTicks,
                audioStreamIndex: playbackInfo.audioStreamIndex,
                subtitleStreamIndex: playbackInfo.subtitleStreamIndex,
                mediaSourceID: playbackInfo.mediaSourceID,
                enableDirectPlay: requestDto.enableDirectPlay,
                enableDirectStream: requestDto.enableDirectStream,
                enableTranscoding: requestDto.enableTranscoding,
                allowVideoStreamCopy: requestDto.allowVideoStreamCopy,
                allowAudioStreamCopy: requestDto.allowAudioStreamCopy
            )

            do {
                let response = try await client.fetchPostedPlaybackInfo(
                    itemID: itemID,
                    playbackDto: requestDto,
                    parameters: queryParams
                )

                guard !Task.isCancelled else {
                    AppLogger.info("Playback preparation cancelled after receiving server PlaybackInfo")
                    self.isPreparing = false
                    return
                }

                let negotiationElapsed = String(format: "%.2f", Date().timeIntervalSince(negotiationStartedAt))
                playSessionID = response.playSessionID
                let sources = response.mediaSources ?? []
                AppLogger.info("Server PlaybackInfo response received in \(negotiationElapsed)s: playSessionID=\(playSessionID ?? "nil"), mediaSources=\(sources.count)")

                let selectedSource = sources.first(where: { $0.id == playbackInfo.mediaSourceID }) ?? sources.first
                if let source = selectedSource {
                    resolvedMediaSourceID = source.id ?? playbackInfo.mediaSourceID
                    let container = source.container?.lowercased() ?? "unknown"
                    resolvedContainer = container
                    let videoCodec = (source.mediaStreams ?? [])
                        .first(where: { $0.type == .video })?
                        .codec?
                        .lowercased()
                    let needsSoftwareDecodeWorkaround = videoCodec.map { Self.softwareDecodedVideoCodecs.contains($0) } ?? false

                    if let transURL = source.transcodingURL, !transURL.isEmpty {
                        // Server decided transcoding/remuxing is required.
                        let cappedURL = PlaybackURL.applyingBitrateCap(playbackInfo.maxStreamingBitrate, to: transURL)
                        if let resolved = PlaybackURL.resolved(cappedURL, client: client) {
                            negotiatedURL = PlaybackURL.applyingAuthentication(resolved, token: client.configuration.accessToken)
                            let hasCap = (playbackInfo.maxStreamingBitrate ?? 0) > 0
                            resolvedPlayMethod = hasCap ? .transcode : .directStream
                            let method = hasCap ? "Transcode" : "Direct Stream"
                            diagnosticSummary = "\(method) • \(container.uppercased())"
                            AppLogger.info("Using server-provided media URL (\(method)): \(negotiatedURL?.absoluteString ?? "nil")")
                        }
                    } else if !needsSoftwareDecodeWorkaround,
                              playbackInfo.maxStreamingBitrate == nil,
                              let directURL = client.directVideoStreamURL(
                                itemID: itemID,
                                container: PlaybackURL.containerToken(source.container),
                                sessionID: playSessionID,
                                mediaSourceID: source.id
                              ) {
                        // libVLC opens the original file directly.
                        negotiatedURL = PlaybackURL.applyingAuthentication(directURL, token: client.configuration.accessToken)
                        resolvedPlayMethod = .directPlay
                        diagnosticSummary = "Direct Play • \(container.uppercased())"
                        AppLogger.info("Direct play authorized for container '\(container)': \(negotiatedURL?.absoluteString ?? "nil")")
                    } else {
                        // Bitrate cap or unsupported delivery: request HLS.
                        if needsSoftwareDecodeWorkaround {
                            AppLogger.info("Skipping direct play for software-decoded codec '\(videoCodec ?? "unknown")'; requesting HLS transcode")
                        }
                        let effectiveSessionID = playSessionID ?? UUID().uuidString
                        playSessionID = effectiveSessionID
                        var transcodeInfo = playbackInfo
                        if needsSoftwareDecodeWorkaround, transcodeInfo.maxStreamingBitrate == nil {
                            // The server defaults to a very low HLS bitrate when none is
                            // specified; keep the forced transcode close to source quality.
                            transcodeInfo.maxStreamingBitrate = 20_000_000
                        }
                        if let hlsURL = self.transcodingURL(
                            itemID: itemID,
                            playbackInfo: transcodeInfo,
                            startTimeTicks: resumeTicks,
                            playSessionID: effectiveSessionID
                        ) {
                            negotiatedURL = hlsURL
                            resolvedPlayMethod = .transcode
                            diagnosticSummary = "Transcode • \(container.uppercased())"
                            AppLogger.info("Generated client HLS transcoding URL: \(hlsURL.absoluteString)")
                        }
                    }
                } else {
                    AppLogger.warning("No media sources returned by server; falling back to client stream URL")
                    let effectiveSessionID = playSessionID ?? UUID().uuidString
                    playSessionID = effectiveSessionID
                    let fallbackURL = self.streamURL(
                        itemID: itemID,
                        playbackInfo: playbackInfo,
                        startTimeTicks: resumeTicks,
                        playSessionID: effectiveSessionID
                    )
                    negotiatedURL = fallbackURL
                    resolvedPlayMethod = (fallbackURL?.path.contains("master.m3u8") == true) ? .transcode : .directPlay
                    diagnosticSummary = "Stream"
                }
            } catch is CancellationError {
                AppLogger.info("Playback preparation cancelled during network negotiation for item '\(itemID)'")
                self.isPreparing = false
                return
            } catch {
                if Task.isCancelled {
                    AppLogger.info("Playback preparation task was cancelled")
                    self.isPreparing = false
                    return
                }
                AppLogger.warning("Server PlaybackInfo negotiation failed (\(error.localizedDescription)); attempting client fallback stream URL")
                let effectiveSessionID = playSessionID ?? UUID().uuidString
                playSessionID = effectiveSessionID
                let fallbackURL = self.streamURL(
                    itemID: itemID,
                    playbackInfo: playbackInfo,
                    startTimeTicks: resumeTicks,
                    playSessionID: effectiveSessionID
                )
                negotiatedURL = fallbackURL
                resolvedPlayMethod = (fallbackURL?.path.contains("master.m3u8") == true) ? .transcode : .directPlay
                diagnosticSummary = "Fallback Stream"
            }

            guard !Task.isCancelled else {
                AppLogger.info("Playback preparation task cancelled before player initialization")
                self.isPreparing = false
                return
            }

            guard let url = negotiatedURL else {
                AppLogger.error("Failed to construct or resolve playable stream URL for item '\(itemID)'")
                self.isPreparing = false
                if self.activePlayerViewModel != nil {
                    self.stop()
                }
                self.currentError = PlaybackErrorInfo(
                    title: "Playback Error",
                    message: "Unable to resolve stream URL from server.",
                    retryAction: { [weak self] in
                        Task { @MainActor [weak self] in
                            self?.play(itemID: itemID, playbackInfo: playbackInfo, fromBeginning: fromBeginning, queue: queue, queueIndex: queueIndex)
                        }
                    }
                )
                return
            }

            var fallbackItem = BaseItemDto()
            fallbackItem.id = itemID
            let item = self.library[itemID] ?? fallbackItem
            let prepElapsed = Date().timeIntervalSince(preparationStartedAt)
            let negotiationElapsed = Date().timeIntervalSince(negotiationStartedAt)
            let isTranscode = diagnosticSummary.contains("Transcode")

            AppLogger.success("Playback preparation reached ready in \(String(format: "%.2f", prepElapsed))s for item '\(itemID)'")
            AppLogger.info("[BENCHMARK:API] engine=vlc item_id=\(itemID) duration_ms=\(Int(negotiationElapsed * 1000)) session_id=\(playSessionID ?? "none") method=\(diagnosticSummary) is_transcode=\(isTranscode) container=\(resolvedContainer)")

            self.startEnginePlayback(
                url: url,
                startAtSeconds: resumeSeconds,
                itemID: itemID,
                playbackInfo: playbackInfo,
                queue: resolvedQueue,
                queueIndex: queueIndex,
                playbackRequestedAt: preparationStartedAt,
                preparationDuration: prepElapsed,
                apiDuration: negotiationElapsed,
                isTranscode: isTranscode,
                playSessionID: playSessionID,
                playMethod: diagnosticSummary,
                container: resolvedContainer,
                diagnosticSummary: diagnosticSummary,
                resolvedPlayMethod: resolvedPlayMethod,
                resolvedMediaSourceID: resolvedMediaSourceID,
                initialPositionTicks: resumeTicks ?? 0,
                initialDurationTicks: item.runTimeTicks.map { Int($0) } ?? 0,
                isEpisode: item.type == .episode
            )
        }

        self.preparationTask = task
    }

    /// Creates or reuses the player view model and hands the URL to libVLC.
    private func startEnginePlayback(
        url: URL,
        startAtSeconds: Double,
        itemID: String,
        playbackInfo: PlaybackInfoDto,
        queue: [String],
        queueIndex: Int?,
        playbackRequestedAt: Date,
        preparationDuration: TimeInterval?,
        apiDuration: TimeInterval?,
        isTranscode: Bool,
        playSessionID: String?,
        playMethod: String,
        container: String,
        diagnosticSummary: String,
        resolvedPlayMethod: PlayMethod,
        resolvedMediaSourceID: String?,
        initialPositionTicks: Int,
        initialDurationTicks: Int,
        isEpisode: Bool
    ) {
        if let existingVM = activePlayerViewModel {
            AppLogger.info("Reusing VLC engine for item '\(itemID)'")
            existingVM.transitionToItem(
                itemID: itemID,
                playbackInfo: playbackInfo,
                queue: queue,
                queueIndex: queueIndex,
                playbackRequestedAt: playbackRequestedAt,
                preparationDuration: preparationDuration,
                apiDuration: apiDuration,
                isTranscode: isTranscode,
                playSessionID: playSessionID,
                playMethod: playMethod,
                container: container,
                diagnosticSummary: diagnosticSummary,
                client: client,
                userID: playbackInfo.userID ?? userID,
                resolvedPlayMethod: resolvedPlayMethod,
                resolvedMediaSourceID: resolvedMediaSourceID,
                initialPositionTicks: initialPositionTicks,
                initialDurationTicks: initialDurationTicks,
                isEpisode: isEpisode
            )
            existingVM.playbackDiagnosticSummary = diagnosticSummary
            existingVM.beginPlayback(url: url, startAtSeconds: startAtSeconds)
        } else {
            let vm = PlayerViewModel(
                itemID: itemID,
                playbackInfo: playbackInfo,
                queue: queue,
                queueIndex: queueIndex,
                playbackRequestedAt: playbackRequestedAt,
                preparationDuration: preparationDuration,
                apiDuration: apiDuration,
                isTranscode: isTranscode,
                playSessionID: playSessionID,
                playMethod: playMethod,
                container: container,
                client: client,
                userID: playbackInfo.userID ?? userID,
                resolvedPlayMethod: resolvedPlayMethod,
                resolvedMediaSourceID: resolvedMediaSourceID,
                initialPositionTicks: initialPositionTicks,
                initialDurationTicks: initialDurationTicks,
                isEpisode: isEpisode,
                library: library,
                playbackManager: self,
                networkMonitor: networkMonitor,
                eventBus: eventBus
            )
            vm.playbackDiagnosticSummary = diagnosticSummary
            activePlayerViewModel = vm
            vm.beginPlayback(url: url, startAtSeconds: startAtSeconds)
        }

        isPreparing = false
    }

    func cancelPreparation() {
        AppLogger.info("Playback preparation cancelled by user")
        preparationTask?.cancel()
        preparationTask = nil
        isPreparing = false
    }

    func stop() {
        AppLogger.info("Stopping playback and releasing player")
        cancelPreparation()
        Task {
            await AVAudioSession.sharedInstance().deactivateAsynchronously()
        }
        activePlayerViewModel?.cleanup()
        activePlayerViewModel = nil
    }

    func clearError() {
        AppLogger.debug("Clearing playback error")
        currentError = nil
    }

    // MARK: - Compatibility Bridges (for existing callers transitioning to itemID)

    func play(
        item: BaseItemDto,
        fromBeginning: Bool = false,
        client: JellyfinClient? = nil,
        userID: String? = nil,
        mediaSourceID: String? = nil,
        audioStreamIndex: Int? = nil,
        subtitleStreamIndex: Int? = nil,
        maxBitrate: Int? = nil,
        queue: [BaseItemDto]? = nil,
        queueIndex: Int? = nil
    ) {
        guard let itemID = item.id else {
            AppLogger.error("Cannot play item without ID: '\(item.name ?? "Unknown")'")
            return
        }
        library[itemID] = item
        AppLogger.info("Compatibility play invoked for item '\(item.name ?? itemID)' (ID: \(itemID))")
        if let client { self.client = client }
        if let userID { self.userID = userID }

        let info = PlaybackInfoDto(
            audioStreamIndex: audioStreamIndex,
            maxStreamingBitrate: maxBitrate,
            mediaSourceID: mediaSourceID,
            subtitleStreamIndex: subtitleStreamIndex,
            userID: userID ?? self.userID
        )
        play(itemID: itemID, playbackInfo: info, fromBeginning: fromBeginning, queue: queue?.compactMap(\.id), queueIndex: queueIndex)
    }

    /// Resolves child items for a collection or playlist and begins playback from the next unplayed entry.
    func playContainer(
        item: BaseItemDto,
        fromBeginning: Bool = false,
        client: JellyfinClient? = nil,
        userID: String? = nil
    ) {
        guard let containerID = item.id, !containerID.isEmpty else { return }
        if let client { self.client = client }
        if let userID { self.userID = userID }

        guard let activeClient = self.client else {
            currentError = PlaybackErrorInfo(
                title: "Playback Error",
                message: "No server connection available for playback."
            )
            return
        }

        let effectiveUserID = userID ?? self.userID
        let containerType = item.type
        preparationTask?.cancel()
        isPreparing = true
        loadingMessage = "Preparing Playback..."

        preparationTask = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            let rawItems: [BaseItemDto]
            if containerType == .playlist {
                rawItems = await activeClient.fetchPlaylistItemsOrEmpty(playlistID: containerID, userID: effectiveUserID)
            } else {
                let fetched = await activeClient.fetchCollectionItemsOrEmpty(collectionID: containerID, userID: effectiveUserID)
                rawItems = fetched.sorted { a, b in
                    let dateA = a.premiereDate ?? (a.productionYear.flatMap { Calendar.current.date(from: DateComponents(year: $0)) } ?? .distantPast)
                    let dateB = b.premiereDate ?? (b.productionYear.flatMap { Calendar.current.date(from: DateComponents(year: $0)) } ?? .distantPast)
                    if dateA != dateB { return dateA < dateB }
                    return (a.sortName ?? a.name ?? "") < (b.sortName ?? b.name ?? "")
                }
            }

            guard !Task.isCancelled else {
                self.isPreparing = false
                return
            }

            for child in rawItems {
                if let id = child.id {
                    self.library[id] = child
                }
            }

            let queueIDs = rawItems.compactMap(\.id)
            guard !queueIDs.isEmpty else {
                self.isPreparing = false
                self.currentError = PlaybackErrorInfo(
                    title: "Nothing to Play",
                    message: "No playable items were found."
                )
                return
            }

            let targetID = rawItems.nextPlayableID(fromBeginning: fromBeginning) ?? queueIDs[0]
            let targetIndex = queueIDs.firstIndex(of: targetID) ?? 0
            var resolvedPlayableID = targetID

            if self.library[targetID]?.type == .series {
                let episodes = await activeClient.fetchEpisodesOrEmpty(seriesID: targetID, userID: effectiveUserID)
                    .sortedBySeasonAndEpisode()
                for ep in episodes {
                    if let epID = ep.id {
                        self.library[epID] = ep
                    }
                }
                if let epID = episodes.nextPlayableID(fromBeginning: fromBeginning) {
                    resolvedPlayableID = epID
                }
            }

            self.play(
                itemID: resolvedPlayableID,
                playbackInfo: PlaybackInfoDto(),
                fromBeginning: fromBeginning,
                queue: queueIDs,
                queueIndex: targetIndex
            )
        }
    }
}

// MARK: - AVAudioSession Concurrency Extension

private extension AVAudioSession {
    func activateAsynchronously() async {
        if #available(iOS 27.0, *) {
            _ = try? await activate()
        } else {
            await Task.detached {
                try? self.setActive(true)
            }.value
        }
    }

    func deactivateAsynchronously() async {
        if #available(iOS 27.0, *) {
            _ = try? await deactivate(options: .notifyOthersOnDeactivation)
        } else {
            await Task.detached {
                try? self.setActive(false, options: .notifyOthersOnDeactivation)
            }.value
        }
    }
}
