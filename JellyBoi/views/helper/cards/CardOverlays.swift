//
//  CardOverlays.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/25/26.
//

import SwiftUI
import BaseColors

extension Color {
    static var cardOverlay: Color {
        Color.main.opacity(0.7)
    }
}

struct EpisodeBadge: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    init(text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.mainOpp)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.cardOverlay, in: Capsule())
    }
}

struct CheckmarkBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.mainOpp)
            .padding(6)
            .background(Color.cardOverlay, in: Capsule())
    }
}
