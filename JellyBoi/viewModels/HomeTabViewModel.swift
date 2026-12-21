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

    private let library: LibraryViewModel
    private let clientProvider: @MainActor () -> JellyfinClient?
    #if DEBUG
    private let debugSettings: DebugSettings?
    #endif

    #if DEBUG
    init(
        library: LibraryViewModel,
        debugSettings: DebugSettings? = nil,
        clientProvider: @escaping @MainActor () -> JellyfinClient?
    ) {
        self.library = library
        self.debugSettings = debugSettings
        self.clientProvider = clientProvider
    }
    #else
    init(
        library: LibraryViewModel,
        clientProvider: @escaping @MainActor () -> JellyfinClient?
    ) {
        self.library = library
        self.clientProvider = clientProvider
    }
    #endif

    var movieIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true { return [] }
        #endif
        return library.movieIDs
    }
    var tvShowIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true { return [] }
        #endif
        return library.tvShowIDs
    }
    var episodeIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true { return [] }
        #endif
        return library.episodeIDs
    }
    var recommendedIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true || debugSettings?.hideTopRated == true { return [] }
        #endif
        return library.recommendedIDs
    }
    var recentlyAddedMovieIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true || debugSettings?.hideRecentlyAddedMovies == true { return [] }
        #endif
        return library.recentlyAddedMovieIDs
    }
    var recentlyAddedShowIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true || debugSettings?.hideRecentlyAddedShows == true { return [] }
        #endif
        return library.recentlyAddedShowIDs
    }
    var inProgressMovieIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true || debugSettings?.hideContinueWatching == true { return [] }
        #endif
        return library.inProgressMovieIDs
    }
    var resumeShowIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true || debugSettings?.hideContinueShows == true { return [] }
        #endif
        return library.resumeShowIDs
    }
    var favoriteIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true { return [] }
        #endif
        return library.favoriteIDs
    }
    var completedMovieIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true { return [] }
        #endif
        return library.completedMovieIDs
    }

    var tvSeriesCount: Int { library.tvSeriesCount }
    var episodeCount: Int { library.episodeCount }
    var favoritesCount: Int { library.favoritesCount }
    var completedCount: Int { library.completedCount }

    var errorMessage: String? {
        #if DEBUG
        if debugSettings?.simulateLibraryError == true { return "Debug: Simulated library connection error" }
        #endif
        return library.errorMessage
    }
    var isLibraryEmpty: Bool {
        #if DEBUG
        if debugSettings?.simulateEmptyLibrary == true { return true }
        #endif
        return library.isLibraryEmpty
    }

    // MARK: - Hero Carousel Composition & State

    /// Item IDs shown in the Home hero carousel. Precomputed by LibraryViewModel
    /// as a random selection of movies and TV shows from the library.
    var heroCarouselItemIDs: [String] {
        #if DEBUG
        if debugSettings?.hideAllHomeRows == true || debugSettings?.hideHeroCarousel == true { return [] }
        #endif
        return library.heroCarouselItemIDs
    }

    /// Preserved hero slide index so that navigating to another view and back
    /// does not reset the hero back to the first slide.
    @ObservationIgnored
    var heroCarouselIndex: Int? = nil

    func item(for id: String) -> BaseItemDto? {
        library.item(for: id)
    }

    func load(using client: JellyfinClient? = nil) async {
        guard let client = client ?? clientProvider() else { return }
        await library.load(using: client)
    }

    func refresh(using client: JellyfinClient? = nil) async {
        guard let client = client ?? clientProvider() else { return }
        await library.refresh(using: client)
    }
}
