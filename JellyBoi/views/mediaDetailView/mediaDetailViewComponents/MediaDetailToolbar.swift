//
//  MediaDetailToolbar.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/6/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - MediaDetailView Toolbar

extension MediaDetailView {

    /// Navigation bar contents for the detail screen.
    ///
    /// The system supplies the glass background for toolbar items, so nothing here
    /// applies `glassEffect` of its own.
    @ToolbarContentBuilder
    var mediaDetailToolbar: some ToolbarContent {
        if isSheetRoot {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Close")
            }
        }

        if detailVM.shouldShowSeriesButton {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if let series = detailVM.parentSeries {
                        selectedSeries = series
                    }
                } label: {
                    Image(systemName: "tv")
                }
                .accessibilityLabel("Go to Show")
            }
        }

        ToolbarItem(id: "detail-actions") {
            MediaDetailActionsMenu(detailVM: detailVM)
        }
    }
}

// MARK: - MediaDetailActionsMenu

/// Isolated actions menu subview that observes `DownloadManager` independently,
/// preventing download progress updates from invalidating the entire `MediaDetailView` hierarchy.
struct MediaDetailActionsMenu: View {
    let detailVM: MediaDetailViewModel

    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(\.presentMediaOrganizationSheet) private var presentOrganizationSheet

    var body: some View {
        let currentItem = detailVM.displayItem
        let isOnline = serverViewModel.client != nil && networkMonitor.isConnected
        let canOrganize = isOnline && currentItem?.canOrganizeInLibrary == true
        let downloadAction = detailVM.detailDownloadMenuAction(isOnline: isOnline)

        let actions = MediaActionsMenuSection(
            isFavorite: isOnline ? detailVM.isFavorite : nil,
            downloadAction: downloadAction,
            onAddToCollection: canOrganize ? {
                if let currentItem {
                    presentOrganizationSheet(.collection(currentItem))
                }
            } : nil,
            onAddToPlaylist: canOrganize ? {
                if let currentItem {
                    presentOrganizationSheet(.playlist(currentItem))
                }
            } : nil,
            onToggleFavorite: isOnline ? {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                    detailVM.toggleFavorite()
                }
            } : nil,
            onDownloadAction: downloadAction != nil ? {
                detailVM.handleDownloadTap()
            } : nil
        )

        Menu {
            actions
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 22, height: 22)
        }
        .disabled(!actions.hasAnyAction)
        .accessibilityLabel("More Actions")
    }
}
