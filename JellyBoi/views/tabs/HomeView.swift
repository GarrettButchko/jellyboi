//
//  HomeView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/19/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

struct HomeView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel
    @Environment(HomeTabViewModel.self) private var viewModel
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Namespace private var zoomTransition

    nonisolated private struct HeroSafeAreaInsets: Equatable, Sendable {
        var top: CGFloat = 0
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
    }

    @State private var isWideHero: Bool? = nil
    @State private var heroSafeAreaInsets = HeroSafeAreaInsets()
    @State private var selectedItemID: String?
    @State private var zoomSourceID: AnyHashable?
    @State private var selectedStat: HomeStatCategory?
    @State private var heroOverscroll = ScrollOverscrollState()

    private var usesWideHero: Bool {
        isWideHero ?? false
    }

    private var horizontalRowSafeAreaInsets: EdgeInsets {
        EdgeInsets(
            top: 0,
            leading: usesWideHero ? heroSafeAreaInsets.leading : 0,
            bottom: 0,
            trailing: usesWideHero ? heroSafeAreaInsets.trailing : 0
        )
    }

    private var showsTrailerHero: Bool {
        preferences.showHomeTrailerHero && !viewModel.trailerHeroItemIDs.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScreenLoadingReveal(
                isReady: true,
                layoutTransitionKey: isWideHero.map(AnyHashable.init)
            ) {
                ZStack(alignment: .top) {
                    Color.bg
                        .ignoresSafeArea()

                    ScrollToTopScrollView(
                        topInset: (usesWideHero && showsTrailerHero) ? 0 : 8,
                        overscroll: heroOverscroll
                    ) {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            if let error = viewModel.errorMessage, viewModel.movieIDs.isEmpty {
                                EmptyStateView(
                                    icon: "exclamationmark.triangle.fill",
                                    title: "Couldn't load your library",
                                    message: error,
                                    buttonTitle: "Try Again"
                                ) {
                                    Task {
                                        if let client = serverViewModel.client {
                                            await viewModel.refresh(using: client)
                                        }
                                    }
                                }
                                .padding(.leading, usesWideHero ? heroSafeAreaInsets.leading : 0)
                                .padding(.trailing, usesWideHero ? heroSafeAreaInsets.trailing : 0)
                            } else if viewModel.isLibraryEmpty {
                                EmptyStateView(
                                    icon: "film.stack",
                                    title: "No Media Yet",
                                    message: "Add movies or TV shows to your Jellyfin server to see them here."
                                )
                                .padding(.leading, usesWideHero ? heroSafeAreaInsets.leading : 0)
                                .padding(.trailing, usesWideHero ? heroSafeAreaInsets.trailing : 0)
                            } else {
                                if showsTrailerHero {
                                    TrailerHero(
                                        itemIDs: viewModel.trailerHeroItemIDs,
                                        initialIndex: viewModel.trailerHeroIndex ?? 0,
                                        namespace: zoomTransition,
                                        isWideLayout: usesWideHero,
                                        topBleed: heroSafeAreaInsets.top,
                                        horizontalSafeAreaInsets: EdgeInsets(
                                            top: 0,
                                            leading: heroSafeAreaInsets.leading,
                                            bottom: 0,
                                            trailing: heroSafeAreaInsets.trailing
                                        ),
                                        isPageActive: selectedItemID == nil && selectedStat == nil,
                                        onOpenDetail: { itemID in
                                            let item = libraryViewModel.item(for: itemID)
                                            zoomSourceID = usesWideHero ? nil : item?.zoomTransitionID(isTrailerHero: true)
                                            selectedItemID = itemID
                                        },
                                        onActiveItemChange: { index, _ in
                                            if let client = serverViewModel.client {
                                                libraryViewModel.prefetchBackdrops(
                                                    around: index,
                                                    itemIDs: viewModel.trailerHeroItemIDs,
                                                    client: client
                                                )
                                                libraryViewModel.prefetchPosters(around: index, client: client)
                                            }
                                        },
                                        overscroll: heroOverscroll
                                    )
                                    .transition(.opacity)
                                }

                                if !viewModel.movieIDs.isEmpty {
                                    HomeStatsRow(
                                        moviesCount: viewModel.movieIDs.count,
                                        tvSeriesCount: viewModel.tvSeriesCount,
                                        episodeCount: viewModel.episodeCount,
                                        inProgressCount: viewModel.inProgressMovieIDs.count,
                                        favoritesCount: viewModel.favoritesCount,
                                        completedCount: viewModel.completedCount,
                                        scrollKey: "home.statsRow",
                                        horizontalSafeAreaInsets: horizontalRowSafeAreaInsets,
                                        onSelectStat: { stat in
                                            selectedStat = stat
                                        }
                                    )
                                    .transition(.opacity)
                                }

                                ForEach(sectionRows) { config in
                                    SectionRow(
                                        title: config.title,
                                        itemIDs: config.itemIDs,
                                        namespace: zoomTransition,
                                        rowKey: config.id,
                                        scrollKey: "home.row.\(config.id)",
                                        horizontalSafeAreaInsets: horizontalRowSafeAreaInsets,
                                        onSelect: { itemID, zoomID in
                                            zoomSourceID = zoomID
                                            selectedItemID = itemID
                                        }
                                    ) { item in
                                        guard let client = serverViewModel.client else { return nil }
                                        switch config.posterStyle {
                                        case .poster:       return item.posterURL(client: client)
                                        case .seriesPoster: return item.seriesPosterURL(client: client)
                                        }
                                    }
                                    .transition(.opacity)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .ignoresSafeArea(edges: usesWideHero ? .horizontal : [])
                    .navigationDestination(item: $selectedItemID) { itemID in
                        if let item = libraryViewModel.item(for: itemID) {
                            if let zoomSourceID {
                                MediaDetailView(item: item, dependencies: dependencies)
                                    .navigationTransition(.zoom(sourceID: zoomSourceID, in: zoomTransition))
                            } else {
                                MediaDetailView(item: item, dependencies: dependencies)
                            }
                        }
                    }
                    .navigationDestination(item: $selectedStat) { stat in
                        statResultsView(for: stat)
                    }
                }
            }
            .ignoresSafeArea(edges: usesWideHero ? .horizontal : [])
            .onGeometryChange(for: HeroSafeAreaInsets.self) { proxy in
                HeroSafeAreaInsets(
                    top: proxy.safeAreaInsets.top,
                    leading: proxy.safeAreaInsets.leading,
                    trailing: proxy.safeAreaInsets.trailing
                )
            } action: { _, newValue in
                heroSafeAreaInsets = newValue
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("Home")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                        .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarItem(placement: .topBarTrailing) {
                    ProfileAvatarButton()
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .background(Color.bg.ignoresSafeArea())
        }
        .background(Color.bg.ignoresSafeArea())
        .onGeometryChange(for: Bool.self) { proxy in
            AdaptiveLayout.isWideLayout(for: proxy.size, horizontalSizeClass: horizontalSizeClass)
        } action: { _, newValue in
            isWideHero = newValue
        }
    }

    @ViewBuilder
    private func statResultsView(for stat: HomeStatCategory) -> some View {
        switch stat {
        case .movies:
            MediaResultsView(
                title: "Movies",
                itemIDs: viewModel.movieIDs,
                emptyIcon: "film",
                emptyTitle: "No Movies",
                emptyMessage: "No movies found in your library."
            )
        case .shows:
            MediaResultsView(
                title: "Shows",
                itemIDs: viewModel.tvShowIDs,
                emptyIcon: "tv",
                emptyTitle: "No TV Shows",
                emptyMessage: "No TV shows found in your library."
            )
        case .episodes:
            MediaResultsView(
                title: "Episodes",
                itemIDs: viewModel.episodeIDs,
                emptyIcon: "film.stack",
                emptyTitle: "No Episodes",
                emptyMessage: "No episodes found in your library."
            )
        case .watching:
            MediaResultsView(
                title: "Watching",
                itemIDs: viewModel.inProgressMovieIDs,
                emptyIcon: "play.circle",
                emptyTitle: "Nothing in Progress",
                emptyMessage: "You don't have any titles currently in progress."
            )
        case .favorites:
            MediaResultsView(
                title: "Favorites",
                itemIDs: viewModel.favoriteIDs,
                emptyIcon: "heart.fill",
                emptyTitle: "No Favorites",
                emptyMessage: "You haven't added any favorites yet."
            )
        case .completed:
            MediaResultsView(
                title: "Completed",
                itemIDs: viewModel.completedMovieIDs,
                emptyIcon: "checkmark.circle.fill",
                emptyTitle: "No Completed Titles",
                emptyMessage: "You haven't finished watching any titles yet."
            )
        }
    }

    private enum PosterStyle { case poster, seriesPoster }

    private struct HomeSectionConfig: Identifiable {
        let id: String
        let title: String
        let itemIDs: [String]
        let posterStyle: PosterStyle
    }

    private var sectionRows: [HomeSectionConfig] {
        [
            .init(id: "continueWatching",    title: "Continue Watching",     itemIDs: viewModel.inProgressMovieIDs,    posterStyle: .poster),
            .init(id: "continueShows",       title: "Continue Shows",        itemIDs: viewModel.resumeShowIDs,          posterStyle: .seriesPoster),
            .init(id: "topRated",            title: "Top Rated",             itemIDs: viewModel.recommendedIDs,          posterStyle: .poster),
            .init(id: "recentlyAddedMovies", title: "Recently Added Movies", itemIDs: viewModel.recentlyAddedMovieIDs, posterStyle: .poster),
            .init(id: "recentlyAddedShows",  title: "Recently Added Shows",  itemIDs: viewModel.recentlyAddedShowIDs,  posterStyle: .poster),
        ].filter { !$0.itemIDs.isEmpty }
    }
}
