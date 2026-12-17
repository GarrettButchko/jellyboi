//
//  HeroPlayButton.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/15/26.
//

import SwiftUI
import BaseColors

/// Capsule play button shared by the featured carousel (`TrailerHero`) and the horizontal detail action bar.
struct HeroPlayButton: View {
    let itemName: String
    let episodeLabel: String?
    var isWide: Bool = false
    var isPreparing: Bool = false
    var isDisabled: Bool = false
    let playbackProgress: ItemPlaybackProgress?
    var customHeight: CGFloat? = nil
    var customWidth: CGFloat? = nil
    var fillsAvailableWidth: Bool = false
    var progressBarWidth: CGFloat? = nil
    var foregroundColor: Color = .black
    var trackColor: Color = .black.opacity(0.18)
    var fillColor: Color = .black
    var glassTint: Color = .white.opacity(0.95)
    var usesExternalGlass: Bool = false
    let action: () -> Void

    private var height: CGFloat {
        customHeight ?? (isWide ? 44 : 40)
    }

    private var width: CGFloat {
        if let customWidth {
            return customWidth
        }
        if let playbackProgress {
            let hasHours = playbackProgress.remainingMinutes >= 60
            if episodeLabel != nil {
                if hasHours {
                    return isWide ? 232 : 208
                }
                return isWide ? 208 : 186
            }
            if hasHours {
                return isWide ? 184 : 172
            }
            return isWide ? 160 : 150
        }
        return isWide ? 140 : 136
    }

    private var progressFontSize: CGFloat {
        if customHeight != nil {
            return isWide ? 15 : 14.5
        }
        return isWide ? 15 : 14
    }

    private var labelFontSize: CGFloat {
        if customHeight != nil {
            return isWide ? 16 : 15.5
        }
        return isWide ? 16 : 15
    }

    var body: some View {
        let baseButton = Button(action: action) {
            Group {
                if let playbackProgress {
                    HStack(spacing: episodeLabel != nil ? (isWide ? 8 : 7) : (isWide ? 9 : 8)) {
                        HStack(spacing: isWide ? 7 : 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: progressFontSize, weight: .semibold))

                            if let episodeLabel {
                                Text(episodeLabel)
                                    .font(.system(size: progressFontSize, weight: .semibold, design: .rounded))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        HeroPlayProgressBar(
                            progress: playbackProgress.progress,
                            isWide: isWide || customHeight != nil,
                            trackColor: trackColor,
                            fillColor: fillColor,
                            barWidth: progressBarWidth
                        )

                        Text(playbackProgress.remainingText)
                            .font(.system(size: progressFontSize, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, episodeLabel != nil ? (isWide ? 15 : 13) : (isWide ? 16 : 14))
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(episodeLabel ?? "Play")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .font(.system(size: labelFontSize, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 12)
                }
            }
            .foregroundStyle(foregroundColor)
            .frame(width: fillsAvailableWidth ? nil : width, height: height)
            .frame(maxWidth: fillsAvailableWidth ? .infinity : nil)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)

        if usesExternalGlass {
            baseButton
                .disabled(isPreparing || isDisabled)
                .animation(.snappy(duration: 0.25), value: playbackProgress != nil)
                .accessibilityLabel(accessibilityLabel)
        } else {
            baseButton
                .glassEffect(
                    .regular.tint(glassTint).interactive(),
                    in: Capsule()
                )
                .disabled(isPreparing || isDisabled)
                .opacity((isPreparing || isDisabled) ? 0.65 : 1)
                .animation(.snappy(duration: 0.25), value: playbackProgress != nil)
                .accessibilityLabel(accessibilityLabel)
        }
    }

    private var accessibilityLabel: String {
        switch (playbackProgress, episodeLabel) {
        case let (.some(progress), .some(episode)):
            return "Continue watching \(itemName), \(episode), \(progress.accessibilityRemainingText)"
        case let (.some(progress), .none):
            return "Continue watching \(itemName), \(progress.accessibilityRemainingText)"
        case let (.none, .some(episode)):
            return "Play \(itemName), \(episode)"
        case (.none, .none):
            return "Play \(itemName)"
        }
    }
}

struct HeroPlayProgressBar: View {
    let progress: Double
    let isWide: Bool
    var trackColor: Color = .black.opacity(0.18)
    var fillColor: Color = .black
    var barWidth: CGFloat? = nil

    private var trackHeight: CGFloat {
        isWide ? 6 : 5
    }

    var body: some View {
        GeometryReader { proxy in
            let totalWidth = max(proxy.size.width, trackHeight)
            let clamped = min(max(progress, 0), 1)
            let fillWidth = max(trackHeight, totalWidth * clamped)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(height: trackHeight)

                Capsule()
                    .fill(fillColor)
                    .frame(width: fillWidth, height: trackHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: trackHeight)
        .frame(width: barWidth)
        .frame(maxWidth: barWidth == nil ? .infinity : nil)
    }
}
