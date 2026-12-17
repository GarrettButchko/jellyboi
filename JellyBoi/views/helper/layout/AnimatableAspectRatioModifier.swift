//
//  AnimatableAspectRatioModifier.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/9/26.
//

import SwiftUI

/// A view modifier that animates changes to aspect ratio smoothly over time
/// by interpolating `aspectRatio` on each frame rather than snapping to the new size,
/// optionally capping height (and proportionally width) to a maximum height.
struct AnimatableAspectRatioModifier: AnimatableModifier {
    var aspectRatio: CGFloat
    var maxHeight: CGFloat? = nil

    var animatableData: CGFloat {
        get { aspectRatio }
        set { aspectRatio = newValue }
    }

    func body(content: Content) -> some View {
        let safeRatio = max(aspectRatio, 0.01)
        if let maxHeight, maxHeight > 0 {
            content
                .aspectRatio(safeRatio, contentMode: .fit)
                .frame(maxWidth: maxHeight * safeRatio, maxHeight: maxHeight)
        } else {
            content
                .aspectRatio(safeRatio, contentMode: .fit)
        }
    }
}

extension View {
    /// Constrains this view's dimensions to the specified aspect ratio with continuous animation support,
    /// optionally capping height to `maxHeight`.
    func animatableAspectRatio(_ ratio: CGFloat, maxHeight: CGFloat? = nil) -> some View {
        modifier(AnimatableAspectRatioModifier(aspectRatio: ratio, maxHeight: maxHeight))
    }
}
