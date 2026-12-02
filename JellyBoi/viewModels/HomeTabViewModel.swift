//
//  HomeTabViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/24/26.
//

import Foundation
import Observation
import Get
import JellyfinAPI

@Observable
@MainActor
final class HomeTabViewModel {

    static let shared = HomeTabViewModel()

    private let library: LibraryViewModel

    init() {
        self.library = .shared
    }

    var movieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows { return [] }
        #endif
        return library.movieIDs
    }
    var tvShowIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows { return [] }
        #endif
        return library.tvShowIDs
    }
    var episodeIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows { return [] }
        #endif
        return library.episodeIDs
    }
    var recommendedIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideTopRated { return [] }
        #endif
        return library.recommendedIDs
    }
    var recentlyAddedMovieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideRecentlyAddedMovies { return [] }
        #endif
        return library.recentlyAddedMovieIDs
    }
    var recentlyAddedShowIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideRecentlyAddedShows { return [] }
        #endif
        return library.recentlyAddedShowIDs
    }
    var inProgressMovieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideContinueWatching { return [] }
        #endif
        return library.inProgressMovieIDs
    }
    var topWatchedMovieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideContinueWatching { return [] }
        #endif
        return library.topWatchedMovieIDs
    }
    var resumeShowIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideContinueShows { return [] }
        #endif
        return library.resumeShowIDs
    }
    var favoriteIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows { return [] }
        #endif
        return library.favoriteIDs
    }
    var completedMovieIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows { return [] }
        #endif
        return library.completedMovieIDs
    }

    var tvSeriesCount: Int { library.tvSeriesCount }
    var episodeCount: Int { library.episodeCount }
    var favoritesCount: Int { library.favoritesCount }
    var completedCount: Int { library.completedCount }

    var errorMessage: String? {
        #if DEBUG
        if DebugSettings.shared.simulateLibraryError { return "Debug: Simulated library connection error" }
        #endif
        return library.errorMessage
    }
    var isLibraryEmpty: Bool {
        #if DEBUG
        if DebugSettings.shared.simulateEmptyLibrary { return true }
        #endif
        return library.isLibraryEmpty
    }

    // MARK: - Trailer Hero Composition & State

    /// Item IDs shown in the Home trailer hero. Precomputed in background by
    /// LibraryViewModel as a random selection of items with local trailers.
    var trailerHeroItemIDs: [String] {
        #if DEBUG
        if DebugSettings.shared.hideAllHomeRows || DebugSettings.shared.hideTrailerHero { return [] }
        #endif
        return library.trailerHeroItemIDs
    }

    /// Preserved hero slide index so that navigating to another view and back
    /// does not reset the hero back to the first slide.
    @ObservationIgnored
    var trailerHeroIndex: Int? = nil

    func item(for id: String) -> BaseItemDto? {
        library.item(for: id)
    }

    func load(using client: JellyfinClient? = nil) async {
        guard let client = client ?? ServerViewModel.shared.client else { return }
        await library.load(using: client)
    }

    func refresh(using client: JellyfinClient? = nil) async {
        guard let client = client ?? ServerViewModel.shared.client else { return }
        await library.refresh(using: client)
    }
}
