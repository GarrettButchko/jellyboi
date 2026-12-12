---
name: vlckit-best-practices
description: >-
  Best practices, architecture patterns, and pitfall avoidance for Apple-platform
  libVLC playback with SwiftVLC (preferred in this project) and VLCKit 4.0
  (legacy/migration). Use when implementing, reviewing, or debugging playback,
  VideoView/Player state, aspect ratio and frame-crop behavior, events, tracks,
  Picture-in-Picture, logging, or SPM integration.
---

# VLC / SwiftVLC Best Practices

Guidelines for iOS, macOS, tvOS, watchOS, and visionOS. **This project uses
SwiftVLC** (`harflabs/SwiftVLC`, libVLC 4.0). The VLCKit section is retained for
legacy code and migration only — do not add new VLCKit code.

For concrete snippets and ❌/✅ anti-pattern pairs, see
[API Patterns & Examples](./references/api-patterns.md).

## Decision Tree

```text
New playback code?
├─ Yes → SwiftVLC Player + VideoView
└─ Existing VLCKit code → port with the migration map, then delete VLCKit

Rendering?
├─ Normal playback       → VideoView(player)
└─ Picture-in-Picture    → PiPVideoView(player) (never share a player)

Aspect / crop?
├─ Fit (letterbox)       → player.aspectRatio = .default
├─ Forced stretch        → .ratio(16, 9)
└─ Fill / cover          → .fill

Event detail?
├─ UI state              → observable properties (state, isPlaying, currentTime)
├─ Lifecycle / lossless  → stateTransitions, controlEvents, terminalOutcomes
└─ Diagnostics           → playbackHealthEvents, VLCInstance.logStream
```

## SwiftVLC Review Checklist

1. **One libVLC per process**: a single app target links SwiftVLC directly. In a
   multi-module app, only one dynamic intermediary framework may declare the
   SwiftVLC dependency and re-export it; feature libraries and the app must not
   declare it again.
2. **Main actor**: `Player` is `@MainActor`; `Media` is `Sendable`. Build media
   off-actor, transfer it in, and never touch a `Player` off the main actor.
3. **Rendering**: use `VideoView(player)`; use `PiPVideoView(player)` for PiP.
   Never attach the same player to both.
4. **State**: read `state`, `isPlaying`, `isActive`, `bufferFill`,
   `currentTime`, `duration`, `isSeekable`, and `failure`. `state == .error` is
   transient — use `failure` for error UI.
5. **Seeking**: strict `try player.seek(to:)` throws on non-seekable or
   out-of-range targets. Use `seek(toPosition:)` / `jump(by:)` for best effort,
   and `requestSeek` + `await request.outcome` when landing must be confirmed.
6. **Aspect / crop**: set `player.aspectRatio`; do not hand-compute frames or
   apply safe-area math to the video surface. See the crop note below.
7. **Events**: each `player.events` access returns an independent `AsyncStream`.
   `events` is lossy by default; use `stateTransitions` / `terminalOutcomes`
   when a transition must not be missed. Filters run on libVLC's thread — never
   block on the main actor inside them.
8. **Teardown**: use `await player.shutdown()` or
   `await player.stopAndWaitForOutcome()` when teardown must finish before the
   next step. `deinit` releases libVLC resources off the main actor.
9. **Errors**: throwing calls use typed `VLCError`. `play(url:)` only reports
   synchronous rejection; network, decode, and render failures arrive through
   `player.failure` or `terminalOutcomes`.
10. **Logging**: `VLCInstance.shared.logStream(minimumLevel:)`; do not install
    raw libVLC log callbacks.

## 1. SwiftVLC Core

### Player and VideoView

```swift
import SwiftVLC
import SwiftUI

struct PlayerView: View {
    @State private var player = Player()

    var body: some View {
        VideoView(player)
            .task {
                try? player.play(url: videoURL)
            }
    }
}
```

- Call `VLCInstance.prewarmShared()` at app launch to move one-time libVLC
  startup off the first player screen.
- `Player.play(url:)` expects a direct media file or stream URL. HLS `.m3u8`
  works; `.pls` and classic `.m3u` playlist containers require `MediaListPlayer`.
- `player.load(_:)` only loads; call `player.play()` to start. Loading replaces a
  running input on a fresh native handle.

### Observable state

Bind SwiftUI directly to the `@Observable` properties:

| Property | Meaning |
|---|---|
| `state` | `.idle`, `.opening`, `.buffering`, `.playing`, `.paused`, `.stopped`, `.stopping`, `.error` |
| `isPlaying` | Play/pause label; updates when a transport request is accepted |
| `isActive` | `true` while opening, buffering, or playing |
| `bufferFill` | Cache level `0.0...1.0` |
| `currentTime` / `duration` | `Duration`; `duration` is `nil` when unknown or live |
| `isSeekable` / `isPausable` | Guard transport controls |
| `failure` | `PlaybackFailureKind?` — the persistent failure reason |
| `videoSize`, `hasVideoOutput`, `activeVideoOutputs` | Video output state |

### Control and seeking

```swift
try player.play()
player.pause()
player.resume()
player.togglePlayPause()
player.stop()

try player.seek(to: .seconds(30))       // strict: throws when invalid
player.seek(toPosition: 0.95, fast: true) // best effort, returns Bool
player.jump(by: .seconds(-10))          // relative, returns Bool
```

- Strict seeks throw `VLCError.invalidState` / `.invalidInput` when the media is
  not seekable or the target is outside the known range.
- `requestSeek(...)` returns a `SeekRequest`; await `request.outcome` to
  distinguish `.settled`, `.timedOut`, `.superseded`, `.rejected`, `.inaccurate`.
- `nextFrame()` is fire-and-forget; `requestNextFrame()` gives an exact outcome.

### Events

```swift
for await event in player.events {
    switch event {
    case .stateChanged(let state): ...
    case .timeChanged(let time): ...
    case .endReached: ...
    default: break
    }
}
```

- `player.events` defaults to `.newest(64)` (lossy) because it carries ~30 Hz
  clock samples.
- `player.stateTransitions`, `player.controlEvents`, and
  `player.terminalOutcomes` are lossless lanes for lifecycle work.
- The filter closure in `events(policy:filter:)` runs on libVLC's event thread.
  Keep it fast; never wait on the main actor there (native teardown joins that
  thread).
- A failed session normally settles at `.stopped`; read `player.failure` or
  `terminalOutcomes` for the cause.

### Tracks and subtitles

```swift
let audio = player.audioTracks
let subs = player.subtitleTracks

player.selectedAudioTrack = audio.first
player.selectedSubtitleTrack = subs.first
player.selectedSubtitleTrack = nil // off
```

- Tracks are selected by identity (`Track.id`), not by array index.
- `Track.isIDStable` distinguishes stable ids from per-session ids (adaptive
  streams can recreate a track after a seek).
- `player.addExternalTrack(from:type:select:)` attaches a sidecar subtitle or
  alternate audio during playback.
- `player.selectedSubtitleTrack = nil` keeps subtitles off for the rest of the
  playback session, including tracks the stream adds later.

### Aspect ratio, crop, and the VLCKit crop bug

```swift
player.aspectRatio = .default       // fit inside, preserve source aspect
player.aspectRatio = .ratio(16, 9)  // force aspect (stretches)
player.aspectRatio = .fill          // cover, crop overflow
```

`AspectRatio` is a `Player` property, so it survives native-handle swaps,
rotation, split-screen, and drawable-size changes. Do not reproduce it with
`.frame`/`.scaleEffect` on the video surface.

**Known VLCKit 4.0 frame-crop bug:** for software-decoded pictures with container
or codec-level cropping (MPEG-2, VC-1, and similar legacy codecs), VLCKit's
software→CoreVideo conversion can ignore the frame's `i_x_offset`/`i_y_offset`.
Symptom: the image shifts down, a large black bar appears at the top, the bottom
is cut off, and the visible content aspect is too wide. Hardware-decoded
H.264/HEVC (`CVPN` buffers) usually render correctly; software `I420` buffers
are the ones that fail.

- Do **not** try to fix this with SwiftUI frame math, safe-area padding, or a
  layer transform — the offset is already baked into the pixel buffer, and the
  missing bottom rows cannot be recovered by moving the layer.
- If you must stay on VLCKit: transcode the affected software-decoded codecs to
  H.264/HEVC server-side, or use a VLCKit build with a patched libVLC. VLCKit
  ships as an SPM `binaryTarget`, so a plain wrapper fork does nothing; the
  XCFramework must be rebuilt.
- Use SwiftVLC's vmem-backed `PiPController.layer` for cropped legacy content.
  It delivers the metadata-cropped visible picture at its correct aspect and
  position — the same placement Jellyfin uses.
- Subtitle compositing bug: when a subpicture is blended into a cropped picture,
  libVLC copies the source crop offset into a display-sized buffer and leaves the
  last `topCrop` rows uninitialized. The visible result is a full-width green
  band (YUV `0,0,0`) under PGS/DVDSub subtitles. `sub-margin` cannot remove it,
  and `player.aspectRatio` does not change the placement.
- Project workaround: keep the vmem layer, and overlay a black rectangle over the
  bottom `topCrop / visibleHeight` fraction of the displayed video rectangle
  while a subtitle track is selected. This keeps the movie's metadata crop and
  crops the subtitle with it (a subtitle that reaches the band is cut off), which
  matches Jellyfin's presentation. Do not stretch the picture to fill the gap —
  that distorts the image and the subtitles.
- `VideoView`'s native sample-buffer output avoids the green band but sizes
  cropped pictures from `visibleHeight - topCrop` and bottom-aligns them, which
  shifts the movie and exposes uninitialized rows at the top. Prefer the vmem
  layer for directly played cropped content.

Diagnostic log signature:

```text
original format sz 1920x1090, of (0,140), vsz 1920x800, 4cc I420, sar 1:1
```

A non-zero `of (x,y)` with software chroma is the warning sign. A hardware
buffer (`4cc CVPN`) with `of (0,0)` is the normal case.

### Picture-in-Picture

Use `PiPVideoView(player)` and `PiPController` on iOS. The two view types must
not share a player. Keep `Player` and `PiPController` on the main actor and
handle PiP events through their `AsyncStream`s. See the SwiftVLC
Picture-in-Picture guide for the full lifecycle.

### Logging

```swift
Task {
    for await entry in VLCInstance.shared.logStream(minimumLevel: .warning) {
        print("[\(entry.level)] \(entry.module ?? "vlc"): \(entry.message)")
    }
}
```

SwiftVLC reclassifies structural decoder-probe failures from `.error` to
`.warning`, so an `.error` filter shows actual playback failures.

### Packaging and licensing

- SwiftVLC requires Swift 6.3+/Xcode 26.4+, iOS 18+/macOS 15+/tvOS 18+/
  visionOS 2+.
- The prebuilt `libvlc.xcframework` is large (~380 MB zipped, ~1 GB expanded)
  and is linked statically. One process must contain exactly one copy.
- The Swift wrapper is MIT; libVLC is LGPLv2.1. Publish modifications to libVLC,
  include the license/notices, and comply with the LGPL source-offer rules.

## 2. Legacy VLCKit 4.0 Reference

Use only for existing VLCKit code and migration. Port new work to SwiftVLC.

### VLCKit decision tree

```text
Single item vs. playlist / multi-item queue?
├─ Single item        → VLCMediaPlayer
└─ Playlist / queue   → VLCMediaListPlayer (or rootMedia for .m3u / subitems)

Event threading strategy?
├─ High-frequency updates / custom queue → Keep VLCEventsDefaultConfiguration(),
│   dispatch UI work to DispatchQueue.main.async (or @MainActor)
├─ Simple UI-driven app                → VLCLibrary.sharedEventsConfiguration =
│                                        VLCEventsLegacyConfiguration()
└─ Dedicated serial processing         → custom VLCEventsConfiguring
```

### VLCKit review checklist

1. **Library reuse**: share `VLCLibrary.shared()` (or one custom `VLCLibrary`).
   `VLCMediaPlayer(options:)` allocates a separate libvlc instance.
2. **Event threading**: default delegate callbacks are synchronous on libVLC
   background threads. Never mutate UI/observable state directly; hop to
   `@MainActor` or `DispatchQueue.main`.
3. **Lifecycle**: clear `delegate`, `drawable`, and `stop()` on teardown. Do not
   assume `play()`/`pause()`/`stop()` are synchronous.
4. **Pre-playback ordering**: set `VLCMedia.addOption`/`addSlave`/`storeCookie`
   and thumbnailer options before `play()` / `fetchThumbnail()`.
5. **Playback guards**: check `isSeekable`/`canPause`; keep
   `minimalTimePeriod` non-zero; use `deselectAllAudioTracks()` for long-term
   silence.
6. **Modern APIs**: use `player.adjustFilter` instead of the deprecated
   `contrast`/`brightness`/`hue`/`saturation`/`gamma` properties.

### VLCKit rules

- **Library**: `setHumanReadableName(_:withHTTPUserAgent:)`,
  `setApplicationIdentifier(...)`; cookies only work on iOS/tvOS and before
  `play()`.
- **Threading**: under `VLCEventsDefaultConfiguration` delegate callbacks are
  synchronous on libVLC threads. Don't block inside them.
- **Commands are asynchronous**: observe `mediaPlayerStateChanged:` rather than
  asserting state immediately after `play()`/`pause()`/`stop()`.
- **Media options**: set before parsing/playback; use
  `addPlaybackSlave(_:type:enforce:)` for live additions.
- **Rendering**: assign a `UIView`/`VLCDrawable`; use `videoFitMode` rather than
  manual frame math. Beware the crop-offset bug above.
- **Time**: guard `isSeekable`/`canPause`; don't set `minimalTimePeriod = 0`.
- **Thumbnails**: configure `VLCMediaThumbnailer` fully before
  `fetchThumbnail()`; handle timeout and cancellation.
- **Packaging**: VLCKit 4.0 is an SPM binary XCFramework. The wrapper fork alone
  does not change libVLC; rebuilding the XCFramework requires a full VLC build.

## 3. VLCKit → SwiftVLC Migration Map

| VLCKit | SwiftVLC |
|---|---|
| `VLCMediaPlayer` | `Player` (`@MainActor`, `@Observable`) |
| `player.drawable = view` | `VideoView(player)` |
| `player.position = x` | `try player.seek(to: PlaybackPosition(x))` or `seek(toPosition:)` |
| `player.audio.volume = 150` | `try player.setAudioVolume(Volume(1.5))` |
| `currentAudioTrackIndex = -1` | `player.selectedAudioTrack = nil` |
| `player.textTracks` + `selectTextTracks` | `player.subtitleTracks` + `selectedSubtitleTrack` |
| `VLCMediaPlayerState.ended` | `PlayerEvent.endReached` / `player.didReachEnd` |
| delegate + `NotificationCenter` | `player.events` / `stateTransitions` `AsyncStream` |
| `player.stop()` | `player.stop()` or `await player.stopAndWaitForOutcome()` |
| `VLCConsoleLogger` | `VLCInstance.shared.logStream(minimumLevel:)` |
| `videoFitMode` + manual frame math | `player.aspectRatio = .default/.ratio/.fill` |

For the full migration guide, see the SwiftVLC
[VLCKitPortingGuide](https://swiftpackageindex.com/harflabs/swiftvlc/documentation/swiftvlc/vlckitportingguide).
