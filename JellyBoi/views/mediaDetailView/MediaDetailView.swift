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
    @Environment(\.dismiss) var dismiss
    @Environment(ServerViewModel.self) var serverViewModel
    @Environment(LibraryViewModel.self) var libraryViewModel
    @Environment(PlaybackManager.self) var playbackManager
    @Environment(NetworkMonitor.self) var networkMonitor
    @Environment(AppPreferences.self) var preferences
    @Environment(AppDependencies.self) var dependencies
    @Environment(\.horizontalScrollStore) var horizontalScrollStore
    #if DEBUG
    @Environment(DebugSettings.self) var debugSettings
    #endif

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
    
    @State var screenHeight: CGFloat = 0
    @State var heroSafeAreaInsets: EdgeInsets = EdgeInsets()
    @State var viewAppearDate: Date? = nil
    @State var isWideLayout: Bool? = nil
    @State private var isHeaderCollapsed: Bool = false
    @State var heroOverscroll = ScrollOverscrollState()
    @State private var selectedDetailTab: DetailTabSection = .episodes
    let isSheetRoot: Bool

    enum DetailTabSection: String, CaseIterable, Hashable {
        case episodes = "Episodes"
        case more = "More"
        case details = "Details"
    }

    private nonisolated struct ViewportMetrics: Equatable, Sendable {
        let isWideLayout: Bool
        let screenHeight: CGFloat
        let safeAreaInsets: EdgeInsets
    }

    var usesWideLayout: Bool {
        isWideLayout ?? false
    }

    // Zoom transitions
    @Namespace var episodeTransition
    @Namespace var specialFeatureTransition
    @Namespace var relatedTransition
    @Namespace var collectionTransition
    @Namespace var playlistTransition
    @State var episodeZoomID: AnyHashable?
    @State var specialFeatureZoomID: AnyHashable?
    @State var relatedZoomID: AnyHashable?
    @State var collectionZoomID: AnyHashable?
    @State var playlistZoomID: AnyHashable?

    init(item: BaseItemDto, itemType: ItemType? = nil, isSheetRoot: Bool = false, dependencies: AppDependencies) {
        self.isSheetRoot = isSheetRoot
        _detailVM = State(initialValue: dependencies.makeMediaDetailViewModel(
            itemID: item.id ?? "",
            itemType: itemType,
            fallbackItem: item
        ))
    }

    init(itemID: String, itemType: ItemType? = nil, isSheetRoot: Bool = false, dependencies: AppDependencies) {
        self.isSheetRoot = isSheetRoot
        _detailVM = State(initialValue: dependencies.makeMediaDetailViewModel(
            itemID: itemID,
            itemType: itemType
        ))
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
        guard detailVM.secondaryStatus.isResolved else { return false }
        if displayItem.type == .series, !detailVM.episodesStatus.isResolved { return false }
        if displayItem.type == .boxSet, !detailVM.collectionStatus.isResolved { return false }
        if displayItem.type == .playlist, !detailVM.playlistStatus.isResolved { return false }
        return true
    }

    private var availableDetailTabs: [DetailTabSection] {
        var tabs: [DetailTabSection] = []
        if shouldIncludeEpisodes {
            tabs.append(.episodes)
        }
        if shouldIncludeSpecialFeatures || shouldIncludeSimilarItems {
            tabs.append(.more)
        }
        if shouldIncludeCast || shouldIncludeTags || detailVM.hasExtraInfo {
            tabs.append(.details)
        }
        return tabs
    }

    private var resolvedDetailTab: DetailTabSection {
        if availableDetailTabs.contains(selectedDetailTab) {
            return selectedDetailTab
        }
        return availableDetailTabs.first ?? .details
    }

    private var detailTabSelection: Binding<DetailTabSection> {
        Binding(
            get: { resolvedDetailTab },
            set: { newTab in
                guard newTab != selectedDetailTab else { return }
                withAnimation(.contentReveal) {
                    selectedDetailTab = newTab
                }
            }
        )
    }

    var body: some View {
        @Bindable var detailVM = detailVM
        ScreenLoadingReveal(
            isReady: isDetailReady,
            layoutTransitionKey: isWideLayout.map(AnyHashable.init)
        ) {
            ScrollToTopScrollView(
                isHeaderCollapsed: $isHeaderCollapsed,
                overscroll: heroOverscroll
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    heroSection

                    VStack(alignment: .leading, spacing: 24) {
                        overviewSection

                        if displayItem.type == .boxSet {
                            collectionSection
                        }
                        if displayItem.type == .playlist {
                            playlistSection
                        }

                        if !availableDetailTabs.isEmpty {
                            VStack(alignment: .leading, spacing: 20) {
                                if availableDetailTabs.count > 1 {
                                    Picker("Section", selection: detailTabSelection) {
                                        ForEach(availableDetailTabs, id: \.self) { tab in
                                            Text(tab.rawValue).tag(tab)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .padding(.horizontal, 16)
                                }

                                switch resolvedDetailTab {
                                case .episodes:
                                    episodesSection
                                case .more:
                                    VStack(alignment: .leading, spacing: 24) {
                                        specialFeaturesSection
                                        similarItemsSection
                                    }
                                case .details:
                                    VStack(alignment: .leading, spacing: 24) {
                                        castSection
                                        tagsSection
                                        extraInfoSection
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 18)
                    .padding(.leading, heroSafeAreaInsets.leading)
                    .padding(.trailing, heroSafeAreaInsets.trailing)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .ignoresSafeArea(edges: [.top, .horizontal])
            .contentMargins(.top, 56, for: .scrollIndicators)
            .scrollEdgeEffectHidden(!isHeaderCollapsed, for: .top)
        }
        .onChange(of: availableDetailTabs) { _, newTabs in
            if !newTabs.contains(selectedDetailTab), let first = newTabs.first {
                selectedDetailTab = first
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
            CastCrewView(person: person, dependencies: dependencies)
        }
        .navigationDestination(item: $selectedSeries) { series in
            MediaDetailView(item: series, dependencies: dependencies)
        }
        .navigationDestination(item: $selectedEpisode) { ep in
            MediaDetailView(item: ep, itemType: .episodeWithShow, dependencies: dependencies)
        }
        .navigationDestination(item: $selectedSpecialFeature) { feat in
            MediaDetailView(item: feat, dependencies: dependencies)
        }
        .navigationDestination(item: $selectedRelatedItem) { rel in
            MediaDetailView(item: rel, dependencies: dependencies)
        }
        .navigationDestination(item: $selectedCollectionItem) { col in
            MediaDetailView(item: col, dependencies: dependencies)
        }
        .navigationDestination(item: $selectedPlaylistItem) { playlistEntry in
            MediaDetailView(
                item: playlistEntry,
                itemType: playlistEntry.type == .episode ? .episodeWithoutShow : nil,
                dependencies: dependencies
            )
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
        .onGeometryChange(for: ViewportMetrics.self) { proxy in
            ViewportMetrics(
                isWideLayout: AdaptiveLayout.isWideLayout(for: proxy.size, horizontalSizeClass: horizontalSizeClass),
                screenHeight: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom,
                safeAreaInsets: EdgeInsets(
                    top: proxy.safeAreaInsets.top,
                    leading: proxy.safeAreaInsets.leading,
                    bottom: 0,
                    trailing: proxy.safeAreaInsets.trailing
                )
            )
        } action: { _, newValue in
            isWideLayout = newValue.isWideLayout
            if abs(screenHeight - newValue.screenHeight) > 0.5 {
                screenHeight = newValue.screenHeight
            }
            if heroSafeAreaInsets != newValue.safeAreaInsets {
                heroSafeAreaInsets = newValue.safeAreaInsets
            }
        }
    }
}
