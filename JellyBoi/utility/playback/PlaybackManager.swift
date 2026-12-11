//
//  PlaybackManager.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/22/26.
//

import Foundation
import SwiftUI
import AVFoundation
import AVKit
import CoreMedia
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

    /// Returns `url` with this client's access token as `api_key`, replacing any token already there.
    static func applyingAuthentication(_ url: URL, token: String?) -> URL {
        guard let token, !token.isEmpty,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }

        let existing = components.queryItems ?? []
        var items = existing.filter { $0.name.lowercased() != "api_key" }
        items.append(URLQueryItem(name: "api_key", value: token))
        components.queryItems = items

        return components.url ?? url
    }

    private static func isBitrateKey(_ name: String) -> Bool {
        let key = name.lowercased()
        return key == "videobitrate" || key == "maxstreamingbitrate"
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
    var player: AVPlayer?
    var itemID: String
    var playbackInfo: PlaybackInfoDto
    var areControlsVisible: Bool = true
    var playbackDiagnosticSummary: String = ""
    var upNextState: UpNextState = UpNextState()
    var nextItem: BaseItemDto? = nil
    var queue: [String] = []
    var queueIndex: Int? = nil
    var legibleGroup: AVMediaSelectionGroup? = nil
    var availableLegibleOptions: [AVMediaSelectionOption] = []
    var isSubtitlesOn: Bool = false
    private(set) var playbackRequestedAt: Date
    private(set) var preparationDuration: TimeInterval?
    private(set) var apiDuration: TimeInterval?
    private(set) var isTranscode: Bool
    private(set) var playSessionID: String?
    private(set) var playMethod: String
    private(set) var container: String

    var currentItem: BaseItemDto? {
        library[itemID]
    }

    var timeObserverToken: Any? = nil
    var firstFrameBoundaryObserverToken: Any? = nil
    var upNextBoundaryObserverToken: Any? = nil
    var endObserverToken: NSObjectProtocol? = nil
    var timeJumpedObserverToken: NSObjectProtocol? = nil
    var muteObserver: NSKeyValueObservation? = nil
    var itemStatusObserver: NSKeyValueObservation? = nil
    var timeControlStatusObserver: NSKeyValueObservation? = nil
    var isDismissed: Bool = false
    var isCleanedUp: Bool = false
    var firstFrameRendered: Bool = false
    var isReadyToPlayLogged: Bool = false
    var ttfWaitingTimerTask: Task<Void, Never>? = nil
    var readyToPlayAt: Date? = nil
    var firstFrameRenderedAt: Date? = nil
    var lastLoggedBufferSecond: Int = -1
    var reporter: PlaybackReporter

    @ObservationIgnored private let library: LibraryViewModel
    @ObservationIgnored private weak var playbackManager: PlaybackManager?
    @ObservationIgnored private let networkMonitor: NetworkMonitor
    @ObservationIgnored private let eventBus: MediaEventBus

    init(
        itemID: String,
        playbackInfo: PlaybackInfoDto,
        player: AVPlayer? = nil,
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
        self.player = player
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
        resolveNextItem()
        setupPlayerObservations()
        startTTFWaitingTimer()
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

    func loadLegibleOptions() async {
        guard let item = player?.currentItem else {
            self.legibleGroup = nil
            self.availableLegibleOptions = []
            self.isSubtitlesOn = false
            return
        }
        do {
            let group = try await item.asset.loadMediaSelectionGroup(for: .legible)
            self.legibleGroup = group
            self.availableLegibleOptions = group?.options ?? []
            if let group {
                let selected = item.currentMediaSelection.selectedMediaOption(in: group)
                self.isSubtitlesOn = (selected != nil)
            } else {
                self.isSubtitlesOn = false
            }
        } catch {
            self.legibleGroup = nil
            self.availableLegibleOptions = []
            self.isSubtitlesOn = false
        }
    }

    func selectSubtitleOption(_ option: AVMediaSelectionOption?) {
        guard let item = player?.currentItem, let group = legibleGroup else { return }
        item.select(option, in: group)
        self.isSubtitlesOn = (option != nil)
    }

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

    func startPlaybackIfNeeded() async {
        AppLogger.debug("startPlaybackIfNeeded invoked for itemID: '\(itemID)'")
        await AVAudioSession.sharedInstance().activateAsynchronously()
        player?.play()
    }

    /// Stops reporting and detaches observers for the outgoing item while keeping the underlying `AVPlayer` alive for reuse.
    func prepareForItemTransition() {
        AppLogger.info("Preparing PlayerViewModel for item transition from '\(itemID)'")
        cancelTTFWaitingTimer()
        reporter.stop()
        logAccessSummaryIfAvailable()
        teardownItemObservations()
        player?.pause()
        upNextState = UpNextState()
    }

    /// Reconfigures this view model for a new `AVPlayerItem` already loaded via `AVPlayer.replaceCurrentItem(with:)`.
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
        teardownItemObservations()
        cancelTTFWaitingTimer()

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
        self.isDismissed = false
        self.isCleanedUp = false
        self.firstFrameRendered = false
        self.isReadyToPlayLogged = false
        self.readyToPlayAt = nil
        self.firstFrameRenderedAt = nil
        self.lastLoggedBufferSecond = -1
        self.legibleGroup = nil
        self.availableLegibleOptions = []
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
        setupPlayerObservations()
        startTTFWaitingTimer()
    }

    func cleanup() {
        guard !isCleanedUp else { return }
        isCleanedUp = true
        AppLogger.info("Cleaning up PlayerViewModel for itemID: '\(itemID)'")
        cancelTTFWaitingTimer(logIfUnrendered: true)

        reporter.stop()
        logAccessSummaryIfAvailable()
        teardownItemObservations()

        Task {
            await AVAudioSession.sharedInstance().deactivateAsynchronously()
        }

        player?.pause()
        player = nil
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
        if let container, !container.isEmpty {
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
            queryItems.append(URLQueryItem(name: "api_key", value: token))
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
            queryItems.append(URLQueryItem(name: "api_key", value: token))
        }

        components.queryItems = queryItems
        let result = components.url
        AppLogger.debug("Constructed transcoding URL: \(result?.absoluteString ?? "nil") (sourceID: \(sourceID), sessionID: \(playSessionID))")
        return result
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
        let item = library[itemID]
        let selectedSubtitleStream = item?.mediaStreams?.first(where: { $0.type == .subtitle && $0.index == playbackInfo.subtitleStreamIndex })
        let requiresSubtitleTranscode = (selectedSubtitleStream != nil && !ApplePlayableSubtitle.isCompatible(selectedSubtitleStream))
        let forcesTranscoding = playbackInfo.enableTranscoding == true && playbackInfo.enableDirectPlay == false

        if hasBitrateCap || requiresSubtitleTranscode || forcesTranscoding {
            AppLogger.debug("streamURL resolving via transcoding URL for item '\(itemID)' (bitrateCap: \(hasBitrateCap), nonCompatibleSubtitle: \(requiresSubtitleTranscode), forcesTranscoding: \(forcesTranscoding))")
            return transcodingURL(itemID: itemID, playbackInfo: playbackInfo, startTimeTicks: startTimeTicks, playSessionID: playSessionID)
        } else {
            AppLogger.debug("streamURL resolving via direct play with transcoding fallback for item '\(itemID)'")
            let directContainer = ApplePlayableContainer.preferredContainer(for: item?.container)
            return directPlayURL(itemID: itemID, container: directContainer, mediaSourceID: playbackInfo.mediaSourceID)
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

        // Cancel any pending preparation task; keep any active player alive for item replacement
        preparationTask?.cancel()
        preparationTask = nil
        activePlayerViewModel?.prepareForItemTransition()

        let resumeTicks: Int? = fromBeginning ? 0 : {
            let item = library[itemID]
            let ticks = item?.resumePlaybackTicks ?? 0
            return ticks > 0 ? ticks : nil
        }()

        if let resumeTicks, resumeTicks > 0 {
            let seconds = BaseItemDto.seconds(fromTicks: resumeTicks)
            AppLogger.info("Resuming item '\(itemID)' at \(String(format: "%.2f", seconds))s (\(resumeTicks) ticks)")
        } else {
            AppLogger.info("Starting item '\(itemID)' from beginning")
        }

        // 1. Instant check for local download (offline direct play)
        if let localURL = downloadManager.localFileURL(for: itemID) {
            AppLogger.info("Item '\(itemID)' is available locally at '\(localURL.path)'. Initiating local playback.")
            isPreparing = false

            Task {
                await AVAudioSession.sharedInstance().activateAsynchronously()
            }

            let playerItem = AVPlayerItem(url: localURL)
            var fallbackItem = BaseItemDto()
            fallbackItem.id = itemID
            let item = library[itemID] ?? fallbackItem
            playerItem.configureMetadata(for: item, client: client)

            Task { [weak playerItem] in
                await playerItem?.selectRequestedSubtitle(
                    index: playbackInfo.subtitleStreamIndex,
                    streams: item.mediaStreams
                )
            }

            let prepElapsed = Date().timeIntervalSince(preparationStartedAt)
            let elapsed = String(format: "%.2f", prepElapsed)
            AppLogger.success("Offline playback started successfully in \(elapsed)s for item '\(itemID)'")

            let effectiveUserID = playbackInfo.userID ?? self.userID
            let containerName = localURL.pathExtension.uppercased()
            let diagnosticSummary = "Direct Play (Local) • \(containerName)"

            if let existingVM = activePlayerViewModel, let existingPlayer = existingVM.player {
                AppLogger.info("Reusing existing AVPlayer via replaceCurrentItem(with:) for local item '\(itemID)'")
                (existingPlayer.currentItem?.asset as? AVURLAsset)?.cancelLoading()
                existingPlayer.replaceCurrentItem(with: playerItem)

                if let resumeTicks, resumeTicks > 0 {
                    let seconds = BaseItemDto.seconds(fromTicks: resumeTicks)
                    let time = CMTime(seconds: seconds, preferredTimescale: 600)
                    AppLogger.debug("Seeking AVPlayer to \(String(format: "%.2f", seconds))s for local playback")
                    existingPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
                }

                existingVM.transitionToItem(
                    itemID: itemID,
                    playbackInfo: playbackInfo,
                    queue: queue ?? [],
                    queueIndex: queueIndex,
                    playbackRequestedAt: preparationStartedAt,
                    preparationDuration: prepElapsed,
                    apiDuration: 0,
                    isTranscode: false,
                    playSessionID: nil,
                    playMethod: "Direct Play (Local)",
                    container: containerName,
                    diagnosticSummary: diagnosticSummary,
                    client: self.client,
                    userID: effectiveUserID,
                    resolvedPlayMethod: .directPlay,
                    resolvedMediaSourceID: playbackInfo.mediaSourceID,
                    initialPositionTicks: resumeTicks ?? 0,
                    initialDurationTicks: item.runTimeTicks.map { Int($0) } ?? 0,
                    isEpisode: item.type == .episode
                )
                existingPlayer.play()
                return
            }

            let player = AVPlayer(playerItem: playerItem)
            player.allowsExternalPlayback = true
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
            player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            player.preventsDisplaySleepDuringVideoPlayback = true

            if let resumeTicks, resumeTicks > 0 {
                let seconds = BaseItemDto.seconds(fromTicks: resumeTicks)
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                AppLogger.debug("Seeking AVPlayer to \(String(format: "%.2f", seconds))s for local playback")
                player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
            }

            let vm = PlayerViewModel(
                itemID: itemID,
                playbackInfo: playbackInfo,
                player: player,
                queue: queue ?? [],
                queueIndex: queueIndex,
                playbackRequestedAt: preparationStartedAt,
                preparationDuration: prepElapsed,
                apiDuration: 0,
                isTranscode: false,
                playSessionID: nil,
                playMethod: "Direct Play (Local)",
                container: containerName,
                client: self.client,
                userID: effectiveUserID,
                resolvedPlayMethod: .directPlay,
                resolvedMediaSourceID: playbackInfo.mediaSourceID,
                initialPositionTicks: resumeTicks ?? 0,
                initialDurationTicks: item.runTimeTicks.map { Int($0) } ?? 0,
                isEpisode: item.type == .episode,
                library: self.library,
                playbackManager: self,
                networkMonitor: self.networkMonitor,
                eventBus: self.eventBus
            )
            vm.playbackDiagnosticSummary = diagnosticSummary
            self.activePlayerViewModel = vm
            player.play()
            return
        }

        // 2. Prepare remote playback asynchronously with Jellyfin server negotiation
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

            // Negotiate stream delivery with Jellyfin API using Apple Native Device Profile
            AppLogger.info("Negotiating stream resolution with Jellyfin server using Apple Native Device Profile (POST /Items/\(itemID)/PlaybackInfo)")
            let negotiationStartedAt = Date()

            var negotiatedURL: URL?
            var playSessionID: String?
            var diagnosticSummary: String = ""
            var resolvedContainer: String = "unknown"
            var resolvedPlayMethod: PlayMethod = .directStream
            var resolvedMediaSourceID: String? = playbackInfo.mediaSourceID

            // Build full PlaybackInfoDto with device profile
            var requestDto = playbackInfo
            requestDto.deviceProfile = JellyfinDeviceProfile.appleNative
            requestDto.userID = effectiveUserID
            requestDto.startTimeTicks = resumeTicks
            requestDto.allowAudioStreamCopy = true
            requestDto.allowVideoStreamCopy = (playbackInfo.maxStreamingBitrate == nil)
            requestDto.enableDirectPlay = playbackInfo.enableDirectPlay ?? (playbackInfo.maxStreamingBitrate == nil)
            requestDto.enableDirectStream = playbackInfo.enableDirectStream ?? (playbackInfo.maxStreamingBitrate == nil)
            requestDto.enableTranscoding = playbackInfo.enableTranscoding ?? true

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
                    let directContainer = ApplePlayableContainer.preferredContainer(for: container)
                    resolvedContainer = directContainer ?? container
                    let isAppleNative = directContainer != nil
                    let directPlayAllowed = source.isSupportsDirectPlay == true && isAppleNative && (playbackInfo.maxStreamingBitrate == nil)

                    if let transURL = source.transcodingURL, !transURL.isEmpty {
                        // Server decided transcoding/remuxing is required
                        let cappedURL = PlaybackURL.applyingBitrateCap(playbackInfo.maxStreamingBitrate, to: transURL)
                        if let resolved = PlaybackURL.resolved(cappedURL, client: client) {
                            let authenticated = PlaybackURL.applyingAuthentication(resolved, token: client.configuration.accessToken)
                            negotiatedURL = authenticated
                            let isTranscoding = (playbackInfo.maxStreamingBitrate != nil) || (source.isSupportsDirectStream != true)
                            resolvedPlayMethod = isTranscoding ? .transcode : .directStream
                            let method = isTranscoding ? "Transcode" : "Direct Stream"
                            diagnosticSummary = "\(method) • \(container) • \(source.bitrate.map { "\($0 / 1000) kbps" } ?? "Auto")"
                            AppLogger.info("Using server-provided transcoding URL (\(method)): \(authenticated.absoluteString)")
                        }
                    } else if directPlayAllowed, let directContainer {
                        // Direct Play
                        if let directURL = client.directVideoStreamURL(itemID: itemID, container: directContainer, sessionID: playSessionID, mediaSourceID: source.id) {
                            let authenticated = PlaybackURL.applyingAuthentication(directURL, token: client.configuration.accessToken)
                            negotiatedURL = authenticated
                            resolvedPlayMethod = .directPlay
                            diagnosticSummary = "Direct Play • \(directContainer.uppercased())"
                            AppLogger.info("Direct play authorized by server for container '\(directContainer)': \(authenticated.absoluteString)")
                        }
                    } else {
                        // Container requires remuxing or custom stream selection
                        AppLogger.info("Container '\(container)' or options require HLS delivery; requesting client-constructed transcoding URL")
                        let effectiveSessionID = playSessionID ?? UUID().uuidString
                        playSessionID = effectiveSessionID
                        if let hlsURL = self.transcodingURL(
                            itemID: itemID,
                            playbackInfo: playbackInfo,
                            startTimeTicks: resumeTicks,
                            playSessionID: effectiveSessionID
                        ) {
                            negotiatedURL = hlsURL
                            let hasBitrateCap = (playbackInfo.maxStreamingBitrate ?? 0) > 0
                            let item = self.library[itemID]
                            let selectedSubtitleStream = item?.mediaStreams?.first(where: { $0.type == .subtitle && $0.index == playbackInfo.subtitleStreamIndex })
                            let requiresSubtitleTranscode = (selectedSubtitleStream != nil && !ApplePlayableSubtitle.isCompatible(selectedSubtitleStream))
                            resolvedPlayMethod = (hasBitrateCap || requiresSubtitleTranscode) ? .transcode : .directStream
                            let method = resolvedPlayMethod == .transcode ? "Transcode" : "Direct Stream"
                            diagnosticSummary = "\(method) • \(container)"
                            AppLogger.info("Generated client HLS transcoding URL: \(hlsURL.absoluteString)")
                        }
                    }
                } else {
                    AppLogger.warning("No media sources returned by server; falling back to client-constructed stream URL")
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

            AppLogger.info("Initializing AVPlayer item with stream URL: \(url.absoluteString)")

            await AVAudioSession.sharedInstance().activateAsynchronously()

            let playerItem: AVPlayerItem
            if url.isFileURL {
                playerItem = AVPlayerItem(url: url)
            } else {
                let asset = JellyfinAuthorization.asset(url: url, client: client)
                playerItem = AVPlayerItem(asset: asset)
            }

            var fallbackItem = BaseItemDto()
            fallbackItem.id = itemID
            let item = self.library[itemID] ?? fallbackItem
            playerItem.configureMetadata(for: item, client: client)

            let prepElapsed = Date().timeIntervalSince(preparationStartedAt)
            let totalElapsed = String(format: "%.2f", prepElapsed)
            let negotiationElapsed = Date().timeIntervalSince(negotiationStartedAt)
            let isTranscode = diagnosticSummary.contains("Transcode")

            if let existingVM = self.activePlayerViewModel, let existingPlayer = existingVM.player {
                AppLogger.info("Reusing existing AVPlayer via replaceCurrentItem(with:) for remote item '\(itemID)'")
                (existingPlayer.currentItem?.asset as? AVURLAsset)?.cancelLoading()
                existingPlayer.replaceCurrentItem(with: playerItem)

                if let resumeTicks, resumeTicks > 0 {
                    let seconds = BaseItemDto.seconds(fromTicks: resumeTicks)
                    let time = CMTime(seconds: seconds, preferredTimescale: 600)
                    AppLogger.debug("Seeking AVPlayer to \(String(format: "%.2f", seconds))s")
                    await existingPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
                }

                AppLogger.success("Playback preparation reached ready in \(totalElapsed)s for item '\(itemID)'")
                AppLogger.info("[BENCHMARK:API] engine=newBackend item_id=\(itemID) duration_ms=\(Int(negotiationElapsed * 1000)) session_id=\(playSessionID ?? "none") method=\(diagnosticSummary) is_transcode=\(isTranscode) container=\(resolvedContainer)")

                existingVM.transitionToItem(
                    itemID: itemID,
                    playbackInfo: playbackInfo,
                    queue: queue ?? [],
                    queueIndex: queueIndex,
                    playbackRequestedAt: preparationStartedAt,
                    preparationDuration: prepElapsed,
                    apiDuration: negotiationElapsed,
                    isTranscode: isTranscode,
                    playSessionID: playSessionID,
                    playMethod: diagnosticSummary,
                    container: resolvedContainer,
                    diagnosticSummary: diagnosticSummary,
                    client: client,
                    userID: effectiveUserID,
                    resolvedPlayMethod: resolvedPlayMethod,
                    resolvedMediaSourceID: resolvedMediaSourceID,
                    initialPositionTicks: resumeTicks ?? 0,
                    initialDurationTicks: item.runTimeTicks.map { Int($0) } ?? 0,
                    isEpisode: item.type == .episode
                )
                self.isPreparing = false
                existingPlayer.play()
                return
            }

            let player = AVPlayer(playerItem: playerItem)
            player.allowsExternalPlayback = true
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
            player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            player.preventsDisplaySleepDuringVideoPlayback = true

            if let resumeTicks, resumeTicks > 0 {
                let seconds = BaseItemDto.seconds(fromTicks: resumeTicks)
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                AppLogger.debug("Seeking AVPlayer to \(String(format: "%.2f", seconds))s")
                await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            }

            AppLogger.success("Playback preparation reached ready in \(totalElapsed)s for item '\(itemID)'")
            AppLogger.info("[BENCHMARK:API] engine=newBackend item_id=\(itemID) duration_ms=\(Int(negotiationElapsed * 1000)) session_id=\(playSessionID ?? "none") method=\(diagnosticSummary) is_transcode=\(isTranscode) container=\(resolvedContainer)")

            let vm = PlayerViewModel(
                itemID: itemID,
                playbackInfo: playbackInfo,
                player: player,
                queue: queue ?? [],
                queueIndex: queueIndex,
                playbackRequestedAt: preparationStartedAt,
                preparationDuration: prepElapsed,
                apiDuration: negotiationElapsed,
                isTranscode: isTranscode,
                playSessionID: playSessionID,
                playMethod: diagnosticSummary,
                container: resolvedContainer,
                client: client,
                userID: effectiveUserID,
                resolvedPlayMethod: resolvedPlayMethod,
                resolvedMediaSourceID: resolvedMediaSourceID,
                initialPositionTicks: resumeTicks ?? 0,
                initialDurationTicks: item.runTimeTicks.map { Int($0) } ?? 0,
                isEpisode: item.type == .episode,
                library: self.library,
                playbackManager: self,
                networkMonitor: self.networkMonitor,
                eventBus: self.eventBus
            )
            vm.playbackDiagnosticSummary = diagnosticSummary
            self.activePlayerViewModel = vm
            self.isPreparing = false
            player.play()
        }

        self.preparationTask = task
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

// MARK: - AVPlayerItem System Metadata

extension AVPlayerItem {
    /// Configures system metadata (title, artist, genres, and artwork) on the player item.
    /// Because `AVPlayerViewController.updatesNowPlayingInfoCenter` is enabled, iOS automatically
    /// publishes this metadata to Lock Screen, Dynamic Island, Control Center, and AirPlay.
    func configureMetadata(for item: BaseItemDto, client: JellyfinClient?) {
        var items: [AVMetadataItem] = []

        func makeItem(_ identifier: AVMetadataIdentifier, value: NSString?) -> AVMetadataItem? {
            guard let value, value.length > 0 else { return nil }
            let meta = AVMutableMetadataItem()
            meta.identifier = identifier
            meta.value = value
            meta.extendedLanguageTag = "und"
            return meta
        }

        if let titleItem = makeItem(.commonIdentifierTitle, value: item.playbackTitle as NSString) {
            items.append(titleItem)
        }

        if let subtitle = item.playbackSubtitle {
            if let subtitleItem = makeItem(.commonIdentifierArtist, value: subtitle as NSString) {
                items.append(subtitleItem)
            }
            if let trackSubTitle = makeItem(.iTunesMetadataTrackSubTitle, value: subtitle as NSString) {
                items.append(trackSubTitle)
            }
        }

        if let overview = item.overview,
           let descItem = makeItem(.commonIdentifierDescription, value: overview as NSString) {
            items.append(descItem)
        }

        if let genres = item.genres, !genres.isEmpty,
           let genreItem = makeItem(.quickTimeMetadataGenre, value: genres.joined(separator: ", ") as NSString) {
            items.append(genreItem)
        }

        self.externalMetadata = items

        // Asynchronously load artwork from cache or network and attach to externalMetadata
        let urls = item.artworkURLs(client: client)
        guard !urls.isEmpty else { return }

        Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            for url in urls {
                let result = await SDWebImageManager.shared.loadImageResultAsync(
                    for: url,
                    options: [.continueInBackground]
                )
                let artworkData = result.data ?? result.image?.jpegData(compressionQuality: 0.85)

                if let validData = artworkData, !validData.isEmpty {
                    await MainActor.run {
                        let artworkItem = AVMutableMetadataItem()
                        artworkItem.identifier = .commonIdentifierArtwork
                        artworkItem.dataType = validData.first == 0x89
                            ? (kCMMetadataBaseDataType_PNG as String)
                            : (kCMMetadataBaseDataType_JPEG as String)
                        artworkItem.value = validData as NSData
                        artworkItem.extendedLanguageTag = "und"

                        var current = self.externalMetadata
                        current.removeAll { $0.identifier == .commonIdentifierArtwork }
                        current.append(artworkItem)
                        self.externalMetadata = current
                    }
                    break
                }
            }
        }
    }

    /// Auto-selects the requested subtitle track in the player item's legible media selection group.
    func selectRequestedSubtitle(index: Int?, streams: [MediaStream]?) async {
        guard let group = try? await asset.loadMediaSelectionGroup(for: .legible) else { return }

        if index == -1 {
            select(nil, in: group)
            AppLogger.debug("Deselected subtitle stream group for item (Subtitles Off)")
            return
        }

        if let subIndex = index, subIndex >= 0 {
            if let targetStream = streams?.first(where: { $0.type == .subtitle && $0.index == subIndex }) {
                let streamLang = targetStream.language?.lowercased()
                if let match = group.options.first(where: { opt in
                    if let lang = streamLang, (opt.extendedLanguageTag?.lowercased() == lang || opt.locale?.identifier.lowercased().hasPrefix(lang) == true) {
                        return true
                    }
                    if let title = targetStream.title, opt.displayName.localizedCaseInsensitiveContains(title) {
                        return true
                    }
                    return false
                }) {
                    select(match, in: group)
                    AppLogger.debug("Auto-selected subtitle track: '\(match.displayName)'")
                }
            }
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
