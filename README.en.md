<div align="center">

# JMusic TV

**All your music, on the big screen.**

An Android TV music player with a remote-first interface, built for TV on top of the [JMusic](https://github.com/zhuzhengjundev/JMusic) Android framework — itself a Flutter rewrite of [YesPlayMusic](https://github.com/qier222/YesPlayMusic).

[![License](https://img.shields.io/badge/license-GPL--3.0-8FE3C0?style=flat-square)](./LICENSE)

English | [简体中文](README.md)

</div>

## Screenshots

TV captures live in [`docs/tv/shots/`](docs/tv/shots/).

<p align="center">
  <img src="docs/tv/shots/np-karaoke.gif" width="720" alt="Word-by-word lyrics (TTML / YRC karaoke)">
  <br>
  <sub><b>Word-by-word lyrics (TTML / YRC karaoke)</b>: lyrics sweep word by word, each word on its own timing; the <code>TTML</code> pill on the cover's bottom-right corner marks a word-synced track (light/dark glass adapts to the cover's brightness).</sub>
</p>

| Home | Discover | Library | Now Playing |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/home.jpg" width="320" alt="Home"> | <img src="docs/tv/shots/discover.jpg" width="320" alt="Discover"> | <img src="docs/tv/shots/library.jpg" width="320" alt="Library"> | <img src="docs/tv/shots/now-playing.jpg" width="320" alt="Now Playing"> |

| Now Playing (controls) | Playlist | Search | Settings |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/now-playing-controls.jpg" width="320" alt="Now Playing controls"> | <img src="docs/tv/shots/playlist.jpg" width="320" alt="Playlist"> | <img src="docs/tv/shots/search.jpg" width="320" alt="Search"> | <img src="docs/tv/shots/settings.jpg" width="320" alt="Settings"> |

| Word-synced lyrics · TTML pill | Prelude `· · ·` | INFO track panel |
| :---: | :---: | :---: |
| <img src="docs/tv/shots/np-ttml.jpg" width="320" alt="Word-synced lyrics: TTML pill on the cover's bottom-right corner"> | <img src="docs/tv/shots/np-prelude.jpg" width="320" alt="Prelude · · · row"> | <img src="docs/tv/shots/np-track-panel.jpg" width="320" alt="Single-track detail panel opened with INFO"> |

- **Word-synced lyrics · TTML pill**: lyrics sweep word by word; the `TTML` pill sits on the artwork's bottom-right corner, with a glass background that adapts to cover brightness (light/dark).
- **Prelude `· · ·` row**: when there is an instrumental intro before the first line, a `· · ·` placeholder row is shown first.
- **INFO track panel**: pressing INFO (MENU) in Now Playing opens a floating single-track detail panel — play, play next, add to queue, like, add to playlist, go to album/artist, similar tracks and song info.

## What is this

JMusic TV is a big-screen music player for Android TV and the TV fork of JMusic. It ships with no online music service built in: local music plays out of the box, and online catalogs, playlists, lyrics and comments all come from plugins. Plugins run in the app's built-in QuickJS sandbox, and each manifest declares which websites, local channels and external programs it may access.

The UI follows the desktop YesPlayMusic layout adapted to a 16:9 screen — a left rail, a wide content area and a full-screen Now Playing page — instead of JMusic's phone layout. On top of that the interaction is rebuilt for a remote control.

This fork currently targets Android TV (Android 9 / API 28 and up, `armeabi-v7a` included, so 32-bit TV boxes work).

### Made for the remote

- **Gamepad-style D-pad navigation**: tabs, sort/filter bars and segmented controls are "focus = select" — when the highlight enters the bar, LEFT/RIGHT switch the selection immediately with an animation, no OK press to confirm. Cards, song rows and buttons keep the classic focus ring + OK model. The rail and the content area each remember where you left off, and row edges behave predictably (LEFT at the start of a row returns to the rail; RIGHT at the end does nothing). The rail does not wrap vertically: UP on the Now Playing cover or DOWN on the avatar is a "hit the wall" bounce (focus stays); on the Library page RIGHT from the rail lands on the top 歌单｜专辑｜艺人｜歌曲 tab row first instead of an album card; the top ♫ logo is just a larger glyph with no background tile.
- **Now Playing state machine**: with controls hidden, LEFT/RIGHT skip tracks, UP/DOWN pick a lyric line, OK toggles playback and reveals controls. With controls shown, LEFT/RIGHT move between buttons (long press still skips), UP/DOWN follow the spatial order heart ↕ button row ↕ persistent progress line (LEFT/RIGHT seek ±5 s), and the heart gets a rounded-rectangle focus block — the heart focus zone, reached with UP from the controls row — where short OK toggles like directly (tapping the heart works too). **Holding OK for 0.8 s in any state (controls hidden or shown) starts the like gesture**: a mild full-screen dim, a centred circular frosted lens (live Gaussian blur of the page) and a big floating heart fade in while the small heart hides; liking traces the outline clockwise in red and fills it in, unliking traces counter-clockwise with the big heart grey; holding 2 s more (2.8 s total) completes the toggle with a burst, holds the result ~0.35 s and fades out — releasing early, arrow keys, skipping, a track change or BACK cancel without any action. Long OK no longer toggles play/pause. Controls auto-hide after 5 s while playing and stay while paused; BACK hides them first. The backdrop is a blurred sample of the cover; the lyrics fill the right side as a borderless waterfall — every line is laid out contiguously and hard-clipped to the screen height, so historical lines stay above and scroll continuously off the top edge; the current line's block starts one and a half line heights below the cover top (more borderless: the top edge cuts half a history line; centred while picking), neighbours are ~0.85× with a ~49 px row gap and a lighter shadow; the cover centre-scales between three close levels (1.0 at rest / 0.95 controls + playing / 0.91 paused) while the controls stay fixed at the bottom; non-current lines get progressively more blurred and dimmer with distance; the now-playing bars settle into three dots when paused; while playing, the three-bar indicator keeps animating even under reduce-motion, cycling through 3 level patterns on a timer. Lyric translation is resolved per track on every playback and nothing is saved: translation defaults to ON only for Japanese and Korean, and OFF for Chinese (incl. Cantonese), English and other languages; an explicit 译 (translate) button choice applies to the current track only; MCP `set_setting lyricTranslation` (true/false/null) changes the default. Each block is its own repaint layer, so the progress line's ~10 Hz updates no longer repaint the whole page.
- **Home**: the "Continue playing" card sits on the LEFT, labelled "继续播放：歌名 歌手" (Continue playing: title artist), and opens Now Playing; the Heartbeat (心动模式) card sits on the RIGHT. BACK at the Home root opens Now Playing and shows the toast「再按返回退出」; a second BACK within 1 s exits the app; if 1 s passes the toast disappears and playback continues normally, and the next BACK returns to the home page. The MENU (INFO) key in Now Playing now opens a floating single-track detail panel (play, play next, add to queue, like, add to playlist, go to album/artist, similar tracks, song info); BACK or INFO again closes it.
- **Rail and history**: the rail order is Home · Library · Discover · Search · Settings. Library tabs are 歌单(Playlists) · 专辑(Albums) · 艺人(Artists) · 歌曲(Songs); it lands on Playlists by default, configurable in Settings or via MCP `libraryDefaultTab`. Each section keeps its own history stack: leaving a section (e.g. an artist page) and returning restores it, and BACK walks the stack one entry at a time; staying in Now Playing for 1 minute or more without leaving clears every section's history stack.
- **Playback that stays out of the way**: playing a playlist or album does not jump to Now Playing; only starting a single track does.
- **TTML / word-synced lyrics (core feature)**: lyrics sweep word by word (karaoke sweep), each word following its own timing instead of the whole line changing colour at once. Word timing comes from plugin YRC / TTML / enhanced LRC; when a track's lyrics carry no word timing, the app looks it up online — [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) by NetEase song id, then [lrc.red](https://lrc.red), then [lrcmux](https://api.lrcmux.dev) — and caches the result per track. Word-synced tracks show a `TTML` pill on the artwork's bottom-right corner whose light/dark glass adapts to the cover's brightness (dark glass on bright covers, light glass on dark ones). When an instrumental intro precedes the first line, a `· · ·` prelude row is shown first (see `np-prelude.jpg`).

See [`docs/tv-dpad-navigation.md`](docs/tv-dpad-navigation.md) and [`docs/tv-now-playing-state-machine.md`](docs/tv-now-playing-state-machine.md) for the full navigation and state-machine specs.

Versioning, builds and GitHub Release publishing (every deployed build is `v1.0.0-rc.N`, asset `app-release.apk`) are covered in [`docs/tv-release-versioning.md`](docs/tv-release-versioning.md).

### Plugins

- **User-installed plugins**: the app ships with no online music service built in; online catalogs, playlists, lyrics and comments all come from plugins the user installs.
- **QuickJS sandbox**: plugins run in the app's built-in QuickJS sandbox, and each plugin's manifest declares which websites, local channels and external programs it may access.
- **MCP control server** (disabled by default, enabled in Settings → MCP or by provisioning): Streamable HTTP on port 18888 at `http://<tv-ip>:18888/mcp`, with a grouped tool catalog — `core` navigation, playback, search and queue tools by default and `lyrics`, `playlist`, `library`, `discovery`, `radio`, `comments`, `sources`, `navigation`, `ui`, `settings`, `debug` groups available through `ypm_discover_tools`. Optional bearer-token auth for LANs you do not trust.
- **The rest of JMusic**: libmpv playback, local music scanning, theme, accent colors and 17 UI languages.

## Install

Grab the latest APK from [Releases](https://github.com/rzbdz/JMusic-TV/releases), or build it from source below.

The release APK is signed with a debug certificate and includes `armeabi-v7a`. To provision a TV without touching the remote, drop a `ypm-provision.json` into the app's external files directory (`/sdcard/Android/data/com.yesplaymusic.yesplaymusic/files/`); it is consumed once at start-up. Keys: `prefs.mcp` (e.g. `{"lan": true, "requireAuth": false}`) and generic plugin settings `{"plugin": "<plugin-id>", "settings": {...}}` (the plugin id and settings keys are defined by that plugin's manifest).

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

### Credits & thanks: TTML / word-synced lyrics

Word-by-word lyrics stand on these open projects and datasets:

- [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) ([amll-dev](https://github.com/amll-dev)): the community TTML word-synced lyrics database, consulted first by NetEase song id.
- [lrc.red](https://lrc.red): one of the word-level TTML lyric sources; lyrics are credited "Lyrics from lrc.red".
- [lrcmux](https://api.lrcmux.dev): word-level JSON lyrics API, the last online lookup source.
- [WordByWord](https://github.com/mbs0ft/WordByWord): research lead for word-by-word lyrics.
- Unison and Better Lyrics: early explorers of TTML word-synced lyrics and rendering.
- [AM for TV (am_atv)](https://github.com/Sam20060720/am_atv), [JMusic](https://github.com/zhuzhengjundev/JMusic), [YesPlayMusic](https://github.com/qier222/YesPlayMusic): the projects the Now Playing motion and overall UI are based on (see above).

Project home: [github.com/rzbdz/JMusic-TV](https://github.com/rzbdz/JMusic-TV) · GitHub Pages: [rzbdz.github.io/JMusic-TV](https://rzbdz.github.io/JMusic-TV/) · [Releases](https://github.com/rzbdz/JMusic-TV/releases)

This repository is a modification of JMusic and, through it, of YesPlayMusic. The UI keeps the desktop YesPlayMusic layout and adapts it to TV; the interaction layer (D-pad navigation, Now Playing state machine, home back behavior) is specific to this fork.

## License

[GPL-3.0](LICENSE). Third-party components and their licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Third-party music service names mentioned in this repository or its plugins are trademarks of their respective owners and are used only to describe compatibility.
