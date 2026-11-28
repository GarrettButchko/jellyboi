//
//  PlayerViewModel+Reporting.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/25/26.
//

import Foundation
import AVFoundation
import CoreMedia
import LoggingKit

extension PlayerViewModel {

    // MARK: - Startup & First-Frame Telemetry

    func startTTFWaitingTimer() {
        ttfWaitingTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !self.firstFrameRendered else { break }
                let elapsed = String(format: "%.1f", Date().timeIntervalSince(self.playbackRequestedAt))
                AppLogger.info("Playback TTF timer: waiting for first frame (\(elapsed)s elapsed) for item '\(self.itemID)'")
            }
        }
    }

    func cancelTTFWaitingTimer(logIfUnrendered: Bool = false) {
        ttfWaitingTimerTask?.cancel()
        ttfWaitingTimerTask = nil
        if logIfUnrendered && !firstFrameRendered {
            let elapsed = String(format: "%.2f", Date().timeIntervalSince(playbackRequestedAt))
            AppLogger.info("Playback TTF timer stopped after \(elapsed)s before first frame rendered for item '\(itemID)'")
        }
    }

    func logReadyToPlayIfNeeded() {
        guard !isReadyToPlayLogged else { return }
        isReadyToPlayLogged = true
        readyToPlayAt = Date()
        let readyElapsed = Date().timeIntervalSince(playbackRequestedAt)
        let readyMs = Int(readyElapsed * 1000)
        let mem = SystemMetrics.residentMemoryMB
        AppLogger.info("[BENCHMARK:READINESS] engine=newBackend item_id=\(itemID) ready_to_play_ms=\(readyMs) memory_mb=\(String(format: "%.1f", mem))")
        AppLogger.info("Player item readyToPlay in \(String(format: "%.2f", readyElapsed))s for item '\(itemID)'")
    }

    func markFirstFrameRendered() {
        guard !firstFrameRendered else { return }
        firstFrameRendered = true
        cancelTTFWaitingTimer()

        if let token = firstFrameBoundaryObserverToken {
            player?.removeTimeObserver(token)
            firstFrameBoundaryObserverToken = nil
        }

        let firstFrameAt = Date()
        self.firstFrameRenderedAt = firstFrameAt
        let ttfSeconds = firstFrameAt.timeIntervalSince(playbackRequestedAt)
        let ttfFormatted = String(format: "%.2f", ttfSeconds)
        let ttffMs = Int(ttfSeconds * 1000)

        let apiMs = Int((apiDuration ?? 0) * 1000)
        let prepMs = Int((preparationDuration ?? 0) * 1000)
        let decodeMs = readyToPlayAt != nil ? Int(firstFrameAt.timeIntervalSince(readyToPlayAt!) * 1000) : max(0, ttffMs - prepMs)

        AppLogger.info("[BENCHMARK:RENDER] engine=newBackend item_id=\(itemID) first_frame_rendered_ms=\(ttffMs) decode_ms=\(decodeMs)")
        AppLogger.info("[BENCHMARK:BREAKDOWN] engine=newBackend item_id=\(itemID) ttff_ms=\(ttffMs) t_api_ms=\(apiMs) t_transcode_ms=\(isTranscode ? apiMs : 0) t_seg0_ms=\(prepMs) t_decode_ms=\(decodeMs)")

        if let prep = preparationDuration {
            let prepFormatted = String(format: "%.2f", prep)
            let renderFormatted = String(format: "%.2f", max(0, ttfSeconds - prep))
            AppLogger.success("Playback TTF (time to first frame): \(ttfFormatted)s (preparation: \(prepFormatted)s, render: \(renderFormatted)s) for item '\(itemID)'")
        } else {
            AppLogger.success("Playback TTF (time to first frame): \(ttfFormatted)s for item '\(itemID)'")
        }

        #if DEBUG
        if !playbackDiagnosticSummary.isEmpty && !playbackDiagnosticSummary.contains("TTF") {
            playbackDiagnosticSummary += " • TTF: \(ttfFormatted)s"
        }
        #endif
    }

    // MARK: - Periodic Buffer & Session Access Reporting

    func logBufferTelemetryIfNeeded(currentSeconds: Double, currentItem: AVPlayerItem) {
        let sec = Int(currentSeconds)
        guard sec > 0 && sec % 2 == 0 && sec != lastLoggedBufferSecond else { return }
        lastLoggedBufferSecond = sec

        var forwardBuffer: Double = 0.0
        if let timeRange = currentItem.loadedTimeRanges.first?.timeRangeValue {
            let bufferStart = CMTimeGetSeconds(timeRange.start)
            let bufferDuration = CMTimeGetSeconds(timeRange.duration)
            forwardBuffer = max(0, (bufferStart + bufferDuration) - currentSeconds)
        }
        let mem = SystemMetrics.residentMemoryMB
        AppLogger.info("[BENCHMARK:BUFFER] engine=newBackend item_id=\(itemID) playback_sec=\(String(format: "%.1f", currentSeconds)) forward_buffer_sec=\(String(format: "%.2f", forwardBuffer)) preferred_buffer_sec=\(currentItem.preferredForwardBufferDuration) memory_mb=\(String(format: "%.1f", mem))")
    }

    func logAccessSummaryIfAvailable() {
        if let currentItem = player?.currentItem, let log = currentItem.accessLog(), let lastEvent = log.events.last {
            let startupTime = lastEvent.startupTime
            let indicated = Int(lastEvent.indicatedBitrate / 1000)
            let observed = Int(lastEvent.observedBitrate / 1000)
            let stalls = lastEvent.numberOfStalls
            let watched = lastEvent.durationWatched
            AppLogger.info("[BENCHMARK:ACCESS_LOG] engine=newBackend item_id=\(itemID) startup_time_s=\(String(format: "%.3f", startupTime)) indicated_kbps=\(indicated) observed_kbps=\(observed) stalls=\(stalls) duration_watched_s=\(String(format: "%.1f", watched))")
        }
    }
}
