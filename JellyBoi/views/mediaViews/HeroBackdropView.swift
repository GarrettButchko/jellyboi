//
//  HeroBackdropView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 9/9/26.
//

import SwiftUI
import SDWebImage

/// A full-bleed, blurred backdrop image with top-to-bottom gradient fading.
/// Shared between the ambient backdrop in `HomeView` and the hero background in `MediaDetailView`.
struct HeroBackdropView: View {
    let urls: [URL]
    var height: CGFloat = 1150
    var blurRadius: CGFloat = 40
    var isFlipped: Bool = false
    var gradientColors: [Color] = [.black, .black.opacity(0.5), .clear]
    var ignoresSafeAreaEdges: Edge.Set = .all

    @Environment(AppDependencies.self) private var dependencies: AppDependencies?

    @State private var imageA: UIImage?
    @State private var imageB: UIImage?
    @State private var showingB = false
    @State private var contentOpacity: Double = 0
    @State private var loadedKey: LoadKey?

    private struct TaskKey: Equatable {
        let urls: [URL]
        let blurRadius: CGFloat
    }

    private struct LoadKey: Equatable {
        let url: URL
        let blurRadius: CGFloat
    }

    init(
        urls: [URL],
        height: CGFloat = 1150,
        blurRadius: CGFloat = 40,
        isFlipped: Bool = false,
        gradientColors: [Color] = [.black, .black.opacity(0.5), .clear],
        ignoresSafeAreaEdges: Edge.Set = .all
    ) {
        self.urls = urls
        self.height = height
        self.blurRadius = blurRadius
        self.isFlipped = isFlipped
        self.gradientColors = gradientColors
        self.ignoresSafeAreaEdges = ignoresSafeAreaEdges

        let context = Self.blurContext(radius: blurRadius)
        for url in urls {
            if let cached = SDWebImageManager.shared.memoryCachedImage(for: url, context: context) {
                _imageA = State(initialValue: cached)
                _contentOpacity = State(initialValue: 1)
                _loadedKey = State(initialValue: LoadKey(url: url, blurRadius: blurRadius))
                break
            }
        }
    }

    init(
        url: URL?,
        itemID: String? = nil,
        height: CGFloat = 1150,
        blurRadius: CGFloat = 40,
        isFlipped: Bool = false,
        gradientColors: [Color] = [.black, .black.opacity(0.5), .clear],
        ignoresSafeAreaEdges: Edge.Set = .all
    ) {
        self.init(
            urls: url.map { [$0] } ?? [],
            height: height,
            blurRadius: blurRadius,
            isFlipped: isFlipped,
            gradientColors: gradientColors,
            ignoresSafeAreaEdges: ignoresSafeAreaEdges
        )
    }

    static func blurContext(radius: CGFloat) -> [SDWebImageContextOption: Any]? {
        guard radius > 0 else { return nil }
        return [.imageTransformer: DownscaleBlurTransformer(blurRadius: radius)]
    }

    var body: some View {
        ZStack {
            if let imageA { backdropImage(imageA) }
            if let imageB { backdropImage(imageB).opacity(showingB ? 1 : 0) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .mask(LinearGradient(colors: gradientColors, startPoint: .top, endPoint: .bottom))
        .opacity(contentOpacity)
        .ignoresSafeArea(edges: ignoresSafeAreaEdges)
        .task(id: TaskKey(urls: urls, blurRadius: blurRadius)) {
            await loadBackdrop()
        }
    }

    private func backdropImage(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .scaleEffect(x: isFlipped ? -1 : 1, y: 1)
    }

    @MainActor
    private func loadBackdrop() async {
        let context = Self.blurContext(radius: blurRadius)
        for url in urls {
            guard !Task.isCancelled else { return }
            let key = LoadKey(url: url, blurRadius: blurRadius)
            if key == loadedKey, imageA != nil || imageB != nil {
                if contentOpacity < 1 {
                    withAnimation(.easeInOut(duration: 0.35)) { contentOpacity = 1 }
                }
                return
            }
            if let image = await fetchImage(for: url, context: context) {
                guard !Task.isCancelled else { return }
                show(image, for: key)
                return
            }
        }
        guard !Task.isCancelled else { return }
        loadedKey = nil
        withAnimation(.easeInOut(duration: 0.35)) { contentOpacity = 0 }
    }

    @MainActor
    private func show(_ image: UIImage, for key: LoadKey) {
        loadedKey = key
        if contentOpacity < 0.05 || (imageA == nil && imageB == nil) {
            imageA = image
            imageB = nil
            showingB = false
            withAnimation(.easeInOut(duration: 0.35)) { contentOpacity = 1 }
            return
        }
        if showingB {
            imageA = image
            withAnimation(.easeInOut(duration: 0.45)) { showingB = false }
        } else {
            imageB = image
            withAnimation(.easeInOut(duration: 0.45)) { showingB = true }
        }
    }

    private func fetchImage(for url: URL, context: [SDWebImageContextOption: Any]?) async -> UIImage? {
        let options: SDWebImageOptions = [.avoidAutoSetImage, .retryFailed]
        if let artworkCache = dependencies?.artworkCache {
            return await artworkCache.loadImage(for: url, options: options, context: context)
        }
        return await SDWebImageManager.shared.loadImageAsync(for: url, options: options, context: context)
    }
}

private final class DownscaleBlurTransformer: NSObject, SDImageTransformer, @unchecked Sendable {
    let maxDimension: CGFloat = 180
    let blurRadius: CGFloat

    init(blurRadius: CGFloat) {
        self.blurRadius = blurRadius
    }

    var preserveImageMetadata: Bool { false }

    var transformerKey: String {
        "DownscaleBlur(\(Int(maxDimension)),\(blurRadius))"
    }

    func transformedImage(with image: UIImage, forKey key: String) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let longest = max(size.width * image.scale, size.height * image.scale)
        let resized: UIImage
        if longest > maxDimension {
            let scale = maxDimension / longest
            let targetSize = CGSize(
                width: max(1, (size.width * image.scale * scale).rounded()),
                height: max(1, (size.height * image.scale * scale).rounded())
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            resized = image
        }
        return SDImageBlurTransformer(radius: blurRadius).transformedImage(with: resized, forKey: key)
    }
}
