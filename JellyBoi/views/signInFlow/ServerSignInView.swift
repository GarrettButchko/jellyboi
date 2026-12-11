//
//  ServerSignInView.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 8/21/26.
//

import SwiftUI
import BaseColors
import StatusOverlayKit

private let overlaySpring: Animation = .spring(response: 0.4, dampingFraction: 0.65)

struct ServerSignInView: View {
    private enum Field: Hashable {
        case username
        case password
    }

    @Environment(ServerViewModel.self) private var serverViewModel
    @State private var viewModel: ServerSignInViewModel
    @State private var showQuickConnectOverlay = false
    @State private var isOverlayActive = false
    @FocusState private var focusedField: Field?
    @ScaledMetric(relativeTo: .body) private var inputHeight: CGFloat = 22

    init(dependencies: AppDependencies) {
        _viewModel = State(initialValue: dependencies.makeServerSignInViewModel())
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.bg
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    focusedField = nil
                    hideKeyboard()
                }

            ScrollView {
                VStack(spacing: 0) {
                    Text("Sign In")
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.mainOpp)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                    credentialsSection
                    Spacer()
                }
            }
            .scrollDismissesKeyboard(.interactively)

            quickConnectOverlay
        }
        .toolbar {
            if let name = serverViewModel.serverName {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.appAccent)
                        Text(name)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.appAccent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background {
                        RoundedRectangle(cornerRadius: 25)
                            .fill(Color.appAccent.opacity(0.1))
                    }
                }
            }
        }
        .onAppear { hideKeyboard() }
        .onDisappear {
            hideKeyboard()
            viewModel.stopQuickConnect()
        }
        .animation(overlaySpring, value: showQuickConnectOverlay)
        .onChange(of: viewModel.didAuthenticate) { _, authenticated in
            if authenticated {
                let hadFocus = focusedField != nil
                focusedField = nil
                KeyboardHelper.dismissThen(wasFocused: hadFocus) {
                    if let token = viewModel.savedToken {
                        serverViewModel.saveSession(token: token)
                    }
                    serverViewModel.currentUser = viewModel.authenticatedUser
                    withAnimation(overlaySpring) {
                        showQuickConnectOverlay = false
                    } completion: {
                        isOverlayActive = false
                    }
                    serverViewModel.completeSignIn()
                }
            }
        }
    }

    // MARK: - Credentials Section

    private var credentialsSection: some View {
        VStack(spacing: 16) {
            // Username + password wrapped in a card
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "person")
                        .foregroundStyle(Color.appAccent)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)

                    TextField("Username", text: $viewModel.username)
                        .textFieldStyle(.plain)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focusedField, equals: .username)
                        .submitLabel(.next)
                        .onSubmit {
                            focusedField = .password
                        }
                        .foregroundStyle(Color.mainOpp)
                        .frame(minHeight: inputHeight)
                }
                .padding(16)
                .background {
                    // Keep tap-to-focus behind TextField so SwiftUI does not wrap it in a competing gesture recognizer.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            focusedField = .username
                        }
                }

                Divider()
                    .overlay(Color.mainOpp.opacity(0.15))
                    .padding(.horizontal, 16)

                HStack(spacing: 10) {
                    Image(systemName: "lock")
                        .foregroundStyle(Color.appAccent)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)

                    SecureField("Password", text: $viewModel.password)
                        .textFieldStyle(.plain)
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit {
                            if !viewModel.username.isEmpty && viewModel.signInState != .loading {
                                handleSignIn()
                            } else {
                                focusedField = nil
                                hideKeyboard()
                            }
                        }
                        .foregroundStyle(Color.mainOpp)
                        .frame(minHeight: inputHeight)
                }
                .padding(16)
                .background {
                    // Keep tap-to-focus behind SecureField so SwiftUI does not wrap it in a competing gesture recognizer.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            focusedField = .password
                        }
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(Color.sub)
            }

            // Error
            if case .error(let message) = viewModel.signInState {
                Text(message)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            // Sign In button
            Button {
                handleSignIn()
            } label: {
                Group {
                    if case .loading = viewModel.signInState {
                        ProgressView().tint(.white)
                    } else {
                        Text("Sign In")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .glassEffect(.regular.tint(Color.appAccent).interactive(), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
            .disabled(viewModel.username.isEmpty || viewModel.signInState == .loading)
            .opacity(viewModel.username.isEmpty ? 0.4 : 1)

            // Forgot password
            if let url = serverViewModel.serverURL {
                Link(destination: url) {
                    Text("Forgot Password?")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.mainOpp.opacity(0.5))
                }
            }

            OrDivider()

            // Quick Connect button
            Button {
                focusedField = nil
                hideKeyboard()
                if let client = serverViewModel.client {
                    isOverlayActive = true
                    viewModel.startQuickConnect(using: client)
                    withAnimation(overlaySpring) {
                        showQuickConnectOverlay = true
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Quick Connect")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(Color.mainOpp)
            .disabled(isOverlayActive)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .animation(.default, value: viewModel.signInState)
    }

    private func handleSignIn() {
        guard let client = serverViewModel.client else { return }
        focusedField = nil
        hideKeyboard()
        Task { await viewModel.signIn(using: client) }
    }

    // MARK: - Quick Connect Overlay

    private var quickConnectOverlay: some View {
        ZStack {
            if showQuickConnectOverlay {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                    .transition(.opacity)

                VStack {
                    Spacer()

                    quickConnectCard
                        .transition(.scale(scale: 0.9).combined(with: .opacity))

                    Spacer()

                    Text("Tap Anywhere to Cancel")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .padding(.bottom, 70)
                        .shadow(radius: 50)
                }
                .padding(.horizontal, 30)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard showQuickConnectOverlay else { return }
            dismissQuickConnect()
        }
        .allowsHitTesting(showQuickConnectOverlay)
    }

    /// Card shell whose size stays constant while the content crossfades between states.
    private var quickConnectCard: some View {
        ZStack {
            quickConnectCardContent
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 136)
        .animation(overlaySpring, value: viewModel.quickConnectState)
        .padding(28)
        .background {
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .glassStatusCard()
        }
    }

    @ViewBuilder
    private var quickConnectCardContent: some View {
        switch viewModel.quickConnectState {
        case .idle:
            VStack(spacing: 20) {
                JellyBoiLoadingIndicator(size: 56, opacity: 0.6)

                Text("Starting Quick Connect…")
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .transition(.opacity)

        case .polling(let code):
            VStack(spacing: 20) {
                Text(code)
                    .font(.system(size: 48, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.mainOpp)
                    .tracking(8)

                Text("Enter this code on your Jellyfin\nserver's web interface.")
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .transition(.opacity)

        case .error(let message):
            VStack(spacing: 20) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.red)

                Text(message)
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button("Try Again") {
                    if let client = serverViewModel.client {
                        viewModel.startQuickConnect(using: client)
                    }
                }
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.appAccent)
            }
            .transition(.opacity)
        }
    }

    /// Hides the overlay and tears down the polling task once the close animation settles.
    private func dismissQuickConnect() {
        withAnimation(overlaySpring) {
            showQuickConnectOverlay = false
        } completion: {
            isOverlayActive = false
        }
        viewModel.stopQuickConnect()
    }
}

#Preview {
    let dependencies = AppDependencies(registerActivePreferences: false)
    NavigationStack {
        ServerSignInView(dependencies: dependencies)
    }
    .environment(dependencies)
    .environment(dependencies.serverViewModel)
}
