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
                Text(episodeLabel)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.mainOpp)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 4)
                    .frame(width: 50)
                    .glassEffect(.regular, in: Capsule())
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .accessibilityLabel(detailVM.displayItem?.type == .series ? "Up next \(episodeLabel)" : episodeLabel)
            }

            if detailVM.shouldShowOptionsButton {
                let isOptionsDisabled = detailVM.isPlayDisabled
                Button {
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
