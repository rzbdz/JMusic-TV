# TV Now Playing — Remote State Machine

This document is the source of truth for the remote (D-pad) interaction on the
full-screen TV Now Playing page (`lib/tv/tv_now_playing.dart`). Code and tests
must match the tables below.

## Philosophy

The Now Playing page is on screen ~99% of the time. The remote is used with one
hand, without looking at labels:

- **No controls visible = "listening mode"**: LEFT/RIGHT skip tracks, UP/DOWN
  walk the lyrics, OK pauses/plays and reveals the controls. Long OK no longer
  toggles playback — it starts the like gesture (below).
- **Controls visible = "operating mode"**: the buttons become the focus ring;
  LEFT/RIGHT navigate between buttons (long LEFT/RIGHT still skips); UP/DOWN
  follow the spatial layout top → bottom: the heart under the title
  (`HeartZone`) ↕ the button row ↕ the persistent bottom progress line
  (`ControlsScrubber`); **long OK anywhere = like / unlike** (the most common
  action besides play).

## Inputs

| Input | Events |
| :--- | :--- |
| `OK` (short) | OK key down + key up within `< 550 ms` |
| `OK` (long) | OK key held `>= 550 ms` (long LEFT/RIGHT skip; on OK a release between 550 ms and the like gate does nothing) |
| `OK` (like gate) | OK held continuously `>= 800 ms` (`tvLikeGate`) — in ANY state (controls hidden or shown): the like overlay fades in and the big heart starts tracing |
| `OK` (like fill) | like trace completing after another `2 s` (`tvLikeHold`, total `2.8 s`) while still held; the overlay then holds the completed state `350 ms` (`tvLikeOverlayHold`) and fades out over `220 ms` (`tvLikeOverlayOut`) |
| `LEFT` / `RIGHT` (short) | key down + key up (repeats swallowed) within `< 550 ms` |
| `LEFT` / `RIGHT` (long) | held `>= 550 ms` |
| `UP` / `DOWN` | key down (repeats allowed for lyric walk) |
| `BACK` | system back key |
| `MENU` / info | the remote MENU (info) key; in Now Playing it toggles the single-track detail panel floating over the page (see "MENU / info key (Now Playing)" below) |
| Pointer | tap/drag on the scrubber, tap on a button |

Global condition: `playing` (`AppState.playing`).
`exitHint`: r8 replaces the old on-page exit-hint line with a 1 s toast
driven by `TvBackController` in `main.dart` (`lib/tv_back.dart`); the page
itself keeps no exit-hint state any more (see "Exit hint" below).

## States

| State | Meaning |
| :--- | :--- |
| `Hidden` | No controls. A lyric selection cursor `sel` may be set (`null` or line index `k`). |
| `HeartZone` | Controls visible; focus is on the heart under the title (rounded-rectangle focus block around it). |
| `ControlsRow(i)` | Controls visible; focus is on button `i` of the button row. |
| `ControlsScrubber` | Controls visible; focus is on the persistent bottom progress line. |

Spatial order (controls visible), top → bottom:
`HeartZone` ↔ `ControlsRow(i)` ↔ `ControlsScrubber`. The outer edges
(heart ↑, scrubber ↓) stop — no wrap.

Plus orthogonal flags: `sel` (lyric pick, only non-null in `Hidden`; it
clears itself after 3 s without UP/DOWN or OK),
`exitHint`, `likeHold` (long-OK like gesture in progress: `gate` for the
first 800 ms — invisible; `fill` progress `0..1` for the next 2 s, drawn on
the big heart inside the like overlay), and the overlay itself
(`NpLikeOverlay`: dim scrim + circular frosted lens + big floating heart,
fading in over 180 ms and out over 220 ms).

### Button row order (left → right)

`mode` · `prev` · **`play/pause`** · `next` · `trans?` · `queue`

There is no like button in the row. The heart (`NpHeart`) lives under the
artwork, at the right end of the title block (thin `#F42850` outline when not
liked, solid `#F42850` when liked). It has two triggers: a short OK on
`HeartZone` (controls shown; tap with a pointer also works) toggles like
immediately with the burst, and the long-OK like gesture (hold OK ≥ 800 ms,
in any state) toggles like after the 2 s trace. While the overlay is up the
small heart is hidden.

- `mode` is the combined play-mode cycler: repeat off → repeat all → repeat
  one → shuffle → repeat off (its glyph follows the current mode).
- `queue` is always shown on TV (the host passes `onShowQueue`); the bare
  widget omits it when no host callback is given.

- `trans?` is present only when the current lyrics have translated lines.
- Initial focus when controls are revealed: `play/pause`.
- LEFT/RIGHT move focus within the row; at the row ends focus stays (no wrap:
  LEFT at first button stays, RIGHT at last stays). A left/right press never
  skips a track in this state (hold to skip).

## Transition table

### `Hidden`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `OK` short, `sel == null` | `ControlsRow(play)` | `togglePlay()` then show controls. If the result is paused, controls stay; if playing, controls auto-hide after 5 s. User's "stop and operate" gesture. |
| `OK` short, `sel == k` | `Hidden` | `seek(lines[k].start)`, clear `sel`. OK confirms the chosen lyric line. |
| `OK` held `>= 800 ms` (gate) | `Hidden` (overlay on) | **Like gesture** anywhere: the like overlay fades in (dim scrim + circular frosted lens + big floating heart; the small heart hides), any lyric pick drops and the exit toast clears; the big heart's trace runs `0 → 1` over the next 2 s — liking traces CLOCKWISE in red, unliking traces COUNTER-CLOCKWISE while the red fill drains and a bright RED stroke is erased counter-clockwise and the heart turns GREY (symmetric to liking). Playback is untouched. Release / arrow key / skip / track change / Back cancels (overlay fades out, no action). Completing while held → `toggleLike()` (red solid heart + burst on like; grey outline on unlike, no burst), overlay holds the result 350 ms then fades. |
| `OK` held `550 ms – 800 ms`, released | `Hidden` | Nothing (no play/pause toggle any more, pick untouched). |
| `LEFT` short/long | `Hidden` | `prev(restart: false)` once per press (repeats swallowed). |
| `RIGHT` short/long | `Hidden` | `next()` once per press. |
| `UP` | `Hidden` | Move `sel` to `max(sel-1, 0)` starting from `lyricAnchorIndex` when `sel == null`; no playback change. If no lyrics: ignored (swallowed). Restarts the 3 s pick timeout. While picked, the picked line becomes the viewport anchor (rounded pick backdrop + accent marker on it). |
| `DOWN` | `Hidden` | Move `sel` to `min(sel+1, last)`; same rules. Restarts the 3 s pick timeout. |
| Pick timeout (3 s) | `Hidden` | A pick left without OK/UP/DOWN for `tvLyricPickTimeout` (3 s) clears itself: `sel = null`, lyrics return to following playback. |
| `BACK` | `Hidden` | Leave the page (`handleBack`): if the exit-hint window is active → exit rule (see below, Android backgrounds the app); else `closeNowPlaying()`. |
| `MENU` / info | — | Toggle the single-track detail panel floating over Now Playing (`showTvTrackPanel` / `closeTvTrackPanel`, `lib/tv/np/np_track_panel.dart`). The page itself does not close and the controls state is unchanged; available in every state; handled by `TvInput.onNpMenu` while the page owns the D-pad. While the panel is open it owns the D-pad, OK and Back (the page's key handler does not see them). |
| Track change (auto/other) | `Hidden` | Clear `sel` (the exit toast, if up, is cleared by the like gesture / a pick, not by a track change). |

### `HeartZone`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `UP` | `HeartZone` | No-op at the top edge. |
| `DOWN` | `ControlsRow(i)` | Back to the button row (remembers the last focused button). |
| `LEFT` / `RIGHT` | `HeartZone` | No-op (no focus move, no seek, no skip). |
| `OK` short | `HeartZone` | `toggleLike()` with the burst on like. |
| `OK` held `>= 800 ms` (gate) | `HeartZone` (overlay on) | Same like gesture as anywhere (0.8 s gate → 2 s trace → toggle, 2.8 s total): liking red and clockwise, unliking grey and counter-clockwise. |
| `BACK` | `Hidden` | Hide controls. |

### `ControlsRow(i)`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `LEFT` short | `ControlsRow(max(i-1,0))` | Move focus. Long press (`>= 550 ms`) → `prev(restart:false)` and restore focus. |
| `RIGHT` short | `ControlsRow(min(i+1,last))` | Move focus. Long press → `next()`. |
| `UP` | `HeartZone` | Focus the heart under the title (rounded-rectangle focus block). |
| `DOWN` | `ControlsScrubber` | Focus the progress line (seek ±5 s with LEFT/RIGHT, hold = skip). |
| `OK` short | same state | Activate focused button: `play/pause` → `togglePlay()` (5 s auto-hide if now playing); `trans` → toggle translation; `mode` → cycle the play mode (repeat off → all → one → shuffle); `prev`/`next` skip; `queue` → open the queue sheet. |
| `OK` held `>= 550 ms`, released before 800 ms | same state | Nothing (no button activation, no like). |
| `OK` held `>= 800 ms` (gate) | same state (overlay on) | **Like gesture** starts: `likeHold` runs `0 → 1` over 2 s more in the overlay (dim scrim + circular frosted lens + big floating heart; the small heart hides). Liking traces CLOCKWISE in red and fills the red heart in; unliking traces COUNTER-CLOCKWISE in the neutral GREY palette while the grey solid drains. Release during the trace → cancel (overlay fades out, trace resets, no action). Completing 1.0 while still held → `toggleLike()` (red solid heart + burst on like; grey outline on unlike, no burst), overlay holds 350 ms then fades; the following key-up activates nothing. |
| Track change / focus change / zone change / skip / arrow key / Back mid-hold | — | Cancel the gesture (no like, no activation; the arrow press itself still does its normal job). |
| `BACK` | `Hidden` | Hide controls only; stay on the page. |
| Auto-hide | `Hidden` | 5 s with no input **while `playing`**; paused never auto-hides. Every key/tap restarts the timer. |

### `ControlsScrubber`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `LEFT` / `RIGHT` short | same state | Seek ∓ / ± 5 s (applied on key-up so a hold does not seek first). |
| `LEFT` / `RIGHT` long | same state | `prev(restart:false)` / `next()`. |
| `UP` | `ControlsRow(last)` | Back to the button row (remembers the last focused button). |
| `DOWN` | `ControlsScrubber` | No-op at the bottom edge. |
| `OK` short | same state | No-op. |
| `OK` long | same state | Same like gesture as `ControlsRow` (0.8 s gate → 2 s trace → toggle, 2.8 s total). |
| `BACK` | `Hidden` | Hide controls. |

## Auto-hide

- Armed only while `playing`; cancelled while paused.
- Starts when controls are shown in the playing state, and restarts on every key
  press, pointer interaction and playing-state transition.
- Never hides while a key is held down (the timer re-arms; the release restarts
  it) and never hides while a modal is above the page (`appModalDepth > 0`); it
  restarts when the modal closes.
- Example: playing → OK (pause, controls stay) → OK on play button (now playing)
  → 5 s later controls hide. Staying paused keeps the controls forever.

## Translation toggle

- Button `译` appears only when the current track has translated lyric lines.
- Default (r11): ON only for **Japanese / Korean** lyrics (kana or Hangul
  present); OFF for everything else (Chinese including Cantonese, English,
  other). The default is computed per track (`AppState.defaultLyricTranslationFor`)
  and never saved across tracks.
- The toggle applies to the **current track only**: `setLyricTranslation`
  pins ON/OFF for the playing track and the choice resets on every track
  change (`_resetLyricTranslationForTrack`).
- Display: translation line under the original, smaller and dimmer.

## Exit hint (home Back, r8: toast)

The under-artist exit-hint line is replaced (r8) by a **toast**; the page
itself no longer draws exit text.

- **First Back at the home root** (`tvLayout`, path `/home`, a queue exists):
  `main.dart handleBack()` opens Now Playing and shows the toast
  「再按返回退出」 (other languages: ja 「もう一度戻るで終了」, else
  `Press back again to exit`). The toast lasts **1 s**.
- **Second Back within 1 s** → the app exits (handler returns `false`; Android
  backgrounds the app) and the toast is dismissed.
- If **1 s passes** without another Back the toast disappears on its own and
  the app simply stays in Now Playing, in normal playback (no exit window
  remains). The next Back then returns to the home page as usual
  (`closeNowPlaying()`).
- **Normal entry** into Now Playing (rail cover, OK on a row, MCP, etc.) shows
  no toast and has no exit window: Back just closes Now Playing.
- The toast is shown only from the home-root Back path; any other input in Now
  Playing does not extend it. r8 removed the old `exitHint` / `tvExitHint`
  symbols: the toast is a plain app toast (`showToast(..., duration: 1 s)`)
  owned by `TvBackController` and rendered by the shell above Now Playing.

## MENU / info key (Now Playing)

- On the TV Now Playing page the remote **MENU / info** key toggles a
  single-track detail panel floating over the page
  (`lib/tv/np/np_track_panel.dart`, `showTvTrackPanel` /
  `closeTvTrackPanel`). Now Playing stays open underneath and its controls
  auto-hide is unchanged by the key itself; the key is available in every
  state. `TvInput` (bypassed mode) consumes the key and calls `onNpMenu`
  (`main.dart`), which closes the panel if open and otherwise opens it for
  `state.track`; the debug-overlay INFO toggle is skipped while Now Playing
  is open on TV.
- Panel contents come from `trackMenu(context, track)` (`lib/menus.dart`),
  the same spec the phone / desktop track menu uses: a header with cover,
  title, artist and album, then the flattened menu groups (Play, Play next,
  Add to queue, Like / Unlike, Add to playlist, Go to Album, Go to Artist,
  Play Similar, plugin items, Dislike, …) with group dividers, icons and
  check marks; async `spec.more` groups are merged in later (hidden ids are
  dropped) and errors are ignored.
- Items with a sub menu (`sub`, `subGroups`, `subLoad`) open a second level
  in the same panel: the list is replaced by the sub items with a first
  「back」 row labelled with the parent item (`subSplit` splits the first item
  off into its own group). This is how multiple artists and Add to playlist
  are presented. Activating the back row, or pressing Back / Escape, pops the
  sub level.
- Keys while the panel is open: `UP` / `DOWN` move focus between rows (focus
  starts on the first row and is restored to the parent row when a sub level
  pops), `OK` activates the focused row, `BACK` / Escape closes the panel (or
  pops a sub level), `MENU` / info closes the panel. Pointer tap activates a
  row; tapping the scrim closes the panel. The panel is a `ModalFocusScope`
  and holds an `AppModalLease`, so the page's own key handler and the
  controls auto-hide timer do not receive D-pad / OK / Back while it is open;
  focus returns to where it was when the panel closes.
- A leaf item (Go to Album, Go to Artist, Play, Like, …) releases the panel
  (lease, overlay entry, focus restore) **before** running its `onTap`, so
  navigation through `app.open(albumRoute)` / `app.open(artistRoute)` closes
  Now Playing and pushes the page as usual. `main.dart` checks
  `closeTvTrackPanel()` in `handleBack()` ahead of `closeMenu()`, and the
  `TvBackController` still reports `closeOverlays: false` because the panel
  is handled there directly.
- The panel keeps showing the track it was opened for if the playing track
  changes while it is open (a track change does not close or re-target it).

## Visual states

The page is assembled from the `lib/tv/np/*` widgets (visuals fused from
am_atv, MIT — see `THIRD_PARTY_NOTICES.md`); the state machine above stays
ours.

- **Background** (`NpBackdrop`): the cover sampled at 96 px, box-blurred
  (3 × box r=10, ≈ σ 6 px at 96 px) and tone-mapped (desaturate 45 %, darken
  to 28 %, lift to ≥ 45) — am_atv's `rememberBlurredBackdrop` recipe — drawn
  full-screen as a 96 px bitmap (no live blur, no `BackdropFilter`, no
  gradient wash), with a subtle bottom vignette (transparent → black α 0.45
  over the bottom 35 %) for the progress line. Track changes debounce 300 ms
  and crossfade 700 ms (instant under `reduceMotion`); a flat placeholder
  (`#5B596C`) shows until the first bitmap resolves; static LRU cache of 8.
- **Content margin**: `edgeX = max(w × 0.10, 2/3 × artworkTopAtRest)` clamped
  96–220 px (128 px at 1280×720) for the artwork column. The lyric viewport
  spans the right half to the right edge: left = `max(w × 0.47, cover right
  edge + 98) − 14` (587.6 px at 1280×720; the 14 px is the view's inner text
  padding, so the text ink starts at ≈ 601.6 px — the reference's 0.47 × w),
  right inset = `(w × 0.065).clamp(52, 80)` (80 px at 1280×720), full height.
  The progress-line elapsed / remaining labels are flush with the screen
  edges instead (16 px, 6 px above the line).
- **Three close cover scales, centre-scaled** (`tvControlsShownScale` 0.95,
  `tvControlsPausedScale` 0.91; `NpCoverArt`):
  1. **At rest** (controls hidden + playing): scale **1.0** — the largest
     cover, filling its slot anchored at the lyric baseline. Paused without
     the controls (e.g. paused from the phone) is **0.91** too.
  2. **Paused** (controls shown or not): scale **0.91** — the minimum, only a
     little under (1).
  3. **Controls shown + playing** (the 5 s auto-hide window): scale **0.95** —
     slightly smaller than rest, a touch larger than paused.
  The cover is drawn centred in a fixed slot (`edgeX`, `lyricsTop`, side =
  the rest column width) and scales from its centre over 300 ms decelerate
  `1 − (1 − t)^2.4` (am_atv; the title row's tween uses the same curve;
  `NpCoverArt` keeps `AnimationBehavior.preserve`, so it still animates on
  TV even under `reduceMotion` and when the system reports animations
  disabled). Cover tracks crossfade 360 ms (also preserve). The title, artist
  and heart scale and shift
  with it; the boxes are calibrated on level (3), and (2) shares the exact
  same box geometry (`sBox = 0.95`) — boxes never move between (2) and (3).
  Long (two-line) titles shrink the whole left column slot in small steps so
  the button slot keeps ≥ 28 px clear of the labels. Artwork: rounded
  rectangle, radius = slot × 0.04 (15 px at 720p, clamped 10–24), drop shadow
  blur = slot × 0.08, offset y = slot × 0.035, and a white α .08 inner
  hairline.
- **Title block** under the cover: title (w800, Inter wide, 1–2 lines, drop
  shadow), artist (w600, 72 % white) with the animated **now-playing band
  indicator** (`NpBandIndicator`, 0.8 × artist size, ≈ 7 px right of the
  artist; a 3-bar synthetic rhythm while playing, decaying to rest height on
  pause — three round dots; static under `reduceMotion`, no ticker there),
  Title and artist start **flush with the cover's left edge**; the whole row
  starts at the scaled column's left edge and shifts with the cover. (No exit
  hint line under the artist: r8 shows a toast instead, see above.)
- **Heart** (`NpHeart`): right end of the title row, right edge flush with
  the (scaled) column's right edge, centred on the title line, side = title
  size × 1.15 (vector heart ≈ 0.92 × 0.86 of its box), no disc, ring or
  background when unfocused. Resting = thin outline `#F42850` (α 0.90,
  stroke `max(1.6, size × 0.062)`); liked = solid `#F42850`. **HeartZone
  focus** (controls shown + UP): a rounded-rectangle focus block around the
  heart (6 px padding, radius 10, 2 px accent border, 16 % accent tint,
  140 ms fade, preserve) — the same language as the rail / tab highlight. A
  like landing plays a 520 ms burst (ring + eight petals to ≈ 1.6 × the heart
  box, painted outside the box, never clipped). Tap toggles like immediately.
  The small heart under the title stays the red palette (`#F42850`); the grey
  palette below is only used by the big heart of the unlike overlay gesture.
- **Like overlay** (`NpLikeOverlay`, `lib/tv/np/np_like_overlay.dart`): shown
  only during / just after the long-OK like gesture, above everything.
  Full-screen mild dim scrim (`#000000` α 0x59 / 0.35 × appear), a centred
  circular frosted lens (diameter = `(h × 0.6).clamp(260, 460)` — 432 px at
  720p — `ClipOval` + real-time `BackdropFilter` Gaussian σ 28 over the page,
  white tint α 0.06, 1.5 px white ring α 0.12) and a centred big floating
  heart (≈ 200 px, `NpHeartPainter` with `trace` = raw gesture progress,
  `clockwise: !liked`, `grey: true` for the whole unliking gesture). The whole overlay fades / scales in 0.86 → 1.0
  easeOutCubic over 180 ms (`AnimationBehavior.preserve`; it deliberately
  ignores `reduceMotion` — it is a user-initiated gesture). Liking (current
  state unliked) traces CLOCKWISE in RED (`#FF2442` trace / `#F42850` fill)
  and fills the heart in; unliking (current state liked) traces
  COUNTER-CLOCKWISE in the neutral GREY palette — outline `#9A9AA2`, trace
  `#D0D0D6`, solid fill `#8E8E96`, no red, no burst — while the grey solid
  drains into the grey resting outline. On completion the heart shows the new
  state (red solid + burst when liking; grey outline when unliking) for 350 ms,
  then the overlay fades out 220 ms; the small heart underneath is hidden
  (`Opacity` 1 − appear) the whole time it is visible. Mounted only
  while visible, so it never ticks at rest.
- **Buttons** (`NpControlButton` inside `NpChromeFade`): the row stays
  mounted in a permanent slot under the title/artist at the controls-shown
  geometry and fades in 280 ms / out 360 ms `Cubic(0.39, 0.575, 0.565, 1)`
  (preserve, so it still runs on TV under `reduceMotion`; hidden →
  `IgnorePointer`).
  Rounded squares (play 1.15× larger), corner radius `0.22 × size` (always
  tighter than the artwork's); the row spans exactly the (scaled) column
  width (`spaceBetween`, first/last button edges == column edges): five
  regular buttons + the 1.15× play button + five 0.16× gaps fill the
  six-button case (`column / 6.95`). Unfocused = white α .14 (α .22 when
  `active` — shuffle / translation on; hover α .20) with a white glyph;
  focused = solid white with a dark glyph (`#141416`), 1.07 scale-up over
  140 ms, press 0.972 over 80 ms (both preserve, so they animate on TV even
  under `reduceMotion`); the glyph is 0.46 × size (0.54 × for
  play); no tray, no mask.
- **Progress line** (`NpProgressLine`): one persistent edge-to-edge line at
  the bottom that blends into the backdrop at rest (r11 `npProgressColors`):
  rest played cool grey `#CCD6E6` α 0.34, track white α 0.12; controls
  shown- unfocused played α 0.52, track 0.16, labels white α 0.70; focused
  (scrubber) played solid white α 0.96, track 0.30, labels 1.0, white thumb —
  visible but never loud. When the controls are shown it gains elapsed /
  remaining (`−`, U+2212) labels 16 px from the screen edges, 6 px above the
  line, and accepts tap/drag seeking (preview while dragging, seek on
  release). Focused (scrubber): 150 ms tween to a 7 px capsule lifted 10 px
  off the bottom edge, a 14 px white thumb at the playhead (≥ 4 px above the
  bottom edge) and brighter labels / track. No second, overlay progress bar.
- **Lyrics** (`NpLyricsView`): a **borderless waterfall** — the viewport is
  the full height of the right half (hard clip to the screen); all rows are
  laid out in one contiguous column in pixel coordinates, so historical lines
  above the current one stay built and scroll continuously off the top edge
  while upcoming lines continue past the bottom edge (no row ever pops in or
  out at the edge). The **anchor** (the sung line, or line 0 before the first
  timestamp; the picked line while a pick is active) sits at rest at
  `cover top + 1.5 × active line height` (117.65 + 93.74 = 211.39 px at
  720p; r11 moved it from 0.5 so a half line of history is cut by the top
  edge and the next lines still reach the bottom edge — borderless on both
  sides); a pick centres the picked row at 50 % of the view height. Only rows
  within ±8 of the anchor plus a 400 px overscan are built (enough for the
  full 720 px height at the lower rest position). Type: active main `(h × 0.070).clamp(38, 60)` (50.4 px
  at 720p, w800, line height 1.24, letter spacing 0.25, α 0.96); neighbours
  × **0.85** (42.8 px, w700, α 0.40 at distance 1 → 0.34 / 0.30 / 0.27 /
  0.25 / 0.24 further out); translation under the original: active × 0.70
  (α 0.70), neighbours × 0.70 of the neighbour size (α ≤ 0.40), 5 px gap;
  row gap `(h × 0.068).clamp(32, 64)` (49 px at 720p). Multi-line rows wrap
  (up to 4 lines, no ellipsis). Text shadow: `#000000` α 0.25, blur 4,
  offset (0, 1) — lighter than the title's.
  - **Blur**: non-current rows are blurred stepwise by distance from the
    anchor — nearest σ = neighbour size × `tvLyricBlurFactor` (0.03 ≈ 1.29 px
    at 720p), then ×1.7 / ×2.4 / ×3, capped at 3 px; the anchor and the
    singing line are crisp. Static per-row `ImageFiltered`, no blur
    animation.
  - **Motion** (all `AnimationBehavior.preserve`): when the anchor changes
    every row FLIPs from its old screen position to the new one over 750 ms
    `Cubic(0.4, 0.1, 0, 1)`, rows below the new anchor stagger 0 / 65 / 114 /
    146 / 163 ms by distance, rows above start immediately; jumps of more
    than 2 lines snap. A pick change (UP/DOWN) runs a plain 240 ms tween
    without stagger. The anchor line scales 0.98 → 1.0 over 650 ms
    (top-left pivot).
  - **Fades**: `ShaderMask` (`BlendMode.dstIn`): top 3 % transparent →
    opaque; bottom 24 % (controls shown) ↔ 10 % (hidden), animated 420 ms.
  - **Pick**: the picked line is the anchor (crisp, bright) with a rounded
    backdrop (white α .17, radius 16, ±8 px vertical) and the 5 px accent
    marker at the left.
  - **Karaoke fill (r11)**: the active row (the singing line, the anchor
    line while its cue still fills through an interlude, or the prelude row)
    is drawn as a dim base with a bright sweep:
    - **Per-word timing** when the row carries word timings (`NpLyricWord`
      from YRC / TTML / enhanced LRC — `LyricLine.words`) and the main text
      is the original: `_wordTargets` maps each word to its cumulative
      x-fraction of the paragraph (via `TextPainter` selection boxes) and
      `_wordSweepFor` fills each word over its own `start..end` (holding
      through gaps; before the first word 0, after the last word the last
      target). If the word text does not concatenate to the displayed text
      the fill falls back to a linear sweep over the cue.
    - **Linear fallback** without word timing: `(position − cueStart) /
      (cueEnd − cueStart)` clamped 0..1.
    - The fill is driven by an extrapolated frame clock (`AppState.pos`
      samples at ~10 Hz re-anchored each sample, advanced by vsync frame
      timestamps through post-frame callbacks, no ticker at rest) and freezes
      while paused.
  - **Prelude (r11)**: before the first lyric line (`singing < 0`,
    `anchor < 0`, first line `startMs > 0`, not picking, karaoke on) a
    focal `· · ·` row (`NpLyricsView.preludeText`, key `np-lyrics-prelude`)
    takes the anchor slot at the rest position and fills left → right
    linearly over `[0, firstLine.startMs]`; the lyric rows shift one slot
    down (line 0 becomes a regular neighbour row).
  - **TTML tag (r11)**: when the track has word-synced lyrics
    (`AppState.hasWordSyncLyrics`) a small glass pill `TTML`
    (`NpTtmlTag`, key `tv-np-ttml`) floats on the artwork's **bottom-right
    corner**: inset = visible cover side × 0.045, height
    `(16 × visibleSide / 267).clamp(13, 16)`, positioned from the scaled
    cover geometry (`sContent` 1.0 / 0.95 / 0.91) so it tracks the corner
    while the cover scales. It is no longer under the heart.
- `reduceMotion` (TV default): `NpCoverArt`'s 300 ms scale and 360 ms
  crossfade, `NpChromeFade`, `NpControlButton` focus/press and
  `NpProgressLine`'s 150 ms focus grow use `AnimationBehavior.preserve` and
  ignore `reduceMotion`, so these cheap transform/opacity tweens still play
  on TV (and when the system reports animations disabled). `NpBackdrop`'s
  700 ms crossfade stays instant, the band indicator is static (no ticker),
  and the title-row tween collapses; the lyric FLIP scroll / emphasis / fade
  controllers, the heart focus block, the like overlay fade and the like
  trace / burst also use `AnimationBehavior.preserve` so they still play in
  full even when the system reports animations disabled. The like-gesture
  timers are timer-based, independent of animation status. `RepaintBoundary`
  isolates the backdrop, cover, title row, controls slot, lyric viewport and
  the progress line (whose `pos` notifier ticks ~10×/s while playing) so a
  tick repaints only the progress line.

## Walkthroughs

1. **Browsing tracks**: Hidden → RIGHT ×3 → next track each time. OK → pauses and
   shows controls. OK again on play → resumes; 5 s later controls hide.
2. **Pause and pick a song**: playing → OK (paused, controls shown, play focused)
   → LEFT to prev / RIGHT to next → OK on the desired row → OK plays, or wait
   (still paused, controls stay).
3. **Like while paused** (or playing, or with the controls hidden): hold OK
   800 ms (nothing visible during the gate) → the like overlay fades in: dim
   scrim, circular frosted lens over the page, big heart floating in the
   centre, small heart hidden → over 2 s the big heart's edge traces from dim
   red to bright red CLOCKWISE for liking (COUNTER-CLOCKWISE in grey for
   unliking),
   then the heart turns solid with a burst: like toggled. The overlay holds
   350 ms and fades. A short press still just activates the focused control
   (heart: toggle like immediately); releasing between 0.55 s and 0.8 s does
   nothing; tapping the heart toggles immediately; with the controls shown,
   UP focuses the heart (rounded-rectangle focus block) and OK toggles it
   without waiting for the long press.
4. **Jump to a lyric**: Hidden → UP/DOWN to select a line (cursor) → OK seeks.
   LEFT/RIGHT instead cancels selection and skips.
5. **Exit from home**: home → BACK → Now Playing opens and a toast
   「再按返回退出」 appears for 1 s → BACK within that 1 s exits the app; if
   the toast has already gone the app stays in normal playback and the next
   BACK returns to the home page. Entering Now Playing normally shows no toast.
