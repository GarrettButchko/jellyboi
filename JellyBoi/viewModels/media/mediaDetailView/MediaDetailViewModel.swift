//
//  MediaDetailViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/19/26.
//

import CoreGraphics
import Foundation
import Get
import JellyfinAPI
import Observation

// MARK: - MediaDetailViewModel

public enum DetailSectionStatus: Equatable, Hashable, Sendable {
    case idle
    case loading
    case loaded
    case empty

    public var isLoading: Bool { self == .loading }
    public var isLoaded: Bool { self == .loaded }
    public var isEmpty: Bool { self == .empty }
    public var isIdle: Bool { self == .idle }
    public var isResolved: Bool { isLoaded || isEmpty }
}

@MainActor
@Observable
class MediaDetailViewModel {

    // MARK: - State

    var itemType: ItemType = .none
    var detailedItem: BaseItemDto?
    var sourceItem: BaseItemDto?
    var sourceItemId: String?

    // MARK: - Consolidated Loading Status Enums

    /// Single source of truth for the primary metadata of this screen: `.loading` from the moment
    /// the screen is created until the details resolve (fetched, reused, or served offline).
    var collectionStatus: DetailSectionStatus = .idle
    var playlistStatus: DetailSectionStatus = .idle
    var episodesStatus: DetailSectionStatus = .idle
    var primaryDetailsStatus: DetailSectionStatus = .idle
    var secondaryStatus: DetailSectionStatus = .idle

    var collectionItems: [String] = []
    var playlistEntries: [BaseItemDto] = []
    var episodes: [String] = []
    var cast: [BaseItemPerson] = []
    var specialFeatures: [String] = []
    var similarItems: [String] = []
    var seasons: [BaseItemDto] = []

    var selectedSeasonIndex: Int = 0
    var scrolledEpisodeID: String?
    var hasInitialEpisodeScrolled: Bool = false
    @ObservationIgnored
    var hasUserScrolledEpisodes: Bool = false

    var heroAspectRatio: CGFloat = MediaAspectRatio.poster
    var hasDetectedBitmapRatio = false
    var isUsingWideTitlePoster = false
    @ObservationIgnored
    private var lastDetectedWideTitlePoster: Bool? = nil
    var mediaSources: [MediaSourceInfo] = []
    var selectedMediaSourceID: String?
    var selectedAudioStreamIndex: Int?
    var selectedSubtitleStreamIndex: Int? = -1

    var playlistItems: [String] {
        playlistEntries.compactMap(\.id)
    }

    /// True once the item details for this screen have been resolved (fetched, reused, or served
    /// offline). The base item handed to the screen only carries a partial copy of the metadata,
    /// so sections that depend on the full item wait for this before rendering real content.
    var hasResolvedItemDetails: Bool {
        primaryDetailsStatus.isResolved
    }

    // MARK: - Dependencies (Injected)

    let library: LibraryViewModel
    let downloadManager: DownloadManager
    let playbackManager: PlaybackManager
    let networkMonitor: NetworkMonitor
    let eventBus: MediaEventBus
    let repository: any MediaDetailRepositoryProtocol
    weak var client: JellyfinClient?
    weak var serverViewModel: ServerViewModel?
    #if DEBUG
    private let debugSettings: DebugSettings?
    #endif

    // MARK: - Server User Data

    /// Applies server-reported user data and domain events so this screen stays synchronized without NotificationCenter.
    @ObservationIgnored
    private var eventTask: Task<Void, Never>?

    // MARK: - Playback Options Sheet State
    var selectedMaxBitrate: Int?
    var isLoadingPlaybackOptions = false
    var hasCustomPlaybackOptions: Bool = false

    // MARK: - Alert State
    var seriesAlertAction: SeriesConfirmationAlert?
    var downloadAlertAction: DownloadAlertAction?

    // MARK: - Initialization

    #if DEBUG
    init(
        item: String,
        itemType: ItemType? = nil,
        fallbackItem: BaseItemDto? = nil,
        library: LibraryViewModel,
        downloadManager: DownloadManager,
        playbackManager: PlaybackManager,
        networkMonitor: NetworkMonitor,
        eventBus: MediaEventBus,
        repository: any MediaDetailRepositoryProtocol = LiveMediaDetailRepository(),
        serverViewModel: ServerViewModel? = nil,
        debugSettings: DebugSettings? = nil
    ) {
        self.library = library
        self.downloadManager = downloadManager
        self.playbackManager = playbackManager
        self.networkMonitor = networkMonitor
        self.eventBus = eventBus
        self.repository = repository
        self.serverViewModel = serverViewModel
        self.client = serverViewModel?.client
        self.debugSettings = debugSettings
        configureInitialState(item: item, itemType: itemType, fallbackItem: fallbackItem)
        startEventSubscription()
    }
    #else
    init(
        item: String,
        itemType: ItemType? = nil,
        fallbackItem: BaseItemDto? = nil,
        library: LibraryViewModel,
        downloadManager: DownloadManager,
        playbackManager: PlaybackManager,
        networkMonitor: NetworkMonitor,
        eventBus: MediaEventBus,
        repository: any MediaDetailRepositoryProtocol = LiveMediaDetailRepository(),
        serverViewModel: ServerViewModel? = nil
    ) {
        self.library = library
        self.downloadManager = downloadManager
        self.playbackManager = playbackManager
        self.networkMonitor = networkMonitor
        self.eventBus = eventBus
        self.repository = repository
        self.serverViewModel = serverViewModel
        self.client = serverViewModel?.client
        configureInitialState(item: item, itemType: itemType, fallbackItem: fallbackItem)
        startEventSubscription()
    }
    #endif

    deinit {
        eventTask?.cancel()
    }

    private func configureInitialState(item: String, itemType: ItemType?, fallbackItem: BaseItemDto?) {
        self.sourceItemId = item
        if let item = self.library[item] ?? fallbackItem {
            self.sourceItem = item
            if let itemType {
                self.itemType = itemType
            } else if item.type == .episode {
                self.itemType = .episodeWithoutShow
            } else {
                self.itemType = .from(dtoKind: item.type)
            }

            let actors = (item.people ?? []).filter { $0.type == .actor }
            self.cast = (item.type != .boxSet && item.type != .playlist) ? actors : []

            // Primary Details Status
            self.primaryDetailsStatus = .loading

            if item.type == .boxSet {
                self.collectionItems = []
                self.collectionStatus = .loading
            } else {
                self.collectionItems = []
                self.collectionStatus = .empty
            }

            if item.type == .playlist {
                self.playlistEntries = []
                self.playlistStatus = .loading
            } else {
                self.playlistEntries = []
                self.playlistStatus = .empty
            }

            if item.type == .series {
                self.episodes = []
                self.episodesStatus = .loading
            } else {
                self.episodes = []
                self.episodesStatus = .empty
            }

            if item.type != .boxSet && item.type != .playlist && item.type != .episode {
                self.similarItems = []
                self.specialFeatures = []
                self.secondaryStatus = .loading
            } else {
                self.similarItems = []
                self.specialFeatures = []
                self.secondaryStatus = .empty
            }

            self.heroAspectRatio = item.imageAspectRatio
            if let sources = item.mediaSources, !sources.isEmpty {
                self.mediaSources = sources
                configureInitialStreamSelection()
            }
        }
    }

    private func startEventSubscription() {
        let bus = eventBus
        eventTask = Task { @MainActor [weak self, bus] in
            for await event in bus.events() {
                guard let self else { break }
                switch event {
                case .userDataChanged(let dtos):
                    self.applyUserData(dtos)
                case .progressUpdated(let itemID, let positionTicks, let durationTicks):
                    self.handleProgressUpdated(itemID: itemID, positionTicks: positionTicks, totalTicks: durationTicks)
                case .containerContentsChanged(let containerID):
                    await self.handleContainerContentsChanged(containerID: containerID)
                }
            }
        }
    }

    private func handleContainerContentsChanged(containerID: String) async {
        guard containerID == displayItem?.id,
              let activeClient = self.client ?? serverViewModel?.client else { return }
        let userID = serverViewModel?.currentUser?.id
        if displayItem?.type == .boxSet {
            await loadCollectionItems(client: activeClient, userID: userID)
        } else if displayItem?.type == .playlist {
            await loadPlaylistItems(client: activeClient, userID: userID)
        }
    }

    /// Writes server-reported user data into every item this screen is holding.
    ///
    /// Reset, favorite, and progress changes all arrive from the server, so nothing here infers
    /// watch state locally.
    func applyUserData(_ dtos: [UserItemDataDto]) {
        for dto in dtos {
            let itemID = dto.itemID ?? dto.key
            mutateMatchingItems(itemID: itemID) { $0.userData = dto }
        }
    }

    func mutateMatchingItems(itemID: String, includeDisplayMismatch: Bool = true, mutation: (inout BaseItemDto) -> Void) {
        if includeDisplayMismatch || itemID == displayItem?.id {
            if detailedItem?.id == itemID, var item = detailedItem {
                mutation(&item)
                detailedItem = item
            }
            if sourceItem?.id == itemID, var item = sourceItem {
                mutation(&item)
                sourceItem = item
            }
        }
        for idx in playlistEntries.indices where playlistEntries[idx].id == itemID {
            mutation(&playlistEntries[idx])
        }
    }

    // MARK: - Item Presentation

    var displayItem: BaseItemDto? {
        detailedItem ?? sourceItem
    }

    var shouldShowOptionsButton: Bool {
        guard let currentItem = displayItem else { return true }
        return currentItem.type != .boxSet && currentItem.type != .playlist && currentItem.type != .series
    }

    var isPlayDisabled: Bool {
        guard let currentItem = displayItem else { return false }
        if currentItem.type == .boxSet {
            return collectionStatus.isLoading || collectionItems.isEmpty
        }
        if currentItem.type == .playlist {
            return playlistStatus.isLoading || playlistItems.isEmpty
        }
        return false
    }

    var shouldShowSeriesButton: Bool {
        guard itemType == .episodeWithoutShow && displayItem?.type == .episode else { return false }
        return parentSeries != nil
    }

    var parentSeries: BaseItemDto? {
        library.parentSeriesItem(for: displayItem)
    }

    var hasExtraInfo: Bool {
        guard let item = displayItem else { return false }
        let people = item.people ?? []
        return !(item.genres ?? []).isEmpty
            || !people.filter({ $0.type == .director }).isEmpty
            || !people.filter({ $0.type == .writer }).isEmpty
            || !(item.studios ?? []).isEmpty
    }

    func episodeSeasonTitle() -> String? {
        guard let item = displayItem, item.type == .episode else { return nil }
        if let seasonName = item.seasonName, !seasonName.isEmpty {
            return seasonName
        }
        if let seasonNum = item.parentIndexNumber {
            return "Season \(seasonNum)"
        }
        if let show = parentSeries {
            return show.name
        }
        return nil
    }

    // MARK: - Favorites

    var isFavorite: Bool {
        displayItem?.isFavorite ?? false
    }

    func toggleFavorite() {
        guard let serverViewModel, let itemID = displayItem?.id else { return }
        let isFavorite = !(displayItem?.isFavorite ?? false)
        detailedItem?.isFavorite = isFavorite
        sourceItem?.isFavorite = isFavorite
        Task {
            _ = await serverViewModel.setFavorite(isFavorite, forItemID: itemID)
        }
    }

    // MARK: - Debug Visibility Flags

    #if DEBUG
    var isOverviewHidden: Bool { debugSettings?.hideOverview ?? false }
    var isCastHidden: Bool { debugSettings?.hideCastAndCrew ?? false }
    var isEpisodesHidden: Bool { debugSettings?.hideEpisodes ?? false }
    var areTagsHidden: Bool { debugSettings?.hideTags ?? false }
    var areSimilarItemsHidden: Bool { debugSettings?.hideSimilarItems ?? false }
    var isSpecialFeaturesHidden: Bool { debugSettings?.hideSpecialFeatures ?? false }
    #else
    var isOverviewHidden: Bool { false }
    var isCastHidden: Bool { false }
    var isEpisodesHidden: Bool { false }
    var areTagsHidden: Bool { false }
    var areSimilarItemsHidden: Bool { false }
    var isSpecialFeaturesHidden: Bool { false }
    #endif

    // MARK: - Images & Aspect Ratio

    func updateHeroAspectRatio(from size: CGSize, forWideTitlePoster: Bool = false) {
        guard size.height > 0 else { return }
        let ratio = size.width / size.height
        isUsingWideTitlePoster = forWideTitlePoster
        lastDetectedWideTitlePoster = forWideTitlePoster
        hasDetectedBitmapRatio = true
        if abs(heroAspectRatio - ratio) > 0.005 {
            heroAspectRatio = ratio
        }
    }

    func setUsingWideTitlePoster(_ isWide: Bool, for item: BaseItemDto?) {
        guard isUsingWideTitlePoster != isWide else { return }
        isUsingWideTitlePoster = isWide
        if lastDetectedWideTitlePoster != isWide {
            hasDetectedBitmapRatio = false
            heroAspectRatio = isWide ? MediaAspectRatio.thumbnail : (item?.imageAspectRatio ?? MediaAspectRatio.poster)
        }
    }

    func cacheItems(_ items: [BaseItemDto], overwriteExisting: Bool = true) {
        for item in items {
            guard let id = item.id else { continue }
            if overwriteExisting || library[id] == nil {
                library[id] = item
            }
        }
    }

    // MARK: - Loading Orchestrator

    func load(
        client: JellyfinClient,
        userID: String?,
        serverViewModel: ServerViewModel? = nil
    ) async {
        self.client = client
        if let serverViewModel {
            self.serverViewModel = serverViewModel
        }

        let baseItem = sourceItem ?? BaseItemDto()
        let itemID = baseItem.id ?? (sourceItemId ?? "")
        let currentItem = library[itemID] ?? baseItem
        self.sourceItem = currentItem
        self.hasInitialEpisodeScrolled = false
        self.hasUserScrolledEpisodes = false
        self.scrolledEpisodeID = nil
        self.hasCustomPlaybackOptions = false

        let isSeries = currentItem.type == .series
        let isBoxSet = currentItem.type == .boxSet
        let isPlaylist = currentItem.type == .playlist
        let isEpisode = currentItem.type == .episode

        if !networkMonitor.isConnected {
            self.detailedItem = currentItem
            self.primaryDetailsStatus = .loaded
            self.cast = (currentItem.people ?? []).filter { $0.type == .actor }

            if let sources = currentItem.mediaSources, !sources.isEmpty {
                self.mediaSources = sources
                configureInitialStreamSelection()
            }

            if isSeries {
                let downloadedEps = downloadManager.downloadedEpisodes
                    .filter { $0.resolvedSeriesID == itemID }
                    .sortedBySeasonAndEpisode()
                cacheItems(downloadedEps)
                self.episodes = downloadedEps.compactMap(\.id)
                self.episodesStatus = downloadedEps.isEmpty ? .empty : .loaded
                self.seasons = Self.deriveSeasons(from: downloadedEps, seriesID: itemID)
            } else {
                self.episodes = []
                self.episodesStatus = .empty
            }

            self.specialFeatures = []
            self.similarItems = []
            self.secondaryStatus = .empty

            if isBoxSet {
                let downloadedIDs = offlineGroupChildIDs(for: itemID)
                self.collectionItems = downloadedIDs
                self.collectionStatus = downloadedIDs.isEmpty ? .empty : .loaded
            } else {
                self.collectionItems = []
                self.collectionStatus = .empty
            }

            if isPlaylist {
                let downloadedEntries = offlineGroupChildIDs(for: itemID).compactMap { library[$0] }
                self.playlistEntries = downloadedEntries
                self.playlistStatus = downloadedEntries.isEmpty ? .empty : .loaded
            } else {
                self.playlistEntries = []
                self.playlistStatus = .empty
            }
            return
        }

        // STAGE 1 & 2 in parallel: Fetch essential details and series/collections concurrently
        let actors = (currentItem.people ?? []).filter { $0.type == .actor }
        let hasCompleteDetails = !actors.isEmpty && !(currentItem.overview ?? "").isEmpty

        async let fetchedItemTask: BaseItemDto? = {
            guard !hasCompleteDetails else { return nil }
            return await repository.fetchItem(itemID: itemID, client: client, userID: userID)
        }()

        async let seriesOrCollectionTask: Void = { @MainActor in
            if isSeries {
                await loadSeasonsAndEpisodes(client: client, userID: userID)
            } else {
                self.episodes = []
                self.episodesStatus = .empty
                if isBoxSet {
                    await loadCollectionItems(client: client, userID: userID)
                } else if isPlaylist {
                    await loadPlaylistItems(client: client, userID: userID)
                } else if isEpisode {
                    await loadParentSeries(client: client, userID: userID)
                }
            }
        }()

        let fetchedItem = await fetchedItemTask
        guard !Task.isCancelled else { return }

        let activeItem = fetchedItem ?? currentItem
        if let fetchedItem {
            library[itemID] = fetchedItem
            self.detailedItem = fetchedItem

            if let sources = activeItem.mediaSources, !sources.isEmpty {
                self.mediaSources = sources
                configureInitialStreamSelection()
            }

            if !isUsingWideTitlePoster, !hasDetectedBitmapRatio, let ratio = activeItem.primaryImageAspectRatio, ratio > 0 {
                let newRatio = CGFloat(ratio)
                if abs(heroAspectRatio - newRatio) > 0.02 {
                    heroAspectRatio = newRatio
                }
            }
        }

        self.cast = (isBoxSet || isPlaylist) ? [] : (activeItem.people ?? []).filter { $0.type == .actor }
        self.primaryDetailsStatus = .loaded

        _ = await seriesOrCollectionTask
        guard !Task.isCancelled else { return }

        // STAGE 3: Secondary below-the-fold content (Similar items & Special features)
        if !isBoxSet && !isPlaylist && !isEpisode {
            let specialCount = displayItem?.specialFeatureCount ?? 0
            async let similarFetch = loadSimilarItems(itemID: itemID, client: client, userID: userID)
            async let featuresFetch: [String] = specialCount == 0
                ? []
                : loadSpecialFeatures(itemID: itemID, client: client, userID: userID)

            let (similar, features) = await (similarFetch, featuresFetch)
            guard !Task.isCancelled else { return }

            self.similarItems = similar
            self.specialFeatures = features
            self.secondaryStatus = (similar.isEmpty && features.isEmpty) ? .empty : .loaded
        } else {
            self.similarItems = []
            self.specialFeatures = []
            self.secondaryStatus = .empty
        }
    }

    // MARK: - Similar Items & Special Features

    func loadSimilarItems(itemID: String, client: JellyfinClient, userID: String?) async -> [String] {
        let result = await repository.fetchSimilarItems(itemID: itemID, client: client, userID: userID)
        cacheItems(result, overwriteExisting: false)
        return result.compactMap(\.id)
    }

    func loadSpecialFeatures(itemID: String, client: JellyfinClient, userID: String?) async -> [String] {
        let result = await repository.fetchSpecialFeatures(itemID: itemID, client: client, userID: userID)
        cacheItems(result)
        return result.compactMap(\.id)
    }

    // MARK: - Parent Series

    func loadParentSeries(client: JellyfinClient, userID: String?) async {
        guard let seriesID = sourceItem?.seriesID else { return }
        if library[seriesID] != nil {
            return
        }
        if let fetched = await repository.fetchItem(itemID: seriesID, client: client, userID: userID) {
            guard !Task.isCancelled else { return }
            library[seriesID] = fetched
        }
    }

    private func offlineGroupChildIDs(for groupID: String) -> [String] {
        guard let entry = downloadManager.queue.first(where: { $0.id == groupID && $0.isGroup }) else {
            return []
        }
        return entry.leaves
            .map(\.id)
            .filter { downloadManager.isDownloaded(id: $0) }
    }
}
