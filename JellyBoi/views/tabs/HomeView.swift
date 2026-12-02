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
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel
    @Environment(HomeTabViewModel.self) private var viewModel
    @Environment(AppPreferences.self) private var preferences
    @Namespace private var zoomTransition

    @State private var screenHeight: CGFloat = 0
    @State private var screenWidth: CGFloat = 0
    @State private var isTrailerMuted = true
    @State private var selectedItemID: String?
    @State private var zoomSourceID: AnyHashable?
    @State private var selectedStat: HomeStatCategory?

    private var showsTrailerHero: Bool {
        preferences.showHomeTrailerHero && !viewModel.trailerHeroItemIDs.isEmpty
    }

    private var heroHeight: CGFloat {
        TrailerHeroLayout.height(forScreenHeight: screenHeight > 0 ? screenHeight : 844)
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Color.bg
                    .ignoresSafeArea()

                ScrollToTopScrollView(topInset: showsTrailerHero ? 0 : 8) {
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
                            } else if viewModel.isLibraryEmpty {
                                EmptyStateView(
                                    icon: "film.stack",
                                    title: "No Media Yet",
                                    message: "Add movies or TV shows to your Jellyfin server to see them here."
                                )
                            } else {
                                if showsTrailerHero {
                                    TrailerHero(
                                        itemIDs: viewModel.trailerHeroItemIDs,
                                        initialIndex: viewModel.trailerHeroIndex ?? 0,
                                        namespace: zoomTransition,
                                        heroHeight: heroHeight,
                                        heroWidth: screenWidth > 0 ? screenWidth : nil,
                                        isMuted: $isTrailerMuted,
                                        isPageActive: selectedItemID == nil && selectedStat == nil,
                                        onOpenDetail: { itemID in
                                            let item = libraryViewModel.item(for: itemID)
                                            zoomSourceID = item?.zoomTransitionID(isTrailerHero: true)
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
                                        }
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
                        .frame(width: screenWidth > 0 ? screenWidth : nil, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .ignoresSafeArea(.container, edges: showsTrailerHero ? .top : [])
                // Keep the trailer's top edge unfaded by suppressing the automatic
                // blur transition under the floating Home toolbar.
                .scrollEdgeEffectHidden(showsTrailerHero, for: .top)
                .refreshable {
                    if let client = serverViewModel.client {
                        await viewModel.refresh(using: client)
                    }
                }
                .navigationDestination(item: $selectedItemID) { itemID in
                    if let item = libraryViewModel.item(for: itemID) {
                        MediaDetailView(item: item)
                            .navigationTransition(.zoom(sourceID: zoomSourceID ?? item.zoomTransitionID(), in: zoomTransition))
                    }
                }
                .navigationDestination(item: $selectedStat) { stat in
                    statResultsView(for: stat)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("Home")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                        .fixedSize()
                        .shadow(color: .black.opacity(0.45), radius: 6, y: 1)
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarItem(placement: .topBarTrailing) {
                    if showsTrailerHero {
                        Button {
                            isTrailerMuted.toggle()
                        } label: {
                            Image(systemName: isTrailerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.mainOpp)
                                .frame(width: 32, height: 32)
                                .background(.ultraThinMaterial, in: Circle())
                                .shadow(color: .black.opacity(0.25), radius: 4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isTrailerMuted ? "Unmute trailer" : "Mute trailer")
                    }
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarItem(placement: .topBarTrailing) {
                    ProfileAvatarButton()
                        .shadow(color: .black.opacity(0.35), radius: 6)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .background(Color.bg.ignoresSafeArea())
        }
        .background(Color.bg.ignoresSafeArea())
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateGeometry(geo) }
                    .onChange(of: geo.size) { _, _ in updateGeometry(geo) }
                    .onChange(of: geo.safeAreaInsets.top) { _, _ in updateGeometry(geo) }
            }
        }
    }

    private func updateGeometry(_ geo: GeometryProxy) {
        screenWidth = geo.size.width
        screenHeight = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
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
