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

    var scope: MediaScope = .movies
    var offlineScope: MediaScope = .movies

    private let library: LibraryViewModel
    private let downloadManager: DownloadManager
    private let clientProvider: @MainActor () -> JellyfinClient?
    #if DEBUG
    private let debugSettings: DebugSettings?
    #endif

    #if DEBUG
    init(
        library: LibraryViewModel,
        downloadManager: DownloadManager,
        debugSettings: DebugSettings? = nil,
        clientProvider: @escaping @MainActor () -> JellyfinClient?
    ) {
        self.library = library
        self.downloadManager = downloadManager
        self.debugSettings = debugSettings
        self.clientProvider = clientProvider
    }
    #else
    init(
        library: LibraryViewModel,
        downloadManager: DownloadManager,
        clientProvider: @escaping @MainActor () -> JellyfinClient?
    ) {
        self.library = library
        self.downloadManager = downloadManager
        self.clientProvider = clientProvider
    }
    #endif

    // MARK: - Regular Library Items (IDs)

    private func scopedLibraryIDs(
        _ ids: [String],
        hidden: Bool = false,
        favoritesOnly: Bool = false
    ) -> [String] {
        #if DEBUG
        if debugSettings?.simulateMediaEmptyLibrary == true || hidden { return [] }
        if favoritesOnly && debugSettings?.hideMediaFavorites == true { return [] }
        #endif
        return favoritesOnly ? ids.filter { library.item(for: $0)?.isFavorite == true } : ids
    }

    var regularMovieIDs: [String] {
        #if DEBUG
        let hidden = debugSettings?.hideMediaMovies == true
        #else
        let hidden = false
        #endif
        return scopedLibraryIDs(library.movieIDs, hidden: hidden)
    }

    var regularShowIDs: [String] {
        #if DEBUG
        let hidden = debugSettings?.hideMediaShows == true
        #else
        let hidden = false
        #endif
        return scopedLibraryIDs(library.tvShowIDs, hidden: hidden)
    }

    var regularCollectionIDs: [String] {
        scopedLibraryIDs(library.collectionIDs)
    }

    var regularPlaylistIDs: [String] {
        scopedLibraryIDs(library.playlistIDs)
    }

    // MARK: - Favorite Items (IDs)

    var favoriteMovieIDs: [String] {
        scopedLibraryIDs(library.movieIDs, favoritesOnly: true)
    }

    var favoriteShowIDs: [String] {
        scopedLibraryIDs(library.tvShowIDs, favoritesOnly: true)
    }

    /// Only show favorite episodes if the whole show isn't starred.
    var favoriteEpisodeIDs: [String] {
        let candidateIDs = scopedLibraryIDs(library.episodeIDs, favoritesOnly: true)
        guard !candidateIDs.isEmpty else { return [] }
        let episodes = candidateIDs.compactMap { library.item(for: $0) }
        return ungroupedFavoriteEpisodeIDs(from: episodes, starredShowIDs: Set(favoriteShowIDs)) {
            library.parentSeriesId(for: $0) ?? $0.resolvedSeriesID
        }
    }

    var favoriteCollectionIDs: [String] {
        scopedLibraryIDs(library.collectionIDs, favoritesOnly: true)
    }

    var favoritePlaylistIDs: [String] {
        scopedLibraryIDs(library.playlistIDs, favoritesOnly: true)
    }

    private func ungroupedFavoriteEpisodeIDs(
        from episodes: [BaseItemDto],
        starredShowIDs: Set<String>,
        resolveShowID: (BaseItemDto) -> String?
    ) -> [String] {
        episodes.compactMap { episode in
            guard episode.isFavorite, let id = episode.id else { return nil }
            if let showID = resolveShowID(episode), starredShowIDs.contains(showID) {
                return nil
            }
            return id
        }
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
                $0.resolvedSeriesID == seriesID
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
                      let showID = item.resolvedSeriesID {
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
                guard let showID = item.resolvedSeriesID else { return true }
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

    private func indexedItemsByID(_ items: [BaseItemDto]) -> [String: BaseItemDto] {
        Dictionary(
            items.compactMap { item in item.id.map { ($0, item) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Returns all TV show items with at least one downloaded episode, including synthesized fallbacks.
    private var offlineShowItemsByID: [String: BaseItemDto] {
        indexedItemsByID(downloadManager.downloadedShows)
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
        let favEpisodeIDs = ungroupedFavoriteEpisodeIDs(
            from: downloadManager.downloadedEpisodes,
            starredShowIDs: Set(favShowIDs),
            resolveShowID: \.resolvedSeriesID
        )
        let favMovies = downloadManager.downloadedMovies.filter(\.isFavorite).compactMap(\.id)

        return buildFavoriteSections(
            collections: favCollections,
            playlists: favPlaylists,
            shows: favShowIDs,
            episodes: favEpisodeIDs,
            movies: favMovies,
            fallbackItemsByID: indexedItemsByID(favShows)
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
        if !isOffline,
           (!downloadManager.downloadedShows.isEmpty
            || !downloadedEpisodeIDs.isEmpty
            || !downloadedMovieIDs.isEmpty) {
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

    var errorMessage: String? { library.errorMessage }

    func refresh(using client: JellyfinClient? = nil) async {
        guard let client = client ?? clientProvider() else { return }
        await library.refresh(using: client)
    }
}
