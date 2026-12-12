//
//  VLCPlayerSurface.swift
//  JellyBoi
//
//  SwiftUI surface that hosts SwiftVLC's vmem-backed video layer.
//

import AVFoundation
import SwiftUI
import UIKit
import SwiftVLC

/// Hosts the `AVSampleBufferDisplayLayer` owned by SwiftVLC's `PiPController`.
///
/// `PiPController` receives decoded frames through libVLC's geometry-aware video
/// callbacks, so the layer gets the full-visible, zero-offset picture. That
/// avoids the sample-buffer output's crop-offset issue for software-decoded
/// legacy codecs while keeping the same layer for Picture-in-Picture.
struct VLCPlayerSurface: UIViewRepresentable {
    let engine: VLCPlaybackEngine

    func makeUIView(context: Context) -> VideoLayerHostView {
        let view = VideoLayerHostView()
        view.attach(engine.pipController.layer)
        return view
    }

    func updateUIView(_ uiView: VideoLayerHostView, context: Context) {
        uiView.attach(engine.pipController.layer)
    }

    static func dismantleUIView(_ uiView: VideoLayerHostView, coordinator: ()) {
        uiView.detach()
    }
}

final class VideoLayerHostView: UIView {
    private weak var videoLayer: AVSampleBufferDisplayLayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(_ layer: AVSampleBufferDisplayLayer) {
        guard videoLayer !== layer else { return }
        videoLayer?.removeFromSuperlayer()
        self.layer.addSublayer(layer)
        videoLayer = layer
        setNeedsLayout()
    }

    func detach() {
        videoLayer?.removeFromSuperlayer()
        videoLayer = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        videoLayer?.frame = bounds
    }
}
