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

// MARK: - Add to Collection Sheet

struct AddToCollectionSheet: View {
    let item: BaseItemDto

    @Environment(\.dismiss) private var dismiss
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel

    @State private var collections: [BaseItemDto] = []
    @State private var selectedCollectionID: String? = nil // nil == "New..."
    @State private var newName: String = ""
    @State private var searchInternetMetadata: Bool = true
    @State private var isLoadingList: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String? = nil
    @State private var sheetHeight: CGFloat = 0

    private var isCreatingNew: Bool {
        selectedCollectionID == nil
    }

    private var selectedCollectionTitle: String {
        guard let selectedCollectionID else { return "New..." }
        return collections.first(where: { $0.id == selectedCollectionID })?.name ?? "Collection"
    }

    private var canSubmit: Bool {
        guard !isSubmitting else { return false }
        if isCreatingNew {
            return !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return selectedCollectionID != nil
    }

    var body: some View {
        OrganizationSheetContainer(
            title: "Add to Collection",
            subtitle: item.contextMenuTitle(),
            sheetHeight: $sheetHeight,
            onDismiss: { dismiss() }
        ) {
            Text("Collections allow you to create personalized groupings of movies and other library content.")
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(Color.mainOpp.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)

            OrganizationDropdownField(
                label: "Collection",
                icon: "square.stack.3d.up",
                value: selectedCollectionTitle
            ) {
                Button {
                    selectedCollectionID = nil
                    errorMessage = nil
                } label: {
                    if selectedCollectionID == nil {
                        Label("New...", systemImage: "checkmark")
                    } else {
                        Text("New...")
                    }
                }

                if !collections.isEmpty {
                    Divider()
                    ForEach(collections, id: \.id) { collection in
                        if let id = collection.id {
                            let title = collection.name ?? "Collection"
                            Button {
                                selectedCollectionID = id
                                errorMessage = nil
                            } label: {
                                if selectedCollectionID == id {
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
                    placeholder: "Example: Star Wars Collection",
                    text: $newName
                )
                .transition(.opacity.combined(with: .move(edge: .top)))

                OrganizationCheckboxRow(
                    title: "Search the internet for artwork and metadata",
                    isChecked: $searchInternetMetadata
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if isLoadingList && collections.isEmpty {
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
                title: "OK",
                isLoading: isSubmitting,
                isEnabled: canSubmit,
                action: submit
            )
        }
        .animation(.smooth(duration: 0.2), value: isCreatingNew)
        .task {
            collections = libraryViewModel.collectionIDs.compactMap { libraryViewModel.item(for: $0) }
            guard let client = serverViewModel.client else { return }
            isLoadingList = true
            defer { isLoadingList = false }
            if let fetched = try? await client.fetchCollections(userID: serverViewModel.currentUser?.id) {
                collections = fetched.sorted {
                    ($0.sortName ?? $0.name ?? "").localizedStandardCompare($1.sortName ?? $1.name ?? "") == .orderedAscending
                }
                for col in fetched {
                    libraryViewModel.registerCollection(col)
                }
            }
        }
    }

    private func submit() {
        guard let client = serverViewModel.client, let itemID = item.id, !itemID.isEmpty else {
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
                if let existingID = selectedCollectionID {
                    try await client.addItemsToCollection(collectionID: existingID, itemIDs: [itemID])
                    targetID = existingID
                } else {
                    let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let created = try await client.createCollection(
                        name: trimmedName,
                        itemIDs: [itemID],
                        searchInternetMetadata: searchInternetMetadata
                    )
                    targetID = created.id ?? ""
                    if !targetID.isEmpty {
                        let fetched = await client.fetchItemOrNil(itemID: targetID, userID: userID)
                        let dto = fetched ?? BaseItemDto(id: targetID, name: trimmedName, type: .boxSet)
                        libraryViewModel.registerCollection(dto)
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

// MARK: - Add to Playlist Sheet

struct AddToPlaylistSheet: View {
    let item: BaseItemDto

    @Environment(\.dismiss) private var dismiss
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel

    @State private var playlists: [BaseItemDto] = []
    @State private var selectedPlaylistID: String? = nil // nil == "New..."
    @State private var newName: String = ""
    @State private var allowPublicAccess: Bool = false
    @State private var isLoadingList: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String? = nil
    @State private var sheetHeight: CGFloat = 0

    private var isCreatingNew: Bool {
        selectedPlaylistID == nil
    }

    private var selectedPlaylistTitle: String {
        guard let selectedPlaylistID else { return "New..." }
        return playlists.first(where: { $0.id == selectedPlaylistID })?.name ?? "Playlist"
    }

    private var canSubmit: Bool {
        guard !isSubmitting else { return false }
        if isCreatingNew {
            return !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return selectedPlaylistID != nil
    }

    var body: some View {
        OrganizationSheetContainer(
            title: "Add to Playlist",
            subtitle: item.contextMenuTitle(),
            sheetHeight: $sheetHeight,
            onDismiss: { dismiss() }
        ) {
            OrganizationDropdownField(
                label: "Playlist",
                icon: "music.note.list",
                value: selectedPlaylistTitle
            ) {
                Button {
                    selectedPlaylistID = nil
                    errorMessage = nil
                } label: {
                    if selectedPlaylistID == nil {
                        Label("New...", systemImage: "checkmark")
                    } else {
                        Text("New...")
                    }
                }

                if !playlists.isEmpty {
                    Divider()
                    ForEach(playlists, id: \.id) { playlist in
                        if let id = playlist.id {
                            let title = playlist.name ?? "Playlist"
                            Button {
                                selectedPlaylistID = id
                                errorMessage = nil
                            } label: {
                                if selectedPlaylistID == id {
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
                    placeholder: "Enter playlist name",
                    text: $newName
                )
                .transition(.opacity.combined(with: .move(edge: .top)))

                OrganizationCheckboxRow(
                    title: "Allow public access",
                    subtitle: "Allow this playlist to be viewed by any logged in user.",
                    isChecked: $allowPublicAccess
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if isLoadingList && playlists.isEmpty {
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
                title: "Add",
                isLoading: isSubmitting,
                isEnabled: canSubmit,
                action: submit
            )
        }
        .animation(.smooth(duration: 0.2), value: isCreatingNew)
        .task {
            playlists = libraryViewModel.playlistIDs.compactMap { libraryViewModel.item(for: $0) }
            guard let client = serverViewModel.client else { return }
            isLoadingList = true
            defer { isLoadingList = false }
            if let fetched = try? await client.fetchPlaylists(userID: serverViewModel.currentUser?.id) {
                playlists = fetched.sorted {
                    ($0.sortName ?? $0.name ?? "").localizedStandardCompare($1.sortName ?? $1.name ?? "") == .orderedAscending
                }
                for playlist in fetched {
                    libraryViewModel.registerPlaylist(playlist)
                }
            }
        }
    }

    private func submit() {
        guard let client = serverViewModel.client, let itemID = item.id, !itemID.isEmpty else {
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
                if let existingID = selectedPlaylistID {
                    try await client.addItemsToPlaylist(
                        playlistID: existingID,
                        itemIDs: [itemID],
                        userID: userID
                    )
                    targetID = existingID
                } else {
                    let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let created = try await client.createPlaylist(
                        name: trimmedName,
                        itemIDs: [itemID],
                        userID: userID,
                        isPublic: allowPublicAccess,
                        mediaType: .video
                    )
                    targetID = created.id ?? ""
                    if !targetID.isEmpty {
                        let fetched = await client.fetchItemOrNil(itemID: targetID, userID: userID)
                        let dto = fetched ?? BaseItemDto(id: targetID, name: trimmedName, type: .playlist)
                        libraryViewModel.registerPlaylist(dto)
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
    let subtitle: String
    @Binding var sheetHeight: CGFloat
    let onDismiss: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.mainOpp)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(.footnote, design: .rounded, weight: .medium))
                            .foregroundStyle(Color.mainOpp.opacity(0.6))
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.mainOpp.opacity(0.8))
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("Close")
            }

            content
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 24)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            withAnimation(.easeInOut(duration: 0.25)) {
                sheetHeight = newHeight
            }
        }
        .presentationDetents(sheetHeight > 0 ? [.height(sheetHeight)] : [.medium])
        .presentationDragIndicator(.visible)
        .presentationSizing(.fitted)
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

private struct OrganizationCheckboxRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isChecked: Bool

    var body: some View {
        Button {
            isChecked.toggle()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isChecked ? Color.appAccent : Color.mainOpp.opacity(0.45))
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.mainOpp)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle {
                        Text(subtitle)
                            .font(.system(.footnote, design: .rounded))
                            .foregroundStyle(Color.mainOpp.opacity(0.6))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
