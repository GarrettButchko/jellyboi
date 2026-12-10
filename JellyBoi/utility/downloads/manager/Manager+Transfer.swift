//
//  Manager+Transfer.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/8/26.
//

import Foundation
import JellyfinAPI
import LoggingKit
import SDWebImage
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Enqueue, Queue Processing, Cancellation & Deletion

extension DownloadManager {
    public func startDownload(
        for item: BaseItemDto,
        preloadedChildren: [BaseItemDto]? = nil,
        client: JellyfinClient,
        userID: String?
    ) {
        guard item.canDownloadInLibrary, let itemID = item.id else { return }
        DownloadNotificationManager.shared.requestAuthorizationIfNeeded()
        self.client = client

        let isContainer = item.type == .series || item.type == .boxSet || item.type == .playlist
        guard isContainer else {
            LibraryViewModel.shared.cacheOfflineItems([item])
            enqueueItems([item], groupID: nil, client: client)
            return
        }

        let handleChildren: ([BaseItemDto]) -> Void = { [weak self] children in
            guard let self else { return }
            var seen = Set<String>()
            let uncompleted = children.filter { child in
                guard let childID = child.id, seen.insert(childID).inserted else { return false }
                return !self.isDownloaded(id: childID) && !self.isDownloading(id: childID)
            }
            guard !uncompleted.isEmpty else { return }
            LibraryViewModel.shared.cacheOfflineItems([item] + uncompleted)
            self.enqueueItems(uncompleted, groupID: itemID, client: client)
        }

        if let preloadedChildren, !preloadedChildren.isEmpty {
            handleChildren(preloadedChildren)
            return
        }

        if item.type == .series {
            let cachedEpisodes = LibraryViewModel.shared.episodes(forSeriesID: itemID)
            if !cachedEpisodes.isEmpty {
                handleChildren(cachedEpisodes)
                return
            }
        }

        Task { @MainActor in
            let fetched: [BaseItemDto]
            switch item.type {
            case .series:
                fetched = await client.fetchEpisodesOrEmpty(seriesID: itemID, userID: userID)
            case .boxSet:
                fetched = await client.fetchCollectionItemsOrEmpty(collectionID: itemID, userID: userID)
            case .playlist:
                fetched = await client.fetchPlaylistItemsOrEmpty(playlistID: itemID, userID: userID)
            default:
                fetched = []
            }
            for child in fetched {
                if let childID = child.id {
                    LibraryViewModel.shared[childID] = child
                }
            }
            handleChildren(fetched)
        }
    }

    private func enqueueItems(_ items: [BaseItemDto], groupID: String?, client: JellyfinClient) {
        var addedLeaves: [DownloadEntry] = []

        for item in items {
            guard let itemID = item.id else { continue }
            if let existing = leafEntry(for: itemID)?.entry {
                if existing.status == .completed, localFileURL(for: itemID) != nil { continue }
                if existing.status != .failed { continue }
                // Re-queue failed leaf in place
                mutateLeaf(id: itemID) { $0.info?.resetForQueue() }
                progress[itemID] = TransferProgress()
                prefetchArtwork(for: item, itemID: itemID, client: client)
                continue
            }

            let rawContainer = item.container?.lowercased() ?? "mp4"
            let safeContainer = rawContainer.isEmpty ? "mp4" : rawContainer
            let finalContainer = ApplePlayableContainer.supports(safeContainer) ? safeContainer : "mp4"
            let leaf = DownloadEntry(
                id: itemID,
                info: DownloadInfo(fileName: "\(itemID).\(finalContainer)")
            )
            addedLeaves.append(leaf)
            prefetchArtwork(for: item, itemID: itemID, client: client)
        }

        if !addedLeaves.isEmpty {
            if let groupID {
                if let idx = queue.firstIndex(where: { $0.id == groupID && $0.isGroup }) {
                    queue[idx].children?.append(contentsOf: addedLeaves)
                } else {
                    queue.append(DownloadEntry(id: groupID, children: addedLeaves))
                }
                if let groupItem = LibraryViewModel.shared[groupID],
                   let groupURL = groupItem.posterURL(client: client, parameters: .poster(tag: groupItem.imageTags?["Primary"])) {
                    Task { @MainActor in
                        _ = await SDWebImageManager.shared.loadImageAsync(
                            for: groupURL,
                            options: [.continueInBackground, .lowPriority]
                        )
                    }
                }
            } else {
                queue.append(contentsOf: addedLeaves)
            }
        }

        saveIndex()
        processQueue()
        updateLiveActivity(force: true)
    }

    private func prefetchArtwork(for item: BaseItemDto, itemID: String, client: JellyfinClient) {
        let primaryTag = item.imageTags?["Primary"]
        if let cardPosterURL = client.itemImageURL(itemID: itemID, parameters: .poster(tag: primaryTag)) {
            cacheLiveActivityThumbnail(for: cardPosterURL, forceActivityUpdate: true)
        }
        if let detailPosterURL = client.itemImageURL(itemID: itemID, parameters: .detailPoster(tag: primaryTag)) {
            Task { @MainActor in
                _ = await SDWebImageManager.shared.loadImageAsync(
                    for: detailPosterURL,
                    options: [.continueInBackground, .lowPriority]
                )
            }
        }
    }

    func processQueue(prioritizing preferredID: String? = nil) {
        if let activeID = activeDownloadingID {
            if let task = activeTasks[activeID], task.state == .running {
                return
            } else if activeTasks[activeID] == nil {
                activeDownloadingID = nil
            }
        }
        guard activeDownloadingID == nil, !isWaitingForRetry else { return }

        while let nextLeaf = nextQueuedLeaf(prioritizing: preferredID) {
            let nextID = nextLeaf.id
            storage.deleteFile(fileName: nextLeaf.fileName)

            if let resumeData = resumeDataMap.removeValue(forKey: nextID) {
                let task = session.downloadTask(withResumeData: resumeData)
                startDownloadTask(task, for: nextLeaf, action: "Resumed")
                return
            }

            guard let client = getOrRestoreClient() else {
                AppLogger.warning("Cannot start queued download for \(nextID): No JellyfinClient available")
                return
            }

            let downloadPath = Paths.getDownload(itemID: nextID)
            guard let downloadURL = client.url(with: downloadPath, queryAPIKey: true) else {
                mutateLeaf(id: nextID) { leaf in
                    leaf.info?.status = .failed
                    leaf.info?.errorMessage = "Failed to construct download URL."
                }
                saveIndex()
                AppLogger.error("Failed to construct download URL for queued item \(nextID)")
                continue
            }

            var request = URLRequest(url: downloadURL)
            request.setValue(JellyfinAuthorization.header(for: client), forHTTPHeaderField: "Authorization")

            let task = session.downloadTask(with: request)
            startDownloadTask(task, for: nextLeaf, action: "Started")
            return
        }
    }

    private func startDownloadTask(_ task: URLSessionDownloadTask, for leaf: DownloadEntry, action: String) {
        let itemID = leaf.id
        task.taskDescription = itemID
        activeTasks[itemID] = task
        activeDownloadingID = itemID

        mutateLeaf(id: itemID) { $0.info?.resetForQueue(status: .downloading) }
        saveIndex()
        task.resume()
        AppLogger.info("\(action) sequential download for '\(leaf.displayTitle())' (ID: \(itemID))")
        updateLiveActivity(force: true)
    }

    private func nextQueuedLeaf(prioritizing preferredID: String?) -> DownloadEntry? {
        if let preferredID, let leaf = leafEntry(for: preferredID)?.entry, leaf.status == .queued {
            return leaf
        }
        return allLeaves.first { $0.status == .queued }
    }

    public func resumeDownload(id: String, client: JellyfinClient? = nil) {
        if let client { self.client = client }
        guard let leaf = leafEntry(for: id)?.entry,
              leaf.status != .completed,
              leaf.status != .downloading,
              leaf.status != .converting,
              leaf.status != .finalizing else { return }

        mutateLeaf(id: id) { $0.info?.resetForQueue() }
        progress[id] = TransferProgress()
        saveIndex()
        processQueue()
        updateLiveActivity(force: true)
        AppLogger.info("Enqueued resumed download for item \(id)")
    }

    public func cancelDownloads(for item: BaseItemDto) {
        guard let itemID = item.id else { return }
        if item.type == .series || item.type == .boxSet || item.type == .playlist {
            let library = LibraryViewModel.shared
            let ids = queue.flatMap { entry -> [String] in
                if entry.id == itemID { return entry.activeLeaves.map(\.id) }
                return entry.activeLeaves.filter {
                    library[$0.id]?.resolvedSeriesID == itemID
                }.map(\.id)
            }
            cancelDownloads(ids: ids)
        } else {
            cancelDownload(id: itemID)
        }
    }

    public func deleteDownloads(for item: BaseItemDto, childIDs: [String] = []) {
        guard let itemID = item.id else { return }
        if item.type == .series || item.type == .boxSet || item.type == .playlist {
            let childSet = Set(childIDs)
            let library = LibraryViewModel.shared
            let ids = queue.flatMap { entry -> [String] in
                if entry.id == itemID { return entry.completedLeaves.map(\.id) }
                return entry.completedLeaves.filter { leaf in
                    childSet.contains(leaf.id) ||
                    (item.type == .series && library[leaf.id]?.resolvedSeriesID == itemID)
                }.map(\.id)
            }
            deleteDownloads(ids: ids)
        } else {
            deleteDownload(id: itemID)
        }
    }

    public func cancelDownloads(ids: [String]) {
        let idSet = Set(ids)
        guard !idSet.isEmpty else { return }

        for id in idSet {
            clearTransferState(for: id, cancelTask: true, clearResumeData: true)
            if let leaf = leafEntry(for: id)?.entry {
                storage.deleteFile(fileName: leaf.fileName)
            }
            storage.deleteAllFiles(for: id)
        }

        removeEntries(matching: idSet)
        let keptIDs = Set(queue.flatMap { [$0.id] + $0.leaves.map(\.id) })
        LibraryViewModel.shared.pruneOfflineCache(keepingIDs: keptIDs)

        saveIndex()
        processQueue()
        if activeLeaves.isEmpty {
            DownloadActivityCoordinator.shared.cancel()
        } else {
            updateLiveActivity(force: true)
        }
        AppLogger.info("Cancelled \(idSet.count) download(s)")
    }

    public func cancelDownload(id: String) {
        cancelDownloads(ids: [id])
    }

    public func deleteDownloads(ids: [String]) {
        cancelDownloads(ids: ids)
    }

    public func deleteDownload(id: String) {
        cancelDownloads(ids: [id])
    }

    public func deleteAllDownloads() {
        activeTasks.values.forEach { $0.cancel() }
        activeTasks.removeAll()
        activeDownloadingID = nil
        isWaitingForRetry = false
        resumeDataMap.removeAll()
        retryAttempts.removeAll()
        progress.removeAll()
        progressTracker.clearAll()

        storage.deleteAllDownloadedFiles()

        queue.removeAll()
        LibraryViewModel.shared.pruneOfflineCache(keepingIDs: [])
        saveIndex()
        DownloadActivityCoordinator.shared.cancel()
        AppLogger.info("Deleted all downloads and files")
    }

    private func removeEntries(matching ids: Set<String>) {
        queue = queue.compactMap { entry in
            if entry.isGroup {
                let remaining = (entry.children ?? []).filter { !ids.contains($0.id) }
                return remaining.isEmpty ? nil : DownloadEntry(id: entry.id, children: remaining)
            }
            return ids.contains(entry.id) ? nil : entry
        }
    }
}

// MARK: - Transfer & Post-Processing Callbacks

extension DownloadManager {
    func handleProgress(itemID: String, totalBytesWritten: Int64, totalBytesExpected: Int64) {
        let now = Date().timeIntervalSince1970
        guard !progressTracker.shouldThrottleDownload(
            itemID: itemID,
            now: now,
            totalBytesWritten: totalBytesWritten,
            totalBytesExpected: totalBytesExpected
        ) else { return }

        guard let leaf = leafEntry(for: itemID)?.entry else { return }
        if leaf.status != .downloading {
            mutateLeaf(id: itemID) { $0.info?.status = .downloading }
            refreshDerivedState()
        }

        let calc = progressTracker.calculateDownloadProgress(
            itemID: itemID,
            now: now,
            totalBytesWritten: totalBytesWritten,
            totalBytesExpected: totalBytesExpected
        )
        var current = progress[itemID] ?? TransferProgress()
        current.bytesWritten = totalBytesWritten
        if totalBytesExpected > 0 {
            current.totalBytes = totalBytesExpected
            current.fraction = calc.progress
        }
        if let eta = calc.eta {
            current.eta = eta
        }
        progress[itemID] = current
        updateLiveActivity()
    }

    func handleCompleted(itemID: String, stagedLocation: URL) {
        guard let leaf = leafEntry(for: itemID)?.entry else {
            afterDownloadsRestore { [weak self] in
                guard let self else { return }
                guard self.leafEntry(for: itemID) != nil else {
                    try? FileManager.default.removeItem(at: stagedLocation)
                    return
                }
                self.handleCompleted(itemID: itemID, stagedLocation: stagedLocation)
            }
            return
        }

        let destinationURL = storage.downloadsDirectory.appendingPathComponent(leaf.fileName)
        let libraryItem = LibraryViewModel.shared[itemID]
        let rawContainer = libraryItem?.container?.lowercased() ?? ""
        let isRawNative = ApplePlayableContainer.supports(rawContainer)
        let itemTitle = leaf.displayTitle()
        let itemBytesDownloaded = progress[itemID]?.bytesWritten ?? 0
        let targetAspect = libraryItem?.mediaStreams?.first(where: { $0.type == .video })?.aspectRatio
            ?? libraryItem?.mediaSources?.compactMap(\.mediaStreams).flatMap { $0 }.first(where: { $0.type == .video })?.aspectRatio
            ?? libraryItem?.aspectRatio

        mutateLeaf(id: itemID) { entry in
            entry.info?.status = isRawNative ? .finalizing : .converting
        }
        let clampedFraction = min(max(progress[itemID]?.fraction ?? 0, 0), 1)
        var currentProgress = progress[itemID] ?? TransferProgress()
        currentProgress.fraction = clampedFraction
        currentProgress.eta = nil
        progress[itemID] = currentProgress
        refreshDerivedState()

        #if os(iOS)
        var backgroundTaskID = UIBackgroundTaskIdentifier.invalid
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "com.jellyboi.finalize-\(itemID)") {
            AppLogger.warning("Background task expired while post-processing '\(itemTitle)'")
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
        let capturedBackgroundTaskID = backgroundTaskID
        #endif

        Task.detached(priority: .utility) { [weak self] in
            defer {
                #if os(iOS)
                if capturedBackgroundTaskID != .invalid {
                    Task { @MainActor in
                        UIApplication.shared.endBackgroundTask(capturedBackgroundTaskID)
                    }
                }
                #endif
            }

            do {
                let fileSize = try await DownloadPostProcessor.processDownloadedFile(
                    itemTitle: itemTitle,
                    tempLocation: stagedLocation,
                    destinationURL: destinationURL,
                    rawContainer: rawContainer,
                    targetAspect: targetAspect,
                    itemBytesDownloaded: itemBytesDownloaded,
                    onStateChange: { status in
                        Task { @MainActor [weak self] in
                            self?.updateState(itemID: itemID, status: status)
                        }
                    },
                    onProgress: { prog in
                        Task { @MainActor [weak self] in
                            self?.updateFinalizingProgress(itemID: itemID, progress: prog)
                        }
                    }
                )
                await MainActor.run { [weak self] in
                    self?.finishItemCompleted(itemID: itemID, fileSize: fileSize)
                }
            } catch {
                try? FileManager.default.removeItem(at: stagedLocation)
                try? FileManager.default.removeItem(at: destinationURL)
                await MainActor.run { [weak self] in
                    self?.finishItemFailed(itemID: itemID, error: error, context: "finalize downloaded file")
                }
            }
        }
    }

    func handleError(itemID: String, error: Error, resumeData: Data?) {
        guard let leaf = leafEntry(for: itemID)?.entry else {
            guard isRestoringDownloads else { return }
            let deferred = DeferredDownloadError(error)
            afterDownloadsRestore { [weak self] in
                guard let self, self.leafEntry(for: itemID) != nil else { return }
                self.handleError(itemID: itemID, error: deferred.value, resumeData: resumeData)
            }
            return
        }

        if leaf.status == .completed {
            if let resumeData { resumeDataMap[itemID] = resumeData }
            return
        }

        let nsError = error as NSError
        let isCancelled = (error as? URLError)?.code == .cancelled ||
            (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)

        if let resumeData { resumeDataMap[itemID] = resumeData }
        activeTasks.removeValue(forKey: itemID)
        progressTracker.clear(itemID: itemID)
        if activeDownloadingID == itemID { activeDownloadingID = nil }

        if isCancelled {
            processQueue()
            return
        }

        let isTransient = nsError.domain == NSURLErrorDomain && [
            NSURLErrorNetworkConnectionLost,
            NSURLErrorTimedOut,
            NSURLErrorCannotConnectToHost,
            NSURLErrorNotConnectedToInternet,
            NSURLErrorDNSLookupFailed
        ].contains(nsError.code)

        let attempts = retryAttempts[itemID, default: 0]
        if isTransient && attempts < 5 {
            retryAttempts[itemID] = attempts + 1
            isWaitingForRetry = true
            mutateLeaf(id: itemID) { $0.info?.status = .downloading }
            saveIndex()
            let title = leaf.displayTitle()
            AppLogger.warning("Transient network error for '\(title)' (\(error.localizedDescription)). Retrying in \(attempts + 1)s (attempt \(attempts + 1)/5)...")

            let delay = Double(min(attempts + 1, 10))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self else { return }
                self.isWaitingForRetry = false
                guard self.leafEntry(for: itemID) != nil else { return }
                self.mutateLeaf(id: itemID) { $0.info?.status = .queued }
                self.processQueue(prioritizing: itemID)
            }
            return
        }

        finishItemFailed(itemID: itemID, error: error, context: "download")
    }

    private func updateState(itemID: String, status: DownloadStatus) {
        guard mutateLeaf(id: itemID, { $0.info?.status = status }) else { return }
        if status == .converting {
            progress[itemID]?.eta = nil
            progressTracker.startConversion(itemID: itemID)
        }
        refreshDerivedState()
        updateLiveActivity()
    }

    private func updateFinalizingProgress(itemID: String, progress rawProgress: Double) {
        guard let leaf = leafEntry(for: itemID)?.entry,
              leaf.status == .converting || leaf.status == .finalizing else { return }

        let current = progress[itemID] ?? TransferProgress()
        let result = progressTracker.calculateConversionProgress(
            itemID: itemID,
            progress: rawProgress,
            previousProgress: current.fraction,
            previousETA: current.eta
        )

        if result.shouldUpdate {
            var updated = current
            updated.fraction = result.progress
            if let eta = result.eta { updated.eta = eta }
            progress[itemID] = updated
            if leaf.status != .converting {
                mutateLeaf(id: itemID) { $0.info?.status = .converting }
            }
            updateLiveActivity()
        }
    }

    private func finishItemCompleted(itemID: String, fileSize: Int64) {
        guard let leaf = leafEntry(for: itemID)?.entry else { return }
        mutateLeaf(id: itemID) { entry in
            entry.info?.status = .completed
            entry.info?.totalBytes = fileSize
            entry.info?.dateCompleted = Date()
            entry.info?.errorMessage = nil
        }
        clearTransferState(for: itemID, clearResumeData: true)
        storage.markFileCreated(fileName: leaf.fileName)
        saveIndex()

        let remaining = activeLeaves
        let isLast = remaining.isEmpty
        let title = leaf.displayTitle()
        let seriesName = LibraryViewModel.shared[itemID]?.seriesName
        DownloadNotificationManager.shared.notifyItemCompleted(
            title: title,
            seriesName: seriesName,
            isLastItem: isLast,
            remainingCount: remaining.count
        )

        if isLast {
            DownloadActivityCoordinator.shared.finishAll(finalTitle: title)
        } else {
            updateLiveActivity(force: true)
        }
        AppLogger.success("Download and processing completed successfully for '\(title)'")
        processQueue()
    }

    private func finishItemFailed(itemID: String, error: Error, context: String) {
        guard let leaf = leafEntry(for: itemID)?.entry else { return }
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        mutateLeaf(id: itemID) { entry in
            entry.info?.status = .failed
            entry.info?.errorMessage = message
        }
        clearTransferState(for: itemID)
        storage.deleteFile(fileName: leaf.fileName)
        storage.deleteAllFiles(for: itemID)
        saveIndex()

        let title = leaf.displayTitle()
        DownloadNotificationManager.shared.notifyItemFailed(title: title, error: message)
        updateLiveActivity(force: true)
        AppLogger.error("Failed to \(context) '\(title)': \(error.localizedDescription)", error)
        processQueue()
    }

    private func clearTransferState(
        for itemID: String,
        cancelTask: Bool = false,
        clearResumeData: Bool = false
    ) {
        let task = activeTasks.removeValue(forKey: itemID)
        if cancelTask { task?.cancel() }
        if clearResumeData { resumeDataMap.removeValue(forKey: itemID) }
        retryAttempts.removeValue(forKey: itemID)
        progress.removeValue(forKey: itemID)
        progressTracker.clear(itemID: itemID)
        if activeDownloadingID == itemID { activeDownloadingID = nil }
    }
}
