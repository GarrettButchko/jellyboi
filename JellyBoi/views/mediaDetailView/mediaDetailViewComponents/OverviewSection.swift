//
//  MediaDetailOverviewSection.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/23/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI

// MARK: - Overview Section

extension MediaDetailView {

    /// Whether the synopsis text is actually rendered for the current state.
    private var isOverviewTextVisible: Bool {
        guard !detailVM.isOverviewHidden else { return false }
        return !(displayItem.overview ?? "").isEmpty
    }

    @ViewBuilder
    var overviewSection: some View {
        if isOverviewTextVisible, let overview = displayItem.overview, !overview.isEmpty {
            ExpandableText(overview)
                .padding(.horizontal, 20)
        }
    }
}
