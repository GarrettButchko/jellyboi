//
//  PlaylistSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Skeleton Default Items

private let defaultPlaylistItem = BaseItemDto(
    id: "default-playlist-item",
    name: "Playlist Item",
    type: .movie
)

private let defaultPlaylistItems: [BaseItemDto] = (0..<6).map { index in
    BaseItemDto(
        id: "default-playlist-\(index)",
        name: defaultPlaylistItem.name,
        type: defaultPlaylistItem.type
    )
}

extension MediaDetailView {

    private var playlistColumns: [GridItem] {
        [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 160 : 110), spacing: 16)]
    }

    private var shouldIncludePlaylist: Bool {
        displayItem.type == .playlist
    }

    @ViewBuilder
    var playlistSection: some View {
        if shouldIncludePlaylist {
            SectionRow(title: "Playlist Items") {
                if detailVM.playlistStatus.isLoading {
                    playlistSkeleton
                } else {
                    playlistContent
                }
            }
            .skeleton(when: detailVM.playlistStatus.isLoading, value: detailVM.playlistEntries.count)
        }
    }

    private var playlistSkeleton: some View {
        MediaGrid(itemIDs: defaultPlaylistItems.compactMap(\.id), namespace: playlistTransition)
    }

    @ViewBuilder
    private var playlistContent: some View {
        if detailVM.playlistEntries.isEmpty {
            EmptyStateView(
                icon: "music.note.list",
                title: "No Playlist Items",
                message: "No items found in this playlist."
            )
            .padding(.top, 20)
        } else {
            let canOrganize = serverViewModel.client != nil && NetworkMonitor.shared.isConnected
            let rows = Array(detailVM.playlistEntries.enumerated()).map { offset, entry in
                (
                    key: "\(offset)-\(entry.playlistItemID ?? entry.id ?? "")",
                    offset: offset,
                    entry: entry
                )
            }

            LazyVGrid(columns: playlistColumns, spacing: 16) {
                ForEach(rows, id: \.key) { row in
                    let resolvedEntry = row.entry.id.flatMap { LibraryViewModel.shared[$0] } ?? row.entry
                    let zoomID = resolvedEntry.zoomTransitionID(
                        rowKey: "playlist-\(row.entry.playlistItemID ?? "\(row.offset)")"
                    )
                    MediaCard(
                        item: resolvedEntry,
                        posterURL: resolvedEntry.posterURL(client: serverViewModel.client),
                        namespace: playlistTransition,
                        onSelect: {
                            playlistZoomID = zoomID
                            selectedPlaylistItem = resolvedEntry
                        },
                        zoomID: zoomID,
                        onContinueWatching: {
                            detailVM.playPlaylistEntry(at: row.offset, fromBeginning: false)
                        },
                        onStartFromBeginning: {
                            detailVM.playPlaylistEntry(at: row.offset, fromBeginning: true)
                        },
                        removeFromParentTitle: canOrganize ? "Remove from Playlist" : nil,
                        onRemoveFromParent: canOrganize ? {
                            detailVM.removePlaylistEntry(entryID: row.entry.playlistItemID, at: row.offset)
                        } : nil
                    )
                    .equatable()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }
}
