//
//  TrailerHero.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import UIKit
import BaseColors
import SDWebImageSwiftUI
import SDWebImage
import JellyfinAPI

// MARK: - Layout Constants

nonisolated enum TrailerHeroLayout {
    /// Fraction of the physical screen height covered by the hero.
    static let heightFraction: CGFloat = 0.60
    static let minHeight: CGFloat = 320
    static let maxHeight: CGFloat = 640
    /// Portion of the hero that dissolves into the page background, measured from the bottom.
    static let bottomFadeFraction: CGFloat = 0.14
    /// Seconds each slide stays on screen before advancing.
    static let autoAdvanceInterval: TimeInterval = 30
    static let transitionOutDuration: TimeInterval = 0.28
    static let transitionInDuration: TimeInterval = 0.45

    static func height(forScreenHeight screenHeight: CGFloat) -> CGFloat {
        min(max(screenHeight * heightFraction, minHeight), maxHeight)
    }
}

// MARK: - Hero

/// Full-bleed Home hero that plays the active item's YouTube trailer behind the
/// title logo and play button, fading between slides. YouTube chrome is cropped
/// out of frame by the player itself.
struct TrailerHero: View {
    let itemIDs: [String]
    let initialIndex: Int
    let namespace: Namespace.ID
    let heroHeight: CGFloat
    /// Explicit screen width so the hero is centered even if the scrolling
    /// content reports a wider-than-screen width.
    let heroWidth: CGFloat?
    @Binding var isMuted: Bool
    let isPageActive: Bool
    let onOpenDetail: (String) -> Void
    let onActiveItemChange: (Int, String) -> Void

    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel
    @Environment(HomeTabViewModel.self) private var viewModel
    @Environment(\.selectedTab) private var selectedTab
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var model = TrailerHeroModel()
    @State private var contentOpacity: Double = 1
    @State private var posterOpacity: Double = 1
    @State private var videoOpacity: Double = 0
    @State private var isTransitioning = false
    @State private var transitionTask: Task<Void, Never>?
    @State private var isVisible = true
    @State private var isDragging = false

    private var item: BaseItemDto? {
        guard let id = model.currentItemID else { return nil }
        return libraryViewModel.item(for: id)
    }

    private var isEffectivelyActive: Bool {
        isVisible && isPageActive && selectedTab == .home && scenePhase == .active && !isDragging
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

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                mediaLayer
                bottomScrim
                bottomFadeOverlay
                detailsOverlay
                    .padding(.bottom, showsPageControl ? 48 : 10)
            }
            .opacity(contentOpacity)

            if showsPageControl {
                pageControl
                    .padding(.bottom, 10)
            }
        }
        .frame(width: heroWidth)
        .frame(height: heroHeight)
        .frame(maxWidth: .infinity, alignment: .center)
        .clipped()
        .contentShape(Rectangle())
        .matchedTransitionSource(
            id: item?.zoomTransitionID(isTrailerHero: true) ?? AnyHashable("trailer-hero"),
            in: namespace
        )
        .simultaneousGesture(swipeGesture)
        .sensoryFeedback(.selection, trigger: model.index)
        .onAppear {
            isVisible = true
            notifyActiveItem()
        }
        .onDisappear {
            isVisible = false
            transitionTask?.cancel()
            model.stop()
        }
        .onScrollVisibilityChange(threshold: 0.1) { isVisible = $0 }
        .onChange(of: reduceMotion) { _, value in
            model.setVideoAllowed(!value)
        }
        .onChange(of: model.index) { _, _ in
            // New slide: show artwork until its trailer reports playback.
            videoOpacity = 0
            posterOpacity = 1
            notifyActiveItem()
        }
        .onChange(of: model.phase) { _, phase in
            withAnimation(.easeInOut(duration: 0.6)) {
                if phase == .playing {
                    videoOpacity = 1
                    posterOpacity = 0
                } else {
                    videoOpacity = 0
                    posterOpacity = 1
                }
            }
        }
        .task(id: itemIDs) {
            guard !itemIDs.isEmpty else { return }
            model.start(itemIDs: itemIDs, initialIndex: initialIndex, videoAllowed: !reduceMotion)
            contentOpacity = 1
            posterOpacity = 1
            videoOpacity = 0
            isTransitioning = false
            notifyActiveItem()
        }
    }

    // MARK: - Media

    private var mediaLayer: some View {
        GeometryReader { geo in
            ZStack {
                // The player stays fully visible underneath; the artwork sits on
                // top until YouTube reports playback so the loading state is smooth.
                if let videoID = model.youtubeVideoID {
                    TrailerYouTubePlayer(
                        videoID: videoID,
                        isMuted: isMuted,
                        isPlaying: isEffectivelyActive && !isTransitioning,
                        onStarted: { model.playerDidStart() },
                        onFailed: { code in model.playerDidFail(code: code) }
                    )
                    .id(videoID)
                    // Crop YouTube's chrome (title bar / watermark) by scaling the
                    // whole web view past the hero bounds.
                    .scaleEffect(1.4)
                    .opacity(videoOpacity)
                }

                artworkView(size: geo.size)
                    .opacity(posterOpacity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .frame(height: heroHeight)
    }

    @ViewBuilder
    private func artworkView(size: CGSize) -> some View {
        if let item,
           let url = item.heroBackdropURL(
               client: serverViewModel.client,
               maxWidth: 2560,
               quality: 95
           ) ?? item.posterURL(
               client: serverViewModel.client,
               parameters: .poster(maxWidth: 2000, quality: 95)
           ) {
            WebImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholderLayer(size: size)
                }
            }
            .id(item.id)
            .frame(width: size.width, height: size.height)
            .clipped()
        } else {
            placeholderLayer(size: size)
        }
    }

    private func placeholderLayer(size: CGSize) -> some View {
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
            .frame(width: size.width, height: size.height)
    }

    /// Fades the bottom of the artwork into the page background while keeping the
    /// top and sides fully unfaded. Drawn beneath the title/play overlay.
    private var bottomFadeOverlay: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: Color.bg.opacity(0), location: 0),
                    .init(color: Color.bg.opacity(0.28), location: 0.55),
                    .init(color: Color.bg, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: heroHeight * TrailerHeroLayout.bottomFadeFraction)
        }
        .allowsHitTesting(false)
    }

    private var bottomScrim: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                colors: [.clear, .black.opacity(0.08), .black.opacity(0.35)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: heroHeight * 0.34)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Overlay

    private var detailsOverlay: some View {
        VStack(spacing: 12) {
            if let item {
                titleView(for: item)

                Button {
                    guard let itemID = item.id else { return }
                    onOpenDetail(itemID)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Play")
                    }
                    .font(.system(.headline, design: .rounded, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play \(item.name ?? "item")")
            }
        }
        .padding(.horizontal, 20)
    }

    private var pageControl: some View {
        TrailerPageControl(
            count: itemIDs.count,
            currentPage: model.index,
            isPaused: !isEffectivelyActive || isTransitioning || model.phase == .loading,
            disableTimerAnimation: disableTimerAnimation,
            resetToken: model.interactionToken,
            onAdvance: { changeSlide(to: model.index + 1, manual: false) },
            onSelectPage: { changeSlide(to: $0, manual: true) }
        )
        .frame(height: 28)
    }

    /// Prefers the item's transparent title logo from Jellyfin metadata, falling back to its name.
    @ViewBuilder
    private func titleView(for item: BaseItemDto) -> some View {
        if let logoURL = item.logoURL(client: serverViewModel.client, maxWidth: 1600, quality: 100) {
            WebImage(url: logoURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    titleText(for: item)
                }
            }
            .frame(maxWidth: 260)
            .frame(height: 64)
            .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
            .frame(maxWidth: .infinity)
        } else {
            titleText(for: item)
        }
    }

    private func titleText(for item: BaseItemDto) -> some View {
        Text(item.name ?? "")
            .font(.system(.title2, design: .rounded, weight: .bold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Transitions

    /// Fades the current slide out, swaps in the next one, then fades back in.
    private func changeSlide(to target: Int, manual: Bool) {
        guard !itemIDs.isEmpty, !isTransitioning else { return }
        let count = itemIDs.count
        let wrapped = ((target % count) + count) % count
        guard wrapped != model.index else { return }

        isTransitioning = true
        transitionTask?.cancel()
        transitionTask = Task { @MainActor in
            withAnimation(.easeInOut(duration: TrailerHeroLayout.transitionOutDuration)) {
                contentOpacity = 0
            }
            try? await Task.sleep(for: .milliseconds(Int(TrailerHeroLayout.transitionOutDuration * 1000)))
            guard !Task.isCancelled else { return }

            model.goTo(wrapped, manual: manual)

            withAnimation(.easeInOut(duration: TrailerHeroLayout.transitionInDuration)) {
                contentOpacity = 1
            }
            try? await Task.sleep(for: .milliseconds(Int(TrailerHeroLayout.transitionInDuration * 1000)))
            guard !Task.isCancelled else { return }
            isTransitioning = false
        }
    }

    private func notifyActiveItem() {
        viewModel.trailerHeroIndex = model.index
        if let itemID = model.currentItemID {
            onActiveItemChange(model.index, itemID)
        }
    }

    // MARK: - Gestures

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                isDragging = true
            }
            .onEnded { value in
                isDragging = false
                guard abs(value.translation.width) > abs(value.translation.height) else { return }

                let projected = value.predictedEndTranslation.width
                let resolved = abs(projected) > abs(value.translation.width)
                    ? projected
                    : value.translation.width

                if resolved <= -60 {
                    changeSlide(to: model.index + 1, manual: true)
                } else if resolved >= 60 {
                    changeSlide(to: model.index - 1, manual: true)
                }
            }
    }
}

// MARK: - Page Control

private struct TrailerPageControl: UIViewRepresentable {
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
