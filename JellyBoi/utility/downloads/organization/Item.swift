//
//  Item.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/8/26.
//

import Foundation
import JellyfinAPI

public nonisolated struct DownloadInfo: Codable, Sendable, Equatable {
    public var fileName: String
    public var status: DownloadStatus
    public var totalBytes: Int64
    public var dateAdded: Date
    public var dateCompleted: Date?
    public var errorMessage: String?
    public var statusDetail: String?

    public init(
        fileName: String,
        status: DownloadStatus = .queued,
        totalBytes: Int64 = 0,
        dateAdded: Date = Date(),
        dateCompleted: Date? = nil,
        errorMessage: String? = nil,
        statusDetail: String? = nil
    ) {
        self.fileName = fileName
        self.status = status
        self.totalBytes = totalBytes
        self.dateAdded = dateAdded
        self.dateCompleted = dateCompleted
        self.errorMessage = errorMessage
        self.statusDetail = statusDetail
    }
}

public nonisolated struct DownloadEntry: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public var info: DownloadInfo?
    public var children: [DownloadEntry]?

    public init(id: String, info: DownloadInfo? = nil, children: [DownloadEntry]? = nil) {
        self.id = id
        self.info = info
        self.children = children
    }

    public var isGroup: Bool { children != nil }
    public var leaves: [DownloadEntry] { children ?? (info != nil ? [self] : []) }
    public var activeLeaves: [DownloadEntry] { leaves.filter { $0.status != .completed } }
    public var completedLeaves: [DownloadEntry] { leaves.filter { $0.status == .completed } }
    public var hasActiveOrFailed: Bool { leaves.contains { $0.status != .completed } }

    public var status: DownloadStatus {
        info?.status ?? DownloadStatus(activeLeaves.map(\.status))
    }

    public var fileName: String { info?.fileName ?? "" }
    public var totalBytes: Int64 { info?.totalBytes ?? 0 }
    public var dateAdded: Date { info?.dateAdded ?? leaves.map(\.dateAdded).min() ?? .distantPast }
    public var dateCompleted: Date? { info?.dateCompleted }
    public var errorMessage: String? { info?.errorMessage }
    public var statusDetail: String? { info?.statusDetail }

    public static func formattedRemainingTime(from seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60

        if hours > 0 {
            let hrUnit = hours == 1 ? "hr" : "hrs"
            return minutes > 0
                ? "\(hours) \(hrUnit) \(minutes) min\(minutes == 1 ? "" : "s") left"
                : "\(hours) \(hrUnit) left"
        } else if minutes > 0 {
            return "\(minutes) min\(minutes == 1 ? "" : "s") left"
        }
        return "\(max(secs, 1)) sec left"
    }

    public func formattedFileSize(progress: TransferProgress? = nil) -> String {
        let bytes = totalBytes > 0 ? totalBytes : (progress?.bytesWritten ?? 0)
        return bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : ""
    }

    public func statusText(progress: TransferProgress? = nil) -> String {
        switch status {
        case .downloading:
            return Self.formattedRemainingTime(from: progress?.eta) ?? "Downloading"
        case .converting, .finalizing:
            return Self.formattedRemainingTime(from: progress?.eta) ?? "Converting"
        case .queued:
            return "Queued"
        case .completed:
            let size = formattedFileSize(progress: progress)
            return size.isEmpty ? "Downloaded" : size
        case .failed:
            return "Failed"
        }
    }

    @MainActor
    func displayTitle(using library: LibraryViewModel? = nil) -> String {
        let library = library ?? .shared
        let item = library[id]
        if isGroup {
            return item?.name ?? "Downloads"
        }
        if item?.type == .episode {
            let designation = item?.formattedEpisodeNumber
            let name = item?.name.flatMap { $0.isEmpty ? nil : $0 }
            switch (designation, name) {
            case let (.some(designation), .some(name)): return "\(designation) • \(name)"
            case let (.some(designation), .none): return designation
            case let (.none, .some(name)): return name
            case (.none, .none): return "Episode"
            }
        }
        return item?.name ?? "Movie"
    }

    @MainActor
    func isEpisode(using library: LibraryViewModel? = nil) -> Bool {
        !isGroup && (library ?? .shared)[id]?.type == .episode
    }

    @MainActor
    func artworkURL(client: JellyfinClient?, library: LibraryViewModel? = nil) -> URL? {
        let library = library ?? .shared
        guard let client else { return nil }
        if isGroup {
            if let item = library[id] {
                return item.posterURL(client: client, parameters: .poster(tag: item.imageTags?["Primary"]))
            }
            if let first = leaves.first, let url = library[first.id]?.seriesPosterURL(client: client) {
                return url
            }
            return client.itemImageURL(itemID: id, parameters: .poster())
        }

        guard let item = library[id] else {
            return client.itemImageURL(itemID: id, parameters: .poster())
        }
        if item.type == .episode {
            if item.imageTags?.keys.contains("Primary") == true,
               let url = item.posterURL(client: client, parameters: .poster(tag: item.imageTags?["Primary"])) {
                return url
            }
            if let series = library.parentSeriesItem(for: item),
               let url = series.posterURL(client: client, parameters: .poster(tag: series.imageTags?["Primary"])) {
                return url
            }
            if let url = item.seriesPosterURL(client: client) {
                return url
            }
            if item.imageTags?.keys.contains("Thumb") == true,
               let url = item.thumbnailURL(client: client, parameters: .poster(tag: item.imageTags?["Thumb"])) {
                return url
            }
            return client.itemImageURL(itemID: id, parameters: .poster())
        }
        return item.posterURL(client: client, parameters: .poster(tag: item.imageTags?["Primary"]))
    }
}

public nonisolated struct TransferProgress: Equatable, Sendable {
    public var fraction: Double = 0
    public var bytesWritten: Int64 = 0
    public var totalBytes: Int64 = 0
    public var eta: TimeInterval?
}
