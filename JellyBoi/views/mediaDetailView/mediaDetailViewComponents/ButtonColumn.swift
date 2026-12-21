//
//  ButtonColumn.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/25/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

extension MediaDetailView {

    var playButtonSection: some View {
        let isPlayDisabled = detailVM.isPlayDisabled || playbackManager.isPreparing

        return HeroPlayButtonRow(
            itemName: detailVM.displayItem?.name ?? "item",
            isWide: horizontalSizeClass == .regular,
            isPreparing: playbackManager.isPreparing,
            isDisabled: detailVM.isPlayDisabled,
            playbackProgress: detailVM.targetPlaybackProgress,
            floatingEpisodeLabel: detailVM.targetEpisodeLabel,
            badgeAccessibilityLabel: detailVM.targetEpisodeLabel.map {
                detailVM.displayItem?.type == .series ? "Up next \($0)" : $0
            },
            action: {
                detailVM.handlePlayTap()
            },
            contextMenu: {
                playbackMenuContent
            },
            trailing: {
                if detailVM.shouldShowOptionsButton {
                    optionsButton
                }
            }
        )
        .frame(maxWidth: 620)
        .padding(.horizontal, 16)
        .animation(.contentReveal, value: isPlayDisabled)
        .animation(.contentReveal, value: detailVM.targetPlaybackProgress)
        .animation(.contentReveal, value: detailVM.targetEpisodeLabel)
    }

    private var optionsButton: some View {
        let isOptionsDisabled = detailVM.isPlayDisabled
        return Button {
            showOptionsSheet = true
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(isOptionsDisabled ? 0.35 : 1.0))
                .frame(width: HeroPlayButtonMetrics.height, height: HeroPlayButtonMetrics.height)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isOptionsDisabled)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("Playback Settings")
        .animation(.contentReveal, value: isOptionsDisabled)
    }

    // MARK: - Playback Menu Content

    @ViewBuilder
    private var playbackMenuContent: some View {
        let isSeriesContainer = detailVM.displayItem?.type == .series
        PlaybackMenuContent(
            title: !isSeriesContainer ? detailVM.targetPlayableTitle() : nil,
            isInProgress: detailVM.isInProgress,
            isWatched: detailVM.isDisplayItemWatched,
            onContinueWatching: {
                detailVM.playMedia(fromBeginning: false)
            },
            onStartFromBeginning: {
                if isSeriesContainer {
                    detailVM.seriesAlertAction = .startFromBeginning
                } else {
                    detailVM.playMedia(fromBeginning: true)
                }
            },
            onStart: {
                detailVM.playMedia(fromBeginning: false)
            },
            onResetProgress: {
                withAnimation(.contentReveal) {
                    if isSeriesContainer {
                        detailVM.seriesAlertAction = .resetProgress
                    } else {
                        detailVM.resetProgress()
                    }
                }
            }
        )
    }
}

