//
//  ActiveDownloadFloatingBar.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/23/26.
//

import SwiftUI
import BaseColors
import MarqueeText

struct ActiveDownloadFloatingBar: View {
    let state: DownloadActivityAttributes.ContentState
    let posterURL: URL?
    let onTap: () -> Void

    @Environment(AppPreferences.self) private var preferences: AppPreferences?

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                leadingIndicatorView

                VStack(alignment: .leading, spacing: 1) {
                    MarqueeText(
                        text: state.title,
                        font: UIFont.systemFont(ofSize: 12.5, weight: .semibold),
                        leftFade: 6,
                        rightFade: 10,
                        startDelay: 2.0,
                        alignment: .leading
                    )
                    .makeCompact()
                    .foregroundStyle(Color.mainOpp)
                    .id(state.title)
                    .transition(.opacity)

                    subtitleContentView
                }
                .frame(maxWidth: 140, alignment: .leading)

                Image(systemName: "chevron.up")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.mainOpp.opacity(0.4))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(height: 42)
            .glassEffect(.regular.interactive(), in: Capsule())
            .shadow(color: Color.black.opacity(0.1), radius: 8, x: 0, y: 3)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: state.itemsRemaining > 1)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: state.itemsRemaining)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: state.title)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var leadingIndicatorView: some View {
        if state.stateKind != .multiple, let posterURL {
            DownloadThumbnailView(
                imageURL: posterURL,
                isEpisode: state.isEpisode,
                size: .compact
            )
            .id("thumb-\(posterURL.absoluteString)")
            .transition(.opacity.combined(with: .scale(scale: 0.85)))
        } else {
            progressRingView
        }
    }

    private var progressRingView: some View {
        let accent = preferences?.accentColor ?? Color.appAccent
        return ZStack {
            Circle()
                .stroke(Color.mainOpp.opacity(0.12), lineWidth: 2.2)
            Circle()
                .trim(from: 0, to: max(0.06, CGFloat(state.progress)))
                .stroke(accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.3), value: state.progress)

            Image(systemName: state.status.icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(accent)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 20, height: 20)
        .id("multi-ring")
        .transition(.opacity.combined(with: .scale(scale: 0.85)))
    }

    @ViewBuilder
    private var subtitleContentView: some View {
        let leftText = state.subtitleLeftText ?? ""
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                if let icon = state.subtitleLeftIcon {
                    Image(systemName: icon)
                        .font(.system(size: 9.5, weight: .medium))
                }
                Text(leftText)
            }
            .font(.system(size: 10.5, design: .rounded))
            .foregroundStyle(state.status == .failed ? Color.red : Color.mainOpp.opacity(0.6))
            .lineLimit(1)

            Spacer(minLength: 4)

            if let right = state.subtitleRightText {
                Text(right)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.mainOpp.opacity(0.8))
            }
        }
        .id("sub-\(state.stateKind.rawValue)-\(leftText)-\(state.subtitleRightText ?? "")")
        .transition(.opacity)
    }
}
