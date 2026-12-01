//
//  JellyfinCollectionAPI.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import Foundation
import Get
import JellyfinAPI

// MARK: - Collection Query Presets

nonisolated extension Paths.GetItemsParameters {

    /// Preset for fetching collections / box sets.
    public static func collections(
        userID: String?,
        sortBy: [ItemSortBy] = [.sortName],
        sortOrder: [JellyfinAPI.SortOrder] = [.ascending],
        limit: Int? = nil
    ) -> Paths.GetItemsParameters {
        standard(
            userID: userID,
            includeItemTypes: [.boxSet],
            sortBy: sortBy,
            sortOrder: sortOrder,
            limit: limit
        )
    }

    /// Preset for collection / box set contents.
    public static func collectionItems(
        collectionID: String,
        userID: String?
    ) -> Paths.GetItemsParameters {
        var params = Paths.GetItemsParameters()
        params.userID = userID
        params.parentID = collectionID
        params.isRecursive = true
        params.isCollapseBoxSetItems = false
        params.fields = playbackItemFields
        params.enableUserData = userID != nil
        params.enableImages = true
        return params
    }
}

// MARK: - JellyfinClient Collection APIs

extension JellyfinClient {

    /// Fetches all collections (BoxSets) accessible to the user.
    public func fetchCollections(userID: String?) async throws -> [BaseItemDto] {
        try await fetchItems(parameters: .collections(userID: userID))
    }

    /// Fetches items inside a collection (BoxSet).
    public func fetchCollectionItems(collectionID: String, userID: String?) async throws -> [BaseItemDto] {
        try await fetchItems(parameters: .collectionItems(collectionID: collectionID, userID: userID))
    }

    /// Safely fetches items inside a collection (BoxSet), returning an empty array on error.
    public func fetchCollectionItemsOrEmpty(collectionID: String, userID: String?) async -> [BaseItemDto] {
        (try? await fetchCollectionItems(collectionID: collectionID, userID: userID)) ?? []
    }

    /// Creates a new collection on the server.
    /// - Parameter searchInternetMetadata: When true, leaves metadata unlocked (`isLocked = false`) so Jellyfin fetches artwork/metadata.
    @discardableResult
    public func createCollection(
        name: String,
        itemIDs: [String] = [],
        parentID: String? = nil,
        searchInternetMetadata: Bool = true
    ) async throws -> CollectionCreationResult {
        let params = Paths.CreateCollectionParameters(
            name: name,
            ids: itemIDs.isEmpty ? nil : itemIDs,
            parentID: parentID,
            isLocked: !searchInternetMetadata
        )
        return try await send(Paths.createCollection(parameters: params)).value
    }

    /// Adds one or more items to an existing collection.
    public func addItemsToCollection(collectionID: String, itemIDs: [String]) async throws {
        guard !itemIDs.isEmpty else { return }
        _ = try await send(Paths.addToCollection(collectionID: collectionID, ids: itemIDs))
    }

    /// Removes one or more items from a collection.
    public func removeItemsFromCollection(collectionID: String, itemIDs: [String]) async throws {
        guard !itemIDs.isEmpty else { return }
        _ = try await send(Paths.removeFromCollection(collectionID: collectionID, ids: itemIDs))
    }

    /// Deletes a collection item from the server.
    public func deleteCollection(collectionID: String) async throws {
        _ = try await send(Paths.deleteItem(itemID: collectionID))
    }
}
