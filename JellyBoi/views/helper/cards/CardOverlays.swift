//
//  CardOverlays.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/25/26.
//

import SwiftUI
import BaseColors

struct EpisodeBadge: View {
    let text: String
    var isCompact: Bool = false

    init(_ text: String, isCompact: Bool = false) {
        self.text = text
        self.isCompact = isCompact
    }

    init(text: String, isCompact: Bool = false) {
        self.text = text
        self.isCompact = isCompact
    }

    var body: some View {
        Text(text)
            .font(.system(size: isCompact ? 9.5 : 11, weight: .bold, design: .rounded))
            .foregroundStyle(Color.mainOpp)
            .lineLimit(1)
            .minimumScaleFactor(isCompact ? 0.65 : 1.0)
            .padding(.horizontal, isCompact ? 5.5 : 8)
            .padding(.vertical, isCompact ? 3 : 4)
            .frame(minWidth: isCompact ? 40 : nil)
            .glassEffect(.regular, in: Capsule())
    }
}

struct CheckmarkBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color.mainOpp)
            .padding(6)
            .glassEffect(.regular, in: Circle())
    }
}
