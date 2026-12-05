//
//  MediaDetailView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/19/26.
//

import SwiftUI
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI
import LoggingKit

// MARK: - MediaDetailView

struct MediaDetailView: View {

    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(ServerViewModel.self) var serverViewModel
    @Environment(PlaybackManager.self) var playbackManager
    @Environment(\.horizontalScrollStore) var horizontalScrollStore

    @State var detailVM: MediaDetailViewModel
    
    @State var selectedPerson: BaseItemPerson?
    @State var selectedEpisode: BaseItemDto?
    @State var selectedSpecialFeature: BaseItemDto?
    @State var selectedRelatedItem: BaseItemDto?
    @State var selectedCollectionItem: BaseItemDto?
    @State var selectedPlaylistItem: BaseItemDto?
    @State var selectedSeries: BaseItemDto?
    
    @State var showOptionsSheet: Bool = false
    @State var optionsSheetHeight: CGFloat = 0
    
    @State var heroArtworkHeight: CGFloat = 0
    @State var viewAppearDate: Date? = nil
    @State var isWideLayout: Bool? = nil

    var usesWideLayout: Bool {
        isWideLayout ?? false
    }

    // Zoom transitions
    @Namespace var episodeTransition
    @Namespace var specialFeatureTransition
    @Namespace var relatedTransition
    @Namespace var collectionTransition
    @Namespace var playlistTransition
    @Namespace var glassNamespace
    @State var episodeZoomID: AnyHashable?
    @State var specialFeatureZoomID: AnyHashable?
    @State var relatedZoomID: AnyHashable?
    @State var collectionZoomID: AnyHashable?
    @State var playlistZoomID: AnyHashable?

    init(item: BaseItemDto, itemType: ItemType? = nil) {
        _detailVM = State(initialValue: MediaDetailViewModel(item: item.id ?? "", itemType: itemType, fallbackItem: item))
    }

    init(itemID: String, itemType: ItemType? = nil) {
        _detailVM = State(initialValue: MediaDetailViewModel(item: itemID, itemType: itemType))
    }

    var displayItem: BaseItemDto {
        detailVM.displayItem ?? detailVM.sourceItem ?? BaseItemDto()
    }

    func detailScrollKey(_ section: String) -> String? {
        guard let id = displayItem.id ?? detailVM.sourceItemId, !id.isEmpty else { return nil }
        return "detail.\(id).\(section)"
    }

    /// The page waits for every section that belongs to this item type to finish loading, so the
    /// whole detail screen fades in at once instead of filling in section by section.
    private var isDetailReady: Bool {
        guard detailVM.hasResolvedItemDetails else { return false }
        guard isResolved(detailVM.secondaryStatus) else { return false }
        if displayItem.type == .series, !isResolved(detailVM.episodesStatus) { return false }
        if displayItem.type == .boxSet, !isResolved(detailVM.collectionStatus) { return false }
        if displayItem.type == .playlist, !isResolved(detailVM.playlistStatus) { return false }
        return true
    }

    private func isResolved(_ status: DetailSectionStatus) -> Bool {
        status.isLoaded || status.isEmpty
    }

    var body: some View {
        @Bindable var detailVM = detailVM
        ScreenLoadingReveal(
            isReady: isDetailReady,
            layoutTransitionKey: isWideLayout.map(AnyHashable.init)
        ) {
            ScrollToTopScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection

                    VStack(alignment: .leading, spacing: 24) {
                        overviewSection

                        if displayItem.type == .series {
                            episodesSection
                        }
                        castSection
                        specialFeaturesSection
                        if displayItem.type == .boxSet {
                            collectionSection
                        }
                        if displayItem.type == .playlist {
                            playlistSection
                        }
                        similarItemsSection
                        tagsSection
                        extraInfoSection
                    }
                    .padding(.top, 16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.contentReveal, value: detailVM.heroAspectRatio)
            }
        }
        .background(Color.bg.ignoresSafeArea())
        .toolbar {
            mediaDetailToolbar
        }
        .navigationTitle("")
        .toolbarTitleDisplayMode(.inline)
        .sheet(isPresented: $showOptionsSheet) {
            optionsSheet
                .presentationDetents(optionsSheetHeight > 0 ? [.height(optionsSheetHeight)] : [.medium])
                .presentationDragIndicator(.visible)
                .presentationSizing(.fitted)
        }
        .alert(
            detailVM.downloadAlertAction == .cancel ? "Cancel Download?" : "Remove Download?",
            isPresented: Binding($detailVM.downloadAlertAction)
        ) {
            if detailVM.downloadAlertAction == .cancel {
                Button("Cancel Download", role: .destructive) {
                    withAnimation(.contentReveal) {
                        detailVM.cancelDownload()
                    }
                }
                Button("Keep Downloading", role: .cancel) { }
            } else {
                Button("Remove", role: .destructive) {
                    withAnimation(.contentReveal) {
                        detailVM.deleteDownload()
                    }
                }
                Button("Cancel", role: .cancel) { }
            }
        } message: {
            let itemName = detailVM.downloadAlertItemName()
            if detailVM.downloadAlertAction == .cancel {
                Text("Are you sure you want to cancel the download for \"\(itemName)\"? Any progress will be lost.")
            } else {
                Text("Are you sure you want to remove \"\(itemName)\" from your downloads? This cannot be undone.")
            }
        }
        .navigationDestination(item: $selectedPerson) { person in
            CastCrewView(person: person)
        }
        .navigationDestination(item: $selectedSeries) { series in
            MediaDetailView(item: series)
        }
        .navigationDestination(item: $selectedEpisode) { ep in
            MediaDetailView(item: ep, itemType: .episodeWithShow)
                .navigationTransition(.zoom(sourceID: episodeZoomID ?? AnyHashable(ep), in: episodeTransition))
        }
        .navigationDestination(item: $selectedSpecialFeature) { feat in
            MediaDetailView(item: feat)
                .navigationTransition(.zoom(sourceID: specialFeatureZoomID ?? AnyHashable(feat), in: specialFeatureTransition))
        }
        .navigationDestination(item: $selectedRelatedItem) { rel in
            MediaDetailView(item: rel)
                .navigationTransition(.zoom(sourceID: relatedZoomID ?? AnyHashable(rel), in: relatedTransition))
        }
        .navigationDestination(item: $selectedCollectionItem) { col in
            MediaDetailView(item: col)
                .navigationTransition(.zoom(sourceID: collectionZoomID ?? AnyHashable(col), in: collectionTransition))
        }
        .navigationDestination(item: $selectedPlaylistItem) { playlistEntry in
            MediaDetailView(
                item: playlistEntry,
                itemType: playlistEntry.type == .episode ? .episodeWithoutShow : nil
            )
                .navigationTransition(.zoom(sourceID: playlistZoomID ?? AnyHashable(playlistEntry), in: playlistTransition))
        }
        .onReceive(NotificationCenter.default.publisher(for: .mediaContainerContentsChanged)) { notification in
            guard let changedID = notification.object as? String,
                  changedID == displayItem.id,
                  let client = serverViewModel.client else { return }
            let userID = serverViewModel.currentUser?.id
            Task {
                if displayItem.type == .boxSet {
                    await detailVM.loadCollectionItems(client: client, userID: userID)
                } else if displayItem.type == .playlist {
                    await detailVM.loadPlaylistItems(client: client, userID: userID)
                }
            }
        }
        .onAppear {
            viewAppearDate = Date()
            let itemID = displayItem.id ?? ""
            AppLogger.info("[BENCHMARK:PHASE] \(itemID) DETAIL_APPEAR engine=newBackend")
        }
        .onDisappear {
            let itemID = displayItem.id ?? ""
            if let appear = viewAppearDate, playbackManager.activePlayerViewModel == nil && !playbackManager.isPreparing {
                let dwell = Date().timeIntervalSince(appear)
                AppLogger.info("[BENCHMARK:ABANDON] engine=newBackend item_id=\(itemID) dwell_s=\(String(format: "%.2f", dwell)) did_trigger_api=false did_spawn_transcode=false was_session_orphaned=false")
            }
        }
        .task(id: displayItem.id) {
            if let client = serverViewModel.client {
                await detailVM.load(
                    client: client,
                    userID: serverViewModel.currentUser?.id,
                    serverViewModel: serverViewModel
                )
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            Self.shouldUseWideLayout(for: proxy.size, horizontalSizeClass: horizontalSizeClass)
        } action: { _, newValue in
            isWideLayout = newValue
        }
    }

    private static func shouldUseWideLayout(
        for size: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        let isWideEnough = size.width >= 700 && size.height >= 500 && size.width > size.height
        if let horizontalSizeClass {
            return horizontalSizeClass == .regular && isWideEnough
        }
        return isWideEnough
    }
}
