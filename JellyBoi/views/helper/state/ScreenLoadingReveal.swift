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
/// The reveal latches for initial data loading (`isReady`), and optionally re-masks
/// content briefly when `layoutTransitionKey` changes (e.g., portrait ↔ landscape hero shifts)
/// so reorganizing layouts do not flash awkwardly mid-transition.
struct ScreenLoadingReveal<Content: View>: View {
    /// Whether the screen's initial content has finished loading.
    let isReady: Bool

    /// Optional key whose changes trigger a brief loading mask while layout reorganizes.
    let layoutTransitionKey: AnyHashable?

    @ViewBuilder private let content: () -> Content

    @State private var hasRevealed = false
    @State private var isTransitioningLayout = false
    @State private var lastLayoutKey: AnyHashable?

    init(
        isReady: Bool,
        layoutTransitionKey: AnyHashable? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isReady = isReady
        self.layoutTransitionKey = layoutTransitionKey
        self.content = content
    }

    private var isShowingContent: Bool {
        hasRevealed && !isTransitioningLayout
    }

    var body: some View {
        ZStack {
            content()
                .opacity(isShowingContent ? 1 : 0)
                .allowsHitTesting(isShowingContent)
                .accessibilityHidden(!isShowingContent)
                .animation(isShowingContent ? .contentReveal : .linear(duration: 0.08), value: isShowingContent)

            if !isShowingContent {
                JellyBoiLoadingIndicator()
                    .transition(.opacity)
                    .accessibilityLabel("Loading")
            }
        }
        .animation(.contentReveal, value: isShowingContent)
        .onAppear {
            lastLayoutKey = layoutTransitionKey
            if isReady { hasRevealed = true }
        }
        .onChange(of: isReady) { _, ready in
            if ready { hasRevealed = true }
        }
        .onChange(of: layoutTransitionKey) { _, newKey in
            guard hasRevealed, let previousKey = lastLayoutKey, let newKey, newKey != previousKey else {
                lastLayoutKey = newKey
                return
            }
            lastLayoutKey = newKey
            isTransitioningLayout = true
        }
        .task(id: layoutTransitionKey) {
            guard isTransitioningLayout else { return }
            // Give the new orientation/layout pass a brief beat to settle before fading back in.
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            isTransitioningLayout = false
        }
    }
}
