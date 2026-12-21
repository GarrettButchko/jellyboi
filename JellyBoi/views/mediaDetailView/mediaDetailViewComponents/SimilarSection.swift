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

    var shouldIncludeSimilarItems: Bool {
        !detailVM.areSimilarItemsHidden && hasResolvedSimilarItems && !detailVM.similarItems.isEmpty
    }

    @ViewBuilder
    var similarItemsSection: some View {
        if shouldIncludeSimilarItems {
            SectionRow(title: "More Like This") {
                similarItemsContent
            }
        }
    }

    private var similarColumns: [GridItem] {
        [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 150 : 100), spacing: 12)]
    }

    private var similarItemsContent: some View {
        LazyVGrid(columns: similarColumns, spacing: 12) {
            ForEach(detailVM.similarItems, id: \.self) { itemID in
                let item = libraryViewModel[itemID]
                let zoomID = item?.zoomTransitionID(rowKey: "related") ?? AnyHashable(itemID)
                MediaCard(
                    itemID: itemID,
                    posterURL: item?.posterURL(
                        client: serverViewModel.client,
                        preferSeriesPosterForEpisodes: true
                    ),
                    namespace: relatedTransition,
                    onSelect: {
                        relatedZoomID = zoomID
                        selectedRelatedItem = item
                    },
                    zoomID: zoomID,
                    imageAspectRatio: MediaAspectRatio.poster,
                    preferSeriesPosterForEpisodes: true
                )
                .equatable()
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }
}
