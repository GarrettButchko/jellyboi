//
//  OfflineMediaView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 10/23/26.
//

import SwiftUI
import BaseColors

struct OfflineMediaView: View {
    var onRetry: (() async -> Bool)? = nil

    @Environment(NetworkMonitor.self) private var networkMonitor

    @State private var viewModel = MediaTabViewModel.shared
    @State private var isCheckingConnection: Bool = false
    @State private var checkStatus: CheckStatus = .idle

    private enum CheckStatus {
        case idle
        case stillOffline
    }

    var body: some View {
        MediaScopeBrowserView(
            viewModel: viewModel,
            scope: $viewModel.offlineScope,
            isOffline: true,
            bottomInset: 100
        ) {
            bottomRetryButton
        }
        .onReceive(NotificationCenter.default.publisher(for: .networkStatusDidChange)) { notification in
            let connected = notification.userInfo?["isConnected"] as? Bool ?? networkMonitor.isConnected
            if connected && !isCheckingConnection {
                Task {
                    await performRetry()
                }
            }
        }
    }

    // MARK: - Retry Button & Offline Indicator

    private var bottomRetryButton: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 11, weight: .bold))
                Text("Offline")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: Capsule())

            Button {
                Task {
                    await performRetry()
                }
            } label: {
                HStack(spacing: 8) {
                    if isCheckingConnection {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: checkStatus == .stillOffline ? "wifi.exclamationmark" : "arrow.clockwise")
                            .font(.system(size: 14, weight: .bold))
                    }

                    Text(retryButtonTitle)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 13)
                .background(
                    Capsule()
                        .fill(Color.appAccent)
                )
            }
            .buttonStyle(.plain)
            .disabled(isCheckingConnection)
        }
        .padding(.bottom, 16)
        .animation(.smooth(duration: 0.25), value: isCheckingConnection)
        .animation(.smooth(duration: 0.25), value: checkStatus)
    }

    private var retryButtonTitle: String {
        if isCheckingConnection {
            return "Checking Connection..."
        } else if checkStatus == .stillOffline {
            return "Still Offline"
        } else {
            return "Retry Connection"
        }
    }

    private func performRetry() async {
        guard !isCheckingConnection else { return }
        withAnimation(.smooth(duration: 0.2)) {
            isCheckingConnection = true
            checkStatus = .idle
        }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif

        let success = await onRetry?() ?? false

        if success {
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #endif
            withAnimation(.smooth(duration: 0.2)) {
                checkStatus = .idle
                isCheckingConnection = false
            }
        } else {
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            #endif
            withAnimation(.smooth(duration: 0.25)) {
                checkStatus = .stillOffline
                isCheckingConnection = false
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.smooth(duration: 0.25)) {
                checkStatus = .idle
            }
        }
    }
}
