//
//  PlayerViewModel+Observers.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/25/26.
//

import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import JellyfinAPI
import LoggingKit
import SDWebImage
import VLCKit

extension PlayerViewModel {

    // MARK: - Engine Wiring

    func wireEngine() {
        engine.onTimeUpdate = { [weak self] current, duration, isPaused in
            self?.handleEngineTime(current: current, duration: duration, isPaused: isPaused)
        }
        engine.onStateChange = { [weak self] state in
            self?.handleEngineState(state)
        }
        engine.onFirstFrame = { [weak self] in
            self?.markFirstFrameRendered()
        }
        engine.onEnded = { [weak self] in
            guard let self else { return }
            AppLogger.info("libVLC reached end of media for item '\(self.itemID)'")
            self.reporter.handleNaturalCompletion()
            Task { @MainActor [weak self] in
                await self?.playNextItem()
            }
        }
        engine.onTracksChanged = { [weak self] in
            self?.refreshTrackLists()
        }
        engine.onError = { [weak self] message in
            self?.setPlaybackError(message)
        }
    }

    // MARK: - Time & State Events

    func handleEngineTime(current: Double, duration: Double, isPaused: Bool) {
        guard duration > 0 else { return }

        reporter.handlePeriodicTick(
            currentSeconds: current,
            durationSeconds: duration,
            isPaused: isPaused
        )

        logBufferTelemetryIfNeeded(currentSeconds: current, durationSeconds: duration)

        if upNextState.isVisible || nextItem != nil {
            updateUpNextOverlay(currentSeconds: current, durationSeconds: duration)
        }

        updateNowPlayingElapsed(current: current, duration: duration)
    }

    func handleEngineState(_ state: VLCMediaPlayerState) {
        switch state {
        case .playing:
            if reporter.state == .notReported {
                reporter.handlePlaybackStarted(isPaused: false)
            } else {
                reporter.handlePauseStateChanged(isPaused: false)
            }
            logReadyToPlayIfNeeded()
            updateNowPlaying(rate: 1)
        case .paused:
            reporter.handlePauseStateChanged(isPaused: true)
            updateNowPlaying(rate: 0)
        case .opening:
            break
        case .stopped, .stopping:
            updateNowPlaying(rate: 0)
        case .error:
            reporter.handlePauseStateChanged(isPaused: true)
        case .nothingSpecial:
            break
        @unknown default:
            break
        }
    }

    // MARK: - Up Next

    func refreshUpNextOverlayFromCurrentTime() {
        guard engine.duration > 0 else { return }
        updateUpNextOverlay(
            currentSeconds: engine.currentTime,
            durationSeconds: engine.duration
        )
    }

    func updateUpNextOverlay(currentSeconds: Double, durationSeconds: Double) {
        let remaining = durationSeconds - currentSeconds
        if remaining <= 30 && remaining > 0 && nextItem != nil && !isDismissed {
            let secondsRemaining = Int(ceil(remaining))
            let fraction = max(0, min(1, (30.0 - remaining) / 30.0))
            withAnimation(.easeInOut(duration: 0.25)) {
                self.upNextState = UpNextState(
                    isVisible: true,
                    secondsRemaining: secondsRemaining,
                    progressFraction: fraction
                )
            }
        } else if upNextState.isVisible {
            withAnimation(.easeInOut(duration: 0.25)) {
                self.upNextState.isVisible = false
            }
        }
    }

    // MARK: - Now Playing & Remote Commands

    func configureNowPlaying() {
        guard let item = currentItem else { return }
        clearNowPlaying()

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.playbackTitle,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
        if let subtitle = item.playbackSubtitle {
            info[MPMediaItemPropertyArtist] = subtitle
        }
        if let ticks = item.runTimeTicks {
            info[MPMediaItemPropertyPlaybackDuration] = BaseItemDto.seconds(fromTicks: Int(ticks))
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = nextItem != nil

        nowPlayingCommandTokens = [
            center.playCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.engine.play() }
                return .success
            },
            center.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.engine.pause() }
                return .success
            },
            center.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in self?.engine.togglePlayPause() }
                return .success
            },
            center.nextTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in await self?.playNextItem() }
                return .success
            }
        ]

        #if canImport(UIKit)
        if let artworkURL = item.artworkURLs(client: clientReference).first {
            Task { [weak self] in
                let result = await SDWebImageManager.shared.loadImageResultAsync(
                    for: artworkURL,
                    options: [.continueInBackground]
                )
                guard let data = result.data ?? result.image?.jpegData(compressionQuality: 0.85),
                      let image = UIImage(data: data) else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                await MainActor.run {
                    guard let self, !self.isCleanedUp else { return }
                    var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    info[MPMediaItemPropertyArtwork] = artwork
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                }
            }
        }
        #endif
    }

    func updateNowPlaying(rate: Double) {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func updateNowPlayingElapsed(current: Double, duration: Double) {
        guard Date().timeIntervalSince(lastNowPlayingUpdate) >= 1 else { return }
        lastNowPlayingUpdate = Date()

        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = current
        info[MPNowPlayingInfoPropertyPlaybackRate] = engine.isPlaying ? 1.0 : 0.0
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clearNowPlaying() {
        let center = MPRemoteCommandCenter.shared()
        for token in nowPlayingCommandTokens {
            center.playCommand.removeTarget(token)
            center.pauseCommand.removeTarget(token)
            center.togglePlayPauseCommand.removeTarget(token)
            center.nextTrackCommand.removeTarget(token)
        }
        nowPlayingCommandTokens = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
