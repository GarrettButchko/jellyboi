//
//  ScrollToTopScrollView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/16/26.
//

import SwiftUI

/// Discrete equatable state for scrolling thresholds.
/// This prevents continuous per-frame re-evaluations and frame drops.
public struct ScrollToTopScrollState: Equatable, Sendable {
    public var showTitle: Bool

    public var isHeaderCollapsed: Bool { showTitle }

    public init(showTitle: Bool = false) {
        self.showTitle = showTitle
    }
}

@Observable
@MainActor
private final class ScrollStateCoordinator {
    var showTitle: Bool = false
}

/// Reports live pull-down overscroll so headers (like the wide hero) can stretch
/// their artwork while the user rubber-bands at the top of a scroll view.
@Observable
@MainActor
public final class ScrollOverscrollState {
    public var pullDown: CGFloat = 0

    public init() {}
}

private struct HeaderContainer<Header: View>: View {
    let coordinator: ScrollStateCoordinator
    @ViewBuilder let header: (Bool) -> Header

    var body: some View {
        header(coordinator.showTitle)
    }
}

/// A reusable `ScrollView` wrapper that tracks discrete scroll thresholds to prevent
/// 120Hz view re-renders and frame drops, handles dynamic content insets for headers,
/// and provides programmatic scroll-to-top support via `ScrollViewReader` without
/// affecting normal scrolling.
public struct ScrollToTopScrollView<Content: View, Header: View>: View {
    private static var topAnchorID: String { "ScrollToTopScrollView.topAnchor" }
    private static var titleCollapseThreshold: CGFloat { 40 }

    private let topInset: CGFloat
    private let bottomInset: CGFloat
    private let preventsTopOverscroll: Bool
    private let overscroll: ScrollOverscrollState?
    private let header: (Bool) -> Header
    private let content: () -> Content

    private var externalPosition: Binding<ScrollPosition>?
    private var isHeaderCollapsed: Binding<Bool>?

    @State private var coordinator = ScrollStateCoordinator()

    public init(
        position: Binding<ScrollPosition>? = nil,
        isHeaderCollapsed: Binding<Bool>? = nil,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 16,
        preventsTopOverscroll: Bool = false,
        overscroll: ScrollOverscrollState? = nil,
        @ViewBuilder header: @escaping (_ showTitle: Bool) -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.externalPosition = position
        self.isHeaderCollapsed = isHeaderCollapsed
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.preventsTopOverscroll = preventsTopOverscroll
        self.overscroll = overscroll
        self.header = header
        self.content = content
    }

    public init(
        position: Binding<ScrollPosition>? = nil,
        isHeaderCollapsed: Binding<Bool>? = nil,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 16,
        preventsTopOverscroll: Bool = false,
        overscroll: ScrollOverscrollState? = nil,
        @ViewBuilder header: @escaping () -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            position: position,
            isHeaderCollapsed: isHeaderCollapsed,
            topInset: topInset,
            bottomInset: bottomInset,
            preventsTopOverscroll: preventsTopOverscroll,
            overscroll: overscroll,
            header: { _ in header() },
            content: content
        )
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .top) {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        Color.clear
                            .frame(height: 0)
                            .id(Self.topAnchorID)

                        content()
                    }
                    .background {
                        TopOverscrollLockView(isEnabled: preventsTopOverscroll)
                            .frame(width: 0, height: 0)
                    }
                }
                .contentMargins(.top, topInset, for: .scrollContent)
                .contentMargins(.bottom, 48 + bottomInset, for: .scrollContent)
                // Discrete Equatable geometry change: SwiftUI only calls action when Equatable newState != oldState!
                .onScrollGeometryChange(for: ScrollToTopScrollState.self) { geometry in
                    let offset = geometry.contentOffset.y + geometry.contentInsets.top
                    return ScrollToTopScrollState(
                        showTitle: offset > Self.titleCollapseThreshold
                    )
                } action: { _, newState in
                    if coordinator.showTitle != newState.showTitle {
                        coordinator.showTitle = newState.showTitle
                        isHeaderCollapsed?.wrappedValue = newState.showTitle
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
                } action: { _, newValue in
                    let clamped = min(newValue, 240)
                    if overscroll?.pullDown != clamped {
                        overscroll?.pullDown = clamped
                    }
                }

                HeaderContainer(coordinator: coordinator, header: header)
            }
            .onAppear {
                isHeaderCollapsed?.wrappedValue = coordinator.showTitle
            }
            .onChange(of: externalPosition?.wrappedValue) { _, newValue in
                guard let newValue, newValue != ScrollPosition() else { return }
                withAnimation {
                    proxy.scrollTo(Self.topAnchorID, anchor: .top)
                }
                externalPosition?.wrappedValue = ScrollPosition()
            }
        }
    }
}

// MARK: - Initializers without Header

extension ScrollToTopScrollView where Header == EmptyView {
    public init(
        position: Binding<ScrollPosition>? = nil,
        isHeaderCollapsed: Binding<Bool>? = nil,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 16,
        preventsTopOverscroll: Bool = false,
        overscroll: ScrollOverscrollState? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            position: position,
            isHeaderCollapsed: isHeaderCollapsed,
            topInset: topInset,
            bottomInset: bottomInset,
            preventsTopOverscroll: preventsTopOverscroll,
            overscroll: overscroll,
            header: { _ in EmptyView() },
            content: content
        )
    }
}

// MARK: - Top Overscroll Lock

/// Prevents the enclosing vertical `UIScrollView` from rubber-banding or pulling down
/// past its top edge (useful for top-bleed heroes) while preserving bottom bounce.
private struct TopOverscrollLockView: UIViewRepresentable {
    let isEnabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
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
        context.coordinator.setEnabled(isEnabled)
        if let scrollView = uiView.enclosingScrollView {
            context.coordinator.attach(to: scrollView)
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
        private weak var scrollView: UIScrollView?
        private var offsetObservation: NSKeyValueObservation?
        private var refreshControlObservation: NSKeyValueObservation?
        private var savedRefreshControl: UIRefreshControl?
        private var originalBounces: Bool?
        private var isEnabled = false
        private var isClamping = false
        private var isUpdatingRefreshControl = false

        func setEnabled(_ enabled: Bool) {
            isEnabled = enabled
            applyCurrentPolicy()
        }

        func attach(to scrollView: UIScrollView) {
            if self.scrollView === scrollView {
                applyCurrentPolicy()
                return
            }

            if let previous = self.scrollView {
                if previous.refreshControl == nil, let savedRefreshControl {
                    previous.refreshControl = savedRefreshControl
                }
                previous.bounces = originalBounces ?? true
            }

            offsetObservation?.invalidate()
            refreshControlObservation?.invalidate()
            savedRefreshControl = nil

            self.scrollView = scrollView
            self.originalBounces = scrollView.bounces

            offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated {
                    self?.enforceTopClamp(on: scrollView)
                }
            }

            refreshControlObservation = scrollView.observe(\.refreshControl, options: [.new]) { [weak self] scrollView, _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated {
                    self?.syncRefreshControl(on: scrollView)
                }
            }

            applyCurrentPolicy()
        }

        private func applyCurrentPolicy() {
            guard let scrollView else { return }
            syncRefreshControl(on: scrollView)
            if isEnabled {
                enforceTopClamp(on: scrollView)
            } else {
                scrollView.bounces = originalBounces ?? true
            }
        }

        private func syncRefreshControl(on scrollView: UIScrollView) {
            guard !isUpdatingRefreshControl else { return }
            isUpdatingRefreshControl = true
            defer { isUpdatingRefreshControl = false }

            if isEnabled {
                if let control = scrollView.refreshControl {
                    savedRefreshControl = control
                    scrollView.refreshControl = nil
                }
            } else if scrollView.refreshControl == nil, let control = savedRefreshControl {
                scrollView.refreshControl = control
                savedRefreshControl = nil
            }
        }

        private func enforceTopClamp(on scrollView: UIScrollView) {
            guard isEnabled, !isClamping else { return }
            isClamping = true
            defer { isClamping = false }

            let minOffsetY = -scrollView.adjustedContentInset.top
            let currentY = scrollView.contentOffset.y

            let shouldAllowBounce = currentY > minOffsetY + 1
            if scrollView.bounces != shouldAllowBounce {
                scrollView.bounces = shouldAllowBounce
            }

            if currentY < minOffsetY {
                let clampedOffset = CGPoint(x: scrollView.contentOffset.x, y: minOffsetY)
                if scrollView.isDecelerating {
                    scrollView.setContentOffset(clampedOffset, animated: false)
                } else {
                    scrollView.contentOffset = clampedOffset
                }
            }
        }
    }
}

// MARK: - ScrollPosition Extension

extension ScrollPosition {
    /// Scrolls to the top edge of the scroll view.
    public mutating func scrollToTop() {
        scrollTo(edge: .top)
    }
}
