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

    @ObservationIgnored let library: LibraryViewModel
    @ObservationIgnored let artworkCache: any ArtworkCacheServiceProtocol
    @ObservationIgnored let activityCoordinator: DownloadActivityCoordinator
    @ObservationIgnored let notificationManager: DownloadNotificationManager
    #if DEBUG
    @ObservationIgnored let debugSettings: DebugSettings?
    #endif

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

    #if DEBUG
    init(
        library: LibraryViewModel,
        artworkCache: any ArtworkCacheServiceProtocol = LiveArtworkCacheService(),
        activityCoordinator: DownloadActivityCoordinator? = nil,
        notificationManager: DownloadNotificationManager? = nil,
        debugSettings: DebugSettings? = nil
    ) {
        self.library = library
        self.artworkCache = artworkCache
        self.activityCoordinator = activityCoordinator ?? DownloadActivityCoordinator()
        self.notificationManager = notificationManager ?? DownloadNotificationManager()
        self.debugSettings = debugSettings
        super.init()
        configureSessionAndRestore()
    }
    #else
    init(
        library: LibraryViewModel,
        artworkCache: any ArtworkCacheServiceProtocol = LiveArtworkCacheService(),
        activityCoordinator: DownloadActivityCoordinator? = nil,
        notificationManager: DownloadNotificationManager? = nil
    ) {
        self.library = library
        self.artworkCache = artworkCache
        self.activityCoordinator = activityCoordinator ?? DownloadActivityCoordinator()
        self.notificationManager = notificationManager ?? DownloadNotificationManager()
        super.init()
        configureSessionAndRestore()
    }
    #endif

    private func configureSessionAndRestore() {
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
                self.library.cacheOfflineItems(restored.migratedItems)
            }
            self.queue = restored.entries
            self.refreshDerivedState()
            let keptIDs = Set(restored.entries.flatMap { [$0.id] + $0.leaves.map(\.id) })
            self.library.pruneOfflineCache(keepingIDs: keptIDs)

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

    private enum LeafLocation {
        case standalone(Int)
        case grouped(groupIndex: Int, childIndex: Int)
    }

    private func leafLocation(for id: String) -> LeafLocation? {
        for i in queue.indices {
            if let children = queue[i].children {
                if let j = children.firstIndex(where: { $0.id == id }) {
                    return .grouped(groupIndex: i, childIndex: j)
                }
            } else if queue[i].id == id {
                return .standalone(i)
            }
        }
        return nil
    }

    func leafEntry(for id: String) -> (entry: DownloadEntry, groupID: String?)? {
        guard let location = leafLocation(for: id) else { return nil }
        switch location {
        case .standalone(let i):
            return (queue[i], nil)
        case .grouped(let i, let j):
            guard let child = queue[i].children?[j] else { return nil }
            return (child, queue[i].id)
        }
    }

    @discardableResult
    func mutateLeaf(id: String, _ transform: (inout DownloadEntry) -> Void) -> Bool {
        guard let location = leafLocation(for: id) else { return false }
        switch location {
        case .standalone(let i):
            transform(&queue[i])
        case .grouped(let i, let j):
            guard var child = queue[i].children?[j] else { return false }
            transform(&child)
            queue[i].children?[j] = child
        }
        return true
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

    func cacheLiveActivityThumbnail(for url: URL, forceActivityUpdate: Bool) {
        let urlString = url.absoluteString
        if cachedPosterThumbnails[urlString] != nil { return }
        if let cachedImage = artworkCache.memoryCachedImage(for: url),
           let thumbData = cachedImage.liveActivityThumbnailData() {
            cachedPosterThumbnails[urlString] = thumbData
            return
        }
        Task { @MainActor [weak self] in
            guard let self,
                  let image = await artworkCache.loadImage(
                    for: url,
                    options: [.continueInBackground, .highPriority]
                  ),
                  let thumbData = image.liveActivityThumbnailData() else { return }
            self.cachedPosterThumbnails[urlString] = thumbData
            if forceActivityUpdate {
                var updated = self.currentPresentation.state
                updated.posterImageData = thumbData
                self.activityCoordinator.update(state: updated, force: true)
            }
        }
    }

    func updateLiveActivity(force: Bool = false) {
        let active = activeLeaves
        guard !active.isEmpty else { return }

        guard !activityCoordinator.isThrottling(
            progress: averageProgress(for: active),
            status: DownloadStatus(active.map(\.status))
        ) else { return }

        var (state, posterURL) = currentPresentation
        if state.isSingleElement, let posterURL {
            let urlString = posterURL.absoluteString
            if let cached = cachedPosterThumbnails[urlString], cached.count <= 2200 {
                state.posterImageData = cached
            } else {
                cacheLiveActivityThumbnail(for: posterURL, forceActivityUpdate: true)
                state.posterImageData = cachedPosterThumbnails[urlString]
            }
        }
        activityCoordinator.update(state: state, force: force)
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
        Task { @MainActor [weak self] in
            self?.handleProgress(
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

        Task { @MainActor [weak self] in
            self?.handleCompleted(itemID: itemID, stagedLocation: stagedURL)
        }
    }

    public nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let itemID = task.taskDescription, let error else { return }
        let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor [weak self] in
            self?.handleError(itemID: itemID, error: error, resumeData: resumeData)
        }
    }

    public nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak self] in
            AppLogger.info("urlSessionDidFinishEventsForBackgroundURLSession called")
            self?.callBackgroundCompletionHandlerIfNeeded()
        }
    }
}

struct DeferredDownloadError: @unchecked Sendable {
    let value: Error
    init(_ value: Error) { self.value = value }
}
