//
//  JellyBoiLoadingIndicator.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/6/26.
//

import SwiftUI
import BaseColors
import SDWebImageSwiftUI
import StatusOverlayKit

struct JellyBoiLoadingIndicator: View {
    @Environment(\.colorScheme) private var colorScheme

    var size: CGFloat = 110
    /// Very small by default so the mark reads as a quiet loading hint instead of a spinner.
    var opacity: Double = 0.05

    var body: some View {
        AnimatedImage(name: colorScheme == .light ? "jellyFishAniBlack.gif" : "jellyFishAniWhite.gif", bundle: .main)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .opacity(opacity)
            .rotationEffect(Angle(degrees: 45))
    }
}
