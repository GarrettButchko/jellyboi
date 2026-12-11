//
//  VLCPlayerSurface.swift
//  JellyBoi
//
//  SwiftUI surface that hosts libVLC's drawable view.
//

import SwiftUI
import UIKit

struct VLCPlayerSurface: UIViewRepresentable {
    let engine: VLCPlaybackEngine

    func makeUIView(context: Context) -> UIView {
        // Touch handling belongs to the SwiftUI controls layer above this view.
        engine.surfaceView.isUserInteractionEnabled = false
        return engine.surfaceView
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // libVLC resizes the drawable itself; nothing to update here.
        uiView.isUserInteractionEnabled = false
    }
}
