//
//  OfflineLibraryCacheStore.swift
//  JellyBoi
//

import Foundation
import JellyfinAPI

/// Handles reading and coalesced atomic background persistence of the offline item metadata cache.
actor OfflineLibraryCacheStore {
    let fileURL: URL

    init(fileURL: URL = DownloadStorage.downloadsDirectoryURL.appendingPathComponent(".offline_library.json")) {
        self.fileURL = fileURL
    }

    /// Synchronous read used once during cold start so offline metadata is available immediately.
    nonisolated static func loadInitial(
        from fileURL: URL = DownloadStorage.downloadsDirectoryURL.appendingPathComponent(".offline_library.json")
    ) -> [String: BaseItemDto] {
        guard let data = try? Data(contentsOf: fileURL),
              let cached = try? JSONDecoder().decode([String: BaseItemDto].self, from: data) else {
            return [:]
        }
        return cached
    }

    func save(_ items: [String: BaseItemDto]) {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
