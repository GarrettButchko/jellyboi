//
//  MediaDetailEpisodesSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/7/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Episodes Section

extension MediaDetailView {

    @ViewBuilder
    var episodeHeaderSection: some View {
        if displayItem.type == .episode, let episodeName = displayItem.name, !episodeName.isEmpty {
            Text(episodeName)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .foregroundStyle(Color.mainOpp)
                .padding(.horizontal, 20)
        }
    }

    private var episodeCardHeight: CGFloat {
        horizontalSizeClass == .regular ? 140 : 120
    }

    private var shouldIncludeEpisodes: Bool {
        !detailVM.isEpisodesHidden
            && displayItem.type == .series
            && !detailVM.episodes.isEmpty
    }

    @ViewBuilder
    var episodesSection: some View {
        if shouldIncludeEpisodes {
            ScrollViewReader { proxy in
                SectionRow(
                    title: "Episodes",
                    headerAccessory: {
                        HStack(spacing: 8) {
                            if let completion = detailVM.seriesEpisodeCompletion {
                                seriesProgressBadge(watched: completion.watched, total: completion.total)
                            }
                            if detailVM.seasons.count > 1 {
                                seasonMenu(proxy: proxy)
                            }
                        }
                    }
                ) {
                    episodesContent(detailVM.episodes)
                }
                .task(id: detailVM.episodes.count) {
                    guard !detailVM.hasInitialEpisodeScrolled, !detailVM.episodes.isEmpty else { return }
                    let savedState = detailScrollKey("episodes").flatMap { horizontalScrollStore.episodeState(for: $0) }
                    if let savedState, detailVM.episodes.contains(savedState.episodeID) {
                        detailVM.hasInitialEpisodeScrolled = true
                        detailVM.hasUserScrolledEpisodes = true
                        detailVM.scrolledEpisodeID = savedState.episodeID
                        if detailVM.seasons.indices.contains(savedState.seasonIndex) {
                            detailVM.selectedSeasonIndex = savedState.seasonIndex
                        } else if let sIdx = detailVM.seasonIndex(for: savedState.episodeID) {
                            detailVM.selectedSeasonIndex = sIdx
                        }
                        try? await Task.sleep(for: .milliseconds(50))
                        proxy.scrollTo(savedState.episodeID, anchor: .leading)
                    } else if let targetID = detailVM.nextPlayableItem {
                        detailVM.hasInitialEpisodeScrolled = true
                        detailVM.scrolledEpisodeID = targetID
                        if let sIdx = detailVM.seasonIndex(for: targetID) {
                            detailVM.selectedSeasonIndex = sIdx
                        }
                        try? await Task.sleep(for: .milliseconds(50))
                        proxy.scrollTo(targetID, anchor: .leading)
                    }
                }
                .onChange(of: detailVM.scrolledEpisodeID) { _, newEpisodeID in
                    guard detailVM.hasInitialEpisodeScrolled,
                          let newEpisodeID,
                          let sIdx = detailVM.seasonIndex(for: newEpisodeID) else { return }
                    if detailVM.selectedSeasonIndex != sIdx {
                        withAnimation(.contentReveal) {
                            detailVM.selectedSeasonIndex = sIdx
                        }
                    }
                    if detailVM.hasUserScrolledEpisodes, let scrollKey = detailScrollKey("episodes") {
                        horizontalScrollStore.setEpisodeState(
                            .init(episodeID: newEpisodeID, seasonIndex: sIdx),
                            for: scrollKey
                        )
                    }
                }
            }
        }
    }
    
    private func episodesContent(_ episodeIDs: [String]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(episodeIDs, id: \.self) { episodeID in
                    if let episode = libraryViewModel[episodeID] {
                        let cardWidth = episodeCardHeight * episode.imageAspectRatio
                        let zoomID = episode.zoomTransitionID(rowKey: "episode")

                        MediaCard(
                            itemID: episodeID,
                            posterURL: episode.thumbnailURL(client: serverViewModel.client),
                            namespace: episodeTransition,
                            onSelect: {
                                episodeZoomID = zoomID
                                selectedEpisode = episode
                            },
                            zoomID: zoomID,
                            imageAspectRatio: episode.imageAspectRatio,
                            onContinueWatching: {
                                playbackManager.play(itemID: episodeID, fromBeginning: false, queue: episodeIDs)
                            },
                            onStartFromBeginning: {
                                playbackManager.play(itemID: episodeID, fromBeginning: true, queue: episodeIDs)
                            }
                        )
                        .equatable()
                        .frame(width: cardWidth, height: episodeCardHeight)
                        .id(episodeID)
                    }
                }
            }
            .padding(.horizontal, 16)
            .scrollTargetLayout()
        }
        .frame(height: episodeCardHeight)
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $detailVM.scrolledEpisodeID, anchor: .leading)
        .onScrollPhaseChange { _, newPhase in
            if newPhase == .interacting {
                detailVM.hasUserScrolledEpisodes = true
            }
        }
    }

    private func seriesProgressBadge(watched: Int, total: Int) -> some View {
        let progress = total > 0 ? min(max(Double(watched) / Double(total), 0), 1) : 0
        return HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Color.mainOpp.opacity(0.15), lineWidth: 2.2)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.mainOpp, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))

                if watched >= total, total > 0 {
                    Image(systemName: "checkmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color.mainOpp)
                }
            }
            .frame(width: 14, height: 14)

            Text("\(watched)/\(total)")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.mainOpp)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(watched) of \(total) episodes watched")
    }

    private func seasonMenu(proxy: ScrollViewProxy) -> some View {
        Menu {
            ForEach(detailVM.seasons.indices, id: \.self) { index in
                let season = detailVM.seasons[index]
                let isSelected = (index == detailVM.selectedSeasonIndex)
                Button {
                    withAnimation(.contentReveal) {
                        detailVM.selectedSeasonIndex = index
                        detailVM.hasUserScrolledEpisodes = true
                        if let firstEpID = detailVM.firstEpisode(forSeasonIndex: index)?.id {
                            detailVM.scrolledEpisodeID = firstEpID
                            if let scrollKey = detailScrollKey("episodes") {
                                horizontalScrollStore.setEpisodeState(
                                    .init(episodeID: firstEpID, seasonIndex: index),
                                    for: scrollKey
                                )
                            }
                            proxy.scrollTo(firstEpID, anchor: .leading)
                        }
                    }
                } label: {
                    if isSelected {
                        Label {
                            Text(seasonLabel(season))
                        } icon: {
                            Image(systemName: "checkmark")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.mainOpp)
                        }
                        .foregroundStyle(Color.mainOpp)
                        .tint(Color.mainOpp)
                    } else {
                        Text(seasonLabel(season))
                    }
                }
                .tint(Color.mainOpp)
            }
        } label: {
            HStack(spacing: 6) {
                Text(currentSeasonTitle)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(Color.mainOpp)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .tint(Color.mainOpp)
    }

    private var currentSeasonTitle: String {
        if detailVM.seasons.indices.contains(detailVM.selectedSeasonIndex) {
            return seasonLabel(detailVM.seasons[detailVM.selectedSeasonIndex])
        }
        return "Season"
    }

    private func seasonLabel(_ season: BaseItemDto) -> String {
        if let name = season.name, !name.isEmpty {
            return name
        }
        if let number = season.indexNumber ?? season.parentIndexNumber {
            return "Season \(number)"
        }
        return "Season"
    }
}
