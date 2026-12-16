//
//  MediaDetailViewModel+Playback.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/2/26.
//

import Foundation
import JellyfinAPI
import LoggingKit

// MARK: - Playback & Progress State & Actions

extension MediaDetailViewModel {

    enum SeriesConfirmationAlert {
        case startFromBeginning
        case resetProgress
    }

    // MARK: - Next Playable Resolution

    /// Resolves the next playable item ID for a movie, series, or box set.
    func nextPlayableItem(fromBeginning: Bool = false) -> String? {
        let defaultID = displayItem?.id ?? sourceItem?.id ?? sourceItemId

        // 1. Movie / Standalone video: Current item ID
        if displayItem?.type == .movie || displayItem?.type == .video {
            return defaultID
        }

        // 2. Series: Next unplayed episode ID
        if displayItem?.type == .series  {
            let resolvedEpisodes = episodes.compactMap { library[$0] }
            if let playableID = resolvedEpisodes.nextPlayableID(fromBeginning: fromBeginning) {
                return playableID
            }
            return defaultID
        }

        /// 3. BoxSet / Collection / Playlist: Next unplayed item ID (or next episode ID if that item is a show)
        if displayItem?.type == .boxSet || displayItem?.type == .playlist {
            let resolvedContainerItems: [BaseItemDto] = displayItem?.type == .playlist
                ? playlistEntries
                : collectionItems.compactMap { library[$0] }
            if let nextItemID = resolvedContainerItems.nextPlayableID(fromBeginning: fromBeginning) {
                let nextItem = library[nextItemID]
                if nextItem?.type == .series {
                    if !fromBeginning,
                       let sID = nextItem?.id,
                       let resumeID = library.resumeShowIDs.first(where: { library.parentSeriesId(childId: $0) == sID }) {
                        return resumeID
                    }
                    let matching = library.episodes(forSeriesID: nextItem?.id ?? "")
                        .sortedBySeasonAndEpisode()
                    if let epID = matching.nextPlayableID(fromBeginning: fromBeginning) {
                        return epID
                    }
                    return nextItem?.id
                }
                return nextItemID
            }
            return defaultID
        }

        return defaultID
    }

    /// The next playable item ID for this detail view.
    var nextPlayableItem: String? {
        nextPlayableItem(fromBeginning: false)
    }

    /// The item ID of the next playable item (guaranteeing non-empty fallback if available).
    var nextPlayableItemID: String {
        nextPlayableItem ?? sourceItemId ?? ""
    }

    /// Returns the resolved item ready for playback (guaranteeing a fallback BaseItemDto).
    func playableItem(fromBeginning: Bool = false) -> BaseItemDto {
        if let targetID = nextPlayableItem(fromBeginning: fromBeginning),
           let item = library[targetID] {
            return item
        }
        var fallback = displayItem ?? sourceItem ?? BaseItemDto()
        if !fromBeginning, let id = fallback.id, fallback.resumePlaybackTicks == 0, let matching = library[id], matching.resumePlaybackTicks > 0 {
            fallback.userData = matching.userData
        }
        return fallback
    }

    var playbackQueue: [String]? {
        if displayItem?.type == .series, !episodes.isEmpty {
            return episodes
        }
        if displayItem?.type == .boxSet, !collectionItems.isEmpty {
            return collectionItems
        }
        if displayItem?.type == .playlist, !playlistItems.isEmpty {
            return playlistItems
        }
        return nil
    }

    private func configurePlaybackManagerClient() {
        if playbackManager.client == nil {
            playbackManager.client = self.client ?? serverViewModel?.client
            playbackManager.userID = serverViewModel?.currentUser?.id
        }
    }

    func playMedia(fromBeginning: Bool) {
        configurePlaybackManagerClient()
        let itemID = nextPlayableItem(fromBeginning: fromBeginning) ?? nextPlayableItemID
        guard !itemID.isEmpty else { return }
        let queue = playbackQueue
        let queueIndex = queue?.firstIndex(of: itemID)
        playbackManager.play(
            itemID: itemID,
            playbackInfo: currentPlaybackInfo,
            fromBeginning: fromBeginning,
            queue: queue,
            queueIndex: queueIndex
        )
    }

    func playPlaylistEntry(at index: Int, fromBeginning: Bool = false) {
        guard playlistEntries.indices.contains(index),
              let itemID = playlistEntries[index].id, !itemID.isEmpty else { return }
        configurePlaybackManagerClient()
        playbackManager.play(
            itemID: itemID,
            playbackInfo: PlaybackInfoDto(),
            fromBeginning: fromBeginning,
            queue: playlistItems,
            queueIndex: index
        )
    }

    // MARK: - Server-derived Playback State

    private var targetProgressItem: BaseItemDto? {
        guard let item = displayItem else { return nil }
        if item.type == .series, let seriesID = item.id {
            let loadedEpisodes = episodes.compactMap { library[$0] }
            if let playableID = loadedEpisodes.nextPlayableID(fromBeginning: false),
               let episode = library[playableID] {
                return episode
            }
            if let resumeEpisode = library.resumeShowIDs
                .compactMap({ library[$0] })
                .first(where: { $0.seriesID == seriesID }) {
                return resumeEpisode
            }
            let cachedEpisodes = library.episodes(forSeriesID: seriesID).sortedBySeasonAndEpisode()
            if let playableID = cachedEpisodes.nextPlayableID(fromBeginning: false),
               let episode = library[playableID] {
                return episode
            }
            return nil
        }
        return playableItem()
    }

    /// Progress and remaining time for the active movie, episode, or current series episode.
    var targetPlaybackProgress: ItemPlaybackProgress? {
        targetProgressItem?.playbackProgressSummary
    }

    /// True when the displayed item (or entire series) is marked as watched.
    var isDisplayItemWatched: Bool {
        guard let item = displayItem else { return false }
        if item.type == .series {
            return item.isSeriesWatched(allEpisodes: episodes.compactMap { library[$0] })
        }
        return item.isWatched
    }

    /// True when playback progress exists on the item or its active target episode without completion.
    var isInProgress: Bool {
        !isDisplayItemWatched && ((displayItem?.isInProgress ?? false) || targetPlaybackProgress != nil)
    }

    /// Whether the progress ring should be shown; always on once the item is finished.
    var progressVisible: Bool {
        isDisplayItemWatched || targetPlaybackProgress != nil || (displayItem?.isProgressVisible ?? false)
    }

    /// Progress ring fill amount, preferring the active target episode/movie progress when in progress.
    var progressValue: Double {
        if isDisplayItemWatched { return 1.0 }
        if let targetPlaybackProgress { return targetPlaybackProgress.progress }
        if displayItem?.type == .series,
           let seriesProgress = displayItem?.seriesWatchProgress(allEpisodes: episodes.compactMap { library[$0] }) {
            return seriesProgress
        }
        return Double(displayItem?.progressPercentage ?? 0) / 100.0
    }

    /// Formatted percentage label, e.g. "45%".
    var percentText: String {
        displayItem?.percentText ?? ""
    }

    /// Label inside the progress ring: remaining time for active playback, falling back to percentage.
    var progressRingText: String {
        targetPlaybackProgress?.circleRemainingText ?? percentText
    }

    /// Season and episode badge (e.g. "S1 E4") for an episode detail view or the next playable episode of an in-progress series.
    var targetEpisodeLabel: String? {
        guard let item = displayItem else { return nil }
        if item.type == .episode {
            return item.formattedEpisodeNumber
        }
        guard item.type == .series, !isDisplayItemWatched else { return nil }
        return targetProgressItem?.formattedEpisodeNumber
    }

    /// Watched vs total episode counts for a series detail screen.
    var seriesEpisodeCompletion: (watched: Int, total: Int)? {
        guard let item = displayItem, item.type == .series else { return nil }
        let episodeItems = episodes.compactMap { library[$0] }
        if !episodeItems.isEmpty {
            let watched = episodeItems.filter(\.isWatched).count
            return (watched: watched, total: episodeItems.count)
        }
        if let total = item.recursiveItemCount ?? item.episodeCount, total > 0,
           let unplayed = item.userData?.unplayedItemCount {
            let watched = max(0, min(total, total - unplayed))
            return (watched: watched, total: total)
        }
        return nil
    }

    /// VoiceOver description for the progress ring button.
    var progressAccessibilityLabel: String {
        if isDisplayItemWatched {
            return "Watched"
        }
        if let targetPlaybackProgress {
            if displayItem?.type == .series,
               let episodeLabel = targetProgressItem?.formattedEpisodeNumber {
                return "\(episodeLabel), \(targetPlaybackProgress.accessibilityRemainingText)"
            }
            return targetPlaybackProgress.accessibilityRemainingText
        }
        return "\(percentText) watched"
    }

    func targetPlayableTitle() -> String {
        let target = playableItem()
        let title = target.contextMenuTitle(includeSeriesName: false)
        return title.isEmpty ? (displayItem?.name ?? "") : title
    }

    func handlePlayTap() {
        if isPlayDisabled {
            return
        }
        let targetID = nextPlayableItem(fromBeginning: false) ?? nextPlayableItemID
        AppLogger.info("[BENCHMARK:PHASE] \(targetID) PLAY_TAP engine=newBackend")
        if displayItem?.isWatched ?? false {
            playMedia(fromBeginning: true)
        } else {
            playMedia(fromBeginning: false)
        }
    }

    /// Resets watch state on the server. Nothing is cleared locally: the server's response is
    /// broadcast through `MediaEventBus` and applied by `applyUserData`.
    func resetProgress() {
        guard let item = displayItem, let svm = self.serverViewModel else { return }
        Task {
            let epItems = episodes.compactMap { library[$0] }
            await svm.resetProgress(for: item, episodes: epItems)
        }
    }

    func startSeriesFromBeginning() {
        let pm = self.playbackManager
        let svm = self.serverViewModel
        Task {
            let epItems = episodes.compactMap { library[$0] }
            if let item = displayItem, let svm {
                await svm.resetProgress(for: item, episodes: epItems)
            }

            let firstEpisode = epItems.first(where: { ($0.parentIndexNumber ?? 1) >= 1 && ($0.indexNumber ?? 1) == 1 })
                ?? epItems.first(where: { ($0.parentIndexNumber ?? 1) >= 1 })
                ?? epItems.first
                ?? playableItem(fromBeginning: true)

            guard let itemID = firstEpisode.id else { return }
            configurePlaybackManagerClient()
            pm.play(
                itemID: itemID,
                playbackInfo: currentPlaybackInfo,
                fromBeginning: true,
                queue: !episodes.isEmpty ? episodes : nil
            )
        }
    }

    func handleProgressUpdated(itemID: String, positionTicks: Int, totalTicks: Int?) {
        mutateMatchingItems(itemID: itemID, includeDisplayMismatch: false) {
            $0.updateProgress(positionTicks: positionTicks, totalTicks: totalTicks)
        }
        library.updateProgress(for: itemID, positionTicks: positionTicks, totalTicks: totalTicks)
    }
}
