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

    var buttonColumn: some View {
        VStack(spacing: 12) {
            if let episodeLabel = detailVM.targetEpisodeLabel {
                episodeBadge(episodeLabel)
            }

            if detailVM.shouldShowOptionsButton {
                optionsButton
            }

            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 8) {
                    if detailVM.progressVisible {
                        progressRingButton
                            .glassEffect(.regular.tint(.mainOpp.opacity(0.9)).interactive())
                            .glassEffectUnion(id: "colBut", namespace: glassNamespace)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }

                    let isPlayDisabled = detailVM.isPlayDisabled || playbackManager.isPreparing
                    Button {
                        detailVM.handlePlayTap()
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.main.opacity(isPlayDisabled ? 0.35 : 1.0))
                            .frame(width: 50, height: 50)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .disabled(isPlayDisabled)
                    .glassEffect(.regular.tint(.mainOpp.opacity(0.9)).interactive())
                    .glassEffectUnion(id: "colBut", namespace: glassNamespace)
                    .contentShape(.contextMenuPreview, Circle())
                    .contextMenu {
                        playbackMenuContent
                    }
                    .animation(.contentReveal, value: isPlayDisabled)
                }
            }
        }
        .animation(.contentReveal, value: detailVM.progressVisible)
        .animation(.contentReveal, value: detailVM.targetEpisodeLabel)
    }

    var buttonRow: some View {
        HStack(spacing: 12) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    let isPlayDisabled = detailVM.isPlayDisabled || playbackManager.isPreparing
                    let playWidth: CGFloat = detailVM.progressVisible
                        ? (horizontalSizeClass == .regular ? 120 : 112)
                        : (horizontalSizeClass == .regular ? 150 : 140)
                    HeroPlayButton(
                        itemName: detailVM.displayItem?.name ?? "item",
                        episodeLabel: nil,
                        isWide: horizontalSizeClass == .regular,
                        isPreparing: playbackManager.isPreparing,
                        isDisabled: detailVM.isPlayDisabled,
                        playbackProgress: nil,
                        customHeight: 50,
                        customWidth: playWidth,
                        foregroundColor: Color.main.opacity(isPlayDisabled ? 0.35 : 1.0),
                        trackColor: Color.main.opacity(0.18),
                        fillColor: Color.main.opacity(isPlayDisabled ? 0.35 : 1.0),
                        usesExternalGlass: true
                    ) {
                        detailVM.handlePlayTap()
                    }
                    .glassEffect(.regular.tint(.mainOpp.opacity(0.9)).interactive())
                    .glassEffectUnion(id: "rowBut", namespace: glassNamespace)
                    .contentShape(.contextMenuPreview, Capsule())
                    .contextMenu {
                        playbackMenuContent
                    }
                    .animation(.contentReveal, value: isPlayDisabled)

                    if detailVM.progressVisible {
                        progressRingButton
                            .glassEffect(.regular.tint(.mainOpp.opacity(0.9)).interactive())
                            .glassEffectUnion(id: "rowBut", namespace: glassNamespace)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
            }
            .anchorPreference(key: PlaybackGroupBoundsKey.self, value: .bounds) { $0 }

            if detailVM.shouldShowOptionsButton {
                optionsButton
            }
        }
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
        .padding(.bottom, detailVM.targetEpisodeLabel != nil ? 10 : 0)
        .animation(.contentReveal, value: detailVM.progressVisible)
        .animation(.contentReveal, value: detailVM.targetEpisodeLabel)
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

    private var optionsButton: some View {
        let isOptionsDisabled = detailVM.isPlayDisabled
        return Button {
            showOptionsSheet = true
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.mainOpp.opacity(isOptionsDisabled ? 0.35 : 1.0))
                .frame(width: 50, height: 50)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isOptionsDisabled)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("Playback Settings")
        .animation(.contentReveal, value: isOptionsDisabled)
    }

    // MARK: - Progress Ring Button

    private var progressRingButton: some View {
        let ringText = detailVM.progressRingText
        let isMultiline = ringText.contains("\n")
        return Menu {
            playbackMenuContent
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.main.opacity(0.1), lineWidth: 4)
                    .frame(width: 39, height: 39)

                if detailVM.isDisplayItemWatched {
                    Circle()
                        .stroke(Color.main, lineWidth: 4)
                        .frame(width: 39, height: 39)

                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.main)
                        .contentTransition(.symbolEffect(.replace))
                } else {
                    Circle()
                        .trim(from: 0, to: detailVM.progressValue)
                        .stroke(Color.main, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 39, height: 39)

                    Text(ringText)
                        .font(.system(size: isMultiline ? 9.5 : 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .lineLimit(isMultiline ? 2 : 1)
                        .lineSpacing(-2)
                        .minimumScaleFactor(0.65)
                        .frame(maxWidth: isMultiline ? 28 : 31)
                        .foregroundStyle(Color.main)
                }
            }
            .frame(width: 50, height: 50)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(detailVM.progressAccessibilityLabel)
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
