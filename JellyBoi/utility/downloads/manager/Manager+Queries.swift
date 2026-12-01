//
//  Manager+Queries.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/8/26.
//

import Foundation
import JellyfinAPI

// MARK: - Query State

extension DownloadManager {
    public var downloadList: [DownloadItem] {
        Array(downloads.values).sorted { $0.dateAdded > $1.dateAdded }
    }

    public var activeDownloads: [DownloadItem] {
        Array(downloads.values)
            .filter { $0.status == .downloading || $0.status == .converting || $0.status == .finalizing || $0.status == .queued || $0.status == .failed }
            .sorted { a, b in
                let aActive = a.status == .downloading || a.status == .converting || a.status == .finalizing
                let bActive = b.status == .downloading || b.status == .converting || b.status == .finalizing
                if aActive && !bActive { return true }
                if bActive && !aActive { return false }
                // Preserve episode order for the same series
                if let sameSeriesOrder = DownloadItem.isOrderedSameSeriesEpisode(a, b) {
                    return sameSeriesOrder
                }
                return a.dateAdded < b.dateAdded
            }
    }

    public var completedDownloads: [DownloadItem] {
        // Backed by a snapshot that is only rebuilt when the index changes shape, so view bodies
        // can read it freely without touching the file system or being invalidated by progress
        // updates for an in-flight download.
        completedSnapshot
    }

    public var hasActiveDownloads: Bool {
        !activeDownloads.isEmpty
    }

    public var hasCompletedDownloads: Bool {
        !completedDownloads.isEmpty
    }

    public var currentPresentation: DownloadSummaryPresentation {
        DownloadGrouping.currentPresentation(active: activeDownloads, completed: completedDownloads, client: client)
    }
}

// MARK: - Categorized Completed Media

extension DownloadManager {
    public var downloadedMovies: [BaseItemDto] {
        completedDownloads
            .map(\.item)
            .filter { $0.type == .movie || ($0.type != .series && $0.type != .episode && $0.type != .boxSet && $0.type != .playlist && $0.seriesName == nil) }
    }

    public var downloadedShows: [BaseItemDto] {
        var shows: [BaseItemDto] = []
        var seenIDs = Set<String>()

        for download in completedDownloads where download.item.type == .series {
            if let id = download.item.id, seenIDs.insert(id).inserted {
                shows.append(download.item)
            }
        }

        for download in completedDownloads where download.item.type == .episode || download.item.seriesName != nil {
            let episode = download.item
            let seriesID = episode.seriesID ?? episode.parentBackdropItemID
            let seriesName = episode.seriesName
            if let seriesID, seenIDs.insert(seriesID).inserted {
                shows.append(BaseItemDto(
                    id: seriesID,
                    name: seriesName,
                    type: .series
                ))
            }
        }

        return shows
    }

    public var downloadedEpisodes: [BaseItemDto] {
        completedDownloads
            .map(\.item)
            .filter { $0.type == .episode || $0.seriesName != nil }
    }

    public var downloadedCollections: [BaseItemDto] {
        completedDownloads
            .map(\.item)
            .filter { $0.type == .boxSet }
    }

    public var downloadedPlaylists: [BaseItemDto] {
        completedDownloads
            .map(\.item)
            .filter { $0.type == .playlist }
    }
}

// MARK: - Lookups

extension DownloadManager {
    public func isDownloaded(id: String) -> Bool {
        completedItemIDs.contains(id)
    }

    public func isDownloading(id: String) -> Bool {
        downloadingItemIDs.contains(id)
    }

    public func downloadItem(for id: String) -> DownloadItem? {
        downloads[id]
    }

    public func progress(for id: String) -> Double? {
        guard let item = downloads[id] else { return nil }
        return item.progress
    }

    public func localFileURL(for id: String) -> URL? {
        guard let record = downloads[id] else { return nil }
        return storage.localFileURL(for: record.fileName)
    }

    public func playableLocalFileURL(for id: String) -> URL? {
        #if DEBUG
        if DebugSettings.shared.forceStreamFallback { return nil }
        #endif
        // Only a finished download in a container AVPlayer opens natively is worth attempting
        // offline; anything else would just fail and fall back to streaming.
        guard let record = downloads[id],
              record.status == .completed,
              let url = localFileURL(for: id),
              ApplePlayableContainer.canPlay(url: url) else { return nil }
        return url
    }

    public func isGroupDownloading(groupID: String) -> Bool {
        activeGroupIDs.contains(groupID)
    }

    public func isContainerDownloaded(item: BaseItemDto, childIDs: [String]? = nil) -> Bool {
        guard let itemID = item.id, !itemID.isEmpty else { return false }

        if let childIDs {
            guard !childIDs.isEmpty else { return false }
            return Set(childIDs).allSatisfy { isDownloaded(id: $0) }
        }

        if item.type == .series {
            let total = item.recursiveItemCount ?? LibraryViewModel.shared[itemID]?.recursiveItemCount
            if let total, total > 0 {
                let count = completedDownloads.filter {
                    $0.item.seriesID == itemID || $0.item.parentBackdropItemID == itemID || $0.group?.id == itemID
                }.count
                return count >= total
            }
            return false
        }

        if item.type == .boxSet || item.type == .playlist {
            let groupCompleted = completedDownloads.filter { $0.group?.id == itemID }
            if let total = item.childCount ?? LibraryViewModel.shared[itemID]?.childCount, total > 0 {
                return groupCompleted.count >= total
            }
            return !groupCompleted.isEmpty
        }

        return false
    }

    func downloadMenuAction(
        for item: BaseItemDto,
        childIDs: [String]? = nil,
        isOnline: Bool
    ) -> MediaDownloadMenuAction? {
        guard item.canDownloadInLibrary, let itemID = item.id else { return nil }

        if item.type == .series || item.type == .boxSet || item.type == .playlist {
            if isContainerDownloaded(item: item, childIDs: childIDs) {
                return .remove
            }
            if isGroupDownloading(groupID: itemID) {
                return .cancel
            }
            return isOnline ? .download : nil
        }

        if isDownloaded(id: itemID) {
            return .remove
        }
        if isDownloading(id: itemID) {
            return .cancel
        }
        return isOnline ? .download : nil
    }
}

// MARK: - Playback Progress & Metadata Sync

extension DownloadManager {
    public func updateProgress(for itemID: String, positionTicks: Int, totalTicks: Int?) {
        guard var downloadItem = downloads[itemID] else { return }
        downloadItem.item.updateProgress(positionTicks: positionTicks, totalTicks: totalTicks)
        downloads[itemID] = downloadItem
        markCompletedSnapshotMetadataDirty()
        saveIndex()
    }

    /// Applies server-reported user data to downloaded items so their progress and favorite state
    /// always match the server.
    public func applyUserData(_ dtos: [UserItemDataDto]) {
        var changed = false

        for dto in dtos {
            let itemID = dto.itemID ?? dto.key
            guard var downloadItem = downloads[itemID] else { continue }
            downloadItem.item.userData = dto
            downloads[itemID] = downloadItem
            changed = true
        }

        if changed {
            markCompletedSnapshotMetadataDirty()
            saveIndex()
        }
    }
}
