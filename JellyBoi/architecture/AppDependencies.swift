//
//  AppDependencies.swift
//  JellyBoi
//

import Foundation
import JellyfinAPI
import Observation

@MainActor
@Observable
final class AppDependencies {

    // MARK: - Core Services & State

    let eventBus: MediaEventBus
    let networkMonitor: NetworkMonitor
    let preferences: AppPreferences
    let logRecorder: AppLogRecorder
    let horizontalScrollStore: HorizontalScrollPositionStore

    #if DEBUG
    let debugSettings: DebugSettings
    let fpsMonitor: FPSMonitor
    #endif

    // MARK: - Repositories & Platform Services

    let authRepository: any AuthRepositoryProtocol
    let serverDiscoveryRepository: any ServerDiscoveryRepositoryProtocol
    let libraryRepository: any LibraryRepositoryProtocol
    let mediaActionsRepository: any MediaActionsRepositoryProtocol
    let mediaDetailRepository: any MediaDetailRepositoryProtocol
    let mediaOrganizationRepository: any MediaOrganizationRepositoryProtocol
    let castCrewRepository: any CastCrewRepositoryProtocol
    let artworkCache: any ArtworkCacheServiceProtocol
    let storageMetrics: any StorageMetricsServiceProtocol

    // MARK: - Long-Lived ViewModels & Coordinators

    let serverViewModel: ServerViewModel
    let libraryViewModel: LibraryViewModel
    let downloadManager: DownloadManager
    let playbackManager: PlaybackManager
    let realtimeService: RealtimeService
    let homeTabViewModel: HomeTabViewModel
    let mediaTabViewModel: MediaTabViewModel
    let searchTabViewModel: SearchTabViewModel
    let sessionCoordinator: AppSessionCoordinator

    init(registerActivePreferences: Bool = true) {
        let eventBus = MediaEventBus()
        let networkMonitor = NetworkMonitor()
        let preferences = AppPreferences(registerAsActive: registerActivePreferences)
        let logRecorder = AppLogRecorder()
        let horizontalScrollStore = HorizontalScrollPositionStore()

        #if DEBUG
        let debugSettings = DebugSettings()
        let fpsMonitor = FPSMonitor()
        #endif

        let authRepository = LiveAuthRepository()
        let serverDiscoveryRepository = LiveServerDiscoveryRepository()
        let libraryRepository = LiveLibraryRepository()
        let mediaActionsRepository = LiveMediaActionsRepository()
        let mediaDetailRepository = LiveMediaDetailRepository()
        let mediaOrganizationRepository = LiveMediaOrganizationRepository()
        let castCrewRepository = LiveCastCrewRepository()
        let artworkCache = LiveArtworkCacheService()
        let storageMetrics = LiveStorageMetricsService()

        let serverViewModel = ServerViewModel(
            authRepository: authRepository,
            actionsRepository: mediaActionsRepository,
            networkMonitor: networkMonitor,
            eventBus: eventBus
        )

        let libraryViewModel = LibraryViewModel(
            repository: libraryRepository,
            cacheStore: OfflineLibraryCacheStore(),
            artworkCache: artworkCache,
            eventBus: eventBus
        )

        let activityCoordinator = DownloadActivityCoordinator()
        let notificationManager = DownloadNotificationManager()

        #if DEBUG
        let downloadManager = DownloadManager(
            library: libraryViewModel,
            artworkCache: artworkCache,
            activityCoordinator: activityCoordinator,
            notificationManager: notificationManager,
            debugSettings: debugSettings
        )
        #else
        let downloadManager = DownloadManager(
            library: libraryViewModel,
            artworkCache: artworkCache,
            activityCoordinator: activityCoordinator,
            notificationManager: notificationManager
        )
        #endif

        let playbackManager = PlaybackManager(
            library: libraryViewModel,
            downloadManager: downloadManager,
            networkMonitor: networkMonitor,
            eventBus: eventBus
        )

        let realtimeService = RealtimeService()

        #if DEBUG
        let homeTabViewModel = HomeTabViewModel(
            library: libraryViewModel,
            debugSettings: debugSettings,
            clientProvider: { [weak serverViewModel] in serverViewModel?.client }
        )
        let mediaTabViewModel = MediaTabViewModel(
            library: libraryViewModel,
            downloadManager: downloadManager,
            debugSettings: debugSettings,
            clientProvider: { [weak serverViewModel] in serverViewModel?.client }
        )
        let searchTabViewModel = SearchTabViewModel(
            library: libraryViewModel,
            debugSettings: debugSettings
        )
        #else
        let homeTabViewModel = HomeTabViewModel(
            library: libraryViewModel,
            clientProvider: { [weak serverViewModel] in serverViewModel?.client }
        )
        let mediaTabViewModel = MediaTabViewModel(
            library: libraryViewModel,
            downloadManager: downloadManager,
            clientProvider: { [weak serverViewModel] in serverViewModel?.client }
        )
        let searchTabViewModel = SearchTabViewModel(
            library: libraryViewModel
        )
        #endif

        let sessionCoordinator = AppSessionCoordinator(
            serverViewModel: serverViewModel,
            libraryViewModel: libraryViewModel,
            playbackManager: playbackManager,
            downloadManager: downloadManager,
            networkMonitor: networkMonitor,
            realtimeService: realtimeService,
            horizontalScrollStore: horizontalScrollStore
        )

        self.eventBus = eventBus
        self.networkMonitor = networkMonitor
        self.preferences = preferences
        self.logRecorder = logRecorder
        self.horizontalScrollStore = horizontalScrollStore
        #if DEBUG
        self.debugSettings = debugSettings
        self.fpsMonitor = fpsMonitor
        #endif
        self.authRepository = authRepository
        self.serverDiscoveryRepository = serverDiscoveryRepository
        self.libraryRepository = libraryRepository
        self.mediaActionsRepository = mediaActionsRepository
        self.mediaDetailRepository = mediaDetailRepository
        self.mediaOrganizationRepository = mediaOrganizationRepository
        self.castCrewRepository = castCrewRepository
        self.artworkCache = artworkCache
        self.storageMetrics = storageMetrics
        self.serverViewModel = serverViewModel
        self.libraryViewModel = libraryViewModel
        self.downloadManager = downloadManager
        self.playbackManager = playbackManager
        self.realtimeService = realtimeService
        self.homeTabViewModel = homeTabViewModel
        self.mediaTabViewModel = mediaTabViewModel
        self.searchTabViewModel = searchTabViewModel
        self.sessionCoordinator = sessionCoordinator
    }

    // MARK: - ViewModel Factories

    func makeMediaDetailViewModel(
        itemID: String,
        itemType: ItemType? = nil,
        fallbackItem: BaseItemDto? = nil
    ) -> MediaDetailViewModel {
        #if DEBUG
        MediaDetailViewModel(
            item: itemID,
            itemType: itemType,
            fallbackItem: fallbackItem,
            library: libraryViewModel,
            downloadManager: downloadManager,
            playbackManager: playbackManager,
            networkMonitor: networkMonitor,
            eventBus: eventBus,
            repository: mediaDetailRepository,
            serverViewModel: serverViewModel,
            debugSettings: debugSettings
        )
        #else
        MediaDetailViewModel(
            item: itemID,
            itemType: itemType,
            fallbackItem: fallbackItem,
            library: libraryViewModel,
            downloadManager: downloadManager,
            playbackManager: playbackManager,
            networkMonitor: networkMonitor,
            eventBus: eventBus,
            repository: mediaDetailRepository,
            serverViewModel: serverViewModel
        )
        #endif
    }

    func makeCastCrewViewModel(person: BaseItemPerson) -> CastCrewViewModel {
        #if DEBUG
        CastCrewViewModel(
            person: person,
            repository: castCrewRepository,
            debugSettings: debugSettings,
            clientProvider: { [weak serverViewModel] in serverViewModel?.client },
            userIDProvider: { [weak serverViewModel] in serverViewModel?.currentUser?.id }
        )
        #else
        CastCrewViewModel(
            person: person,
            repository: castCrewRepository,
            clientProvider: { [weak serverViewModel] in serverViewModel?.client },
            userIDProvider: { [weak serverViewModel] in serverViewModel?.currentUser?.id }
        )
        #endif
    }

    func makeMediaOrganizationViewModel(sheet: MediaOrganizationSheet) -> MediaOrganizationViewModel {
        MediaOrganizationViewModel(
            sheet: sheet,
            repository: mediaOrganizationRepository,
            library: libraryViewModel,
            serverViewModel: serverViewModel,
            eventBus: eventBus
        )
    }

    func makeStorageSettingsViewModel() -> StorageSettingsViewModel {
        StorageSettingsViewModel(
            downloadManager: downloadManager,
            library: libraryViewModel,
            serverViewModel: serverViewModel,
            artworkCache: artworkCache,
            storageMetrics: storageMetrics
        )
    }

    func makeLetsConnectViewModel(mockServers: [JellyfinClient.PublicServer] = []) -> LetsConnectViewModel {
        LetsConnectViewModel(
            repository: serverDiscoveryRepository,
            mockServers: mockServers
        )
    }

    func makeServerSignInViewModel() -> ServerSignInViewModel {
        ServerSignInViewModel(authRepository: authRepository)
    }
}
