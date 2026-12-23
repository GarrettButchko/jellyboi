//
//  HeroCarousel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import UIKit
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI

// MARK: - Layout Constants

nonisolated enum HeroCarouselLayout {
    static let cardAspectRatio: CGFloat = 0.78
    static let cardCornerRadius: CGFloat = 22
    static let horizontalPadding: CGFloat = 16
    static let fallbackWidth: CGFloat = 420
    static let minCardHeight: CGFloat = 306
    static let maxCardHeight: CGFloat = 500
    static let heightFraction: CGFloat = 0.65
    static let wideCardMinWidth: CGFloat = 560
    static let wideCardMinHeight: CGFloat = 360
    /// Shifts the ambient blurred backdrop upward so it bleeds seamlessly behind the nav bar.
    static let backdropVerticalOffset: CGFloat = -400

    /// Seconds each slide stays on screen before advancing.
    static let autoAdvanceInterval: TimeInterval = 12

    // Balanced carousel spring & gesture tuning.
    static let dragSettleSpring = Spring(duration: 0.44, bounce: 0.19)
    static let programmaticSpring = Spring(duration: 0.49, bounce: 0.14)
    static let swipeVelocityProjection: CGFloat = 0.22
    static let swipeCommitFraction: CGFloat = 0.26
    static let maxInitialSpringVelocity: CGFloat = 2100
    static let edgeRubberBandCoefficient: CGFloat = 0.55

    static func portraitHeight(forContainerHeight containerHeight: CGFloat) -> CGFloat {
        min(max(containerHeight * heightFraction, min(minCardHeight, containerHeight * 0.75)), maxCardHeight)
    }

    /// Asymptotic iOS-style rubber-band resistance for non-looping drags.
    static func rubberBand(_ translation: CGFloat, dimension: CGFloat) -> CGFloat {
        guard dimension > 0 else { return translation * 0.25 }
        let absTranslation = abs(translation)
        let resisted = (1.0 - (1.0 / ((absTranslation * edgeRubberBandCoefficient / dimension) + 1.0))) * dimension
        return translation < 0 ? -resisted : resisted
    }
}

/// Isolated 120Hz `CADisplayLink` spring driver for the hero carousel track.
/// Drives a single `(slotProgress, springVelocity, springTarget)` state so rapid
/// back-to-back flicks cleanly replace velocity instead of additively stacking
/// overlapping SwiftUI `interpolatingSpring` animations.
@Observable
@MainActor
private final class CarouselMotionState {
    /// Continuous position in page units (`-slotProgress * pageWidth` points).
    var slotProgress: CGFloat

    @ObservationIgnored private(set) var currentSlot: Int
    @ObservationIgnored private var dragBaseProgress: CGFloat = 0
    @ObservationIgnored private(set) var currentPageWidth: CGFloat = 0

    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval?
    @ObservationIgnored private var activeSpring: Spring?
    @ObservationIgnored private var springTarget: Double = 0
    @ObservationIgnored private var springVelocity: Double = 0
    @ObservationIgnored private var onSettled: (() -> Void)?

    private final class DisplayLinkProxy: NSObject {
        weak var owner: CarouselMotionState?

        init(owner: CarouselMotionState) {
            self.owner = owner
        }

        @MainActor
        @objc func tick(_ link: CADisplayLink) {
            guard let owner else {
                link.invalidate()
                return
            }
            owner.stepSpring(link)
        }
    }

    init(displaySlot: Int) {
        self.currentSlot = displaySlot
        self.slotProgress = CGFloat(displaySlot)
    }

    func updatePageWidth(_ width: CGFloat) {
        if abs(currentPageWidth - width) > 0.5 {
            currentPageWidth = width
            if activeSpring != nil {
                let settled = onSettled
                stopSpring()
                slotProgress = CGFloat(currentSlot)
                settled?()
            }
        }
    }

    func beginDrag(recenter: (Int) -> Int?) {
        stopSpring()
        var live = slotProgress

        if let canonical = recenter(currentSlot) {
            let slotDelta = CGFloat(canonical - currentSlot)
            currentSlot = canonical
            live += slotDelta
        }
        slotProgress = live
        dragBaseProgress = live
    }

    func updateDrag(translation: CGFloat, pageWidth: CGFloat, isLooping: Bool) {
        guard pageWidth > 0 else { return }
        let rawProgress = dragBaseProgress - (translation / pageWidth)
        if isLooping {
            slotProgress = rawProgress
        } else {
            let rawPt = (CGFloat(currentSlot) - rawProgress) * pageWidth
            let resistedPt = HeroCarouselLayout.rubberBand(rawPt, dimension: pageWidth)
            slotProgress = CGFloat(currentSlot) - (resistedPt / pageWidth)
        }
    }

    func currentOffsetPoints(forPageWidth pageWidth: CGFloat) -> CGFloat {
        (CGFloat(currentSlot) - slotProgress) * pageWidth
    }

    func animate(
        toSlot targetSlot: Int,
        pageWidth: CGFloat,
        spring: Spring,
        velocity: CGFloat? = nil,
        onSettled: (() -> Void)? = nil
    ) {
        currentSlot = targetSlot
        activeSpring = spring
        springTarget = Double(targetSlot)
        self.onSettled = onSettled

        if let velocity {
            let clamped = min(
                max(velocity, -HeroCarouselLayout.maxInitialSpringVelocity),
                HeroCarouselLayout.maxInitialSpringVelocity
            )
            springVelocity = pageWidth > 0 ? Double(-clamped / pageWidth) : 0
        }

        lastTimestamp = nil
        startDisplayLinkIfNeeded()
    }

    func setSlotWithoutAnimation(_ slot: Int) {
        stopSpring()
        currentSlot = slot
        dragBaseProgress = CGFloat(slot)
        slotProgress = CGFloat(slot)
    }

    func cancelAndReset() {
        setSlotWithoutAnimation(currentSlot)
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        let proxy = DisplayLinkProxy(owner: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopSpring() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        activeSpring = nil
        springVelocity = 0
        onSettled = nil
    }

    private func stepSpring(_ link: CADisplayLink) {
        guard let spring = activeSpring else {
            stopSpring()
            return
        }

        let now = link.timestamp
        let dt: TimeInterval
        if let lastTimestamp {
            dt = min(max(now - lastTimestamp, 1.0 / 240.0), 1.0 / 30.0)
        } else {
            dt = 1.0 / 120.0
        }
        lastTimestamp = now

        var value = Double(slotProgress)
        var velocity = springVelocity
        spring.update(value: &value, velocity: &velocity, target: springTarget, deltaTime: dt)

        if abs(value - springTarget) < 0.0008 && abs(velocity) < 0.005 {
            let finalTarget = CGFloat(springTarget)
            let settled = onSettled
            stopSpring()
            slotProgress = finalTarget
            settled?()
        } else {
            slotProgress = CGFloat(value)
            springVelocity = velocity
        }
    }
}

/// Leaf wrapper that isolates per-frame offset reads away from `HeroCarousel` and its cards.
private struct CarouselMotionTrack<Content: View>: View {
    let motion: CarouselMotionState
    let pageWidth: CGFloat
    let content: Content

    var body: some View {
        content
            .offset(x: -motion.slotProgress * pageWidth)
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
        let width = max(proposal.width ?? HeroCarouselLayout.fallbackWidth, 200)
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
struct HeroCarousel: View {
    let itemIDs: [String]
    let initialIndex: Int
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
    @Environment(\.presentMediaOrganizationSheet) private var presentOrganizationSheet

    @State private var activeIndex: Int
    @State private var loadedArtworkItemIDs: Set<String> = []
    @State private var motion: CarouselMotionState
    @State private var loadedItemIDs: [String] = []
    @State private var favoriteOverrides: [String: Bool] = [:]
    @State private var inFlightFavoriteIDs: Set<String> = []
    @State private var interactionToken = UUID()
    @State private var isVisible = true
    @State private var isUserScrolling = false
    @State private var openActionsMenuCount = 0
    @State private var isWideCard = false

    init(
        itemIDs: [String],
        initialIndex: Int,
        containerHeight: CGFloat = 0,
        isPageActive: Bool,
        onOpenDetail: @escaping (String) -> Void,
        onActiveItemChange: @escaping (Int, String) -> Void
    ) {
        self.itemIDs = itemIDs
        self.initialIndex = initialIndex
        self.containerHeight = containerHeight
        self.isPageActive = isPageActive
        self.onOpenDetail = onOpenDetail
        self.onActiveItemChange = onActiveItemChange
        let clamped = itemIDs.isEmpty ? 0 : min(max(0, initialIndex), itemIDs.count - 1)
        let padding = itemIDs.count > 1 ? 2 : 0
        _activeIndex = State(initialValue: clamped)
        _motion = State(initialValue: CarouselMotionState(displaySlot: clamped + padding))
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
        isVisible
            && isPageActive
            && selectedTab == .home
            && scenePhase == .active
            && !isUserScrolling
            && openActionsMenuCount == 0
    }

    private var showsPageControl: Bool {
        itemIDs.count > 1 && !hideIndicator
    }

    private var hideIndicator: Bool {
        #if DEBUG
        return debugSettings.hideHeroCarouselIndicator
        #else
        return false
        #endif
    }

    private var disableTimerAnimation: Bool {
        #if DEBUG
        return debugSettings.disableHeroCarouselTimer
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
            : HeroCarouselLayout.maxCardHeight / HeroCarouselLayout.heightFraction
        return HeroCarouselLayout.portraitHeight(forContainerHeight: referenceHeight)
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
            .offset(y: HeroCarouselLayout.backdropVerticalOffset)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .sensoryFeedback(.selection, trigger: activeIndex)
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
            isUserScrolling = false
            openActionsMenuCount = 0
            motion.cancelAndReset()
        }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onChange(of: currentItem?.isFavorite) { _, _ in
            reconcileFavoriteOverrides()
        }
        .onChange(of: libraryViewModel.favoritesCount) { _, _ in
            reconcileFavoriteOverrides()
        }
        .task(id: itemIDs) {
            guard !itemIDs.isEmpty else { return }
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
            setDisplaySlotWithoutAnimation(canonicalSlot(forItemIndex: targetIndex))
            interactionToken = UUID()
            notifyActiveItem()
        }
    }

    // MARK: - Portrait Card

    private var activeItemID: String? {
        itemIDs.indices.contains(activeIndex) ? itemIDs[activeIndex] : nil
    }

    private var isActiveCardReady: Bool {
        guard let activeItemID else { return false }
        if loadedArtworkItemIDs.contains(activeItemID) { return true }
        guard let item = libraryViewModel.item(for: activeItemID) else { return false }
        return cardArtworkURL(for: item) == nil
    }

    private func shouldLoadArtwork(for slot: HeroLoopSlot) -> Bool {
        let count = itemIDs.count
        guard count > 0 else { return false }
        let canonical = canonicalSlot(forItemIndex: activeIndex)
        if slot.id == canonical {
            return true
        }
        guard isActiveCardReady else {
            return false
        }
        if count <= 3 { return true }
        return abs(slot.id - canonical) <= 1
    }

    private func handleArtworkLoadFinished(for itemID: String) {
        let inserted = loadedArtworkItemIDs.insert(itemID).inserted
        if inserted, itemID == activeItemID {
            onActiveItemChange(activeIndex, itemID)
        }
    }

    private func heroCard(for item: BaseItemDto, isActive: Bool, shouldLoad: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: HeroCarouselLayout.cardCornerRadius, style: .continuous)

        return ZStack(alignment: isWideCard ? .bottomLeading : .bottom) {
            Button {
                guard let itemID = item.id else { return }
                onOpenDetail(itemID)
            } label: {
                ZStack(alignment: .bottom) {
                    artworkView(
                        for: item,
                        isActive: isActive,
                        shouldLoad: shouldLoad,
                        focalAnchor: isWideCard ? CGPoint(x: 0.70, y: 0.50) : CGPoint(x: 0.50, y: 0.70)
                    )
                    bottomScrim(isWide: isWideCard)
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
    }

    private var portraitScrollCarousel: some View {
        GeometryReader { proxy in
            let pageWidth = max(proxy.size.width, 1)
            let wideCard = proxy.size.width >= HeroCarouselLayout.wideCardMinWidth
                && proxy.size.height >= HeroCarouselLayout.wideCardMinHeight

            ZStack(alignment: .leading) {
                CarouselMotionTrack(
                    motion: motion,
                    pageWidth: pageWidth,
                    content: HStack(spacing: 0) {
                        ForEach(loopedSlots) { slot in
                            AspectCappedCardLayout(
                                aspectRatio: HeroCarouselLayout.cardAspectRatio
                            ) {
                                if let item = libraryViewModel.item(for: slot.itemID) {
                                    heroCard(
                                        for: item,
                                        isActive: slot.itemIndex == activeIndex,
                                        shouldLoad: shouldLoadArtwork(for: slot)
                                    )
                                } else {
                                    HeroArtworkPlaceholder(iconSize: 90)
                                        .clipShape(
                                            RoundedRectangle(
                                                cornerRadius: HeroCarouselLayout.cardCornerRadius,
                                                style: .continuous
                                            )
                                        )
                                }
                            }
                            .padding(.horizontal, HeroCarouselLayout.horizontalPadding)
                            .frame(width: pageWidth, height: proxy.size.height)
                        }
                    }
                    .frame(width: pageWidth, height: proxy.size.height, alignment: .leading)
                )

                HorizontalSwipeGestureView(
                    isEnabled: isPageActive && !itemIDs.isEmpty,
                    onBegin: { beginCarouselDrag() },
                    onChanged: { translation in
                        motion.updateDrag(
                            translation: translation,
                            pageWidth: pageWidth,
                            isLooping: itemIDs.count > 1
                        )
                    },
                    onEnded: { translation, velocity in
                        endCarouselDrag(
                            translation: translation,
                            velocity: velocity,
                            pageWidth: pageWidth
                        )
                    }
                )
                .frame(width: pageWidth, height: proxy.size.height)
                .allowsHitTesting(false)
            }
            .onChange(of: pageWidth, initial: true) { _, newWidth in
                motion.updatePageWidth(newWidth)
            }
            .onChange(of: wideCard, initial: true) { _, newValue in
                if isWideCard != newValue {
                    isWideCard = newValue
                }
            }
        }
    }

    @ViewBuilder
    private func artworkView(
        for item: BaseItemDto,
        isActive: Bool,
        shouldLoad: Bool,
        focalAnchor: CGPoint
    ) -> some View {
        ZStack {
            HeroArtworkPlaceholder(iconSize: 90)

            if let url = cardArtworkURL(for: item) {
                HeroArtworkView(
                    url: url,
                    isActive: isActive,
                    shouldLoad: shouldLoad,
                    focalAnchor: focalAnchor,
                    artworkCache: dependencies.artworkCache,
                    onLoadFinished: {
                        if let itemID = item.id {
                            handleArtworkLoadFinished(for: itemID)
                        }
                    }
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

    private func bottomScrim(isWide: Bool) -> some View {
        let midOpacity = isWide ? 0.22 : 0.36
        let bottomOpacity = isWide ? 0.56 : 0.84

        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0.35),
                .init(color: .black.opacity(midOpacity), location: 0.69),
                .init(color: .black.opacity(bottomOpacity), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var leadingScrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.44), location: 0.0),
                .init(color: .black.opacity(0.22), location: 0.34),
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
                .frame(maxWidth: 320)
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
        let genres = (item.genres ?? []).prefix(genreLimit)
        if !genres.isEmpty {
            parts.append(genres.joined(separator: ", "))
        }
        return parts.joined(separator: " • ")
    }

    private func cardOverlay(for item: BaseItemDto) -> some View {
        let genres = Array((item.genres ?? []).prefix(3))

        return VStack(spacing: 12) {
            VStack(spacing: 8) {
                titleView(for: item, maxWidth: 280, alignment: .center)

                if !genres.isEmpty {
                    Text(genres.joined(separator: ", "))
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
        let isOnline = serverViewModel.isOnline
        let canOrganize = serverViewModel.canOrganize(item)
        let playState = heroPlayState(for: item)

        return HeroPlayButtonRow(
            itemName: item.name ?? "item",
            isWide: isWide,
            isPreparing: playbackManager.isPreparing,
            playbackProgress: playState.progress,
            floatingEpisodeLabel: playState.episodeLabel,
            reservesBadgeSpace: false,
            action: {
                playItem(item)
            },
            trailing: {
                HeroActionsButton(
                    isFavorite: isOnline ? isFav : nil,
                    itemName: item.name ?? "item",
                    onToggleFavorite: isOnline ? { toggleFavorite(for: item) } : nil,
                    onAddToCollection: canOrganize ? { presentOrganizationSheet(.collection(item)) } : nil,
                    onAddToPlaylist: canOrganize ? { presentOrganizationSheet(.playlist(item)) } : nil,
                    onMenuPresentedChange: { isPresented in
                        if isPresented {
                            openActionsMenuCount += 1
                        } else {
                            openActionsMenuCount = max(0, openActionsMenuCount - 1)
                        }
                    }
                )
            }
        )
        .environment(\.colorScheme, .dark)
    }

    /// Prefers the item's transparent title logo from Jellyfin metadata, falling back to its name.
    private func titleView(
        for item: BaseItemDto,
        maxWidth: CGFloat,
        alignment: HorizontalAlignment
    ) -> some View {
        let isLeading = alignment == .leading
        return HeroTitleView(
            title: item.name ?? "",
            logoURL: item.heroLogoURL(client: serverViewModel.client),
            maxLogoWidth: maxWidth,
            maxLogoHeight: isLeading ? 76 : 68,
            alignment: alignment,
            fallbackFont: .system(isLeading ? .title : .title2, design: .rounded, weight: .bold)
        )
    }

    // MARK: - Actions & Navigation

    private func beginCarouselDrag() {
        motion.beginDrag { slot in
            canonicalSlotIfSentinel(slot)
        }
        isUserScrolling = true
        interactionToken = UUID()
    }

    private func endCarouselDrag(translation: CGFloat, velocity: CGFloat, pageWidth: CGFloat) {
        isUserScrolling = false
        let isLooping = itemIDs.count > 1 && !loopedSlots.isEmpty
        motion.updateDrag(translation: translation, pageWidth: pageWidth, isLooping: isLooping)

        guard isLooping else {
            motion.animate(
                toSlot: motion.currentSlot,
                pageWidth: pageWidth,
                spring: HeroCarouselLayout.dragSettleSpring,
                velocity: velocity * 0.35
            )
            return
        }

        let currentOffset = motion.currentOffsetPoints(forPageWidth: pageWidth)
        let projected = currentOffset + velocity * HeroCarouselLayout.swipeVelocityProjection
        let threshold = pageWidth * HeroCarouselLayout.swipeCommitFraction
        let step: Int
        if projected < -threshold {
            step = 1
        } else if projected > threshold {
            step = -1
        } else {
            step = 0
        }

        let targetSlot = min(max(motion.currentSlot + step, 0), loopedSlots.count - 1)
        let targetIndex = loopedSlots[targetSlot].itemIndex
        let didChangeItem = targetIndex != activeIndex

        activeIndex = targetIndex
        interactionToken = UUID()
        if didChangeItem {
            notifyActiveItem()
        }

        let needsRecenter = loopedSlots[targetSlot].isSentinel
        motion.animate(
            toSlot: targetSlot,
            pageWidth: pageWidth,
            spring: HeroCarouselLayout.dragSettleSpring,
            velocity: velocity,
            onSettled: needsRecenter ? { recenterSentinelSlotIfNeeded() } : nil
        )
    }

    private func advanceSlide() {
        guard itemIDs.count > 1 else { return }
        let isWrappingForward = activeIndex == itemIDs.count - 1
        let next = (activeIndex + 1) % itemIDs.count
        let targetSlot = isWrappingForward
            ? canonicalSlot(forItemIndex: itemIDs.count - 1) + 1
            : canonicalSlot(forItemIndex: next)
        move(
            toItemIndex: next,
            targetSlot: targetSlot,
            onSettled: isWrappingForward ? { recenterSentinelSlotIfNeeded() } : nil
        )
    }

    private func selectSlide(at target: Int) {
        guard itemIDs.indices.contains(target), target != activeIndex else { return }
        interactionToken = UUID()
        move(toItemIndex: target, targetSlot: canonicalSlot(forItemIndex: target))
    }

    private func move(toItemIndex itemIndex: Int, targetSlot: Int, onSettled: (() -> Void)? = nil) {
        activeIndex = itemIndex
        if motion.currentPageWidth > 0 {
            motion.animate(
                toSlot: targetSlot,
                pageWidth: motion.currentPageWidth,
                spring: HeroCarouselLayout.programmaticSpring,
                onSettled: onSettled
            )
        } else {
            setDisplaySlotWithoutAnimation(canonicalSlot(forItemIndex: itemIndex))
        }
        notifyActiveItem()
    }

    private func setDisplaySlotWithoutAnimation(_ slot: Int) {
        motion.setSlotWithoutAnimation(slot)
    }

    private func canonicalSlotIfSentinel(_ slot: Int) -> Int? {
        guard itemIDs.count > 1,
              loopedSlots.indices.contains(slot),
              loopedSlots[slot].isSentinel else { return nil }
        return canonicalSlot(forItemIndex: loopedSlots[slot].itemIndex)
    }

    private func recenterSentinelSlotIfNeeded() {
        guard let canonical = canonicalSlotIfSentinel(motion.currentSlot) else { return }
        setDisplaySlotWithoutAnimation(canonical)
    }

    private func notifyActiveItem() {
        viewModel.heroCarouselIndex = activeIndex
        guard let activeItemID, isActiveCardReady else { return }
        onActiveItemChange(activeIndex, activeItemID)
    }

    private func resumeEpisode(forSeriesID seriesID: String) -> BaseItemDto? {
        libraryViewModel.resumeShowIDs
            .compactMap { libraryViewModel.item(for: $0) }
            .first { $0.seriesID == seriesID }
    }

    private func nextEpisode(forSeriesID seriesID: String) -> BaseItemDto? {
        if let resume = resumeEpisode(forSeriesID: seriesID) {
            return resume
        }
        let sortedEpisodes = libraryViewModel
            .episodes(forSeriesID: seriesID)
            .sortedBySeasonAndEpisode()
        return sortedEpisodes
            .nextPlayableID(fromBeginning: false)
            .flatMap { libraryViewModel.item(for: $0) }
    }

    private func resolvedSeriesTargetEpisode(for seriesID: String) -> (episode: BaseItemDto?, queue: [String]) {
        let sortedEpisodes = libraryViewModel
            .episodes(forSeriesID: seriesID)
            .sortedBySeasonAndEpisode()
        let episode = resumeEpisode(forSeriesID: seriesID)
            ?? sortedEpisodes.nextPlayableID(fromBeginning: false).flatMap { libraryViewModel.item(for: $0) }
        return (episode, sortedEpisodes.compactMap(\.id))
    }

    private func heroPlayState(for item: BaseItemDto) -> (episodeLabel: String?, progress: ItemPlaybackProgress?) {
        let targetItem: BaseItemDto?
        let episodeLabel: String?
        if item.type == .series, let seriesID = item.id {
            let episode = nextEpisode(forSeriesID: seriesID)
            targetItem = episode
            episodeLabel = episode?.formattedEpisodeNumber
        } else {
            targetItem = item
            episodeLabel = nil
        }

        return (episodeLabel, targetItem?.playbackProgressSummary)
    }

    private func playItem(_ item: BaseItemDto) {
        if item.type == .series, let seriesID = item.id {
            let resolved = resolvedSeriesTargetEpisode(for: seriesID)

            if let episode = resolved.episode,
               let episodeID = episode.id {
                if playbackManager.client == nil {
                    playbackManager.client = serverViewModel.client
                    playbackManager.userID = serverViewModel.currentUser?.id
                }
                playbackManager.play(
                    itemID: episodeID,
                    fromBeginning: false,
                    queue: resolved.queue.isEmpty ? nil : resolved.queue,
                    queueIndex: resolved.queue.firstIndex(of: episodeID)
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

// MARK: - Horizontal Swipe Gesture

private struct HorizontalSwipeGestureView: UIViewRepresentable {
    let isEnabled: Bool
    let onBegin: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onBegin: onBegin, onChanged: onChanged, onEnded: onEnded)
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.onMoveToWindow = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.attach(for: view)
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        let coordinator = context.coordinator
        coordinator.isEnabled = isEnabled
        coordinator.onBegin = onBegin
        coordinator.onChanged = onChanged
        coordinator.onEnded = onEnded
        coordinator.attach(for: uiView)
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ProbeView: UIView {
        var onMoveToWindow: (() -> Void)?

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
            if window != nil {
                onMoveToWindow?()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled = true {
            didSet {
                panRecognizer?.isEnabled = isEnabled
            }
        }
        var onBegin: () -> Void
        var onChanged: (CGFloat) -> Void
        var onEnded: (CGFloat, CGFloat) -> Void

        private weak var probeView: ProbeView?
        private weak var hostView: UIView?
        private weak var enclosingScrollView: UIScrollView?
        private var panRecognizer: UIPanGestureRecognizer?

        init(
            onBegin: @escaping () -> Void,
            onChanged: @escaping (CGFloat) -> Void,
            onEnded: @escaping (CGFloat, CGFloat) -> Void
        ) {
            self.onBegin = onBegin
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        func attach(for probeView: ProbeView) {
            self.probeView = probeView
            guard probeView.window != nil else { return }
            let scrollView = probeView.enclosingScrollView
            guard let targetHost = scrollView ?? probeView.superview else { return }
            if hostView === targetHost, let panRecognizer {
                self.enclosingScrollView = scrollView
                panRecognizer.isEnabled = isEnabled
                return
            }

            detach()
            self.probeView = probeView
            self.enclosingScrollView = scrollView
            self.hostView = targetHost

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = true
            pan.delaysTouchesBegan = false
            pan.isEnabled = isEnabled
            pan.delegate = self
            targetHost.addGestureRecognizer(pan)
            self.panRecognizer = pan
        }

        func detach() {
            if let pan = panRecognizer {
                pan.view?.removeGestureRecognizer(pan)
            }
            panRecognizer = nil
            hostView = nil
            enclosingScrollView = nil
        }

        @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let referenceView = probeView ?? pan.view else { return }
            let translation = pan.translation(in: referenceView).x
            let velocity = pan.velocity(in: referenceView).x

            switch pan.state {
            case .began:
                // Reset pan hysteresis offset so the card tracks 1:1 from 0pt without jumping.
                pan.setTranslation(.zero, in: referenceView)
                onBegin()
            case .changed:
                onChanged(translation)
            case .ended, .cancelled, .failed:
                onEnded(translation, velocity)
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isEnabled,
                  let probeView,
                  probeView.window != nil,
                  probeView.bounds.width > 0,
                  probeView.bounds.height > 0 else { return false }
            let location = touch.location(in: probeView)
            return probeView.bounds.contains(location)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let probeView else { return false }
            let velocity = pan.velocity(in: probeView)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer === enclosingScrollView?.panGestureRecognizer
        }
    }
}

// MARK: - Actions Menu Button

private struct HeroActionsButton: UIViewRepresentable {
    let isFavorite: Bool?
    let itemName: String
    let onToggleFavorite: (() -> Void)?
    let onAddToCollection: (() -> Void)?
    let onAddToPlaylist: (() -> Void)?
    let onMenuPresentedChange: (Bool) -> Void

    private var buttonSize: CGFloat { HeroPlayButtonMetrics.height }

    private var hasAnyAction: Bool {
        onAddToCollection != nil
            || onAddToPlaylist != nil
            || (isFavorite != nil && onToggleFavorite != nil)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> HeroActionsUIButton {
        let button = HeroActionsUIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        button.overrideUserInterfaceStyle = .dark
        updateButtonAppearance(button, isEnabled: hasAnyAction)
        updateUIView(button, context: context)
        return button
    }

    func updateUIView(_ uiView: HeroActionsUIButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.isFavorite = isFavorite
        coordinator.onToggleFavorite = onToggleFavorite
        coordinator.onAddToCollection = onAddToCollection
        coordinator.onAddToPlaylist = onAddToPlaylist
        coordinator.onMenuPresentedChange = onMenuPresentedChange

        uiView.onMenuPresentedChange = { [weak coordinator] isPresented in
            guard let coordinator else { return }
            coordinator.isMenuPresented = isPresented
            coordinator.onMenuPresentedChange?(isPresented)
            if !isPresented, coordinator.pendingMenuRefresh {
                coordinator.pendingMenuRefresh = false
                uiView.menu = coordinator.makeMenu()
            }
        }

        let signature = MenuSignature(
            isFavorite: isFavorite,
            hasCollection: onAddToCollection != nil,
            hasPlaylist: onAddToPlaylist != nil,
            hasFavorite: isFavorite != nil && onToggleFavorite != nil
        )
        if coordinator.lastMenuSignature != signature {
            coordinator.lastMenuSignature = signature
            if coordinator.isMenuPresented {
                coordinator.pendingMenuRefresh = true
            } else {
                uiView.menu = coordinator.makeMenu()
            }
        }

        let enabled = hasAnyAction
        if uiView.isEnabled != enabled {
            uiView.isEnabled = enabled
            updateButtonAppearance(uiView, isEnabled: enabled)
        }
        uiView.accessibilityLabel = "Add \(itemName) to favorites, collection, or playlist"
    }

    static func dismantleUIView(_ uiView: HeroActionsUIButton, coordinator: Coordinator) {
        uiView.reportMenuPresented(false)
        uiView.onMenuPresentedChange = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HeroActionsUIButton, context: Context) -> CGSize? {
        CGSize(width: buttonSize, height: buttonSize)
    }

    private func updateButtonAppearance(_ button: HeroActionsUIButton, isEnabled: Bool) {
        var configuration = UIButton.Configuration.glass()
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        configuration.baseForegroundColor = UIColor.white.withAlphaComponent(isEnabled ? 1.0 : 0.35)
        configuration.image = UIImage(
            systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: 15,
                weight: .semibold
            )
        )
        button.configuration = configuration
    }

    struct MenuSignature: Equatable {
        let isFavorite: Bool?
        let hasCollection: Bool
        let hasPlaylist: Bool
        let hasFavorite: Bool
    }

    @MainActor
    final class Coordinator {
        var isFavorite: Bool?
        var onToggleFavorite: (() -> Void)?
        var onAddToCollection: (() -> Void)?
        var onAddToPlaylist: (() -> Void)?
        var onMenuPresentedChange: ((Bool) -> Void)?
        var lastMenuSignature: MenuSignature?
        var isMenuPresented = false
        var pendingMenuRefresh = false

        func makeMenu() -> UIMenu? {
            var actions: [UIAction] = []

            if onAddToCollection != nil {
                let descriptor = MediaActionDescriptor.addToCollection
                actions.append(
                    UIAction(
                        title: descriptor.title,
                        image: UIImage(systemName: descriptor.systemImage)
                    ) { [weak self] _ in
                        self?.onAddToCollection?()
                    }
                )
            }

            if onAddToPlaylist != nil {
                let descriptor = MediaActionDescriptor.addToPlaylist
                actions.append(
                    UIAction(
                        title: descriptor.title,
                        image: UIImage(systemName: descriptor.systemImage)
                    ) { [weak self] _ in
                        self?.onAddToPlaylist?()
                    }
                )
            }

            if let isFavorite, onToggleFavorite != nil {
                let descriptor = MediaActionDescriptor.favorite(isFavorite: isFavorite)
                actions.append(
                    UIAction(
                        title: descriptor.title,
                        image: UIImage(systemName: descriptor.systemImage)
                    ) { [weak self] _ in
                        self?.onToggleFavorite?()
                    }
                )
            }

            guard !actions.isEmpty else { return nil }
            return UIMenu(children: actions)
        }
    }
}

@MainActor
private final class HeroActionsUIButton: UIButton {
    var onMenuPresentedChange: ((Bool) -> Void)?
    private var isReportingMenuPresented = false
    private var presentationGeneration = 0

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        presentationGeneration += 1
        reportMenuPresented(true)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        let expectedGeneration = presentationGeneration
        if let animator {
            animator.addCompletion { [weak self] in
                guard let self, self.presentationGeneration == expectedGeneration else { return }
                self.reportMenuPresented(false)
            }
        } else {
            reportMenuPresented(false)
        }
    }

    func reportMenuPresented(_ isPresented: Bool) {
        guard isReportingMenuPresented != isPresented else { return }
        isReportingMenuPresented = isPresented
        onMenuPresentedChange?(isPresented)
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
            let progress = UIPageControlTimerProgress(preferredDuration: HeroCarouselLayout.autoAdvanceInterval)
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

