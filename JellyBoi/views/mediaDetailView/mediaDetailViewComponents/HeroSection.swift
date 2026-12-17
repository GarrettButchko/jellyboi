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

    /// Whether this item has a vertical poster that should always be preferred over widescreen artwork.
    private var hasVerticalPoster: Bool {
        guard displayItem.type != .episode else { return false }
        if let ratio = displayItem.primaryImageAspectRatio, ratio > 0 {
            return ratio <= 1.0
        }
        if let tags = displayItem.imageTags, !tags.keys.contains("Primary") {
            return false
        }
        return displayItem.type != .video && displayItem.type != .trailer
    }

    /// Widescreen artwork (Thumb or Backdrop fallback) used only for non-episode items without a vertical poster.
    private var widescreenFallbackURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        guard displayItem.type != .episode, !hasVerticalPoster else { return nil }
        if let thumbURL = displayItem.imageWithTitleURL(
            client: serverViewModel.client,
            maxWidth: 1600,
            quality: 100
        ) {
            return thumbURL
        }
        if displayItem.imageTags?.keys.contains("Primary") != true {
            return displayItem.backdropImageURL(
                client: serverViewModel.client,
                parameters: .backdrop(maxWidth: 1600, quality: 100)
            )
        }
        return nil
    }

    private var isUsingWideTitlePoster: Bool {
        widescreenFallbackURL != nil
    }

    private var heroPosterURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        if let wideURL = widescreenFallbackURL {
            return wideURL
        }
        // Main detail artwork is always requested at full quality.
        return displayItem.detailPosterURL(
            client: serverViewModel.client,
            thumbnailParameters: .thumbnail(maxWidth: 360, quality: 100),
            posterParameters: .detailPoster(quality: 100)
        )
    }

    /// The exact image URL loaded by the source card (cached in memory for instant display during transitions).
    private var cardPosterURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        guard !isUsingWideTitlePoster else { return nil }
        return displayItem.detailPosterURL(
            client: serverViewModel.client,
            posterParameters: .poster(maxWidth: 280, quality: 65)
        )
    }

    private var heroBackdropURLs: [URL] {
        var urls: [URL] = []
        if let heroPosterURL { urls.append(heroPosterURL) }
        if let cardPosterURL, !urls.contains(cardPosterURL) { urls.append(cardPosterURL) }
        return urls
    }

    private var isWideHeroImage: Bool {
        detailVM.heroAspectRatio > 1.0
    }

    private var maxHeroImageHeight: CGFloat? {
        guard screenHeight > 0 else { return nil }
        return screenHeight * (3.0 / 5.0)
    }

    var heroSection: some View {
        Group {
            if isWideHeroImage {
                VStack(alignment: .center, spacing: 12) {
                    heroImage
                    buttonRow
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    heroImage
                    buttonColumn
                }
            }
        }
        .padding(.horizontal, 16)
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

    // MARK: - Hero Image

    @ViewBuilder
    var heroImage: some View {
        let currentRatio = detailVM.heroAspectRatio

        heroArtworkContent(url: heroPosterURL)
            .animatableAspectRatio(currentRatio, maxHeight: maxHeroImageHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: isUsingWideTitlePoster, initial: true) { _, isWide in
                detailVM.setUsingWideTitlePoster(isWide, for: displayItem)
            }
    }

    @ViewBuilder
    private func heroArtworkContent(url: URL?) -> some View {
        heroPlaceholder
            .overlay {
                if let url {
                    WebImage(
                        url: url,
                        transaction: Transaction(animation: .contentReveal)
                    ) { phase in
                        if let image = phase.image {
                            image
                                .resizable()
                                .scaledToFill()
                                .transition(.opacity)
                        }
                    }
                    .onSuccess { image, _, _ in
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                            detailVM.updateHeroAspectRatio(from: image.size, forWideTitlePoster: isUsingWideTitlePoster)
                        }
                    }
                    .id(url)
                }
            }
            .clipped()
    }

    @ViewBuilder
    private var heroPlaceholder: some View {
        staticHeroPlaceholder
            .overlay {
                if let cardURL = cardPosterURL {
                    WebImage(url: cardURL) { phase in
                        if let image = phase.image {
                            image
                                .resizable()
                                .scaledToFill()
                        }
                    }
                }
            }
            .clipped()
    }

    private var staticHeroPlaceholder: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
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
    }
}
