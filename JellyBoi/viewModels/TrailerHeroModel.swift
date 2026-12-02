//
//  TrailerHeroModel.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import Foundation
import Observation
import JellyfinAPI

/// Resolves the YouTube trailer for the active Home hero item and tracks whether
/// the player is still loading. Playback itself lives in `TrailerYouTubePlayer`.
@Observable
@MainActor
final class TrailerHeroModel {

    enum Phase: Equatable {
        /// Artwork showing while the YouTube player loads.
        case loading
        /// YouTube reports that the trailer is rendering.
        case playing
        /// No playable trailer exists; artwork only.
        case unavailable
    }

    // MARK: - State

    private(set) var itemIDs: [String] = []
    private(set) var index: Int = 0
    private(set) var phase: Phase = .loading
    private(set) var youtubeVideoID: String?
    /// Changes whenever the user manually changes slides so the page indicator restarts.
    private(set) var interactionToken = UUID()

    var currentItemID: String? {
        guard itemIDs.indices.contains(index) else { return nil }
        return itemIDs[index]
    }

    // MARK: - Private State

    private var videoIDs: [String: String?] = [:]
    private var isVideoAllowed = true
    private var startTimeoutTask: Task<Void, Never>?

    // MARK: - Lifecycle

    func start(itemIDs: [String], initialIndex: Int, videoAllowed: Bool) {
        self.itemIDs = itemIDs
        self.isVideoAllowed = videoAllowed
        videoIDs = videoIDs.filter { itemIDs.contains($0.key) }

        guard !itemIDs.isEmpty else {
            stop()
            return
        }

        index = min(max(0, initialIndex), itemIDs.count - 1)
        loadCurrentSlide()
    }

    func stop() {
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        youtubeVideoID = nil
        phase = .loading
    }

    // MARK: - Navigation

    func advance() {
        goTo(index + 1, manual: false)
    }

    func goTo(_ target: Int, manual: Bool = true) {
        guard !itemIDs.isEmpty else { return }
        let count = itemIDs.count
        let wrapped = ((target % count) + count) % count
        guard wrapped != index else { return }

        index = wrapped
        if manual { interactionToken = UUID() }
        loadCurrentSlide()
    }

    /// Disables inline video when Reduce Motion is enabled.
    func setVideoAllowed(_ allowed: Bool) {
        guard allowed != isVideoAllowed else { return }
        isVideoAllowed = allowed
        loadCurrentSlide()
    }

    // MARK: - Player Callbacks

    func playerDidStart() {
        guard youtubeVideoID != nil else { return }
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        if phase != .playing {
            phase = .playing
        }
    }

    func playerDidFail(code: Int) {
        guard youtubeVideoID != nil else { return }
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        youtubeVideoID = nil
        phase = .unavailable
    }

    // MARK: - Slide Loading

    private func loadCurrentSlide() {
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        youtubeVideoID = nil

        guard let itemID = currentItemID else {
            phase = .unavailable
            return
        }

        guard isVideoAllowed, let videoID = youtubeID(for: itemID) else {
            phase = .unavailable
            return
        }

        youtubeVideoID = videoID
        phase = .loading

        // Safety net: if the embed never reports playback, show the artwork only.
        startTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, !Task.isCancelled,
                  self.youtubeVideoID == videoID,
                  self.phase == .loading
            else { return }
            self.phase = .unavailable
        }
    }

    /// Resolves the first playable YouTube ID from the item's remote trailers.
    private func youtubeID(for itemID: String) -> String? {
        if let cached = videoIDs[itemID] {
            return cached
        }

        guard let item = LibraryViewModel.shared[itemID] else {
            videoIDs[itemID] = String?.none
            return nil
        }

        for trailer in item.remoteTrailers ?? [] {
            if let videoID = YouTubeTrailer.videoID(from: trailer.url) {
                videoIDs[itemID] = videoID
                return videoID
            }
        }

        videoIDs[itemID] = String?.none
        return nil
    }
}
