//
//  PlaybackLoadingOverlay.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/13/26.
//

import SwiftUI
import BaseColors

/// Dimmed loading card shown while playback is being prepared.
struct PlaybackLoadingOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                JellyBoiLoadingIndicator(size: 56, opacity: 0.6)

                Text(message)
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .background {
                RoundedRectangle(cornerRadius: 38, style: .continuous)
                    .glassStatusCard()
            }
            .padding(.horizontal, 30)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }
}

// MARK: - Glass Card Background

/// Shared glass card surface used by full-screen status overlays.
extension Shape {
    @ViewBuilder
    func glassStatusCard() -> some View {
        if #available(iOS 26.0, *) {
            self
                .fill(.regularMaterial)
                .glassEffect(.clear, in: self)
                .shadow(color: Color.black.opacity(0.1), radius: 10, x: 0, y: 5)
        } else {
            self
                .fill(.ultraThinMaterial)
                .clipShape(self)
                .shadow(color: Color.black.opacity(0.1), radius: 10, x: 0, y: 5)
        }
    }
}
