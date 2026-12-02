//
//  CollectionSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/2/26.
//

import SwiftUI
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI

// MARK: - Collection Section

extension MediaDetailView {

    private var collectionColumns: [GridItem] {
        [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 160 : 110), spacing: 16)]
    }

    private var shouldIncludeCollection: Bool {
        displayItem.type == .boxSet
    }

    private var hasResolvedCollection: Bool {
        detailVM.collectionStatus.isLoaded || detailVM.collectionStatus.isEmpty
    }

    @ViewBuilder
    var collectionSection: some View {
        if shouldIncludeCollection, hasResolvedCollection {
            SectionRow(title: "Movies & Shows") {
                collectionContent
            }
        }
    }

    @ViewBuilder
    private var collectionContent: some View {
        if detailVM.collectionItems.isEmpty {
            EmptyStateView(
                icon: "film.stack",
                title: "No Media Found",
                message: "No movies or TV shows found in this collection."
            )
            .padding(.top, 20)
        } else {
            let canOrganize = serverViewModel.client != nil && NetworkMonitor.shared.isConnected
            LazyVGrid(columns: collectionColumns, spacing: 16) {
                ForEach(detailVM.collectionItems, id: \.self) { itemID in
                    let item = LibraryViewModel.shared[itemID]
                    let zoomID = item?.zoomTransitionID(rowKey: "collection") ?? AnyHashable(itemID)
                    MediaCard(
                        itemID: itemID,
                        posterURL: item?.posterURL(client: serverViewModel.client),
                        namespace: collectionTransition,
                        onSelect: {
                            collectionZoomID = zoomID
                            selectedCollectionItem = item
                        },
                        zoomID: zoomID,
                        removeFromParentTitle: canOrganize ? "Remove from Collection" : nil,
                        onRemoveFromParent: canOrganize ? {
                            detailVM.removeCollectionItem(itemID: itemID)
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
