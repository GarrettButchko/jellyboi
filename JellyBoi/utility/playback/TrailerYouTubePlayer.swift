//
//  TrailerYouTubePlayer.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 12/1/26.
//

import SwiftUI
import WebKit
import AVFoundation
import LoggingKit

/// Plays a YouTube trailer inline with the IFrame Player API.
/// The iframe is oversized, centered, and cropped so YouTube's chrome is hidden.
/// Playback only reports "started" when the player is genuinely playing.
struct TrailerYouTubePlayer: UIViewRepresentable {
    let videoID: String
    let isMuted: Bool
    let isPlaying: Bool
    let onStarted: () -> Void
    let onFailed: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onStarted: onStarted, onFailed: onFailed)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.userContentController.add(context.coordinator, name: Coordinator.messageHandlerName)
        configuration.userContentController.add(context.coordinator, name: Coordinator.debugHandlerName)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isUserInteractionEnabled = false
        webView.navigationDelegate = context.coordinator

        context.coordinator.load(videoID: videoID, isMuted: isMuted, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onStarted = onStarted
        context.coordinator.onFailed = onFailed
        context.coordinator.update(isMuted: isMuted, isPlaying: isPlaying, in: webView)
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: Coordinator.messageHandlerName
        )
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: Coordinator.debugHandlerName
        )
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        static let messageHandlerName = "trailerPlayer"
        static let debugHandlerName = "trailerDebug"

        var onStarted: () -> Void
        var onFailed: (Int) -> Void

        private var loadedVideoID: String?
        private var lastMuted: Bool?
        private var lastPlaying: Bool?

        init(onStarted: @escaping () -> Void, onFailed: @escaping (Int) -> Void) {
            self.onStarted = onStarted
            self.onFailed = onFailed
        }

        func load(videoID: String, isMuted: Bool, in webView: WKWebView) {
            guard loadedVideoID != videoID else { return }
            loadedVideoID = videoID
            lastMuted = isMuted
            lastPlaying = nil

            // YouTube rejects embeds whose page pretends to be youtube.com (152)
            // and embeds with no identity at all (153). A bundle-identifier origin
            // supplies a valid embedder identity for the player.
            let bundleID = Bundle.main.bundleIdentifier?.lowercased() ?? "com.garrettbutchko.jellyboi"
            let origin = "https://" + bundleID

            let html = Self.html(videoID: videoID, isMuted: isMuted, autoplay: true)
            webView.loadHTMLString(html, baseURL: URL(string: origin))
        }

        func update(isMuted: Bool, isPlaying: Bool, in webView: WKWebView) {
            if lastMuted != isMuted {
                lastMuted = isMuted
                let script = "setMuted(" + (isMuted ? "true" : "false") + ")"
                webView.evaluateJavaScript(script)
                if isMuted {
                    deactivateAudioSession()
                } else {
                    activateAudioSession()
                }
            }
            if lastPlaying != isPlaying {
                lastPlaying = isPlaying
                webView.evaluateJavaScript(isPlaying ? "play()" : "pause()")
            }
        }

        private func activateAudioSession() {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try? session.setActive(true)
        }

        private func deactivateAudioSession() {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            AppLogger.info("TrailerHero player loaded")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            AppLogger.warning("TrailerHero player failed: \(error.localizedDescription)")
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            AppLogger.warning("TrailerHero player provisional failure: \(error.localizedDescription)")
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            if message.name == Self.debugHandlerName {
                AppLogger.info("TrailerHero player debug: \(message.body)")
                return
            }

            guard message.name == Self.messageHandlerName else { return }

            let state: Int
            if let value = message.body as? Int {
                state = value
            } else if let value = message.body as? NSNumber {
                state = value.intValue
            } else {
                return
            }

            if state == 1 {
                onStarted()
            } else if state < 0 {
                onFailed(-state)
            }
        }

        private static func html(videoID: String, isMuted: Bool, autoplay: Bool) -> String {
            let template = """
            <!DOCTYPE html>
            <html>
            <head>
            <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
            <style>
                html, body {
                    margin: 0;
                    padding: 0;
                    width: 100%;
                    height: 100%;
                    background: transparent;
                    overflow: hidden;
                }
                /* The IFrame API replaces #player with its own iframe, so target both. */
                #player, iframe {
                    position: absolute;
                    top: 50%;
                    left: 50%;
                    width: 100vw;
                    height: 56.25vw;
                    min-width: 177.78vh;
                    min-height: 100vh;
                    transform: translate(-50%, -50%);
                    border: 0;
                }
            </style>
            </head>
            <body>
            <div id="player"></div>
            <script>
                var player = null;

                function bridge(name, payload) {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[name]) {
                        window.webkit.messageHandlers[name].postMessage(payload);
                    }
                }

                function postState(state) { bridge('trailerPlayer', state); }
                function postDebug(text) { bridge('trailerDebug', text); }

                function onYouTubeIframeAPIReady() {
                    postDebug('apiReady');
                    player = new YT.Player('player', {
                        videoId: 'VIDEO_ID_TOKEN',
                        width: '100%',
                        height: '100%',
                        playerVars: {
                            autoplay: AUTOPLAY_TOKEN,
                            mute: MUTE_TOKEN,
                            start: 0,
                            controls: 0,
                            cc_load_policy: 0,
                            playsinline: 1,
                            rel: 0,
                            modestbranding: 1,
                            showinfo: 0,
                            autohide: 1,
                            disablekb: 1,
                            loop: 1,
                            playlist: 'VIDEO_ID_TOKEN',
                            iv_load_policy: 3,
                            fs: 0
                        },
                        events: {
                            onReady: function(event) {
                                postDebug('onReady');
                                try { event.target.mute(); } catch (err) {}
                                try { event.target.seekTo(0, true); } catch (err) {}
                                if (AUTOPLAY_TOKEN === 1) { event.target.playVideo(); }
                            },
                            onStateChange: function(event) {
                                postDebug('state:' + event.data);
                                if (event.data === 1) {
                                    try { event.target.unloadModule('captions'); } catch (err) {}
                                    postState(1);
                                }
                            },
                            onError: function(event) {
                                postDebug('error:' + event.data);
                                postState(-event.data);
                            }
                        }
                    });
                }

                function play() {
                    if (player && player.playVideo) { player.playVideo(); }
                }

                function pause() {
                    if (player && player.pauseVideo) { player.pauseVideo(); }
                }

                function setMuted(muted) {
                    if (!player) { return; }
                    if (muted) { player.mute(); } else { player.unMute(); }
                }

                window.onerror = function(message) {
                    postDebug('jsError:' + message);
                };

                setTimeout(function() {
                    if (!player) { postDebug('apiTimeout'); }
                }, 3000);

                postDebug('pageLoaded');
            </script>
            <script src="https://www.youtube.com/iframe_api"></script>
            </body>
            </html>
            """

            return template
                .replacingOccurrences(of: "VIDEO_ID_TOKEN", with: videoID)
                .replacingOccurrences(of: "AUTOPLAY_TOKEN", with: autoplay ? "1" : "0")
                .replacingOccurrences(of: "MUTE_TOKEN", with: isMuted ? "1" : "0")
        }
    }
}
