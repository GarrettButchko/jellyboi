//
//  MediaOrganizationViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import Foundation
import JellyfinAPI
import Observation

@MainActor
@Observable
final class MediaOrganizationViewModel {
    let sheet: MediaOrganizationSheet

    var containers: [BaseItemDto] = []
    var selectedContainerID: String? = nil // nil == "New..."
    var newName: String = ""
    var optionToggleValue: Bool
    var isLoadingList: Bool = false
    var isSubmitting: Bool = false
    var errorMessage: String? = nil

    private let repository: any MediaOrganizationRepositoryProtocol
    private let library: LibraryViewModel
    private let serverViewModel: ServerViewModel
    private let eventBus: MediaEventBus

    init(
        sheet: MediaOrganizationSheet,
        repository: any MediaOrganizationRepositoryProtocol = LiveMediaOrganizationRepository(),
        library: LibraryViewModel,
        serverViewModel: ServerViewModel,
        eventBus: MediaEventBus
    ) {
        self.sheet = sheet
        self.repository = repository
        self.library = library
        self.serverViewModel = serverViewModel
        self.eventBus = eventBus
        switch sheet {
        case .collection:
            self.optionToggleValue = true
        case .playlist:
            self.optionToggleValue = false
        }
    }

    var isCollection: Bool {
        if case .collection = sheet { return true }
        return false
    }

    var isCreatingNew: Bool {
        selectedContainerID == nil
    }

    var sheetTitle: String {
        isCollection ? "Add to Collection" : "Add to Playlist"
    }

    var fieldLabel: String {
        isCollection ? "Collection" : "Playlist"
    }

    var fieldIcon: String {
        isCollection ? "square.stack.3d.up" : "music.note.list"
    }

    var namePlaceholder: String {
        isCollection ? "Example: Star Wars Collection" : "Enter playlist name"
    }

    var submitTitle: String {
        isCollection ? "OK" : "Add"
    }

    var selectedContainerTitle: String {
        guard let selectedContainerID else { return "New..." }
        return containers.first(where: { $0.id == selectedContainerID })?.name ?? fieldLabel
    }

    var canSubmit: Bool {
        guard !isSubmitting else { return false }
        if isCreatingNew {
            return !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return selectedContainerID != nil
    }

    func selectContainer(_ id: String?) {
        selectedContainerID = id
        errorMessage = nil
    }

    func loadContainers() async {
        let cachedIDs = isCollection ? library.collectionIDs : library.playlistIDs
        containers = cachedIDs.compactMap { library.item(for: $0) }
        guard let client = serverViewModel.client else { return }

        isLoadingList = true
        defer { isLoadingList = false }

        let userID = serverViewModel.currentUser?.id
        let fetched: [BaseItemDto]? = isCollection
            ? (try? await repository.fetchCollections(client: client, userID: userID))
            : (try? await repository.fetchPlaylists(client: client, userID: userID))

        if let fetched {
            containers = fetched.sorted {
                ($0.sortName ?? $0.name ?? "").localizedStandardCompare($1.sortName ?? $1.name ?? "") == .orderedAscending
            }
            for entry in fetched {
                if isCollection {
                    library.registerCollection(entry)
                } else {
                    library.registerPlaylist(entry)
                }
            }
        }
    }

    func submit() async -> Bool {
        let targetItem = sheet.item
        guard let client = serverViewModel.client, let itemID = targetItem.id, !itemID.isEmpty else {
            errorMessage = "Unable to connect to Jellyfin server."
            return false
        }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let userID = serverViewModel.currentUser?.id

        do {
            let targetID: String
            if let existingID = selectedContainerID {
                if isCollection {
                    try await repository.addItemsToCollection(collectionID: existingID, itemIDs: [itemID], client: client)
                } else {
                    try await repository.addItemsToPlaylist(
                        playlistID: existingID,
                        itemIDs: [itemID],
                        userID: userID,
                        client: client
                    )
                }
                targetID = existingID
            } else {
                let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                let createdID: String?
                let fallbackKind: BaseItemKind
                if isCollection {
                    createdID = try await repository.createCollection(
                        name: trimmedName,
                        itemIDs: [itemID],
                        searchInternetMetadata: optionToggleValue,
                        client: client
                    )
                    fallbackKind = .boxSet
                } else {
                    createdID = try await repository.createPlaylist(
                        name: trimmedName,
                        itemIDs: [itemID],
                        userID: userID,
                        isPublic: optionToggleValue,
                        client: client
                    )
                    fallbackKind = .playlist
                }
                targetID = createdID ?? ""
                if !targetID.isEmpty {
                    let fetched = await repository.fetchItemOrNil(itemID: targetID, userID: userID, client: client)
                    let dto = fetched ?? BaseItemDto(id: targetID, name: trimmedName, type: fallbackKind)
                    if isCollection {
                        library.registerCollection(dto)
                    } else {
                        library.registerPlaylist(dto)
                    }
                }
            }
            if !targetID.isEmpty {
                eventBus.publishContainerContentsChanged(containerID: targetID)
            }
            return true
        } catch {
            errorMessage = AppErrorMapper.userMessage(for: error)
            return false
        }
    }
}
