//
//  Downloads.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/2/26.
//

import Foundation
import JellyfinAPI

// MARK: - Download State & Actions

extension MediaDetailViewModel {

    enum DownloadAlertAction {
        case cancel
        case delete
    }

    var isShowFullyDownloaded: Bool {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .series, let showID = item.id else { return false }

        if !episodes.isEmpty {
            return episodes.allSatisfy { epID in
                dm.isDownloaded(id: epID)
            }
        }

        let total = item.recursiveItemCount ?? (library[showID]?.recursiveItemCount)
        if let total, total > 0 {
            let downloadedCount = dm.completedDownloads.filter {
                $0.item.seriesID == showID || $0.item.parentBackdropItemID == showID
            }.count
            return downloadedCount >= total
        }

        return false
    }

    var isShowDownloading: Bool {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .series, let showID = item.id else { return false }
        return dm.activeDownloads.contains(where: { $0.group?.id == showID })
    }

    var isCollectionFullyDownloaded: Bool {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .boxSet, let _ = item.id else { return false }
        guard !collectionItems.isEmpty else { return false }
        return collectionItems.allSatisfy { id in
            dm.isDownloaded(id: id)
        }
    }

    var isCollectionDownloading: Bool {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .boxSet, let collectionID = item.id else { return false }
        return dm.activeDownloads.contains(where: { $0.group?.id == collectionID })
    }

    var collectionDownloadProgress: Double {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .boxSet, let collectionID = item.id else { return 0 }
        let downloading = dm.activeDownloads.filter {
            $0.group?.id == collectionID
        }
        guard !downloading.isEmpty else { return 0 }

        let completed = dm.completedDownloads.filter {
            $0.group?.id == collectionID
        }
        let totalCount = downloading.count + completed.count
        guard totalCount > 0 else { return 0 }

        let totalProgress = Double(completed.count) + downloading.reduce(0.0) { $0 + $1.progress }
        return totalProgress / Double(totalCount)
    }

    var isPlaylistFullyDownloaded: Bool {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .playlist, item.id != nil else { return false }
        guard !playlistItems.isEmpty else { return false }
        return Set(playlistItems).allSatisfy { id in
            dm.isDownloaded(id: id)
        }
    }

    var isPlaylistDownloading: Bool {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .playlist, let playlistID = item.id else { return false }
        return dm.activeDownloads.contains(where: { $0.group?.id == playlistID })
    }

    var playlistDownloadProgress: Double {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .playlist, let playlistID = item.id else { return 0 }
        let downloading = dm.activeDownloads.filter {
            $0.group?.id == playlistID
        }
        guard !downloading.isEmpty else { return 0 }

        let completed = dm.completedDownloads.filter {
            $0.group?.id == playlistID
        }
        let totalCount = downloading.count + completed.count
        guard totalCount > 0 else { return 0 }

        let totalProgress = Double(completed.count) + downloading.reduce(0.0) { $0 + $1.progress }
        return totalProgress / Double(totalCount)
    }

    var episodesLeft: Int? {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .series, let showID = item.id else { return nil }
        let count = dm.activeDownloads.filter {
            $0.group?.id == showID
        }.count
        return count > 0 ? count : nil
    }

    var showDownloadProgress: Double {
        let dm = self.downloadManager
        guard let item = displayItem, item.type == .series, let showID = item.id else { return 0 }

        let downloading = dm.activeDownloads.filter {
            $0.group?.id == showID
        }
        guard !downloading.isEmpty else { return 0 }

        let completed = dm.completedDownloads.filter {
            $0.group?.id == showID
        }
        let totalCount = downloading.count + completed.count
        guard totalCount > 0 else { return 0 }

        let totalProgress = Double(completed.count) + downloading.reduce(0.0) { $0 + $1.progress }
        return totalProgress / Double(totalCount)
    }

    var isDetailDownloaded: Bool {
        if displayItem?.type == .series {
            return isShowFullyDownloaded
        } else if displayItem?.type == .boxSet {
            return isCollectionFullyDownloaded
        } else if displayItem?.type == .playlist {
            return isPlaylistFullyDownloaded
        }
        let playable = playableItem()
        return downloadManager.isDownloaded(id: playable.id ?? "")
    }

    var isDetailDownloading: Bool {
        if displayItem?.type == .series {
            return isShowDownloading
        } else if displayItem?.type == .boxSet {
            return isCollectionDownloading
        } else if displayItem?.type == .playlist {
            return isPlaylistDownloading
        }
        let playable = playableItem()
        return downloadManager.isDownloading(id: playable.id ?? "")
    }

    var detailDownloadProgress: Double {
        if displayItem?.type == .series {
            return showDownloadProgress
        } else if displayItem?.type == .boxSet {
            return collectionDownloadProgress
        } else if displayItem?.type == .playlist {
            return playlistDownloadProgress
        }
        let playable = playableItem()
        return downloadManager.progress(for: playable.id ?? "") ?? 0.0
    }

    @discardableResult
    func handleDownloadTap() -> DownloadAlertAction? {
        let dm = self.downloadManager
        let currentClient = self.client ?? serverViewModel?.client
        let action: DownloadAlertAction?
        if displayItem?.type == .series {
            if isShowFullyDownloaded {
                action = .delete
            } else if isShowDownloading {
                action = .cancel
            } else if let currentClient {
                let uncompletedEpisodes: [BaseItemDto] = episodes.compactMap { epID in
                    guard !dm.isDownloaded(id: epID) && !dm.isDownloading(id: epID) else { return nil }
                    return library[epID]
                }
                let groupInfo = DownloadGroupInfo(
                    id: displayItem?.id ?? "",
                    title: displayItem?.name ?? "Show",
                    type: .show,
                    primaryImageTag: displayItem?.imageTags?["Primary"]
                )
                dm.startDownloads(items: uncompletedEpisodes, client: currentClient, group: groupInfo)
                action = nil
            } else {
                action = nil
            }
        } else if displayItem?.type == .boxSet {
            if isCollectionFullyDownloaded {
                action = .delete
            } else if isCollectionDownloading {
                action = .cancel
            } else if let currentClient {
                let collectionID = displayItem?.id ?? ""
                let collectionName = displayItem?.name ?? "Collection"
                let groupInfo = DownloadGroupInfo(
                    id: collectionID,
                    title: collectionName,
                    type: .collection,
                    primaryImageTag: displayItem?.imageTags?["Primary"]
                )
                let startItems: ([String]) -> Void = { ids in
                    let uncompletedItems: [BaseItemDto] = ids.compactMap { itemID in
                        guard !dm.isDownloaded(id: itemID), !dm.isDownloading(id: itemID) else { return nil }
                        return self.library[itemID]
                    }
                    dm.startDownloads(items: uncompletedItems, client: currentClient, group: groupInfo)
                }

                if collectionItems.isEmpty {
                    Task {
                        await self.loadCollectionItems(client: currentClient, userID: nil)
                        startItems(self.collectionItems)
                    }
                } else {
                    startItems(collectionItems)
                }
                action = nil
            } else {
                action = nil
            }
        } else if displayItem?.type == .playlist {
            if isPlaylistFullyDownloaded {
                action = .delete
            } else if isPlaylistDownloading {
                action = .cancel
            } else if let currentClient {
                let playlistID = displayItem?.id ?? ""
                let playlistName = displayItem?.name ?? "Playlist"
                let groupInfo = DownloadGroupInfo(
                    id: playlistID,
                    title: playlistName,
                    type: .playlist,
                    primaryImageTag: displayItem?.imageTags?["Primary"]
                )
                let startItems: ([String]) -> Void = { ids in
                    var seen = Set<String>()
                    let uncompletedItems: [BaseItemDto] = ids.compactMap { itemID in
                        guard seen.insert(itemID).inserted else { return nil }
                        guard !dm.isDownloaded(id: itemID), !dm.isDownloading(id: itemID) else { return nil }
                        return self.library[itemID]
                    }
                    dm.startDownloads(items: uncompletedItems, client: currentClient, group: groupInfo)
                }

                if playlistItems.isEmpty {
                    Task {
                        await self.loadPlaylistItems(client: currentClient, userID: nil)
                        startItems(self.playlistItems)
                    }
                } else {
                    startItems(playlistItems)
                }
                action = nil
            } else {
                action = nil
            }
        } else {
            let playable = playableItem()
            if let itemID = playable.id {
                if dm.isDownloaded(id: itemID) {
                    action = .delete
                } else if dm.isDownloading(id: itemID) {
                    action = .cancel
                } else if let currentClient {
                    dm.startDownload(item: playable, client: currentClient, group: nil)
                    action = nil
                } else {
                    action = nil
                }
            } else {
                action = nil
            }
        }
        self.downloadAlertAction = action
        return action
    }

    func cancelDownload() {
        let dm = self.downloadManager
        if displayItem?.type == .series {
            guard let showID = displayItem?.id else { return }
            let idsToCancel = dm.activeDownloads
                .filter { $0.group?.id == showID }
                .map(\.id)
            dm.cancelDownloads(ids: idsToCancel)
        } else if displayItem?.type == .boxSet {
            guard let collectionID = displayItem?.id else { return }
            let idsToCancel = dm.activeDownloads
                .filter { $0.group?.id == collectionID }
                .map(\.id)
            dm.cancelDownloads(ids: idsToCancel)
        } else if displayItem?.type == .playlist {
            guard let playlistID = displayItem?.id else { return }
            let idsToCancel = dm.activeDownloads
                .filter { $0.group?.id == playlistID }
                .map(\.id)
            dm.cancelDownloads(ids: idsToCancel)
        } else if let itemID = playableItem().id {
            dm.cancelDownload(id: itemID)
        }
    }

    func deleteDownload() {
        let dm = self.downloadManager
        if displayItem?.type == .series {
            guard let showID = displayItem?.id else { return }
            let episodeIDs = Set(episodes)
            let idsToDelete = dm.completedDownloads
                .filter {
                    $0.group?.id == showID ||
                    $0.item.seriesID == showID ||
                    $0.item.parentBackdropItemID == showID ||
                    episodeIDs.contains($0.id)
                }
                .map(\.id)
            dm.deleteDownloads(ids: idsToDelete)
        } else if displayItem?.type == .boxSet {
            guard let collectionID = displayItem?.id else { return }
            let collectionItemIDs = Set(collectionItems)
            let idsToDelete = dm.completedDownloads
                .filter {
                    $0.group?.id == collectionID ||
                    collectionItemIDs.contains($0.id)
                }
                .map(\.id)
            dm.deleteDownloads(ids: idsToDelete)
        } else if displayItem?.type == .playlist {
            guard let playlistID = displayItem?.id else { return }
            let playlistItemIDs = Set(playlistItems)
            let idsToDelete = dm.completedDownloads
                .filter {
                    $0.group?.id == playlistID ||
                    playlistItemIDs.contains($0.id)
                }
                .map(\.id)
            dm.deleteDownloads(ids: idsToDelete)
        } else if let itemID = playableItem().id {
            dm.deleteDownload(id: itemID)
        }
    }

    func downloadAlertItemName() -> String {
        if displayItem?.type == .series || displayItem?.type == .boxSet || displayItem?.type == .playlist {
            return displayItem?.name ?? "this item"
        }
        let playable = playableItem()
        return playable.name ?? "this item"
    }
}
