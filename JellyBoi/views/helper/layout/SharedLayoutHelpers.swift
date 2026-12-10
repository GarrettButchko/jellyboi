//
//  SharedLayoutHelpers.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/4/26.
//

import SwiftUI

// MARK: - Responsive Layout

enum AdaptiveLayout {
    static func isWideLayout(
        for size: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        let isWideEnough = size.width >= 700 && size.height >= 500 && size.width > size.height
        if let horizontalSizeClass {
            return horizontalSizeClass == .regular && isWideEnough
        }
        return isWideEnough
    }
}

extension GridItem {
    static func adaptiveMediaColumns(for sizeClass: UserInterfaceSizeClass?) -> [GridItem] {
        [GridItem(.adaptive(minimum: sizeClass == .regular ? 160 : 110), spacing: 16)]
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

// MARK: - Press Feedback Button Style

struct PressFeedbackButtonStyle: ButtonStyle {
    var scale: CGFloat = 1.0
    var opacity: Double = 1.0
    var animation: Animation = .easeOut(duration: 0.16)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? opacity : 1.0)
            .animation(animation, value: configuration.isPressed)
    }
}
