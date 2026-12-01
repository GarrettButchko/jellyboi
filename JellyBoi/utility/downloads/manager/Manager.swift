//
//  Manager.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/8/26.
//

import Foundation
import Observation
import JellyfinAPI
import LoggingKit
import SDWebImage
#if canImport(UIKit)
import UIKit
#endif

/// Coordinates the sequential offline download pipeline: it owns the persisted download queue,
/// in-memory transfer progress, and the background URLSession that fetches media from the server.
@Observable
@MainActor
public final class DownloadManager: NSObject, URLSessionDownloadDelegate {
    public static let shared = DownloadManager()

    /// Single source of truth for all downloads (groups and standalone items), processed sequentially.
    public internal(set) var queue: [DownloadEntry] = []

    /// High-frequency in-memory transfer progress keyed by leaf item ID.
    /// Kept separate from `queue` so progress ticks never invalidate structural observers or hit disk.
    public internal(set) var progress: [String: TransferProgress] = [:]

    /// Item IDs whose downloads are completed and present on disk, refreshed only on status/queue changes.
    public internal(set) var completedItemIDs: Set<String> = []

    /// Item IDs currently queued, downloading, converting, or finalizing, refreshed only on status/queue changes.
    public internal(set) var downloadingItemIDs: Set<String> = []

    /// Group IDs that currently have active or failed downloads, refreshed only on status/queue changes.
    public internal(set) var activeGroupIDs: Set<String> = []

    public var client: JellyfinClient? {
        didSet {
            if client != nil {
                processQueue()
            }
        }
    }

    @ObservationIgnored let storage = DownloadStorage()
    @ObservationIgnored let progressTracker = DownloadProgressTracker()
    @ObservationIgnored var activeDownloadingID: String?
    @ObservationIgnored var isWaitingForRetry = false
    @ObservationIgnored var activeTasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored var resumeDataMap: [String: Data] = [:]
    @ObservationIgnored var retryAttempts: [String: Int] = [:]
    @ObservationIgnored var session: URLSession!
    @ObservationIgnored var cachedPosterThumbnails: [String: Data] = [:]
    @ObservationIgnored private var isSavingIndex = false
    @ObservationIgnored private var indexSavePending = false
    @ObservationIgnored private var backgroundCompletionHandlers: [String: () -> Void] = [:]
    @ObservationIgnored var isRestoringDownloads = false
    @ObservationIgnored private var restoreWaiters: [CheckedContinuation<Void, Never>] = []

    public var downloadsDirectory: URL { storage.downloadsDirectory }

    public override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: "com.jellyboi.downloadSession")
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 3600 * 6
        config.timeoutIntervalForRequest = 180
        let delegateQueue = OperationQueue()
        delegateQueue.name = "com.jellyboi.downloadQueue"
        delegateQueue.maxConcurrentOperationCount = 1
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)

        isRestoringDownloads = true
        let clientIsSet = client != nil
        Task {
            let canStartQueue = clientIsSet
                || KeychainStore.read(StoredSession.self, for: storedSessionKeychainKey) != nil
            let storage = self.storage
            let restored = await Task.detached(priority: .userInitiated) {
                let loaded = storage.loadIndex()
                let validFiles = Set(loaded.entries.flatMap { $0.leaves.map(\.fileName) })
                storage.cleanupOrphanedFiles(validFileNames: validFiles)
                return loaded
            }.value

            if !restored.migratedItems.isEmpty {
                LibraryViewModel.shared.cacheOfflineItems(restored.migratedItems)
            }
            self.queue = restored.entries
            self.refreshDerivedState()
            let keptIDs = Set(restored.entries.flatMap { [$0.id] + $0.leaves.map(\.id) })
            LibraryViewModel.shared.pruneOfflineCache(keepingIDs: keptIDs)

            if restored.didHeal {
                self.saveIndex()
            }
            self.finishRestoringDownloads()
            if canStartQueue {
                self.processQueue()
            }
        }

        self.session.getAllTasks { [weak self] tasks in
            guard let self else { return }
            Task { @MainActor in
                for task in tasks {
                    guard let downloadTask = task as? URLSessionDownloadTask,
                          let itemID = downloadTask.taskDescription else { continue }
                    self.activeTasks[itemID] = downloadTask
                    if (downloadTask.state == .running || downloadTask.state == .suspended),
                       self.activeDownloadingID == nil {
                        self.activeDownloadingID = itemID
                    }
                }
                self.processQueue()
            }
        }
    }

    // MARK: - Background URLSession System Handling

    public func handleEventsForBackgroundURLSession(identifier: String, completionHandler: @escaping () -> Void) {
        AppLogger.info("Storing background URLSession completion handler for \(identifier)")
        backgroundCompletionHandlers[identifier] = completionHandler
    }

    public func callBackgroundCompletionHandlerIfNeeded() {
        if let completion = backgroundCompletionHandlers.removeValue(forKey: "com.jellyboi.downloadSession") {
            AppLogger.info("Executing background URLSession completion handler")
            completion()
        }
    }

    // MARK: - Index Restoration

    func afterDownloadsRestore(_ work: @escaping @MainActor () -> Void) {
        guard isRestoringDownloads else {
            work()
            return
        }
        Task { @MainActor in
            await waitForDownloadsRestore()
            work()
        }
    }

    private func waitForDownloadsRestore() async {
        guard isRestoringDownloads else { return }
        await withCheckedContinuation { continuation in
            restoreWaiters.append(continuation)
        }
    }

    private func finishRestoringDownloads() {
        isRestoringDownloads = false
        let waiters = restoreWaiters
        restoreWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    // MARK: - Jellyfin Client Restoration

    func getOrRestoreClient() -> JellyfinClient? {
        if let client = self.client { return client }
        guard let session = KeychainStore.read(StoredSession.self, for: storedSessionKeychainKey) else {
            return nil
        }
        let restored = JellyfinClient(configuration: .init(
            url: session.serverURL,
            accessToken: session.token,
            client: "JellyBoi",
            deviceName: PlatformDevice.name,
            deviceID: PlatformDevice.identifier,
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        ))
        self.client = restored
        AppLogger.info("Recreated JellyfinClient from Keychain for background downloads")
        return restored
    }

    // MARK: - Queue Helpers & Persistence

    func leafEntry(for id: String) -> (entry: DownloadEntry, groupID: String?)? {
        for entry in queue {
            if let children = entry.children {
                if let match = children.first(where: { $0.id == id }) {
                    return (match, entry.id)
                }
            } else if entry.id == id {
                return (entry, nil)
            }
        }
        return nil
    }

    @discardableResult
    func mutateLeaf(id: String, _ transform: (inout DownloadEntry) -> Void) -> Bool {
        for i in queue.indices {
            if queue[i].children != nil {
                if let j = queue[i].children?.firstIndex(where: { $0.id == id }) {
                    var child = queue[i].children![j]
                    transform(&child)
                    queue[i].children![j] = child
                    return true
                }
            } else if queue[i].id == id {
                transform(&queue[i])
                return true
            }
        }
        return false
    }

    func saveIndex() {
        refreshDerivedState()
        guard !isSavingIndex else {
            indexSavePending = true
            return
        }
        isSavingIndex = true
        let snapshot = queue
        let storage = self.storage
        Task.detached(priority: .utility) {
            storage.saveIndex(entries: snapshot)
            await self.finishIndexSave()
        }
    }

    private func finishIndexSave() {
        isSavingIndex = false
        guard indexSavePending else { return }
        indexSavePending = false
        saveIndex()
    }

    func refreshDerivedState() {
        var newCompletedIDs = Set<String>()
        var newDownloadingIDs = Set<String>()
        var newActiveGroupIDs = Set<String>()

        for entry in queue {
            for leaf in entry.leaves {
                switch leaf.status {
                case .completed:
                    if storage.fileExists(for: leaf.fileName) {
                        newCompletedIDs.insert(leaf.id)
                    }
                case .downloading, .converting, .finalizing, .queued:
                    newDownloadingIDs.insert(leaf.id)
                    if entry.isGroup { newActiveGroupIDs.insert(entry.id) }
                case .failed:
                    if entry.isGroup { newActiveGroupIDs.insert(entry.id) }
                }
            }
        }

        if newCompletedIDs != completedItemIDs { completedItemIDs = newCompletedIDs }
        if newDownloadingIDs != downloadingItemIDs { downloadingItemIDs = newDownloadingIDs }
        if newActiveGroupIDs != activeGroupIDs { activeGroupIDs = newActiveGroupIDs }
    }

    // MARK: - Live Activity

    func updateLiveActivity(force: Bool = false) {
        let active = activeLeaves
        guard !active.isEmpty else { return }

        let averageProgress = active.reduce(0.0) { $0 + progress(for: $1.id).fraction } / Double(active.count)
        guard !DownloadActivityCoordinator.shared.isThrottling(
            progress: averageProgress,
            status: DownloadStatus(active.map(\.status))
        ) else { return }

        var (state, posterURL) = currentPresentation
        if state.isSingleElement, let posterURL {
            let urlString = posterURL.absoluteString
            if let cached = cachedPosterThumbnails[urlString], cached.count <= 2200 {
                state.posterImageData = cached
            } else {
                let cacheKey = SDWebImageManager.shared.cacheKey(for: posterURL) ?? urlString
                if let image = SDImageCache.shared.imageFromMemoryCache(forKey: cacheKey),
                   let thumbData = image.liveActivityThumbnailData() {
                    cachedPosterThumbnails[urlString] = thumbData
                    state.posterImageData = thumbData
                } else {
                    SDWebImageManager.shared.loadImage(
                        with: posterURL,
                        options: [.continueInBackground, .highPriority],
                        progress: nil
                    ) { [weak self] downloadedImage, _, _, _, _, _ in
                        guard let self, let downloadedImage else { return }
                        Task { @MainActor in
                            guard let thumbData = downloadedImage.liveActivityThumbnailData() else { return }
                            self.cachedPosterThumbnails[urlString] = thumbData
                            var updated = self.currentPresentation.state
                            updated.posterImageData = thumbData
                            DownloadActivityCoordinator.shared.update(state: updated, force: true)
                        }
                    }
                }
            }
        }
        DownloadActivityCoordinator.shared.update(state: state, force: force)
    }

    // MARK: - URLSessionDownloadDelegate

    public nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let itemID = downloadTask.taskDescription else { return }
        Task { @MainActor in
            DownloadManager.shared.handleProgress(
                itemID: itemID,
                totalBytesWritten: totalBytesWritten,
                totalBytesExpected: totalBytesExpectedToWrite
            )
        }
    }

    public nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let itemID = downloadTask.taskDescription else { return }
        let stagedURL = DownloadStorage.downloadsDirectoryURL.appendingPathComponent(".staging-\(UUID().uuidString)")
        do {
            if FileManager.default.fileExists(atPath: stagedURL.path) {
                try FileManager.default.removeItem(at: stagedURL)
            }
            try FileManager.default.moveItem(at: location, to: stagedURL)
        } catch {
            AppLogger.error("Failed to move downloaded file to staging location: \(error.localizedDescription)", error)
            try? FileManager.default.copyItem(at: location, to: stagedURL)
        }

        Task { @MainActor in
            DownloadManager.shared.handleCompleted(itemID: itemID, stagedLocation: stagedURL)
        }
    }

    public nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let itemID = task.taskDescription, let error else { return }
        let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in
            DownloadManager.shared.handleError(itemID: itemID, error: error, resumeData: resumeData)
        }
    }

    public nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            AppLogger.info("urlSessionDidFinishEventsForBackgroundURLSession called")
            DownloadManager.shared.callBackgroundCompletionHandlerIfNeeded()
        }
    }
}

struct DeferredDownloadError: @unchecked Sendable {
    let value: Error
    init(_ value: Error) { self.value = value }
}
