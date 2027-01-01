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

There is no like button in the row. The heart lives under the artwork, at the
right end of the title block (outline red when not liked, solid red when
liked); it is not remote-focusable — tap it with a pointer to toggle like
(with the burst), or use the long-OK like gesture.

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
| `UP` | `Hidden` | Move `sel` to `max(sel-1, 0)` starting from `lyricAnchorIndex` when `sel == null`; no playback change. If no lyrics: ignored (swallowed). Restarts the 3 s pick timeout. While picked, the lyric window centres on the pick. |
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

- Content margin: `edgeX = max(w × 0.10, 2/3 × artworkTopAtRest)` clamped
  96–220 px (128 px at 1280×720) for the artwork column and the lyrics
  column's right edge — the artwork is inset at least 2/3 of its top margin
  from the left edge. The progress-line elapsed / remaining labels are flush
  with the screen edges instead (16 px margin).
- **Three close cover scales, centre-scaled** (`tvControlsShownScale` 0.95,
  `tvControlsPausedScale` 0.91):
  1. **At rest** (controls hidden, playing or paused): scale **1.0** — the
     largest cover, filling its slot anchored at the lyric baseline.
  2. **Controls shown + paused**: scale **0.91** — the minimum, only a little
     under (1).
  3. **Controls shown + playing** (the 5 s auto-hide window): scale **0.95** —
     slightly smaller than rest, a touch larger than paused.
  The cover is drawn centred in a fixed slot (`edgeX`, `lyricsTop`, side =
  the rest column width), so its centre never moves. The title, artist and
  heart scale and shift with it (the title row's left edge and top are
  derived from the same blend). The layout is calibrated on level (3) — the
  title/artist block and the permanent button-row slot fit above the
  labels in that geometry; (2) shares the exact same box geometry
  (`sBox = 0.95`), so boxes never move between (2) and (3) — only the cover,
  title, artist and heart change size. Scalars animate over ~300 ms
  easeOutCubic (instant under `reduceMotion`; not tied to the system
  animation scale, so playback still animates on the TV). Long (two-line)
  titles shrink the whole left column slot in small steps so the button slot
  always keeps ≥ 28 px clear of the progress-line labels.
- Hidden / controls shown: rounded-rectangle cover (small radius
  `cover × 0.04`, 10–16 px, with drop shadow) whose slot top aligns with the
  lyric window top, title and artist under it, large lyrics on the right,
  thin progress line at the bottom edge; the elapsed / remaining (`−`)
  labels appear above the line only while the controls are shown. When the
  controls are shown, the button row sits in a permanent fixed slot under
  the title/artist (it fades in over ~180 ms; nothing above or below it
  moves between level (2) and (3)).
- Heart: under the artwork at the right end of the title row, right edge
  flush with the (scaled) column's right edge, centred on the title line,
  size = title size × 1.15, red outline (not liked) / solid red (liked), no
  disc, ring or background; tap toggles like with the burst. During the
  long-OK like gesture the heart itself is the indicator: its outline
  traces from dim red to bright red along the edge from the bottom tip up
  (draining when unliking).
- Buttons: rounded squares (width = height; play 1.15× larger, same shape),
  corner radius `0.22 × size` capped just under the artwork radius — always
  tighter than the cover's corner; the row spans exactly the (scaled) column
  width (`spaceBetween`, first/last button edges == column edges): five
  regular buttons + the 1.15× play button + five 0.16× gaps fill the wide
  is-six-button case (`column / 6.95`); unfocused = translucent white fill
  with white glyph; focused = solid white fill with dark glyph and a slight
  scale-up (1.07); no tray, no mask.
- The one persistent progress line gains elapsed / remaining (`−`) labels
  above its ends (16 px from the screen edges) when the controls are shown
  and becomes focusable (white line, lifted 4 px with a thumb) while the
  scrubber holds the focus. No second, overlay progress bar.
- Lyrics: golden-ratio sizing (big ≈ `h × 0.072`, clamped 38–60; small =
  big / 1.5; translation = small / 1.5; row = big × 1.87), line height 1.25
  (current) / 1.22 (others), letter spacing 0.3 / 0.15 px; non-current rows
  carry a slight gaussian blur (`small × 0.03`, half for a picked line).
  The lyrics column is anchored to the rest column's right edge (`edgeX +
  slot + gap`), so the lyrics never move or scale with the cover.
- Lyrics window: **top-aligned while following playback** — the current
  (singing) line is always the first row, its top on the lyric baseline
  (= the cover slot's top, which is the cover's top at rest), the following
  lines below it; past lines are not built.
  Before the first timestamp (`lyricIndex < 0`) line 0 takes the top slot
  and the current style. While a lyric is picked with UP/DOWN the window is
  centred on the picked line (5 rows, 2 above / 2 below, marker on the
  picked line, the sung line still big if in view); when the pick clears
  (OK seeks, 3 s timeout, cancel) the window returns to top-aligned. At
  most 5 rows; fewer when the height between the baseline and the bottom
  margin cannot fit them.
- Background: bright, airy wash derived from the cover's dominant hue via
  the existing Dart quantizer (`CoverPalette.fromPixels`; no AndroidX
  Palette): an opaque vertical gradient with lightness ≈ 0.50 → 0.32 → 0.20
  and a small hue drift, plus an axis-aligned radial glow top-left
  (lightness 0.65, alpha 0.72 → 0.26 → 0 at the edges; lightness capped at
  0.72, saturation kept below 0.9). Achromatic covers keep the dark neutral
  (0.20 / 0.12 / 0.07). No diagonal gradient, so no seam on the TV GPU. A
  soft bottom vignette keeps the progress line and lyrics legible.
- `reduceMotion` (TV default): transitions are instant (no animation tickers at
  rest); the like fill and the like burst use `AnimationBehavior.preserve` so
  they still play in full even when the system reports animations disabled;
  the ring fill decision itself is timer-based. The three-scale transition
  collapses to instant when `reduceMotion` is on.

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
