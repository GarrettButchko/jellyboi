//
//  HomeStatsRow.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/30/26.
//

import SwiftUI
import BaseColors

// MARK: - Home Stat Category

enum HomeStatCategory: String, Identifiable, Hashable, CaseIterable {
    case movies
    case shows
    case episodes
    case watching
    case favorites
    case completed

    var id: String { rawValue }
}

// MARK: - Home Stats Row

struct HomeStatsRow: View {
    var moviesCount: Int = 0
    var tvSeriesCount: Int = 0
    var episodeCount: Int = 0
    var inProgressCount: Int = 0
    var favoritesCount: Int = 0
    var completedCount: Int = 0
    var scrollKey: String? = nil
    var horizontalSafeAreaInsets: EdgeInsets = EdgeInsets()
    var onSelectStat: ((HomeStatCategory) -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    HomeStatBubble(label: "Movies", value: moviesCount, icon: "film") {
                        onSelectStat?(.movies)
                    }
                    HomeStatsDoubleBubble(
                        leftLabel: "Shows", leftValue: tvSeriesCount, leftIcon: "tv",
                        rightLabel: "Episodes", rightValue: episodeCount, rightIcon: "film.stack",
                        onSelectLeft: { onSelectStat?(.shows) },
                        onSelectRight: { onSelectStat?(.episodes) }
                    )
                    HomeStatBubble(label: "Watching", value: inProgressCount, icon: "play.circle") {
                        onSelectStat?(.watching)
                    }
                    HomeStatBubble(label: "Favorites", value: favoritesCount, icon: "heart.fill") {
                        onSelectStat?(.favorites)
                    }
                    HomeStatBubble(label: "Completed", value: completedCount, icon: "checkmark.circle.fill") {
                        onSelectStat?(.completed)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .safeAreaPadding(.leading, horizontalSafeAreaInsets.leading)
        .safeAreaPadding(.trailing, horizontalSafeAreaInsets.trailing)
        .rememberHorizontalScrollPosition(id: scrollKey)
    }

}

// MARK: - Stat Bubbles

struct HomeStatBubble: View {
    let label: String
    let value: Int
    let icon: String
    var onSelect: (() -> Void)? = nil

    var body: some View {
        Button {
            onSelect?()
        } label: {
            StatSegmentLabel(label: label, value: value, icon: icon, spacing: 6)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular.interactive(), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressFeedbackButtonStyle(opacity: 0.6, animation: .easeInOut(duration: 0.15)))
        .accessibilityLabel("\(value) \(label)")
    }
}

struct HomeStatsDoubleBubble: View {
    let leftLabel: String
    let leftValue: Int
    let leftIcon: String
    let rightLabel: String
    let rightValue: Int
    let rightIcon: String
    var onSelectLeft: (() -> Void)? = nil
    var onSelectRight: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Button {
                onSelectLeft?()
            } label: {
                StatSegmentLabel(label: leftLabel, value: leftValue, icon: leftIcon, spacing: 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedbackButtonStyle(opacity: 0.6, animation: .easeInOut(duration: 0.15)))
            .accessibilityLabel("\(leftValue) \(leftLabel)")

            Text("•")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.mainOpp.opacity(0.3))

            Button {
                onSelectRight?()
            } label: {
                StatSegmentLabel(label: rightLabel, value: rightValue, icon: rightIcon, spacing: 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressFeedbackButtonStyle(opacity: 0.6, animation: .easeInOut(duration: 0.15)))
            .accessibilityLabel("\(rightValue) \(rightLabel)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

private struct StatSegmentLabel: View {
    let label: String
    let value: Int
    let icon: String
    let spacing: CGFloat

    var body: some View {
        HStack(spacing: spacing) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.mainOpp)
            Text("\(value)")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Color.mainOpp)
            Text(label)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.mainOpp.opacity(0.6))
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        HomeStatsRow(
            moviesCount: 120,
            tvSeriesCount: 14,
            episodeCount: 340,
            inProgressCount: 5,
            favoritesCount: 22,
            completedCount: 88
        )
    }
    .background(Color.bg)
}
