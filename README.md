<div align="center">

# JellyBoi

**A sleek, native Jellyfin client crafted in SwiftUI for Apple devices.**

[![Platform](https://img.shields.io/badge/Platform-iOS%20%7C%20iPadOS%20%7C%20macOS%20%7C%20tvOS%20%7C%20visionOS-000000?style=for-the-badge&logo=apple&logoColor=white)](https://developer.apple.com/)
[![Swift](https://img.shields.io/badge/Swift-5.10%20%2F%206.0-F05138?style=for-the-badge&logo=swift&logoColor=white)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-Liquid%20Glass-007AFF?style=for-the-badge&logo=swift&logoColor=white)](https://developer.apple.com/swiftui/)
[![Jellyfin](https://img.shields.io/badge/Jellyfin-Client-00A4DC?style=for-the-badge&logo=jellyfin&logoColor=white)](https://jellyfin.org)
[![License: Proprietary](https://img.shields.io/badge/License-Proprietary%20%2F%20All%20Rights%20Reserved-red.svg?style=for-the-badge)](#license--copyright)

</div>

---

## Visual Showcase & Media Pipeline

### Browse & Experience
| Home & Discovery | Media Library | Detailed Media View |
| :---: | :---: | :---: |
| <img src="docs/assets/screenshots/home-view.png" width="240" alt="Home & Discovery"/> | <img src="docs/assets/screenshots/library-view.png" width="240" alt="Media Library"/> | <img src="docs/assets/screenshots/media-detail-view.png" width="240" alt="Media Detail View"/> |

---

### Player, Search & Deep Metadata
| Video Player | Ranked Search | Cast & Crew Credits |
| :---: | :---: | :---: |
| <img src="docs/assets/screenshots/player-view.png" width="240" alt="Video Player"/> | <img src="docs/assets/screenshots/search-view.png" width="240" alt="Ranked Search"/> | <img src="docs/assets/screenshots/cast-crew-view.png" width="240" alt="Cast & Crew Credits"/> |

---

## Overview

**JellyBoi** is a premium, native Apple client engineered specifically for [Jellyfin](https://jellyfin.org) personal media servers. Designed from the ground up with modern **SwiftUI** and Swift Concurrency, JellyBoi pairs a polished Liquid Glass interface with an **AetherEngine-backed playback engine** that opens the original media file instead of transcoding it on device.

JellyBoi advertises its real codec capabilities to Jellyfin, so the server delivers MKV, AV1, VP9, HEVC, DTS, TrueHD, PGS, and ASS content as-is. The app also includes a background `URLSession` download pipeline, ActivityKit Live Activities, and a weighted multi-attribute search ranker.

---

## Key Features

### AetherEngine Playback Engine
- **Broad Direct Play**: [AetherEngine](https://github.com/superuser404notfound/AetherEngine) opens MKV, MP4/MOV, AVI, TS/M2TS, WebM, and FLV containers with H.264, HEVC, AV1, VP9/VP8, MPEG-2/4, VC-1, and ProRes video, plus AAC, AC-3/E-AC-3, DTS, TrueHD, FLAC, Opus, and Vorbis audio.
- **Full Subtitle Support**: PGS, DVD/VobSub, ASS/SSA, SubRip, WebVTT, and embedded text tracks render in the player overlay — no server burn-in required.
- **Server-Aware Direct Play**: The Jellyfin device profile advertises AetherEngine's capabilities so the server only transcodes when the user chooses a bitrate cap.
- **Custom SwiftUI Player**: Glass transport controls, custom scrubber, volume capsule, subtitle/audio track menus, animated buffering state, and auto-hiding chrome.
- **Smart Orientation Management**: Smooth orientation handling and aspect-ratio preservation across device sizes.
- **Real-Time Playback Synchronization**: Live watch-percentage, resume timestamps, and playback state reporting synced back to the Jellyfin server.
- **Diagnostics Overlay**: Real-time stream, buffer, and container telemetry for power users.
- **No On-Device Transcoding**: Downloaded media keeps its original container and plays directly through AetherEngine.

### Offline Media Pipeline
- **Resilient Background Transfers**: Native `URLSessionDownloadTask` background management with auto-resume, battery-conscious queuing, and network handoff.
- **Instant Original-Container Downloads**: Completed files are moved into the downloads vault as-is (MKV stays MKV), so no post-download remux or re-encode step is required.
- **Live Activities & Dynamic Island**: Real-time download progress tracking, percentage meters, and thumbnail previews via ActivityKit.
- **Offline Storage Management**: Dedicated downloads vault with offline playback, storage cleanup, and grouped media browsing.

### Ranked Media Search
- **MediaSearchRanker**: Custom multi-factor scoring engine evaluating title match precision, release recency, popularity, and media kind weighting.
- **Instant Diacritic-Insensitive Search**: Normalized Unicode search across movies, TV series, episodes, collections, and people.
- **Dynamic Filter Pills**: Instant narrowing by media type, genre, played status, and favorite flags.

### Refined Apple-First UI
- **Immersive Hero Carousels**: Dynamic backdrop scaling, blur transitions, and responsive parallax headers.
- **Rich Cast & Crew Views**: Detailed cast profiles, character roles, person bios, and filmography cross-linking.
- **Continuous Watching & Next Up**: Instant single-tap resumption for interrupted cinema and television queues.
- **Liquid Glass Aesthetic**: Glassmorphism styling, native Apple materials, and dynamic theme palette support.

### Security & Multi-Server Management
- **Quick Connect**: Seamless pairing with home servers using one-time verification codes.
- **Keychain Token Security**: Session credentials and auth tokens securely sealed inside the Apple Keychain via `KeychainStore`.
- **Automatic Reconnection**: Resilient websocket and REST session restoration after network switches.

---

## System Architecture

```mermaid
graph TD
    subgraph Presentation ["Presentation Layer (SwiftUI + Liquid Glass)"]
        HOME["HomeView & Hero Carousels"]
        LIB["Library & Collection Views"]
        DETAIL["MediaDetailView & Cast Crew"]
        PLAYER["PlayerView & Custom Controls"]
        SEARCH["Search & Ranked Results"]
    end

    subgraph State ["State & Observation Layer"]
        HVM["HomeViewModel"]
        MDVM["MediaDetailViewModel"]
        SVM["SearchViewModel"]
        PVM["PlayerViewModel"]
        DM["DownloadsManager"]
    end

    subgraph Processing ["Core Media & Background Pipelines"]
        PSR["Playback URL & Stream Resolution"]
        ENG["AetherPlaybackEngine"]
        MSR["MediaSearchRanker"]
        AC["DownloadActivityCoordinator (ActivityKit)"]
    end

    subgraph Runtime ["Apple Media & System Frameworks"]
        AETHER["AetherEngine (FFmpeg + VideoToolbox + AVPlayer)"]
        BG["URLSession Background Transfers"]
        KC["KeychainStore (Security Framework)"]
    end

    subgraph Remote ["Backend & Networking"]
        JF["Jellyfin REST API & Realtime WebSockets"]
    end

    HOME --> HVM
    LIB --> HVM
    DETAIL --> MDVM
    SEARCH --> SVM
    PLAYER --> PVM

    HVM --> JF
    MDVM --> JF
    SVM --> MSR
    MSR --> JF

    PVM --> PSR
    PSR --> ENG
    ENG --> AETHER
    ENG --> JF

    DM --> BG
    DM --> AC
    BG --> JF

    PVM --> KC
    HVM --> KC
```

---

## Tech Stack & Dependencies

| Component | Framework / Library | Role |
| :--- | :--- | :--- |
| **Presentation** | `SwiftUI`, `BaseColors`, `Liquid Glass` | Modern declarative UI, materials, and themes |
| **Animation & Headers** | `ScalingHeaderScrollView`, `MarqueeText` | Fluid parallax scrolling and animated titles |
| **State & Concurrency** | Swift Observation (`@Observable`, `@State`), Swift Concurrency | Modern, Combine-free reactive state and async tasks |
| **Media Playback** | `AetherEngine`, `FFmpeg`, `VideoToolbox`, `AVPlayer` | Broad direct-play engine with hardware-accelerated decoding |
| **Media Delivery** | Jellyfin direct play / HLS fallback | Serves the original file unless a bitrate cap is requested |
| **Networking & API** | `JellyfinAPI`, `Get`, `URLSession` Background Tasks | Type-safe REST communication and background downloads |
| **Live Activities** | `ActivityKit` | Dynamic Island and Lock Screen download progress |
| **Image Pipeline** | `SDWebImageSwiftUI`, `SDWebImage` | Asynchronous image decoding, memory caching, and disk caching |
| **Security** | `KeychainStore` (`Security.framework`) | Encrypted credential and token persistence |
| **Logging & Overlay** | `LoggingKit` (`AppLogger`), `StatusOverlayKit` | Unified structured diagnostics and HUD indicators |

> **Playback licensing**: Video playback is powered by [AetherEngine](https://github.com/superuser404notfound/AetherEngine), licensed under **LGPL-3.0 with an App Store exception**. FFmpeg and the other bundled dependencies keep their own licenses; JellyBoi ships their notices.

---

## Requirements

- **iOS / iPadOS**: 26.5 or later
- **macOS**: 26.5 or later *(Designed for iPad / Mac Catalyst)*
- **tvOS**: 26.5 or later
- **visionOS**: 1.0 or later
- **Xcode**: 27.2 or later
- **Jellyfin Server**: v10.8.0+ (v10.9+ recommended)

---

## Getting Started

### 1. Clone the Repository

```bash
git clone https://github.com/GarrettButchko/jellyboi.git
cd jellyboi
```

### 2. Open in Xcode

```bash
open JellyBoi.xcodeproj
```

Xcode will automatically resolve all Swift Package dependencies, including AetherEngine.

### 3. Build & Run

1. Select your target device (e.g., iPhone 18 Pro Simulator or physical iOS device).
2. Choose the **JellyBoi** scheme.
3. Press `Cmd + R` to compile and launch.
4. Input your Jellyfin server address and sign in or use Quick Connect.

---

## GitHub Repository Metadata

Use these values when configuring your GitHub repository settings:

### Description
> Sleek, native Jellyfin client crafted in SwiftUI for iOS, iPadOS, macOS, tvOS, and visionOS with AetherEngine direct play, offline downloads, and Live Activities.

### Topics / Tags
```text
jellyfin, jellyfin-client, swift, swiftui, ios, ipados, macos, tvos, visionos, aether-engine, ffmpeg, direct-play, mkv, av1, codec-support, offline-downloads, live-activities, dynamic-island, media-player, video-streaming, entertainment
```

---

## License & Copyright

**Copyright (c) 2024-present Garrett Butchko. All rights reserved.**

The source code, design assets, and documentation contained in this repository are proprietary and confidential. This repository is source-available solely for portfolio viewing, learning, and architectural evaluation purposes.

No permission is granted to copy, modify, distribute, sublicense, or sell copies of the software, or to launch commercial services derived from this codebase, without explicit prior written authorization from the copyright holder.

For licensing inquiries or commercial use permissions, please contact Garrett Butchko.
