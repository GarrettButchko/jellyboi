//
//  MediaTabViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/23/26.
//

import Foundation
import Observation
import Get
import JellyfinAPI

/// The single section shown in the Media tab. Replaces the previous
/// filter + toggle pair so exactly one section can ever be active.
enum MediaScope: CaseIterable, Hashable {
    case movies
    case tvShows
    case collections
    case playlists
    case favorites
    case downloads

    var title: String {
        switch self {
        case .movies: "Movies"
        case .tvShows: "TV Shows"
        case .collections: "Collections"
        case .playlists: "Playlists"
        case .favorites: "Favorites"
        case .downloads: "Downloads"
        }
    }

    var icon: String {
        switch self {
        case .movies: "film"
        case .tvShows: "tv"
        case .collections: "square.stack.3d.up"
        case .playlists: "music.note.list"
        case .favorites: "star"
        case .downloads: "square.and.arrow.down"
        }
    }

    var emptyIcon: String { icon }

    func emptyTitle(isOffline: Bool) -> String {
        switch (self, isOffline) {
        case (.movies, true): "No Downloaded Movies"
        case (.movies, false): "No Movies"
        case (.tvShows, true): "No Downloaded TV Shows"
        case (.tvShows, false): "No TV Shows"
        case (.collections, true): "No Downloaded Collections"
        case (.collections, false): "No Collections"
        case (.playlists, true): "No Downloaded Playlists"
        case (.playlists, false): "No Playlists"
        case (.favorites, true): "No Downloaded Favorites"
        case (.favorites, false): "No Favorites"
        case (.downloads, _): "No Downloads"
        }
    }

    func emptyMessage(isOffline: Bool) -> String {
        switch (self, isOffline) {
        case (.movies, true):
            "You haven't downloaded any movies yet. Connect to the internet to download movies for offline viewing."
        case (.tvShows, true):
            "You haven't downloaded any TV shows or episodes yet. Connect to the internet to download episodes for offline viewing."
        case (.collections, true):
            "You haven't downloaded any collections yet."
        case (.playlists, true):
            "You haven't downloaded any playlists yet."
        case (.favorites, true):
            "You don't have any downloaded favorite movies, shows, or episodes."
        case (.favorites, false):
            "You haven't starred any movies, shows, or episodes yet."
        case (.downloads, _):
            "You haven't downloaded any movies, shows, or episodes yet."
        case (_, false):
            "Nothing here yet. Pull to refresh or add media to your Jellyfin server."
        }
    }
}

/// One titled grid inside a scope such as Favorites or Downloads.
struct MediaSection: Identifiable {
    var id: String { title }
    let title: String
    let itemIDs: [String]
    let fallbackItemsByID: [String: BaseItemDto]

    init(title: String, itemIDs: [String], fallbackItemsByID: [String: BaseItemDto] = [:]) {
        self.title = title
        self.itemIDs = itemIDs
        self.fallbackItemsByID = fallbackItemsByID
    }
}

@Observable
@MainActor
final class MediaTabViewModel {

    static let shared = MediaTabViewModel()

    var scope: MediaScope = .movies
    var offlineScope: MediaScope = .movies

    private let library: LibraryViewModel
    private let downloadManager: DownloadManager

    init() {
        self.library = .shared
        self.downloadManager = .shared
    }

    // MARK: - Regular Library Items (IDs)

    var regularMovieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaMovies { return [] }
        #endif
        return library.movieIDs
    }

    var regularShowIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaShows { return [] }
        #endif
        return library.tvShowIDs
    }

    var regularCollectionIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary { return [] }
        #endif
        return library.collectionIDs
    }

    var regularPlaylistIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary { return [] }
        #endif
        return library.playlistIDs
    }

    // MARK: - Favorite Items (IDs)

    var favoriteMovieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaFavorites { return [] }
        #endif
        return library.movieIDs.filter { library.item(for: $0)?.isFavorite == true }
    }

    var favoriteShowIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaFavorites { return [] }
        #endif
        return library.tvShowIDs.filter { library.item(for: $0)?.isFavorite == true }
    }

    /// Only show favorite episodes if the whole show isn't starred.
    var favoriteEpisodeIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaFavorites { return [] }
        #endif
        let starredShowIDs = Set(favoriteShowIDs)
        return library.episodeIDs.filter { epID in
            guard let ep = library.item(for: epID), ep.isFavorite else { return false }
            let showID = library.parentSeriesId(for: ep) ?? ep.parentBackdropItemID
            if let showID, starredShowIDs.contains(showID) {
                return false
            }
            return true
        }
    }

    var favoriteCollectionIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaFavorites { return [] }
        #endif
        return library.collectionIDs.filter { library.item(for: $0)?.isFavorite == true }
    }

    var favoritePlaylistIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.simulateMediaEmptyLibrary || DebugSettings.shared.hideMediaFavorites { return [] }
        #endif
        return library.playlistIDs.filter { library.item(for: $0)?.isFavorite == true }
    }

    // MARK: - Download State & Filtering

    /// Determines if all episodes of a TV show are downloaded.
    func isShowFullyDownloaded(_ seriesID: String) -> Bool {
        let completedIDs = downloadManager.completedItemIDs
        let episodesForShow = library.episodes(forSeriesID: seriesID)
        if !episodesForShow.isEmpty {
            return episodesForShow.allSatisfy { ep in
                guard let id = ep.id else { return false }
                return completedIDs.contains(id)
            }
        }

        let showItem = library.item(for: seriesID)
        let total = showItem?.recursiveItemCount ?? showItem?.childCount
        if let total, total > 0 {
            let downloadedCount = downloadManager.downloadedEpisodes.filter {
                ($0.seriesID ?? $0.parentBackdropItemID) == seriesID
            }.count
            return downloadedCount >= total
        }

        return completedIDs.contains(seriesID)
    }

    /// Returns show IDs that are fully downloaded.
    var downloadedShowIDs: [String] {
        var candidateShowIDs = Set<String>()

        for id in downloadManager.completedItemIDs {
            guard let item = library.item(for: id) else { continue }
            if item.type == .series, let seriesID = item.id {
                candidateShowIDs.insert(seriesID)
            } else if item.type == .episode || item.seriesName != nil,
                      let showID = item.seriesID ?? item.parentBackdropItemID {
                candidateShowIDs.insert(showID)
            }
        }

        return candidateShowIDs
            .filter(isShowFullyDownloaded)
            .sorted { (library.item(for: $0)?.name ?? "") < (library.item(for: $1)?.name ?? "") }
    }

    /// Only returns downloaded episodes if their whole show isn't downloaded.
    var downloadedEpisodeIDs: [String] {
        downloadManager.downloadedEpisodes
            .filter { item in
                guard let showID = item.seriesID ?? item.parentBackdropItemID else { return true }
                return !isShowFullyDownloaded(showID)
            }
            .compactMap(\.id)
    }

    /// Returns downloaded movie IDs.
    var downloadedMovieIDs: [String] {
        downloadManager.downloadedMovies.compactMap(\.id)
    }

    /// Returns downloaded collection IDs.
    var downloadedCollectionIDs: [String] {
        downloadManager.downloadedCollections.compactMap(\.id)
    }

    /// Returns downloaded playlist IDs.
    var downloadedPlaylistIDs: [String] {
        downloadManager.downloadedPlaylists.compactMap(\.id)
    }

    /// Returns all TV show items with at least one downloaded episode, including synthesized fallbacks.
    private var offlineShowItemsByID: [String: BaseItemDto] {
        var map: [String: BaseItemDto] = [:]
        for item in downloadManager.downloadedShows {
            if let id = item.id {
                map[id] = item
            }
        }
        return map
    }

    var offlineShowIDs: [String] {
        downloadManager.downloadedShows.compactMap(\.id)
    }

    // MARK: - Sections

    /// Favorited collections, playlists, shows, episodes, and movies. Empty sections are dropped.
    var favoriteSections: [MediaSection] {
        buildFavoriteSections(
            collections: favoriteCollectionIDs,
            playlists: favoritePlaylistIDs,
            shows: favoriteShowIDs,
            episodes: favoriteEpisodeIDs,
            movies: favoriteMovieIDs
        )
    }

    /// Downloaded and favorited collections, playlists, shows, episodes, and movies. Empty sections are dropped.
    var offlineFavoriteSections: [MediaSection] {
        let favCollections = downloadManager.downloadedCollections.filter(\.isFavorite).compactMap(\.id)
        let favPlaylists = downloadManager.downloadedPlaylists.filter(\.isFavorite).compactMap(\.id)
        let favShows = downloadManager.downloadedShows.filter(\.isFavorite)
        let favShowIDs = favShows.compactMap(\.id)
        let starredShowIDs = Set(favShowIDs)
        let favEpisodeIDs = downloadManager.downloadedEpisodes.filter { ep in
            guard ep.isFavorite else { return false }
            let showID = ep.seriesID ?? ep.parentBackdropItemID
            if let showID, starredShowIDs.contains(showID) {
                return false
            }
            return true
        }.compactMap(\.id)
        let favMovies = downloadManager.downloadedMovies.filter(\.isFavorite).compactMap(\.id)

        var fallbackMap: [String: BaseItemDto] = [:]
        for show in favShows {
            if let id = show.id {
                fallbackMap[id] = show
            }
        }

        return buildFavoriteSections(
            collections: favCollections,
            playlists: favPlaylists,
            shows: favShowIDs,
            episodes: favEpisodeIDs,
            movies: favMovies,
            fallbackItemsByID: fallbackMap
        )
    }

    private func buildFavoriteSections(
        collections: [String],
        playlists: [String],
        shows: [String],
        episodes: [String],
        movies: [String],
        fallbackItemsByID: [String: BaseItemDto] = [:]
    ) -> [MediaSection] {
        [
            MediaSection(title: "Collections", itemIDs: collections, fallbackItemsByID: fallbackItemsByID),
            MediaSection(title: "Playlists", itemIDs: playlists, fallbackItemsByID: fallbackItemsByID),
            MediaSection(title: "TV Shows", itemIDs: shows, fallbackItemsByID: fallbackItemsByID),
            MediaSection(title: "Episodes", itemIDs: episodes, fallbackItemsByID: fallbackItemsByID),
            MediaSection(title: "Movies", itemIDs: movies, fallbackItemsByID: fallbackItemsByID),
        ]
        .filter { !$0.itemIDs.isEmpty }
    }

    /// Fully downloaded shows plus any individually downloaded episodes and movies.
    var downloadSections: [MediaSection] {
        [
            MediaSection(title: "TV Shows", itemIDs: downloadedShowIDs),
            MediaSection(title: "Episodes", itemIDs: downloadedEpisodeIDs),
            MediaSection(title: "Movies", itemIDs: downloadedMovieIDs),
        ]
        .filter { !$0.itemIDs.isEmpty }
    }

    // MARK: - Scope Availability & Unified Queries

    /// Movies and TV Shows are always offered. Collections, Playlists, Favorites,
    /// and Downloads only appear once items exist for them.
    var availableScopes: [MediaScope] {
        availableScopes(isOffline: false)
    }

    var offlineAvailableScopes: [MediaScope] {
        availableScopes(isOffline: true)
    }

    func availableScopes(isOffline: Bool) -> [MediaScope] {
        var scopes: [MediaScope] = [.movies, .tvShows]
        if !itemIDs(for: .collections, isOffline: isOffline).isEmpty {
            scopes.append(.collections)
        }
        if !itemIDs(for: .playlists, isOffline: isOffline).isEmpty {
            scopes.append(.playlists)
        }
        if !sections(for: .favorites, isOffline: isOffline).isEmpty {
            scopes.append(.favorites)
        }
        if !isOffline, !downloadSections.isEmpty {
            scopes.append(.downloads)
        }
        return scopes
    }

    func itemIDs(for scope: MediaScope, isOffline: Bool) -> [String] {
        switch (scope, isOffline) {
        case (.movies, false): return regularMovieIDs
        case (.movies, true): return downloadedMovieIDs
        case (.tvShows, false): return regularShowIDs
        case (.tvShows, true): return offlineShowIDs
        case (.collections, false): return regularCollectionIDs
        case (.collections, true): return downloadedCollectionIDs
        case (.playlists, false): return regularPlaylistIDs
        case (.playlists, true): return downloadedPlaylistIDs
        case (.favorites, _), (.downloads, _): return []
        }
    }

    func sections(for scope: MediaScope, isOffline: Bool) -> [MediaSection] {
        switch scope {
        case .favorites:
            return isOffline ? offlineFavoriteSections : favoriteSections
        case .downloads:
            return isOffline ? [] : downloadSections
        case .movies, .tvShows, .collections, .playlists:
            return []
        }
    }

    func fallbackItemsByID(for scope: MediaScope, isOffline: Bool) -> [String: BaseItemDto] {
        guard isOffline, scope == .tvShows else { return [:] }
        return offlineShowItemsByID
    }

    func item(for id: String, isOffline: Bool) -> BaseItemDto? {
        if let item = library.item(for: id) {
            return item
        }
        guard isOffline else { return nil }
        return offlineShowItemsByID[id]
    }

    /// Number of items the scope would show, used for the menu badges.
    func scopeCount(_ scope: MediaScope, isOffline: Bool = false) -> Int {
        switch scope {
        case .movies, .tvShows, .collections, .playlists:
            return itemIDs(for: scope, isOffline: isOffline).count
        case .favorites, .downloads:
            return sections(for: scope, isOffline: isOffline).reduce(0) { $0 + $1.itemIDs.count }
        }
    }

    var isLoading: Bool { library.isLoading }
    var errorMessage: String? { library.errorMessage }

    func refresh(using client: JellyfinClient? = nil) async {
        guard let client = client ?? ServerViewModel.shared.client else { return }
        await library.refresh(using: client)
    }
}
