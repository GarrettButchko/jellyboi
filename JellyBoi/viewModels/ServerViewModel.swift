//
//  ServerViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/22/26.
//

import Foundation
import Observation
import Get
import JellyfinAPI
import LoggingKit

@Observable
@MainActor
class ServerViewModel {

    var isSignedIn: Bool
    var serverURL: URL?
    var serverName: String?
    var serverVersion: String?
    var isConnected: Bool { client != nil }
    var isOnline: Bool { client != nil && networkMonitor.isConnected }
    private(set) var client: JellyfinClient?
    var currentUser: UserDto?

    private let authRepository: any AuthRepositoryProtocol
    private let actionsRepository: any MediaActionsRepositoryProtocol
    private let networkMonitor: NetworkMonitor
    private let eventBus: MediaEventBus

    func canOrganize(_ item: BaseItemDto?) -> Bool {
        isOnline && item?.canOrganizeInLibrary == true
    }

    init(
        authRepository: any AuthRepositoryProtocol = LiveAuthRepository(),
        actionsRepository: any MediaActionsRepositoryProtocol = LiveMediaActionsRepository(),
        networkMonitor: NetworkMonitor,
        eventBus: MediaEventBus
    ) {
        self.authRepository = authRepository
        self.actionsRepository = actionsRepository
        self.networkMonitor = networkMonitor
        self.eventBus = eventBus
        self.isSignedIn = authRepository.hasStoredSession()
    }

    enum SessionRestoreResult {
        case success
        case offline
        case unauthenticated
    }

    var profileImageURL: URL? {
        guard let client,
              let userID = currentUser?.id,
              currentUser?.primaryImageTag != nil
        else { return nil }
        return client.userImageURL(userID: userID)
    }

    func setServer(url: URL, name: String) {
        serverURL = url
        serverName = name
        client = authRepository.makeClient(url: url, accessToken: nil)
    }

    func saveSession(token: String) {
        guard let url = serverURL, let name = serverName else { return }
        authRepository.saveSession(StoredSession(token: token, serverURL: url, serverName: name))
    }

    func completeSignIn() {
        isSignedIn = true
    }

    func signOut() {
        authRepository.deleteSession()
        isSignedIn = false
        client = nil
        currentUser = nil
        serverURL = nil
        serverName = nil
        serverVersion = nil
    }

    /// Restores a previous session from the keychain.
    /// Returns `.success` if successfully connected to server,
    /// `.offline` if stored session exists but network is offline or server unreachable,
    /// and `.unauthenticated` only if no session exists or server rejected credentials (401).
    @discardableResult
    func restoreSession() async -> SessionRestoreResult {
        guard let session = authRepository.readStoredSession() else {
            return .unauthenticated
        }

        let restoredClient = authRepository.makeClient(url: session.serverURL, accessToken: session.token)

        do {
            let user = try await authRepository.fetchCurrentUser(using: restoredClient)
            self.serverURL = session.serverURL
            self.serverName = session.serverName
            self.client = restoredClient
            self.currentUser = user
            return .success
        } catch let apiError as APIError {
            self.serverURL = session.serverURL
            self.serverName = session.serverName
            self.client = restoredClient
            if case .unacceptableStatusCode(let code) = apiError, code == 401 {
                AppLogger.warning("Session token rejected by server (401 Unauthorized)")
                return .unauthenticated
            }
            AppLogger.info("Server connection error: \(apiError.localizedDescription), using offline mode")
            return .offline
        } catch {
            self.serverURL = session.serverURL
            self.serverName = session.serverName
            self.client = restoredClient
            AppLogger.info("Network error restoring session (\(error.localizedDescription)), using offline mode")
            return .offline
        }
    }

    // MARK: - Progress Management

    /// Clears watch state for `item` and, for containers, its episodes.
    ///
    /// Nothing is cleared locally before the request. The server's `UserItemDataDto` responses are
    /// published through `MediaEventBus` and every local copy applies those values, so a
    /// failed request leaves the UI untouched instead of silently disagreeing with the server.
    ///
    /// - Returns: `true` when every request succeeded.
    @discardableResult
    func resetProgress(for item: BaseItemDto, episodes: [BaseItemDto] = []) async -> Bool {
        guard let client, item.id != nil else { return false }
        let (dtos, allSucceeded) = await actionsRepository.resetProgress(
            for: item,
            episodes: episodes,
            client: client,
            userID: currentUser?.id
        )
        guard !dtos.isEmpty else { return false }
        broadcastUserData(dtos)
        return allSucceeded
    }

    // MARK: - Favorite Management

    @discardableResult
    func setFavorite(_ isFavorite: Bool, forItemID itemID: String) async -> UserItemDataDto? {
        guard let client else { return nil }
        let userID = currentUser?.id
        guard let userData = try? await actionsRepository.setFavorite(
            isFavorite,
            itemID: itemID,
            client: client,
            userID: userID
        ) else {
            return nil
        }
        broadcastUserData([userData])
        return userData
    }

    // MARK: - User Data Broadcasting

    /// Publishes user data pushed by the realtime socket.
    ///
    /// Socket messages carry complete `UserItemDataDto` snapshots, so applying them is the same
    /// operation as a REST response: one broadcast, and every local copy updates.
    func applyUserData(_ dtos: [UserItemDataDto]) {
        broadcastUserData(dtos)
    }

    /// Publishes server-reported user data. This is the single change event every local copy listens to.
    private func broadcastUserData(_ dtos: [UserItemDataDto]) {
        eventBus.publishUserData(dtos)
    }
}
