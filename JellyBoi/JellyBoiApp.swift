//
//  JellyBoiApp.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/19/26.
//

import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif
import LoggingKit
import StatusOverlayKit

#if os(iOS)
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    weak var downloadManager: DownloadManager? {
        didSet {
            guard let downloadManager, !pendingBackgroundEvents.isEmpty else { return }
            let pending = pendingBackgroundEvents
            pendingBackgroundEvents.removeAll()
            for (identifier, completionHandler) in pending {
                downloadManager.handleEventsForBackgroundURLSession(
                    identifier: identifier,
                    completionHandler: completionHandler
                )
            }
        }
    }

    private var pendingBackgroundEvents: [(String, () -> Void)] = []

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil
    ) -> Bool {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            AppLogger.info("AppDelegate: Configured initial AVAudioSession (.playback, .moviePlayback)")
        } catch {
            AppLogger.error("AppDelegate: Failed to set initial AVAudioSession category: \(error.localizedDescription)")
        }
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .phone {
            return Self.orientationLock
        }
        return .all
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        AppLogger.info("AppDelegate received handleEventsForBackgroundURLSession: \(identifier)")
        if let downloadManager {
            downloadManager.handleEventsForBackgroundURLSession(
                identifier: identifier,
                completionHandler: completionHandler
            )
        } else {
            pendingBackgroundEvents.append((identifier, completionHandler))
        }
    }
}

enum OrientationHelper {
    static func lockOrientation(_ orientation: UIInterfaceOrientationMask, rotateTo: UIInterfaceOrientation? = nil) {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            // iPad, Mac Catalyst, and tvOS allow freeform orientation and windowing
            return
        }

        AppDelegate.orientationLock = orientation

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let windowScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }

        let keyWindow = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.keyWindow
        keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()

        if let rotateTo {
            let geometryOrientation: UIInterfaceOrientationMask
            switch rotateTo {
            case .landscapeLeft:
                geometryOrientation = .landscapeLeft
            case .landscapeRight:
                geometryOrientation = .landscapeRight
            case .portraitUpsideDown:
                geometryOrientation = .portraitUpsideDown
            default:
                geometryOrientation = .portrait
            }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: geometryOrientation)) { error in
                AppLogger.debug("Geometry update info: \(error.localizedDescription)")
            }
        } else {
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { _ in }
        }
    }
}
#endif

@main
struct JellyBoiApp: App {

    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif

    @State private var dependencies: AppDependencies

    init() {
        #if os(iOS)
        UISwitch.appearance().onTintColor = .systemGreen
        #endif
        let dependencies = AppDependencies()
        dependencies.logRecorder.start()
        _dependencies = State(initialValue: dependencies)
    }

    var body: some Scene {
        WindowGroup {
            injectedRootView
                #if os(iOS)
                .onAppear {
                    appDelegate.downloadManager = dependencies.downloadManager
                }
                #endif
        }
    }

    @ViewBuilder
    private var injectedRootView: some View {
        let baseView = ContentView()
            .environment(dependencies)
            .environment(dependencies.sessionCoordinator)
            .environment(dependencies.serverViewModel)
            .environment(dependencies.libraryViewModel)
            .environment(dependencies.playbackManager)
            .environment(dependencies.downloadManager)
            .environment(dependencies.networkMonitor)
            .environment(dependencies.preferences)
            .environment(dependencies.logRecorder)
            .environment(dependencies.homeTabViewModel)
            .environment(dependencies.mediaTabViewModel)
            .environment(dependencies.searchTabViewModel)
            .environment(\.horizontalScrollStore, dependencies.horizontalScrollStore)
            .modelContainer(dependencies.logRecorder.modelContainer)
            .toggleStyle(SwitchToggleStyle(tint: .green))

        #if DEBUG
        baseView
            .environment(dependencies.debugSettings)
            .environment(dependencies.fpsMonitor)
        #else
        baseView
        #endif
    }
}
