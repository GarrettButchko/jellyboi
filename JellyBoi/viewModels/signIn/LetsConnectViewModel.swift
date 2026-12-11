//
//  LetsConnectViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/21/26.
//

import Foundation
import Observation
import JellyfinAPI

@Observable
@MainActor
class LetsConnectViewModel {

    enum ServerCheckState: Equatable {
        case idle
        case checking
        case verified(name: String)
        case failed(String)
    }

    var discoveredServers: [JellyfinClient.PublicServer] = []
    var isSearching = false
    var serverCheckState: ServerCheckState = .idle
    private(set) var verifiedURL: URL?

    private var discoveryTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?

    private let repository: any ServerDiscoveryRepositoryProtocol
    private let isMock: Bool

    init(
        repository: any ServerDiscoveryRepositoryProtocol = LiveServerDiscoveryRepository(),
        mockServers: [JellyfinClient.PublicServer] = []
    ) {
        self.repository = repository
        discoveredServers = mockServers
        isMock = !mockServers.isEmpty
    }

    // MARK: - Discovery

    func startDiscovery() {
        guard !isMock else { return }
        discoveryTask?.cancel()
        discoveredServers = []
        isSearching = true

        discoveryTask = Task {
            do {
                for try await server in repository.discoverServers(duration: .seconds(5)) {
                    if !discoveredServers.contains(server) {
                        discoveredServers.append(server)
                    }
                }
            } catch {}
            isSearching = false
        }
    }

    func stopDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = nil
        isSearching = false
    }

    // MARK: - Server URL Check

    /// Call whenever the URL field changes. Debounces and hits /System/Info/Public.
    func scheduleServerCheck(urlString: String) {
        checkTask?.cancel()
        serverCheckState = .idle
        verifiedURL = nil

        guard let url = URL(string: urlString),
              let scheme = url.scheme, (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else { return }

        serverCheckState = .checking

        checkTask = Task {
            // Debounce — wait for the user to stop typing
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }

            await checkServer(url: url)
        }
    }

    private func checkServer(url: URL) async {
        do {
            let serverName = try await repository.verifyServer(at: url)
            guard !Task.isCancelled else { return }
            serverCheckState = .verified(name: serverName)
            verifiedURL = url
        } catch {
            guard !Task.isCancelled else { return }
            serverCheckState = .failed("Couldn't reach a Jellyfin server at this URL")
            verifiedURL = nil
        }
    }
}
