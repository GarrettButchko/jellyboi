//
//  AppSessionCoordinator.swift
//  JellyBoi
//

import Foundation
import JellyfinAPI
import LoggingKit
import Observation

@MainActor
@Observable
final class AppSessionCoordinator {

    private(set) var isOffline: Bool = false

    @ObservationIgnored
    private var isRestoringSession: Bool = false

    @ObservationIgnored
    private var connectivityTask: Task<Void, Never>?

    private let serverViewModel: ServerViewModel
    private let libraryViewModel: LibraryViewModel
    private let playbackManager: PlaybackManager
    private let downloadManager: DownloadManager
    private let networkMonitor: NetworkMonitor
    private let realtimeService: RealtimeService
    private let horizontalScrollStore: HorizontalScrollPositionStore

    init(
        serverViewModel: ServerViewModel,
        libraryViewModel: LibraryViewModel,
        playbackManager: PlaybackManager,
        downloadManager: DownloadManager,
        networkMonitor: NetworkMonitor,
        realtimeService: RealtimeService,
        horizontalScrollStore: HorizontalScrollPositionStore
    ) {
        self.serverViewModel = serverViewModel
        self.libraryViewModel = libraryViewModel
        self.playbackManager = playbackManager
        self.downloadManager = downloadManager
        self.networkMonitor = networkMonitor
        self.realtimeService = realtimeService
        self.horizontalScrollStore = horizontalScrollStore
    }

    func start() async {
        startConnectivityObservation()
        guard serverViewModel.isSignedIn else { return }
        await handleSessionRestore()
    }

    func stop() {
        connectivityTask?.cancel()
        connectivityTask = nil
        realtimeService.stop()
    }

    func handleScenePhaseActive() async {
        let connected = await networkMonitor.checkConnection()
        if !connected && !isOffline {
            isOffline = true
        }
    }

    func handleSignInStateChanged(isSignedIn: Bool) {
        if !isSignedIn {
            realtimeService.stop()
            horizontalScrollStore.reset()
        }
    }

    func signOut() {
        playbackManager.stop()
        realtimeService.stop()
        serverViewModel.signOut()
        libraryViewModel.clearSessionData()
        horizontalScrollStore.reset()
        isOffline = false
    }

    @discardableResult
    func handleSessionRestore() async -> Bool {
        guard !isRestoringSession else { return !isOffline }
        isRestoringSession = true
        defer { isRestoringSession = false }

        let result = await serverViewModel.restoreSession()
        switch result {
        case .success:
            networkMonitor.setConnected(true)
            if let client = serverViewModel.client {
                let userID = serverViewModel.currentUser?.id
                playbackManager.client = client
                playbackManager.userID = userID
                downloadManager.client = client
                Task {
                    await libraryViewModel.load(using: client, userID: userID)
                }
                startRealtime(client: client, userID: userID)
            }
            isOffline = false
            return true

        case .offline:
            if let client = serverViewModel.client {
                playbackManager.client = client
                downloadManager.client = client
            }
            isOffline = true
            return false

        case .unauthenticated:
            realtimeService.stop()
            serverViewModel.signOut()
            libraryViewModel.clearSessionData()
            horizontalScrollStore.reset()
            return false
        }
    }

    private func startConnectivityObservation() {
        connectivityTask?.cancel()
        let monitor = networkMonitor
        connectivityTask = Task { @MainActor [weak self, monitor] in
            for await connected in monitor.connectivityStream() {
                guard let self, !Task.isCancelled else { break }
                AppLogger.info("AppSessionCoordinator observed connectivity change: connected=\(connected)")
                if !connected {
                    self.isOffline = true
                } else if self.serverViewModel.isSignedIn {
                    await self.handleSessionRestore()
                }
            }
        }
    }

    /// Keeps the socket pointed at the current server and refreshes the library after a scan.
    private func startRealtime(client: JellyfinClient, userID: String?) {
        realtimeService.onUserDataReceived = { [weak serverViewModel] dtos in
            serverViewModel?.applyUserData(dtos)
        }
        realtimeService.onLibraryChanged = { [weak libraryViewModel, weak serverViewModel] in
            guard let libraryViewModel,
                  let serverViewModel,
                  let client = serverViewModel.client else { return }

            Task {
                await libraryViewModel.refresh(using: client, userID: serverViewModel.currentUser?.id)
            }
        }
        realtimeService.start(client: client, userID: userID)
    }
}
