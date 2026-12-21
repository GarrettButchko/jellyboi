//
//  LibraryViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/28/26.
//

import Foundation
import Observation
import Get
import JellyfinAPI
import SDWebImage


/// Owns all of the media fetched from the server. Items are fetched once with card-level
/// metadata into `itemsByID`. All library categories, rows, and views operate on IDs only.
@Observable
@MainActor
class LibraryViewModel {

    // MARK: - Normalized store (Single Source of Truth)

    private(set) var itemsByID: [String: BaseItemDto] = [:]

    // MARK: - Ordered ID lists

    private(set) var movieIDs: [String] = []
    private(set) var tvShowIDs: [String] = []
    private(set) var episodeIDs: [String] = []
    private(set) var collectionIDs: [String] = []
    private(set) var playlistIDs: [String] = []
    private(set) var recommendedIDs: [String] = []
    private(set) var recentlyAddedMovieIDs: [String] = []
    private(set) var recentlyAddedShowIDs: [String] = []
    private(set) var recentlyAddedIDs: [String] = []
    private(set) var resumeShowIDs: [String] = []
    private(set) var heroCarouselItemIDs: [String] = []
    private(set) var genres: [GenreCount] = []
    
    // stores episode ids with their series id as key
    private(set) var episodesBySeriesID: [String: [String]] = [:]

    // MARK: - Lookup & Store Helpers

    subscript(itemID: String) -> BaseItemDto? {
        get {
            itemsByID[itemID]
        }
        set {
            itemsByID[itemID] = newValue
            if offlineCache[itemID] != nil, let newValue {
                offlineCache[itemID] = newValue
                saveOfflineCache()
            }
        }
    }

    func item(for itemID: String) -> BaseItemDto? {
        self[itemID]
    }

    func episodeItems(forSeriesID seriesID: String) -> [BaseItemDto] {
        return (episodesBySeriesID[seriesID] ?? []).compactMap { self[$0] }
    }

    func episodes(forSeriesID seriesID: String) -> [BaseItemDto] {
        episodeItems(forSeriesID: seriesID)
    }

    func parentSeriesId(childId id: String?) -> String? {
        guard let id, let item = self[id] else { return nil }
        return parentSeriesId(for: item)
    }

    func parentSeriesId(for item: BaseItemDto?) -> String? {
        guard let seriesID = item?.seriesID, let found = self[seriesID] else { return nil }
        return found.id
    }
    
    func parentSeriesItem(childId id: String?) -> BaseItemDto? {
        guard let id, let item = self[id] else { return nil }
        return parentSeriesItem(for: item)
    }

    func parentSeriesItem(for item: BaseItemDto?) -> BaseItemDto? {
        guard let seriesID = item?.seriesID else { return nil }
        return self[seriesID]
    }

    func parentSeries(childId id: String?) -> BaseItemDto? {
        parentSeriesItem(childId: id)
    }

    func parentSeries(for item: BaseItemDto?) -> BaseItemDto? {
        parentSeriesItem(for: item)
    }

    var tvSeriesCount: Int { tvShowIDs.count }
    var episodeCount: Int { episodeIDs.count }
    var favoritesCount: Int { favoriteIDs.count }

    // MARK: - Stats Collections for Results View (IDs)
    var inProgressMovieIDs: [String] {
        movieIDs
            .filter { id in
                self[id]?.isInProgress == true
            }
            .sorted {
                let a = self[$0]?.userData?.lastPlayedDate ?? .distantPast
                let b = self[$1]?.userData?.lastPlayedDate ?? .distantPast
                return a > b
            }
    }

    var favoriteIDs: [String] {
        let favMovies = movieIDs.filter { self[$0]?.isFavorite == true }
        let favShows = tvShowIDs.filter { self[$0]?.isFavorite == true }
        let starredShowIDs = Set(favShows)
        let favEpisodes = episodeIDs.filter { id in
            guard let ep = self[id], ep.isFavorite else { return false }
            let showID = parentSeriesId(for: ep) ?? ep.parentBackdropItemID
            if let showID, starredShowIDs.contains(showID) {
                return false
            }
            return true
        }
        return (favMovies + favShows + favEpisodes).sorted { lhs, rhs in
            let a = self[lhs]?.sortName ?? self[lhs]?.name ?? ""
            let b = self[rhs]?.sortName ?? self[rhs]?.name ?? ""
            return a < b
        }
    }
    
    var completedMovieIDs: [String] {
        movieIDs
            .filter { self[$0]?.isWatched == true }
            .sorted {
                let a = self[$0]?.userData?.lastPlayedDate ?? .distantPast
                let b = self[$1]?.userData?.lastPlayedDate ?? .distantPast
                return a > b
            }
    }

    // MARK: - Home Aggregates & Computed Stats (ID-Based)

    var completedCount: Int {
        movieIDs.reduce(0) { count, id in
            self[id]?.isWatched == true ? count + 1 : count
        }
    }


    // MARK: - Lifecycle & State

    @ObservationIgnored
    private let repository: any LibraryRepositoryProtocol
    @ObservationIgnored
    private let cacheStore: OfflineLibraryCacheStore
    @ObservationIgnored
    private let artworkCache: any ArtworkCacheServiceProtocol
    @ObservationIgnored
    private let eventBus: MediaEventBus

    @ObservationIgnored
    private var currentUserID: String?
    @ObservationIgnored
    private var currentClient: JellyfinClient?
    @ObservationIgnored
    private var eventTask: Task<Void, Never>?
    @ObservationIgnored
    private var offlineCache: [String: BaseItemDto] = [:]
    @ObservationIgnored
    private var isSavingOfflineCache = false
    @ObservationIgnored
    private var offlineCacheSavePending = false

    init(
        repository: any LibraryRepositoryProtocol = LiveLibraryRepository(),
        cacheStore: OfflineLibraryCacheStore = OfflineLibraryCacheStore(),
        artworkCache: any ArtworkCacheServiceProtocol = LiveArtworkCacheService(),
        eventBus: MediaEventBus
    ) {
        self.repository = repository
        self.cacheStore = cacheStore
        self.artworkCache = artworkCache
        self.eventBus = eventBus

        let cached = OfflineLibraryCacheStore.loadInitial(from: cacheStore.fileURL)
        if !cached.isEmpty {
            self.offlineCache = cached
            self.itemsByID = cached
        }

        eventTask = Task { @MainActor [weak self, eventBus] in
            for await event in eventBus.events() {
                guard let self else { break }
                switch event {
                case .userDataChanged(let dtos):
                    self.applyUserData(dtos)
                case .progressUpdated(let itemID, let positionTicks, let durationTicks):
                    self.updateProgress(for: itemID, positionTicks: positionTicks, totalTicks: durationTicks)
                case .containerContentsChanged:
                    break
                }
            }
        }
    }

    deinit {
        eventTask?.cancel()
    }

    private(set) var isLoading = false
    /// True once the first library fetch attempt has finished (successfully or not).
    private(set) var hasLoadedOnce = false
    var errorMessage: String?

    var isLibraryEmpty: Bool { movieIDs.isEmpty && tvShowIDs.isEmpty && episodeIDs.isEmpty }

    func clearSessionData() {
        currentUserID = nil
        currentClient = nil
        itemsByID = offlineCache
        movieIDs = []
        tvShowIDs = []
        episodeIDs = []
        collectionIDs = []
        playlistIDs = []
        recommendedIDs = []
        recentlyAddedMovieIDs = []
        recentlyAddedShowIDs = []
        recentlyAddedIDs = []
        resumeShowIDs = []
        heroCarouselItemIDs = []
        genres = []
        episodesBySeriesID = [:]
        errorMessage = nil
        hasLoadedOnce = false
    }

    func load(using client: JellyfinClient, userID: String? = nil) async {
        self.currentClient = client
        if let userID {
            self.currentUserID = userID
        }
        guard isLibraryEmpty else { return }
        guard !isLoading else { return }
        await refresh(using: client, userID: userID ?? currentUserID)
    }

    func refresh(using client: JellyfinClient, userID: String? = nil) async {
        self.currentClient = client
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }

        if let userID {
            self.currentUserID = userID
        }
        let effectiveUserID = userID ?? currentUserID

        do {
            let snapshot = try await repository.fetchLibrarySnapshot(using: client, userID: effectiveUserID)
            apply(snapshot)
            errorMessage = nil
            scheduleHeroCarouselPreparation()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = AppErrorMapper.userMessage(for: error)
        }
    }

    func registerCollection(_ item: BaseItemDto) {
        registerContainer(item, into: &collectionIDs)
    }

    func registerPlaylist(_ item: BaseItemDto) {
        registerContainer(item, into: &playlistIDs)
    }

    private func registerContainer(_ item: BaseItemDto, into list: inout [String]) {
        guard let id = item.id, !id.isEmpty else { return }
        itemsByID[id] = item
        if !list.contains(id) {
            list.append(id)
            list.sort {
                (itemsByID[$0]?.sortName ?? itemsByID[$0]?.name ?? "")
                    .localizedStandardCompare(itemsByID[$1]?.sortName ?? itemsByID[$1]?.name ?? "") == .orderedAscending
            }
        }
    }

    // MARK: - User Data & Playback Updates

    func applyUserData(_ dtos: [UserItemDataDto]) {
        var changedIDs = Set<String>()

        for dto in dtos {
            let itemID = dto.itemID ?? dto.key
            guard var item = self[itemID] else { continue }
            item.userData = dto
            self[itemID] = item
            changedIDs.insert(itemID)
        }

        guard !changedIDs.isEmpty else { return }

        resumeShowIDs.removeAll { id in
            guard changedIDs.contains(id) else { return false }
            guard let item = self[id] else { return true }
            return (!item.hasProgress && !item.isWatched) || item.isWatched
        }

        var offlineCacheChanged = false
        for id in changedIDs {
            if offlineCache[id] != nil, let updated = self[id] {
                offlineCache[id] = updated
                offlineCacheChanged = true
            }
            guard let item = self[id],
                  item.type == .episode,
                  item.isInProgress,
                  !resumeShowIDs.contains(id) else { continue }
            let seriesID = item.seriesID
            if let seriesID {
                resumeShowIDs.removeAll { self[$0]?.seriesID == seriesID }
            }
            resumeShowIDs.insert(id, at: 0)
        }
        if offlineCacheChanged {
            saveOfflineCache()
        }
    }

    func updateProgress(for itemID: String, positionTicks: Int, totalTicks: Int?) {
        guard var item = self[itemID] else { return }
        item.updateProgress(positionTicks: positionTicks, totalTicks: totalTicks)
        self[itemID] = item
        if offlineCache[itemID] != nil {
            offlineCache[itemID] = item
            saveOfflineCache()
        }

        guard item.type == .episode else { return }
        let seriesID = item.seriesID

        if item.isInProgress {
            resumeShowIDs.removeAll { existingID in
                existingID == itemID || (seriesID != nil && self[existingID]?.seriesID == seriesID)
            }
            resumeShowIDs.insert(itemID, at: 0)
        } else if item.isWatched {
            resumeShowIDs.removeAll { $0 == itemID }
        }
    }

    /// Refreshes the "Next Up" / continue-watching episode queue from the server.
    func refreshNextUp() async {
        guard let client = currentClient else { return }
        guard let nextUpItems = await repository.fetchNextUp(using: client, userID: currentUserID, limit: 20) else { return }

        for nextUpItem in nextUpItems {
            guard let id = nextUpItem.id else { continue }
            if var existing = self[id] {
                if let userData = nextUpItem.userData {
                    existing.userData = userData
                    self[id] = existing
                }
            } else {
                self[id] = nextUpItem
            }
        }

        let filteredNextUpIDs = nextUpItems.compactMap(\.id).filter { id in
            guard let item = self[id] else { return true }
            return !item.isUnplayedFirstEpisode
        }

        if filteredNextUpIDs != resumeShowIDs {
            resumeShowIDs = filteredNextUpIDs
        }
    }

    // MARK: - Internal Data Processing Pipeline

    private func apply(_ snapshot: LibrarySnapshot) {
        var newItemsByID: [String: BaseItemDto] = [:]

        func record(_ items: [BaseItemDto]) -> [String] {
            var ids: [String] = []
            ids.reserveCapacity(items.count)
            for item in items {
                guard let id = item.id else { continue }
                if newItemsByID[id] == nil {
                    newItemsByID[id] = item
                }
                ids.append(id)
            }
            return ids
        }

        let recordedMovieIDs      = record(snapshot.movies)
        let recordedShowIDs       = record(snapshot.tvShows)
        let recordedEpisodeIDs    = record(snapshot.episodes)
        let recordedCollectionIDs = record(snapshot.collections)
        let recordedPlaylistIDs   = record(snapshot.playlists)

        var groupedEpisodes: [String: [String]] = [:]
        for episode in snapshot.episodes {
            guard let epID = episode.id, let seriesID = episode.seriesID else { continue }
            groupedEpisodes[seriesID, default: []].append(epID)
        }

        var seenRecentIDs = Set<String>()
        var uniqueRecentIDs: [String] = []
        for id in snapshot.recentMovieIDs + snapshot.recentShowIDs {
            if seenRecentIDs.insert(id).inserted {
                uniqueRecentIDs.append(id)
            }
        }
        let sortedRecentIDs = uniqueRecentIDs.sorted { id1, id2 in
            let date1 = newItemsByID[id1]?.dateCreated ?? .distantPast
            let date2 = newItemsByID[id2]?.dateCreated ?? .distantPast
            return date1 > date2
        }

        let filteredResumeIDs = snapshot.nextUpIDs.filter { id in
            guard let item = newItemsByID[id] else { return true }
            return !item.isUnplayedFirstEpisode
        }

        var offlineCacheUpdated = false
        for (id, cached) in offlineCache {
            if let fresh = newItemsByID[id] {
                offlineCache[id] = fresh
                offlineCacheUpdated = true
            } else {
                newItemsByID[id] = cached
            }
        }
        if offlineCacheUpdated {
            saveOfflineCache()
        }

        itemsByID             = newItemsByID
        movieIDs              = recordedMovieIDs
        tvShowIDs             = recordedShowIDs
        episodeIDs            = recordedEpisodeIDs
        collectionIDs         = recordedCollectionIDs
        playlistIDs           = recordedPlaylistIDs
        recommendedIDs        = snapshot.recommendedIDs
        recentlyAddedMovieIDs = snapshot.recentMovieIDs
        recentlyAddedShowIDs  = snapshot.recentShowIDs
        recentlyAddedIDs      = sortedRecentIDs
        resumeShowIDs         = filteredResumeIDs
        episodesBySeriesID    = groupedEpisodes
        genres                = Self.computeGenres(
            movieIDs: recordedMovieIDs,
            tvShowIDs: recordedShowIDs,
            itemsByID: newItemsByID
        )

    }

    // MARK: - Hero Selection

    /// Picks up to six random movies or TV shows from across the library each time it loads.
    private func scheduleHeroCarouselPreparation() {
        let pool = movieIDs + tvShowIDs
        guard !pool.isEmpty else {
            heroCarouselItemIDs = []
            return
        }

        heroCarouselItemIDs = Array(pool.shuffled().prefix(6))
    }

    private static func computeGenres(
        movieIDs: [String],
        tvShowIDs: [String],
        itemsByID: [String: BaseItemDto]
    ) -> [GenreCount] {
        var genreCounts: [String: Int] = [:]
        for id in (movieIDs + tvShowIDs) {
            guard let item = itemsByID[id] else { continue }
            for genre in item.genres ?? [] {
                genreCounts[genre, default: 0] += 1
            }
        }
        return genreCounts
            .map { GenreCount(name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                lhs.count != rhs.count ? lhs.count > rhs.count : lhs.name < rhs.name
            }
    }

    // MARK: - Prefetching & Artwork

    func prefetchBackdrops(around index: Int, itemIDs: [String]? = nil, client: JellyfinClient) {
        let targetIDs = itemIDs ?? heroCarouselItemIDs
        let neighbors = [index - 1, index, index + 1]
            .filter { $0 >= 0 && $0 < targetIDs.count }
        var cardURLs: [URL] = []
        var urls: [URL] = []
        for idx in neighbors {
            guard let item = self[targetIDs[idx]] else { continue }
            if let cardURL = item.heroCardArtworkURL(client: client) {
                cardURLs.append(cardURL)
                urls.append(cardURL)
            }
            if let logoURL = item.logoURL(client: client, maxWidth: 1600, quality: 100) {
                urls.append(logoURL)
            }
        }
        if !urls.isEmpty {
            artworkCache.prefetchURLs(urls)
        }
        if !cardURLs.isEmpty {
            artworkCache.prefetchURLs(cardURLs, context: HeroBackdropView.blurContext(radius: 15))
        }
    }

    func refreshMediaArtwork(using client: JellyfinClient? = nil) async {
        guard let client = client ?? currentClient else { return }
        prefetchArtwork(client: client)
    }

    func prefetchPosters(around index: Int, client: JellyfinClient) {
        let targetIDs = movieIDs
        let neighbors = [index - 1, index, index + 1]
            .filter { $0 >= 0 && $0 < targetIDs.count }
        let urls: [URL] = neighbors.compactMap { idx -> URL? in
            self[targetIDs[idx]]?.posterURL(client: client)
        }
        artworkCache.prefetchURLs(urls)
    }

    func prefetchArtwork(client: JellyfinClient) {
        var backdropURLs: [URL] = []
        for id in heroCarouselItemIDs.prefix(10) {
            if let cardURL = self[id]?.heroCardArtworkURL(client: client) {
                backdropURLs.append(cardURL)
            }
        }
        if !backdropURLs.isEmpty {
            artworkCache.prefetchURLs(backdropURLs)
        }

        var posterURLs: [URL] = []
        let cardIDs = movieIDs.prefix(50) + tvShowIDs.prefix(50) + collectionIDs.prefix(20) + playlistIDs.prefix(20)
        for id in cardIDs {
            if let url = self[id]?.posterURL(client: client) {
                posterURLs.append(url)
            }
        }
        if !posterURLs.isEmpty {
            artworkCache.prefetchURLs(posterURLs)
        }
    }

    // MARK: - Offline Download Metadata Cache

    func cacheOfflineItems(_ items: [BaseItemDto]) {
        var changed = false
        for item in items {
            guard let id = item.id, !id.isEmpty else { continue }
            if itemsByID[id] == nil || (item.mediaSources != nil && itemsByID[id]?.mediaSources == nil) {
                itemsByID[id] = item
            }
            offlineCache[id] = itemsByID[id] ?? item
            changed = true

            if let seriesID = item.seriesID, let series = itemsByID[seriesID], offlineCache[seriesID] == nil {
                offlineCache[seriesID] = series
            }
        }
        if changed {
            saveOfflineCache()
        }
    }

    func pruneOfflineCache(keepingIDs: Set<String>) {
        var keep = keepingIDs
        for id in keepingIDs {
            if let item = offlineCache[id] ?? itemsByID[id] {
                if let seriesID = item.seriesID { keep.insert(seriesID) }
                if let parentID = item.parentBackdropItemID { keep.insert(parentID) }
            }
        }
        let filtered = offlineCache.filter { keep.contains($0.key) }
        guard filtered.count != offlineCache.count else { return }
        offlineCache = filtered
        saveOfflineCache()
    }

    private func saveOfflineCache() {
        guard !isSavingOfflineCache else {
            offlineCacheSavePending = true
            return
        }
        isSavingOfflineCache = true
        let snapshot = offlineCache
        let cacheStore = self.cacheStore
        Task.detached(priority: .utility) { [weak self] in
            await cacheStore.save(snapshot)
            await MainActor.run {
                guard let self else { return }
                self.isSavingOfflineCache = false
                if self.offlineCacheSavePending {
                    self.offlineCacheSavePending = false
                    self.saveOfflineCache()
                }
            }
        }
    }
}
