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
        @ViewBuilder header: @escaping (_ showTitle: Bool) -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.externalPosition = position
        self.isHeaderCollapsed = isHeaderCollapsed
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.header = header
        self.content = content
    }

    public init(
        position: Binding<ScrollPosition>? = nil,
        isHeaderCollapsed: Binding<Bool>? = nil,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 16,
        @ViewBuilder header: @escaping () -> Header,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            position: position,
            isHeaderCollapsed: isHeaderCollapsed,
            topInset: topInset,
            bottomInset: bottomInset,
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
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            position: position,
            isHeaderCollapsed: isHeaderCollapsed,
            topInset: topInset,
            bottomInset: bottomInset,
            header: { _ in EmptyView() },
            content: content
        )
    }
}

// MARK: - ScrollPosition Extension

extension ScrollPosition {
    /// Scrolls to the top edge of the scroll view.
    public mutating func scrollToTop() {
        scrollTo(edge: .top)
    }
}
