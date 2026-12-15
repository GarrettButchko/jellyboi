//
//  StorageAndArtworkServices.swift
//  JellyBoi
//

import Foundation
import SDWebImage
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Artwork Cache Service

protocol ArtworkCacheServiceProtocol: Sendable {
    func memoryCachedImage(for url: URL) -> UIImage?
    func loadImage(for url: URL, options: SDWebImageOptions, context: [SDWebImageContextOption: Any]?) async -> UIImage?
    func prefetchURLs(_ urls: [URL], context: [SDWebImageContextOption: Any]?)
    func diskCacheSizeBytes() -> UInt
    func clearCache() async
}

extension ArtworkCacheServiceProtocol {
    func loadImage(
        for url: URL,
        options: SDWebImageOptions = [.avoidAutoSetImage, .retryFailed],
        context: [SDWebImageContextOption: Any]? = nil
    ) async -> UIImage? {
        await loadImage(for: url, options: options, context: context)
    }

    func prefetchURLs(_ urls: [URL]) {
        prefetchURLs(urls, context: nil)
    }
}

struct LiveArtworkCacheService: ArtworkCacheServiceProtocol, @unchecked Sendable {
    private let imageManager: SDWebImageManager
    private let imageCache: SDImageCache
    private let prefetcher: SDWebImagePrefetcher

    init(
        imageManager: SDWebImageManager = .shared,
        imageCache: SDImageCache = .shared,
        prefetcher: SDWebImagePrefetcher = .shared
    ) {
        self.imageManager = imageManager
        self.imageCache = imageCache
        self.prefetcher = prefetcher
    }

    func memoryCachedImage(for url: URL) -> UIImage? {
        imageManager.memoryCachedImage(for: url)
    }

    func loadImage(
        for url: URL,
        options: SDWebImageOptions = [.avoidAutoSetImage, .retryFailed],
        context: [SDWebImageContextOption: Any]? = nil
    ) async -> UIImage? {
        await imageManager.loadImageAsync(for: url, options: options, context: context)
    }

    func prefetchURLs(_ urls: [URL], context: [SDWebImageContextOption: Any]? = nil) {
        guard !urls.isEmpty else { return }
        if let context {
            prefetcher.prefetchURLs(urls, options: [.avoidAutoSetImage, .retryFailed], context: context, progress: nil, completed: nil)
        } else {
            prefetcher.prefetchURLs(urls)
        }
    }

    func diskCacheSizeBytes() -> UInt {
        imageCache.totalDiskSize()
    }

    func clearCache() async {
        imageCache.clearMemory()
        await withCheckedContinuation { continuation in
            imageCache.clearDisk {
                continuation.resume()
            }
        }
    }
}

// MARK: - Storage Metrics Service

struct DeviceCapacitySnapshot: Sendable {
    let availableBytes: Int64
    let totalBytes: Int64
}

protocol StorageMetricsServiceProtocol: Sendable {
    func calculateDownloadsDirectorySize() async -> Int64
    func calculateDeviceCapacity() -> DeviceCapacitySnapshot
}

struct LiveStorageMetricsService: StorageMetricsServiceProtocol {
    func calculateDownloadsDirectorySize() async -> Int64 {
        await Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let downloadsFolder = docs.appendingPathComponent("Downloads", isDirectory: true)

            guard let enumerator = fileManager.enumerator(
                at: downloadsFolder,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return Int64(0) }

            var total: Int64 = 0
            for case let fileURL as URL in enumerator {
                if let resourceValues = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
                   let size = resourceValues.fileSize {
                    total += Int64(size)
                }
            }
            return total
        }.value
    }

    func calculateDeviceCapacity() -> DeviceCapacitySnapshot {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        ) else {
            return DeviceCapacitySnapshot(availableBytes: 0, totalBytes: 0)
        }
        let available = values.volumeAvailableCapacityForImportantUsage ?? 0
        let total = Int64(values.volumeTotalCapacity ?? 0)
        return DeviceCapacitySnapshot(availableBytes: available, totalBytes: total)
    }
}
