//
//  StorageSettingsViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/04/26.
//

import Foundation
import Observation

@MainActor
@Observable
final class StorageSettingsViewModel {
    private(set) var imageCacheBytes: UInt = 0
    private(set) var downloadsBytes: Int64 = 0
    private(set) var availableBytes: Int64 = 0
    private(set) var totalBytes: Int64 = 0
    private(set) var isClearingImageCache = false
    private(set) var isRefreshingArtwork = false

    private let downloadManager: DownloadManager
    private let library: LibraryViewModel
    private let serverViewModel: ServerViewModel
    private let artworkCache: any ArtworkCacheServiceProtocol
    private let storageMetrics: any StorageMetricsServiceProtocol

    init(
        downloadManager: DownloadManager,
        library: LibraryViewModel,
        serverViewModel: ServerViewModel,
        artworkCache: any ArtworkCacheServiceProtocol = LiveArtworkCacheService(),
        storageMetrics: any StorageMetricsServiceProtocol = LiveStorageMetricsService()
    ) {
        self.downloadManager = downloadManager
        self.library = library
        self.serverViewModel = serverViewModel
        self.artworkCache = artworkCache
        self.storageMetrics = storageMetrics
    }

    var offlineItemsCount: Int {
        downloadManager.allLeaves.count
    }

    var isDeleteDownloadsDisabled: Bool {
        downloadManager.queue.isEmpty && downloadsBytes == 0
    }

    func refreshSizes() async {
        imageCacheBytes = artworkCache.diskCacheSizeBytes()
        let capacity = storageMetrics.calculateDeviceCapacity()
        availableBytes = capacity.availableBytes
        totalBytes = capacity.totalBytes
        downloadsBytes = await storageMetrics.calculateDownloadsDirectorySize()
    }

    func refreshMediaArtwork() async -> Bool {
        guard !isRefreshingArtwork else { return false }
        isRefreshingArtwork = true
        defer { isRefreshingArtwork = false }

        await library.refreshMediaArtwork(using: serverViewModel.client)
        await refreshSizes()
        return true
    }

    func clearImageCache() async {
        guard !isClearingImageCache else { return }
        isClearingImageCache = true
        defer { isClearingImageCache = false }

        await artworkCache.clearCache()
        await refreshSizes()
    }

    func deleteAllDownloads() async {
        downloadManager.deleteAllDownloads()
        await refreshSizes()
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
