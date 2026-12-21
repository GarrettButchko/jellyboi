//
//  HeroPlayButton.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/15/26.
//

import SwiftUI
import BaseColors

enum HeroPlayButtonMetrics {
    static let height: CGFloat = 42
    static let spacing: CGFloat = 9
    static let badgeBottomPadding: CGFloat = 9
}

/// Shared play-button action row used by `HeroCarousel` and `MediaDetailView`.
/// Renders the floating episode badge outside `GlassEffectContainer` so Liquid Glass
/// never composites it behind the play button.
struct HeroPlayButtonRow<Trailing: View, ContextMenuContent: View>: View {

    let itemName: String
    var isWide: Bool = false
    var isPreparing: Bool = false
    var isDisabled: Bool = false
    let playbackProgress: ItemPlaybackProgress?
    var floatingEpisodeLabel: String? = nil
    var badgeAccessibilityLabel: String? = nil
    var reservesBadgeSpace: Bool = true
    let action: () -> Void
    private let hasContextMenu: Bool
    private let contextMenu: () -> ContextMenuContent
    private let trailing: () -> Trailing

    fileprivate init(
        itemName: String,
        isWide: Bool = false,
        isPreparing: Bool = false,
        isDisabled: Bool = false,
        playbackProgress: ItemPlaybackProgress?,
        floatingEpisodeLabel: String? = nil,
        badgeAccessibilityLabel: String? = nil,
        reservesBadgeSpace: Bool = true,
        action: @escaping () -> Void,
        hasContextMenu: Bool,
        @ViewBuilder contextMenu: @escaping () -> ContextMenuContent,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.itemName = itemName
        self.isWide = isWide
        self.isPreparing = isPreparing
        self.isDisabled = isDisabled
        self.playbackProgress = playbackProgress
        self.floatingEpisodeLabel = floatingEpisodeLabel
        self.badgeAccessibilityLabel = badgeAccessibilityLabel
        self.reservesBadgeSpace = reservesBadgeSpace
        self.action = action
        self.hasContextMenu = hasContextMenu
        self.contextMenu = contextMenu
        self.trailing = trailing
    }

    init(
        itemName: String,
        isWide: Bool = false,
        isPreparing: Bool = false,
        isDisabled: Bool = false,
        playbackProgress: ItemPlaybackProgress?,
        floatingEpisodeLabel: String? = nil,
        badgeAccessibilityLabel: String? = nil,
        reservesBadgeSpace: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder contextMenu: @escaping () -> ContextMenuContent,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.init(
            itemName: itemName,
            isWide: isWide,
            isPreparing: isPreparing,
            isDisabled: isDisabled,
            playbackProgress: playbackProgress,
            floatingEpisodeLabel: floatingEpisodeLabel,
            badgeAccessibilityLabel: badgeAccessibilityLabel,
            reservesBadgeSpace: reservesBadgeSpace,
            action: action,
            hasContextMenu: true,
            contextMenu: contextMenu,
            trailing: trailing
        )
    }

    var body: some View {
        GlassEffectContainer(spacing: HeroPlayButtonMetrics.spacing) {
            HStack(spacing: HeroPlayButtonMetrics.spacing) {
                playButton
                    .anchorPreference(key: HeroPlayButtonBoundsKey.self, value: .bounds) { $0 }

                trailing()
            }
        }
        // Render the episode badge outside GlassEffectContainer so Liquid Glass never composites it behind the button.
        .overlayPreferenceValue(HeroPlayButtonBoundsKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor, let floatingEpisodeLabel {
                    let buttonRect = proxy[anchor]
                    EpisodeBadge(floatingEpisodeLabel, isCompact: true)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .accessibilityLabel(badgeAccessibilityLabel ?? "Up next \(floatingEpisodeLabel)")
                        .zIndex(1)
                        .position(x: buttonRect.midX, y: buttonRect.maxY)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.bottom, (reservesBadgeSpace && floatingEpisodeLabel != nil) ? HeroPlayButtonMetrics.badgeBottomPadding : 0)
    }

    @ViewBuilder
    private var playButton: some View {
        let button = HeroPlayButton(
            itemName: itemName,
            isWide: isWide,
            isPreparing: isPreparing,
            isDisabled: isDisabled,
            playbackProgress: playbackProgress,
            height: HeroPlayButtonMetrics.height,
            action: action
        )

        if hasContextMenu {
            button
                .contentShape(.contextMenuPreview, Capsule())
                .contextMenu {
                    contextMenu()
                }
        } else {
            button
        }
    }
}

extension HeroPlayButtonRow where ContextMenuContent == EmptyView {
    init(
        itemName: String,
        isWide: Bool = false,
        isPreparing: Bool = false,
        isDisabled: Bool = false,
        playbackProgress: ItemPlaybackProgress?,
        floatingEpisodeLabel: String? = nil,
        badgeAccessibilityLabel: String? = nil,
        reservesBadgeSpace: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.init(
            itemName: itemName,
            isWide: isWide,
            isPreparing: isPreparing,
            isDisabled: isDisabled,
            playbackProgress: playbackProgress,
            floatingEpisodeLabel: floatingEpisodeLabel,
            badgeAccessibilityLabel: badgeAccessibilityLabel,
            reservesBadgeSpace: reservesBadgeSpace,
            action: action,
            hasContextMenu: false,
            contextMenu: { EmptyView() },
            trailing: trailing
        )
    }
}

private struct HeroPlayButtonBoundsKey: PreferenceKey {
    nonisolated static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

private struct HeroPlayButton: View {
    let itemName: String
    let isWide: Bool
    let isPreparing: Bool
    let isDisabled: Bool
    let playbackProgress: ItemPlaybackProgress?
    let height: CGFloat
    let action: () -> Void

    private var isPlayDisabled: Bool {
        isPreparing || isDisabled
    }

    private var progressFontSize: CGFloat {
        isWide ? 12.5 : 12
    }

    private var labelFontSize: CGFloat {
        isWide ? 13.5 : 13
    }

    private var activeTint: Color {
        Color.main.opacity(isPlayDisabled ? 0.35 : 1.0)
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let playbackProgress {
                    HStack(spacing: isWide ? 9 : 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: progressFontSize, weight: .semibold))

                        HeroPlayProgressBar(
                            progress: playbackProgress.progress,
                            fillColor: activeTint
                        )

                        Text(playbackProgress.remainingText)
                            .font(.system(size: progressFontSize, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, isWide ? 16 : 14)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Play")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .font(.system(size: labelFontSize, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 12)
                }
            }
            .foregroundStyle(activeTint)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(
            .regular.tint(Color.mainOpp.opacity(0.95)).interactive(),
            in: Capsule()
        )
        .disabled(isPlayDisabled)
        .animation(.snappy(duration: 0.25), value: playbackProgress != nil)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        if let playbackProgress {
            return "Continue watching \(itemName), \(playbackProgress.accessibilityRemainingText)"
        }
        return "Play \(itemName)"
    }
}

private struct HeroPlayProgressBar: View {
    private static let trackHeight: CGFloat = 5
    private static let barWidth: CGFloat = 58

    let progress: Double
    let fillColor: Color

    var body: some View {
        GeometryReader { proxy in
            let totalWidth = max(proxy.size.width, Self.trackHeight)
            let clamped = min(max(progress, 0), 1)
            let fillWidth = max(Self.trackHeight, totalWidth * clamped)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.main.opacity(0.18))
                    .frame(height: Self.trackHeight)

                Capsule()
                    .fill(fillColor)
                    .frame(width: fillWidth, height: Self.trackHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(width: Self.barWidth, height: Self.trackHeight)
    }
}
