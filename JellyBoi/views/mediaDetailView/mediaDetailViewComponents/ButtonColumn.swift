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

        return HStack(spacing: 12) {
            HeroPlayButton(
                itemName: detailVM.displayItem?.name ?? "item",
                episodeLabel: nil,
                isWide: horizontalSizeClass == .regular,
                isPreparing: playbackManager.isPreparing,
                isDisabled: detailVM.isPlayDisabled,
                playbackProgress: detailVM.targetPlaybackProgress,
                customHeight: 52,
                fillsAvailableWidth: true,
                progressBarWidth: 70,
                foregroundColor: Color.main.opacity(isPlayDisabled ? 0.35 : 1.0),
                trackColor: Color.main.opacity(0.18),
                fillColor: Color.main.opacity(isPlayDisabled ? 0.35 : 1.0),
                glassTint: .mainOpp.opacity(0.95),
                usesExternalGlass: false
            ) {
                detailVM.handlePlayTap()
            }
            .contentShape(.contextMenuPreview, Capsule())
            .contextMenu {
                playbackMenuContent
            }
            .anchorPreference(key: PlaybackGroupBoundsKey.self, value: .bounds) { $0 }

            if detailVM.shouldShowOptionsButton {
                optionsButton
            }
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, 16)
        .overlayPreferenceValue(PlaybackGroupBoundsKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor, let episodeLabel = detailVM.targetEpisodeLabel {
                    let groupRect = proxy[anchor]
                    episodeBadge(episodeLabel)
                        .position(x: groupRect.midX, y: groupRect.maxY)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.bottom, detailVM.targetEpisodeLabel != nil ? 12 : 0)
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
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(isOptionsDisabled ? 0.35 : 1.0))
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isOptionsDisabled)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("Playback Settings")
        .animation(.contentReveal, value: isOptionsDisabled)
    }

    private func episodeBadge(_ episodeLabel: String) -> some View {
        Text(episodeLabel)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(Color.mainOpp)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .frame(minWidth: 50)
            .glassEffect(.regular, in: Capsule())
            .transition(.scale(scale: 0.85).combined(with: .opacity))
            .accessibilityLabel(detailVM.displayItem?.type == .series ? "Up next \(episodeLabel)" : episodeLabel)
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

private struct PlaybackGroupBoundsKey: PreferenceKey {
    nonisolated static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
