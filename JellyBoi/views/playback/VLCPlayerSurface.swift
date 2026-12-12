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

    func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    func makeUIView(context: Context) -> VLCDrawableView {
        let view = VLCDrawableView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        // Touch handling belongs to the SwiftUI controls layer above this view.
        view.isUserInteractionEnabled = false
        view.insetsLayoutMarginsFromSafeArea = false
        view.preservesSuperviewLayoutMargins = false
        view.onMovedToWindow = { [weak engine] drawable in
            engine?.attachDrawable(drawable)
        }
        context.coordinator.engine = engine
        engine.attachDrawable(view)
        return view
    }

    func updateUIView(_ uiView: VLCDrawableView, context: Context) {
        uiView.isUserInteractionEnabled = false
        context.coordinator.engine = engine
    }

    static func dismantleUIView(_ uiView: VLCDrawableView, coordinator: Coordinator) {
        uiView.onMovedToWindow = nil
        coordinator.engine?.detachDrawable(uiView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: VLCDrawableView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class Coordinator {
        weak var engine: VLCPlaybackEngine?

        init(engine: VLCPlaybackEngine) {
            self.engine = engine
        }
    }
}
