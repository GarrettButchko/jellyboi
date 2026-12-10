//
//  MediaOrganizationSheets.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

extension Notification.Name {
    static let mediaContainerContentsChanged = Notification.Name("mediaContainerContentsChanged")
}

enum MediaOrganizationSheet: Identifiable {
    case collection(BaseItemDto)
    case playlist(BaseItemDto)

    var id: String {
        switch self {
        case .collection(let item):
            return "collection-\(item.id ?? "")"
        case .playlist(let item):
            return "playlist-\(item.id ?? "")"
        }
    }

    var item: BaseItemDto {
        switch self {
        case .collection(let item), .playlist(let item):
            return item
        }
    }
}

extension EnvironmentValues {
    @Entry var presentMediaOrganizationSheet: (MediaOrganizationSheet) -> Void = { _ in }
}

// MARK: - Add to Collection / Playlist Sheet

struct AddToMediaContainerSheet: View {
    let sheet: MediaOrganizationSheet

    @Environment(\.dismiss) private var dismiss
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel

    @State private var containers: [BaseItemDto] = []
    @State private var selectedContainerID: String? = nil // nil == "New..."
    @State private var newName: String = ""
    @State private var optionToggleValue: Bool
    @State private var isLoadingList: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String? = nil

    init(sheet: MediaOrganizationSheet) {
        self.sheet = sheet
        switch sheet {
        case .collection:
            _optionToggleValue = State(initialValue: true)
        case .playlist:
            _optionToggleValue = State(initialValue: false)
        }
    }

    private var isCollection: Bool {
        if case .collection = sheet { return true }
        return false
    }

    private var isCreatingNew: Bool {
        selectedContainerID == nil
    }

    private var sheetTitle: String {
        isCollection ? "Add to Collection" : "Add to Playlist"
    }

    private var fieldLabel: String {
        isCollection ? "Collection" : "Playlist"
    }

    private var fieldIcon: String {
        isCollection ? "square.stack.3d.up" : "music.note.list"
    }

    private var namePlaceholder: String {
        isCollection ? "Example: Star Wars Collection" : "Enter playlist name"
    }

    private var submitTitle: String {
        isCollection ? "OK" : "Add"
    }

    private var selectedContainerTitle: String {
        guard let selectedContainerID else { return "New..." }
        return containers.first(where: { $0.id == selectedContainerID })?.name ?? fieldLabel
    }

    private var canSubmit: Bool {
        guard !isSubmitting else { return false }
        if isCreatingNew {
            return !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return selectedContainerID != nil
    }

    var body: some View {
        OrganizationSheetContainer(title: sheetTitle) {
            if isCollection {
                Text("Collections allow you to create personalized groupings of movies and other library content.")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Color.mainOpp.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }

            OrganizationDropdownField(
                label: fieldLabel,
                icon: fieldIcon,
                value: selectedContainerTitle
            ) {
                Button {
                    selectedContainerID = nil
                    errorMessage = nil
                } label: {
                    if selectedContainerID == nil {
                        Label("New...", systemImage: "checkmark")
                    } else {
                        Text("New...")
                    }
                }

                if !containers.isEmpty {
                    Divider()
                    ForEach(containers, id: \.id) { container in
                        if let id = container.id {
                            let title = container.name ?? fieldLabel
                            Button {
                                selectedContainerID = id
                                errorMessage = nil
                            } label: {
                                if selectedContainerID == id {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    }
                }
            }

            if isCreatingNew {
                OrganizationTextField(
                    label: "Name",
                    placeholder: namePlaceholder,
                    text: $newName
                )
                .transition(.opacity.combined(with: .move(edge: .top)))

                OrganizationToggleRow(
                    title: isCollection
                        ? "Search the internet for artwork and metadata"
                        : "Allow public access",
                    caption: isCollection
                        ? nil
                        : "Allow this playlist to be viewed by any logged in user.",
                    isOn: $optionToggleValue
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if isLoadingList && containers.isEmpty {
                ProgressView()
                    .tint(Color.appAccent)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(.footnote, design: .rounded, weight: .medium))
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            OrganizationSubmitButton(
                title: submitTitle,
                isLoading: isSubmitting,
                isEnabled: canSubmit,
                action: submit
            )
        }
        .animation(.smooth(duration: 0.2), value: isCreatingNew)
        .task {
            let cachedIDs = isCollection ? libraryViewModel.collectionIDs : libraryViewModel.playlistIDs
            containers = cachedIDs.compactMap { libraryViewModel.item(for: $0) }
            guard let client = serverViewModel.client else { return }
            isLoadingList = true
            defer { isLoadingList = false }
            let userID = serverViewModel.currentUser?.id
            let fetched: [BaseItemDto]? = isCollection
                ? (try? await client.fetchCollections(userID: userID))
                : (try? await client.fetchPlaylists(userID: userID))
            if let fetched {
                containers = fetched.sorted {
                    ($0.sortName ?? $0.name ?? "").localizedStandardCompare($1.sortName ?? $1.name ?? "") == .orderedAscending
                }
                for entry in fetched {
                    if isCollection {
                        libraryViewModel.registerCollection(entry)
                    } else {
                        libraryViewModel.registerPlaylist(entry)
                    }
                }
            }
        }
    }

    private func submit() {
        let targetItem = sheet.item
        guard let client = serverViewModel.client, let itemID = targetItem.id, !itemID.isEmpty else {
            errorMessage = "Unable to connect to Jellyfin server."
            return
        }
        isSubmitting = true
        errorMessage = nil
        let userID = serverViewModel.currentUser?.id

        Task {
            defer { isSubmitting = false }
            do {
                let targetID: String
                if let existingID = selectedContainerID {
                    if isCollection {
                        try await client.addItemsToCollection(collectionID: existingID, itemIDs: [itemID])
                    } else {
                        try await client.addItemsToPlaylist(playlistID: existingID, itemIDs: [itemID], userID: userID)
                    }
                    targetID = existingID
                } else {
                    let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let createdID: String?
                    let fallbackKind: BaseItemKind
                    if isCollection {
                        createdID = try await client.createCollection(
                            name: trimmedName,
                            itemIDs: [itemID],
                            searchInternetMetadata: optionToggleValue
                        ).id
                        fallbackKind = .boxSet
                    } else {
                        createdID = try await client.createPlaylist(
                            name: trimmedName,
                            itemIDs: [itemID],
                            userID: userID,
                            isPublic: optionToggleValue,
                            mediaType: .video
                        ).id
                        fallbackKind = .playlist
                    }
                    targetID = createdID ?? ""
                    if !targetID.isEmpty {
                        let fetched = await client.fetchItemOrNil(itemID: targetID, userID: userID)
                        let dto = fetched ?? BaseItemDto(id: targetID, name: trimmedName, type: fallbackKind)
                        if isCollection {
                            libraryViewModel.registerCollection(dto)
                        } else {
                            libraryViewModel.registerPlaylist(dto)
                        }
                    }
                }
                if !targetID.isEmpty {
                    NotificationCenter.default.post(name: .mediaContainerContentsChanged, object: targetID)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Shared Sheet UI Components

private struct OrganizationSheetContainer<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.mainOpp)

                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .presentationDragIndicator(.visible)
    }
}

private struct OrganizationDropdownField<MenuContent: View>: View {
    let label: String
    let icon: String
    let value: String
    @ViewBuilder let menuContent: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(0.55))
                .padding(.horizontal, 4)

            Menu {
                menuContent
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.appAccent)
                        .frame(width: 20)

                    Text(value)
                        .font(.system(size: 15, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.mainOpp)
                        .lineLimit(1)

                    Spacer()

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mainOpp.opacity(0.35))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .frame(maxWidth: .infinity)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .menuStyle(.button)
        }
    }
}

private struct OrganizationTextField: View {
    let label: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(0.55))
                .padding(.horizontal, 4)

            TextField(placeholder, text: $text)
                .font(.system(size: 15, weight: .regular, design: .rounded))
                .foregroundStyle(Color.mainOpp)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct OrganizationToggleRow: View {
    let title: String
    var caption: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.mainOpp)
                    .fixedSize(horizontal: false, vertical: true)

                if let caption {
                    Text(caption)
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
        .tint(.green)
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }
}

private struct OrganizationSubmitButton: View {
    let title: String
    let isLoading: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .glassEffect(.regular.tint(Color.appAccent).interactive(), in: Capsule())
        .foregroundStyle(.white)
        .opacity(isEnabled ? 1.0 : 0.45)
        .disabled(!isEnabled)
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}
