//
//  Manager+Queries.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/8/26.
//

import Foundation
import JellyfinAPI

// MARK: - Queue & Progress Queries

extension DownloadManager {
    public var allLeaves: [DownloadEntry] {
        queue.flatMap(\.leaves)
    }

    public var activeEntries: [DownloadEntry] {
        queue.filter(\.hasActiveOrFailed)
    }

    public var activeLeaves: [DownloadEntry] {
        queue.flatMap(\.activeLeaves)
    }

    public var completedLeaves: [DownloadEntry] {
        allLeaves
            .filter { $0.status == .completed && storage.fileExists(for: $0.fileName) }
            .sorted { ($0.dateCompleted ?? $0.dateAdded) > ($1.dateCompleted ?? $1.dateAdded) }
    }

    public var hasActiveDownloads: Bool {
        !activeLeaves.isEmpty
    }

    public var hasCompletedDownloads: Bool {
        !completedItemIDs.isEmpty
    }

    public func progress(for id: String) -> TransferProgress {
        if let active = progress[id] { return active }
        if let leaf = leafEntry(for: id)?.entry, leaf.status == .completed {
            return TransferProgress(fraction: 1.0, bytesWritten: leaf.totalBytes, totalBytes: leaf.totalBytes)
        }
        return TransferProgress()
    }

    public func progress(for entry: DownloadEntry) -> Double {
        let leaves = entry.leaves
        guard !leaves.isEmpty else { return 0 }
        return leaves.reduce(0.0) { $0 + progress(for: $1.id).fraction } / Double(leaves.count)
    }

    public var currentPresentation: (state: DownloadActivityAttributes.ContentState, posterURL: URL?) {
        let active = activeLeaves
        guard !active.isEmpty else {
            return (
                DownloadActivityAttributes.ContentState(
                    stateKind: .multiple,
                    title: "Downloads Complete",
                    subtitleLeftText: "100%",
                    subtitle: "All items ready offline",
                    detailText: "100%",
                    progress: 1.0,
                    itemsRemaining: 0,
                    totalItems: completedItemIDs.count,
                    status: .completed,
                    isSingleElement: false
                ),
                nil
            )
        }

        let entries = activeEntries
        let library = LibraryViewModel.shared

        if entries.count == 1, let single = entries.first {
            if single.isGroup {
                let frac = progress(for: single)
                let percent = Int(frac * 100)
                let left = single.activeLeaves.count
                let leftText = left == 1 ? "1 item left" : "\(left) items left"
                let rightText = "\(percent)%"
                let status = single.status
                return (
                    DownloadActivityAttributes.ContentState(
                        stateKind: .group,
                        title: single.displayTitle(using: library),
                        subtitleLeftText: leftText,
                        subtitleLeftIcon: status.icon,
                        subtitleRightText: rightText,
                        subtitle: leftText,
                        detailText: "\(leftText) • \(rightText)",
                        progress: frac,
                        itemsRemaining: left,
                        totalItems: single.leaves.count,
                        status: status,
                        isSingleElement: true,
                        isEpisode: false
                    ),
                    single.artworkURL(client: client, library: library)
                )
            } else {
                let isEp = single.isEpisode(using: library)
                let itemProgress = progress(for: single.id)
                let leftText = single.statusText(progress: itemProgress)
                let rightText = "\(Int(itemProgress.fraction * 100))%"
                return (
                    DownloadActivityAttributes.ContentState(
                        stateKind: isEp ? .episode : .movie,
                        title: single.displayTitle(using: library),
                        subtitleLeftText: leftText,
                        subtitleLeftIcon: single.status.icon,
                        subtitleRightText: rightText,
                        subtitle: leftText,
                        detailText: "\(leftText) • \(rightText)",
                        progress: itemProgress.fraction,
                        itemsRemaining: 1,
                        totalItems: 1,
                        status: single.status,
                        isSingleElement: true,
                        isEpisode: isEp
                    ),
                    single.artworkURL(client: client, library: library)
                )
            }
        }

        let avg = active.reduce(0.0) { $0 + progress(for: $1.id).fraction } / Double(active.count)
        let percentText = "\(Int(avg * 100))%"
        let title = "\(active.count) items"
        return (
            DownloadActivityAttributes.ContentState(
                stateKind: .multiple,
                title: title,
                subtitleLeftText: percentText,
                subtitle: title,
                detailText: percentText,
                progress: avg,
                itemsRemaining: active.count,
                totalItems: allLeaves.count,
                status: DownloadStatus(active.map(\.status)),
                isSingleElement: false,
                isEpisode: false
            ),
            nil
        )
    }
}

// MARK: - Categorized Completed Media (via LibraryViewModel)

extension DownloadManager {
    private var completedLibraryItems: [BaseItemDto] {
        completedLeaves.compactMap { LibraryViewModel.shared[$0.id] }
    }

    public var downloadedMovies: [BaseItemDto] {
        completedLibraryItems.filter {
            $0.type == .movie || ($0.type != .series && $0.type != .episode && $0.type != .boxSet && $0.type != .playlist && $0.seriesName == nil)
        }
    }

    public var downloadedShows: [BaseItemDto] {
        var shows: [BaseItemDto] = []
        var seenIDs = Set<String>()

        for item in completedLibraryItems where item.type == .series {
            if let id = item.id, seenIDs.insert(id).inserted {
                shows.append(item)
            }
        }
        for episode in completedLibraryItems where episode.type == .episode || episode.seriesName != nil {
            guard let seriesID = episode.seriesID ?? episode.parentBackdropItemID,
                  seenIDs.insert(seriesID).inserted else { continue }
            let series = LibraryViewModel.shared[seriesID] ?? BaseItemDto(
                id: seriesID,
                name: episode.seriesName,
                type: .series
            )
            shows.append(series)
        }
        return shows
    }

    public var downloadedEpisodes: [BaseItemDto] {
        completedLibraryItems.filter { $0.type == .episode || $0.seriesName != nil }
    }

    public var downloadedCollections: [BaseItemDto] {
        downloadedGroupItems(ofKind: .boxSet)
    }

    public var downloadedPlaylists: [BaseItemDto] {
        downloadedGroupItems(ofKind: .playlist)
    }

    private func downloadedGroupItems(ofKind kind: BaseItemKind) -> [BaseItemDto] {
        var items: [BaseItemDto] = []
        var seenIDs = Set<String>()

        for entry in queue where entry.isGroup {
            let hasCompletedChild = entry.leaves.contains { completedItemIDs.contains($0.id) }
            guard hasCompletedChild,
                  let item = LibraryViewModel.shared[entry.id],
                  item.type == kind,
                  seenIDs.insert(entry.id).inserted else { continue }
            items.append(item)
        }

        for item in completedLibraryItems where item.type == kind {
            if let id = item.id, seenIDs.insert(id).inserted {
                items.append(item)
            }
        }

        return items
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

    public func isGroupDownloading(groupID: String) -> Bool {
        activeGroupIDs.contains(groupID)
    }

    public func localFileURL(for id: String) -> URL? {
        guard let leaf = leafEntry(for: id)?.entry else { return nil }
        return storage.localFileURL(for: leaf.fileName)
    }

    public func playableLocalFileURL(for id: String) -> URL? {
        #if DEBUG
        if DebugSettings.shared.forceStreamFallback { return nil }
        #endif
        guard let leaf = leafEntry(for: id)?.entry,
              leaf.status == .completed,
              let url = localFileURL(for: id),
              ApplePlayableContainer.canPlay(url: url) else { return nil }
        return url
    }

    public func isContainerDownloaded(item: BaseItemDto, childIDs: [String]? = nil) -> Bool {
        guard let itemID = item.id, !itemID.isEmpty else { return false }

        if let childIDs {
            guard !childIDs.isEmpty else { return false }
            return childIDs.allSatisfy(isDownloaded(id:))
        }

        let library = LibraryViewModel.shared
        if item.type == .series {
            let total = item.recursiveItemCount ?? library[itemID]?.recursiveItemCount
            if let total, total > 0 {
                let count = completedLeaves.filter { leaf in
                    let ep = library[leaf.id]
                    return ep?.seriesID == itemID || ep?.parentBackdropItemID == itemID
                }.count
                return count >= total
            }
            return false
        }

        if item.type == .boxSet || item.type == .playlist {
            let groupCompletedCount = queue.first(where: { $0.id == itemID })?.completedLeaves.count ?? 0
            if let total = item.childCount ?? library[itemID]?.childCount, total > 0 {
                return groupCompletedCount >= total
            }
            return groupCompletedCount > 0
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
            if isContainerDownloaded(item: item, childIDs: childIDs) { return .remove }
            if isGroupDownloading(groupID: itemID) { return .cancel }
            return isOnline ? .download : nil
        }

        if isDownloaded(id: itemID) { return .remove }
        if isDownloading(id: itemID) { return .cancel }
        return isOnline ? .download : nil
    }
}
