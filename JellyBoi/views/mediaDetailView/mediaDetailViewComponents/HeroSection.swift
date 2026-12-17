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

    private var heroCardHeight: CGFloat {
        guard screenHeight > 0 else { return 260 }
        return min(max(screenHeight * 0.31, 180), 290)
    }

    var heroSection: some View {
        DetailHeroHeaderContent(
            itemTitle: displayItem.name ?? "",
            artworkURL: heroArtworkURL,
            logoURL: heroLogoURL,
            cardHeight: heroCardHeight,
            artworkCache: dependencies.artworkCache,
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
                HeroBackdropView(
                    urls: heroBackdropURLs,
                    blurRadius: 15,
                    isFlipped: true
                )
                .offset(y: -400)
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
    let cardHeight: CGFloat
    let artworkCache: any ArtworkCacheServiceProtocol
    let hasInfoChips: Bool
    @ViewBuilder let infoChips: () -> InfoChipsContent
    @ViewBuilder let playButton: () -> PlayButtonContent

    @State private var logoLoadFailed = false

    private var maxLogoWidth: CGFloat {
        300
    }

    private var showsOverlayLogo: Bool {
        logoURL != nil && !logoLoadFailed
    }

    var body: some View {
        VStack(spacing: 0) {
            heroCard
                .padding(.horizontal, 10)

            VStack(spacing: 14) {
                if hasInfoChips {
                    infoChips()
                }

                playButton()
                    .padding(.top, 2)
            }
            .padding(.top, 16)
        }
        .onChange(of: logoURL) { _, _ in
            logoLoadFailed = false
        }
    }

    private var heroCard: some View {
        let shape = RoundedRectangle(cornerRadius: TrailerHeroLayout.cardCornerRadius, style: .continuous)

        return shape
            .fill(Color.sub)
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
            .overlay {
                if let artworkURL {
                    HeroArtworkView(
                        url: artworkURL,
                        isActive: true,
                        focalAnchor: CGPoint(x: 0.5, y: 0.5),
                        artworkCache: artworkCache
                    )
                    .id(artworkURL)
                }
            }
            .overlay(alignment: .bottom) {
                if showsOverlayLogo || !itemTitle.isEmpty {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black.opacity(0.28), location: 0.52),
                            .init(color: .black.opacity(0.62), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: cardHeight * 0.5)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                titleOverlay
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .frame(maxWidth: 620)
            .frame(height: cardHeight)
            .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 8)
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
            .frame(maxWidth: maxLogoWidth, maxHeight: 84, alignment: .bottom)
        } else if !itemTitle.isEmpty {
            Text(itemTitle)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 2)
        }
    }
}
