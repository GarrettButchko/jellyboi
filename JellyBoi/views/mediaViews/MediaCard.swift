//
//  MediaCard.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/25/26.
//

import SwiftUI
import BaseColors
import SDWebImage
import SDWebImageSwiftUI
import JellyfinAPI

struct MediaCard: View, Equatable {
    let itemID: String?
    let fallbackItem: BaseItemDto?
    let posterURL: URL?
    let namespace: Namespace.ID?
    let onSelect: () -> Void
    var zoomID: AnyHashable? = nil
    var imageAspectRatio: CGFloat? = nil
    var preferSeriesPosterForEpisodes: Bool = false
    var onContinueWatching: (() -> Void)? = nil
    var onStartFromBeginning: (() -> Void)? = nil
    var onResetProgress: (() -> Void)? = nil
    var removeFromParentTitle: String? = nil
    var onRemoveFromParent: (() -> Void)? = nil

    /// Primary ID-based initializer
    init(
        itemID: String,
        posterURL: URL? = nil,
        namespace: Namespace.ID? = nil,
        onSelect: @escaping () -> Void = {},
        zoomID: AnyHashable? = nil,
        imageAspectRatio: CGFloat? = nil,
        preferSeriesPosterForEpisodes: Bool = false,
        onContinueWatching: (() -> Void)? = nil,
        onStartFromBeginning: (() -> Void)? = nil,
        onResetProgress: (() -> Void)? = nil,
        removeFromParentTitle: String? = nil,
        onRemoveFromParent: (() -> Void)? = nil
    ) {
        self.itemID = itemID
        self.fallbackItem = nil
        self.posterURL = posterURL
        self.namespace = namespace
        self.onSelect = onSelect
        self.zoomID = zoomID
        self.imageAspectRatio = imageAspectRatio
        self.preferSeriesPosterForEpisodes = preferSeriesPosterForEpisodes
        self.onContinueWatching = onContinueWatching
        self.onStartFromBeginning = onStartFromBeginning
        self.onResetProgress = onResetProgress
        self.removeFromParentTitle = removeFromParentTitle
        self.onRemoveFromParent = onRemoveFromParent
    }

    /// Direct item initializer for offline or ephemeral items
    init(
        item: BaseItemDto,
        posterURL: URL? = nil,
        namespace: Namespace.ID? = nil,
        onSelect: @escaping () -> Void = {},
        zoomID: AnyHashable? = nil,
        imageAspectRatio: CGFloat? = nil,
        preferSeriesPosterForEpisodes: Bool = false,
        onContinueWatching: (() -> Void)? = nil,
        onStartFromBeginning: (() -> Void)? = nil,
        onResetProgress: (() -> Void)? = nil,
        removeFromParentTitle: String? = nil,
        onRemoveFromParent: (() -> Void)? = nil
    ) {
        self.itemID = item.id
        self.fallbackItem = item
        self.posterURL = posterURL
        self.namespace = namespace
        self.onSelect = onSelect
        self.zoomID = zoomID
        self.imageAspectRatio = imageAspectRatio
        self.preferSeriesPosterForEpisodes = preferSeriesPosterForEpisodes
        self.onContinueWatching = onContinueWatching
        self.onStartFromBeginning = onStartFromBeginning
        self.onResetProgress = onResetProgress
        self.removeFromParentTitle = removeFromParentTitle
        self.onRemoveFromParent = onRemoveFromParent
    }

    @Environment(ServerViewModel.self) private var serverViewModel: ServerViewModel?
    @Environment(PlaybackManager.self) private var playbackManager: PlaybackManager?
    @Environment(\.redactionReasons) private var redactionReasons

    @State private var isHovered: Bool = false
    @State private var isFavoriteOverride: Bool? = nil

    private var resolvedItem: BaseItemDto? {
        if let itemID, let found = LibraryViewModel.shared.item(for: itemID) {
            return found
        }
        return fallbackItem
    }

    static func == (lhs: MediaCard, rhs: MediaCard) -> Bool {
        lhs.itemID == rhs.itemID &&
        lhs.fallbackItem?.id == rhs.fallbackItem?.id &&
        lhs.fallbackItem?.userData?.isPlayed == rhs.fallbackItem?.userData?.isPlayed &&
        lhs.fallbackItem?.userData?.playbackPositionTicks == rhs.fallbackItem?.userData?.playbackPositionTicks &&
        lhs.fallbackItem?.userData?.isFavorite == rhs.fallbackItem?.userData?.isFavorite &&
        lhs.fallbackItem?.userData?.unplayedItemCount == rhs.fallbackItem?.userData?.unplayedItemCount &&
        lhs.posterURL == rhs.posterURL &&
        lhs.zoomID == rhs.zoomID &&
        lhs.imageAspectRatio == rhs.imageAspectRatio &&
        lhs.preferSeriesPosterForEpisodes == rhs.preferSeriesPosterForEpisodes &&
        lhs.removeFromParentTitle == rhs.removeFromParentTitle
    }

    private var isFavorite: Bool {
        isFavoriteOverride ?? resolvedItem?.isFavorite ?? false
    }

    private var isRedacted: Bool {
        redactionReasons.contains(.placeholder)
    }

    private var effectiveAspectRatio: CGFloat {
        imageAspectRatio ?? resolvedItem?.imageAspectRatio ?? MediaAspectRatio.poster
    }

    /// Single-pass calculation of watched and watching state to avoid redundant calculations during scrolling.
    private func computeWatchState(for item: BaseItemDto) -> (isWatched: Bool, isWatching: Bool) {
        let watched: Bool
        if item.type == .series {
            watched = item.isSeriesWatched()
        } else {
            watched = item.isWatched
        }

        if watched {
            return (true, false)
        }

        let watching: Bool
        if item.type == .series {
            watching = item.isSeriesInProgress()
        } else {
            watching = item.isInProgress
        }

        return (false, watching)
    }

    private func playAction(fromBeginning: Bool) {
        MediaCardActions.play(
            item: resolvedItem ?? BaseItemDto(),
            fromBeginning: fromBeginning,
            playbackManager: playbackManager,
            serverViewModel: serverViewModel,
            fallback: onSelect
        )
    }

    private func handleToggleFavorite() {
        guard let serverViewModel, let itemID = resolvedItem?.id ?? itemID else { return }
        let currentFavorite = isFavorite
        let newFavorite = !currentFavorite
        isFavoriteOverride = newFavorite
        Task {
            let result = await serverViewModel.setFavorite(newFavorite, forItemID: itemID)
            if result == nil {
                isFavoriteOverride = currentFavorite
            }
        }
    }

    private func handleResetProgress() {
        guard let item = resolvedItem else { return }
        Task {
            _ = await serverViewModel?.resetProgress(for: item)
            onResetProgress?()
        }
    }

    var body: some View {
        if isRedacted {
            posterImageView(url: posterURL)
                .aspectRatio(effectiveAspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if let item = resolvedItem {
            let state = computeWatchState(for: item)
            cardButton(item: item, isWatched: state.isWatched, isWatching: state.isWatching)
        } else {
            posterImageView(url: posterURL)
                .aspectRatio(effectiveAspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    @ViewBuilder
    private func cardButton(item: BaseItemDto, isWatched: Bool, isWatching: Bool) -> some View {
        let resolvedPosterURL = posterURL ?? serverViewModel?.client.flatMap { client in
            if preferSeriesPosterForEpisodes && item.type == .episode {
                return item.seriesPosterURL(client: client) ?? item.posterURL(client: client)
            }
            return item.posterURL(client: client)
        }

        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        let baseButton = Button(action: onSelect) {
            posterImageView(url: resolvedPosterURL)
                .aspectRatio(effectiveAspectRatio, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) {
                    VStack(alignment: .trailing, spacing: 6) {
                        if let episodeTitle = item.formattedEpisodeNumber {
                            EpisodeBadge(text: episodeTitle)
                        }
                    }
                    .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if isWatched {
                        CheckmarkBadge()
                            .padding(8)
                    }
                }
                .clipShape(cardShape)
        }
        .buttonStyle(.plain)
        .contentShape(cardShape)
        .contentShape(.contextMenuPreview, cardShape)
        .contextMenu {
            MediaCardActions.cardContextMenu(
                for: item,
                isInProgress: isWatching,
                isWatched: isWatched,
                isFavorite: isFavorite,
                serverViewModel: serverViewModel,
                onContinueWatching: {
                    if let onContinueWatching {
                        onContinueWatching()
                    } else {
                        playAction(fromBeginning: false)
                    }
                },
                onStartFromBeginning: {
                    if let onStartFromBeginning {
                        onStartFromBeginning()
                    } else {
                        playAction(fromBeginning: true)
                    }
                },
                onStart: {
                    if let onStartFromBeginning {
                        onStartFromBeginning()
                    } else {
                        playAction(fromBeginning: false)
                    }
                },
                onResetProgress: handleResetProgress,
                onToggleFavorite: handleToggleFavorite,
                removeFromParentTitle: removeFromParentTitle,
                onRemoveFromParent: onRemoveFromParent
            )
        }
        .scaleEffect(isHovered ? 1.04 : 1.0)
        .brightness(isHovered ? 0.06 : 0)
        #if os(macOS)
        .animation(.easeInOut(duration: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
        #endif

        if let namespace {
            baseButton
                .matchedTransitionSource(id: zoomID ?? item.zoomTransitionID(), in: namespace)
        } else {
            baseButton
        }
    }

    @ViewBuilder
    private func posterImageView(url: URL?) -> some View {
        Group {
            if isRedacted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.mainOpp.opacity(0.08))
            } else {
                placeholder
                    .overlay {
                        if let url {
                            // Only newly fetched posters fade in. Posters already in the memory
                            // cache appear instantly so reused cards don't re-animate while scrolling.
                            let isCached = isPosterCached(url)
                            WebImage(
                                url: url,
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
                    }
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Whether the poster is already available in the in-memory image cache.
    private func isPosterCached(_ url: URL) -> Bool {
        guard let key = SDWebImageManager.shared.cacheKey(for: url) else { return false }
        return SDImageCache.shared.imageFromMemoryCache(forKey: key) != nil
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.mainOpp.opacity(0.06))
    }
}
