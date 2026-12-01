//
//  MediaDetailViewModel+Downloads.swift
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

    private var isContainerDownloadType: Bool {
        displayItem?.type == .series || displayItem?.type == .boxSet || displayItem?.type == .playlist
    }

    private var detailDownloadTarget: BaseItemDto? {
        if isContainerDownloadType {
            return displayItem
        }
        return playableItem()
    }

    private var detailDownloadChildIDs: [String]? {
        switch displayItem?.type {
        case .series:
            return episodes.isEmpty ? nil : episodes
        case .boxSet:
            return collectionItems.isEmpty ? nil : collectionItems
        case .playlist:
            return playlistItems.isEmpty ? nil : playlistItems
        default:
            return nil
        }
    }

    private var preloadedDownloadChildren: [BaseItemDto]? {
        switch displayItem?.type {
        case .series:
            let items = episodes.compactMap { library[$0] }
            return items.isEmpty ? nil : items
        case .boxSet:
            let items = collectionItems.compactMap { library[$0] }
            return items.isEmpty ? nil : items
        case .playlist:
            return playlistEntries.isEmpty ? nil : playlistEntries
        default:
            return nil
        }
    }

    func detailDownloadMenuAction(isOnline: Bool? = nil) -> MediaDownloadMenuAction? {
        guard let target = detailDownloadTarget else { return nil }
        return downloadManager.downloadMenuAction(
            for: target,
            childIDs: detailDownloadChildIDs,
            isOnline: isOnline ?? NetworkMonitor.shared.isConnected
        )
    }

    @discardableResult
    func handleDownloadTap() -> DownloadAlertAction? {
        let action: DownloadAlertAction?
        switch detailDownloadMenuAction() {
        case .remove:
            action = .delete
        case .cancel:
            action = .cancel
        case .download:
            if let target = detailDownloadTarget,
               let currentClient = self.client ?? serverViewModel?.client {
                let userID = serverViewModel?.currentUser?.id
                downloadManager.startDownload(
                    for: target,
                    preloadedChildren: preloadedDownloadChildren,
                    client: currentClient,
                    userID: userID
                )
            }
            action = nil
        case nil:
            action = nil
        }
        self.downloadAlertAction = action
        return action
    }

    func cancelDownload() {
        guard let target = detailDownloadTarget else { return }
        downloadManager.cancelDownloads(for: target)
    }

    func deleteDownload() {
        guard let target = detailDownloadTarget else { return }
        downloadManager.deleteDownloads(for: target, childIDs: detailDownloadChildIDs ?? [])
    }

    func downloadAlertItemName() -> String {
        if isContainerDownloadType {
            return displayItem?.name ?? "this item"
        }
        return playableItem().name ?? "this item"
    }
}
