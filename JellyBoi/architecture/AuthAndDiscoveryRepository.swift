//
//  AuthAndDiscoveryRepository.swift
//  JellyBoi
//

import Foundation
import JellyfinAPI

// MARK: - Auth Repository

enum AuthQuickConnectEvent: Sendable {
    case polling(code: String)
    case authenticated(secret: String)
}

struct AuthSignInOutput: @unchecked Sendable {
    let token: String
    let user: UserDto?
}

protocol AuthRepositoryProtocol: Sendable {
    func hasStoredSession() -> Bool
    func readStoredSession() -> StoredSession?
    func saveSession(_ session: StoredSession)
    func deleteSession()
    func makeClient(url: URL, accessToken: String?) -> JellyfinClient
    func fetchCurrentUser(using client: JellyfinClient) async throws -> UserDto
    func signIn(using client: JellyfinClient, username: String, password: String) async throws -> AuthSignInOutput
    func quickConnectEvents(using client: JellyfinClient) -> AsyncThrowingStream<AuthQuickConnectEvent, Error>
    func signIn(using client: JellyfinClient, quickConnectSecret: String) async throws -> AuthSignInOutput
}

struct LiveAuthRepository: AuthRepositoryProtocol {
    func hasStoredSession() -> Bool {
        KeychainStore.read(StoredSession.self, for: storedSessionKeychainKey) != nil
    }

    func readStoredSession() -> StoredSession? {
        KeychainStore.read(StoredSession.self, for: storedSessionKeychainKey)
    }

    func saveSession(_ session: StoredSession) {
        KeychainStore.save(session, for: storedSessionKeychainKey)
    }

    func deleteSession() {
        KeychainStore.delete(for: storedSessionKeychainKey)
    }

    func makeClient(url: URL, accessToken: String? = nil) -> JellyfinClient {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return JellyfinClient(configuration: .init(
            url: url,
            accessToken: accessToken,
            client: "JellyBoi",
            deviceName: PlatformDevice.name,
            deviceID: PlatformDevice.identifier,
            version: appVersion
        ))
    }

    func fetchCurrentUser(using client: JellyfinClient) async throws -> UserDto {
        try await client.fetchCurrentUser()
    }

    func signIn(using client: JellyfinClient, username: String, password: String) async throws -> AuthSignInOutput {
        let result = try await client.signIn(username: username, password: password)
        guard let token = result.accessToken else {
            throw AuthRepositoryError.missingAccessToken
        }
        return AuthSignInOutput(token: token, user: result.user)
    }

    func quickConnectEvents(using client: JellyfinClient) -> AsyncThrowingStream<AuthQuickConnectEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in client.quickConnect.connect() {
                        switch event {
                        case .polling(let code):
                            continuation.yield(.polling(code: code))
                        case .authenticated(let secret):
                            continuation.yield(.authenticated(secret: secret))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func signIn(using client: JellyfinClient, quickConnectSecret: String) async throws -> AuthSignInOutput {
        let result = try await client.signIn(quickConnectSecret: quickConnectSecret)
        guard let token = result.accessToken else {
            throw AuthRepositoryError.missingAccessToken
        }
        return AuthSignInOutput(token: token, user: result.user)
    }
}

enum AuthRepositoryError: Error {
    case missingAccessToken
}

// MARK: - Server Discovery Repository

enum ServerDiscoveryError: Error {
    case unreachable
}

protocol ServerDiscoveryRepositoryProtocol: Sendable {
    func discoverServers(duration: Duration) -> AsyncThrowingStream<JellyfinClient.PublicServer, Error>
    func verifyServer(at url: URL) async throws -> String
}

struct LiveServerDiscoveryRepository: ServerDiscoveryRepositoryProtocol {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    private struct PublicInfoResponse: Decodable {
        let serverName: String?

        enum CodingKeys: String, CodingKey {
            case serverName = "ServerName"
        }
    }

    func discoverServers(duration: Duration) -> AsyncThrowingStream<JellyfinClient.PublicServer, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await server in JellyfinClient.discover(duration: duration) {
                        continuation.yield(server)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func verifyServer(at url: URL) async throws -> String {
        let endpoint = url.appendingPathComponent("/System/Info/Public")
        let (data, response) = try await session.data(from: endpoint)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ServerDiscoveryError.unreachable
        }
        let info = try JSONDecoder().decode(PublicInfoResponse.self, from: data)
        return info.serverName ?? url.host ?? "Jellyfin Server"
    }
}
