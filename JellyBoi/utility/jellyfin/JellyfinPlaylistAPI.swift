//
//  JellyfinPlaylistAPI.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import Foundation
import Get
import JellyfinAPI

// MARK: - Playlist Query Presets

nonisolated extension Paths.GetItemsParameters {

    /// Preset for fetching user playlists.
    public static func playlists(
        userID: String?,
        sortBy: [ItemSortBy] = [.sortName],
        sortOrder: [JellyfinAPI.SortOrder] = [.ascending],
        limit: Int? = nil
    ) -> Paths.GetItemsParameters {
        standard(
            userID: userID,
            includeItemTypes: [.playlist],
            sortBy: sortBy,
            sortOrder: sortOrder,
            fields: tvShowFields,
            limit: limit
        )
    }
}

nonisolated extension Paths.GetPlaylistItemsParameters {

    /// Standard preset for fetching items in a playlist with playback metadata.
    public static func standard(
        userID: String?,
        fields: [ItemFields] = Paths.GetItemsParameters.playbackItemFields,
        startIndex: Int? = nil,
        limit: Int? = nil
    ) -> Paths.GetPlaylistItemsParameters {
        Paths.GetPlaylistItemsParameters(
            userID: userID,
            startIndex: startIndex,
            limit: limit,
            fields: fields,
            enableImages: true,
            enableUserData: userID != nil
        )
    }
}

// MARK: - JellyfinClient Playlist APIs

extension JellyfinClient {

    /// Fetches all playlists accessible to the user.
    public func fetchPlaylists(userID: String?) async throws -> [BaseItemDto] {
        try await fetchItems(parameters: .playlists(userID: userID))
    }

    /// Fetches playlist permissions and share metadata.
    public func fetchPlaylistMetadata(playlistID: String) async throws -> PlaylistDto {
        try await send(Paths.getPlaylist(playlistID: playlistID)).value
    }

    /// Fetches ordered items inside a playlist (each item includes `playlistItemID` for removal/reordering).
    public func fetchPlaylistItems(playlistID: String, userID: String?) async throws -> [BaseItemDto] {
        let params = Paths.GetPlaylistItemsParameters.standard(userID: userID)
        let response = try await send(Paths.getPlaylistItems(playlistID: playlistID, parameters: params)).value
        return response.items ?? []
    }

    /// Safely fetches ordered items inside a playlist, returning an empty array on error.
    public func fetchPlaylistItemsOrEmpty(playlistID: String, userID: String?) async -> [BaseItemDto] {
        (try? await fetchPlaylistItems(playlistID: playlistID, userID: userID)) ?? []
    }

    /// Creates a new playlist on the server.
    @discardableResult
    public func createPlaylist(
        name: String,
        itemIDs: [String] = [],
        userID: String?,
        isPublic: Bool = false,
        mediaType: MediaType? = .video
    ) async throws -> PlaylistCreationResult {
        let dto = CreatePlaylistDto(
            ids: itemIDs.isEmpty ? nil : itemIDs,
            isPublic: isPublic,
            mediaType: mediaType,
            name: name,
            userID: userID
        )
        return try await send(Paths.createPlaylist(dto)).value
    }

    /// Appends or inserts one or more items into an existing playlist.
    public func addItemsToPlaylist(
        playlistID: String,
        itemIDs: [String],
        userID: String?,
        position: Int? = nil
    ) async throws {
        guard !itemIDs.isEmpty else { return }
        let params = Paths.AddItemToPlaylistParameters(
            ids: itemIDs,
            position: position,
            userID: userID
        )
        _ = try await send(Paths.addItemToPlaylist(playlistID: playlistID, parameters: params))
    }

    /// Removes entries from a playlist using their `BaseItemDto.playlistItemID` values.
    public func removeItemsFromPlaylist(playlistID: String, entryIDs: [String]) async throws {
        guard !entryIDs.isEmpty else { return }
        _ = try await send(Paths.removeItemFromPlaylist(playlistID: playlistID, entryIDs: entryIDs))
    }

    /// Moves a playlist entry to a new zero-based index.
    public func movePlaylistItem(playlistID: String, itemID: String, newIndex: Int) async throws {
        _ = try await send(Paths.moveItem(playlistID: playlistID, itemID: itemID, newIndex: newIndex))
    }

    /// Updates playlist metadata or sharing settings.
    public func updatePlaylist(playlistID: String, _ dto: UpdatePlaylistDto) async throws {
        _ = try await send(Paths.updatePlaylist(playlistID: playlistID, dto))
    }

    /// Deletes a playlist from the server.
    public func deletePlaylist(playlistID: String) async throws {
        _ = try await send(Paths.deleteItem(itemID: playlistID))
    }
}
