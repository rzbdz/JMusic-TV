# TV D-pad Navigation — Gamepad Model

Source of truth for focus and remote navigation on the TV browse layer
(`lib/shell.dart`, `lib/tv/tv_shell_focus.dart`, `lib/ui/tap.dart`,
`lib/ui/toggle.dart`, `lib/ui/tags.dart`, `lib/pages/common.dart`).

## Philosophy

A console gamepad has one stick/D-pad and a confirm button (A/✕/OK). Across
PS5 / Switch / Xbox UIs the pattern is:

1. **Navigation controls** (tabs, segmented controls, sort/filter bars, list
   tabs, and the rail's vertical tab list) are **selected by focus**, not
   confirmed. When focus lands on the bar, the whole bar gets a prominent
   state (a tinted, bordered block wrapping the bar) and LEFT/RIGHT — or
   UP/DOWN on the rail — switch the active item immediately, with the content
   updating live (like changing weapon/character in a game). No OK press, and
   no "focus ring on one tab" ambiguity.
2. **Action controls** (cards, rows, buttons) get a focus highlight (ring /
   scale / brighten) and are triggered by OK.
3. **Regions** remember their last focus. Moving between regions never jumps to
   a random widget: the geometric fallback is replaced by explicit rules.
   Edges are deterministic: LEFT at the start of a row → rail; RIGHT at the end
   of a row → nothing; UP/DOWN move by row/band.

## Control classes

| Class | Examples | Focused behavior | OK |
| :--- | :--- | :--- | :--- |
| **Navigation** (focus = select) | `LineTabs` (library tabs, search result tabs — the search kinds 单曲 / 歌单 / … are a `LineTabs`, not a Segmented — artist page 专辑 / 单曲与EP tabs), `TextTabs` (Songs sort 加入时间 / 标题 A-Z / 艺人 A-Z / 专辑 A-Z; Albums sort 标题 A-Z / 发行时间; playlist sort 默认 / 标题 / 专辑 and filter 全部 / 我创建的 / 收藏的), `Segmented` (settings option groups), the TV rail tab list (home / library / discover / search / settings, vertical: UP/DOWN) | Whole bar highlighted; LEFT/RIGHT (UP/DOWN on the rail) change the selection immediately, animated; content follows | Not required (OK is a no-op on the bar while focus is on it — no confirm ring). Exception: on the **Songs** sort bar and the **playlist** sort bar OK flips the direction of the active key (标题 A-Z ↔ 标题 Z-A, 艺人 A-Z ↔ 艺人 Z-A / 专辑 A-Z ↔ 专辑 Z-A), the same as tapping the selected tab with a pointer. 加入时间, the whole Albums sort bar (标题 A-Z / 发行时间) and 默认 have no reverse order |
| **Action** | hero cards, mode rows, song rows, album / playlist covers, Play/Shuffle buttons, playlist filter button, settings rows, the rail's Now Playing cover and bottom avatar | Focus ring / scale / brighten (existing `Tap` ring) | Activates |
| **Overlay** | menus, dialogs, queue sheet, now playing controls | Own modal focus scope | Activates / closes |

## Focus visuals (console style)

**Navigation bar focus block** — `TvFocusSelectHighlight`
(`lib/ui/focus_select.dart`), shared by `LineTabs`, `TextTabs`, `Segmented`
and the rail's tab list: the focused bar is wrapped by a tinted **rounded
rectangle with a small corner radius** (`cornerRadius` 8 px, the same on
every bar — deliberately not a capsule / pill / superellipse; the outer halo
is concentric at radius + 3). The block is *larger* than the bar (it extends
`inset` beyond the bar's layout box: 14/9 for `LineTabs`, 12/8 for
`TextTabs`, 10 all round for `Segmented`, 6 all round per rail tab), so
there is comfortable padding around the labels and underline — the block
never sits inside the text. On top of the accent tint (16 %) sits a crisp
2 px accent border (95 %) and a flat 3 px outer halo (14 %, no blur).
Together this reads clearly stronger than the 3 px `Tap` action ring, so
"the remote is on this bar" is unambiguous. Selected label: accent; other
labels brighten from faint to full ink inside the block. `Segmented` keeps
its white sliding knob (the knob slides over 220 ms ease-out).

The Now Playing **heart focus block** (controls shown, UP moved the focus to
the heart under the title) uses the same language one step smaller: a
rounded rectangle (radius 10, 6 px padding around the heart) with a 2 px
accent border (95 %) and an accent tint (16 %), fading in / out over 140 ms
(`AnimationBehavior.preserve`); there is no block while the heart is not
focused. It lives in `lib/tv/tv_now_playing.dart` (`tv-np-heart-focus`).

**Action cards (cover cards)** — `TvCardScale` (`lib/ui/tap.dart`): on TV
cover cards sit slightly smaller while unfocused (scale 0.94) and the focused
card grows to its full layout size (scale 1.0) — the same "paused cover is
smaller" idea as Now Playing. Only the artwork (cover / avatar, and the disc
cover + title on the artist page) is transformed around its top centre, so the
card never paints outside its layout slot, rows never jump and nothing clips.
Cover cards draw no focus ring around their labels: focus is the scale-up plus
the accent title. Applied to home shelves and grids (`_ShelfCard`), discover
and search cards (`_Card`), search album cards, artist disc cards, and the
library playlist cards. The library album shelf has its own focus scale: the
whole record shelf sits at 0.94 while the D-pad is elsewhere and grows to 1.0
when the focus lands on it (`ValueKey('library-shelf-scale')`). Round header
buttons (`RoundBtn`) ring their circle (`Tap.focusRingCircle`) instead of a
rounded square. Song rows and list rows keep the tinted fill + ring.

**Focus motion** — `TvTween` / `kTvFocusAnim` (`lib/ui/tap.dart`): the TV
reports `transition_animation_scale` 0 (`disableAnimations`), which shrinks
every implicit animation (`AnimatedContainer`, `AnimatedScale`,
`TweenAnimationBuilder`…) to 5 % of its duration. Focus feedback is state,
not decoration, so the highlight fade, the card scale, the segmented knob and
the playlist-card lift use `TvTween` — a short 180 ms ease-out tween built on
`AnimationController(animationBehavior: AnimationBehavior.preserve)` that
keeps its real duration on TV. Only cheap painted properties (opacity, scale,
offset) are tweened; no blur and no springs on the TV.

## Regions

```
┌──────┬──────────────────────────────────────────────┐
│  ♫   │ Content (current page)                       │
│ cover│  header row(s)                               │
│ Home │  content rows                                │
│ Disc.│                                              │
│ Libr.│                                              │
│ Sear.│                                              │
│ ...  │                                              │
│ Sett.│                                              │
│Avatar│                                              │
└──────┴──────────────────────────────────────────────┘
Now Playing (when open) is the only focusable layer; the browse layer is
ExcludeFocus'd.
```

**Rail (left tool nav)** — the TV rail is, top to bottom: the ♫ logo
(48×48 at a 16 px top inset, centred in the 72 px rail column above the
40×40 avatar — on TV the logo has **no background tile**: only the enlarged
30 px accent ♫ glyph, so it never reads as a selectable button; the
desktop/phone rail keeps its rounded-square badge), the Now Playing cover
(48×48, only while there is a queue), the tab list, and the avatar at the
bottom (40×40, 24 px bottom inset).

- The tab list (home, discover, library, search, settings — whichever the
  current source offers) is ONE vertical focus = select bar
  (`TvFocusSelectBar(axis: Axis.vertical)`): focus lands on the bar, the
  active tab is wrapped by the focus block, and UP / DOWN switch the active
  tab immediately (the same `goTab` / `go('/settings')` the button performs),
  with no OK press. Other icons brighten while the bar has focus. A route
  that belongs to no tab (e.g. an artist page) highlights the library tab.
- The Now Playing cover and the avatar are **Action** stops: OK on the cover
  opens Now Playing, OK on the avatar opens the music-source menu.
  - UP from Home (the top tab) focuses the Now Playing cover when there is
    one (OK opens it); DOWN from the cover returns to the bar on the active
    tab (Home).
  - DOWN from Settings (the bottom tab) focuses the avatar; UP returns to
    the bar on the active tab (Settings).
  - **No wrap — hit-the-wall bounce**: the rail never loops. When a move has
    no neighbour (UP on the Now Playing cover, DOWN on the avatar, or the
    tab bar's first/last tab when there is no cover/avatar neighbour) focus
    stays put and the focused item plays a short edge bounce (`TvEdgeBounce`,
    `lib/ui/edge_bounce.dart`: 240 ms — 6 px toward the wall over 80 ms
    ease-out, then elastic-out back to rest, `AnimationBehavior.preserve`).
    UP at the top nudges the item down, DOWN at the bottom nudges it up. The
    ends never jump into the page.
- LEFT from the first control of any content row → the rail's tab bar (the
  active tab), never the cover or avatar at the same height.
- RIGHT from the rail → on `/library*` pages it goes to the page's **top
  header row first** — the `歌单 | 专辑 | 艺人 | 歌曲` tab bar
  (`TvPageSectionsScope.latest` row 0, enabled by
  `TvShellRegions.railEnterTopRow`), so selecting 音乐库 and pressing RIGHT
  lands on the tabs instead of an album card (DOWN then walks the sort row
  and the content as usual). On every other page RIGHT returns to the
  content's remembered control (the one that held the focus before LEFT went
  to the rail), or the first real control when the page has none remembered
  yet — never a geometric jump to whatever sits to the right of the rail
  bar.
- Per-section history stacks (r8, TV): every rail section (Home, Library,
  Discover, Search, Settings) keeps its own page stack. Leaving a section
  (e.g. an artist page opened from Library) and returning to it restores the
  exact stack; Back walks the active section's stack one entry at a time.
  Opening another section from the rail switches to that section's saved
  stack, so Back on Home still reaches the home rule (open Now Playing + the
  1 s 「再按返回退出」 toast) instead of walking back to another tab.
- Staying in Now Playing for 1 minute without leaving clears every section's
  history stack (each resets to its root); closing Now Playing earlier
  cancels that timer. Track changes and showing the controls do not restart
  it.
- RIGHT at the last control of a row → no-op (do not wrap, do not fall to a
  lower row).
- LEFT at content edges of a row → rail (never a geometric jump to another shelf).
- UP/DOWN move between rows/bands with the single-control band rule below;
  at the top edge of the content nothing moves; at the bottom edge nothing
  moves.
- `TvPageFocus` / `TvPageSections` (`lib/tv/tv_shell_focus.dart`) split a page
  header into explicit rows and a content area so UP from content visits header
  rows in bottom-up order and DOWN reverses it.

**UP / DOWN routing inside the content** (`TvShellFocusAction._verticalTarget`):

1. Only controls strictly in the direction count — fully above (UP) or fully
   below (DOWN) the focused control. A control beside it that merely reaches
   past its top edge (the artist page's latest-release card next to the
   hot-track column) is not "above" it.
2. The nearest band (row — controls whose vertical ranges overlap) in that
   direction is chosen.
3. **Single-control band rule**: if that band holds exactly one focusable
   control, it is the target regardless of its column — a row with one
   control is always reachable vertically even when it does not line up
   horizontally with the focused control.
4. Otherwise the control of that band closest in column to the focused
   control is picked (ties: closest vertically).
5. When nothing lies strictly in the direction, the default directional
   traversal (for controls that only partially overlap) and the
   `TvPageFocus` header-row routing still run.

## Page layouts on TV

### Music Library (`/library/...`)

Header has two rows, hierarchy top → bottom:

1. **Tab row** (`歌单 | 专辑 | 艺人 | 歌曲`) — Navigation, top of header. The
   default landing tab is `playlists`; it is configurable via the settings
   `libraryDefaultTab` (MCP `libraryDefaultTab`, one of `playlists`, `albums`,
   `artists`, `songs`).
2. **Sort / filter row** — Navigation, its own row **below** the tabs,
   directly above the content. Its content depends on the tab:
   - 歌曲: `加入时间 · 标题 A-Z · 艺人 A-Z · 专辑 A-Z` (OK on 标题 / 艺人 / 专辑
     flips it to Z-A; 加入时间 has no reverse order);
   - 专辑: `标题 A-Z · 发行时间` (no flip — OK is a no-op);
   - 歌单: `全部 | 我创建的 | 收藏的`.
3. **Content** (rows / grids).

UP from content lands on the sort/filter row then the tab row then nothing;
DOWN reverses. Switching a tab requires at most two DOWN presses to reach the
content — accepted trade-off for correct hierarchy. The tab row is focus=select:
moving horizontally switches tabs and content immediately. On the sort/filter
row LEFT/RIGHT pick the sort key (or the playlist filter) at once; OK flips
the direction only on the 歌曲 sort bar (see above).

### Home (`/home`)

- The modes section opens with up to two large hero cards (the source's first
  two modes). The TV-only `继续播放` (Continue Playing) card returns to Now
  Playing and is shown only while a queue exists. Its eyebrow reads
  `继续播放：歌名 歌手` (current title + artist) and it sits on the **LEFT** of
  the hero row, with the `心动模式` (Heartbeat) card on its **RIGHT**:
  - when the Heartbeat mode is one of the two hero cards, `继续播放` takes
    the left hero slot and Heartbeat moves to the right slot (the other hero
    drops into the small rows);
  - when Heartbeat is one of the small rows, `继续播放` is inserted right
    before it;
  - when the plugin provides no Heartbeat card at all, `继续播放` leads the
    small rows — the first row below the hero cards.
- Row 1+: the remaining mode rows (3 per row), then shelves / song grids.
- No bottom mini player on TV; the rail's now-playing cover (top) opens Now
  Playing.

### Discover

- Group cards (歌单广场 / 排行榜 / …) and filter chips are Action controls:
  focus ring + OK switches the tab / filter; the "More categories" chip opens
  the category panel. Row edges follow the same rules as home (LEFT at the
  row start → rail, RIGHT at the row end → stays); the card grid moves row by
  row.

### Playlist / Album / Artist detail

- Playlist: header action row `Play` · `Shuffle` · `Save` · `More`
  (actions). The sort row is a Navigation `TextTabs` (LEFT/RIGHT pick 默认 /
  标题 / 专辑; OK flips 标题 or 专辑 A-Z ↔ Z-A, 默认 has no reverse order); the
  search/filter button sits to its left in the same row (LEFT at the first
  sort key → filter button → rail) and opens a dialog on OK (no keyboard pops
  up on D-pad traversal). Song rows are actions; OK plays, and OK on the
  currently playing row reopens Now Playing.
- Album: header actions + track rows; no Navigation controls; OK on the
  currently playing row reopens Now Playing.
- Artist: the 专辑 / 单曲与EP tabs are a Navigation `LineTabs` (focus = select,
  OK no-op); it sits above the disc row, so UP from the first disc reaches it,
  and DOWN returns to the discs. Hot tracks, discs and the header actions are
  actions. The hot-tracks heading above the first hot row holds a single
  focusable control — the 全部 button at its far right — so by the
  single-control band rule UP from the first hot track always lands on 全部
  (DOWN returns to the tracks; UP from 全部 reaches the header actions row
  Play / Follow / More). Only one Back button is focusable at a time: the
  sticky header's Back is excluded until the bar is shown, and the
  scrolled-away page-header Back is excluded while the sticky bar is up.

### Search

- The search field is a `TvFilterButton` (a button, not a text field in the
  D-pad path): OK opens a dialog with the text field and the IME. Enter / 确定
  applies the typed term and searches; 取消, Esc, the remote Back key, a tap
  outside and the close button all discard the edit — the dialog is
  transactional and the page only changes on confirm.
- On TV there are no in-page search suggestions: the suggestion list and its
  keyboard handler exist on desktop/phone only, where the text field lives in
  the page. Results update after the dialog is confirmed.
- Result tabs (`单曲 | 歌单 | ...`) are a Navigation `LineTabs`. DOWN from the
  search button lands on them.

### Settings

- `Segmented` option groups are Navigation (focus = select, LEFT/RIGHT change).
- Toggles and list rows are actions.

## Edge cases

- If the focused control is rebuilt away, focus is restored to the page's real
  first control (focus watchdog in `lib/shell.dart`), never to a scope node.
- Focus is never left on a removed widget or on a focus-scope node.
- `reduceMotion` (TV default): decorative animation (fades, slides, page
  transitions, scroll animations) is zero-duration — but the short focus
  feedback tweens (`TvTween`: highlight fade, card focus scale, knob slide)
  keep their ~180 ms duration on TV, because under the TV's
  `transition_animation_scale` 0 they would otherwise be invisible cuts.
- Page cross-fades (`AnimatedSwitcher` in the library tab body, the playlist
  grid, the discover body and the skeleton → content swap, search result tabs
  and artist disc tabs) use `motion(...)`: instant on TV, 220–280 ms on
  desktop/phone. Their outgoing children are wrapped in `ExcludeFocus`, so
  even when full animations are forced on (`reduce_motion: off`) a quick
  DOWN/UP can never land on the page that is fading out.
