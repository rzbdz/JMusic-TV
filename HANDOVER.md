# JMusic-TV — Handover (2026-01-03, after v1.0.0)

This is the pickup document for whoever (human or agent) continues work on
the TV port. Everything essential to build, test, deploy and reason about the
project is here. Repo: `git@github.com:rzbdz/JMusic-TV.git` (public, default
branch `main`). Pages: <https://rzbdz.github.io/JMusic-TV/>.

## 1. What this project is

- Android TV port of JMusic (Flutter re-write of qier222/YesPlayMusic). Upstream
  JMusic version line is **3.1.2**; the TV build has its **own** release line
  (`v1.0.0`, `v1.0.0-rc.N`, ...). Keep the two lines separate:
  - `lib/version.dart`: `upstreamVersion = '3.1.2'` (constant, checked against
    `pubspec.yaml` by `test/version_test.dart`), `pluginHostVersion =
    upstreamVersion` (**used for plugin `minAppVersion` checks** in
    `lib/plugin/installer.dart` and `lib/plugin/plugin_source.dart`),
    `buildVersion` = `String.fromEnvironment('APP_VERSION', defaultValue:
    String.fromEnvironment('FLUTTER_BUILD_NAME'))`, `appVersion` = build version
    if injected else upstreamVersion, `appVersionLabel` (`v1.0.0`).
  - `lib/update/update_check.dart`: `installedVersion()` = `appVersion`,
    `fallbackAppVersion = '3.1.2'`; `compareVersionStrings` implements semver
    ordering incl. pre-release: `1.0.0-rc.10` > `1.0.0-rc.9`, final `1.0.0` >
    any `1.0.0-rc.N`, legacy `rN` mapped to `0.N` (so `1.0.0-rc.1` > `r10`).
- Package: `com.yesplaymusic.yesplaymusic`, Android TV (TCL `ak30a5`,
  Android 9 / API 28, `armeabi-v7a` only, 2 GB RAM, 1920x1080 @ 240 dpi →
  1280x720 logical). adb serial `192.168.31.234:5555`.

## 2. Machines / tooling

- **xps15** (`ssh xps15`): the ONLY machine with Flutter (3.50.4). Repo at
  `~/workspace/yesmusic-tv`, branch `applemusic-minic-pixellevel` (== `main`
  after v1.0.0). `source ~/dev/env.sh` before flutter/gradle. ~8 cores; free
  memory if builds fail: `pkill -9 -f flutter_tester`, `cd android &&
  JAVA_HOME=~/dev/jdk17 ./gradlew --stop`. No sudo. GitHub reachable (but flaky
  at times — curl to api.github.com / github.com sometimes times out; retry).
- **Mac** (this session's host, `/Users/panjunzhong/WorkSpace/yes-music-remote`):
  has `gh` (authed as `rzbdz`), `adb`, `ffmpeg`, PIL. No Flutter. Build
  artifacts pulled to `builds/app-release-*.apk`. GitHub direct connections
  from the Mac were blocked at one point; mirrors that worked:
  `https://ghproxy.net/https://github.com/...`.
- Scratch dir from the last session: `/Users/panjunzhong/.claude/jobs/f25a0165/tmp/`
  (`ypm.py` MCP helper, `shot.sh` screenshot helper, `shots_r11/` r11
  screenshots + GIF). Treat as ephemeral.
- TV remote control over MCP: `http://192.168.31.234:18888/mcp`, helper
  `python3 ypm.py` (`from ypm import C; c.call('press_key', {'key': 'info'})`).
  Useful tools: `get_now_playing`, `control_playback` (note: `seek` takes
  `value` in seconds, not `position`), `press_key`, `navigate_to`,
  `get_ui_state`, `search_music`, `play_tracks`, `manage_queue`.
  Screenshot: `adb -s 192.168.31.234:5555 exec-out screencap -p > x.png`.
  Screen record: `adb ... shell screenrecord --time-limit 9 --size 1280x720 /sdcard/np.mp4`.

## 3. Security / constraints (do not break)

- NetEase cookie / token are secret: never print them, never paste into logs,
  commits, issues, external requests. TV diagnostics show the account name —
  don't print that field either.
- No sudo on xps15.
- **Release builds must NOT bundle any 网易云 plugin**:
  `--dart-define=YPM_BUNDLE_PLUGINS=false` (the default of `/tmp/build_rc.sh`).
  `bundle` as 3rd arg is for dev only. `kBundlePlugins` in the code defaults
  to true so the build script must pass false.
- Don't send user personal details in external requests (lyric lookups send
  only song title/artist/id; UA `JMusic-TV/1.0 (...)`).
- Commits in English, Conventional-ish style; push to `main` (and the working
  branch). Report to the user in Chinese.

## 4. Build & release

- Build script on xps15: **`/tmp/build_rc.sh <N> <version> [bundle]`** — copies
  the working tree to `~/workspace/yesmusic-tv-r<N>`, runs
  `flutter build apk --release --target-platform android-arm --build-name=<version-without-v>
  --build-number=$((800+N)) --dart-define=APP_VERSION=<version> --dart-define=YPM_BUNDLE_PLUGINS=false`,
  copies result to `~/workspace/build-r<N>.apk`. Recreate it if `/tmp` is wiped
  (contents are trivial; see the command above; it also copies
  `build/media_kit_libs_android_audio/v1.1.8/*.jar` from the main tree and
  removes `android/app/src/main/java/io/flutter/plugins` in the copy).
  Build takes ~70–120 s. Note: each build `N` gets an increasing build number
  (813 = v1.0.0 r13 … 816 = final v1.0.0 r16).
- **Versioning policy (user-declared, also in `docs/tv-release-versioning.md`)**:
  - Every deploy during development is `v1.0.0-rc.N` (rc increments per deploy,
    several per day). When stable/frozen it becomes `v1.0.0`.
  - `vX.Y.Z`: Z = bugfix / minor improvements, Y = major feature / UI change,
    X = big refactor / massive change. A bunch of Y/Z stable → next X.
  - Both rc and final releases are published on GitHub Releases. **rc must be
    published as a normal release, NOT marked prerelease** (GitHub
    `/releases/latest` excludes prereleases and the in-app updater polls it).
  - Asset name must be exactly **`app-release.apk`** (`gh release create`
    renames an uploaded file to the local filename — copy the APK to
    `/tmp/app-release.apk` first!).
  - Publish from the Mac: `gh release create v1.0.0 /tmp/app-release.apk
    --repo rzbdz/JMusic-TV --title "JMusic TV v1.0.0" --notes-file notes.md --latest`.
  - **Do NOT publish upstream `v3.x` tags** into rzbdz/JMusic-TV: 3.x sorts
    above `1.0.0-rc.N` and would confuse the updater (`v1.0.0` is the TV line).
- Deployment is now **in-app update** (user asked: no more adb): the app checks
  `api.github.com/repos/rzbdz/JMusic-TV/releases/latest`, Settings → 关于 →
  检查更新 (or `updater.dart` auto-check) downloads `app-release.apk` and hands
  it to the system installer. adb install is only a fallback for dev.
  - Known UX bug to fix in a later rc: when the check fails (403 / timeout),
    `lib/pages/settings.dart _check()` shows "当前已是最新版本" (up to date)
    instead of a failure toast. Distinguish `found == null` (failed) from
    `false` (up to date).
  - GitHub unauthenticated API is 60 req/h; a 403 from rate limit or a network
    access failure from the TV is possible — retry / better error text.
- Pages: push to `main` touching `site/**` triggers `.github/workflows/pages.yml`
  (Deploy Site). Static site in `site/index.html` + `site/assets/` (screenshots
  in `site/assets/shots/`). Repo homepage/description also point to Pages.

## 5. State at handover (v1.0.0, commit `e9dd072` on `main`)

- TV has r16 = `v1.0.0` installed (also installed via adb during the last
  session; `builds/app-release-v1.0.0.apk` on the Mac, `~/workspace/build-r16.apk`).
- GitHub Release `v1.0.0` (latest, normal release) exists with asset
  `app-release.apk` (40270707 bytes, r16 build).
- Pages deployed from `3ec4ff1` (site changes are the same in `e9dd072`).
- About page on TV: title `JMusic-TV`, rows `TV 版本 v1.0.0`, `YesPlayMusic
  版本 v3.1.2`, GitHub, 官网, 检查更新. Plugins work again (they check
  `pluginHostVersion = 3.1.2`). Lyrics load fine.
- Working tree on xps15 is clean; branch `applemusic-minic-pixellevel` ==
  `main` == `origin/main` == `e9dd072`.

## 6. What v1.0.0 contains (the big r11 batch)

Everything committed in `3ec4ff1` (+ `651b57a` version split, `e9dd072` About):
- **Word-synced karaoke lyrics** (core feature): per-word sweep using
  `LyricLine.words` (`NpLyricWord`, `_wordTargets`/`_wordSweepFor` in
  `lib/tv/np/np_lyrics.dart`), linear fallback on text mismatch; smooth
  frame-extrapolated clock that freezes on pause; word timings from plugin
  YRC/TTML/enhanced LRC; `AppState.hasWordSyncLyrics`.
- **Online word-sync enrichment** (`lib/lyrics/word_sync.dart`, ~1000 lines,
  `test/lyrics/word_sync_test.dart` 31 tests): when the plugin lyrics have no
  word timing, looks up AMLL TTML DB (by NetEase song id) → lrc.red → lrcmux;
  cache + negative cache in `supportDir()/word_sync_cache.json` (30-day TTL,
  200 entries); `kEnableOnlineWordSync` flag; discards results that don't
  align (< half lines); attaches words, notifies. **TODO/risk**: lrc.red
  terms require showing a credit/link "Lyrics from lrc.red" where data is
  shown — `kLrcRedCredit` const exists but is NOT yet rendered in the UI.
  No global rate-limit/backoff for lrc.red/lrcmux (serial per track, cached).
- **TTML pill** (`NpTtmlTag`, key `tv-np-ttml`) on the artwork's bottom-right
  corner (inset 0.045 × visible cover side, height `(16×side/267).clamp(13,16)`,
  follows cover scale 1.0/0.95/0.91 via `_ttmlTagOnCover`), colours adaptive to
  `CoverPalette.dominant.computeLuminance()` (`NpTtmlTag.colorsFor`).
- **Prelude row**: before the first lyric line a `· · ·` karaoke row
  (`np-lyrics-prelude`) fills over `[0, firstStart]`, becomes the focal anchor,
  line 0 becomes a neighbour.
- **Borderless waterfall**: rest top = cover top + 1.5 × active line height
  (`NpLyricsView.restDropFactor = 1.5`, ≈211.4 px at 720p), overscan 400 px.
- **Lyrics motion**: `scrollMs = 380` (was 750), stagger table `[0,32,56,74,88]`,
  `emphasisDuration = 360 ms`, `pickMs = 240`, fade 420 ms.
- **Translation default**: ON only for Japanese/Korean lyrics (kana/Hangul),
  OFF for everything else (Chinese incl. Cantonese, English, others);
  per-track toggle resets on track change (`AppState.defaultLyricTranslationFor`).
- **Progress line colours** (`npProgressColors` in `lib/tv/np/np_controls.dart`):
  rest played `#CCD6E6` α .34, track white α .12; shown-unfocused .52/.16/labels
  .70; focused .96/.30/1.0.
- **INFO / MENU key on TV Now Playing** opens the floating single-track detail
  panel (`lib/tv/np/np_track_panel.dart`, `showTvTrackPanel` /
  `closeTvTrackPanel`, built from `trackMenu()` MenuSpec: play, play next,
  add to queue, like/unlike, add to playlist, go to album/artist, similar,
  song info, plugin items; sub-levels, D-pad focus, modal lease). Wired in
  `lib/main.dart` (`_overlayKey`, `onNpMenu`) and `lib/tv_input.dart`.
- **Position cache fix**: `TvNowPlaying.build` resyncs `_singing`/`_anchor`
  so the prelude appears when lyrics arrive at an unchanged position.
- **Docs**: `docs/tv-now-playing-state-machine.md` (updated), `CHANGELOG.md`
  (`v1.0.0-rc.1` section — should be renamed/extended to `v1.0.0` eventually),
  `docs/tv-release-versioning.md` (new), `docs/word-lyrics-research.md`
  (r11 status + roadmap section; the original research on WordByWord / AMLL /
  lrc.red / lrcmux / Unison is below it), README.md + README.en.md (GIF hero
  `docs/tv/shots/np-karaoke.gif`, screenshots `np-ttml.jpg`, `np-prelude.jpg`,
  `np-track-panel.jpg`, TTML credits section), `site/index.html` + `site/assets/shots/*`.
- **Tests**: `test/tv/np_lyrics_test.dart`, `test/tv/tv_now_playing_test.dart`,
  `test/tv/np_controls_test.dart`, `test/tv/np_track_panel_test.dart`,
  `test/lyrics/word_sync_test.dart`, `test/update/*`, `test/version_test.dart`.
  All pass; `flutter analyze` clean. (Pre-existing unrelated failures seen in
  `test/app/semantics_test.dart` — check whether they predate our changes if
  running the full suite.) NOTE: `test/tv/tv_now_playing_test.dart` has a
  `_LyricsSource` fixture and `open()` helper; when adding tests be careful
  `app.position = ...` only notifies if changed.

## 7. Backlog / known issues for the next rc cycles (DO NOT start without user asking)

1. **Forward skip still janks on cover**: `TvNowPlaying._warmUpcomingCovers`
   only pre-warms the next two tracks (`app.upNext`), so going BACK (previous
   track) has no warm cover and stutters. Pre-warm both previous and next
   covers (and on track change re-warm). User reported this on v1.0.
2. **Home page cards redesign (user request, exact spec)**:
   - "继续播放" card: title becomes `在播：<歌名>`, remove the artist from the
     card, keep artist as the small line under? — user wrote: "把《继续播放》的
     歌手去掉，继续播放标题改成：在播：歌名，下面就是歌手" (title "在播：歌名",
     artist line below), width shrink to **half** of current.
   - "心动模式" card: also shrink to **half** width.
   - Insert a small card between them: title **"回味喜欢"**, subtitle
     **"播放我的最爱"** (plays liked songs). Long-press/INFO key on it should
     float two buttons **《顺序》《随机》** with matching icons.
   - (Home also has 每日推荐 / 私人 FM cards — untouched.)
3. **Updater error toast**: distinguish failed check (HTTP 403 / network) from
   "up to date" in `lib/pages/settings.dart _check()`.
4. **lrc.red attribution**: render `kLrcRedCredit` (or a small credit line /
   link) somewhere where enriched lyrics are shown, to satisfy lrc.red terms.
   Consider rate limiting / 429 Retry-After handling for lrc.red and lrcmux.
5. **Unison / Better Lyrics** is not integrated (host unconfirmed from xps15).
   AMLL (by NetEase id) → lrc.red → lrcmux is live.
6. **TV browser**: user wanted a modern browser on the TV to download APKs
   from GitHub directly. Built-in `com.tcl.browser` is WebView 3.0.876 (Android
   5-era) — unusable; system WebView is Chrome 66. Plan: sideload **TV Bro**
   (`truefedex/tv-bro` GitHub releases; `tvbro-2.1.6-generic-geckoIncluded-armeabi-v7a.apk`
   for Android 7+, or the 4 MB `generic-geckoExcluded` build that uses the
   system WebView). Download from the Mac was blocked/slow (partial file at
   `/tmp/tvbro/tvbro-2.1.6-v7a.apk`, ~24 MB of 152 MB — not usable); try from
   xps15 or a mirror (`https://ghproxy.net/https://github.com/...`). Then
   `adb install`. Not done — optional convenience only.
7. `CHANGELOG.md` still labels the release `v1.0.0-rc.1`; rename to `v1.0.0`
   when touching docs next.
8. `lib/update/update_check.dart` and `lib/updater.dart` duplicate release
   fetching (newer `update_check.dart` path vs older `updater.dart` path used
   by Settings → About); keep `compareVersionStrings`/`installedVersion` shared
   (already imported from `update_check.dart` by `updater.dart`).

## 8. Where things live (key files)

- TV Now Playing: `lib/tv/tv_now_playing.dart` (page, layout, keys, TTML tag,
  INFO panel hook via `TvInput.onNpMenu`), `lib/tv/np/np_lyrics.dart`
  (waterfall, karaoke, prelude, scroll/emphasis), `lib/tv/np/np_controls.dart`
  (buttons, progress line colours), `lib/tv/np/np_track_panel.dart` (INFO
  panel), `lib/tv/np/np_like_overlay.dart`, `np_heart.dart`, `np_cover.dart`,
  `np_backdrop.dart`, `np_karaoke_line.dart`.
- State/lyrics: `lib/state.dart` (`_parseLyrics`, `defaultLyricTranslationFor`,
  `_maybeEnrichWordSync`, `hasWordSyncLyrics`, `lyricIndex`/`lyricAnchorIndex`),
  `lib/data.dart` (`LyricLine` with `words`), `lib/lyrics/word_sync.dart`.
- Cover colours: `lib/cover_color.dart` (`CoverColors.instance.peek(id)`,
  `CoverTone` widget, `CoverPalette.dominant.computeLuminance()`).
- Keys (for tests/MCP): `tv-np-ttml`, `np-lyrics-prelude`, `np-lyric-N`,
  `np-karaoke-active`, `np-lyrics-active`, `np-lyrics-picked`,
  `tv-np-heart`, `tv-track-panel-row:<depth>/<index>`.
- Cover colour / prelude / word tests live in `test/tv/tv_now_playing_test.dart`;
  widget-only lyric tests in `test/tv/np_lyrics_test.dart`.

## 9. Useful verification commands

```bash
# on xps15
source ~/dev/env.sh && cd ~/workspace/yesmusic-tv
dart format lib test >/dev/null
flutter analyze
flutter test test/tv test/update test/lyrics test/version_test.dart
nohup bash /tmp/build_rc.sh <N> v1.0.0-rc.1 > /tmp/build_rc<N>.log 2>&1 &

# from Mac
scp xps15:workspace/build-r<N>.apk builds/app-release-rc1.apk
adb -s 192.168.31.234:5555 install -r builds/app-release-rc1.apk
adb -s 192.168.31.234:5555 shell am force-stop com.yesplaymusic.yesplaymusic
adb -s 192.168.31.234:5555 shell monkey -p com.yesplaymusic.yesplaymusic -c android.intent.category.LAUNCHER 1
```

Verify on TV with a word-synced song: Taylor Swift "Love Story" (plugin YRC,
TTML pill on cover), "Blank Space" (lrc.red/lrcmux fallback), or the NetEase
track 186016 "晴天" from AMLL (not playable on NetEase without rights — use a
playable track; 官恩娜《暗恋航空》 worked with a TTML pill). Pause a verse to
check the word sweep; seek to 1 s to check the `· · ·` prelude; press INFO
(MCP `press_key {'key':'info'}`) on Now Playing to check the track panel.
