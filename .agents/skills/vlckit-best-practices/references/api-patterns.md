# VLC / SwiftVLC API Patterns & Examples

## 1. SwiftVLC SwiftUI Player (preferred)

```swift
import SwiftUI
import SwiftVLC

@main
struct JellyBoiApp: App {
    init() {
        VLCInstance.prewarmShared()
    }

    var body: some Scene {
        WindowGroup { PlayerScreen(url: videoURL) }
    }
}

struct PlayerScreen: View {
    @State private var player = Player()
    let url: URL

    var body: some View {
        VideoView(player)
            .task {
                do {
                    try player.play(url: url)
                } catch {
                    // Synchronous rejection only; async failures arrive in player.failure.
                }
            }
            .overlay(alignment: .top) {
                if let failure = player.failure {
                    FailureBanner(kind: failure) { try? player.play() }
                }
            }
            .onDisappear {
                Task { await player.shutdown() }
            }
    }
}
```

---

## 2. Aspect Ratio and Crop (SwiftVLC)

```swift
// Fit: preserve the source aspect inside the view (letterbox/pillarbox)
player.aspectRatio = .default

// Forced display aspect (stretches the source)
player.aspectRatio = .ratio(16, 9)

// Cover: preserve the source aspect, fill the view, crop overflow
player.aspectRatio = .fill
```

`aspectRatio` is a `Player` property, so it survives rotation, split-screen, and
native-handle swaps. Do **not** reproduce it with `.frame` or `.scaleEffect` on
the video surface.

### VLCKit crop-offset diagnosis

```text
original format sz 1920x1090, of (0,140), vsz 1920x800, 4cc I420, sar 1:1
```

- `of (0,140)` means the visible picture starts 140 rows down in a 1090-row
  coded frame.
- Software chroma (`I420`) with a non-zero offset can hit VLCKit's
  software→CoreVideo crop bug: the picture shifts down, the top is black, and
  the bottom is cut off.
- Hardware buffers (`4cc CVPN`) with `of (0,0)` are the normal, working case.
- Do not "fix" this with `.frame`, safe-area padding, or a layer transform — the
  offset is already in the pixel buffer and the missing bottom rows cannot be
  recovered by moving the layer.
- Use SwiftVLC's vmem-backed `PiPController.layer` for inline playback of
  cropped content. It delivers the metadata-cropped picture at the right aspect
  and position.
- Image subtitles (PGS/DVDSub) expose a libVLC blend bug: the blend picture is
  allocated at the display size but retains the source crop offset, so the last
  `topCrop` rows are uninitialized (full-width green band). `sub-margin` only
  moves the subtitle.
- Project workaround: overlay a black rectangle over the bottom
  `topCrop / visibleHeight` fraction of the displayed video rectangle while a
  subtitle track is selected. The metadata crop stays on the movie and the
  subtitle is cropped with it, matching Jellyfin's behavior. Do not stretch the
  video to hide the band; that distorts the image and subtitles.
- `VideoView` avoids the green band, but its native output sizes cropped
  pictures from `visibleHeight - topCrop`, bottom-aligns them, and exposes
  uninitialized rows at the top. Do not use it for cropped direct-play content
  unless you compensate that placement.
- If you stay on VLCKit, transcode the affected codecs to H.264/HEVC server-side,
  or use a VLCKit build with a patched libVLC. VLCKit ships as an SPM
  `binaryTarget`, so a plain wrapper fork does nothing; the XCFramework must be
  rebuilt.

---

## 3. SwiftVLC Errors and Async Failures

```swift
do {
    try player.play(url: url)
} catch .mediaCreationFailed(let source) {
    print("Bad URL: \(source)")
} catch .invalidState(let message) {
    print("Player not ready: \(message)")
} catch {
    print("libVLC rejected the call: \(error)")
}

// Async failures do not throw from play(url:).
struct PlayerScreen: View {
    let player: Player

    var body: some View {
        VideoView(player)
            .overlay {
                if let failure = player.failure {
                    FailureBanner(kind: failure) { try? player.play() }
                }
            }
    }
}

// Lossless per-session terminal outcomes
for await outcome in player.terminalOutcomes {
    switch outcome.cause {
    case .failure(let kind):
        report(kind, at: outcome.finalTimeline.time)
    case .naturalEnd:
        advanceToNextItem()
    case .requestedStop, .replacement, .cancellation, .unknownNativeStop:
        break
    }
}
```

---

## 4. SwiftVLC Events

```swift
// UI-friendly, lossy stream (~30 Hz clock samples)
for await event in player.events {
    switch event {
    case .stateChanged(let state): ...
    case .timeChanged(let time): ...
    case .endReached: ...
    default: break
    }
}

// Lossless lifecycle lanes
for await transition in player.stateTransitions { ... }
for await event in player.controlEvents { ... }

// Diagnostics
for await event in player.playbackHealthEvents {
    switch event.kind {
    case .firstPresentedFrame: hidePoster()
    case .stalled(let reason): showRecoveryUI(for: reason)
    case .recovered: hideRecoveryUI()
    case .terminalFailure(let failure): report(failure, snapshot: event.snapshot)
    default: break
    }
}
```

The `filter` closure of `events(policy:filter:)` runs on libVLC's event thread.
Keep it fast and never wait on the main actor there — native teardown joins that
thread.

---

## 5. SwiftVLC Tracks and Subtitles

```swift
let audio = player.audioTracks
let subs = player.subtitleTracks

player.selectedAudioTrack = audio.first
player.selectedSubtitleTrack = subs.first
player.selectedSubtitleTrack = nil // off for the rest of the session

// Attach a sidecar subtitle or alternate audio during playback
try player.addExternalTrack(
    from: URL(fileURLWithPath: "/path/to/sub.srt"),
    type: .subtitle,
    select: true
)
```

Tracks are selected by identity (`Track.id`), not array index. Check
`Track.isIDStable` for adaptive streams that recreate tracks after a seek.

---

## 6. SwiftVLC Logging

```swift
Task {
    for await entry in VLCInstance.shared.logStream(minimumLevel: .warning) {
        print("[\(entry.level)] \(entry.module ?? "vlc"): \(entry.message)")
    }
}
```

SwiftVLC reclassifies structural decoder-probe failures from `.error` to
`.warning`, so an `.error` filter shows actual playback failures.

---

## 7. SwiftVLC Picture-in-Picture

```swift
import SwiftUI
import SwiftVLC

struct PiPScreen: View {
    @State private var player = Player()

    var body: some View {
        PiPVideoView(player)
            .task {
                try? player.play(url: videoURL)
            }
    }
}
```

- Use `PiPVideoView`, not `VideoView`, for a player that may enter PiP.
- The two view types must not share a player.
- If you need direct control, create `PiPController(player: player)` on the main
  actor and keep it for the player's lifetime; the view creates one otherwise.
- Keep `Player` and `PiPController` on the main actor and handle their
  `AsyncStream` events for start/stop/failure.

---

## 8. SwiftVLC Teardown

```swift
// Deterministic shutdown before deactivating the audio session or
// tearing down a drawable
await player.stopAndWaitForOutcome()
await player.shutdown()

// Fire-and-forget
player.stop()
```

`deinit` releases libVLC resources on a background queue, so do not rely on it
when another subsystem must be torn down first.

---

## 9. Legacy VLCKit 4.0

> Use only for existing VLCKit code and migration. New code belongs in SwiftVLC.

### Multiple `VLCLibrary` / libvlc Instances

```swift
// ❌ Wrong — each player allocates a separate libvlc instance
let player1 = VLCMediaPlayer(options: ["--network-caching=1500"])
let player2 = VLCMediaPlayer(options: ["--network-caching=1500"])

// ✅ Correct — share VLCLibrary.shared() and put options on VLCMedia
let player1 = VLCMediaPlayer()
let player2 = VLCMediaPlayer()
let media = VLCMedia(url: url)
media.addOptions(["network-caching": 1500])
```

### UI Mutation on the Default Event Thread

```swift
// ❌ Wrong — delegate callbacks fire on libVLC background threads
func mediaPlayerTimeChanged(_ aNotification: Notification) {
    self.timeLabel.text = self.player.time.stringValue
}

// ✅ Correct — hop to the main actor
func mediaPlayerTimeChanged(_ aNotification: Notification) {
    let timeText = player.time.stringValue
    Task { @MainActor [weak self] in
        self?.timeLabel.text = timeText
    }
}
```

### Assuming `stop()` Is Synchronous

```swift
// ❌ Wrong — stop() is asynchronous
player.stop()
assert(player.state == .stopped)

// ✅ Correct — clear references and observe the state change
player.delegate = nil
player.drawable = nil
player.stop()
```

### Configuring the Thumbnailer After Fetching

```swift
// ❌ Wrong — options after fetchThumbnail() are ignored
let thumb = VLCMediaThumbnailer(media: media, andDelegate: self)
thumb.fetchThumbnail()
thumb.thumbnailWidth = 320

// ✅ Correct — configure everything first
let thumb = VLCMediaThumbnailer(media: media, andDelegate: self)
thumb.thumbnailWidth = 320
thumb.thumbnailHeight = 180
thumb.snapshotPosition = 0.5
thumb.fetchThumbnail()
```

### VLCKit SwiftUI + Swift 6 Wrapper

```swift
import Observation
import SwiftUI
import VLCKit

@Observable
@MainActor
final class VLCPlayerModel: NSObject, @preconcurrency VLCMediaPlayerDelegate {
    var isPlaying = false
    var currentTime = "00:00"

    @ObservationIgnored
    private let player = VLCMediaPlayer()

    override init() {
        super.init()
        player.delegate = self
    }

    func attach(to view: UIView) {
        player.drawable = view
    }

    func play(url: URL) {
        let media = VLCMedia(url: url)
        player.media = media
        player.play()
    }

    func togglePlayPause() {
        if player.isPlaying {
            player.pause()
        } else {
            player.play()
        }
    }

    func teardown() {
        player.delegate = nil
        player.drawable = nil
        player.stop()
    }

    nonisolated func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        Task { @MainActor [weak self] in
            self?.isPlaying = (newState == .playing)
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.currentTime = self.player.time.stringValue
        }
    }
}

struct VLCVideoSurface: UIViewRepresentable {
    let model: VLCPlayerModel

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        model.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
```

### VLCKit Custom Events Queue

```swift
final class SerialEventsConfiguration: NSObject, VLCEventsConfiguring {
    private let queue = DispatchQueue(label: "com.example.vlckit.events")

    func dispatchQueue() -> DispatchQueue? { queue }
    func isAsync() -> Bool { true }
}

VLCLibrary.sharedEventsConfiguration = SerialEventsConfiguration()
```

### VLCKit Track Selection

```swift
if let spanishAudio = player.audioTracks.first(where: { $0.language == "es" }) {
    spanishAudio.isSelectedExclusively = true
}

player.deselectAllAudioTracks()

let subtitles = Array(player.textTracks.prefix(2))
player.selectTextTracks(subtitles)
```

### VLCKit Console Logging

```swift
let logger = VLCConsoleLogger()
logger.level = .debug
VLCLibrary.shared().loggers = [logger]
```
