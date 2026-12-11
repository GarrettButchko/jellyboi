//
//  CustomPlayerView.swift
//  JellyBoi
//
//  Restored custom player chrome, ported from AVPlayer to the libVLC engine.
//

import SwiftUI
import VLCKit
import SDWebImageSwiftUI
import LoggingKit

struct CustomPlayerView: View {
    @Bindable var viewModel: PlayerViewModel
    let onDismiss: () -> Void

    // MARK: - UI State

    @State private var isScrubbing: Bool = false
    @State private var scrubProgress: Double = 0.0
    @State private var volume: Float = 1.0
    @State private var autoHideTask: Task<Void, Never>? = nil

    @Namespace private var glassNamespace

    // MARK: - Derived Playback State

    private var isLoading: Bool { viewModel.isBuffering || !viewModel.firstFrameRendered }
    private var isPlaying: Bool { viewModel.isPlaying }
    private var currentTime: Double { viewModel.currentTime }
    private var duration: Double { viewModel.duration }
    private var isSubtitlesOn: Bool { viewModel.isSubtitlesOn }

    var body: some View {
        ZStack {
            // Video surface. Hit testing is disabled so libVLC's drawable cannot
            // swallow taps intended for the controls layer.
            VLCPlayerSurface(engine: viewModel.engine)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // Full-screen tap catcher for showing/hiding the chrome.
            Rectangle()
                .fill(Color.black.opacity(0.001))
                .ignoresSafeArea()
                .onTapGesture {
                    toggleControls()
                }

            // Controls overlay
            ZStack {
                if viewModel.areControlsVisible {
                    centerControls
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        .zIndex(1)
                }

                VStack {
                    if viewModel.areControlsVisible {
                        topBar
                            .padding(.horizontal, 24)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Spacer()

                    if viewModel.areControlsVisible {
                        bottomSection
                            .padding(.horizontal, 24)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .safeAreaPadding()
            .allowsHitTesting(viewModel.areControlsVisible)
            .animation(.easeInOut(duration: 0.25), value: viewModel.areControlsVisible)
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            AppLogger.info("[PlayerUI] CustomPlayerView appeared (controlsVisible=\(viewModel.areControlsVisible))")
            volume = viewModel.engine.volume
            viewModel.areControlsVisible = true
            resetAutoHideTimer()
        }
        .onDisappear {
            cancelAutoHideTimer()
        }
        .onChange(of: isPlaying) { _, playing in
            if playing {
                resetAutoHideTimer()
            } else {
                showControls()
            }
        }
        .onChange(of: isLoading) { _, loading in
            if loading {
                showControls()
            } else {
                resetAutoHideTimer()
            }
        }
        .onChange(of: viewModel.areControlsVisible) { _, visible in
            if visible {
                resetAutoHideTimer()
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(alignment: .center) {
            Button {
                cancelAutoHideTimer()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .playerGlass(in: Circle())

            GlassEffectContainer(spacing: 20.0) {
                HStack(spacing: 20) {
                    AirPlayPickerView()
                        .frame(width: 44, height: 44)
                        .playerGlass(in: Circle())
                        .glassEffectID("airPlay", in: glassNamespace)
                }
            }

            Spacer()

            // Volume capsule
            HStack(spacing: 10) {
                CustomVolumeSlider(
                    volume: $volume,
                    onEditingChanged: { editing in
                        if editing {
                            cancelAutoHideTimer()
                        } else {
                            resetAutoHideTimer()
                        }
                    },
                    onVolumeChanged: { newVolume in
                        viewModel.engine.setVolume(newVolume)
                    }
                )
                .frame(width: 110, height: 20)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        volume = volume > 0 ? 0 : 1
                    }
                    viewModel.engine.setVolume(volume)
                    resetAutoHideTimer()
                } label: {
                    Image(systemName: volumeIcon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 20, height: 20)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .animation(.smooth, value: volumeIcon)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .playerGlass(in: Capsule())
        }
    }

    private var volumeIcon: String {
        if volume == 0 {
            return "speaker.slash.fill"
        } else if volume < 0.33 {
            return "speaker.wave.1.fill"
        } else if volume < 0.66 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }

    // MARK: - Center Transport Controls

    private var centerControls: some View {
        GlassEffectContainer(spacing: 28.0) {
            HStack(spacing: 28.0) {
                Button {
                    seekRelative(by: -10)
                    resetAutoHideTimer()
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 62, height: 62)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .playerGlass(in: Circle())
                .glassEffectID("backward", in: glassNamespace)

                Button {
                    guard !isLoading else { return }
                    viewModel.togglePlayPause()
                    resetAutoHideTimer()
                } label: {
                    ZStack {
                        if isLoading {
                            AnimatedImage(name: "jellyFishAniWhite.gif", bundle: .main)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 44, height: 44)
                                .rotationEffect(Angle(degrees: 45))
                        } else {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(Color.white)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 84, height: 84)
                    .animation(.smooth, value: isPlaying)
                    .animation(.easeInOut(duration: 0.2), value: isLoading)
                }
                .buttonStyle(.plain)
                .playerGlass(in: Circle())
                .glassEffectID("playPause", in: glassNamespace)

                Button {
                    seekRelative(by: 10)
                    resetAutoHideTimer()
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 62, height: 62)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .playerGlass(in: Circle())
                .glassEffectID("forward", in: glassNamespace)

                if viewModel.nextItem != nil {
                    Button {
                        Task { await viewModel.playNextItem() }
                        resetAutoHideTimer()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(width: 62, height: 62)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .playerGlass(in: Circle())
                    .glassEffectID("next", in: glassNamespace)
                }
            }
        }
    }

    // MARK: - Bottom Section

    private var bottomSection: some View {
        VStack(alignment: .trailing, spacing: 14) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.currentItem?.playbackTitle ?? "Now Playing")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.4), radius: 2)

                    if let subtitle = viewModel.currentItem?.playbackSubtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                    }
                }

                Spacer(minLength: 0)

                trackMenu
            }

            // Scrubber capsule
            HStack(spacing: 14) {
                let displayCurrent = isScrubbing ? (scrubProgress * duration) : currentTime
                let displayRemaining = max(0, duration - displayCurrent)

                Text(formatTime(displayCurrent))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.9))

                CustomScrubber(
                    progress: isScrubbing ? scrubProgress : (duration > 0 ? (currentTime / duration) : 0),
                    onScrubStart: {
                        isScrubbing = true
                        scrubProgress = duration > 0 ? (currentTime / duration) : 0
                        cancelAutoHideTimer()
                    },
                    onScrubChange: { fraction in
                        scrubProgress = fraction
                    },
                    onScrubEnd: { fraction in
                        let targetSeconds = fraction * duration
                        viewModel.seek(to: targetSeconds)
                        isScrubbing = false
                        resetAutoHideTimer()
                    }
                )
                .frame(height: 20)
                .disabled(duration <= 0)

                Text("-" + formatTime(displayRemaining))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.9))
            }
            .padding(.horizontal, 20)
            .frame(height: 48)
            .playerGlass(in: Capsule())
        }
    }

    private var trackMenu: some View {
        Menu {
            Section("Subtitles") {
                Button {
                    viewModel.selectSubtitleOption(nil)
                } label: {
                    if !isSubtitlesOn {
                        Label("Off", systemImage: "checkmark")
                    } else {
                        Text("Off")
                    }
                }

                ForEach(Array(viewModel.textTracks.enumerated()), id: \.offset) { _, track in
                    let isSelected = viewModel.engine.selectedTextTrackIDs.contains(track.trackId)
                    Button {
                        viewModel.selectSubtitleOption(track)
                    } label: {
                        if isSelected {
                            Label(trackLabel(track), systemImage: "checkmark")
                        } else {
                            Text(trackLabel(track))
                        }
                    }
                }
            }

            if !viewModel.audioTracks.isEmpty {
                Section("Audio") {
                    ForEach(Array(viewModel.audioTracks.enumerated()), id: \.offset) { _, track in
                        Button {
                            viewModel.selectAudioTrack(track)
                        } label: {
                            if track.isSelectedExclusively {
                                Label(trackLabel(track), systemImage: "checkmark")
                            } else {
                                Text(trackLabel(track))
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: isSubtitlesOn ? "captions.bubble.fill" : "captions.bubble")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 44)
                .contentTransition(.symbolEffect(.replace))
        }
        .animation(.smooth, value: isSubtitlesOn)
        .playerGlass(in: Circle())
    }

    // MARK: - Helpers

    private func trackLabel(_ track: VLCMediaPlayer.Track) -> String {
        track.trackName.isEmpty ? (track.language ?? "Track") : track.trackName
    }

    private func seekRelative(by seconds: Double) {
        viewModel.seek(by: seconds)
    }

    private func toggleControls() {
        AppLogger.info("[PlayerUI] tap received (controlsVisible \(viewModel.areControlsVisible) -> \(!viewModel.areControlsVisible))")
        withAnimation(.easeInOut(duration: 0.25)) {
            viewModel.areControlsVisible.toggle()
        }
        if viewModel.areControlsVisible {
            resetAutoHideTimer()
        }
    }

    private func showControls() {
        withAnimation(.easeInOut(duration: 0.25)) {
            viewModel.areControlsVisible = true
        }
        resetAutoHideTimer()
    }

    // MARK: - Auto Hide Timer

    private func resetAutoHideTimer() {
        cancelAutoHideTimer()
        guard isPlaying && !isLoading && !isScrubbing else { return }

        autoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                viewModel.areControlsVisible = false
            }
        }
    }

    private func cancelAutoHideTimer() {
        autoHideTask?.cancel()
        autoHideTask = nil
    }

    private func formatTime(_ seconds: Double) -> String {
        guard !seconds.isNaN, seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let s = total % 60
        let m = (total / 60) % 60
        let h = total / 3600

        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        } else {
            return String(format: "%d:%02d", m, s)
        }
    }
}

// MARK: - Custom Scrubber

private struct CustomScrubber: View {
    let progress: Double
    let onScrubStart: () -> Void
    let onScrubChange: (Double) -> Void
    let onScrubEnd: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let clampedProgress = max(0, min(1, progress))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(height: 5)

                Capsule()
                    .fill(Color.white)
                    .frame(width: geo.size.width * clampedProgress, height: 5)

                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: Color.black.opacity(0.3), radius: 3)
                    .offset(x: max(0, min(geo.size.width - 14, (geo.size.width * clampedProgress) - 7)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = max(0, min(1, value.location.x / geo.size.width))
                        onScrubStart()
                        onScrubChange(fraction)
                    }
                    .onEnded { value in
                        let fraction = max(0, min(1, value.location.x / geo.size.width))
                        onScrubEnd(fraction)
                    }
            )
        }
    }
}

// MARK: - Custom Volume Slider

private struct CustomVolumeSlider: View {
    @Binding var volume: Float
    var onEditingChanged: (Bool) -> Void
    var onVolumeChanged: (Float) -> Void

    var body: some View {
        GeometryReader { geo in
            let fraction = CGFloat(max(0, min(1, volume)))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(height: 5)

                Capsule()
                    .fill(Color.white)
                    .frame(width: geo.size.width * fraction, height: 5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onEditingChanged(true)
                        let newVolume = Float(max(0, min(1, value.location.x / geo.size.width)))
                        volume = newVolume
                        onVolumeChanged(newVolume)
                    }
                    .onEnded { value in
                        let newVolume = Float(max(0, min(1, value.location.x / geo.size.width)))
                        volume = newVolume
                        onVolumeChanged(newVolume)
                        onEditingChanged(false)
                    }
            )
        }
    }
}
