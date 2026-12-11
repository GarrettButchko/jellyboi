//
//  ContentView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/19/26.
//

import SwiftUI
import BaseColors
import JellyfinAPI
import StatusOverlayKit
import LoggingKit

struct ContentView: View {

    @Environment(AppDependencies.self) private var dependencies
    @Environment(AppSessionCoordinator.self) private var sessionCoordinator
    @Environment(ServerViewModel.self) private var serverViewModel
    @Environment(LibraryViewModel.self) private var libraryViewModel
    @Environment(PlaybackManager.self) private var playbackManager
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @Environment(DebugSettings.self) private var debugSettings
    #endif

    @State private var organizationSheet: MediaOrganizationSheet? = nil

    var body: some View {
        @Bindable var bindablePlayback = playbackManager

        ZStack {
            Color.bg
                .ignoresSafeArea()

            Group {
                if !serverViewModel.isSignedIn {
                    NavigationStack {
                        GetStartedView()
                    }
                    .transition(.opacity)
                } else {
                    ZStack {
                        ScreenLoadingReveal(isReady: libraryReady) {
                            TabsView()
                        }

                        if sessionCoordinator.isOffline {
                            OfflineMediaView(onRetry: {
                                await sessionCoordinator.handleSessionRestore()
                            })
                            .transition(.opacity)
                            .zIndex(1)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.35), value: sessionCoordinator.isOffline)
            .animation(.smooth, value: serverViewModel.isSignedIn)

            #if DEBUG
            if debugSettings.showFPSCounter {
                FPSOverlayView()
                    .zIndex(999)
            }
            #endif
        }
        .overlay {
            if playbackManager.isPreparing && playbackManager.activePlayerViewModel == nil {
                PlaybackLoadingOverlay(message: playbackManager.loadingMessage)
            }
        }
        .animation(statusOverlaySpring, value: playbackManager.isPreparing)
        .alert(
            playbackManager.currentError?.title ?? "Playback Error",
            item: $bindablePlayback.currentError
        ) { errorInfo in
            Button("Retry") {
                errorInfo.retryAction?()
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {
                playbackManager.clearError()
            }
        } message: { errorInfo in
            Text(errorInfo.message)
        }
        .fullScreenCover(
            item: $bindablePlayback.activePlayerViewModel,
            onDismiss: {
                #if os(iOS)
                OrientationHelper.lockOrientation(.portrait, rotateTo: .portrait)
                #endif
                playbackManager.stop()
            }
        ) { playerVM in
            if let player = playerVM.player {
                ZStack(alignment: .topLeading) {
                    NativePlayerView(
                        player: player,
                        onControlsVisibilityChanged: { isVisible in
                            withAnimation(.easeInOut(duration: 0.25)) {
                                playerVM.areControlsVisible = isVisible
                            }
                        },
                        onFirstFrameReady: {
                            playerVM.markFirstFrameRendered()
                        }
                    )
                    .ignoresSafeArea()
                    .statusBarHidden(true)

                    #if DEBUG
                    if debugSettings.showPlaybackDebugOverlay {
                        Text(playerVM.playbackDiagnosticSummary)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(.top, 50)
                            .padding(.leading, 16)
                            .allowsHitTesting(false)
                    }
                    #endif

                    if playerVM.upNextState.isVisible, playerVM.nextItem != nil {
                        UpNextOverlayView(
                            state: playerVM.upNextState,
                            areControlsVisible: playerVM.areControlsVisible,
                            onPlayNow: {
                                Task {
                                    await playerVM.playNextItem()
                                }
                            }
                        )
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.85).combined(with: .opacity),
                            removal: .scale(scale: 0.85).combined(with: .opacity)
                        ))
                        .zIndex(100)
                    }

                    if playbackManager.isPreparing {
                        PlaybackLoadingOverlay(message: playbackManager.loadingMessage)
                            .zIndex(200)
                    }
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.8), value: playerVM.upNextState.isVisible)
                .animation(statusOverlaySpring, value: playbackManager.isPreparing)
                .onAppear {
                    #if os(iOS)
                    OrientationHelper.lockOrientation(.allButUpsideDown)
                    #endif
                    Task {
                        await playerVM.startPlaybackIfNeeded()
                    }
                }
                .onDisappear {
                    #if os(iOS)
                    OrientationHelper.lockOrientation(.portrait, rotateTo: .portrait)
                    #endif
                    playerVM.cleanup()
                }
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: .green))
        .task {
            await sessionCoordinator.start()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task {
                    await sessionCoordinator.handleScenePhaseActive()
                }
            }
        }
        .onChange(of: serverViewModel.isSignedIn) { _, isSignedIn in
            sessionCoordinator.handleSignInStateChanged(isSignedIn: isSignedIn)
        }
        .environment(\.presentMediaOrganizationSheet) { sheet in
            organizationSheet = sheet
        }
        .sheet(item: $organizationSheet) { sheet in
            AddToMediaContainerSheet(sheet: sheet, dependencies: dependencies)
        }
    }

    /// The tab UI stays hidden until the library has finished its first load, so the whole
    /// view can fade in complete instead of filling in piece by piece.
    private var libraryReady: Bool {
        libraryViewModel.hasLoadedOnce || !libraryViewModel.itemsByID.isEmpty
    }
}
