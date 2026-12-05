//
//  MediaDetailCastSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/23/26.
//

import SwiftUI
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI

// MARK: - Cast Section

extension MediaDetailView {

    /// The cast row only renders once the primary details (which carry the cast list) resolve.
    private var shouldIncludeCast: Bool {
        displayItem.type != .boxSet
            && displayItem.type != .playlist
            && !detailVM.isCastHidden
            && !detailVM.cast.isEmpty
    }

    @ViewBuilder
    var castSection: some View {
        if shouldIncludeCast {
            SectionRow(title: "Cast & Crew") {
                castContent(detailVM.cast)
            }
        }
    }

    private func castContent(_ people: [BaseItemPerson]) -> some View {
        var seen = Set<String>()
        let uniquePeople = people.filter { person in
            let key = person.id ?? person.name ?? ""
            guard !key.isEmpty else { return false }
            return seen.insert(key).inserted
        }
        
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(uniquePeople, id: \.id) { person in
                    Button {
                        selectedPerson = person
                    } label: {
                        CastCircle(
                            person: person,
                            imageURL: person.avatarURL(client: serverViewModel.client)
                        )
                        .frame(width: 74, alignment: .top)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .rememberHorizontalScrollPosition(id: detailScrollKey("cast"))
    }
}

// MARK: - CastCircle

struct CastCircle: View {
    let person: BaseItemPerson
    let imageURL: URL?

    var body: some View {
        VStack(spacing: 7) {
            avatarView

            VStack(spacing: 2) {
                Text(person.name ?? "")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.mainOpp)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 74)

                if let role = person.role, !role.isEmpty {
                    Text(role)
                        .font(.system(size: 9, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 74)
                } else if let type = person.type?.rawValue, !type.isEmpty {
                    Text(type)
                        .font(.system(size: 9, weight: .regular, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 74)
                }
            }
        }
    }

    @ViewBuilder
    private var avatarView: some View { 
        if let imageURL {
            WebImage(url: imageURL)
                .resizable()
                .indicator(.activity)
                .scaledToFill()
                .frame(width: 72, height: 72)
                .clipShape(Circle())
        } else {
            Circle()
                .fill(Color.mainOpp.opacity(0.08))
                .frame(width: 72, height: 72)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(Color.mainOpp.opacity(0.3))
                }
        }
    }
}
