//
//  PlaylistSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Playlist Section

extension MediaDetailView {

    @ViewBuilder
    var playlistSection: some View {
        if displayItem.type == .playlist, detailVM.playlistStatus.isResolved {
            SectionRow(title: "Playlist Items") {
                playlistContent
            }
        }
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
            let canOrganize = serverViewModel.isOnline
            let rows = Array(detailVM.playlistEntries.enumerated()).map { offset, entry in
                (
                    key: "\(offset)-\(entry.playlistItemID ?? entry.id ?? "")",
                    offset: offset,
                    entry: entry
                )
            }

            LazyVGrid(columns: GridItem.adaptiveMediaColumns(for: horizontalSizeClass), spacing: 16) {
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
