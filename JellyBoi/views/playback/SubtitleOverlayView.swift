//
//  SubtitleOverlayView.swift
//  JellyBoi
//
//  Draws AetherEngine's subtitle cues over the video surface.
//

import AetherEngine
import SwiftUI
import UIKit

/// Draws text and bitmap subtitles against the displayed video rectangle.
///
/// Bitmap cues carry their authoring canvas and a normalized position. Mapping the
/// canvas width-aligned and center-anchored onto the picture keeps PGS/DVD/VobSub
/// cues aligned with the movie's metadata crop, including a cropped bottom edge.
struct SubtitleOverlayView: View {
    let engine: AetherPlaybackEngine

    var body: some View {
        GeometryReader { proxy in
            let picture = pictureRect(in: proxy.size)
            ForEach(activeCues) { cue in
                cueView(cue, in: picture)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }

    private var activeCues: [SubtitleCue] {
        let now = engine.sourceTime
        return engine.subtitleCues.filter { $0.startTime <= now && now < $0.endTime }
    }

    /// The picture rectangle the engine letterboxes inside the view.
    private func pictureRect(in container: CGSize) -> CGRect {
        let size = engine.presentationSize
        guard size.width > 0, size.height > 0,
              container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / size.width, container.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(
            x: (container.width - width) / 2,
            y: (container.height - height) / 2,
            width: width,
            height: height
        )
    }

    @ViewBuilder
    private func cueView(_ cue: SubtitleCue, in picture: CGRect) -> some View {
        switch cue.body {
        case .image(let image):
            let rect = imageRect(for: image, in: picture)
            Image(uiImage: UIImage(cgImage: image.cgImage))
                .resizable()
                .interpolation(.high)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)

        case .text(let text):
            textView(text, cue: cue, in: picture)

        case .richText(let runs):
            textView(runs.map(\.text).joined(), cue: cue, in: picture)
        }
    }

    /// The bitmap contract: normalize against the authoring canvas, then map the
    /// canvas width-aligned and center-anchored onto the displayed picture.
    private func imageRect(for image: SubtitleImage, in picture: CGRect) -> CGRect {
        let canvas = image.canvasSize
        let position = image.position
        guard canvas.width > 0, canvas.height > 0 else {
            return CGRect(
                x: picture.minX + position.minX * picture.width,
                y: picture.minY + position.minY * picture.height,
                width: position.width * picture.width,
                height: position.height * picture.height
            )
        }
        let scale = picture.width / canvas.width
        let canvasCenterY = canvas.height / 2
        return CGRect(
            x: picture.minX + position.minX * canvas.width * scale,
            y: picture.midY + (position.minY * canvas.height - canvasCenterY) * scale,
            width: position.width * canvas.width * scale,
            height: position.height * canvas.height * scale
        )
    }

    private func textView(_ text: String, cue: SubtitleCue, in picture: CGRect) -> some View {
        let fontSize = max(14, picture.height * 0.045)
        let alignment = cue.placement?.alignment ?? 2
        let y: CGFloat
        switch alignment {
        case 7, 8, 9:
            y = picture.minY + picture.height * 0.12
        case 4, 5, 6:
            y = picture.midY
        default:
            y = picture.maxY - picture.height * 0.075
        }
        return Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 1)
            .frame(width: picture.width * 0.9)
            .position(x: picture.midX, y: y)
    }
}
