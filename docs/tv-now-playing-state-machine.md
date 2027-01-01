# TV Now Playing — Remote State Machine

This document is the source of truth for the remote (D-pad) interaction on the
full-screen TV Now Playing page (`lib/tv/tv_now_playing.dart`). Code and tests
must match the tables below.

## Philosophy

The Now Playing page is on screen ~99% of the time. The remote is used with one
hand, without looking at labels:

- **No controls visible = "listening mode"**: LEFT/RIGHT skip tracks, UP/DOWN
  walk the lyrics, OK pauses/plays and reveals the controls, long OK pauses/plays.
- **Controls visible = "operating mode"**: the buttons become the focus ring;
  LEFT/RIGHT navigate between buttons (long LEFT/RIGHT still skips); UP/DOWN
  move focus between the button row and the persistent bottom progress line;
  **long OK anywhere = like / unlike** (the most common action besides play).

## Inputs

| Input | Events |
| :--- | :--- |
| `OK` (short) | OK key down + key up within `< 550 ms` |
| `OK` (long) | OK key held `>= 550 ms` |
| `OK` (like gate) | with the controls shown, OK held continuously `>= 1 s` (`tvLikeGate`) — starts the like trace on the heart |
| `OK` (like fill) | like trace completing after another `2 s` (`tvLikeHold`, total `3 s`) while still held |
| `LEFT` / `RIGHT` (short) | key down + key up (repeats swallowed) within `< 550 ms` |
| `LEFT` / `RIGHT` (long) | held `>= 550 ms` |
| `UP` / `DOWN` | key down (repeats allowed for lyric walk) |
| `BACK` | system back key |
| Pointer | tap/drag on the scrubber, tap on a button |

Global condition: `playing` (`AppState.playing`).
`exitHint`: boolean set by `main.dart` when Back from the home root opened the
page ("press back again to exit").

## States

| State | Meaning |
| :--- | :--- |
| `Hidden` | No controls. A lyric selection cursor `sel` may be set (`null` or line index `k`). |
| `ControlsRow(i)` | Controls visible; focus is on button `i` of the button row. |
| `ControlsScrubber` | Controls visible; focus is on the persistent bottom progress line. |

Plus orthogonal flags: `sel` (lyric pick, only non-null in `Hidden`; it
clears itself after 3 s without UP/DOWN or OK),
`exitHint`, `likeHold` (long-OK like gesture in progress: `gate` for the
first 1 s — invisible; `fill` progress `0..1` for the next 2 s, shown on the
heart under the artwork).

### Button row order (left → right)

`mode` · `prev` · **`play/pause`** · `next` · `trans?` · `queue`

There is no like button in the row. The heart (`NpHeart`) lives under the
artwork, at the right end of the title block (thin `#F42850` outline when not
liked, solid `#F42850` when liked); it is not remote-focusable — tap it with
a pointer to toggle like (with the burst), or use the long-OK like gesture
(bright `#FF2442` trace).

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
| `OK` long | `Hidden` | `togglePlay()`, drop a lyric pick. Quick pause without pulling up the UI. |
| `LEFT` short/long | `Hidden` | `prev(restart: false)` once per press (repeats swallowed). |
| `RIGHT` short/long | `Hidden` | `next()` once per press. |
| `UP` | `Hidden` | Move `sel` to `max(sel-1, 0)` starting from `lyricAnchorIndex` when `sel == null`; no playback change. If no lyrics: ignored (swallowed). Restarts the 3 s pick timeout. While picked, the picked line becomes the viewport anchor (rounded pick backdrop + accent marker on it). |
| `DOWN` | `Hidden` | Move `sel` to `min(sel+1, last)`; same rules. Restarts the 3 s pick timeout. |
| Pick timeout (3 s) | `Hidden` | A pick left without OK/UP/DOWN for `tvLyricPickTimeout` (3 s) clears itself: `sel = null`, lyrics return to following playback. |
| `BACK` | `Hidden` | Leave the page (`handleBack`): if `exitHint` → 3 s exit rule (see below); else `closeNowPlaying()`. |
| Track change (auto/other) | `Hidden` | Clear `sel`, clear `exitHint`. |

### `ControlsRow(i)`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `LEFT` short | `ControlsRow(max(i-1,0))` | Move focus. Long press (`>= 550 ms`) → `prev(restart:false)` and restore focus. |
| `RIGHT` short | `ControlsRow(min(i+1,last))` | Move focus. Long press → `next()`. |
| `UP` | `ControlsScrubber` | Focus the progress line (seek ±5 s with LEFT/RIGHT, hold = skip). |
| `DOWN` | `ControlsRow(i)` | No-op at the bottom edge. |
| `OK` short | same state | Activate focused button: `play/pause` → `togglePlay()` (5 s auto-hide if now playing); `trans` → toggle translation; `mode` → cycle the play mode (repeat off → all → one → shuffle); `prev`/`next` skip; `queue` → open the queue sheet. |
| `OK` held `>= 550 ms`, released before 1 s | same state | Nothing (no button activation, no like). |
| `OK` held `>= 1 s` (gate) | same state | **Like gesture** starts: `likeHold` runs `0 → 1` over 2 s more on the heart under the artwork — the heart itself is the indicator: its outline traces from dim red to bright red along the heart's edge from the bottom tip up (no outer ring/frame; on a liked track the bright stroke drains). Gate itself shows nothing. Release during the fill → cancel (trace resets, no action). Completing 1.0 while still held → `toggleLike()` (solid heart + burst on like; draining then outline on unlike); the following key-up activates nothing. |
| Track change / focus change / zone change / skip / Back mid-hold | — | Cancel the gesture (no like, no activation). |
| `BACK` | `Hidden` | Hide controls only; stay on the page. |
| Auto-hide | `Hidden` | 5 s with no input **while `playing`**; paused never auto-hides. Every key/tap restarts the timer. |

### `ControlsScrubber`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `LEFT` / `RIGHT` short | same state | Seek ∓ / ± 5 s (applied on key-up so a hold does not seek first). |
| `LEFT` / `RIGHT` long | same state | `prev(restart:false)` / `next()`. |
| `UP` | `ControlsScrubber` | No-op at the top edge. |
| `DOWN` | `ControlsRow(last)` | Back to the button row (remembers the last focused button). |
| `OK` short | same state | No-op. |
| `OK` long | same state | Same like gesture as `ControlsRow` (1 s gate → 2 s trace → toggle, 3 s total). |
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
- Default: English lyrics → translation off; any other language → on. Explicit
  user choice persists (`AppState.lyricTranslation`).
- Display: translation line under the original, smaller and dimmer.

## Exit hint (home Back)

- `showTvExitHint()` sets `exitHint = true` and hides controls / clears `sel`.
- `main.dart handleBack()`: at the home root, Back calls `state.openNowPlaying()`
  + `showTvExitHint()` and remembers the deadline (`now + 3 s`). The next Back:
  - within 3 s → `hideTvExitHint()`, return `false` (Android backgrounds the app);
  - after 3 s → just close Now Playing.
- Hint text under the artist: zh 「再按下返回退出」, ja 「もう一度戻るで終了」,
  otherwise `Press back again to exit`.
- Cleared by: showing or hiding the controls, picking/seeking a lyric,
  long OK at rest, LEFT/RIGHT skipping a track, track change (auto or other),
  leaving the page — and by the app when the 3 s window expires (the page
  just renders `tvExitHint`, so it disappears with the notifier).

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
  spans the right half to the right edge: left = `max(w × 0.43, edgeX + slot
  + gap)` (560 px at 1280×720), right inset = `(w × 0.065).clamp(52, 80)`
  (80 px at 1280×720), full height. The progress-line elapsed / remaining
  labels are flush with the screen edges instead (16 px, 6 px above the
  line).
- **Three close cover scales, centre-scaled** (`tvControlsShownScale` 0.95,
  `tvControlsPausedScale` 0.91; `NpCoverArt`):
  1. **At rest** (controls hidden, playing or paused): scale **1.0** — the
     largest cover, filling its slot anchored at the lyric baseline.
  2. **Controls shown + paused**: scale **0.91** — the minimum, only a little
     under (1).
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
  artist; a 3-bar synthetic rhythm while playing, decaying to rest dashes on
  pause, static under `reduceMotion`, no ticker there), and the exit hint.
  Title, artist and hint start **flush with the cover's left edge**; the
  whole row starts at the scaled column's left edge and shifts with the
  cover.
- **Heart** (`NpHeart`): right end of the title row, right edge flush with
  the (scaled) column's right edge, centred on the title line, side = title
  size × 1.15 (vector heart ≈ 0.92 × 0.86 of its box), no disc, ring or
  background. Resting = thin outline `#F42850` (α 0.90, stroke
  `max(1.3, size × 0.05)`); liked = solid `#F42850`. During the long-OK like
  gesture the heart is the indicator: the raw gesture progress 0 → 1 is
  passed as `trace` — liking dims the outline to α 0.30 while a bright
  `#FF2442` stroke sweeps from the bottom tip around the edge; unliking
  fades the solid out while the same trace sweeps. A like landing plays a
  520 ms burst (ring + eight petals to ≈ 1.6 × the heart box, painted outside
  the box, never clipped). Tap toggles like immediately.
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
  the bottom (track white α .15, played white α .90). When the controls are
  shown it gains elapsed / remaining (`−`, U+2212) labels 16 px from the
  screen edges, 6 px above the line, and accepts tap/drag seeking (preview
  while dragging, seek on release). Focused (scrubber): 150 ms tween to a
  7 px capsule lifted 10 px off the bottom edge, a 14 px white thumb at the
  playhead (≥ 4 px above the bottom edge) and brighter labels / track. No
  second, overlay progress bar.
- **Lyrics** (`NpLyricsView`): the viewport is the full height of the right
  half. The **anchor** (the sung line, or line 0 before the first timestamp;
  the picked line while a pick is active) sits at **26 % of the view height**
  from the top (187.2 px at 720p), with past lines scrolled up above it and
  upcoming lines below; only rows within ±8 of the anchor and the viewport
  (plus 180 px overscan) are built. Type: active main `(h × 0.070).clamp(38,
  60)` (50.4 px at 720p, w800, line height 1.24, letter spacing 0.25, α
  0.96); neighbours × 0.64 (32.3 px, w700, α 0.42 at distance 1 → 0.34 / 0.28
  / 0.25 / 0.22 / 0.20 further out); translation under the original: active ×
  0.62 (α 0.70), neighbours × 0.70 of the neighbour size (α ≤ 0.40), 5 px gap;
  row gap `(h × 0.0333).clamp(16, 32)` (24 px at 720p). Multi-line rows wrap
  (up to 4 lines, no ellipsis).
  - **Blur**: non-current rows are blurred stepwise by distance from the
    anchor — nearest σ = neighbour size × `tvLyricBlurFactor` (0.03 ≈ 0.97 px
    at 720p, our old level), then ×1.7 / ×2.4 / ×3, capped at 3 px; the
    anchor and the singing line are crisp. Static per-row `ImageFiltered`,
    no blur animation.
  - **Motion** (all `AnimationBehavior.preserve`): when the anchor changes
    every row FLIPs from its old screen position to the new one over 750 ms
    `Cubic(0.4, 0.1, 0, 1)`, rows below the new anchor stagger 0 / 65 / 114 /
    146 / 163 ms by distance, rows above start immediately; jumps of more
    than 2 lines snap. A pick change (UP/DOWN) runs a plain 240 ms tween
    without stagger. The anchor line scales 0.98 → 1.0 over 650 ms
    (top-left pivot).
  - **Fades**: `ShaderMask` (`BlendMode.dstIn`): top 9 % transparent → opaque;
    bottom 24 % (controls shown) ↔ 14 % (hidden), animated 420 ms.
  - **Pick**: the picked line is the anchor (crisp, bright) with a rounded
    backdrop (white α .17, radius 16, ±8 px vertical) and the 5 px accent
    marker at the left.
- `reduceMotion` (TV default): `NpCoverArt`'s 300 ms scale and 360 ms
  crossfade, `NpChromeFade`, `NpControlButton` focus/press and
  `NpProgressLine`'s 150 ms focus grow use `AnimationBehavior.preserve` and
  ignore `reduceMotion`, so these cheap transform/opacity tweens still play
  on TV (and when the system reports animations disabled). `NpBackdrop`'s
  700 ms crossfade stays instant, the band indicator is static (no ticker),
  and the title-row tween collapses; the lyric FLIP scroll / emphasis / fade
  controllers and the like trace and burst also use
  `AnimationBehavior.preserve` so they still play in full even when the
  system reports animations disabled. The like-gesture timers are
  timer-based, independent of animation status.

## Walkthroughs

1. **Browsing tracks**: Hidden → RIGHT ×3 → next track each time. OK → pauses and
   shows controls. OK again on play → resumes; 5 s later controls hide.
2. **Pause and pick a song**: playing → OK (paused, controls shown, play focused)
   → LEFT to prev / RIGHT to next → OK on the desired row → OK plays, or wait
   (still paused, controls stay).
3. **Like while paused**: controls shown → hold OK 1 s (nothing visible) + 2 s
   more → the heart under the artwork traces from dim red to bright red along
   its edge, then turns solid with a burst: like toggled. Hold again to
   unlike (the trace drains). A short press still just activates the focused
   button; releasing between 0.55 s and 1 s does nothing; tapping the heart
   toggles immediately.
4. **Jump to a lyric**: Hidden → UP/DOWN to select a line (cursor) → OK seeks.
   LEFT/RIGHT instead cancels selection and skips.
5. **Exit from home**: home → BACK → Now Playing opens with gray hint under the
   cover → BACK within 3 s exits; later it just closes Now Playing.
