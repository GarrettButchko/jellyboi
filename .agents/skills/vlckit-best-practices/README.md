# VLC / SwiftVLC Best Practices Skill

An agent skill for building, reviewing, and debugging Apple-platform media
playback with **SwiftVLC** (preferred) and **VLCKit 4.0** (legacy/migration),
both backed by libVLC for iOS, macOS, tvOS, watchOS, and visionOS.

The skill was originally derived from
[`videolan/vlckit`](https://github.com/videolan/vlckit) and now also covers
[`harflabs/SwiftVLC`](https://github.com/harflabs/SwiftVLC), including its
patched libVLC geometry/crop behavior.

## What's Included

- **`SKILL.md`** — Decision tree, SwiftVLC review checklist, and core rules covering:
  - `Player` / `VideoView` / `PiPVideoView`, `@MainActor` and `Sendable` boundaries
  - Observable playback state, checked mutations, seeking, and terminal outcomes
  - `AsyncStream` events (`events`, `stateTransitions`, `controlEvents`,
    `playbackHealthEvents`) and buffering policies
  - Track selection by identity, external subtitles/audio, and subtitle behavior
  - `player.aspectRatio` fit/fill/forced ratios
  - The VLCKit software-decoded frame-crop offset bug and its diagnosis/workarounds
  - PiP, typed `VLCError` handling, logging, packaging, and LGPLv2.1 notes
  - A VLCKit 4.0 legacy reference and a VLCKit → SwiftVLC migration map
- **`references/api-patterns.md`** — Concrete Swift snippets and ❌/✅
  anti-pattern pairs for SwiftVLC, plus the legacy VLCKit 4.0 examples.

## Installation

### Recommended (Skills CLI)

```bash
npx skills add GarrettButchko/vlckit-best-practices -g -y
```

### Manual (`git clone`)

```bash
git clone https://github.com/GarrettButchko/vlckit-best-practices.git ~/.agents/skills/vlckit-best-practices
```

## License

MIT — see [LICENSE](./LICENSE). Note that libVLC/VLCKit is licensed under
LGPLv2.1+, and SwiftVLC's prebuilt engine is LGPL-only as well.
