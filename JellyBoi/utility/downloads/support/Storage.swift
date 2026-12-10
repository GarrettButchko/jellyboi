//
//  Storage.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/15/26.
//

import Foundation
import JellyfinAPI
import LoggingKit

/// File-system persistence for downloads. `nonisolated` because the index is read back on a
/// background task at launch; every member is safe to call from any thread.
public nonisolated final class DownloadStorage: @unchecked Sendable {
    private let fileManager = FileManager.default
    private let indexFileName = "downloads_index.json"
    private let directory: URL

    private let existenceLock = NSLock()
    private var knownExistingFiles: Set<String> = []

    public init() {
        directory = Self.downloadsDirectoryURL
    }

    public static let downloadsDirectoryURL: URL = {
        let urls = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
        let dir = urls[0].appendingPathComponent("Downloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            var mutableDir = dir
            try? mutableDir.setResourceValues(resourceValues)
        }
        return dir
    }()

    public var downloadsDirectory: URL { directory }
    private var indexFileURL: URL { downloadsDirectory.appendingPathComponent(indexFileName) }

    // MARK: - Existence Cache

    private func isKnownExisting(_ fileName: String) -> Bool {
        existenceLock.lock()
        defer { existenceLock.unlock() }
        return knownExistingFiles.contains(fileName)
    }

    private func markExisting(_ fileName: String) {
        existenceLock.lock()
        knownExistingFiles.insert(fileName)
        existenceLock.unlock()
    }

    private func markMissing(_ fileName: String) {
        existenceLock.lock()
        knownExistingFiles.remove(fileName)
        existenceLock.unlock()
    }

    public func primeExistenceCache(knownExistingFileNames: Set<String>) {
        existenceLock.lock()
        knownExistingFiles = knownExistingFileNames
        existenceLock.unlock()
    }

    public func markFileCreated(fileName: String) {
        markExisting(fileName)
    }

    public func localFileURL(for fileName: String) -> URL? {
        guard fileExists(for: fileName) else { return nil }
        return downloadsDirectory.appendingPathComponent(fileName)
    }

    public func fileExists(for fileName: String) -> Bool {
        if isKnownExisting(fileName) { return true }
        let exists = fileManager.fileExists(atPath: downloadsDirectory.appendingPathComponent(fileName).path)
        if exists { markExisting(fileName) }
        return exists
    }

    // MARK: - Index Persistence & Migration

    public func saveIndex(entries: [DownloadEntry]) {
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: indexFileURL, options: .atomic)
        } catch {
            AppLogger.error("Failed to save downloads index: \(error.localizedDescription)", error)
        }
    }

    public func loadIndex() -> (entries: [DownloadEntry], migratedItems: [BaseItemDto], didHeal: Bool) {
        guard fileManager.fileExists(atPath: indexFileURL.path) else {
            return ([], [], false)
        }
        do {
            let data = try Data(contentsOf: indexFileURL)
            var didHeal = false
            var migratedItems: [BaseItemDto] = []
            let rawEntries: [DownloadEntry]

            if let decoded = try? JSONDecoder().decode([DownloadEntry].self, from: data) {
                rawEntries = decoded
            } else {
                let legacy = try JSONDecoder().decode([LegacyDownloadItem].self, from: data)
                (rawEntries, migratedItems) = Self.migrateLegacy(legacy)
                didHeal = true
            }

            var existingFileNames: Set<String> = []
            func healLeaf(_ leaf: DownloadEntry) -> DownloadEntry? {
                guard var info = leaf.info else { return nil }
                var fileURL = downloadsDirectory.appendingPathComponent(info.fileName)
                var exists = fileManager.fileExists(atPath: fileURL.path)

                if !exists && info.fileName.hasSuffix(".mkv") {
                    let mp4Name = info.fileName.replacingOccurrences(of: ".mkv", with: ".mp4")
                    let mp4URL = downloadsDirectory.appendingPathComponent(mp4Name)
                    if fileManager.fileExists(atPath: mp4URL.path) {
                        info.fileName = mp4Name
                        fileURL = mp4URL
                        exists = true
                        didHeal = true
                    }
                }

                switch info.status {
                case .failed:
                    if exists { try? fileManager.removeItem(at: fileURL) }
                    return DownloadEntry(id: leaf.id, info: info)
                case .completed:
                    if exists {
                        existingFileNames.insert(info.fileName)
                        return DownloadEntry(id: leaf.id, info: info)
                    }
                    didHeal = true
                    return nil
                case .queued, .downloading, .converting, .finalizing:
                    if exists { try? fileManager.removeItem(at: fileURL) }
                    info.resetForQueue()
                    didHeal = true
                    return DownloadEntry(id: leaf.id, info: info)
                }
            }

            var healed: [DownloadEntry] = []
            for entry in rawEntries {
                if let children = entry.children {
                    let healedChildren = children.compactMap(healLeaf)
                    if !healedChildren.isEmpty {
                        healed.append(DownloadEntry(id: entry.id, children: healedChildren))
                    } else {
                        didHeal = true
                    }
                } else if let healedLeaf = healLeaf(entry) {
                    healed.append(healedLeaf)
                }
            }

            primeExistenceCache(knownExistingFileNames: existingFileNames)
            let leafCount = healed.reduce(0) { $0 + $1.leaves.count }
            AppLogger.info("Loaded \(healed.count) queue entries (\(leafCount) items)")
            return (healed, migratedItems, didHeal)
        } catch {
            AppLogger.error("Failed to load downloads index: \(error.localizedDescription)", error)
            return ([], [], false)
        }
    }

    // MARK: - File Cleanup

    public func deleteFile(fileName: String) {
        try? fileManager.removeItem(at: downloadsDirectory.appendingPathComponent(fileName))
        markMissing(fileName)
    }

    public func deleteAllFiles(for itemID: String) {
        guard let files = try? fileManager.contentsOfDirectory(atPath: downloadsDirectory.path) else { return }
        for file in files where file.hasPrefix(itemID) {
            try? fileManager.removeItem(at: downloadsDirectory.appendingPathComponent(file))
            markMissing(file)
            AppLogger.info("Deleted download file: \(file)")
        }
    }

    public func deleteAllDownloadedFiles() {
        guard let files = try? fileManager.contentsOfDirectory(atPath: downloadsDirectory.path) else { return }
        for file in files where file != indexFileName && !file.hasPrefix(".") {
            try? fileManager.removeItem(at: downloadsDirectory.appendingPathComponent(file))
        }
        primeExistenceCache(knownExistingFileNames: [])
    }

    public func cleanupOrphanedFiles(validFileNames: Set<String>) {
        guard let files = try? fileManager.contentsOfDirectory(atPath: downloadsDirectory.path) else { return }
        for file in files where file != indexFileName && !file.hasPrefix(".") && !validFileNames.contains(file) {
            try? fileManager.removeItem(at: downloadsDirectory.appendingPathComponent(file))
            markMissing(file)
            AppLogger.info("Cleaned up orphaned file: \(file)")
        }
    }

    // MARK: - Legacy Migration

    private struct LegacyGroup: Decodable {
        let id: String
        let title: String
        let type: String
        let primaryImageTag: String?

        var baseItemKind: BaseItemKind {
            switch type {
            case "collection": return .boxSet
            case "playlist": return .playlist
            default: return .series
            }
        }
    }

    private struct LegacyDownloadItem: Decodable {
        let id: String
        let item: BaseItemDto
        let fileName: String
        let status: DownloadStatus
        let totalBytes: Int64
        let dateAdded: Date
        let dateCompleted: Date?
        let errorMessage: String?
        let group: LegacyGroup?
    }

    private static func migrateLegacy(_ items: [LegacyDownloadItem]) -> ([DownloadEntry], [BaseItemDto]) {
        var entries: [DownloadEntry] = []
        var groupIndexByID: [String: Int] = [:]
        var cachedItems: [BaseItemDto] = []
        var seenGroupMetadata = Set<String>()

        for legacy in items {
            cachedItems.append(legacy.item)
            let leaf = DownloadEntry(
                id: legacy.id,
                info: DownloadInfo(
                    fileName: legacy.fileName,
                    status: legacy.status,
                    totalBytes: legacy.totalBytes,
                    dateAdded: legacy.dateAdded,
                    dateCompleted: legacy.dateCompleted,
                    errorMessage: legacy.errorMessage
                )
            )
            if let group = legacy.group {
                if seenGroupMetadata.insert(group.id).inserted {
                    cachedItems.append(BaseItemDto(
                        id: group.id,
                        imageTags: group.primaryImageTag.map { ["Primary": $0] },
                        name: group.title,
                        type: group.baseItemKind
                    ))
                }
                if let idx = groupIndexByID[group.id] {
                    entries[idx].children?.append(leaf)
                } else {
                    groupIndexByID[group.id] = entries.count
                    entries.append(DownloadEntry(id: group.id, children: [leaf]))
                }
            } else {
                entries.append(leaf)
            }
        }
        return (entries, cachedItems)
    }
}
