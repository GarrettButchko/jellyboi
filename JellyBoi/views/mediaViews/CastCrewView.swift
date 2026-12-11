//
//  CastCrewView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/22/26.
//

import SwiftUI
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI

// MARK: - Cast & Crew View

struct CastCrewView: View {
    @State private var viewModel: CastCrewViewModel

    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    // Navigation state
    @State private var selectedMediaItem: BaseItemDto?
    @State private var scrollOffset: CGFloat = 0
    @Namespace private var mediaZoomTransition

    init(person: BaseItemPerson, dependencies: AppDependencies) {
        _viewModel = State(initialValue: dependencies.makeCastCrewViewModel(person: person))
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: sizeClass == .regular ? 160 : 110), spacing: 16)]
    }

    var body: some View {
        ScreenLoadingReveal(isReady: !viewModel.isLoading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Top area: Back button, full-size person image on left, name, birthday & birthplace on right
                    VStack{
                        topArea

                        // Overview / biography with 3-line truncation and more/less button
                        biographyText
                            .padding(.horizontal, 16)
                            .padding(.top, 6)

                        infoCapsules
                            .padding(.top, 6)
                    }

                    // Content: Movies & Shows, and Episodes
                    if viewModel.mediaItems.isEmpty && viewModel.episodeItems.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Movies & Shows")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color.mainOpp)
                                .padding(.horizontal, 16)

                            EmptyStateView(
                                icon: "film.stack",
                                title: "No Media Found",
                                message: "No movies or TV shows found for \(viewModel.personName)."
                            )
                            .padding(.top, 20)
                        }
                    } else {
                        if !viewModel.mediaItems.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Movies & Shows")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(Color.mainOpp)
                                    .padding(.horizontal, 16)

                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(viewModel.mediaItems, id: \.id) { item in
                                        MediaCard(
                                            item: item,
                                            posterURL: item.posterURL(client: serverViewModel.client),
                                            namespace: mediaZoomTransition,
                                            onSelect: {
                                                selectedMediaItem = item
                                            }
                                        )
                                        .equatable()
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }

                        if !viewModel.episodeItems.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Episodes")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(Color.mainOpp)
                                    .padding(.horizontal, 16)

                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(viewModel.episodeItems, id: \.id) { episode in
                                        MediaCard(
                                            item: episode,
                                            posterURL: episode.seriesPosterURL(client: serverViewModel.client),
                                            namespace: mediaZoomTransition,
                                            onSelect: {
                                                selectedMediaItem = episode
                                            },
                                            imageAspectRatio: MediaAspectRatio.poster
                                        )
                                        .equatable()
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectHidden(scrollOffset <= 0, for: .top)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, newValue in
                scrollOffset = newValue
            }
            .refreshable {
                await viewModel.loadData()
            }
        }
        .background(Color.bg.ignoresSafeArea())
        .navigationDestination(item: $selectedMediaItem) { item in
            MediaDetailView(item: item, dependencies: dependencies)
                .navigationTransition(.zoom(
                    sourceID: item.zoomTransitionID(),
                    in: mediaZoomTransition
                ))
        }
        .task {
            await viewModel.loadData()
        }
    }

    // MARK: - Top Area

    private var topArea: some View {
        VStack(alignment: .leading, spacing: 14) {

            // Person image in full size on left, info on right
            HStack(alignment: .top, spacing: 16) {
                personImage
                    .frame(width: 120, height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0){
                        Text(viewModel.personName)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.mainOpp)
                            .fixedSize(horizontal: false, vertical: true)
                        
                        if let role = viewModel.personRole, !role.isEmpty {
                            Text(role)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.mainOpp.opacity(0.6))
                        }
                    }

                    
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Biography

    @ViewBuilder
    private var biographyText: some View {
        if let overview = viewModel.overview, !overview.isEmpty {
            ExpandableText(overview)
        }
    }

    // MARK: - Info Capsules

    private var infoCapsulesScrollKey: String? {
        guard let key = viewModel.person.id ?? viewModel.person.name, !key.isEmpty else { return nil }
        return "castCrew.\(key).infoCapsules"
    }

    private var infoCapsules: some View {
        ScrollView(.horizontal) {
            HStack {
                if let birthday = viewModel.birthDateFormatted {
                    InfoCapsule(icon: "calendar", text: birthday)
                }

                if let birthplace = viewModel.birthPlaceFormatted {
                    Button {
                        openMaps(for: birthplace)
                    } label: {
                        InfoCapsule(icon: "mappin.and.ellipse", text: birthplace)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 16)
        .rememberHorizontalScrollPosition(id: infoCapsulesScrollKey)
    }

    // MARK: - Person Image

    @ViewBuilder
    private var personImage: some View {
        if let url = viewModel.personImageURL() {
            WebImage(
                url: url,
                transaction: Transaction(animation: .easeInOut(duration: 0.3))
            ) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                        .transition(.fade(duration: 0.3))
                } else {
                    personPlaceholder
                }
            }
        } else {
            personPlaceholder
        }
    }

    private var personPlaceholder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.sub)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.subFour)
            }
    }

    // MARK: - Actions

    private func openMaps(for location: String) {
        if let url = viewModel.mapsURL(for: location) {
            openURL(url)
        }
    }
}

#Preview {
    let dependencies = AppDependencies(registerActivePreferences: false)
    CastCrewView(
        person: BaseItemPerson(name: "Sample Person", role: "Actor"),
        dependencies: dependencies
    )
    .environment(dependencies)
    .environment(dependencies.serverViewModel)
    .environment(dependencies.libraryViewModel)
}
