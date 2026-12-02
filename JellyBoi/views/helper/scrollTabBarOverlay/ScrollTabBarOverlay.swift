//
//  ScrollTabBarOverlay.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/23/26.
//

import SwiftUI

/// Floating overlay rendered as the tab view's bottom accessory, directly
/// above the tab bar. Shows the active download bar.
struct ScrollTabBarOverlay: View {
    @Environment(DownloadManager.self) private var downloadManager

    @State private var sheetMode: DownloadsSheetMode?

    var body: some View {
        let entries = downloadManager.activeEntries
        let activeCount = downloadManager.activeLeaves.count
        let presentation = downloadManager.currentPresentation
        let hasActiveDownloads = !entries.isEmpty

        ZStack(alignment: .bottom) {
            if hasActiveDownloads {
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
                .animation(.spring(response: 0.38, dampingFraction: 0.78), value: activeCount)
            }
        }
        .allowsHitTesting(hasActiveDownloads)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: hasActiveDownloads)
        .sheet(item: $sheetMode) { mode in
            DownloadsSheet(mode: mode)
        }
    }
}
