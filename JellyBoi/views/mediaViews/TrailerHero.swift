//
//  TrailerHero.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import UIKit
import Vision
import ImageIO
import BaseColors
import SDWebImageSwiftUI
import SDWebImage
import JellyfinAPI

// MARK: - Layout Constants

nonisolated enum TrailerHeroLayout {
    static let cardAspectRatio: CGFloat = 0.72
    static let cardCornerRadius: CGFloat = 22
    static let horizontalPadding: CGFloat = 16
    static let fallbackWidth: CGFloat = 420
    static let minCardHeight: CGFloat = 360
    static let maxCardHeight: CGFloat = 520
    static let heightFraction: CGFloat = 0.70
    static let wideCardMinWidth: CGFloat = 560
    static let wideCardMinHeight: CGFloat = 360

    /// Seconds each slide stays on screen before advancing.
    static let autoAdvanceInterval: TimeInterval = 12

    static func portraitHeight(forContainerHeight containerHeight: CGFloat) -> CGFloat {
        min(max(containerHeight * heightFraction, min(minCardHeight, containerHeight * 0.75)), maxCardHeight)
    }
}

/// Sizes the hero card to fill the available width and cap height at `min(width / aspectRatio, maxHeight)`
/// without relying on parent-level `GeometryReader` state.
private struct AspectCappedCardLayout: Layout {
    let aspectRatio: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = max(proposal.width ?? TrailerHeroLayout.fallbackWidth, 200)
        let maxHeight = proposal.height ?? (width / aspectRatio)
        let height = min(width / aspectRatio, maxHeight)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let childProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: childProposal)
        }
    }
}

// MARK: - Hero

/// Featured Home hero carousel displaying portrait-cropped cards over a matching
/// blurred ambient backdrop, with title artwork, genres, Play and Favorite actions,
/// and an auto-advancing page indicator.
struct TrailerHero: View {
    let itemIDs: [String]
    let initialIndex: Int
    let namespace: Namespace.ID
    let containerHeight: CGFloat
    let isPageActive: Bool
    let onOpenDetail: (String) -> Void
    let onActiveItemChange: (Int, String) -> Void

    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel
    @Environment(HomeTabViewModel.self) private var viewModel
    @Environment(PlaybackManager.self) private var playbackManager
    @Environment(AppDependencies.self) private var dependencies
    #if DEBUG
    @Environment(DebugSettings.self) private var debugSettings
    #endif
    @Environment(\.selectedTab) private var selectedTab
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeIndex: Int
    @State private var scrolledIndex: Int? = nil
    @State private var loadedItemIDs: [String] = []
    @State private var favoriteOverrides: [String: Bool] = [:]
    @State private var inFlightFavoriteIDs: Set<String> = []
    @State private var interactionToken = UUID()
    @State private var isVisible = true
    @State private var isUserScrolling = false
    @State private var isAutoAdvancing = false
    @State private var wrapRecenterTask: Task<Void, Never>?
    @State private var resizeSyncTask: Task<Void, Never>?
    @State private var idleScrollClearTask: Task<Void, Never>?
    @State private var isWideCard = false
    @State private var lastCarouselWidth: CGFloat = 0
    @State private var isSuppressingScrollSync = false
    @State private var canSyncFromScrollView = false
    @State private var resizeSyncNonce = 0

    private nonisolated struct CarouselMetrics: Equatable, Sendable {
        let width: CGFloat
        let isWideCard: Bool
    }

    init(
        itemIDs: [String],
        initialIndex: Int,
        namespace: Namespace.ID,
        containerHeight: CGFloat = 0,
        isPageActive: Bool,
        onOpenDetail: @escaping (String) -> Void,
        onActiveItemChange: @escaping (Int, String) -> Void
    ) {
        self.itemIDs = itemIDs
        self.initialIndex = initialIndex
        self.namespace = namespace
        self.containerHeight = containerHeight
        self.isPageActive = isPageActive
        self.onOpenDetail = onOpenDetail
        self.onActiveItemChange = onActiveItemChange
        let clamped = itemIDs.isEmpty ? 0 : min(max(0, initialIndex), itemIDs.count - 1)
        _activeIndex = State(initialValue: clamped)
    }

    private struct HeroLoopSlot: Identifiable {
        let id: Int
        let itemIndex: Int
        let itemID: String
        let isSentinel: Bool
    }

    private var loopPadding: Int {
        itemIDs.count > 1 ? 2 : 0
    }

    private var loopedSlots: [HeroLoopSlot] {
        let count = itemIDs.count
        guard count > 0 else { return [] }
        guard count > 1 else {
            return [HeroLoopSlot(id: 0, itemIndex: 0, itemID: itemIDs[0], isSentinel: false)]
        }

        let padding = loopPadding
        let total = count + padding * 2
        return (0..<total).map { slot in
            let raw = slot - padding
            let itemIndex = ((raw % count) + count) % count
            let isSentinel = raw < 0 || raw >= count
            return HeroLoopSlot(
                id: slot,
                itemIndex: itemIndex,
                itemID: itemIDs[itemIndex],
                isSentinel: isSentinel
            )
        }
    }

    private func canonicalSlot(forItemIndex index: Int) -> Int {
        index + loopPadding
    }

    private var currentItem: BaseItemDto? {
        guard itemIDs.indices.contains(activeIndex) else { return nil }
        return libraryViewModel.item(for: itemIDs[activeIndex])
    }

    private var isEffectivelyActive: Bool {
        isVisible && isPageActive && selectedTab == .home && scenePhase == .active && !isUserScrolling
    }

    private var showsPageControl: Bool {
        itemIDs.count > 1 && !hideIndicator
    }

    private var hideIndicator: Bool {
        #if DEBUG
        return debugSettings.hideTrailerIndicator
        #else
        return false
        #endif
    }

    private var disableTimerAnimation: Bool {
        #if DEBUG
        return debugSettings.disableTrailerTimer
        #else
        return false
        #endif
    }

    private var backdropURLs: [URL] {
        guard let currentItem else { return [] }
        let primary = cardArtworkURL(for: currentItem)
        let fallback = currentItem.posterURL(client: serverViewModel.client)
        return [primary, fallback].compactMap { $0 }.reduce(into: []) { result, url in
            if !result.contains(url) { result.append(url) }
        }
    }

    private var resolvedCarouselHeight: CGFloat {
        let referenceHeight = containerHeight > 0
            ? containerHeight
            : TrailerHeroLayout.maxCardHeight / TrailerHeroLayout.heightFraction
        return TrailerHeroLayout.portraitHeight(forContainerHeight: referenceHeight)
    }

    var body: some View {
        VStack(spacing: 4) {
            portraitScrollCarousel
                .frame(height: resolvedCarouselHeight)

            if showsPageControl {
                HeroPageControl(
                    count: itemIDs.count,
                    currentPage: activeIndex,
                    isPaused: !isEffectivelyActive,
                    disableTimerAnimation: disableTimerAnimation,
                    resetToken: interactionToken,
                    onAdvance: { advanceSlide() },
                    onSelectPage: { page in
                        selectSlide(at: page)
                    }
                )
                .frame(height: 20)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .background(alignment: .top) {
            HeroBackdropView(
                urls: backdropURLs,
                blurRadius: 15,
                isFlipped: true
            )
            .offset(y: -400)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .sensoryFeedback(.selection, trigger: activeIndex)
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
            wrapRecenterTask?.cancel()
            resizeSyncTask?.cancel()
            idleScrollClearTask?.cancel()
            isSuppressingScrollSync = false
            canSyncFromScrollView = false
        }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onChange(of: containerHeight) { oldHeight, newHeight in
            guard oldHeight > 0, abs(oldHeight - newHeight) > 0.5 else { return }
            preserveActiveSlideAfterResize()
        }
        .onChange(of: scrolledIndex) { _, newSlot in
            guard let newSlot,
                  loopedSlots.indices.contains(newSlot) else { return }
            let targetIndex = loopedSlots[newSlot].itemIndex
            let expectedSlot = canonicalSlot(forItemIndex: activeIndex)
            if isSuppressingScrollSync {
                if newSlot != expectedSlot {
                    jumpScrolledSlot(to: expectedSlot)
                }
                return
            }
            guard canSyncFromScrollView else {
                if targetIndex != activeIndex {
                    jumpScrolledSlot(to: expectedSlot)
                }
                return
            }
            guard targetIndex != activeIndex else { return }
            wrapRecenterTask?.cancel()
            activeIndex = targetIndex
            if isAutoAdvancing {
                isAutoAdvancing = false
            } else {
                interactionToken = UUID()
            }
            notifyActiveItem()
        }
        .onChange(of: currentItem?.isFavorite) { _, _ in
            reconcileFavoriteOverrides()
        }
        .onChange(of: libraryViewModel.favoritesCount) { _, _ in
            reconcileFavoriteOverrides()
        }
        .task(id: itemIDs) {
            guard !itemIDs.isEmpty else { return }
            wrapRecenterTask?.cancel()
            let targetIndex: Int
            if loadedItemIDs.isEmpty {
                targetIndex = min(max(0, initialIndex), itemIDs.count - 1)
            } else if loadedItemIDs != itemIDs {
                targetIndex = 0
            } else {
                targetIndex = min(max(0, activeIndex), itemIDs.count - 1)
            }
            loadedItemIDs = itemIDs
            activeIndex = targetIndex
            jumpScrolledSlot(to: canonicalSlot(forItemIndex: targetIndex))
            interactionToken = UUID()
            notifyActiveItem()
        }
    }

    // MARK: - Portrait Card

    @ViewBuilder
    private func heroCard(for item: BaseItemDto, isActive: Bool, isCanonical: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: TrailerHeroLayout.cardCornerRadius, style: .continuous)

        let card = ZStack(alignment: isWideCard ? .bottomLeading : .bottom) {
            Button {
                guard let itemID = item.id else { return }
                onOpenDetail(itemID)
            } label: {
                ZStack(alignment: .bottom) {
                    artworkView(
                        for: item,
                        isActive: isActive,
                        focalAnchor: isWideCard ? CGPoint(x: 0.58, y: 0.50) : CGPoint(x: 0.50, y: 0.50)
                    )
                    bottomScrim
                    if isWideCard {
                        leadingScrim
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(shape)
                .contentShape(shape)
            }
            .buttonStyle(PressFeedbackButtonStyle(scale: 0.98))
            .accessibilityLabel(item.name ?? "Featured item")

            if isWideCard {
                wideCardOverlay(for: item)
            } else {
                cardOverlay(for: item)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)

        if isCanonical {
            card.matchedTransitionSource(
                id: item.zoomTransitionID(isTrailerHero: true),
                in: namespace
            )
        } else {
            card
        }
    }

    private var portraitScrollCarousel: some View {
        heroPagingScrollView {
            ForEach(loopedSlots) { slot in
                AspectCappedCardLayout(
                    aspectRatio: TrailerHeroLayout.cardAspectRatio
                ) {
                    if let item = libraryViewModel.item(for: slot.itemID) {
                        heroCard(
                            for: item,
                            isActive: slot.itemIndex == activeIndex,
                            isCanonical: !slot.isSentinel
                        )
                    } else {
                        placeholderLayer
                            .clipShape(
                                RoundedRectangle(
                                    cornerRadius: TrailerHeroLayout.cardCornerRadius,
                                    style: .continuous
                                )
                            )
                    }
                }
                .padding(.horizontal, TrailerHeroLayout.horizontalPadding)
                .frame(maxHeight: .infinity)
                .containerRelativeFrame(.horizontal)
                .id(slot.id)
            }
        }
        .scrollClipDisabled()
        .onGeometryChange(for: CarouselMetrics.self) { proxy in
            CarouselMetrics(
                width: proxy.size.width,
                isWideCard: proxy.size.width >= TrailerHeroLayout.wideCardMinWidth
                    && proxy.size.height >= TrailerHeroLayout.wideCardMinHeight
            )
        } action: { _, newMetrics in
            if isWideCard != newMetrics.isWideCard {
                isWideCard = newMetrics.isWideCard
            }
            if lastCarouselWidth == 0 {
                lastCarouselWidth = newMetrics.width
            } else if abs(newMetrics.width - lastCarouselWidth) > 0.5 {
                lastCarouselWidth = newMetrics.width
                preserveActiveSlideAfterResize()
            }
        }
    }

    private func heroPagingScrollView<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let resolvedContent = content()

        return ScrollViewReader { scrollProxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    resolvedContent
                }
                .scrollTargetLayout()
                .background {
                    CarouselWidthLockView(
                        targetSlot: canonicalSlot(forItemIndex: activeIndex),
                        isUserInteracting: isUserScrolling,
                        isStabilizingResize: isSuppressingScrollSync,
                        onPageWidthChange: {
                            preserveActiveSlideAfterResize()
                        }
                    )
                }
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: $scrolledIndex, anchor: .center)
            .onScrollPhaseChange { _, newPhase in
                let isInteractivePhase = newPhase == .interacting || newPhase == .decelerating
                if isInteractivePhase {
                    idleScrollClearTask?.cancel()
                    canSyncFromScrollView = true
                }
                if newPhase == .interacting {
                    resizeSyncTask?.cancel()
                    isSuppressingScrollSync = false
                    isAutoAdvancing = false
                }
                isUserScrolling = isInteractivePhase
                if newPhase == .idle {
                    if !isSuppressingScrollSync {
                        recenterSentinelSlotIfNeeded()
                    }
                    idleScrollClearTask?.cancel()
                    idleScrollClearTask = Task { @MainActor in
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        canSyncFromScrollView = false
                    }
                }
            }
            .onChange(of: resizeSyncNonce) { _, _ in
                guard !itemIDs.isEmpty else { return }
                let clampedIndex = min(max(0, activeIndex), itemIDs.count - 1)
                let targetSlot = canonicalSlot(forItemIndex: clampedIndex)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    scrollProxy.scrollTo(targetSlot, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func artworkView(
        for item: BaseItemDto,
        isActive: Bool,
        focalAnchor: CGPoint
    ) -> some View {
        ZStack {
            placeholderLayer

            if let url = cardArtworkURL(for: item) {
                HeroArtworkView(
                    url: url,
                    isActive: isActive,
                    focalAnchor: focalAnchor,
                    artworkCache: dependencies.artworkCache
                )
                .id(item.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func cardArtworkURL(for item: BaseItemDto) -> URL? {
        item.heroCardArtworkURL(client: serverViewModel.client)
    }

    private var placeholderLayer: some View {
        Rectangle()
            .fill(Color.sub)
            .overlay {
                Image("Jellyboi")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 90, height: 90)
                    .foregroundStyle(Color.mainOpp.opacity(0.06))
                    .rotationEffect(.degrees(45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomScrim: some View {
        GeometryReader { proxy in
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.28), location: 0.34),
                    .init(color: .black.opacity(0.76), location: 0.70),
                    .init(color: .black.opacity(0.96), location: 0.90),
                    .init(color: .black, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: proxy.size.width + 8, height: proxy.size.height * 0.60)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .offset(y: 4)
        }
        .allowsHitTesting(false)
    }

    private var leadingScrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.68), location: 0.0),
                .init(color: .black.opacity(0.38), location: 0.34),
                .init(color: .clear, location: 0.65)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .allowsHitTesting(false)
    }

    // MARK: - Overlay

    private func wideCardOverlay(for item: BaseItemDto) -> some View {
        let metadata = wideMetadataText(for: item)

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                titleView(for: item, maxWidth: 340, alignment: .leading)

                if !metadata.isEmpty {
                    Text(metadata)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                }
            }
            .allowsHitTesting(false)

            actionButtons(for: item, isWide: true)
        }
        .frame(maxWidth: 460, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }

    private func wideMetadataText(for item: BaseItemDto) -> String {
        var parts: [String] = []
        if let year = item.productionYear {
            parts.append("\(year)")
        }
        if item.type == .series {
            if let count = item.recursiveItemCount ?? item.episodeCount, count > 0 {
                parts.append("\(count) \(count == 1 ? "Episode" : "Episodes")")
            }
        } else if let runtime = item.formattedRuntime {
            parts.append(runtime)
        }
        if let rating = item.officialRating, !rating.isEmpty {
            parts.append(rating)
        }
        let genreLimit = parts.count >= 2 ? 2 : 3
        parts.append(contentsOf: (item.genres ?? []).prefix(genreLimit))
        return parts.joined(separator: "  •  ")
    }

    private func cardOverlay(for item: BaseItemDto) -> some View {
        let genres = Array((item.genres ?? []).prefix(3))

        return VStack(spacing: 12) {
            VStack(spacing: 8) {
                titleView(for: item, maxWidth: 280, alignment: .center)

                if !genres.isEmpty {
                    Text(genres.joined(separator: "  •  "))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .allowsHitTesting(false)

            actionButtons(for: item, isWide: false)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func actionButtons(for item: BaseItemDto, isWide: Bool) -> some View {
        let isFav = isFavorite(for: item)

        return GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    playItem(item)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Play")
                    }
                    .font(.system(size: isWide ? 16 : 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(width: isWide ? 140 : 136, height: isWide ? 44 : 40)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(
                    .regular.tint(.white.opacity(0.95)).interactive(),
                    in: Capsule()
                )
                .disabled(playbackManager.isPreparing)
                .opacity(playbackManager.isPreparing ? 0.65 : 1)
                .accessibilityLabel("Play \(item.name ?? "item")")

                HeroFavoriteButton(
                    isFavorite: isFav,
                    isWide: isWide,
                    itemName: item.name ?? "item"
                ) {
                    toggleFavorite(for: item)
                }
            }
        }
        .padding(.horizontal, isWide ? 0 : 40)
    }

    /// Prefers the item's transparent title logo from Jellyfin metadata, falling back to its name.
    @ViewBuilder
    private func titleView(
        for item: BaseItemDto,
        maxWidth: CGFloat,
        alignment: HorizontalAlignment
    ) -> some View {
        let frameAlignment: Alignment = alignment == .leading ? .leading : .center

        if let logoURL = item.logoURL(client: serverViewModel.client, maxWidth: 1600, quality: 100) {
            WebImage(url: logoURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFit()
                } else {
                    titleText(for: item, alignment: alignment)
                }
            }
            .frame(maxWidth: maxWidth, maxHeight: alignment == .leading ? 76 : 68, alignment: frameAlignment)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
        } else {
            titleText(for: item, alignment: alignment)
        }
    }

    private func titleText(for item: BaseItemDto, alignment: HorizontalAlignment) -> some View {
        let isLeading = alignment == .leading
        return Text(item.name ?? "")
            .font(.system(isLeading ? .title : .title2, design: .rounded, weight: .bold))
            .multilineTextAlignment(isLeading ? .leading : .center)
            .lineLimit(2)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: isLeading ? .leading : .center)
    }

    // MARK: - Actions & Navigation

    private func advanceSlide() {
        guard itemIDs.count > 1 else { return }
        let isWrappingForward = activeIndex == itemIDs.count - 1
        let next = (activeIndex + 1) % itemIDs.count
        isAutoAdvancing = true
        isSuppressingScrollSync = false
        canSyncFromScrollView = false
        wrapRecenterTask?.cancel()
        resizeSyncTask?.cancel()
        idleScrollClearTask?.cancel()

        if isWrappingForward {
            let wrapSlot = canonicalSlot(forItemIndex: itemIDs.count - 1) + 1
            activeIndex = next
            withAnimation(.snappy(duration: 0.45)) {
                scrolledIndex = wrapSlot
            }
            wrapRecenterTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, !isUserScrolling else { return }
                recenterSentinelSlotIfNeeded()
            }
        } else {
            activeIndex = next
            withAnimation(.snappy(duration: 0.45)) {
                scrolledIndex = canonicalSlot(forItemIndex: next)
            }
        }
        notifyActiveItem()
    }

    private func selectSlide(at target: Int) {
        guard itemIDs.indices.contains(target), target != activeIndex else { return }
        isAutoAdvancing = false
        isSuppressingScrollSync = false
        canSyncFromScrollView = false
        wrapRecenterTask?.cancel()
        resizeSyncTask?.cancel()
        idleScrollClearTask?.cancel()
        interactionToken = UUID()
        activeIndex = target
        withAnimation(.snappy(duration: 0.35)) {
            scrolledIndex = canonicalSlot(forItemIndex: target)
        }
        notifyActiveItem()
    }

    private func preserveActiveSlideAfterResize() {
        guard !itemIDs.isEmpty else { return }
        let clampedIndex = min(max(0, activeIndex), itemIDs.count - 1)
        let targetSlot = canonicalSlot(forItemIndex: clampedIndex)

        isUserScrolling = false
        canSyncFromScrollView = false
        isSuppressingScrollSync = true
        wrapRecenterTask?.cancel()
        resizeSyncTask?.cancel()
        idleScrollClearTask?.cancel()

        jumpScrolledSlot(to: targetSlot)
        resizeSyncNonce &+= 1
        resizeSyncTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            jumpScrolledSlot(to: targetSlot)
            resizeSyncNonce &+= 1
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            jumpScrolledSlot(to: targetSlot)
            resizeSyncNonce &+= 1
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            jumpScrolledSlot(to: targetSlot)
            resizeSyncNonce &+= 1
            isSuppressingScrollSync = false
        }
    }

    private func jumpScrolledSlot(to slot: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrolledIndex = slot
        }
    }

    private func recenterSentinelSlotIfNeeded() {
        guard itemIDs.count > 1,
              let slot = scrolledIndex,
              loopedSlots.indices.contains(slot),
              loopedSlots[slot].isSentinel else { return }
        jumpScrolledSlot(to: canonicalSlot(forItemIndex: loopedSlots[slot].itemIndex))
    }

    private func notifyActiveItem() {
        viewModel.trailerHeroIndex = activeIndex
        if itemIDs.indices.contains(activeIndex) {
            onActiveItemChange(activeIndex, itemIDs[activeIndex])
        }
    }

    private func playItem(_ item: BaseItemDto) {
        if item.type == .series, let seriesID = item.id {
            let resumeEpisode = libraryViewModel.resumeShowIDs
                .compactMap { libraryViewModel.item(for: $0) }
                .first { $0.seriesID == seriesID }
            let sortedEpisodes = libraryViewModel
                .episodes(forSeriesID: seriesID)
                .sortedBySeasonAndEpisode()
            let queue = sortedEpisodes.compactMap(\.id)

            if let episode = resumeEpisode ?? sortedEpisodes.nextPlayableID(fromBeginning: false).flatMap({ libraryViewModel.item(for: $0) }),
               let episodeID = episode.id {
                if playbackManager.client == nil {
                    playbackManager.client = serverViewModel.client
                    playbackManager.userID = serverViewModel.currentUser?.id
                }
                playbackManager.play(
                    itemID: episodeID,
                    fromBeginning: false,
                    queue: queue.isEmpty ? nil : queue,
                    queueIndex: queue.firstIndex(of: episodeID)
                )
                return
            }

            onOpenDetail(seriesID)
            return
        }

        MediaCardActions.play(
            item: item,
            fromBeginning: false,
            playbackManager: playbackManager,
            serverViewModel: serverViewModel,
            fallback: {
                if let itemID = item.id {
                    onOpenDetail(itemID)
                }
            }
        )
    }

    private func isFavorite(for item: BaseItemDto) -> Bool {
        guard let id = item.id else { return item.isFavorite }
        return favoriteOverrides[id] ?? item.isFavorite
    }

    private func toggleFavorite(for item: BaseItemDto) {
        guard let itemID = item.id else { return }
        guard !inFlightFavoriteIDs.contains(itemID) else { return }
        let next = !isFavorite(for: item)
        inFlightFavoriteIDs.insert(itemID)
        favoriteOverrides[itemID] = next

        Task {
            let result = await serverViewModel.setFavorite(next, forItemID: itemID)
            inFlightFavoriteIDs.remove(itemID)
            if result == nil {
                favoriteOverrides.removeValue(forKey: itemID)
            } else {
                reconcileFavoriteOverrides()
            }
        }
    }

    private func reconcileFavoriteOverrides() {
        for (itemID, overrideValue) in favoriteOverrides where !inFlightFavoriteIDs.contains(itemID) {
            if libraryViewModel.item(for: itemID)?.isFavorite == overrideValue {
                favoriteOverrides.removeValue(forKey: itemID)
            }
        }
    }
}

// MARK: - Carousel Width Lock

private struct CarouselWidthLockView: UIViewRepresentable {
    let targetSlot: Int
    let isUserInteracting: Bool
    let isStabilizingResize: Bool
    let onPageWidthChange: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPageWidthChange: onPageWidthChange)
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.onAttach = { [weak coordinator = context.coordinator] scrollView in
            coordinator?.attach(to: scrollView)
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPageWidthChange = onPageWidthChange
        coordinator.updateState(
            targetSlot: targetSlot,
            isUserInteracting: isUserInteracting,
            isStabilizingResize: isStabilizingResize
        )
        if let scrollView = uiView.enclosingScrollView {
            coordinator.attach(to: scrollView)
        }
    }

    final class ProbeView: UIView {
        var onAttach: ((UIScrollView) -> Void)?

        var enclosingScrollView: UIScrollView? {
            var current = superview
            while let view = current {
                if let scrollView = view as? UIScrollView {
                    return scrollView
                }
                current = view.superview
            }
            return nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let scrollView = enclosingScrollView else { return }
            onAttach?(scrollView)
        }
    }

    @MainActor
    final class Coordinator {
        var onPageWidthChange: () -> Void

        private weak var scrollView: UIScrollView?
        private var boundsObservation: NSKeyValueObservation?
        private var insetObservation: NSKeyValueObservation?
        private var contentSizeObservation: NSKeyValueObservation?
        private var targetSlot = 0
        private var isUserInteracting = false
        private var isStabilizingResize = false
        private var isLocallyStabilizing = false
        private var isApplyingOffset = false
        private var lastPageWidth: CGFloat?
        private var lastContentWidth: CGFloat = 0

        init(onPageWidthChange: @escaping () -> Void) {
            self.onPageWidthChange = onPageWidthChange
        }

        func updateState(
            targetSlot: Int,
            isUserInteracting: Bool,
            isStabilizingResize: Bool
        ) {
            let wasStabilizing = self.isStabilizingResize
            self.targetSlot = targetSlot
            self.isUserInteracting = isUserInteracting
            self.isStabilizingResize = isStabilizingResize

            if isUserInteracting || (wasStabilizing && !isStabilizingResize) {
                isLocallyStabilizing = false
            }

            if (isStabilizingResize || isLocallyStabilizing), !isUserInteracting, let scrollView {
                lockOffset(on: scrollView)
            }
        }

        func attach(to scrollView: UIScrollView) {
            guard self.scrollView !== scrollView else { return }

            boundsObservation?.invalidate()
            insetObservation?.invalidate()
            contentSizeObservation?.invalidate()

            self.scrollView = scrollView
            let initialPageWidth = resolvedPageWidth(for: scrollView)
            lastPageWidth = initialPageWidth > 1 ? initialPageWidth : nil
            lastContentWidth = scrollView.contentSize.width

            boundsObservation = scrollView.observe(\.bounds, options: [.new]) { [weak self] scrollView, _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated {
                    self?.handleMetricsChange(on: scrollView, checkContentWidth: false)
                }
            }

            insetObservation = scrollView.observe(\.adjustedContentInset, options: [.new]) { [weak self] scrollView, _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated {
                    self?.handleMetricsChange(on: scrollView, checkContentWidth: false)
                }
            }

            contentSizeObservation = scrollView.observe(\.contentSize, options: [.new]) { [weak self] scrollView, _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated {
                    self?.handleMetricsChange(on: scrollView, checkContentWidth: true)
                }
            }
        }

        private func resolvedPageWidth(for scrollView: UIScrollView) -> CGFloat {
            scrollView.bounds.width - scrollView.adjustedContentInset.left - scrollView.adjustedContentInset.right
        }

        private func handleMetricsChange(on scrollView: UIScrollView, checkContentWidth: Bool) {
            guard scrollView.window != nil, !isApplyingOffset else { return }
            let pageWidth = resolvedPageWidth(for: scrollView)
            guard pageWidth > 1 else { return }

            guard let previousWidth = lastPageWidth else {
                lastPageWidth = pageWidth
                lastContentWidth = scrollView.contentSize.width
                return
            }

            let widthChanged = abs(pageWidth - previousWidth) > 0.5
            let contentWidth = scrollView.contentSize.width
            let contentChanged = checkContentWidth && abs(contentWidth - lastContentWidth) > 0.5

            if widthChanged {
                lastPageWidth = pageWidth
                lastContentWidth = contentWidth
                if !isUserInteracting, contentWidth > 1 {
                    isLocallyStabilizing = true
                    lockOffset(on: scrollView, pageWidth: pageWidth)
                    Task { @MainActor [weak self] in
                        self?.onPageWidthChange()
                    }
                }
            } else if contentChanged {
                lastContentWidth = contentWidth
                if (isLocallyStabilizing || isStabilizingResize), !isUserInteracting {
                    lockOffset(on: scrollView, pageWidth: pageWidth)
                }
            }
        }

        private func lockOffset(on scrollView: UIScrollView, pageWidth overrideWidth: CGFloat? = nil) {
            let pageWidth = overrideWidth ?? resolvedPageWidth(for: scrollView)
            guard pageWidth > 1, !isApplyingOffset else { return }

            let minOffsetX = -scrollView.adjustedContentInset.left
            let maxOffsetX = max(minOffsetX, scrollView.contentSize.width + scrollView.adjustedContentInset.right - scrollView.bounds.width)
            let rawDesiredX = CGFloat(targetSlot) * pageWidth - scrollView.adjustedContentInset.left
            let desiredX = min(max(rawDesiredX, minOffsetX), maxOffsetX)

            guard abs(scrollView.contentOffset.x - desiredX) > 0.5 else { return }
            isApplyingOffset = true
            defer { isApplyingOffset = false }
            scrollView.setContentOffset(CGPoint(x: desiredX, y: scrollView.contentOffset.y), animated: false)
        }
    }
}

// MARK: - Favorite Button

private struct HeroFavoriteButton: View {
    let isFavorite: Bool
    let isWide: Bool
    let itemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFavorite ? "checkmark" : "plus")
                .font(.system(size: isWide ? 16 : 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .animation(.snappy(duration: 0.25), value: isFavorite)
                .foregroundStyle(.white)
                .frame(width: isWide ? 44 : 40, height: isWide ? 44 : 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.clear.interactive(), in: Circle())
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(isFavorite ? "Remove \(itemName) from favorites" : "Add \(itemName) to favorites")
    }
}

// MARK: - Page Control

private struct HeroPageControl: UIViewRepresentable {
    let count: Int
    let currentPage: Int
    let isPaused: Bool
    let disableTimerAnimation: Bool
    let resetToken: UUID
    let onAdvance: () -> Void
    let onSelectPage: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onAdvance: onAdvance, onSelectPage: onSelectPage)
    }

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.backgroundStyle = .minimal
        control.allowsContinuousInteraction = true
        control.addTarget(context.coordinator, action: #selector(Coordinator.pageChanged(_:)), for: .valueChanged)
        context.coordinator.lastSwiftUIPage = currentPage
        context.coordinator.lastResetToken = resetToken
        updateUIView(control, context: context)
        control.currentPage = currentPage
        return control
    }

    func updateUIView(_ uiView: UIPageControl, context: Context) {
        let coordinator = context.coordinator
        coordinator.onAdvance = onAdvance
        coordinator.onSelectPage = onSelectPage

        uiView.numberOfPages = count
        uiView.pageIndicatorTintColor = UIColor(Color.mainOpp.opacity(0.35))
        uiView.currentPageIndicatorTintColor = UIColor(Color.mainOpp)
        syncTimer(for: uiView, coordinator: coordinator)

        if coordinator.lastSwiftUIPage != currentPage {
            coordinator.lastSwiftUIPage = currentPage
            if coordinator.expectedAutoAdvancePage == currentPage {
                coordinator.expectedAutoAdvancePage = nil
            } else {
                coordinator.expectedAutoAdvancePage = nil
                uiView.currentPage = currentPage
                coordinator.timerProgress?.currentProgress = 0
            }
        }

        if coordinator.lastResetToken != resetToken {
            coordinator.lastResetToken = resetToken
            coordinator.expectedAutoAdvancePage = nil
            coordinator.timerProgress?.currentProgress = 0
        }

        if let progress = coordinator.timerProgress {
            if isPaused, progress.isRunning { progress.pauseTimer() }
            else if !isPaused, !progress.isRunning { progress.resumeTimer() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPageControl, context: Context) -> CGSize? {
        uiView.sizeThatFits(
            CGSize(
                width: proposal.width ?? UIView.layoutFittingExpandedSize.width,
                height: UIView.layoutFittingCompressedSize.height
            )
        )
    }

    private func syncTimer(for control: UIPageControl, coordinator: Coordinator) {
        let shouldUseTimer = count > 1 && !disableTimerAnimation
        if shouldUseTimer, coordinator.timerProgress == nil {
            let progress = UIPageControlTimerProgress(preferredDuration: TrailerHeroLayout.autoAdvanceInterval)
            progress.resetsToInitialPageAfterEnd = true
            progress.delegate = coordinator
            control.progress = progress
            coordinator.timerProgress = progress
        } else if !shouldUseTimer, coordinator.timerProgress != nil {
            coordinator.timerProgress?.pauseTimer()
            coordinator.timerProgress = nil
            control.progress = nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIPageControlTimerProgressDelegate {
        var onAdvance: () -> Void
        var onSelectPage: (Int) -> Void
        var timerProgress: UIPageControlTimerProgress?
        var lastSwiftUIPage = 0
        var expectedAutoAdvancePage: Int?
        var lastResetToken = UUID()

        init(onAdvance: @escaping () -> Void, onSelectPage: @escaping (Int) -> Void) {
            self.onAdvance = onAdvance
            self.onSelectPage = onSelectPage
        }

        @objc func pageChanged(_ sender: UIPageControl) {
            guard sender.interactionState != .none else { return }
            onSelectPage(sender.currentPage)
        }

        func pageControlTimerProgress(_ progress: UIPageControlTimerProgress, shouldAdvanceToPage page: Int) -> Bool {
            expectedAutoAdvancePage = page
            onAdvance()
            return true
        }
    }
}

// MARK: - Smart Focal-Centered Artwork

/// Loads a hero card's artwork off-screen, detects its visual focal center on-device
/// via Vision (when supported by the device), and fades the image in already centered
/// on the subject so it never shifts after appearing.
private struct HeroArtworkView: View {
    let url: URL
    let isActive: Bool
    let focalAnchor: CGPoint
    let artworkCache: any ArtworkCacheServiceProtocol

    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?
    @State private var focalCenter: CGPoint
    @State private var imageOpacity: Double

    init(
        url: URL,
        isActive: Bool,
        focalAnchor: CGPoint = CGPoint(x: 0.5, y: 0.5),
        artworkCache: any ArtworkCacheServiceProtocol
    ) {
        self.url = url
        self.isActive = isActive
        self.focalAnchor = focalAnchor
        self.artworkCache = artworkCache

        if let cachedImage = artworkCache.memoryCachedImage(for: url),
           let cachedCenter = HeroArtworkCenterCache.center(for: url) {
            _loadedImage = State(initialValue: cachedImage)
            _loadedURL = State(initialValue: url)
            _focalCenter = State(initialValue: cachedCenter)
            _imageOpacity = State(initialValue: 1.0)
        } else {
            _loadedImage = State(initialValue: nil)
            _loadedURL = State(initialValue: nil)
            _focalCenter = State(initialValue: CGPoint(x: 0.5, y: 0.5))
            _imageOpacity = State(initialValue: 0.0)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .overlay {
                    if let image = loadedImage {
                        croppedImage(image, in: proxy.size)
                            .opacity(imageOpacity)
                    }
                }
                .clipped()
        }
        .task(id: url) {
            await loadAndCenterArtwork()
        }
    }

    @ViewBuilder
    private func croppedImage(_ image: UIImage, in size: CGSize) -> some View {
        let imgSize = image.size
        if imgSize.width > 0, imgSize.height > 0, size.width > 0, size.height > 0 {
            let scale = max(size.width / imgSize.width, size.height / imgSize.height)
            let renderedW = imgSize.width * scale
            let renderedH = imgSize.height * scale
            let excessW = max(0, renderedW - size.width)
            let excessH = max(0, renderedH - size.height)
            let rawDX = (focalAnchor.x - 0.5) * size.width - (focalCenter.x - 0.5) * renderedW
            let rawDY = (focalAnchor.y - 0.5) * size.height - (focalCenter.y - 0.5) * renderedH
            let dx = min(max(rawDX, -excessW / 2), excessW / 2)
            let dy = min(max(rawDY, -excessH / 2), excessH / 2)

            Image(uiImage: image)
                .resizable()
                .frame(width: renderedW, height: renderedH)
                .offset(x: dx, y: dy)
                .frame(width: size.width, height: size.height)
                .clipped()
        }
    }

    private func loadAndCenterArtwork() async {
        if loadedURL == url, loadedImage != nil {
            if imageOpacity < 1 {
                imageOpacity = 1
            }
            return
        }

        let options: SDWebImageOptions = isActive
            ? [.avoidAutoSetImage, .retryFailed, .highPriority]
            : [.avoidAutoSetImage, .retryFailed]
        let image = await artworkCache.loadImage(for: url, options: options, context: nil)

        guard !Task.isCancelled, let image else { return }

        let resolvedCenter: CGPoint
        if let cachedCenter = HeroArtworkCenterCache.center(for: url) {
            resolvedCenter = cachedCenter
        } else if let cgImage = image.cgImage {
            let orientation = HeroFocalPointDetector.cgImageOrientation(from: image.imageOrientation)
            let detected = await HeroFocalPointDetector.detectFocalCenter(
                cgImage: cgImage,
                orientation: orientation
            )
            guard !Task.isCancelled else { return }
            resolvedCenter = detected ?? CGPoint(x: 0.5, y: 0.5)
            HeroArtworkCenterCache.store(resolvedCenter, for: url)
        } else {
            resolvedCenter = CGPoint(x: 0.5, y: 0.5)
            HeroArtworkCenterCache.store(resolvedCenter, for: url)
        }

        focalCenter = resolvedCenter
        loadedImage = image
        loadedURL = url

        if imageOpacity < 1 {
            withAnimation(.contentReveal) {
                imageOpacity = 1
            }
        }
    }
}

@MainActor
private enum HeroArtworkCenterCache {
    private static var centers: [URL: CGPoint] = [:]
    private static var order: [URL] = []
    private static let maxEntries = 48

    static func center(for url: URL) -> CGPoint? {
        centers[url]
    }

    static func store(_ center: CGPoint, for url: URL) {
        if centers[url] == nil {
            order.append(url)
            if order.count > maxEntries {
                let evicted = order.removeFirst()
                centers.removeValue(forKey: evicted)
            }
        }
        centers[url] = center
    }
}

private nonisolated enum HeroFocalPointDetector {
    static func cgImageOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    static func detectFocalCenter(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> CGPoint? {
        await withTaskGroup(of: CGPoint?.self) { group in
            group.addTask(priority: .userInitiated) {
                await runVisionDetection(cgImage: cgImage, orientation: orientation)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func runVisionDetection(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> CGPoint? {
        if !DetectFaceRectanglesRequest.supportedRevisions.isEmpty {
            do {
                let faceRequest = DetectFaceRectanglesRequest()
                let faces = try await faceRequest.perform(on: cgImage, orientation: orientation)
                if let faceCenter = focalCenter(
                    from: faces.map(\.boundingBox.cgRect),
                    maxSpreadWidth: 0.45,
                    maxSpreadHeight: 0.45
                ) {
                    return faceCenter
                }
            } catch {
                // On-device face model unavailable or failed; fall through gracefully.
            }
        }

        if !GenerateAttentionBasedSaliencyImageRequest.supportedRevisions.isEmpty {
            do {
                let saliencyRequest = GenerateAttentionBasedSaliencyImageRequest()
                let observation = try await saliencyRequest.perform(on: cgImage, orientation: orientation)
                let salientRects = observation.salientObjects.map(\.boundingBox.cgRect)
                if let salientCenter = focalCenter(
                    from: salientRects,
                    maxSpreadWidth: 0.60,
                    maxSpreadHeight: 0.55
                ) {
                    return salientCenter
                }
            } catch {
                // On-device saliency model unavailable or failed; fall back to geometric center.
            }
        }

        return nil
    }

    private static func focalCenter(
        from rects: [CGRect],
        maxSpreadWidth: CGFloat,
        maxSpreadHeight: CGFloat
    ) -> CGPoint? {
        let valid = rects.filter { $0.width * $0.height >= 0.002 }
        guard let largest = valid.max(by: { $0.width * $0.height < $1.width * $1.height }) else {
            return nil
        }

        let largestArea = largest.width * largest.height
        let significant = valid.filter { ($0.width * $0.height) >= largestArea * 0.25 }
        let union = significant.dropFirst().reduce(largest) { $0.union($1) }
        let target = (union.width <= maxSpreadWidth && union.height <= maxSpreadHeight) ? union : largest

        let x = min(max(target.midX, 0), 1)
        let y = min(max(1.0 - target.midY, 0), 1)
        return CGPoint(x: x, y: y)
    }
}
