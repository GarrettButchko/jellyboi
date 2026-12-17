//
//  SpecialFeaturesSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/28/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Special Features Section

extension MediaDetailView {

    private var specialFeatureCardHeight: CGFloat {
        horizontalSizeClass == .regular ? 140 : 110
    }

    private var specialFeatureItemHeight: CGFloat {
        specialFeatureCardHeight + 46
    }

    var shouldIncludeSpecialFeatures: Bool {
        !detailVM.isSpecialFeaturesHidden && !detailVM.specialFeatures.isEmpty
    }

    @ViewBuilder
    var specialFeaturesSection: some View {
        if shouldIncludeSpecialFeatures {
            SectionRow(title: "Special Features") {
                specialFeaturesContent(detailVM.specialFeatures)
            }
        }
    }

    private func specialFeaturesContent(_ featureIDs: [String]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(featureIDs, id: \.self) { featureID in
                    if let feature = libraryViewModel[featureID] {
                        let ratio = feature.imageAspectRatio
                        let cardWidth = specialFeatureCardHeight * ratio
                        let zoomID = feature.zoomTransitionID(rowKey: "specialFeature")

                        VStack(alignment: .leading, spacing: 6) {
                            MediaCard(
                                itemID: featureID,
                                posterURL: feature.imageWithTitleURL(client: serverViewModel.client)
                                    ?? feature.thumbnailURL(client: serverViewModel.client),
                                namespace: specialFeatureTransition,
                                onSelect: {
                                    specialFeatureZoomID = zoomID
                                    selectedSpecialFeature = feature
                                },
                                zoomID: zoomID,
                                imageAspectRatio: ratio,
                                onContinueWatching: {
                                    playbackManager.play(itemID: featureID, fromBeginning: false, queue: featureIDs)
                                },
                                onStartFromBeginning: {
                                    playbackManager.play(itemID: featureID, fromBeginning: true, queue: featureIDs)
                                }
                            )
                            .equatable()
                            .frame(width: cardWidth, height: specialFeatureCardHeight)

                            Text(feature.name ?? "")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.mainOpp)
                                .lineLimit(2)
                                .frame(width: cardWidth, alignment: .leading)
                        }
                        .frame(width: cardWidth)
                        .id(featureID)
                    }
                }
            }
            .padding(.horizontal, 16)
            .scrollTargetLayout()
        }
        .frame(height: specialFeatureItemHeight)
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .rememberHorizontalScrollPosition(id: detailScrollKey("specialFeatures"))
    }
}
