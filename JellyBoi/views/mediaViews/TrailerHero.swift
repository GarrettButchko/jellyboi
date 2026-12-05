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
    static let maxCardWidth: CGFloat = 420
    static let minCardHeight: CGFloat = 360
    static let maxCardHeight: CGFloat = 520
    static let heightFraction: CGFloat = 0.70

    static let wideMinHeight: CGFloat = 400
    static let wideMaxHeight: CGFloat = 540
    static let wideHeightFraction: CGFloat = 0.66

    /// Seconds each slide stays on screen before advancing.
    static let autoAdvanceInterval: TimeInterval = 12

    static func portraitHeight(forContainerHeight containerHeight: CGFloat) -> CGFloat {
        min(max(containerHeight * heightFraction, minCardHeight), maxCardHeight)
    }

    static func wideHeight(forContainerHeight containerHeight: CGFloat) -> CGFloat {
        min(max(containerHeight * wideHeightFraction, wideMinHeight), wideMaxHeight)
    }
}

/// Sizes the portrait hero card to `min(width / aspectRatio, maxHeight)` without
/// relying on parent-level `GeometryReader` state.
private struct AspectCappedCardLayout: Layout {
    let aspectRatio: CGFloat
    let maxWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let availableWidth = max(proposal.width ?? maxWidth, 200)
        let width = min(availableWidth, maxWidth)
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
/// blurred ambient backdrop on compact/portrait layouts, or a full-width top-bleed
/// backdrop hero on wide landscape layouts, with title artwork, metadata, Play and Favorite
/// actions, and an auto-advancing page indicator.
struct TrailerHero: View {
    let itemIDs: [String]
    let initialIndex: Int
    let namespace: Namespace.ID
    let isWideLayout: Bool
    let topBleed: CGFloat
    let horizontalSafeAreaInsets: EdgeInsets
    let isPageActive: Bool
    let onOpenDetail: (String) -> Void
    let onActiveItemChange: (Int, String) -> Void

    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel
    @Environment(HomeTabViewModel.self) private var viewModel
    @Environment(PlaybackManager.self) private var playbackManager
    @Environment(\.selectedTab) private var selectedTab
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeIndex: Int = 0
    @State private var scrolledIndex: Int? = nil
    @State private var loadedItemIDs: [String] = []
    @State private var favoriteOverrides: [String: Bool] = [:]
    @State private var inFlightFavoriteIDs: Set<String> = []
    @State private var interactionToken = UUID()
    @State private var isVisible = true
    @State private var isUserScrolling = false
    @State private var isAutoAdvancing = false
    @State private var wrapRecenterTask: Task<Void, Never>?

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
        return DebugSettings.shared.hideTrailerIndicator
        #else
        return false
        #endif
    }

    private var disableTimerAnimation: Bool {
        #if DEBUG
        return DebugSettings.shared.disableTrailerTimer
        #else
        return false
        #endif
    }

    private var backdropURL: URL? {
        guard let currentItem else { return nil }
        return backdropURL(for: currentItem)
    }

    private func backdropURL(for item: BaseItemDto) -> URL? {
        guard let client = serverViewModel.client else { return nil }
        if let backdrop = item.heroBackdropURL(
            client: client,
            maxWidth: 300,
            quality: 50
        ) {
            return backdrop
        }
        if item.imageTags?.keys.contains("Thumb") == true {
            return item.thumbnailURL(
                client: client,
                parameters: .thumbnail(maxWidth: 300, quality: 50)
            )
        }
        return item.posterURL(
            client: client,
            parameters: .poster(maxWidth: 120, quality: 50)
        )
    }

    var body: some View {
        VStack(spacing: isWideLayout ? 8 : 4) {
            if isWideLayout {
                wideCrossfadeCarousel
                    .containerRelativeFrame(.vertical) { containerHeight, _ in
                        TrailerHeroLayout.wideHeight(forContainerHeight: containerHeight)
                    }
            } else {
                portraitScrollCarousel
                    .containerRelativeFrame(.vertical) { containerHeight, _ in
                        TrailerHeroLayout.portraitHeight(forContainerHeight: containerHeight)
                    }
            }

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
        .ignoresSafeArea(edges: isWideLayout ? .horizontal : [])
        .background(alignment: .top) {
            if !isWideLayout {
                HeroBackdropView(
                    url: backdropURL,
                    itemID: currentItem?.id,
                    blurRadius: 15,
                    isFlipped: true
                )
                .offset(y: -400)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .sensoryFeedback(.selection, trigger: activeIndex)
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
            wrapRecenterTask?.cancel()
        }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onChange(of: isWideLayout) { _, _ in
            isUserScrolling = false
            wrapRecenterTask?.cancel()
            guard itemIDs.indices.contains(activeIndex) else { return }
            let targetSlot = canonicalSlot(forItemIndex: activeIndex)
            scrolledIndex = nil
            Task { @MainActor in
                jumpScrolledSlot(to: targetSlot)
            }
        }
        .onChange(of: scrolledIndex) { _, newSlot in
            guard let newSlot,
                  loopedSlots.indices.contains(newSlot) else { return }
            let targetIndex = loopedSlots[newSlot].itemIndex
            guard targetIndex != activeIndex else { return }
            wrapRecenterTask?.cancel()
            if isWideLayout {
                withAnimation(.easeInOut(duration: 0.5)) {
                    activeIndex = targetIndex
                }
            } else {
                activeIndex = targetIndex
            }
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

        let card = ZStack(alignment: .bottom) {
            Button {
                guard let itemID = item.id else { return }
                onOpenDetail(itemID)
            } label: {
                ZStack(alignment: .bottom) {
                    artworkView(for: item, isActive: isActive)
                    bottomScrim
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(shape)
                .contentShape(shape)
            }
            .buttonStyle(HeroCardPressStyle())
            .accessibilityLabel(item.name ?? "Featured item")

            cardOverlay(for: item)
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

    // MARK: - Wide Landscape Slide

    private var wideCrossfadeCarousel: some View {
        ZStack(alignment: .bottomLeading) {
            widePlaceholderSlide

            if let currentItem {
                wideBackdropLayer(for: currentItem, isActive: true)
                    .id(activeIndex)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            wideSwipeDriver

            if let currentItem {
                wideCardOverlay(for: currentItem)
                    .id(activeIndex)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .matchedTransitionSource(
            id: currentItem?.zoomTransitionID(isTrailerHero: true) ?? AnyHashable("wideHero-\(activeIndex)"),
            in: namespace
        )
    }

    /// Invisible horizontal paging layer that uses nested `ScrollView` directional locking
    /// so horizontal swipes cleanly crossfade slides inside vertical scroll containers.
    private var wideSwipeDriver: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(loopedSlots) { slot in
                    Button {
                        onOpenDetail(slot.itemID)
                    } label: {
                        Color.clear
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(libraryViewModel.item(for: slot.itemID)?.name ?? "Featured item")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .containerRelativeFrame(.horizontal)
                    .id(slot.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $scrolledIndex, anchor: .center)
        .onScrollPhaseChange { _, newPhase in
            isUserScrolling = (newPhase == .interacting || newPhase == .decelerating)
            if newPhase == .idle {
                recenterSentinelSlotIfNeeded()
            }
        }
    }

    private var portraitScrollCarousel: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(loopedSlots) { slot in
                    AspectCappedCardLayout(
                        aspectRatio: TrailerHeroLayout.cardAspectRatio,
                        maxWidth: TrailerHeroLayout.maxCardWidth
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
            .scrollTargetLayout()
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $scrolledIndex, anchor: .center)
        .onScrollPhaseChange { _, newPhase in
            isUserScrolling = (newPhase == .interacting || newPhase == .decelerating)
            if newPhase == .idle {
                recenterSentinelSlotIfNeeded()
            }
        }
    }

    private var widePlaceholderSlide: some View {
        Rectangle()
            .fill(Color.sub.opacity(0.35))
            .mask(wideBackdropMask)
            .padding(.top, -topBleed)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func wideBackdropLayer(for item: BaseItemDto, isActive: Bool) -> some View {
        ZStack {
            if let url = cardArtworkURL(for: item) {
                HeroArtworkView(url: url, isActive: isActive)
                    .id(item.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .mask(wideBackdropMask)
        .padding(.top, -topBleed)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Feathers both the leading edge (behind the left title/overview column) and the
    /// bottom edge so the full-width hero dissolves seamlessly into `Color.bg`.
    private var wideBackdropMask: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.18), location: 0.0),
                .init(color: .black.opacity(0.45), location: 0.16),
                .init(color: .black.opacity(0.80), location: 0.30),
                .init(color: .black, location: 0.44)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black, location: 0.58),
                    .init(color: .black.opacity(0.65), location: 0.78),
                    .init(color: .black.opacity(0.22), location: 0.92),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func wideCardOverlay(for item: BaseItemDto) -> some View {
        let metadata = wideMetadataText(for: item)

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                titleView(for: item, maxWidth: 340, alignment: .leading)

                if !metadata.isEmpty {
                    Text(metadata)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.8))
                        .lineLimit(1)
                }

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(Color.mainOpp.opacity(0.78))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            .allowsHitTesting(false)

            actionButtons(for: item, isWide: true)
        }
        .frame(maxWidth: 460, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.leading, horizontalSafeAreaInsets.leading)
        .padding(.trailing, horizontalSafeAreaInsets.trailing)
        .padding(.bottom, 20)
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

    @ViewBuilder
    private func artworkView(for item: BaseItemDto, isActive: Bool) -> some View {
        ZStack {
            placeholderLayer

            if let url = cardArtworkURL(for: item) {
                HeroArtworkView(url: url, isActive: isActive)
                    .id(item.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func cardArtworkURL(for item: BaseItemDto) -> URL? {
        item.heroBackdropURL(
            client: serverViewModel.client,
            maxWidth: 2560,
            quality: 95
        ) ?? item.thumbnailURL(
            client: serverViewModel.client,
            parameters: .thumbnail(maxWidth: 1600, quality: 95)
        ) ?? item.posterURL(
            client: serverViewModel.client,
            parameters: .poster(maxWidth: 1200, quality: 95)
        )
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

    // MARK: - Overlay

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

    @ViewBuilder
    private func actionButtons(for item: BaseItemDto, isWide: Bool) -> some View {
        let isFav = isFavorite(for: item)

        if isWide {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        playItem(item)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text("Play")
                        }
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.main)
                        .frame(width: 140, height: 44)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.mainOpp.opacity(0.92)).interactive(), in: Capsule())
                    .disabled(playbackManager.isPreparing)
                    .opacity(playbackManager.isPreparing ? 0.65 : 1)
                    .accessibilityLabel("Play \(item.name ?? "item")")

                    HeroFavoriteButton(
                        isFavorite: isFav,
                        isWide: true,
                        itemName: item.name ?? "item"
                    ) {
                        toggleFavorite(for: item)
                    }
                }
            }
        } else {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        playItem(item)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text("Play")
                        }
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.white.opacity(0.95)).interactive(), in: Capsule())
                    .disabled(playbackManager.isPreparing)
                    .opacity(playbackManager.isPreparing ? 0.65 : 1)
                    .accessibilityLabel("Play \(item.name ?? "item")")

                    HeroFavoriteButton(
                        isFavorite: isFav,
                        isWide: false,
                        itemName: item.name ?? "item"
                    ) {
                        toggleFavorite(for: item)
                    }
                }
            }
            .padding(.horizontal, 40)
        }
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
            .foregroundStyle(isLeading ? Color.mainOpp : .white)
            .frame(maxWidth: .infinity, alignment: isLeading ? .leading : .center)
    }

    // MARK: - Actions & Navigation

    private func advanceSlide() {
        guard itemIDs.count > 1 else { return }
        let isWrappingForward = activeIndex == itemIDs.count - 1
        let next = (activeIndex + 1) % itemIDs.count
        isAutoAdvancing = true
        wrapRecenterTask?.cancel()

        if isWideLayout {
            withAnimation(.easeInOut(duration: 0.6)) {
                activeIndex = next
            }
            jumpScrolledSlot(to: canonicalSlot(forItemIndex: next))
        } else if isWrappingForward {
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
        wrapRecenterTask?.cancel()
        interactionToken = UUID()
        if isWideLayout {
            withAnimation(.easeInOut(duration: 0.5)) {
                activeIndex = target
            }
            jumpScrolledSlot(to: canonicalSlot(forItemIndex: target))
        } else {
            activeIndex = target
            withAnimation(.snappy(duration: 0.35)) {
                scrolledIndex = canonicalSlot(forItemIndex: target)
            }
        }
        notifyActiveItem()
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

// MARK: - Favorite Button

private struct HeroFavoriteButton: View {
    let isFavorite: Bool
    let isWide: Bool
    let itemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFavorite ? "checkmark" : "plus")
                .font(.system(size: isWide ? 16 : 17, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .animation(.snappy(duration: 0.25), value: isFavorite)
                .foregroundStyle(isWide ? Color.mainOpp : .white)
                .frame(width: isWide ? 44 : 48, height: isWide ? 44 : 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(HeroFavoriteGlassModifier(isWide: isWide))
        .accessibilityLabel(isFavorite ? "Remove \(itemName) from favorites" : "Add \(itemName) to favorites")
    }
}

private struct HeroFavoriteGlassModifier: ViewModifier {
    let isWide: Bool

    func body(content: Content) -> some View {
        if isWide {
            content
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .glassEffect(.clear.interactive(), in: Circle())
                .environment(\.colorScheme, .dark)
        }
    }
}

// MARK: - Press Style

private struct HeroCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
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

    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?
    @State private var focalCenter: CGPoint
    @State private var imageOpacity: Double

    init(url: URL, isActive: Bool) {
        self.url = url
        self.isActive = isActive

        if let cachedImage = HeroArtworkLoader.memoryCachedImage(for: url),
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
            let rawDX = (0.5 - focalCenter.x) * renderedW
            let rawDY = (0.5 - focalCenter.y) * renderedH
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

        let image: UIImage?
        if let cached = HeroArtworkLoader.memoryCachedImage(for: url) {
            image = cached
        } else {
            image = await HeroArtworkLoader.fetchImage(for: url, highPriority: isActive)
        }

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

private enum HeroArtworkLoader {
    static func memoryCachedImage(for url: URL) -> UIImage? {
        guard let cacheKey = SDWebImageManager.shared.cacheKey(for: url) else { return nil }
        return SDImageCache.shared.imageFromMemoryCache(forKey: cacheKey)
    }

    static func fetchImage(for url: URL, highPriority: Bool = false) async -> UIImage? {
        if let cached = memoryCachedImage(for: url) {
            return cached
        }

        final class StateBox: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<UIImage?, Never>?
            private var operation: SDWebImageOperation?
            private var cancelled = false

            func prepare(continuation: CheckedContinuation<UIImage?, Never>) -> Bool {
                lock.lock()
                if cancelled {
                    lock.unlock()
                    continuation.resume(returning: nil)
                    return false
                }
                self.continuation = continuation
                lock.unlock()
                return true
            }

            func setOperation(_ operation: SDWebImageOperation?) {
                lock.lock()
                if cancelled {
                    let cont = continuation
                    continuation = nil
                    lock.unlock()
                    operation?.cancel()
                    cont?.resume(returning: nil)
                    return
                }
                if operation == nil {
                    let cont = continuation
                    continuation = nil
                    lock.unlock()
                    cont?.resume(returning: nil)
                    return
                }
                self.operation = operation
                lock.unlock()
            }

            func finish(with image: UIImage?) {
                lock.lock()
                let cont = continuation
                continuation = nil
                operation = nil
                lock.unlock()
                cont?.resume(returning: image)
            }

            @MainActor
            func cancel() {
                lock.lock()
                cancelled = true
                let op = operation
                let cont = continuation
                continuation = nil
                operation = nil
                lock.unlock()
                op?.cancel()
                cont?.resume(returning: nil)
            }
        }

        let box = StateBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard box.prepare(continuation: continuation) else { return }
                let options: SDWebImageOptions = highPriority
                    ? [.avoidAutoSetImage, .retryFailed, .highPriority]
                    : [.avoidAutoSetImage, .retryFailed]
                let op = SDWebImageManager.shared.loadImage(
                    with: url,
                    options: options,
                    context: nil,
                    progress: nil
                ) { image, _, _, _, finished, _ in
                    if finished {
                        box.finish(with: image)
                    }
                }
                box.setOperation(op)
            }
        } onCancel: {
            Task { @MainActor in
                box.cancel()
            }
        }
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
                if let faceCenter = focalCenter(from: faces.map(\.boundingBox.cgRect), maxSpreadWidth: 0.45) {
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
                if let salientCenter = focalCenter(from: salientRects, maxSpreadWidth: 0.60) {
                    return salientCenter
                }
            } catch {
                // On-device saliency model unavailable or failed; fall back to geometric center.
            }
        }

        return nil
    }

    private static func focalCenter(from rects: [CGRect], maxSpreadWidth: CGFloat) -> CGPoint? {
        let valid = rects.filter { $0.width * $0.height >= 0.002 }
        guard let largest = valid.max(by: { $0.width * $0.height < $1.width * $1.height }) else {
            return nil
        }

        let largestArea = largest.width * largest.height
        let significant = valid.filter { ($0.width * $0.height) >= largestArea * 0.25 }
        let union = significant.dropFirst().reduce(largest) { $0.union($1) }
        let target = union.width <= maxSpreadWidth ? union : largest

        let x = min(max(target.midX, 0), 1)
        let y = min(max(1.0 - target.midY, 0), 1)
        return CGPoint(x: x, y: y)
    }
}
