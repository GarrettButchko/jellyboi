//
//  MediaDetailHeroSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/23/26.
//

import SwiftUI
import BaseColors
import SDWebImageSwiftUI
import JellyfinAPI

extension MediaDetailView {

    // MARK: - Hero Section

    /// Clean hero artwork without a baked-in title (episode thumbnail for episodes, backdrop first for others).
    private var heroArtworkURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        if displayItem.type == .episode {
            return displayItem.thumbnailURL(
                client: serverViewModel.client,
                parameters: .thumbnail(maxWidth: 1600, quality: 100)
            ) ?? displayItem.heroBackdropURL(client: serverViewModel.client, maxWidth: 1920, quality: 100)
        }
        return displayItem.heroBackdropURL(client: serverViewModel.client, maxWidth: 1920, quality: 100)
            ?? displayItem.thumbnailURL(
                client: serverViewModel.client,
                parameters: .thumbnail(maxWidth: 1600, quality: 100)
            )
            ?? displayItem.posterURL(
                client: serverViewModel.client,
                parameters: .detailPoster(quality: 100)
            )
    }

    private var heroLogoURL: URL? {
        guard displayItem.type != .episode else { return nil }
        return displayItem.logoURL(client: serverViewModel.client, maxWidth: 1200, quality: 100)
    }

    private var heroBackdropURLs: [URL] {
        #if DEBUG
        if debugSettings.hidePoster { return [] }
        #endif
        var urls: [URL] = []
        if let heroArtworkURL { urls.append(heroArtworkURL) }
        if let fallbackURL = displayItem.posterURL(
            client: serverViewModel.client,
            parameters: .poster(maxWidth: 280, quality: 65)
        ), !urls.contains(fallbackURL) {
            urls.append(fallbackURL)
        }
        return urls
    }

    private var heroArtworkHeight: CGFloat {
        guard screenHeight > 0 else { return 360 }
        return min(max(screenHeight * 0.43, 260), 460)
    }

    var heroSection: some View {
        DetailHeroHeaderContent(
            itemTitle: displayItem.name ?? "",
            artworkURL: heroArtworkURL,
            logoURL: heroLogoURL,
            artworkHeight: heroArtworkHeight,
            safeAreaInsets: heroSafeAreaInsets,
            artworkCache: dependencies.artworkCache,
            overscroll: heroOverscroll,
            hasInfoChips: hasMetadataContent,
            infoChips: {
                infoChipsScrollView
            },
            playButton: {
                playButtonSection
            }
        )
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            if preferences.showDetailBlurredBackdrop {
                HeroBackdropPinContainer(overscroll: heroOverscroll) {
                    HeroBackdropView(
                        urls: heroBackdropURLs,
                        blurRadius: 15,
                        isFlipped: true
                    )
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - DetailHeroHeaderContent

private struct DetailHeroHeaderContent<InfoChipsContent: View, PlayButtonContent: View>: View {
    let itemTitle: String
    let artworkURL: URL?
    let logoURL: URL?
    let artworkHeight: CGFloat
    let safeAreaInsets: EdgeInsets
    let artworkCache: any ArtworkCacheServiceProtocol
    let overscroll: ScrollOverscrollState
    let hasInfoChips: Bool
    @ViewBuilder let infoChips: () -> InfoChipsContent
    @ViewBuilder let playButton: () -> PlayButtonContent

    @State private var logoLoadFailed = false
    @State private var titleHeight: CGFloat = 0
    @State private var artworkWidth: CGFloat = 0

    private var maxLogoWidth: CGFloat {
        310
    }

    private var showsOverlayLogo: Bool {
        logoURL != nil && !logoLoadFailed
    }

    private var titleOverlapPadding: CGFloat {
        guard titleHeight > 0 else { return 0 }
        return -(titleHeight / 2)
    }

    var body: some View {
        VStack(spacing: 0) {
            heroArtwork

            VStack(spacing: 12) {
                if showsOverlayLogo || !itemTitle.isEmpty {
                    titleOverlay
                        .padding(.horizontal, 24)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { _, newHeight in
                            if abs(titleHeight - newHeight) > 0.5 {
                                titleHeight = newHeight
                            }
                        }
                        .padding(.top, titleOverlapPadding)
                        .allowsHitTesting(false)
                }

                if hasInfoChips {
                    infoChips()
                }

                playButton()
                    .padding(.top, 6)
            }
            .padding(.leading, safeAreaInsets.leading)
            .padding(.trailing, safeAreaInsets.trailing)
            .zIndex(1)
        }
        .onChange(of: logoURL) { _, _ in
            logoLoadFailed = false
            titleHeight = 0
        }
    }

    /// Centers the focal anchor within the region of the hero not covered by top or side safe areas.
    private var heroFocalAnchor: CGPoint {
        let height = max(artworkHeight, 1)
        let safeTop = min(max(safeAreaInsets.top, 0), height * 0.4)
        let centerY = (safeTop + height) * 0.5
        let anchorY = min(max(centerY / height, 0), 1)

        guard artworkWidth > 0 else {
            return CGPoint(x: 0.5, y: anchorY)
        }
        let safeLeading = min(max(safeAreaInsets.leading, 0), artworkWidth * 0.4)
        let safeTrailing = min(max(safeAreaInsets.trailing, 0), artworkWidth * 0.4)
        let centerX = (safeLeading + (artworkWidth - safeTrailing)) * 0.5
        let anchorX = min(max(centerX / artworkWidth, 0), 1)
        return CGPoint(x: anchorX, y: anchorY)
    }

    private var heroArtwork: some View {
        HeroStretchContainer(overscroll: overscroll, baseHeight: artworkHeight) {
            ZStack {
                Color.sub
                    .overlay {
                        Image("Jellyboi")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 75, height: 75)
                            //keep opacity like this please
                            .foregroundStyle(Color.mainOpp.opacity(0.05))
                            .rotationEffect(.degrees(45))
                    }

                if let artworkURL {
                    HeroArtworkView(
                        url: artworkURL,
                        isActive: true,
                        focalAnchor: heroFocalAnchor,
                        artworkCache: artworkCache
                    )
                    .id(artworkURL)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: artworkHeight)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { _, newWidth in
                if abs(artworkWidth - newWidth) > 0.5 {
                    artworkWidth = newWidth
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.32), location: 0.0),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 90)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                if showsOverlayLogo || !itemTitle.isEmpty {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black.opacity(0.24), location: 0.45),
                            .init(color: .black.opacity(0.58), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: artworkHeight * 0.5)
                    .allowsHitTesting(false)
                }
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.72),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea(edges: [.top, .horizontal])
    }

    @ViewBuilder
    private var titleOverlay: some View {
        if let logoURL, !logoLoadFailed {
            WebImage(
                url: logoURL,
                transaction: Transaction(animation: .contentReveal)
            ) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 2)
                        .transition(.opacity)
                }
            }
            .onFailure { _ in
                logoLoadFailed = true
            }
            .id(logoURL)
            .frame(maxWidth: maxLogoWidth, maxHeight: 94)
        } else if !itemTitle.isEmpty {
            Text(itemTitle)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(Color.mainOpp)
                .shadow(color: .black.opacity(0.22), radius: 6, x: 0, y: 1)
        }
    }
}

/// Stretches the hero artwork upward from its bottom edge while the user rubber-bands at the top.
private struct HeroStretchContainer<Content: View>: View {
    let overscroll: ScrollOverscrollState
    let baseHeight: CGFloat
    @ViewBuilder let content: () -> Content

    private var pullDownStretch: CGFloat {
        let pull = min(max(overscroll.pullDown, 0), 240)
        guard pull > 0, baseHeight > 0 else { return 0 }
        return pull / baseHeight
    }

    var body: some View {
        content()
            .scaleEffect(1 + pullDownStretch, anchor: .bottom)
    }
}

/// Keeps the ambient blurred backdrop pinned to the top edge during pull-down overscroll.
private struct HeroBackdropPinContainer<Content: View>: View {
    let overscroll: ScrollOverscrollState
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .offset(y: -overscroll.pullDown)
    }
}
