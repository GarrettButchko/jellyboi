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
    let shouldLoad: Bool
    let focalAnchor: CGPoint
    let artworkCache: any ArtworkCacheServiceProtocol
    let onLoadFinished: (() -> Void)?

    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?
    @State private var focalCenter: CGPoint
    @State private var imageOpacity: Double

    private struct LoadTaskKey: Equatable {
        let url: URL
        let shouldLoad: Bool
    }

    init(
        url: URL,
        isActive: Bool,
        shouldLoad: Bool = true,
        focalAnchor: CGPoint = CGPoint(x: 0.5, y: 0.5),
        artworkCache: any ArtworkCacheServiceProtocol,
        onLoadFinished: (() -> Void)? = nil
    ) {
        self.url = url
        self.isActive = isActive
        self.shouldLoad = shouldLoad
        self.focalAnchor = focalAnchor
        self.artworkCache = artworkCache
        self.onLoadFinished = onLoadFinished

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
        .task(id: LoadTaskKey(url: url, shouldLoad: shouldLoad)) {
            guard shouldLoad else { return }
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
            onLoadFinished?()
            return
        }

        let options: SDWebImageOptions = isActive
            ? [.avoidAutoSetImage, .retryFailed, .highPriority]
            : [.avoidAutoSetImage, .retryFailed]
        let image = await artworkCache.loadImage(for: url, options: options, context: nil)

        guard !Task.isCancelled else { return }
        guard let image else {
            onLoadFinished?()
            return
        }

        let resolvedCenter: CGPoint
        if let cachedCenter = HeroArtworkCenterCache.center(for: url) {
            resolvedCenter = cachedCenter
        } else if let cgImage = image.cgImage {
            let orientation = HeroFocalPointDetector.cgImageOrientation(from: image.imageOrientation)
            let result = await HeroArtworkCenterCache.detectFocalCenter(
                for: url,
                cgImage: cgImage,
                orientation: orientation
            )
            guard !Task.isCancelled else { return }

            switch result {
            case .resolved(let detected):
                resolvedCenter = detected ?? CGPoint(x: 0.5, y: 0.5)
                HeroArtworkCenterCache.store(resolvedCenter, for: url)
            case .timedOut:
                // Fall back to center without poisoning the persistent cache.
                resolvedCenter = CGPoint(x: 0.5, y: 0.5)
            }
        } else {
            resolvedCenter = CGPoint(x: 0.5, y: 0.5)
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
        onLoadFinished?()
    }
}

@MainActor
private enum HeroArtworkCenterCache {
    private nonisolated struct StoredPoint: Codable, Sendable {
        let x: Double
        let y: Double

        var cgPoint: CGPoint { CGPoint(x: x, y: y) }

        init(_ point: CGPoint) {
            self.x = Double(point.x)
            self.y = Double(point.y)
        }
    }

    private nonisolated struct PersistedState: Codable, Sendable {
        var order: [String]
        var centers: [String: StoredPoint]
    }

    private static var centers: [String: CGPoint] = [:]
    private static var order: [String] = []
    private static var inFlightDetections: [String: Task<HeroFocalPointDetector.DetectionResult, Never>] = [:]
    private static var hasLoadedFromDisk = false
    private static var pendingSaveTask: Task<Void, Never>?
    private static let maxEntries = 256
    private static let cacheFileName = "hero_artwork_focal_centers.json"

    private static let volatileQueryParameters: Set<String> = [
        "maxwidth", "maxheight", "width", "height", "quality", "format", "fillwidth", "fillheight"
    ]

    private static var cacheFileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(cacheFileName, isDirectory: false)
    }

    static func center(for url: URL) -> CGPoint? {
        loadFromDiskIfNeeded()
        let key = cacheKey(for: url)
        guard let point = centers[key] else { return nil }
        touchKey(key)
        return point
    }

    /// Deduplicates concurrent Vision requests for the same artwork key (e.g. duplicate
    /// carousel sentinel slots) so detection runs once and callers share the result.
    /// The underlying task is detached so one caller cancelling won't abort another.
    static func detectFocalCenter(
        for url: URL,
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> HeroFocalPointDetector.DetectionResult {
        let key = cacheKey(for: url)
        let task: Task<HeroFocalPointDetector.DetectionResult, Never>
        if let existing = inFlightDetections[key] {
            task = existing
        } else {
            let newTask = Task.detached(priority: .userInitiated) {
                await HeroFocalPointDetector.detectFocalCenter(
                    cgImage: cgImage,
                    orientation: orientation
                )
            }
            inFlightDetections[key] = newTask
            task = newTask
        }

        let result = await task.value
        inFlightDetections.removeValue(forKey: key)
        return result
    }

    static func store(_ center: CGPoint, for url: URL) {
        loadFromDiskIfNeeded()
        let key = cacheKey(for: url)
        centers[key] = center
        touchKey(key)

        while order.count > maxEntries {
            let evicted = order.removeFirst()
            centers.removeValue(forKey: evicted)
        }
        scheduleSave()
    }

    /// Derives a stable key from Jellyfin item ID, image type, and tag so URL sizing/quality
    /// variations still share the same focal point entry across screens and launches.
    private static func cacheKey(for url: URL) -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }

        let pathParts = url.pathComponents.filter { $0 != "/" }
        if let itemsIndex = pathParts.firstIndex(where: { $0.caseInsensitiveCompare("Items") == .orderedSame }),
           pathParts.count > itemsIndex + 3,
           pathParts[itemsIndex + 2].caseInsensitiveCompare("Images") == .orderedSame {
            let itemID = pathParts[itemsIndex + 1]
            let imageType = pathParts[itemsIndex + 3]
            let imageIndex = pathParts.count > itemsIndex + 4 ? pathParts[itemsIndex + 4] : nil
            let tag = components.queryItems?.first(where: {
                $0.name.caseInsensitiveCompare("tag") == .orderedSame
            })?.value

            var keyParts = [itemID, imageType]
            if let imageIndex, !imageIndex.isEmpty {
                keyParts.append(imageIndex)
            }
            if let tag, !tag.isEmpty {
                keyParts.append(tag)
            }
            return keyParts.joined(separator: "|")
        }

        var normalized = components
        if let items = normalized.queryItems {
            let filtered = items
                .filter { !volatileQueryParameters.contains($0.name.lowercased()) }
                .sorted { $0.name.lowercased() < $1.name.lowercased() }
            normalized.queryItems = filtered.isEmpty ? nil : filtered
        }
        return normalized.string ?? url.absoluteString
    }

    private static func touchKey(_ key: String) {
        if let existingIndex = order.firstIndex(of: key) {
            if existingIndex == order.count - 1 { return }
            order.remove(at: existingIndex)
        }
        order.append(key)
    }

    private static func loadFromDiskIfNeeded() {
        guard !hasLoadedFromDisk else { return }
        hasLoadedFromDisk = true
        guard let fileURL = cacheFileURL,
              let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return
        }
        order = state.order.filter { state.centers[$0] != nil }
        centers = state.centers.mapValues(\.cgPoint)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            centers.removeValue(forKey: evicted)
        }
    }

    private static func scheduleSave() {
        pendingSaveTask?.cancel()
        guard let fileURL = cacheFileURL else { return }
        let snapshot = PersistedState(
            order: order,
            centers: centers.mapValues(StoredPoint.init)
        )
        pendingSaveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled,
                  let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

private nonisolated enum HeroFocalPointDetector {
    enum DetectionResult: Sendable {
        case resolved(CGPoint?)
        case timedOut
    }

    private enum VisionTaskOutcome: Sendable {
        case face(CGPoint?)
        case saliency(CGPoint?)
    }

    private struct FocalParameters {
        let minArea: CGFloat
        let secondaryAreaRatio: CGFloat
        let maxSpreadWidth: CGFloat
        let maxSpreadHeight: CGFloat
    }

    private final class WarmupState: @unchecked Sendable {
        private let lock = NSLock()
        private var hasWarmedUp = false

        var timeoutMilliseconds: Int {
            lock.lock()
            defer { lock.unlock() }
            return hasWarmedUp ? 500 : 1200
        }

        func markWarmedUp() {
            lock.lock()
            hasWarmedUp = true
            lock.unlock()
        }
    }

    /// Face and saliency detection operate accurately on a compact thumbnail and avoid
    /// decoding/processing full-resolution artwork through Vision.
    private static let maxVisionDimension: CGFloat = 384
    private static let warmupState = WarmupState()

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
    ) async -> DetectionResult {
        let timeoutMs = warmupState.timeoutMilliseconds
        return await withTaskGroup(of: DetectionResult.self) { group in
            group.addTask(priority: .userInitiated) {
                let thumbnail = downscaleIfNeeded(cgImage, maxDimension: maxVisionDimension)
                guard !Task.isCancelled else { return .timedOut }
                let center = await runVisionDetection(cgImage: thumbnail, orientation: orientation)
                return Task.isCancelled ? .timedOut : .resolved(center)
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(timeoutMs))
                return .timedOut
            }
            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }
    }

    private static func downscaleIfNeeded(_ cgImage: CGImage, maxDimension: CGFloat) -> CGImage {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        guard longest > maxDimension, width > 0, height > 0 else { return cgImage }

        let scale = maxDimension / longest
        let targetWidth = max(1, Int((width * scale).rounded()))
        let targetHeight = max(1, Int((height * scale).rounded()))

        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cgImage
        }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage() ?? cgImage
    }

    /// Runs face and attention-based saliency detection concurrently so fallback doesn't pay
    /// for two sequential inference passes, while still preferring faces when detected.
    private static func runVisionDetection(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> CGPoint? {
        let supportsFace = !DetectFaceRectanglesRequest.supportedRevisions.isEmpty
        let supportsSaliency = !GenerateAttentionBasedSaliencyImageRequest.supportedRevisions.isEmpty
        guard supportsFace || supportsSaliency else { return nil }

        let result: CGPoint? = await withTaskGroup(of: VisionTaskOutcome.self) { group in
            if supportsFace {
                group.addTask(priority: .userInitiated) {
                    let center = await detectCenter(
                        params: FocalParameters(minArea: 0.004, secondaryAreaRatio: 0.35, maxSpreadWidth: 0.55, maxSpreadHeight: 0.50),
                        operation: {
                            try await DetectFaceRectanglesRequest()
                                .perform(on: cgImage, orientation: orientation)
                                .map(\.boundingBox.cgRect)
                        }
                    )
                    return .face(center)
                }
            }

            if supportsSaliency {
                group.addTask(priority: .userInitiated) {
                    let center = await detectCenter(
                        params: FocalParameters(minArea: 0.005, secondaryAreaRatio: 0.35, maxSpreadWidth: 0.65, maxSpreadHeight: 0.55),
                        operation: {
                            try await GenerateAttentionBasedSaliencyImageRequest()
                                .perform(on: cgImage, orientation: orientation)
                                .salientObjects
                                .map(\.boundingBox.cgRect)
                        }
                    )
                    return .saliency(center)
                }
            }

            var faceFinished = !supportsFace
            var saliencyFinished = !supportsSaliency
            var saliencyResult: CGPoint?

            for await outcome in group {
                switch outcome {
                case .face(let center):
                    faceFinished = true
                    if let center {
                        group.cancelAll()
                        return center
                    }
                    if saliencyFinished {
                        return saliencyResult
                    }
                case .saliency(let center):
                    saliencyFinished = true
                    saliencyResult = center
                    if faceFinished {
                        return saliencyResult
                    }
                }
            }

            return saliencyResult
        }

        if !Task.isCancelled {
            warmupState.markWarmedUp()
        }
        return result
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
