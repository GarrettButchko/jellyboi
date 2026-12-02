//
//  ScreenLoadingReveal.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI

// MARK: - Loading Reveal Animation

extension Animation {
    /// Shared animation used whenever a screen swaps its loading state for real content.
    static let contentReveal: Animation = .easeInOut(duration: 0.4)
}

// MARK: - Screen Loading Reveal

/// Holds a screen's content invisible until it is fully loaded, showing only a faint
/// JellyBoi mark in the meantime, then crossfades the whole view in.
///
/// The reveal latches: once a screen has been shown, later refreshes never blank it again.
struct ScreenLoadingReveal<Content: View>: View {
    /// Whether the screen's initial content has finished loading.
    let isReady: Bool

    @ViewBuilder private let content: () -> Content

    @State private var hasRevealed = false

    init(isReady: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isReady = isReady
        self.content = content
    }

    var body: some View {
        ZStack {
            content()
                .opacity(hasRevealed ? 1 : 0)
                .allowsHitTesting(hasRevealed)
                .accessibilityHidden(!hasRevealed)

            if !hasRevealed {
                JellyBoiLoadingIndicator()
                    .transition(.opacity)
                    .accessibilityLabel("Loading")
            }
        }
        .animation(.contentReveal, value: hasRevealed)
        .onAppear {
            if isReady { hasRevealed = true }
        }
        .onChange(of: isReady) { _, ready in
            if ready { hasRevealed = true }
        }
    }
}
