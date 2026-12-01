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
            return displayItem?.id ?? sourceItem?.id ?? sourceItemId
        }

        return displayItem?.id ?? sourceItem?.id ?? sourceItemId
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
        if let targetID = nextPlayableItem(fromBeginning: fromBeginning) {
            if let item = library[targetID] {
                var res = item
                if !fromBeginning, res.resumePlaybackTicks == 0, let matching = library[targetID], matching.resumePlaybackTicks > 0 {
                    res.userData = matching.userData
                }
                return res
            }
        }
        var fallback = displayItem ?? sourceItem ?? BaseItemDto()
        if !fromBeginning, let id = fallback.id, fallback.resumePlaybackTicks == 0, let matching = library[id], matching.resumePlaybackTicks > 0 {
            fallback.userData = matching.userData
        }
        return fallback
    }

    var playableItemID: String {
        nextPlayableItemID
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

    func playMedia(fromBeginning: Bool) {
        let pm = self.playbackManager
        let svm = self.serverViewModel ?? ServerViewModel.shared
        if pm.client == nil {
            pm.client = self.client ?? svm.client
            pm.userID = svm.currentUser?.id
        }
        let itemID = nextPlayableItem(fromBeginning: fromBeginning) ?? nextPlayableItemID
        guard !itemID.isEmpty else { return }
        let queue = playbackQueue
        let queueIndex = queue?.firstIndex(of: itemID)
        pm.play(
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
        let pm = self.playbackManager
        let svm = self.serverViewModel ?? ServerViewModel.shared
        if pm.client == nil {
            pm.client = self.client ?? svm.client
            pm.userID = svm.currentUser?.id
        }
        pm.play(
            itemID: itemID,
            playbackInfo: PlaybackInfoDto(),
            fromBeginning: fromBeginning,
            queue: playlistItems,
            queueIndex: index
        )
    }

    // MARK: - Server-derived Playback State

    /// True when the server reports progress that has not reached the played threshold.
    var isInProgress: Bool {
        displayItem?.isInProgress ?? false
    }

    /// Whether the progress ring should be shown; always on once the item is finished.
    var progressVisible: Bool {
        displayItem?.isProgressVisible ?? false
    }

    /// Progress ring fill amount, derived from the server's percentage.
    var progressValue: Double {
        Double(displayItem?.progressPercentage ?? 0) / 100.0
    }

    /// Formatted percentage label, e.g. "45%".
    var percentText: String {
        displayItem?.percentText ?? ""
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
    /// broadcast through `.mediaUserDataChanged` and applied by `applyUserData`.
    func resetProgress() {
        guard let item = displayItem else { return }
        let svm = self.serverViewModel ?? ServerViewModel.shared
        Task {
            let epItems = episodes.compactMap { library[$0] }
            await svm.resetProgress(for: item, episodes: epItems)
        }
    }

    func startSeriesFromBeginning() {
        let pm = self.playbackManager
        let svm = self.serverViewModel ?? ServerViewModel.shared
        Task {
            let epItems = episodes.compactMap { library[$0] }
            if let item = displayItem {
                await svm.resetProgress(for: item, episodes: epItems)
            }

            let firstEpisode = epItems.first(where: { ($0.parentIndexNumber ?? 1) >= 1 && ($0.indexNumber ?? 1) == 1 })
                ?? epItems.first(where: { ($0.parentIndexNumber ?? 1) >= 1 })
                ?? epItems.first
                ?? playableItem(fromBeginning: true)

            guard let itemID = firstEpisode.id else { return }
            if pm.client == nil {
                pm.client = self.client ?? svm.client
                pm.userID = svm.currentUser?.id
            }
            pm.play(
                itemID: itemID,
                playbackInfo: currentPlaybackInfo,
                fromBeginning: true,
                queue: !episodes.isEmpty ? episodes : nil
            )
        }
    }

    func handleProgressUpdated(itemID: String, positionTicks: Int, totalTicks: Int?) {
        if itemID == displayItem?.id {
            if detailedItem?.id == itemID {
                detailedItem?.updateProgress(positionTicks: positionTicks, totalTicks: totalTicks)
            }
            if sourceItem?.id == itemID {
                sourceItem?.updateProgress(positionTicks: positionTicks, totalTicks: totalTicks)
            }
        }
        for idx in playlistEntries.indices where playlistEntries[idx].id == itemID {
            playlistEntries[idx].updateProgress(positionTicks: positionTicks, totalTicks: totalTicks)
        }
        library.updateProgress(for: itemID, positionTicks: positionTicks, totalTicks: totalTicks)
    }
}
