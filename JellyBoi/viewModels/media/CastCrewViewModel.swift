//
//  CastCrewViewModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/22/26.
//

import Foundation
import Observation
import Get
import JellyfinAPI

@Observable
@MainActor
class CastCrewViewModel {

    let person: BaseItemPerson

    private(set) var detailedPerson: BaseItemDto?
    private(set) var mediaItems: [BaseItemDto] = []
    private(set) var episodeItems: [BaseItemDto] = []
    private(set) var isLoading: Bool = true

    private let repository: any CastCrewRepositoryProtocol
    private let clientProvider: @MainActor () -> JellyfinClient?
    private let userIDProvider: @MainActor () -> String?
    #if DEBUG
    private let debugSettings: DebugSettings?
    #endif

    #if DEBUG
    init(
        person: BaseItemPerson,
        repository: any CastCrewRepositoryProtocol = LiveCastCrewRepository(),
        debugSettings: DebugSettings? = nil,
        clientProvider: @escaping @MainActor () -> JellyfinClient?,
        userIDProvider: @escaping @MainActor () -> String?
    ) {
        self.person = person
        self.repository = repository
        self.debugSettings = debugSettings
        self.clientProvider = clientProvider
        self.userIDProvider = userIDProvider
    }
    #else
    init(
        person: BaseItemPerson,
        repository: any CastCrewRepositoryProtocol = LiveCastCrewRepository(),
        clientProvider: @escaping @MainActor () -> JellyfinClient?,
        userIDProvider: @escaping @MainActor () -> String?
    ) {
        self.person = person
        self.repository = repository
        self.clientProvider = clientProvider
        self.userIDProvider = userIDProvider
    }
    #endif

    var personName: String {
        detailedPerson?.name ?? person.name ?? "Cast & Crew"
    }

    var personRole: String? {
        if let role = person.role, !role.isEmpty {
            return role
        }
        return person.type?.rawValue
    }

    var overview: String? {
        detailedPerson?.overview
    }

    var birthDateFormatted: String? {
        guard let date = detailedPerson?.premiereDate else {
            if let year = detailedPerson?.productionYear {
                return "\(year)"
            }
            return nil
        }

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let dateString = formatter.string(from: date)

        if let endDate = detailedPerson?.endDate {
            let endYear = Calendar.current.component(.year, from: endDate)
            let birthYear = Calendar.current.component(.year, from: date)
            let age = endYear - birthYear
            if age > 0 {
                return "\(dateString) (died at \(age))"
            }
            return dateString
        } else {
            let calendar = Calendar.current
            let ageComponents = calendar.dateComponents([.year], from: date, to: Date())
            if let age = ageComponents.year, age > 0 {
                return "\(dateString) (\(age) years old)"
            }
            return dateString
        }
    }

    var birthPlaceFormatted: String? {
        if let locations = detailedPerson?.productionLocations, !locations.isEmpty {
            return locations.joined(separator: ", ")
        }
        return nil
    }

    func mapsURL(for location: String) -> URL? {
        guard let encoded = location.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "https://maps.apple.com/?q=\(encoded)")
    }

    func personImageURL() -> URL? {
        #if DEBUG
        if debugSettings?.hidePersonImage == true { return nil }
        #endif
        guard let activeClient = clientProvider() else { return nil }
        if let id = detailedPerson?.id ?? person.id {
            let tag = detailedPerson?.imageTags?["Primary"] ?? person.primaryImageTag
            return activeClient.itemImageURL(
                itemID: id,
                parameters: .poster(maxWidth: 400, quality: 85, tag: tag)
            )
        } else if let name = detailedPerson?.name ?? person.name {
            return activeClient.personImageURL(
                name: name,
                parameters: .standard(maxWidth: 400, quality: 85)
            )
        }
        return nil
    }

    func loadData() async {
        guard let activeClient = clientProvider() else { return }
        let activeUserID = userIDProvider()

        isLoading = true
        defer { isLoading = false }

        // 1. Fetch detailed person info
        detailedPerson = await repository.fetchPersonDetail(
            person: person,
            client: activeClient,
            userID: activeUserID
        )

        let personID = detailedPerson?.id ?? person.id
        let personName = detailedPerson?.name ?? person.name

        // 2. Fetch movies & TV shows, and episodes concurrently
        async let fetchedMedia = repository.fetchPersonMedia(
            itemTypes: [.movie, .series],
            personID: personID,
            personName: personName,
            client: activeClient,
            userID: activeUserID
        )
        async let fetchedEpisodes = repository.fetchPersonMedia(
            itemTypes: [.episode],
            personID: personID,
            personName: personName,
            client: activeClient,
            userID: activeUserID
        )

        let (items, episodes) = await (fetchedMedia, fetchedEpisodes)
        mediaItems = items
        episodeItems = episodes
    }
}
