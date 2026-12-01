//
//  MediaGrid.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/27/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

struct MediaGrid: View {
    @Environment(\.horizontalSizeClass) private var sizeClass

    let itemIDs: [String]
    var fallbackItemsByID: [String: BaseItemDto] = [:]
    var title: String? = nil
    var namespace: Namespace.ID? = nil
    var onSelect: ((String) -> Void)? = nil

    init(
        itemIDs: [String],
        fallbackItemsByID: [String: BaseItemDto] = [:],
        title: String? = nil,
        namespace: Namespace.ID? = nil,
        onSelect: ((String) -> Void)? = nil
    ) {
        self.itemIDs = itemIDs
        self.fallbackItemsByID = fallbackItemsByID
        self.title = title
        self.namespace = namespace
        self.onSelect = onSelect
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: sizeClass == .regular ? 160 : 110), spacing: 16)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.mainOpp)
                    .padding(.horizontal, 16)
            }

            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(itemIDs, id: \.self) { itemID in
                    if let fallbackItem = fallbackItemsByID[itemID],
                       LibraryViewModel.shared.item(for: itemID) == nil {
                        MediaCard(
                            item: fallbackItem,
                            namespace: namespace,
                            onSelect: {
                                onSelect?(itemID)
                            },
                            imageAspectRatio: MediaAspectRatio.poster,
                            preferSeriesPosterForEpisodes: true
                        )
                        .equatable()
                    } else {
                        MediaCard(
                            itemID: itemID,
                            namespace: namespace,
                            onSelect: {
                                onSelect?(itemID)
                            },
                            imageAspectRatio: MediaAspectRatio.poster,
                            preferSeriesPosterForEpisodes: true
                        )
                        .equatable()
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
