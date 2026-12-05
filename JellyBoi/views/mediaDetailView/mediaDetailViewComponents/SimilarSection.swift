//
//  SimilarSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/28/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Similar Items Section

extension MediaDetailView {

    private var hasResolvedSimilarItems: Bool {
        detailVM.secondaryStatus.isLoaded || detailVM.secondaryStatus.isEmpty
    }

    @ViewBuilder
    var similarItemsSection: some View {
        if !detailVM.areSimilarItemsHidden, hasResolvedSimilarItems, !detailVM.similarItems.isEmpty {
            SectionRow(title: "More Like This") {
                similarItemsContent
            }
        }
    }

    private var similarItemsContent: some View {
        SectionRowMediaList(
            itemIDs: detailVM.similarItems,
            namespace: relatedTransition,
            rowKey: "related",
            scrollKey: detailScrollKey("related"),
            onSelect: { relatedItem, zoomID in
                relatedZoomID = zoomID
                selectedRelatedItem = LibraryViewModel.shared[relatedItem]
            },
            posterURL: { relatedItem in
                relatedItem.posterURL(
                    client: serverViewModel.client,
                    preferSeriesPosterForEpisodes: true
                )
            }
        )
    }
}
