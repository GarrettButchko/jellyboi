//
//  EpisodesSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/7/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI
import SDWebImageSwiftUI

// MARK: - Episodes Section

extension MediaDetailView {

    private var episodeThumbnailWidth: CGFloat {
        horizontalSizeClass == .regular ? 176 : 136
    }

    var shouldIncludeEpisodes: Bool {
        !detailVM.isEpisodesHidden
            && displayItem.type == .series
            && !detailVM.episodes.isEmpty
    }

    @ViewBuilder
    var episodesSection: some View {
        if shouldIncludeEpisodes {
            let seasonEpisodes = detailVM.episodesForSelectedSeason

            VStack(alignment: .leading, spacing: 14) {
                seasonHeaderBar(seasonEpisodes: seasonEpisodes)
                    .padding(.horizontal, 16)

                if seasonEpisodes.isEmpty {
                    EmptyStateView(
                        icon: "tv",
                        title: "No Episodes",
                        message: "No episodes found for this season."
                    )
                    .padding(.top, 12)
                } else {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(seasonEpisodes, id: \.id) { episode in
                            if let episodeID = episode.id {
                                let zoomID = episode.zoomTransitionID(rowKey: "episode")
                                EpisodeListRow(
                                    episode: episode,
                                    episodeID: episodeID,
                                    thumbnailURL: episode.thumbnailURL(client: serverViewModel.client),
                                    thumbnailWidth: episodeThumbnailWidth,
                                    namespace: episodeTransition,
                                    zoomID: zoomID,
                                    onPlay: {
                                        playbackManager.play(
                                            itemID: episodeID,
                                            fromBeginning: false,
                                            queue: detailVM.episodes
                                        )
                                    },
                                    onStartFromBeginning: {
                                        playbackManager.play(
                                            itemID: episodeID,
                                            fromBeginning: true,
                                            queue: detailVM.episodes
                                        )
                                    },
                                    onOpenDetail: {
                                        episodeZoomID = zoomID
                                        selectedEpisode = episode
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func seasonHeaderBar(seasonEpisodes: [BaseItemDto]) -> some View {
        HStack(spacing: 8) {
            if detailVM.seasons.count > 1 {
                seasonMenu
            } else if !detailVM.seasons.isEmpty {
                Text(currentSeasonTitle)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.mainOpp)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: Capsule())
            }

            Spacer()

            SeasonDownloadButton(series: displayItem, episodes: seasonEpisodes)
        }
    }

    private var seasonMenu: some View {
        Menu {
            ForEach(detailVM.seasons.indices, id: \.self) { index in
                let season = detailVM.seasons[index]
                let isSelected = (index == detailVM.selectedSeasonIndex)
                Button {
                    withAnimation(.contentReveal) {
                        detailVM.selectedSeasonIndex = index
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
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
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

// MARK: - EpisodeListRow

private struct EpisodeListRow: View {
    let episode: BaseItemDto
    let episodeID: String
    let thumbnailURL: URL?
    let thumbnailWidth: CGFloat
    let namespace: Namespace.ID
    let zoomID: AnyHashable
    let onPlay: () -> Void
    let onStartFromBeginning: () -> Void
    let onOpenDetail: () -> Void

    @Environment(ServerViewModel.self) private var serverViewModel: ServerViewModel?
    @Environment(AppDependencies.self) private var dependencies: AppDependencies?

    @State private var isFavoriteOverride: Bool? = nil

    private var thumbnailHeight: CGFloat {
        thumbnailWidth / MediaAspectRatio.thumbnail
    }

    private var isFavorite: Bool {
        isFavoriteOverride ?? episode.isFavorite
    }

    private var titleLabel: String {
        let name = episode.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (name?.isEmpty == false) ? name! : "Episode"
        if let number = episode.indexNumber {
            return "\(number). \(resolvedName)"
        }
        return resolvedName
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            thumbnailButton
            detailsButton
            EpisodeDownloadButton(episode: episode, episodeID: episodeID)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            CardContextMenuView(
                item: episode,
                isInProgress: episode.isInProgress,
                isWatched: episode.isWatched,
                isFavorite: isFavorite,
                serverViewModel: serverViewModel,
                onContinueWatching: onPlay,
                onStartFromBeginning: onStartFromBeginning,
                onStart: onPlay,
                onResetProgress: handleResetProgress,
                onToggleFavorite: handleToggleFavorite
            )
        }
    }

    private var thumbnailButton: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button(action: onPlay) {
            thumbnailContent
                .frame(width: thumbnailWidth, height: thumbnailHeight)
                .clipShape(shape)
                .overlay {
                    shape
                        .stroke(Color.mainOpp.opacity(0.08), lineWidth: 0.75)
                }
        }
        .buttonStyle(PressFeedbackButtonStyle(scale: 0.97))
        .contentShape(shape)
        .matchedTransitionSource(id: zoomID, in: namespace)
        .accessibilityLabel("Play \(titleLabel)")
    }

    private var thumbnailContent: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.mainOpp.opacity(0.06))

            if let thumbnailURL {
                let isCached = dependencies?.artworkCache.memoryCachedImage(for: thumbnailURL) != nil
                WebImage(
                    url: thumbnailURL,
                    transaction: isCached
                        ? Transaction()
                        : Transaction(animation: .easeInOut(duration: 0.25))
                ) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .transition(isCached ? .identity : .fade(duration: 0.25))
                    }
                }
                .cancelOnDisappear(true)
            }

            LinearGradient(
                colors: [.clear, .black.opacity(0.35)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 36)
            .frame(maxHeight: .infinity, alignment: .bottom)

            Image(systemName: "play.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(.black.opacity(0.55), in: Circle())
                .padding(7)

            if episode.isWatched {
                CheckmarkBadge()
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            if episode.isInProgress, let progress = episode.watchProgress {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.white.opacity(0.28))
                        .frame(height: 3)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Color.white)
                                .frame(width: max(6, proxy.size.width * min(max(progress, 0), 1)), height: 3)
                        }
                }
                .frame(height: 3)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            }
        }
    }

    private var detailsButton: some View {
        Button(action: onOpenDetail) {
            VStack(alignment: .leading, spacing: 3) {
                Text(titleLabel)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.mainOpp)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                if let runtime = episode.formattedRuntime, !runtime.isEmpty {
                    Text(runtime)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.5))
                        .lineLimit(1)
                }

                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 12.5, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.62))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func handleResetProgress() {
        Task {
            _ = await serverViewModel?.resetProgress(for: episode)
        }
    }

    private func handleToggleFavorite() {
        guard let serverViewModel else { return }
        let currentFavorite = isFavorite
        let newFavorite = !currentFavorite
        isFavoriteOverride = newFavorite
        Task {
            let result = await serverViewModel.setFavorite(newFavorite, forItemID: episodeID)
            if result == nil {
                isFavoriteOverride = currentFavorite
            }
        }
    }
}

// MARK: - EpisodeDownloadButton

private struct EpisodeDownloadButton: View {
    let episode: BaseItemDto
    let episodeID: String

    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(NetworkMonitor.self) private var networkMonitor

    var body: some View {
        let isDownloaded = downloadManager.isDownloaded(id: episodeID)
        let isDownloading = downloadManager.isDownloading(id: episodeID)
        let isOnline = serverViewModel.client != nil && networkMonitor.isConnected

        if isDownloaded {
            Menu {
                Button(role: .destructive) {
                    downloadManager.deleteDownload(id: episodeID)
                } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.mainOpp.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Downloaded")
        } else if isDownloading {
            let fraction = downloadManager.progress(for: episodeID).fraction
            Menu {
                Button(role: .destructive) {
                    downloadManager.cancelDownload(id: episodeID)
                } label: {
                    Label("Stop Download", systemImage: "stop.circle")
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.mainOpp.opacity(0.18), lineWidth: 2.2)
                    Circle()
                        .trim(from: 0, to: min(max(fraction, 0.04), 1.0))
                        .stroke(Color.mainOpp, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color.mainOpp)
                        .frame(width: 6, height: 6)
                }
                .frame(width: 20, height: 20)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Downloading, \(Int(fraction * 100)) percent")
        } else if isOnline && episode.canDownloadInLibrary {
            Button {
                guard let client = serverViewModel.client else { return }
                downloadManager.startDownload(
                    for: episode,
                    preloadedChildren: nil,
                    client: client,
                    userID: serverViewModel.currentUser?.id
                )
            } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mainOpp.opacity(0.75))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download Episode")
        }
    }
}

// MARK: - SeasonDownloadButton

private struct SeasonDownloadButton: View {
    let series: BaseItemDto
    let episodes: [BaseItemDto]

    @Environment(DownloadManager.self) private var downloadManager
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(NetworkMonitor.self) private var networkMonitor

    var body: some View {
        let episodeIDs = episodes.compactMap(\.id)
        if !episodeIDs.isEmpty {
            let downloadedIDs = episodeIDs.filter { downloadManager.isDownloaded(id: $0) }
            let downloadingIDs = episodeIDs.filter { downloadManager.isDownloading(id: $0) }
            let isAllDownloaded = downloadedIDs.count == episodeIDs.count
            let isDownloadingAny = !downloadingIDs.isEmpty
            let isOnline = serverViewModel.client != nil && networkMonitor.isConnected

            if isAllDownloaded {
                Menu {
                    Button(role: .destructive) {
                        downloadManager.deleteDownloads(ids: downloadedIDs)
                    } label: {
                        Label("Remove Season Downloads", systemImage: "trash")
                    }
                } label: {
                    seasonChip(title: "Season", systemImage: "checkmark")
                }
                .tint(Color.mainOpp)
                .accessibilityLabel("Season Downloaded")
            } else if isDownloadingAny {
                Menu {
                    Button(role: .destructive) {
                        downloadManager.cancelDownloads(ids: downloadingIDs)
                    } label: {
                        Label("Stop Season Downloads", systemImage: "stop.circle")
                    }
                    if !downloadedIDs.isEmpty {
                        Button(role: .destructive) {
                            downloadManager.deleteDownloads(ids: downloadedIDs)
                        } label: {
                            Label("Remove Downloaded Episodes", systemImage: "trash")
                        }
                    }
                } label: {
                    seasonChip(title: "Season", systemImage: "stop.fill")
                }
                .tint(Color.mainOpp)
                .accessibilityLabel("Downloading Season")
            } else if isOnline && series.canDownloadInLibrary {
                Button {
                    guard let client = serverViewModel.client else { return }
                    downloadManager.startDownload(
                        for: series,
                        preloadedChildren: episodes,
                        client: client,
                        userID: serverViewModel.currentUser?.id
                    )
                } label: {
                    seasonChip(title: "Season", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Download Season")
            }
        }
    }

    private func seasonChip(title: String, systemImage: String) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(Color.mainOpp)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}
