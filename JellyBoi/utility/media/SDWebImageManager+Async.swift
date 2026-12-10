//
//  SDWebImageManager+Async.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/4/26.
//

import Foundation
import UIKit
import SDWebImage

extension SDWebImageManager {
    /// Returns an image from SDWebImage's in-memory cache for the given URL and optional context.
    func memoryCachedImage(for url: URL, context: [SDWebImageContextOption: Any]? = nil) -> UIImage? {
        guard let cacheKey = cacheKey(for: url, context: context) else { return nil }
        return SDImageCache.shared.imageFromMemoryCache(forKey: cacheKey)
    }

    /// Asynchronously loads an image via `SDWebImageManager`, checking the memory cache first
    /// and supporting Swift concurrency task cancellation.
    func loadImageAsync(
        for url: URL,
        options: SDWebImageOptions = [.avoidAutoSetImage, .retryFailed],
        context: [SDWebImageContextOption: Any]? = nil
    ) async -> UIImage? {
        (await loadImageResultAsync(for: url, options: options, context: context)).image
    }

    /// Asynchronously loads an image and its raw encoded data via `SDWebImageManager`,
    /// supporting Swift concurrency task cancellation.
    func loadImageResultAsync(
        for url: URL,
        options: SDWebImageOptions = [.avoidAutoSetImage, .retryFailed],
        context: [SDWebImageContextOption: Any]? = nil
    ) async -> (image: UIImage?, data: Data?) {
        if let cached = memoryCachedImage(for: url, context: context) {
            return (cached, nil)
        }

        final class StateBox: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<(image: UIImage?, data: Data?), Never>?
            private var operation: SDWebImageOperation?
            private var cancelled = false

            func prepare(continuation: CheckedContinuation<(image: UIImage?, data: Data?), Never>) -> Bool {
                lock.lock()
                if cancelled {
                    lock.unlock()
                    continuation.resume(returning: (nil, nil))
                    return false
                }
                self.continuation = continuation
                lock.unlock()
                return true
            }

            func setOperation(_ operation: SDWebImageOperation?) {
                lock.lock()
                if cancelled {
                    let cont = continuation
                    continuation = nil
                    lock.unlock()
                    operation?.cancel()
                    cont?.resume(returning: (nil, nil))
                    return
                }
                if operation == nil {
                    let cont = continuation
                    continuation = nil
                    lock.unlock()
                    cont?.resume(returning: (nil, nil))
                    return
                }
                self.operation = operation
                lock.unlock()
            }

            func finish(image: UIImage?, data: Data?) {
                lock.lock()
                let cont = continuation
                continuation = nil
                operation = nil
                lock.unlock()
                cont?.resume(returning: (image, data))
            }

            @MainActor
            func cancel() {
                lock.lock()
                cancelled = true
                let op = operation
                let cont = continuation
                continuation = nil
                operation = nil
                lock.unlock()
                op?.cancel()
                cont?.resume(returning: (nil, nil))
            }
        }

        let box = StateBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard box.prepare(continuation: continuation) else { return }
                let op = loadImage(
                    with: url,
                    options: options,
                    context: context,
                    progress: nil
                ) { image, data, _, _, finished, _ in
                    if finished {
                        box.finish(image: image, data: data)
                    }
                }
                box.setOperation(op)
            }
        } onCancel: {
            Task { @MainActor in
                box.cancel()
            }
        }
    }
}
