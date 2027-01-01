# TV D-pad Navigation — Gamepad Model

Source of truth for focus and remote navigation on the TV browse layer
(`lib/shell.dart`, `lib/tv/tv_shell_focus.dart`, `lib/ui/tap.dart`,
`lib/ui/toggle.dart`, `lib/ui/tags.dart`, `lib/pages/common.dart`).

## Philosophy

A console gamepad has one stick/D-pad and a confirm button (A/✕/OK). Across
PS5 / Switch / Xbox UIs the pattern is:

1. **Navigation controls** (tabs, segmented controls, sort/filter bars, list
   tabs) are **selected by focus**, not confirmed. When focus lands on the bar,
   the whole bar gets a prominent state (highlight capsule / bold + accent
   underline / colored slide indicator) and LEFT/RIGHT switch the active item
   immediately, with the content updating live (like changing weapon/character
   in a game). No OK press, and no "focus ring on one tab" ambiguity.
2. **Action controls** (cards, rows, buttons) get a focus highlight (ring /
   scale / brighten) and are triggered by OK.
3. **Regions** remember their last focus. Moving between regions never jumps to
   a random widget: the geometric fallback is replaced by explicit rules.
   Edges are deterministic: LEFT at the start of a row → rail; RIGHT at the end
   of a row → nothing; UP/DOWN move by row/band.

## Control classes

| Class | Examples | Focused behavior | OK |
| :--- | :--- | :--- | :--- |
| **Navigation** (focus = select) | `LineTabs` (library tabs, search result tabs, artist page 专辑 / 单曲与EP tabs), `TextTabs` (sort: 标题 A-Z / 发行时间 / 加入时间; playlist sort 默认 / 标题 / 专辑 and filter 全部 / 我创建的 / 收藏的), `Segmented` (settings toggles, search scope) | Whole bar highlighted; LEFT/RIGHT change the selection immediately, animated; content follows | Not required (OK is a no-op on the bar while focus is on it — no confirm ring). Exception: on the library and playlist **sort** bars OK flips the direction of the active key (标题 A-Z ↔ 标题 Z-A, 专辑 A-Z ↔ 专辑 Z-A), the same as tapping the selected tab with a pointer; 默认 / 加入时间 have no reverse order |
| **Action** | hero cards, mode rows, song rows, album / playlist covers, Play/Shuffle buttons, playlist filter button, settings rows | Focus ring / scale / brighten (existing `Tap` ring) | Activates |
| **Overlay** | menus, dialogs, queue sheet, now playing controls | Own modal focus scope | Activates / closes |

## Regions

```
┌──────┬──────────────────────────────────────────────┐
│ Rail │ Content (current page)                       │
│  ♫   │  header row(s)                               │
│ cover│  content rows                                │
│ Home │                                              │
│ ...  │                                              │
└──────┴──────────────────────────────────────────────┘
Now Playing (when open) is the only focusable layer; the browse layer is
ExcludeFocus'd.
```

- Each region (`rail`, `content`) remembers its focused child.
- LEFT from the first control of any content row → rail (nearest by y).
- RIGHT from rail → content (remembered child, or first real control).
- RIGHT at the last control of a row → no-op (do not wrap, do not fall to a
  lower row).
- LEFT at content edges of a row → rail (never a geometric jump to another shelf).
- UP/DOWN move between rows/bands; at the top edge of the content nothing
  moves; at the bottom edge nothing moves.
- `TvPageFocus` / `TvPageSections` (`lib/tv/tv_shell_focus.dart`) split a page
  header into explicit rows and a content area so UP from content visits header
  rows in bottom-up order and DOWN reverses it.

## Page layouts on TV

### Music Library (`/library/...`)

Header has two rows, hierarchy top → bottom:

1. **Tab row** (`歌曲 | 专辑 | 歌单 | 艺人`) — Navigation, top of header.
2. **Sort / filter row** (`标题 A-Z · 发行时间 · 加入时间` and
   `全部 | 我创建的 | 收藏的`) — Navigation, its own row **below** the tabs,
   directly above the content.
3. **Content** (rows / grids).

UP from content lands on the sort/filter row then the tab row then nothing;
DOWN reverses. Switching a tab requires at most two DOWN presses to reach the
content — accepted trade-off for correct hierarchy. The tab row is focus=select:
moving horizontally switches tabs and content immediately. On the sort/filter
row LEFT/RIGHT pick the sort key (or the playlist filter) at once, and OK flips
the direction of the active sort key.

### Home (`/home`)

- Row 0 (modes hero): `继续播放` card (when a queue exists) · `心动模式` · other hero.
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
  标题 / 专辑, OK flips the direction); the search/filter button sits to its
  left in the same row (LEFT at the first sort key → filter button → rail) and
  opens a dialog on OK (no keyboard pops up on D-pad traversal). Song rows are
  actions; OK plays.
- Album: header actions + track rows; no Navigation controls.
- Artist: the 专辑 / 单曲与EP tabs are a Navigation `LineTabs` (focus = select,
  OK no-op); it sits above the disc row, so UP from the first disc reaches it,
  and DOWN returns to the discs. Hot tracks, discs and the header actions are
  actions.

### Search

- Search field is entered explicitly (OK on the search button opens the field
  and the IME). Result tabs (`单曲 | 歌单 | ...`) are Navigation.
- On TV search suggestions are walked with UP/DOWN + OK, Esc closes.

### Settings

- `Segmented` option groups are Navigation (focus = select, LEFT/RIGHT change).
- Toggles and list rows are actions.

## Edge cases

- If the focused control is rebuilt away, focus is restored to the page's real
  first control (focus watchdog in `lib/shell.dart`), never to a scope node.
- Focus is never left on a removed widget or on a focus-scope node.
- `reduceMotion` (TV default): selection animations are zero-duration.
