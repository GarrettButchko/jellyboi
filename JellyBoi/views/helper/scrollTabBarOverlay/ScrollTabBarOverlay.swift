//
//  ScrollTabBarOverlay.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/23/26.
//

import SwiftUI
import Observation

/// Shared state that lets a single `ScrollTabBarOverlay` live at the tab bar
/// level instead of inside every individual scroll view.
@Observable
@MainActor
final class ScrollOverlayCoordinator {
    private(set) var isScrollToTopVisible: Bool = false
    private(set) var activeSourceID: UUID?

    @ObservationIgnored
    private var scrollToTopAction: (() -> Void)?

    func activate(
        _ id: UUID,
        isScrollToTopVisible: Bool,
        scrollToTop: @escaping () -> Void
    ) {
        activeSourceID = id
        scrollToTopAction = scrollToTop
        self.isScrollToTopVisible = isScrollToTopVisible
    }

    func updateScrollToTopVisibility(_ isVisible: Bool, for id: UUID) {
        guard activeSourceID == id else { return }
        isScrollToTopVisible = isVisible
    }

    func deactivate(_ id: UUID) {
        guard activeSourceID == id else { return }
        activeSourceID = nil
        scrollToTopAction = nil
        isScrollToTopVisible = false
    }

    func scrollToTop() {
        scrollToTopAction?()
    }
}

/// Floating overlay rendered as the tab view's bottom accessory, directly
/// above the tab bar. Shows the active download bar and, once the current
/// screen is scrolled past the threshold, a scroll-to-top button.
struct ScrollTabBarOverlay: View {
    let isVisible: Bool
    let action: () -> Void
    @Environment(DownloadManager.self) private var downloadManager

    @State private var sheetMode: DownloadsSheetMode?

    var body: some View {
        let entries = downloadManager.activeEntries
        let activeCount = downloadManager.activeLeaves.count
        let presentation = downloadManager.currentPresentation
        let hasActiveDownloads = !entries.isEmpty

        ZStack(alignment: .bottom) {
            if hasActiveDownloads {
                HStack(spacing: 8) {
                    ActiveDownloadFloatingBar(
                        state: presentation.state,
                        posterURL: presentation.posterURL
                    ) {
                        if entries.count == 1, let only = entries.first, only.isGroup {
                            sheetMode = .group(id: only.id)
                        } else {
                            sheetMode = .allActive
                        }
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))

                    if isVisible {
                        CircleScrollToTopButton(action: action)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.spring(response: 0.38, dampingFraction: 0.78), value: isVisible)
                .animation(.spring(response: 0.38, dampingFraction: 0.78), value: activeCount > 1)
                .animation(.spring(response: 0.38, dampingFraction: 0.78), value: activeCount)
            } else if isVisible {
                ScrollToTopButton(action: action)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .allowsHitTesting(hasActiveDownloads || isVisible)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isVisible)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: hasActiveDownloads)
        .sheet(item: $sheetMode) { mode in
            DownloadsSheet(mode: mode)
        }
    }
}
