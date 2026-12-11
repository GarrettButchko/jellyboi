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

    /// Widescreen poster with title (Thumb artwork) used on wide layouts for non-episode items.
    private var wideTitlePosterURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        guard usesWideLayout, displayItem.type != .episode else { return nil }
        return displayItem.imageWithTitleURL(
            client: serverViewModel.client,
            maxWidth: 1600,
            quality: 100
        )
    }

    private var isUsingWideTitlePoster: Bool {
        wideTitlePosterURL != nil
    }

    private var heroPosterURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        if let wideURL = wideTitlePosterURL {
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

    /// Low-resolution thumbnail for backdrop blur (saves 94% GPU/memory overhead).
    private var heroBackdropURL: URL? {
        #if DEBUG
        if debugSettings.hidePoster { return nil }
        #endif
        if usesWideLayout, displayItem.type != .episode,
           let wideBackdropURL = displayItem.imageWithTitleURL(
               client: serverViewModel.client,
               maxWidth: 160,
               quality: 50
           ) {
            return wideBackdropURL
        }
        return displayItem.posterURL(client: serverViewModel.client, parameters: .poster(maxWidth: 120, quality: 50))
    }

    var heroSection: some View {
        HStack(alignment: .bottom, spacing: 8) {
            heroImage
            buttonColumn
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            if preferences.showDetailBlurredBackdrop {
                HeroBackdropView(
                    url: heroBackdropURL,
                    itemID: displayItem.id,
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

        Group {
            if let url = heroPosterURL {
                ZStack {
                    heroPlaceholder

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
            } else {
                heroPlaceholder
            }
        }
        .animatableAspectRatio(currentRatio)
        .overlay(alignment: .bottomTrailing) {
            if displayItem.type == .episode, let episodeNumber = displayItem.formattedEpisodeNumber {
                EpisodeBadge(text: episodeNumber)
                    .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .frame(maxWidth: .infinity)
        .onChange(of: isUsingWideTitlePoster, initial: true) { _, isWide in
            detailVM.setUsingWideTitlePoster(isWide, for: displayItem)
        }
    }

    @ViewBuilder
    private var heroPlaceholder: some View {
        if let cardURL = cardPosterURL {
            WebImage(url: cardURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    staticHeroPlaceholder
                }
            }
        } else {
            staticHeroPlaceholder
        }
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
