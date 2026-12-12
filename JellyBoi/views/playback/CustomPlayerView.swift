//
//  CustomPlayerView.swift
//  JellyBoi
//
//  Restored custom player chrome, ported from AVPlayer to the libVLC engine.
//

import SwiftUI
import SwiftVLC
import SDWebImageSwiftUI
import LoggingKit

struct CustomPlayerView: View {
    @Environment(\.layoutDirection) private var layoutDirection
    @Bindable var viewModel: PlayerViewModel
    let onDismiss: () -> Void

    // MARK: - UI State

    @State private var isScrubbing: Bool = false
    @State private var scrubProgress: Double = 0.0
    @State private var autoHideTask: Task<Void, Never>? = nil
    @State private var containerSize: CGSize = .zero
    @State private var windowSafeAreaInsets: UIEdgeInsets = .zero
    @State private var pinchPreviewScale: CGFloat = 1.0

    @Namespace private var glassNamespace

    // MARK: - Derived Playback State

    private var isLoading: Bool { viewModel.isBuffering || !viewModel.firstFrameRendered }
    private var isPlaying: Bool { viewModel.isPlaying }
    private var currentTime: Double { viewModel.currentTime }
    private var duration: Double { viewModel.duration }
    private var isSubtitlesOn: Bool { viewModel.isSubtitlesOn }
    private var isZoomedToFill: Bool { viewModel.engine.isZoomedToFill }

    private var uiSafeAreaInsets: EdgeInsets {
        let ui = windowSafeAreaInsets
        let isRTL = layoutDirection == .rightToLeft
        return EdgeInsets(
            top: ui.top,
            leading: isRTL ? ui.right : ui.left,
            bottom: ui.bottom,
            trailing: isRTL ? ui.left : ui.right
        )
    }

    private var canZoomToFill: Bool {
        guard let aspect = viewModel.engine.videoAspectRatio, aspect > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return false
        }
        let containerAspect = containerSize.width / containerSize.height
        return abs(containerAspect - aspect) > 0.02
    }

    /// The picture rectangle libVLC letterboxes inside the full-screen view.
    private var fittedVideoSize: CGSize {
        guard let aspect = viewModel.engine.videoAspectRatio, aspect > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return containerSize
        }
        if containerSize.width / containerSize.height > aspect {
            return CGSize(width: containerSize.height * aspect, height: containerSize.height)
        }
        return CGSize(width: containerSize.width, height: containerSize.width / aspect)
    }

    /// Cover scale libVLC applies in zoom-to-fill mode.
    private var zoomFillScale: CGFloat {
        guard isZoomedToFill else { return 1 }
        let fitted = fittedVideoSize
        guard fitted.width > 0, fitted.height > 0 else { return 1 }
        return max(
            containerSize.width / fitted.width,
            containerSize.height / fitted.height
        )
    }

    /// Covers the band libVLC leaves uninitialized below a subtitle-composited
    /// cropped picture. The movie keeps its metadata crop and the subtitle is
    /// cropped with it; the band is painted black instead of green.
    @ViewBuilder
    private var subtitleCropMask: some View {
        let fraction = viewModel.engine.videoCropTopFraction
        if isSubtitlesOn, fraction > 0.0001, containerSize.width > 0, containerSize.height > 0 {
            let scale = zoomFillScale
            let fitted = fittedVideoSize
            let scaledHeight = fitted.height * scale
            let bandHeight = scaledHeight * fraction
            // Negative when zoom-to-fill pushes the picture below the screen.
            let bottomInset = (containerSize.height - scaledHeight) / 2
            Color.black
                .frame(width: fitted.width * scale, height: bandHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, bottomInset)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        ZStack {
            // Full-screen black backdrop + SwiftVLC drawable (ignores all safe
            // areas). libVLC centers and fits the cropped picture; the overlay
            // hides the uninitialized band it leaves under image subtitles.
            Color.black
                .ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { newSize in
                    containerSize = newSize
                }

            VLCPlayerSurface(engine: viewModel.engine)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .scaleEffect(pinchPreviewScale)
                .overlay { subtitleCropMask }
                .animation(.easeInOut(duration: 0.22), value: isSubtitlesOn)
                .clipped()
                .allowsHitTesting(false)

            // Full-screen tap catcher for showing/hiding the chrome.
            Rectangle()
                .fill(Color.black.opacity(0.001))
                .ignoresSafeArea()
                .onTapGesture {
                    toggleControls()
                }

            // Controls overlay kept strictly within the system safe area.
            ZStack {
                if viewModel.areControlsVisible {
                    centerControls
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        .zIndex(1)
                }

                VStack {
                    if viewModel.areControlsVisible {
                        topBar
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Spacer()

                    if viewModel.areControlsVisible {
                        bottomSection
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(uiSafeAreaInsets)
            .allowsHitTesting(viewModel.areControlsVisible)
            .animation(.easeInOut(duration: 0.25), value: viewModel.areControlsVisible)
        }
        .background {
            WindowSafeAreaReader { insets in
                windowSafeAreaInsets = insets
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .simultaneousGesture(pinchToZoomGesture)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            AppLogger.info("[PlayerUI] CustomPlayerView appeared (controlsVisible=\(viewModel.areControlsVisible))")
            viewModel.areControlsVisible = true
            resetAutoHideTimer()
        }
        .onDisappear {
            cancelAutoHideTimer()
        }
        .onChange(of: viewModel.itemID) { _, _ in
            pinchPreviewScale = 1.0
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

            if canZoomToFill {
                Button {
                    viewModel.engine.setZoomToFill(!isZoomedToFill)
                    resetAutoHideTimer()
                } label: {
                    Image(systemName: isZoomedToFill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 44, height: 44)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .playerGlass(in: Circle())
                .accessibilityLabel(isZoomedToFill ? "Aspect Fit" : "Zoom to Fill")
            }
        }
    }

    private var pinchToZoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard canZoomToFill else { return }
                if viewModel.areControlsVisible {
                    cancelAutoHideTimer()
                }
                pinchPreviewScale = min(max(value.magnification, 0.9), 1.1)
            }
            .onEnded { value in
                guard canZoomToFill else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        pinchPreviewScale = 1.0
                    }
                    return
                }

                if value.magnification > 1.05 {
                    viewModel.engine.setZoomToFill(true)
                } else if value.magnification < 0.95 {
                    viewModel.engine.setZoomToFill(false)
                }

                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    pinchPreviewScale = 1.0
                }
                resetAutoHideTimer()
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

                ForEach(viewModel.textTracks) { track in
                    let isSelected = viewModel.engine.selectedTextTrackIDs.contains(track.id)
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
                    ForEach(viewModel.audioTracks) { track in
                        Button {
                            viewModel.selectAudioTrack(track)
                        } label: {
                            if track.isSelected {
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

    private func trackLabel(_ track: Track) -> String {
        track.name.isEmpty ? (track.language ?? "Track") : track.name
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

// MARK: - Window Safe Area Reader

private struct WindowSafeAreaReader: UIViewRepresentable {
    let onChange: (UIEdgeInsets) -> Void

    func makeUIView(context: Context) -> SafeAreaObserverView {
        let view = SafeAreaObserverView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onSafeAreaChange = onChange
        return view
    }

    func updateUIView(_ uiView: SafeAreaObserverView, context: Context) {
        uiView.onSafeAreaChange = onChange
    }

    final class SafeAreaObserverView: UIView {
        var onSafeAreaChange: ((UIEdgeInsets) -> Void)?
        private var lastInsets: UIEdgeInsets = .zero

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportIfNeeded()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            reportIfNeeded()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportIfNeeded()
        }

        private func reportIfNeeded() {
            guard let window else { return }
            let insets = window.safeAreaInsets
            guard insets != lastInsets else { return }
            lastInsets = insets
            onSafeAreaChange?(insets)
        }
    }
}
