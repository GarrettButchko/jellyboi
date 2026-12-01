//
//  MediaScopeBrowserView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

private let defaultMediaGridItemIDs: [String] = (0..<12).map { "default-media-\($0)" }

/// Shared scoped media browser used by both `MediaView` (online) and `OfflineMediaView` (offline).
struct MediaScopeBrowserView<BottomOverlay: View>: View {
    let viewModel: MediaTabViewModel
    @Binding var scope: MediaScope
    let isOffline: Bool
    var bottomInset: CGFloat = 16
    var onRefresh: (() async -> Void)? = nil
    @ViewBuilder var bottomOverlay: () -> BottomOverlay

    @State private var selectedItemID: String?
    @State private var scrollPosition = ScrollPosition()
    @State private var isHeaderCollapsed: Bool = false
    @Namespace private var zoomTransition

    init(
        viewModel: MediaTabViewModel,
        scope: Binding<MediaScope>,
        isOffline: Bool,
        bottomInset: CGFloat = 16,
        onRefresh: (() async -> Void)? = nil,
        @ViewBuilder bottomOverlay: @escaping () -> BottomOverlay
    ) {
        self.viewModel = viewModel
        self._scope = scope
        self.isOffline = isOffline
        self.bottomInset = bottomInset
        self.onRefresh = onRefresh
        self.bottomOverlay = bottomOverlay
    }

    private var availableScopes: [MediaScope] {
        viewModel.availableScopes(isOffline: isOffline)
    }

    // MARK: - Header

    /// Native scope dropdown; its icon mirrors the active scope.
    private var scopeMenuButton: some View {
        Menu {
            Picker("Section", selection: scopeSelection) {
                ForEach(availableScopes, id: \.self) { itemScope in
                    Label(itemScope.title, systemImage: itemScope.icon)
                        .tag(itemScope)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: scope.icon)
                    .font(.system(size: 17, weight: .semibold))

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Color.mainOpp)
        }
        .accessibilityLabel("Section")
        .accessibilityValue(scope.title)
        .accessibilityHint("Opens the section menu")
    }

    /// Writes the native menu selection back into the bound scope.
    private var scopeSelection: Binding<MediaScope> {
        Binding(
            get: { scope },
            set: { newScope in
                guard newScope != scope else { return }
                withAnimation(.smooth(duration: 0.22)) {
                    scope = newScope
                }
            }
        )
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Color.bg
                    .ignoresSafeArea()

                ScrollToTopScrollView(
                    position: $scrollPosition,
                    isHeaderCollapsed: $isHeaderCollapsed,
                    bottomInset: bottomInset
                ) {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(scope.title)
                            .font(.largeTitle.bold())
                            .foregroundStyle(Color.mainOpp)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .opacity(isHeaderCollapsed ? 0 : 1)
                            .animation(.easeInOut(duration: 0.2), value: isHeaderCollapsed)

                        scopeContent
                    }
                    .onChange(of: scope) { _, _ in
                        withAnimation { scrollPosition.scrollToTop() }
                    }
                    .onChange(of: availableScopes) { _, scopes in
                        // Fall back to Movies if the active scope empties out.
                        guard !scopes.contains(scope) else { return }
                        withAnimation(.smooth(duration: 0.25)) {
                            scope = .movies
                        }
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: scope)
                .modifier(OptionalRefreshableModifier(onRefresh: onRefresh))
            }
            .overlay(alignment: .bottom) {
                bottomOverlay()
            }
            .navigationDestination(item: $selectedItemID) { itemID in
                if let item = viewModel.item(for: itemID, isOffline: isOffline) {
                    MediaDetailView(item: item)
                        .navigationTransition(.zoom(sourceID: item.zoomTransitionID(), in: zoomTransition))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dismissMediaDetailToRoot)) { _ in
                selectedItemID = nil
            }
            .navigationTitle(scope.title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    scopeMenuButton
                }

                ToolbarItem(placement: .principal) {
                    Text(scope.title)
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.mainOpp)
                        .opacity(isHeaderCollapsed ? 1 : 0)
                        .animation(.easeInOut(duration: 0.2), value: isHeaderCollapsed)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    ProfileAvatarButton()
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .background(Color.bg.ignoresSafeArea())
        }
        .background(Color.bg.ignoresSafeArea())
    }

    // MARK: - Scope Content

    @ViewBuilder
    private var scopeContent: some View {
        switch scope {
        case .movies, .tvShows, .collections, .playlists:
            libraryContent(
                itemIDs: viewModel.itemIDs(for: scope, isOffline: isOffline),
                fallbackItemsByID: viewModel.fallbackItemsByID(for: scope, isOffline: isOffline)
            )
        case .favorites:
            favoritesContent
        case .downloads:
            downloadsContent
        }
    }

    @ViewBuilder
    private func libraryContent(
        itemIDs: [String],
        fallbackItemsByID: [String: BaseItemDto]
    ) -> some View {
        Group {
            if itemIDs.isEmpty {
                if !isOffline, viewModel.isLoading {
                    MediaGrid(itemIDs: defaultMediaGridItemIDs, namespace: zoomTransition)
                        .skeleton()
                        .transition(.opacity)
                } else if !isOffline, let error = viewModel.errorMessage {
                    EmptyStateView(
                        icon: "wifi.exclamationmark",
                        title: "Couldn't load library",
                        message: error,
                        buttonTitle: onRefresh == nil ? nil : "Try Again"
                    ) {
                        guard let onRefresh else { return }
                        Task { await onRefresh() }
                    }
                } else {
                    EmptyStateView(
                        icon: scope.emptyIcon,
                        title: scope.emptyTitle(isOffline: isOffline),
                        message: scope.emptyMessage(isOffline: isOffline),
                        buttonTitle: (!isOffline && onRefresh != nil) ? "Refresh" : nil
                    ) {
                        guard let onRefresh else { return }
                        Task { await onRefresh() }
                    }
                }
            } else {
                mediaGrid(for: itemIDs, fallbackItemsByID: fallbackItemsByID)
                    .id(scope)
                    .transition(.opacity)
            }
        }
        .animation(.skeleton, value: viewModel.isLoading)
    }

    @ViewBuilder
    private var favoritesContent: some View {
        let sections = viewModel.sections(for: .favorites, isOffline: isOffline)
        Group {
            if !isOffline, viewModel.isLoading && sections.isEmpty {
                MediaGrid(itemIDs: defaultMediaGridItemIDs, namespace: zoomTransition)
                    .skeleton()
                    .transition(.opacity)
            } else if sections.isEmpty {
                EmptyStateView(
                    icon: scope.emptyIcon,
                    title: scope.emptyTitle(isOffline: isOffline),
                    message: scope.emptyMessage(isOffline: isOffline)
                )
            } else {
                sectionsView(sections)
            }
        }
        .animation(.skeleton, value: viewModel.isLoading)
    }

    @ViewBuilder
    private var downloadsContent: some View {
        let sections = viewModel.sections(for: .downloads, isOffline: isOffline)
        if sections.isEmpty {
            EmptyStateView(
                icon: scope.emptyIcon,
                title: scope.emptyTitle(isOffline: isOffline),
                message: scope.emptyMessage(isOffline: isOffline)
            )
        } else {
            sectionsView(sections)
        }
    }

    // MARK: - Reusable Components

    @ViewBuilder
    private func sectionsView(_ sections: [MediaSection]) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(sections) { section in
                mediaGrid(
                    for: section.itemIDs,
                    fallbackItemsByID: section.fallbackItemsByID,
                    title: section.title
                )
            }
        }
        .id(scope)
        .transition(.opacity)
    }

    private func mediaGrid(
        for itemIDs: [String],
        fallbackItemsByID: [String: BaseItemDto] = [:],
        title: String? = nil
    ) -> some View {
        MediaGrid(
            itemIDs: itemIDs,
            fallbackItemsByID: fallbackItemsByID,
            title: title,
            namespace: zoomTransition
        ) { itemID in
            selectedItemID = itemID
        }
    }
}

extension MediaScopeBrowserView where BottomOverlay == EmptyView {
    init(
        viewModel: MediaTabViewModel,
        scope: Binding<MediaScope>,
        isOffline: Bool,
        bottomInset: CGFloat = 16,
        onRefresh: (() async -> Void)? = nil
    ) {
        self.init(
            viewModel: viewModel,
            scope: scope,
            isOffline: isOffline,
            bottomInset: bottomInset,
            onRefresh: onRefresh,
            bottomOverlay: { EmptyView() }
        )
    }
}

private struct OptionalRefreshableModifier: ViewModifier {
    let onRefresh: (() async -> Void)?

    func body(content: Content) -> some View {
        if let onRefresh {
            content.refreshable {
                await onRefresh()
            }
        } else {
            content
        }
    }
}
