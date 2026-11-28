//
//  PlayerViewModel+Observers.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/25/26.
//

import Foundation
import SwiftUI
import AVFoundation
import CoreMedia
import JellyfinAPI
import LoggingKit

extension PlayerViewModel {

    // MARK: - Player & Item Observation Setup

    func setupPlayerObservations() {
        guard let player else { return }
        teardownItemObservations()

        // Periodic time observer for playback reporting, buffer telemetry, and active UpNext countdown ticks
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let currentItem = self.player?.currentItem else { return }
                let durationSeconds = currentItem.duration.seconds
                guard durationSeconds.isFinite, durationSeconds > 0 else { return }

                let currentSeconds = time.seconds
                let isPaused = self.player?.timeControlStatus == .paused

                self.reporter.handlePeriodicTick(
                    currentSeconds: currentSeconds,
                    durationSeconds: durationSeconds,
                    isPaused: isPaused
                )

                self.logBufferTelemetryIfNeeded(currentSeconds: currentSeconds, currentItem: currentItem)

                // Register the UpNext boundary observer lazily if duration was initially indefinite (e.g. HLS transcode)
                if self.upNextBoundaryObserverToken == nil, self.nextItem != nil, !self.isDismissed {
                    self.configureUpNextBoundaryObserver(for: currentItem)
                }

                if self.upNextState.isVisible {
                    self.updateUpNextOverlay(currentSeconds: currentSeconds, durationSeconds: durationSeconds)
                }
            }
        }

        // One-shot boundary time observer to catch first-frame playback progression
        let initialSeconds = BaseItemDto.seconds(fromTicks: reporter.lastKnownPositionTicks)
        let firstFrameBoundary = CMTime(seconds: max(0.05, initialSeconds + 0.05), preferredTimescale: 600)
        firstFrameBoundaryObserverToken = player.addBoundaryTimeObserver(
            forTimes: [NSValue(time: firstFrameBoundary)],
            queue: .main
        ) { [weak self] in
            MainActor.assumeIsolated {
                self?.markFirstFrameRendered()
            }
        }

        // Un-mute observer to prevent silent switch / route change mute bugs
        var lastNonZeroVolume: Float = 1.0
        muteObserver = player.observe(\.isMuted, options: [.new]) { player, _ in
            if player.isMuted {
                if player.volume > 0.0 {
                    lastNonZeroVolume = player.volume
                }
                player.isMuted = false
                player.volume = lastNonZeroVolume > 0.0 ? lastNonZeroVolume : 1.0
            }
        }

        // When item finishes playing to the end, mark completed and automatically advance to next item
        endObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let endedItem = notification.object as? AVPlayerItem,
                      endedItem === self.player?.currentItem else { return }
                self.reporter.handleNaturalCompletion()
                Task { @MainActor [weak self] in
                    await self?.playNextItem()
                }
            }
        }

        // Report debounced seek positions when the user scrubs, and re-evaluate UpNext visibility
        timeJumpedObserverToken = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.timeJumpedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let jumpedItem = notification.object as? AVPlayerItem,
                      jumpedItem === self.player?.currentItem else { return }
                let positionSeconds = jumpedItem.currentTime().seconds
                let durationSeconds = jumpedItem.duration.seconds
                let isPaused = self.player?.timeControlStatus == .paused
                self.reporter.handleUserSeek(
                    positionSeconds: positionSeconds,
                    durationSeconds: durationSeconds,
                    isPaused: isPaused
                )
                self.refreshUpNextOverlayFromCurrentTime()
            }
        }

        // Observe currentItem status to populate available subtitle tracks and configure UpNext boundary once ready
        if let currentItem = player.currentItem {
            itemStatusObserver = currentItem.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                if item.status == .failed {
                    AppLogger.error("Player item failed with error: \(item.error?.localizedDescription ?? "unknown error")")
                }
                guard item.status == .readyToPlay else { return }
                Task { @MainActor [weak self] in
                    guard let self, item === self.player?.currentItem else { return }
                    self.logReadyToPlayIfNeeded()
                    self.configureUpNextBoundaryObserver(for: item)
                    await self.loadLegibleOptions()
                }
            }
        }

        // Report playback start/pause/resume transitions and fallback for audio-only items
        timeControlStatusObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .playing:
                    if self.reporter.state == .notReported {
                        self.reporter.handlePlaybackStarted(isPaused: false)
                    } else {
                        self.reporter.handlePauseStateChanged(isPaused: false)
                    }
                    if !self.firstFrameRendered {
                        let hasVideo = self.player?.currentItem?.tracks.contains(where: { $0.assetTrack?.mediaType == .video }) ?? true
                        if !hasVideo {
                            self.markFirstFrameRendered()
                        }
                    }
                case .paused:
                    self.reporter.handlePauseStateChanged(isPaused: true)
                case .waitingToPlayAtSpecifiedRate:
                    // Buffering/stalling is not a user pause.
                    break
                @unknown default:
                    break
                }
            }
        }
    }

    // MARK: - Up Next Boundary Observation

    func configureUpNextBoundaryObserver(for currentItem: AVPlayerItem) {
        if let token = upNextBoundaryObserverToken {
            player?.removeTimeObserver(token)
            upNextBoundaryObserverToken = nil
        }
        guard let player, nextItem != nil else { return }

        let durationSeconds = currentItem.duration.seconds
        guard durationSeconds.isFinite, durationSeconds > 0 else { return }

        let thresholdSeconds = max(0, durationSeconds - 30.0)
        let thresholdTime = CMTime(seconds: thresholdSeconds, preferredTimescale: 600)
        upNextBoundaryObserverToken = player.addBoundaryTimeObserver(
            forTimes: [NSValue(time: thresholdTime)],
            queue: .main
        ) { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshUpNextOverlayFromCurrentTime()
            }
        }

        // Evaluate current time in case playback started/resumed inside the final 30s
        refreshUpNextOverlayFromCurrentTime()
    }

    func refreshUpNextOverlayFromCurrentTime() {
        guard let player, let currentItem = player.currentItem else { return }
        let durationSeconds = currentItem.duration.seconds
        guard durationSeconds.isFinite, durationSeconds > 0 else { return }
        let currentSeconds = player.currentTime().seconds
        guard currentSeconds.isFinite else { return }
        updateUpNextOverlay(currentSeconds: currentSeconds, durationSeconds: durationSeconds)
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

    // MARK: - Teardown

    func teardownItemObservations() {
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let token = firstFrameBoundaryObserverToken {
            player?.removeTimeObserver(token)
            firstFrameBoundaryObserverToken = nil
        }
        if let token = upNextBoundaryObserverToken {
            player?.removeTimeObserver(token)
            upNextBoundaryObserverToken = nil
        }
        if let endToken = endObserverToken {
            NotificationCenter.default.removeObserver(endToken)
            endObserverToken = nil
        }
        if let jumpToken = timeJumpedObserverToken {
            NotificationCenter.default.removeObserver(jumpToken)
            timeJumpedObserverToken = nil
        }
        muteObserver?.invalidate()
        muteObserver = nil
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        timeControlStatusObserver?.invalidate()
        timeControlStatusObserver = nil
    }
}
