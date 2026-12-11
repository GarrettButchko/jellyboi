//
//  MediaRepositories.swift
//  JellyBoi
//

import Foundation
import Get
import JellyfinAPI

// MARK: - Library Snapshot

struct LibrarySnapshot: @unchecked Sendable {
    let movies: [BaseItemDto]
    let tvShows: [BaseItemDto]
    let episodes: [BaseItemDto]
    let collections: [BaseItemDto]
    let playlists: [BaseItemDto]
    let recommendedIDs: [String]
    let recentMovieIDs: [String]
    let recentShowIDs: [String]
    let nextUpIDs: [String]
}

// MARK: - Library Repository

protocol LibraryRepositoryProtocol: Sendable {
    func fetchLibrarySnapshot(using client: JellyfinClient, userID: String?) async throws -> LibrarySnapshot
    func fetchNextUp(using client: JellyfinClient, userID: String?, limit: Int) async -> [BaseItemDto]?
}

struct LiveLibraryRepository: LibraryRepositoryProtocol {
    func fetchLibrarySnapshot(using client: JellyfinClient, userID: String?) async throws -> LibrarySnapshot {
        let moviesParams = Paths.GetItemsParameters.movies(userID: userID)
        let showsParams = Paths.GetItemsParameters.tvShows(userID: userID)
        let episodesParams = Paths.GetItemsParameters.episodes(userID: userID)
        let collectionsParams = Paths.GetItemsParameters.collections(userID: userID)
        let playlistsParams = Paths.GetItemsParameters.playlists(userID: userID)
        let recommendedParams = Paths.GetItemsParameters.recommended(userID: userID)
        let recentMoviesParams = Paths.GetItemsParameters.recentMovies(userID: userID)
        let recentShowsParams = Paths.GetItemsParameters.recentShows(userID: userID)
        let nextUpParams = Paths.GetNextUpParameters.standard(userID: userID, limit: 20)

        async let moviesResponse       = client.send(Paths.getItems(parameters: moviesParams))
        async let showsResponse        = client.send(Paths.getItems(parameters: showsParams))
        async let episodesResponse     = try? client.send(Paths.getItems(parameters: episodesParams))
        async let collectionsResponse  = try? client.send(Paths.getItems(parameters: collectionsParams))
        async let playlistsResponse    = try? client.send(Paths.getItems(parameters: playlistsParams))
        async let recommendedResponse  = try? client.send(Paths.getItems(parameters: recommendedParams))
        async let recentMoviesResponse = try? client.send(Paths.getItems(parameters: recentMoviesParams))
        async let recentShowsResponse  = try? client.send(Paths.getItems(parameters: recentShowsParams))
        async let nextUpResponse       = try? client.send(Paths.getNextUp(parameters: nextUpParams))

        let fetchedMovies         = (try await moviesResponse).value.items ?? []
        let fetchedShows          = (try await showsResponse).value.items ?? []
        let fetchedEpisodes       = (await episodesResponse)?.value.items ?? []
        let fetchedCollections    = (await collectionsResponse)?.value.items ?? []
        let fetchedPlaylists      = (await playlistsResponse)?.value.items ?? []
        let fetchedRecommendedIDs = (await recommendedResponse)?.value.items?.compactMap(\.id) ?? []
        let fetchedRecentMovieIDs = (await recentMoviesResponse)?.value.items?.compactMap(\.id) ?? []
        let fetchedRecentShowIDs  = (await recentShowsResponse)?.value.items?.compactMap(\.id) ?? []
        let fetchedNextUpIDs      = (await nextUpResponse)?.value.items?.compactMap(\.id) ?? []

        return LibrarySnapshot(
            movies: fetchedMovies,
            tvShows: fetchedShows,
            episodes: fetchedEpisodes,
            collections: fetchedCollections,
            playlists: fetchedPlaylists,
            recommendedIDs: fetchedRecommendedIDs,
            recentMovieIDs: fetchedRecentMovieIDs,
            recentShowIDs: fetchedRecentShowIDs,
            nextUpIDs: fetchedNextUpIDs
        )
    }

    func fetchNextUp(using client: JellyfinClient, userID: String?, limit: Int) async -> [BaseItemDto]? {
        let params = Paths.GetNextUpParameters.standard(userID: userID, limit: limit)
        guard let response = try? await client.send(Paths.getNextUp(parameters: params)) else { return nil }
        return response.value.items ?? []
    }
}

// MARK: - Media Actions Repository

protocol MediaActionsRepositoryProtocol: Sendable {
    func setFavorite(
        _ isFavorite: Bool,
        itemID: String,
        client: JellyfinClient,
        userID: String?
    ) async throws -> UserItemDataDto

    func resetProgress(
        for item: BaseItemDto,
        episodes: [BaseItemDto],
        client: JellyfinClient,
        userID: String?
    ) async -> (dtos: [UserItemDataDto], allSucceeded: Bool)
}

struct LiveMediaActionsRepository: MediaActionsRepositoryProtocol {
    func setFavorite(
        _ isFavorite: Bool,
        itemID: String,
        client: JellyfinClient,
        userID: String?
    ) async throws -> UserItemDataDto {
        try await client.setFavorite(isFavorite, itemID: itemID, userID: userID)
    }

    func resetProgress(
        for item: BaseItemDto,
        episodes: [BaseItemDto],
        client: JellyfinClient,
        userID: String?
    ) async -> (dtos: [UserItemDataDto], allSucceeded: Bool) {
        guard let itemID = item.id else { return ([], false) }

        var targets = [itemID]
        if item.type == .series || item.type == .season {
            targets += episodes.filter { $0.isWatched || $0.hasProgress }.compactMap(\.id)
        }

        var (dtos, failures) = await Self.markUnplayed(targets, client: client, userID: userID)

        if targets.count > 1,
           let refreshed = try? await client.fetchItem(itemID: itemID, userID: userID),
           let userData = refreshed.userData {
            dtos.append(userData)
        }

        return (dtos, failures == 0 && !dtos.isEmpty)
    }

    private static func markUnplayed(
        _ itemIDs: [String],
        client: JellyfinClient,
        userID: String?,
        limit: Int = 4
    ) async -> (dtos: [UserItemDataDto], failures: Int) {
        await withTaskGroup(of: UserItemDataDto?.self) { group in
            var pending = itemIDs[...]

            for _ in 0..<min(limit, itemIDs.count) {
                guard let id = pending.popFirst() else { break }
                group.addTask { try? await client.markUnplayed(itemID: id, userID: userID) }
            }

            var collected: [UserItemDataDto] = []
            while let result = await group.next() {
                if let dto = result { collected.append(dto) }
                if let id = pending.popFirst() {
                    group.addTask { try? await client.markUnplayed(itemID: id, userID: userID) }
                }
            }

            return (collected, itemIDs.count - collected.count)
        }
    }
}

// MARK: - Media Detail Repository

protocol MediaDetailRepositoryProtocol: Sendable {
    func fetchItem(itemID: String, client: JellyfinClient, userID: String?) async -> BaseItemDto?
    func fetchSortedSeasons(seriesID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto]
    func fetchEpisodes(seriesID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto]
    func fetchSortedCollectionItems(collectionID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto]
    func fetchPlaylistItems(playlistID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto]
    func fetchSimilarItems(itemID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto]
    func fetchSpecialFeatures(itemID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto]
    func fetchPlaybackInfo(itemID: String, client: JellyfinClient, userID: String?) async throws -> PlaybackInfoResponse
    func removeCollectionItem(collectionID: String, itemID: String, client: JellyfinClient) async throws
    func removePlaylistEntry(playlistID: String, entryID: String, client: JellyfinClient) async throws
}

struct LiveMediaDetailRepository: MediaDetailRepositoryProtocol {
    func fetchItem(itemID: String, client: JellyfinClient, userID: String?) async -> BaseItemDto? {
        await client.fetchItemOrNil(itemID: itemID, userID: userID)
    }

    func fetchSortedSeasons(seriesID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto] {
        let seasonResult = await client.fetchSeasonsOrEmpty(seriesID: seriesID, userID: userID)
        let filtered = seasonResult.filter { season in
            let num = season.indexNumber ?? season.parentIndexNumber ?? 0
            guard num != 0 else { return false }
            return season.type == .season
        }
        return (filtered.isEmpty ? seasonResult : filtered).sorted {
            let s0 = $0.indexNumber ?? $0.parentIndexNumber ?? 0
            let s1 = $1.indexNumber ?? $1.parentIndexNumber ?? 0
            return s0 < s1
        }
    }

    func fetchEpisodes(seriesID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto] {
        await client.fetchEpisodesOrEmpty(seriesID: seriesID, userID: userID)
    }

    func fetchSortedCollectionItems(collectionID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto] {
        let items = await client.fetchCollectionItemsOrEmpty(collectionID: collectionID, userID: userID)
        return items.sorted { a, b in
            let dateA = a.premiereDate ?? (a.productionYear.flatMap { Calendar.current.date(from: DateComponents(year: $0)) } ?? .distantPast)
            let dateB = b.premiereDate ?? (b.productionYear.flatMap { Calendar.current.date(from: DateComponents(year: $0)) } ?? .distantPast)
            if dateA != dateB {
                return dateA < dateB
            }
            return (a.sortName ?? a.name ?? "") < (b.sortName ?? b.name ?? "")
        }
    }

    func fetchPlaylistItems(playlistID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto] {
        await client.fetchPlaylistItemsOrEmpty(playlistID: playlistID, userID: userID)
    }

    func fetchSimilarItems(itemID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto] {
        await client.fetchSimilarItems(itemID: itemID, userID: userID)
    }

    func fetchSpecialFeatures(itemID: String, client: JellyfinClient, userID: String?) async -> [BaseItemDto] {
        await client.fetchSpecialFeatures(itemID: itemID, userID: userID)
    }

    func fetchPlaybackInfo(itemID: String, client: JellyfinClient, userID: String?) async throws -> PlaybackInfoResponse {
        try await client.fetchPlaybackInfo(itemID: itemID, userID: userID)
    }

    func removeCollectionItem(collectionID: String, itemID: String, client: JellyfinClient) async throws {
        try await client.removeItemsFromCollection(collectionID: collectionID, itemIDs: [itemID])
    }

    func removePlaylistEntry(playlistID: String, entryID: String, client: JellyfinClient) async throws {
        try await client.removeItemsFromPlaylist(playlistID: playlistID, entryIDs: [entryID])
    }
}

// MARK: - Media Organization Repository

protocol MediaOrganizationRepositoryProtocol: Sendable {
    func fetchCollections(client: JellyfinClient, userID: String?) async throws -> [BaseItemDto]
    func fetchPlaylists(client: JellyfinClient, userID: String?) async throws -> [BaseItemDto]
    func createCollection(
        name: String,
        itemIDs: [String],
        searchInternetMetadata: Bool,
        client: JellyfinClient
    ) async throws -> String?
    func addItemsToCollection(collectionID: String, itemIDs: [String], client: JellyfinClient) async throws
    func createPlaylist(
        name: String,
        itemIDs: [String],
        userID: String?,
        isPublic: Bool,
        client: JellyfinClient
    ) async throws -> String?
    func addItemsToPlaylist(
        playlistID: String,
        itemIDs: [String],
        userID: String?,
        client: JellyfinClient
    ) async throws
    func fetchItemOrNil(itemID: String, userID: String?, client: JellyfinClient) async -> BaseItemDto?
}

struct LiveMediaOrganizationRepository: MediaOrganizationRepositoryProtocol {
    func fetchCollections(client: JellyfinClient, userID: String?) async throws -> [BaseItemDto] {
        try await client.fetchCollections(userID: userID)
    }

    func fetchPlaylists(client: JellyfinClient, userID: String?) async throws -> [BaseItemDto] {
        try await client.fetchPlaylists(userID: userID)
    }

    func createCollection(
        name: String,
        itemIDs: [String],
        searchInternetMetadata: Bool,
        client: JellyfinClient
    ) async throws -> String? {
        try await client.createCollection(
            name: name,
            itemIDs: itemIDs,
            searchInternetMetadata: searchInternetMetadata
        ).id
    }

    func addItemsToCollection(collectionID: String, itemIDs: [String], client: JellyfinClient) async throws {
        try await client.addItemsToCollection(collectionID: collectionID, itemIDs: itemIDs)
    }

    func createPlaylist(
        name: String,
        itemIDs: [String],
        userID: String?,
        isPublic: Bool,
        client: JellyfinClient
    ) async throws -> String? {
        try await client.createPlaylist(
            name: name,
            itemIDs: itemIDs,
            userID: userID,
            isPublic: isPublic,
            mediaType: .video
        ).id
    }

    func addItemsToPlaylist(
        playlistID: String,
        itemIDs: [String],
        userID: String?,
        client: JellyfinClient
    ) async throws {
        try await client.addItemsToPlaylist(playlistID: playlistID, itemIDs: itemIDs, userID: userID)
    }

    func fetchItemOrNil(itemID: String, userID: String?, client: JellyfinClient) async -> BaseItemDto? {
        await client.fetchItemOrNil(itemID: itemID, userID: userID)
    }
}

// MARK: - Cast & Crew Repository

protocol CastCrewRepositoryProtocol: Sendable {
    func fetchPersonDetail(person: BaseItemPerson, client: JellyfinClient, userID: String?) async -> BaseItemDto?
    func fetchPersonMedia(
        itemTypes: [BaseItemKind],
        personID: String?,
        personName: String?,
        client: JellyfinClient,
        userID: String?
    ) async -> [BaseItemDto]
}

struct LiveCastCrewRepository: CastCrewRepositoryProtocol {
    func fetchPersonDetail(person: BaseItemPerson, client: JellyfinClient, userID: String?) async -> BaseItemDto? {
        do {
            if let id = person.id, !id.isEmpty {
                return try await client.fetchItem(itemID: id, userID: userID)
            } else if let name = person.name, !name.isEmpty {
                return try await client.fetchPerson(name: name, userID: userID)
            }
            return nil
        } catch {
            if let name = person.name, !name.isEmpty {
                return await client.fetchPersonOrNil(name: name, userID: userID)
            }
            return nil
        }
    }

    func fetchPersonMedia(
        itemTypes: [BaseItemKind],
        personID: String?,
        personName: String?,
        client: JellyfinClient,
        userID: String?
    ) async -> [BaseItemDto] {
        let params = Paths.GetItemsParameters.personItems(
            personID: personID,
            personName: personName,
            userID: userID,
            itemTypes: itemTypes
        )

        do {
            var items = try await client.fetchItems(parameters: params)

            if items.isEmpty, let name = personName, !name.isEmpty, params.personIDs != nil {
                var nameParams = params
                nameParams.personIDs = nil
                nameParams.person = name
                let nameItems = await client.fetchItemsOrEmpty(parameters: nameParams)
                if !nameItems.isEmpty {
                    items = nameItems
                }
            }

            var seen = Set<String>()
            return items.filter { item in
                guard let id = item.id else { return false }
                return seen.insert(id).inserted
            }
        } catch {
            if let name = personName, !name.isEmpty {
                let fallbackParams = Paths.GetItemsParameters.personItems(
                    personName: name,
                    userID: userID,
                    itemTypes: itemTypes
                )
                let fallbackItems = await client.fetchItemsOrEmpty(parameters: fallbackParams)
                var seen = Set<String>()
                return fallbackItems.filter { item in
                    guard let id = item.id else { return false }
                    return seen.insert(id).inserted
                }
            }
            return []
        }
    }
}
