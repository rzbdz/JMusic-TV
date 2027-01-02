<div align="center">

# JMusic TV

**All your music, on the big screen.**

An Android TV music player with a remote-first interface, built for TV on top of the [JMusic](https://github.com/zhuzhengjundev/JMusic) Android framework — itself a Flutter rewrite of [YesPlayMusic](https://github.com/qier222/YesPlayMusic).

[![License](https://img.shields.io/badge/license-GPL--3.0-8FE3C0?style=flat-square)](./LICENSE)

English | [简体中文](README.md)

</div>

## Screenshots

TV captures live in [`docs/tv/shots/`](docs/tv/shots/).

| Home | Discover | Library | Now Playing |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/home.jpg" width="320" alt="Home"> | <img src="docs/tv/shots/discover.jpg" width="320" alt="Discover"> | <img src="docs/tv/shots/library.jpg" width="320" alt="Library"> | <img src="docs/tv/shots/now-playing.jpg" width="320" alt="Now Playing"> |

| Now Playing (controls) | Playlist | Search | Settings |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/now-playing-controls.jpg" width="320" alt="Now Playing controls"> | <img src="docs/tv/shots/playlist.jpg" width="320" alt="Playlist"> | <img src="docs/tv/shots/search.jpg" width="320" alt="Search"> | <img src="docs/tv/shots/settings.jpg" width="320" alt="Settings"> |

## What is this

JMusic TV is a TV fork of JMusic. The UI follows the desktop YesPlayMusic layout adapted to a 16:9 screen — a left rail, a wide content area and a full-screen Now Playing page — instead of JMusic's phone layout. On top of that the interaction is rebuilt for a remote control, and the app ships with the NetEase Cloud Music plugin bundled so it works after sign-in without picking a source.

This fork currently targets Android TV (Android 9 / API 28 and up, `armeabi-v7a` included, so 32-bit TV boxes work).

### Made for the remote

- **Gamepad-style D-pad navigation**: tabs, sort/filter bars and segmented controls are "focus = select" — when the highlight enters the bar, LEFT/RIGHT switch the selection immediately with an animation, no OK press to confirm. Cards, song rows and buttons keep the classic focus ring + OK model. The rail and the content area each remember where you left off, and row edges behave predictably (LEFT at the start of a row returns to the rail; RIGHT at the end does nothing). The rail does not wrap vertically: UP on the Now Playing cover or DOWN on the avatar is a "hit the wall" bounce (focus stays); on the Library page RIGHT from the rail lands on the top 歌曲｜专辑｜歌单｜艺人 tab row first instead of an album card; the top ♫ logo is just a larger glyph with no background tile.
- **Now Playing state machine**: with controls hidden, LEFT/RIGHT skip tracks, UP/DOWN pick a lyric line, OK toggles playback and reveals controls. With controls shown, LEFT/RIGHT move between buttons (long press still skips), UP/DOWN follow the spatial order heart ↕ button row ↕ persistent progress line (LEFT/RIGHT seek ±5 s), and the heart gets a rounded-rectangle focus block when UP moves focus to it — short OK there likes/unlikes (tapping the heart works too). **Holding OK for 0.8 s in any state (controls hidden or shown) starts the like gesture**: a mild full-screen dim, a centred circular frosted lens (live Gaussian blur of the page) and a big floating heart fade in while the small heart hides; liking traces the heart clockwise and fills it in, unliking traces counter-clockwise and drains it; holding 2 s more (2.8 s total) completes the toggle with a burst, holds the result ~0.35 s and fades out — releasing early, arrow keys, skipping, a track change or BACK cancel without any action. Long OK no longer toggles play/pause. Controls auto-hide after 5 s while playing and stay while paused; BACK hides them first. The backdrop is a blurred sample of the cover; the lyrics fill the right side as a borderless waterfall — every line is laid out contiguously and hard-clipped to the screen height, so historical lines stay above and scroll continuously off the top edge; the current line's block starts half a line height below the cover top (centred while picking), neighbours are ~0.85× with a ~49 px row gap and a lighter shadow; the cover centre-scales between three close levels (1.0 at rest / 0.95 controls + playing / 0.91 paused) while the controls stay fixed at the bottom; non-current lines get progressively more blurred and dimmer with distance; the now-playing bars settle into three dots when paused; English lyrics hide translation by default, other languages show it. Each block is its own repaint layer, so the progress line's ~10 Hz updates no longer repaint the whole page.
- **Home**: a "Continue playing" card next to the Heart mode card opens Now Playing; pressing BACK on Home goes to Now Playing and shows a "press back again to exit" hint under the artist; a second BACK within 3 s leaves the app.
- **Playback that stays out of the way**: playing a playlist or album does not jump to Now Playing; only starting a single track does.

See [`docs/tv-dpad-navigation.md`](docs/tv-dpad-navigation.md) and [`docs/tv-now-playing-state-machine.md`](docs/tv-now-playing-state-machine.md) for the full navigation and state-machine specs.

### Built in

- **NetEase Cloud Music plugin** bundled in the APK, with the cookie provisioned on first start; audio quality defaults to lossless FLAC with automatic fallback down the quality ladder. Likes, playlists and listening history go through the same signed-in account.
- **MCP control server** (disabled by default, enabled in Settings → MCP or by provisioning): Streamable HTTP on port 18888 at `http://<tv-ip>:18888/mcp`, with a grouped tool catalog — `core` navigation, playback, search and queue tools by default and `lyrics`, `playlist`, `library`, `discovery`, `radio`, `comments`, `sources`, `navigation`, `ui`, `settings`, `debug` groups available through `ypm_discover_tools`. Optional bearer-token auth for LANs you do not trust.
- **The rest of JMusic**: libmpv playback, QuickJS plugin sandbox, local music scanning, multiple plugin sources, theme, accent colors and 17 UI languages.

## Install

Grab the latest APK from [Releases](https://github.com/rzbdz/JMusic-TV/releases), or build it from source below.

The release APK is signed with a debug certificate and includes `armeabi-v7a`. To provision a TV without touching the remote, drop a `ypm-provision.json` into the app's external files directory (`/sdcard/Android/data/com.yesplaymusic.yesplaymusic/files/`); it is consumed once at start-up. Keys: `prefs.mcp` (e.g. `{"lan": true, "requireAuth": false}`) and `plugin` + `settings` for the NetEase plugin (e.g. `{"plugin": "youradoptyd.netease", "settings": {"quality": "lossless"}}`).

## Building from source

Requires Flutter 3.50.1 or later (Dart 3.14, with Build Hooks compiling the bundled QuickJS), JDK 17 and the Android SDK.

```sh
git clone https://github.com/rzbdz/JMusic-TV.git
cd JMusic-TV
flutter pub get
flutter build apk --release --target-platform android-arm
```

The APK lands in `build/app/outputs/flutter-apk/app-release.apk`.

## Roadmap

- Backporting fixes and features from upstream JMusic when they make sense for the TV.
- Android Pad and dual-screen devices, and an adaptive build that works across phone, TV and dual-screen layouts.

## Credits and relationship to upstream

- [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic): the Android app framework this fork is built on — Flutter app shell, libmpv playback, plugin runtime, MCP server and more. Thanks to its author and contributors.
- [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic): the original desktop player whose UI JMusic and this fork are based on.

This repository is a modification of JMusic and, through it, of YesPlayMusic. The UI keeps the desktop YesPlayMusic layout and adapts it to TV; the interaction layer (D-pad navigation, Now Playing state machine, home back behavior) is specific to this fork.

## License

[GPL-3.0](LICENSE). Third-party components and their licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Third-party music service names mentioned in this repository or its plugins are trademarks of their respective owners and are used only to describe compatibility.
