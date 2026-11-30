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
        let displayedItemIndex = count > 0 ? ((activeLoopedIndex % count) + count) % count : 0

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
                    let sideInset = (geometry.size.width - cardWidth) / 2

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing: CarouselLayout.restingGap) {
                                ForEach(0..<totalSlots, id: \.self) { loopedIndex in
                                    let itemIndex = ((loopedIndex % count) + count) % count
                                    let itemID = itemIDs[itemIndex]
                                    let shouldLoadContent = count <= 10 || abs(loopedIndex - activeLoopedIndex) <= 3

                                    Button {
                                        if activeLoopedIndex == loopedIndex {
                                            onSelect(itemID)
                                        } else {
                                            interactionResetToken = UUID()
                                            withAnimation(.smooth(duration: 0.35)) {
                                                scrollPosition.scrollTo(id: loopedIndex, anchor: .center)
                                            }
                                        }
                                    } label: {
                                        cardView(
                                            itemID: itemID,
                                            width: cardWidth,
                                            height: cardHeight,
                                            shouldLoadContent: shouldLoadContent,
                                            isActive: loopedIndex == activeLoopedIndex
                                        )
                                    }
                                    .buttonStyle(.plain)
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
                        .contentMargins(.horizontal, sideInset, for: .scrollContent)
                        .scrollTargetBehavior(.viewAligned)
                        .scrollPosition($scrollPosition, anchor: .center)
                        .scrollIndicators(.hidden)
                        .frame(height: cardHeight)
                        .onAppear {
                            guard !hasAppliedInitialScroll else { return }
                            snapWithoutAnimation(to: initialTarget, proxy: proxy)
                        }
                        .task {
                            await Task.yield()
                            guard !hasAppliedInitialScroll else { return }
                            hasAppliedInitialScroll = true
                            guard !isScrolling else { return }
                            snapWithoutAnimation(to: initialTarget, proxy: proxy)
                        }
                        .onScrollPhaseChange { oldPhase, newPhase in
                            isScrolling = newPhase.isScrolling
                            guard newPhase == .idle else { return }
                            if oldPhase.isScrolling {
                                interactionResetToken = UUID()
                            }
                            guard hasAppliedInitialScroll, count > 1 else { return }
                            if activeLoopedIndex < count || activeLoopedIndex >= 2 * count {
                                let normalized = count + displayedItemIndex
                                snapWithoutAnimation(to: normalized, proxy: proxy)
                                viewModel.carouselSnappedIndex = normalized
                            } else {
                                viewModel.carouselSnappedIndex = activeLoopedIndex
                            }
                        }
                    }
                }
            }
            .aspectRatio(MediaAspectRatio.thumbnail / CarouselLayout.cardWidthRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)

            if !itemIDs.isEmpty {
                CarouselPageControl(
                    count: count,
                    currentPage: displayedItemIndex,
                    isPaused: !isEffectivelyActive || isScrolling,
                    disableTimerAnimation: disableTimerAnimation,
                    resetToken: interactionResetToken,
                    onAdvance: {
                        withAnimation(.smooth(duration: 0.45)) {
                            scrollPosition.scrollTo(id: activeLoopedIndex + 1, anchor: .center)
                        }
                    },
                    onSelectPage: { page in
                        withAnimation(.smooth(duration: 0.35)) {
                            scrollPosition.scrollTo(id: loopStart + page, anchor: .center)
                        }
                    }
                )
                .opacity(hideIndicator ? 0 : 1)
                .frame(height: hideIndicator ? 0 : nil)
                .allowsHitTesting(!hideIndicator)
            }
        }
        .onScrollVisibilityChange(threshold: 0.2) { isScrollVisible = $0 }
        .sensoryFeedback(.selection, trigger: displayedItemIndex)
        .onAppear {
            isViewVisible = true
            if hasAppliedInitialScroll {
                syncInitialPositionIfNeeded(count: count, totalSlots: totalSlots, loopStart: initialTarget)
            }
            prefetchImages(for: itemIDs)
        }
        .onDisappear {
            isViewVisible = false
        }
        .onChange(of: activeLoopedIndex) { _, newIndex in
            guard hasAppliedInitialScroll else { return }
            viewModel.carouselSnappedIndex = newIndex
        }
        .onChange(of: displayedItemIndex) { _, newIndex in
            guard itemIDs.indices.contains(newIndex) else { return }
            onSnap?(newIndex, itemIDs[newIndex])
        }
        .onChange(of: count) { _, newCount in
            guard newCount > 0 else { return }
            let start = newCount > 1 ? newCount : 0
            viewModel.carouselSnappedIndex = start
            jumpWithoutAnimation(to: start)
            interactionResetToken = UUID()
        }
        .onChange(of: itemIDs) { _, newIDs in
            prefetchImages(for: newIDs)
            guard !newIDs.isEmpty else { return }
            let newCount = newIDs.count
            let newStart = newCount > 1 ? newCount : 0
            let newTotal = newCount > 1 ? newCount * 3 : newCount
            if !(0..<newTotal).contains(activeLoopedIndex) {
                viewModel.carouselSnappedIndex = newStart
                jumpWithoutAnimation(to: newStart)
            }
        }
    }

    @ViewBuilder
    private func cardView(
        itemID: String,
        width: CGFloat,
        height: CGFloat,
        shouldLoadContent: Bool,
        isActive: Bool
    ) -> some View {
        if let item = LibraryViewModel.shared.item(for: itemID) {
            let url = shouldLoadContent ? backdropURL(item) : nil
            let card = CarouselCard(
                item: item,
                url: url,
                width: width,
                height: height,
                shouldLoadContent: shouldLoadContent
            )
            if isActive {
                card.matchedTransitionSource(
                    id: item.zoomTransitionID(isCarousel: true),
                    in: namespace
                )
            } else {
                card
            }
        } else {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.mainOpp.opacity(0.06))
                .frame(width: width, height: height)
        }
    }

    private func syncInitialPositionIfNeeded(count: Int, totalSlots: Int, loopStart: Int) {
        guard count > 0 else { return }
        let target = viewModel.carouselSnappedIndex ?? loopStart
        let validTarget = (0..<totalSlots).contains(target) ? target : loopStart
        if scrollPosition.viewID(type: Int.self) != validTarget {
            jumpWithoutAnimation(to: validTarget)
        }
    }

    private func jumpWithoutAnimation(to id: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrollPosition.scrollTo(id: id, anchor: .center)
        }
    }

    private func snapWithoutAnimation(to id: Int, proxy: ScrollViewProxy) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(id, anchor: .center)
            scrollPosition.scrollTo(id: id, anchor: .center)
        }
    }

    private func prefetchImages(for ids: [String]) {
        let urls = ids.compactMap { id in
            LibraryViewModel.shared.item(for: id).flatMap { backdropURL($0) }
        }
        guard !urls.isEmpty else { return }
        SDWebImagePrefetcher.shared.prefetchURLs(urls)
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
        control.numberOfPages = count
        control.currentPage = currentPage
        control.pageIndicatorTintColor = UIColor(Color.mainOpp.opacity(0.3))
        control.currentPageIndicatorTintColor = UIColor(Color.mainOpp)
        control.addTarget(context.coordinator, action: #selector(Coordinator.pageChanged(_:)), for: .valueChanged)

        context.coordinator.lastSwiftUIPage = currentPage
        context.coordinator.lastResetToken = resetToken
        configureTimerProgress(for: control, coordinator: context.coordinator)
        return control
    }

    func updateUIView(_ uiView: UIPageControl, context: Context) {
        context.coordinator.onAdvance = onAdvance
        context.coordinator.onSelectPage = onSelectPage

        uiView.numberOfPages = count
        uiView.pageIndicatorTintColor = UIColor(Color.mainOpp.opacity(0.3))
        uiView.currentPageIndicatorTintColor = UIColor(Color.mainOpp)

        configureTimerProgress(for: uiView, coordinator: context.coordinator)

        if context.coordinator.lastSwiftUIPage != currentPage {
            context.coordinator.lastSwiftUIPage = currentPage
            if context.coordinator.expectedAutoAdvancePage == currentPage {
                context.coordinator.expectedAutoAdvancePage = nil
            } else {
                context.coordinator.expectedAutoAdvancePage = nil
                uiView.currentPage = currentPage
                context.coordinator.timerProgress?.currentProgress = 0
            }
        }

        if context.coordinator.lastResetToken != resetToken {
            context.coordinator.lastResetToken = resetToken
            context.coordinator.timerProgress?.currentProgress = 0
        }

        if !isPaused,
           let expected = context.coordinator.expectedAutoAdvancePage,
           expected != currentPage,
           uiView.currentPage != currentPage {
            context.coordinator.expectedAutoAdvancePage = nil
            uiView.currentPage = currentPage
            context.coordinator.timerProgress?.currentProgress = 0
        }

        if let progress = context.coordinator.timerProgress {
            if isPaused {
                if progress.isRunning { progress.pauseTimer() }
            } else {
                if !progress.isRunning { progress.resumeTimer() }
            }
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

    private func configureTimerProgress(for control: UIPageControl, coordinator: Coordinator) {
        let shouldUseTimer = count > 1 && !disableTimerAnimation
        if shouldUseTimer {
            if coordinator.timerProgress == nil {
                let progress = UIPageControlTimerProgress(preferredDuration: carouselAutoScrollInterval)
                progress.resetsToInitialPageAfterEnd = true
                progress.delegate = coordinator
                control.progress = progress
                coordinator.timerProgress = progress
                if !isPaused {
                    progress.resumeTimer()
                }
            }
        } else if coordinator.timerProgress != nil {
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

        func pageControlTimerProgress(
            _ progress: UIPageControlTimerProgress,
            shouldAdvanceToPage page: Int
        ) -> Bool {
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

    @State private var isHovered = false
    private let outerCornerRadius: CGFloat = 16

    var body: some View {
        let cachedImage: UIImage? = url.flatMap { url in
            let key = SDWebImageManager.shared.cacheKey(for: url)
            return SDImageCache.shared.imageFromMemoryCache(forKey: key)
        }

        ZStack(alignment: .bottomTrailing) {
            placeholder

            if let cachedImage {
                Image(uiImage: cachedImage)
                    .resizable()
                    .scaledToFill()
            } else if shouldLoadContent, let url {
                WebImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
                .cancelOnDisappear(true)
            }

            if shouldLoadContent {
                VStack(alignment: .trailing, spacing: 6) {
                    if AppPreferences.shared.showProgressBar,
                       let progress = item.watchProgress,
                       !item.isWatched && item.isInProgress && Int(progress * 100) > 0 {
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
        .clipShape(RoundedRectangle(cornerRadius: outerCornerRadius, style: .continuous))
        .scaleEffect(isHovered ? 1.05 : 1.0)
        .brightness(isHovered ? 0.06 : 0)
        .animation(.easeInOut(duration: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: outerCornerRadius, style: .continuous)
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
    }
}

extension Carousel {
    typealias Placeholder = CarouselSkeleton
}
