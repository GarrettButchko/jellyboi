//
//  Carousel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/29/26.
//

import SwiftUI
import UIKit
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI
import SDWebImage

// MARK: - Layout Constants

nonisolated enum CarouselLayout {
    static let restingGap: CGFloat = 16
    static let neighborScale: CGFloat = 0.95
    static let cardWidthRatio: CGFloat = 0.8
    static let cornerRadius: CGFloat = 16
    static let indicatorSpacing: CGFloat = 8
}

private let carouselAutoScrollInterval: TimeInterval = 6.0

// MARK: - Carousel

struct Carousel: View {
    let namespace: Namespace.ID
    let initialIndex: Int?
    let backdropURL: (BaseItemDto) -> URL?
    let onSelect: (String) -> Void
    var onSnap: ((Int, String) -> Void)? = nil

    @Environment(HomeTabViewModel.self) private var viewModel
    @Environment(ViewManager.self) private var viewManager: ViewManager?
    @Environment(\.scenePhase) private var scenePhase

    @State private var scrollPosition: ScrollPosition
    @State private var isScrolling = false
    @State private var isScrollVisible = true
    @State private var isViewVisible = true
    @State private var hasAppliedInitialScroll = false
    @State private var interactionResetToken = UUID()
    @State private var activeContextMenuSlots: Set<Int> = []

    private var isEffectivelyActive: Bool {
        isScrollVisible && isViewVisible && (viewManager?.selectedTab ?? .home == .home) && scenePhase == .active
    }

    init(
        namespace: Namespace.ID,
        initialIndex: Int? = nil,
        backdropURL: @escaping (BaseItemDto) -> URL?,
        onSelect: @escaping (String) -> Void,
        onSnap: ((Int, String) -> Void)? = nil
    ) {
        self.namespace = namespace
        self.initialIndex = initialIndex
        self.backdropURL = backdropURL
        self.onSelect = onSelect
        self.onSnap = onSnap
        _scrollPosition = State(
            initialValue: initialIndex.map { ScrollPosition(id: $0, anchor: .center) }
                ?? ScrollPosition(idType: Int.self)
        )
    }

    var body: some View {
        let itemIDs = viewModel.carouselItemIDs
        let count = itemIDs.count
        let loopStart = count > 1 ? count : 0
        let totalSlots = count > 1 ? count * 3 : count
        let initialTarget = initialIndex.flatMap { (0..<totalSlots).contains($0) ? $0 : nil } ?? loopStart
        let activeLoopedIndex = scrollPosition.viewID(type: Int.self) ?? initialTarget
        let displayedIndex = count > 0 ? ((activeLoopedIndex % count) + count) % count : 0

        #if DEBUG
        let hideIndicator = DebugSettings.shared.hideCarouselIndicator
        let disableTimerAnimation = DebugSettings.shared.disableCarouselTimerAnimation
        #else
        let hideIndicator = false
        let disableTimerAnimation = false
        #endif

        VStack(spacing: CarouselLayout.indicatorSpacing) {
            GeometryReader { geometry in
                if geometry.size.width > 0 {
                    let cardWidth = geometry.size.width * CarouselLayout.cardWidthRatio
                    let cardHeight = cardWidth / MediaAspectRatio.thumbnail

                    ScrollView(.horizontal) {
                        HStack(spacing: CarouselLayout.restingGap) {
                            ForEach(0..<totalSlots, id: \.self) { loopedIndex in
                                let itemID = itemIDs[((loopedIndex % count) + count) % count]
                                let shouldLoad = count <= 10 || abs(loopedIndex - activeLoopedIndex) <= 3

                                cardSlot(
                                    itemID: itemID,
                                    width: cardWidth,
                                    height: cardHeight,
                                    shouldLoad: shouldLoad,
                                    isActive: loopedIndex == activeLoopedIndex,
                                    onTap: {
                                        if activeLoopedIndex == loopedIndex {
                                            onSelect(itemID)
                                        } else {
                                            interactionResetToken = UUID()
                                            scroll(to: loopedIndex, animated: true, duration: 0.35)
                                        }
                                    },
                                    onContextMenuChange: { isPresented in
                                        if isPresented { activeContextMenuSlots.insert(loopedIndex) }
                                        else { activeContextMenuSlots.remove(loopedIndex) }
                                    }
                                )
                                .frame(width: cardWidth, height: cardHeight)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    let progress = min(max(abs(phase.value), 0), 1)
                                    return content.scaleEffect(1.0 - progress * (1.0 - CarouselLayout.neighborScale))
                                }
                                .id(loopedIndex)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, (geometry.size.width - cardWidth) / 2, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition($scrollPosition, anchor: .center)
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .frame(height: cardHeight)
                    .onAppear {
                        if !hasAppliedInitialScroll {
                            scroll(to: initialTarget, animated: false)
                        }
                    }
                    .task {
                        await Task.yield()
                        guard !hasAppliedInitialScroll else { return }
                        hasAppliedInitialScroll = true
                        if !isScrolling {
                            scroll(to: initialTarget, animated: false)
                        }
                    }
                    .onScrollPhaseChange { oldPhase, newPhase in
                        isScrolling = newPhase.isScrolling
                        guard newPhase == .idle else { return }
                        if oldPhase.isScrolling { interactionResetToken = UUID() }
                        guard hasAppliedInitialScroll, count > 1 else { return }
                        let normalized = (activeLoopedIndex < count || activeLoopedIndex >= 2 * count)
                            ? count + displayedIndex
                            : activeLoopedIndex
                        if normalized != activeLoopedIndex {
                            scroll(to: normalized, animated: false)
                        }
                        viewModel.carouselSnappedIndex = normalized
                    }
                }
            }
            .aspectRatio(MediaAspectRatio.thumbnail / CarouselLayout.cardWidthRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)

            if !itemIDs.isEmpty {
                CarouselPageControl(
                    count: count,
                    currentPage: displayedIndex,
                    isPaused: !isEffectivelyActive || isScrolling || !activeContextMenuSlots.isEmpty,
                    disableTimerAnimation: disableTimerAnimation,
                    resetToken: interactionResetToken,
                    onAdvance: {
                        scroll(to: activeLoopedIndex + 1, animated: true, duration: 0.45)
                    },
                    onSelectPage: { page in
                        scroll(to: loopStart + page, animated: true, duration: 0.35)
                    }
                )
                .opacity(hideIndicator ? 0 : 1)
                .frame(height: hideIndicator ? 0 : nil)
                .allowsHitTesting(!hideIndicator)
            }
        }
        .onScrollVisibilityChange(threshold: 0.2) { isScrollVisible = $0 }
        .sensoryFeedback(.selection, trigger: displayedIndex)
        .onAppear {
            isViewVisible = true
            if hasAppliedInitialScroll, count > 0 {
                let target = viewModel.carouselSnappedIndex ?? initialTarget
                let validTarget = (0..<totalSlots).contains(target) ? target : initialTarget
                if scrollPosition.viewID(type: Int.self) != validTarget {
                    scroll(to: validTarget, animated: false)
                }
            }
            prefetchImages(for: itemIDs)
        }
        .onDisappear {
            isViewVisible = false
            activeContextMenuSlots.removeAll()
        }
        .onChange(of: activeLoopedIndex) { _, newIndex in
            if hasAppliedInitialScroll { viewModel.carouselSnappedIndex = newIndex }
        }
        .onChange(of: displayedIndex) { _, newIndex in
            if itemIDs.indices.contains(newIndex) { onSnap?(newIndex, itemIDs[newIndex]) }
        }
        .onChange(of: itemIDs) { oldIDs, newIDs in
            prefetchImages(for: newIDs)
            guard !newIDs.isEmpty else { return }
            let newCount = newIDs.count
            let newStart = newCount > 1 ? newCount : 0
            let newTotal = newCount > 1 ? newCount * 3 : newCount
            if oldIDs.count != newCount || !(0..<newTotal).contains(activeLoopedIndex) {
                viewModel.carouselSnappedIndex = newStart
                scroll(to: newStart, animated: false)
                interactionResetToken = UUID()
            }
        }
    }

    @ViewBuilder
    private func cardSlot(
        itemID: String,
        width: CGFloat,
        height: CGFloat,
        shouldLoad: Bool,
        isActive: Bool,
        onTap: @escaping () -> Void,
        onContextMenuChange: @escaping (Bool) -> Void
    ) -> some View {
        if let item = LibraryViewModel.shared.item(for: itemID) {
            let card = CarouselCard(
                item: item,
                url: shouldLoad ? backdropURL(item) : nil,
                width: width,
                height: height,
                shouldLoadContent: shouldLoad,
                onTap: onTap,
                onFallbackSelect: { onSelect(itemID) },
                onContextMenuChange: onContextMenuChange
            )
            if isActive {
                card.matchedTransitionSource(id: item.zoomTransitionID(isCarousel: true), in: namespace)
            } else {
                card
            }
        } else {
            RoundedRectangle(cornerRadius: CarouselLayout.cornerRadius, style: .continuous)
                .fill(Color.mainOpp.opacity(0.06))
                .frame(width: width, height: height)
        }
    }

    private func scroll(to id: Int, animated: Bool, duration: TimeInterval = 0.35) {
        if animated {
            withAnimation(.smooth(duration: duration)) {
                scrollPosition.scrollTo(id: id, anchor: .center)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                scrollPosition.scrollTo(id: id, anchor: .center)
            }
        }
    }

    private func prefetchImages(for ids: [String]) {
        let urls = ids.compactMap { LibraryViewModel.shared.item(for: $0).flatMap(backdropURL) }
        if !urls.isEmpty { SDWebImagePrefetcher.shared.prefetchURLs(urls) }
    }
}

// MARK: - Page Control

private struct CarouselPageControl: UIViewRepresentable {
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
        uiView.pageIndicatorTintColor = UIColor(Color.mainOpp.opacity(0.3))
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
            let progress = UIPageControlTimerProgress(preferredDuration: carouselAutoScrollInterval)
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

// MARK: - Carousel Card

private struct CarouselCard: View {
    let item: BaseItemDto
    let url: URL?
    let width: CGFloat
    let height: CGFloat
    let shouldLoadContent: Bool
    let onTap: () -> Void
    let onFallbackSelect: () -> Void
    let onContextMenuChange: (Bool) -> Void

    @Environment(ServerViewModel.self) private var serverViewModel: ServerViewModel?
    @Environment(PlaybackManager.self) private var playbackManager: PlaybackManager?

    @State private var isHovered = false
    @State private var isFavoriteOverride: Bool?

    private var isFavorite: Bool { isFavoriteOverride ?? item.isFavorite }

    private var cachedImage: UIImage? {
        url.flatMap { SDImageCache.shared.imageFromMemoryCache(forKey: SDWebImageManager.shared.cacheKey(for: $0)) }
    }

    var body: some View {
        let state = item.watchState
        let shape = RoundedRectangle(cornerRadius: CarouselLayout.cornerRadius, style: .continuous)

        Button(action: onTap) {
            cardContent(watchState: state).clipShape(shape)
        }
        .buttonStyle(.plain)
        .contentShape(.contextMenuPreview, shape)
        .contextMenu {
            PlaybackMenuContent(
                title: item.contextMenuTitle(),
                isInProgress: state.isWatching,
                isWatched: state.isWatched,
                isFavorite: isFavorite,
                onContinueWatching: { play(fromBeginning: false) },
                onStartFromBeginning: { play(fromBeginning: true) },
                onStart: { play(fromBeginning: false) },
                onResetProgress: { Task { _ = await serverViewModel?.resetProgress(for: item) } },
                onToggleFavorite: toggleFavorite
            )
        } preview: {
            cardContent(watchState: state)
                .onAppear { onContextMenuChange(true) }
                .onDisappear { onContextMenuChange(false) }
        }
        .onDisappear { onContextMenuChange(false) }
        .onChange(of: item.isFavorite) { _, _ in isFavoriteOverride = nil }
        .scaleEffect(isHovered ? 1.05 : 1.0)
        .brightness(isHovered ? 0.06 : 0)
        .animation(.easeInOut(duration: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private func cardContent(watchState: (isWatched: Bool, isWatching: Bool, watchProgress: Double?)) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: CarouselLayout.cornerRadius, style: .continuous)
                .fill(Color.sub)
                .overlay {
                    Image("Jellyboi")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 75, height: 75)
                        .foregroundStyle(Color.mainOpp.opacity(0.05))
                        .rotationEffect(.degrees(45))
                }

            if let cachedImage {
                Image(uiImage: cachedImage).resizable().scaledToFill()
            } else if shouldLoadContent, let url {
                WebImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
                .cancelOnDisappear(true)
            }

            if shouldLoadContent {
                VStack(alignment: .trailing, spacing: 6) {
                    if AppPreferences.shared.showProgressBar,
                       let progress = watchState.watchProgress,
                       !watchState.isWatched && watchState.isWatching && Int(progress * 100) > 0 {
                        ProgressBar(progress: progress, label: item.timeRemainingFormatted)
                    }
                    if let episodeNumber = item.formattedEpisodeNumber {
                        EpisodeBadge(text: episodeNumber)
                    }
                }
                .padding(10)
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }

    private func play(fromBeginning: Bool) {
        if item.type == .boxSet || item.type == .playlist {
            playbackManager?.playContainer(
                item: item,
                fromBeginning: fromBeginning,
                client: serverViewModel?.client,
                userID: serverViewModel?.currentUser?.id
            )
        } else if let type = item.type, [.movie, .episode, .series, .video, .trailer].contains(type) {
            playbackManager?.play(
                item: item,
                fromBeginning: fromBeginning,
                client: serverViewModel?.client,
                userID: serverViewModel?.currentUser?.id
            )
        } else {
            onFallbackSelect()
        }
    }

    private func toggleFavorite() {
        guard let serverViewModel, let itemID = item.id else { return }
        let previous = isFavorite
        isFavoriteOverride = !previous
        Task {
            if await serverViewModel.setFavorite(!previous, forItemID: itemID) == nil {
                isFavoriteOverride = previous
            }
        }
    }
}

extension Carousel {
    typealias Placeholder = CarouselSkeleton
}
