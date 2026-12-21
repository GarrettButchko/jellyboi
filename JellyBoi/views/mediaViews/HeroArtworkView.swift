//
//  HeroArtworkView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/21/26.
//

import SwiftUI
import UIKit
import Vision
import ImageIO
import BaseColors
import SDWebImageSwiftUI
import SDWebImage

// MARK: - Shared Hero Placeholder

/// Branded artwork placeholder shared between `HeroCarousel` and `MediaDetailView`.
struct HeroArtworkPlaceholder: View {
    var iconSize: CGFloat = 84

    var body: some View {
        Rectangle()
            .fill(Color.sub)
            .overlay {
                Image("Jellyboi")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    //keep opacity like this please
                    .foregroundStyle(Color.mainOpp.opacity(0.05))
                    .rotationEffect(.degrees(45))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shared Hero Title

/// Shared logo-with-text-fallback title view used by `HeroCarousel` and `MediaDetailView`.
/// Handles logo failures gracefully, fades logos in with `.contentReveal`, and applies a
/// consistent drop shadow and white fallback color for legibility over dark hero scrims.
struct HeroTitleView: View {
    let title: String
    let logoURL: URL?
    var maxLogoWidth: CGFloat = 310
    var maxLogoHeight: CGFloat = 94
    var alignment: HorizontalAlignment = .center
    var fallbackFont: Font = .system(.title2, design: .rounded, weight: .bold)

    @State private var logoLoadFailed = false

    private var frameAlignment: Alignment {
        alignment == .leading ? .leading : .center
    }

    private var textAlignment: TextAlignment {
        alignment == .leading ? .leading : .center
    }

    var body: some View {
        Group {
            if let logoURL, !logoLoadFailed {
                WebImage(
                    url: logoURL,
                    transaction: Transaction(animation: .contentReveal)
                ) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFit()
                            .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 2)
                            .transition(.opacity)
                    } else {
                        fallbackTitle
                    }
                }
                .onFailure { _ in
                    logoLoadFailed = true
                }
                .id(logoURL)
                .frame(maxWidth: maxLogoWidth, maxHeight: maxLogoHeight, alignment: frameAlignment)
            } else if !title.isEmpty {
                fallbackTitle
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .onChange(of: logoURL) { _, _ in
            logoLoadFailed = false
        }
    }

    private var fallbackTitle: some View {
        Text(title)
            .font(fallbackFont)
            .multilineTextAlignment(textAlignment)
            .lineLimit(2)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Smart Focal-Centered Artwork

/// Loads a hero card's artwork off-screen, detects its visual focal center on-device
/// via Vision (when supported by the device), and fades the image in already centered
/// on the subject so it never shifts after appearing.
struct HeroArtworkView: View {
    let url: URL
    let isActive: Bool
    let focalAnchor: CGPoint
    let artworkCache: any ArtworkCacheServiceProtocol

    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?
    @State private var focalCenter: CGPoint
    @State private var imageOpacity: Double

    init(
        url: URL,
        isActive: Bool,
        focalAnchor: CGPoint = CGPoint(x: 0.5, y: 0.5),
        artworkCache: any ArtworkCacheServiceProtocol
    ) {
        self.url = url
        self.isActive = isActive
        self.focalAnchor = focalAnchor
        self.artworkCache = artworkCache

        if let cachedImage = artworkCache.memoryCachedImage(for: url),
           let cachedCenter = HeroArtworkCenterCache.center(for: url) {
            _loadedImage = State(initialValue: cachedImage)
            _loadedURL = State(initialValue: url)
            _focalCenter = State(initialValue: cachedCenter)
            _imageOpacity = State(initialValue: 1.0)
        } else {
            _loadedImage = State(initialValue: nil)
            _loadedURL = State(initialValue: nil)
            _focalCenter = State(initialValue: CGPoint(x: 0.5, y: 0.5))
            _imageOpacity = State(initialValue: 0.0)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .overlay {
                    if let image = loadedImage {
                        croppedImage(image, in: proxy.size)
                            .opacity(imageOpacity)
                    }
                }
                .clipped()
        }
        .task(id: url) {
            await loadAndCenterArtwork()
        }
    }

    @ViewBuilder
    private func croppedImage(_ image: UIImage, in size: CGSize) -> some View {
        let imgSize = image.size
        if imgSize.width > 0, imgSize.height > 0, size.width > 0, size.height > 0 {
            let scale = max(size.width / imgSize.width, size.height / imgSize.height)
            let renderedW = imgSize.width * scale
            let renderedH = imgSize.height * scale
            let excessW = max(0, renderedW - size.width)
            let excessH = max(0, renderedH - size.height)
            let rawDX = (focalAnchor.x - 0.5) * size.width - (focalCenter.x - 0.5) * renderedW
            let rawDY = (focalAnchor.y - 0.5) * size.height - (focalCenter.y - 0.5) * renderedH
            let dx = min(max(rawDX, -excessW / 2), excessW / 2)
            let dy = min(max(rawDY, -excessH / 2), excessH / 2)

            Image(uiImage: image)
                .resizable()
                .frame(width: renderedW, height: renderedH)
                .offset(x: dx, y: dy)
                .frame(width: size.width, height: size.height)
                .clipped()
        }
    }

    private func loadAndCenterArtwork() async {
        if loadedURL == url, loadedImage != nil {
            if imageOpacity < 1 {
                imageOpacity = 1
            }
            return
        }

        let options: SDWebImageOptions = isActive
            ? [.avoidAutoSetImage, .retryFailed, .highPriority]
            : [.avoidAutoSetImage, .retryFailed]
        let image = await artworkCache.loadImage(for: url, options: options, context: nil)

        guard !Task.isCancelled, let image else { return }

        let resolvedCenter: CGPoint
        if let cachedCenter = HeroArtworkCenterCache.center(for: url) {
            resolvedCenter = cachedCenter
        } else {
            let detected: CGPoint?
            if let cgImage = image.cgImage {
                let orientation = HeroFocalPointDetector.cgImageOrientation(from: image.imageOrientation)
                detected = await HeroFocalPointDetector.detectFocalCenter(
                    cgImage: cgImage,
                    orientation: orientation
                )
                guard !Task.isCancelled else { return }
            } else {
                detected = nil
            }
            resolvedCenter = detected ?? CGPoint(x: 0.5, y: 0.5)
            HeroArtworkCenterCache.store(resolvedCenter, for: url)
        }

        focalCenter = resolvedCenter
        loadedImage = image
        loadedURL = url

        if imageOpacity < 1 {
            withAnimation(.contentReveal) {
                imageOpacity = 1
            }
        }
    }
}

@MainActor
private enum HeroArtworkCenterCache {
    private static var centers: [URL: CGPoint] = [:]
    private static var order: [URL] = []
    private static let maxEntries = 48

    static func center(for url: URL) -> CGPoint? {
        centers[url]
    }

    static func store(_ center: CGPoint, for url: URL) {
        if centers[url] == nil {
            order.append(url)
            if order.count > maxEntries {
                let evicted = order.removeFirst()
                centers.removeValue(forKey: evicted)
            }
        }
        centers[url] = center
    }
}

private nonisolated enum HeroFocalPointDetector {
    private struct FocalParameters {
        let minArea: CGFloat
        let secondaryAreaRatio: CGFloat
        let maxSpreadWidth: CGFloat
        let maxSpreadHeight: CGFloat
    }

    static func cgImageOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    static func detectFocalCenter(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> CGPoint? {
        await withTaskGroup(of: CGPoint?.self) { group in
            group.addTask(priority: .userInitiated) {
                await runVisionDetection(cgImage: cgImage, orientation: orientation)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func runVisionDetection(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> CGPoint? {
        if !DetectFaceRectanglesRequest.supportedRevisions.isEmpty,
           let faceCenter = await detectCenter(
               params: FocalParameters(minArea: 0.004, secondaryAreaRatio: 0.35, maxSpreadWidth: 0.55, maxSpreadHeight: 0.50),
               operation: {
                   try await DetectFaceRectanglesRequest()
                       .perform(on: cgImage, orientation: orientation)
                       .map(\.boundingBox.cgRect)
               }
           ) {
            return faceCenter
        }

        if !GenerateAttentionBasedSaliencyImageRequest.supportedRevisions.isEmpty {
            return await detectCenter(
                params: FocalParameters(minArea: 0.005, secondaryAreaRatio: 0.35, maxSpreadWidth: 0.65, maxSpreadHeight: 0.55),
                operation: {
                    try await GenerateAttentionBasedSaliencyImageRequest()
                        .perform(on: cgImage, orientation: orientation)
                        .salientObjects
                        .map(\.boundingBox.cgRect)
                }
            )
        }

        return nil
    }

    private static func detectCenter(
        params: FocalParameters,
        operation: () async throws -> [CGRect]
    ) async -> CGPoint? {
        do {
            let rects = try await operation()
            return focalCenter(from: rects, params: params)
        } catch {
            // On-device Vision model unavailable or failed; fall through gracefully.
            return nil
        }
    }

    private static func focalCenter(from rects: [CGRect], params: FocalParameters) -> CGPoint? {
        let valid = rects.filter { $0.width * $0.height >= params.minArea }
        guard let largest = valid.max(by: { $0.width * $0.height < $1.width * $1.height }) else {
            return nil
        }

        let largestArea = largest.width * largest.height
        let significant = valid.filter { ($0.width * $0.height) >= largestArea * params.secondaryAreaRatio }
        let union = significant.reduce(largest) { $0.union($1) }

        let targetX: CGFloat
        let targetY: CGFloat
        if union.width <= params.maxSpreadWidth && union.height <= params.maxSpreadHeight {
            var totalWeight: CGFloat = 0
            var weightedX: CGFloat = 0
            var weightedY: CGFloat = 0
            for rect in significant {
                let area = rect.width * rect.height
                totalWeight += area
                weightedX += rect.midX * area
                weightedY += rect.midY * area
            }
            targetX = totalWeight > 0 ? weightedX / totalWeight : largest.midX
            targetY = totalWeight > 0 ? weightedY / totalWeight : largest.midY
        } else {
            targetX = largest.midX
            targetY = largest.midY
        }

        let x = min(max(targetX, 0), 1)
        let y = min(max(1.0 - targetY, 0), 1)
        return CGPoint(x: x, y: y)
    }
}
