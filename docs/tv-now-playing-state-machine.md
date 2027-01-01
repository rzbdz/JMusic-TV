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

Plus orthogonal flags: `sel` (lyric pick, only non-null in `Hidden`),
`exitHint`, `likeHold` (long-OK like gesture in progress, progress `0..1`).

### Button row order (left → right)

`shuffle?` · `prev` · **`play/pause`** · `next` · `like` · `trans?` · `queue`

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
| `UP` | `Hidden` | Move `sel` to `max(sel-1, 0)` starting from `lyricAnchorIndex` when `sel == null`; no playback change. If no lyrics: ignored (swallowed). |
| `DOWN` | `Hidden` | Move `sel` to `min(sel+1, last)`; same rules. |
| `BACK` | `Hidden` | Leave the page (`handleBack`): if `exitHint` → 3 s exit rule (see below); else `closeNowPlaying()`. |
| Track change (auto/other) | `Hidden` | Clear `sel`, clear `exitHint`. |

### `ControlsRow(i)`

| Input | → State | Side effects / reason |
| :--- | :--- | :--- |
| `LEFT` short | `ControlsRow(max(i-1,0))` | Move focus. Long press (`>= 550 ms`) → `prev(restart:false)` and restore focus. |
| `RIGHT` short | `ControlsRow(min(i+1,last))` | Move focus. Long press → `next()`. |
| `UP` | `ControlsScrubber` | Focus the progress line (seek ±5 s with LEFT/RIGHT, hold = skip). |
| `DOWN` | `ControlsRow(i)` | No-op at the bottom edge. |
| `OK` short | same state | Activate focused button: `play/pause` → `togglePlay()` (5 s auto-hide if now playing); `like` → `toggleLike()` (with burst when liking); `trans` → toggle translation; `shuffle` → cycle shuffle; `prev`/`next` skip; `queue` → open the queue sheet. |
| `OK` long | same state | **Like gesture**: while held, `likeHold` fills `0 → 1` over 700 ms — progress ring + heart fills bottom-up (on a liked track it drains). Release before 1.0 → cancel. At 1.0 → `toggleLike()` (burst on like), clear hold. |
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
| `OK` long | same state | Like gesture (same as `ControlsRow`). |
| `BACK` | `Hidden` | Hide controls. |

## Auto-hide

- Armed only while `playing`; cancelled while paused.
- Starts when controls are shown in the playing state, and restarts on every key
  press, pointer interaction and playing-state transition.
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
- Cleared by: showing controls, picking/seeking a lyric, track change, leaving
  the page.

## Visual states

- Hidden, playing: large square cover (with drop shadow), big lyrics, thin
  progress line at the bottom edge, no text.
- Hidden, paused: cover slightly smaller (`scale 0.92`), everything else the same.
- Controls shown (always entered from a pause, or during playing for 5 s):
  content (cover + lyrics) shifts up and shrinks a little to make room; the
  controls are plain round buttons (no dark tray/mask) sitting in the bottom
  free area; the persistent progress line becomes focusable and shows
  elapsed / remaining time above its ends.
- No second, overlay progress bar.
- `reduceMotion` (TV default): transitions are instant (no animation tickers at
  rest); the like burst is a short one-shot.

## Walkthroughs

1. **Browsing tracks**: Hidden → RIGHT ×3 → next track each time. OK → pauses and
   shows controls. OK again on play → resumes; 5 s later controls hide.
2. **Pause and pick a song**: playing → OK (paused, controls shown, play focused)
   → LEFT to prev / RIGHT to next → OK on the desired row → OK plays, or wait
   (still paused, controls stay).
3. **Like while paused**: controls shown → hold OK ≥ 700 ms anywhere → ring fills
   clockwise, heart fills bottom-up → burst, like toggled. Hold again to unlike.
4. **Jump to a lyric**: Hidden → UP/DOWN to select a line (cursor) → OK seeks.
   LEFT/RIGHT instead cancels selection and skips.
5. **Exit from home**: home → BACK → Now Playing opens with gray hint under the
   cover → BACK within 3 s exits; later it just closes Now Playing.
