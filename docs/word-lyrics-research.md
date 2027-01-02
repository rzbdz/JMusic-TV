# 逐字歌词（Word-level / Karaoke Lyrics）调研与设计

> 状态：2026-01-02 的调研与设计（§1–§7 保留原样）；**r11 已实现的部分与后续扩展顺序见紧随其后的「r11 现状与路线图」一节**。
> 仓库 yesmusic-tv，分支 applemusic-minic-pixellevel（d5adaf7 + 工作树 WIP；行号≈当前工作树，以函数名为准）。
> 调研日期 2026-01-02。外部站点均从开发机（出口在新加坡附近）探测，**不是**电视所在网络。

## r11 现状与路线图（2026-01-03）

> 本节是 r11（`v1.0.0-rc.1`）之后对上面调研的刷新。§1–§7 是 2026-01-02 的调研与设计，保留原样；**实现现状与扩展顺序以本节为准**。

### 已实现（r11）

- **逐字数据贯通**：插件 NetEase YRC / enhanced LRC / 注入的 TTML 解析出的逐字时间（`LyricLine.words`，`NpLyricWord{text, startMs, endMs}`）现在保留到 TV UI；`AppState.hasWordSyncLyrics` 标出当前曲目有逐字时间（封面上的 TTML 标签据此显示）。
- **TV 逐字扫描**（`lib/tv/np/np_lyrics.dart`）：活动行的卡拉 OK 填充按词推进——`_wordTargets` 把每个词的结束位置换算成段落累计墨宽上的 0..1 目标点，`_wordSweepFor` 在词区间内线性插值、词与词之间的空隙保持不动；词文本与段落文本对不上（例如正在显示译文，或措辞不同）时回退为整行线性扫描。

### 当前逐字来源

宿主**没有自己的联网逐字源**，只有两个：

1. 内置 NetEase 插件返回的 YRC（同 id、零额外网络）；
2. 已注入的 TTML（及 enhanced LRC `<mm:ss.xx>`）。

没有 AMLL 拉取、没有词级缓存、没有负缓存、没有相关设置项。

### 扩展顺序（推荐）

| # | 来源 | 接入方式 | 要点 |
| --- | --- | --- | --- |
| 1 | 插件 YRC | 保持现路径，仅当插件行带 `words` | 零网络、与音轨天然对齐 |
| 2 | AMLL TTML DB | 按 NetEase id 直取 `https://api.amll.dev/v1/lyrics/get?ncmMusicId={id}`，404 再按 title+artist 搜索 | CC0；注意 §2.2 / §0.5 的时长校验陷阱（`<body dur>` 不是音频时长） |
| 3 | lrc.red | `GET https://lrc.red/api/v1?track=&artist=`（或 `q=` / `isrc=`）→ `results[]`，每条含 `timing_type`（`word`/`line`）、`duration`、`isrc`、`lyricsUrl`（TTML，如 `https://lrc.red/s/<id>.ttml`） | 只取 `timing_type == "word"` 且时长、标题、歌手匹配的条目；**界面/设置里展示 lrc.red 来源署名并链接到 https://lrc.red** |
| 4 | lrcmux | `https://lrcmux.dev`（API `https://api.lrcmux.dev`，OpenAPI `/openapi.json`，`/get`、`/sources`；文档 https://lrcmux.dev/llms.txt） | 聚合 Deezer（逐词）、KuGou（逐词）、YouTube Music（行级）；无 key，但**要求带写明应用名的 User-Agent** |
| 5 | Unison | 最后一档兜底 | 调研时尚未确认可用主机/接口，接入前先探测 |

### 共同要求（所有联网源）

- **词级 JSON 缓存**：`supportDir()/word-lyrics/`，每首存解析后的逐字 JSON + `meta.json`（provider、id、etag、checkedAt、attribution 等）；不进 `cacheRoot`，不被清缓存误删。
- **负缓存**：404 / 无逐字结果记 `notFoundUntil`（如 24 h），避免每次打开都把每个源打一遍；网络错误只做主机冷却，不当作"没有"。
- **User-Agent**：每个请求带 `JMusic/<version> (+repo URL)`；不带 cookie、token 或用户 id。
- **署名**：lrc.red 结果展示来源和指向 https://lrc.red 的链接；AMLL 显示作者。
- **回退**：始终先给缓存 → 插件 words → 行级线性；网络失败静默、不阻塞。
- 匹配仍坚持「歌名 + 歌手 + 时长」三条件同时命中（§3.3）；详见 §2（数据源）、§3.4（Provider 链）、§3.5（缓存与更新）。

## 0. 结论先行

1. 模型已有逐字字段：`m.Lyrics.lines[].words: List<LyricWord>{start,end,text}`（`lib/music/models.dart` ≈L789–836），`lrc.dart` 会解析 enhanced LRC `<mm:ss.xx>`；但 **`AppState._parseLyrics` 转成 UI 用 `data.dart LyricLine` 时把 `words`/`end` 全丢了**，UI 今天完全没有逐字数据。
2. 今天唯一可能填 `words` 的是内置网易云插件 `youradoptyd.netease` 的 `lyrics()`：解析 NetEase **YRC** `[start,dur](ws,wd,0)text` 成 `lines[].words`。`all-music` 插件（`ne:`/`qq:`/`kw:`… 前缀 id）只返回普通 LRC，无 words。网易云插件的 eapi 请求带 `yv:0`，eapi 是否仍返回 yrc **未验证**（匿名 web 接口不管 yv 都回 yrc，且只有部分歌有 yrc）。
3. 宿主没有 TTML / QRC / Lyricsfile(YAML) 解析器；没有逐字数据源、缓存、更新检查、卡拉 OK 填充渲染、相关设置或 MCP key。
4. 外部源都是匿名 HTTPS GET：
   - **AMLL TTML DB**（`amll-dev/amll-ttml-db`，CC0）：GitHub raw、官方 API `https://api.amll.dev/v1/lyrics/get?ncmMusicId={id}`（JSON，ETag，`If-None-Match`→304 实测可用，50 req/s/IP）、5 个镜像（条件请求支持不一）。单文件 8–70 KB（典型 20–45 KB）。
   - **lrclib.net**：`/api/get?track_name&artist_name&album_name&duration` 服务端时长 ±2 s；`hasWordSync` + `lyricsfile`(YAML，`lines[].words[]` 只有 `start_ms`，无 `end_ms`)；需带 `User-Agent`，45–90 req/min/IP。覆盖率明显低于 AMLL。
   - **没有"逐首更新检查"接口**：AMLL API 只有 `/v1/status`（服务版本）和 `/v1/lyrics/list?since=`（全库增量）。按 `id/filename` 取到的内容永久不变；"每次打开拉取更新"实际是"按平台 id 重新解析最新映射 + 条件 GET"。
5. **关键陷阱（实测）**：TTML 的 `<body dur>` / 最后一行 `end` 是"最后一个歌词时间戳"，**不是音频时长**。`海阔天空`（ncm 347230）track.duration=326 s，TTML 结束 262.9 s（差 63 s，尾部是制作名单）；`晴天`（186016）269 s vs 265.5 s（差 3.5 s）。时长校验不能直接 ±2–5 s，用"不超出歌曲时长 + 与插件 LRC 的行对齐率"。
6. 推荐优先级：**插件 YRC（同 id，零网络）→ TTML DB 平台 id 直取 → TTML DB 搜索匹配（title+artist+duration/对齐校验）→ lrclib（±2 s，hasWordSync）→ 本地估算兜底（可关）**。id 映射：`youradoptyd.netease` 的 `Track.id` 就是 ncm id；`all-music` 的 `ne:<id>`→ncm、`qq:<mid>`→qq；其它源只能元数据搜索。
7. 缓存放 `supportDir()/word-lyrics/`（不进 `cacheRoot`，不被 `clear_cache api` 误删），每首 `.ttml` + `.meta.json`（etag/last-modified/fetchedAt/checkedAt/provider/filename/id/author）。"每次打开"由 `setNpOpen(true, lyrics)` / `setNpTab(NpTab.lyrics)` / 歌词页开着切歌触发；异步、不阻塞、单并发、代际号防串台。
8. 渲染：`NpLyricsView` 目前只有 `NpLyricRow{main, sub, startMs}`。给活动行（且仅 `i == singing`）加 `_KaraokeRow`：同一 `TextPainter` 画两遍（暗底 + 亮字），亮字 `clipPath` 按"阅读顺序、逐视觉行"裁剪到 `fill(t)`：有逐字时间用字宽累计+字内线性插值；估算用行时长线性（按真实字形宽度填充，CJK 宽/拉丁窄自然体现）。每帧只 `markNeedsPaint` 该行 RepaintBoundary 层，不重建 widget；`reduceMotion`（TV 默认）**不启 Ticker**，只跟 10 Hz `app.pos`；`motionEnabled` 才用 Ticker 外推 60 fps。
9. 设置（prefs.json）：`wordLyrics`（逐字歌词，默认 true）、`wordLyricsUpdate`（`open|daily|off`，默认 `open`=每次打开尽力拉更新）、`estimateWordLyrics`（估算兜底，默认 true）。MCP `set_setting`/`get_settings` 同步。设置页放在 通用 →「歌词」新 Section（`l.settingsLyrics` 文案已存在但未使用），17 个 arb 都要补 key（有测试强制）。
10. 工作量：TV 范围约 6–8 人日。手机/桌面 `pages/now_playing.dart` 另有行级滚动几何，卡拉 OK 列为可选二期。

## 1. 现状盘点

### 1.1 模型（`lib/music/models.dart`）

- `Lyrics { lrc, translation, lines }`；`LyricLine { start, end, text, translation, words }`；`LyricWord { start, end, text }`。`LyricLine.fromJson` 在 `text` 空时用 `words.join()` 回填。
- 插件契约 `docs/plugins.md` L603–607 本来就写了 `lines[].words?: {start,end,text}[]`（"Takes precedence when present; can include word-level timing"）。
- `Track`（L144）：`id`（源内 id）、`source`、`name`、`artists`、`album`、`duration`（**毫秒**）、`key = "$source:$id"`。UI 用 `data.dart Track`（L28）包一层，`ref` 是 `m.Track`，`seconds = (duration/1000).round()`。
- **UI 层 `data.dart LyricLine`（L135–145）只有 `text/trans/start/clearAt`**，没有 `words`、没有 `end` —— 逐字数据在这里断掉。

Track id → 平台 id：

| source | Track.id 形式 | 映射 | 依据 |
| --- | --- | --- | --- |
| `youradoptyd.netease` | 纯数字 `347230` | `ncmMusicId` | `assets/bundled_plugins/netease/models.js` L80–94 |
| `zhuzhengjun.jm-plugin-all-music` | `ne:347230`、`qq:0039Mn…`、`kw:`/`mg:`/`kg:`/`q1:`/`sd:`/`bi:`/`sv:`/`5s:`/`bd:` | `ne:`→ncm，`qq:`→qq | `all-music/index.js` `split(id)` L40–116 |
| `local` | 文件路径 | 无 | 只有时长/标签 |
| 其它第三方插件 | 未知 | 只能元数据搜索 | 不要假设 |

### 1.2 `lib/music/lrc.dart`（168 行）

- `parseLrc`：一行多时间戳、`[offset:±ms]`、**enhanced LRC `<mm:ss.xx>`**（每个 `<t>` 到下一个 `<t>` 为一字，末尾单独 `<t>` 只标结束）、同时间戳两行时第二行当翻译。
- **不支持**：YRC `[s,d](ws,wd,0)text`、QRC `text(s,d)`、KRC、TTML、Lyricsfile YAML、NetEase 的 JSON-数组版 LRC（`{"t":0,"c":[{"tx":...}]}`）。
- `lyricLines(Lyrics)`：`l.lines` 非空直接返回（**words 在这里存活**）；否则 `parseLrc(l.lrc)` 合并翻译，`end = 下一行.start`，空文本行保留作间奏。
- 测试 `test/music/lrc_test.dart`（230 行）覆盖 enhanced LRC。

### 1.3 插件能力

**`assets/bundled_plugins/netease/index.js`（id `youradoptyd.netease`，v1.5.0）** L1246–1371：

- `lyrics({id})`：eapi `POST /api/song/lyric/v1`，参数 `{id, cp:false, tv:0, lv:0, rv:0, kv:0, yv:0, ytv:0, yrv:0}`（`client.js` 走 `interface.music.163.com/eapi/...`，AES-128-ECB+MD5，QuickJS fetch，20 s 超时）。
- `parseYrc(yrc, translationLrc)`：行 `^\[(\d+),(\d+)\](.*)$` → `{start, end=start+dur, text}`；字 `/\((\d+),(\d+),\d+\)/g` → `{start:ws, end:ws+wd, text:body}`；译文 `matchTranslation`（±800 ms 或落在行区间内，取 `ytlrc|tlyric|yromalrc|romalrc`）；同 start 行合并；**YRC 开头制作名单行（`[0,30](0,30,0) 作词 : …`）正文非空会被保留**；有字级标签才写 `line.words`；返回 `{lrc, translation, lines}`（`hideLyricTranslation` 插件设置会去掉 translation）。
- 实测匿名 `https://music.163.com/api/song/lyric/v1`（非 eapi）：`1361348080`、`33894312` 有 `yrc`（6.7–9.8 KB），**不管 `yv=0/1` 都返回**；`347230`、`186016` 没有 `yrc`，且 `lrc.lyric` 是 JSON 制作名单行 + 普通 `[mm:ss.xxx]` 行混排（插件 `parseLrcLines` 不解析 JSON 行，会跳过；`lyricText` 照搬）。

**`assets/bundled_plugins/all-music`（id `zhuzhengjun.jm-plugin-all-music`）**：`lyrics` 按 `scheme` 分发——`ne:`→`lib/netease.js`（`/api/song/lyric?id&lv=1&kv=1&tv=-1` → 普通 LRC + tlyric，无 yrc）；`qq:`→普通 LRC；`kw:`→`lrclist` 拼 LRC；`kg:`→krc 下载接口但 `fmt:lrc` 只取文本；`mg/q1/sd/sv/5s/bd`→LRC/纯文本。**全部不填 `words`**。
`PluginSource.lyrics(id)`（`lib/plugin/plugin_source.dart` L824）→ `Lyrics.fromJson(await _obj(Op.lyrics, {'id': id}))`。
结论：**今天只有 `youradoptyd.netease` 有可能填 `words`**。

### 1.4 `lib/state.dart` 歌词管线（符号为准）

| 符号 | 行为 |
| --- | --- |
| `pos`（`ValueNotifier<double>`） | mpv `onPosition` 每秒 ~10 次：`if (v < position || v - position >= 0.1) position = v` |
| `_lyrics` / `_lyricsRaw` / `_lyricsKey` | UI 行 / 插件原样 `m.Lyrics` / `= track.key`；`lyricLines` 仅 key 匹配时返回 |
| `lyricsLoading` | 源支持 `Op.lyrics` 且未 settle |
| `_parseLyrics(m.Lyrics)` | `lrc.lyricLines(l)` → `data.LyricLine(text, translation, start, clearAt)`；**只保留 text 非空行，丢弃 `words`/`end`**；`clearAt` = 下一行是空文本行时取其 start |
| `_applyCachedLyrics(t)` | `peekData(DataReq.lyrics(ref.source, ref.id))` 命中直接用（SWR `Policies.lyrics`: fresh 3650 天 / maxAge 90 天） |
| `_loadLyrics(t)` | 否则 `getData(DataReq.lyrics)`；`_lyricsRequests[t.key]` 记序号防串台；`_settleLyrics` 写 `_lyricsRaw`/`_lyrics`/`_lyricsKey`，`_broadcastLyricsChanged()`，`notifyListeners()` |
| `lyricIndex` | `lyricAnchorIndex` 再过 `clearAt`：`pos*1000 >= clearAt → -1`（间奏清高亮） |
| `lyricAnchorIndex` | 二分最后一个 `start <= pos` 的行 |
| `setNpOpen(bool,[NpTab?])` / `openNowPlaying` / `setNpTab` | **"打开歌词页"的统一入口**（快捷键/点击/媒体键/切 tab 都走这里） |
| `playerLyricsSnapshot` / `_lyricLineSnapshot` | 发 `lyricsChanged` 给桥接插件；此处 `words` **保留**（调 `lrc.lyricLines(raw)`） |
| `supportDir()` | macOS `~/Library/Application Support/YesPlayMusic`；Android 由 `main.dart` 注入 `androidSupportDir` |
| `defaultCacheRoot()` / `_cacheRoot` | `supportDir()/cache`，可被用户改；`CacheCategory {images, audio, api, coverColors}` |

`_loadLyrics` 调用点：播放加载曲目（`_applyCachedLyrics(t) || _loadLyrics(t)`）、插件重载后（≈L1327）。切歌时 `_lyricsKey` 不匹配即"没有歌词"。

### 1.5 TV 渲染

- `lib/tv/np/np_lyrics.dart`：`NpLyricRow {main, sub?, startMs}`（L50，**无 words/end/estimated**）；`NpLyricsView {rows, singing, picked?, controlsShown, blurSigmaFactor, topInset}`（L141，**不认识 position/playing**）；`_rowsEqual`（L284）只比 `startMs/main/sub`；`didUpdateWidget` 锚点变→FLIP 750 ms/`>2` 行直接跳，picked→240 ms tween；`_computeGeom` 每行 `_measureHeight = TextPainter(cjkSpan(text, style), maxLines: 4, ellipsis: '…')`，active 字号 `(h*0.070).clamp(38,60)`，neighbour ×0.85，非当前行 blur，窗口 ±8 行；`_buildRow`（L800）主文 `CjkText(row.main, maxLines: 4, overflow: ellipsis)` + 译文 `CjkText(row.sub!)`；强调脉冲 `_NpEmphasis` 是 `ValueNotifier<Transform>` + `RenderProxyBox.markNeedsPaint()`（**不重建 widget**），可直接照抄这个范式。
- `lib/tv/tv_now_playing.dart`：`_onPos`（L467）监听 `app.pos`，**只在 `singing`/`anchor`/`lines` 变化时 `setState`**（10 Hz 不重建整页）；`_rightColumn`（L1533）`if (app.hasLyrics)` → `NpLyricsView(rows: [... NpLyricRow(main:_mainText, sub:_subText, startMs: line.start)], singing: app.lyricIndex, picked: _sel, …)`；`_translationOn`/`_mainText`/`_subText`（L2008–2016）。
- `reduceMotion`（`lib/motion.dart`，TV `auto`→on）：`FrameClock._sync()` 在 `!motionEnabled` 时**不调度帧**；`NpLyricsView` 的 controllers 是 `AnimationBehavior.preserve`。→ 卡拉 OK 填充**不能依赖 FrameClock** 做 60 fps；TV 默认跟 `pos`（10 Hz）走。

### 1.6 手机/桌面 `lib/pages/now_playing.dart`

`_LyricsState._onPosition` 同样只在 `app.lyricIndex`/`lines` 变时 `setState`；`_LyricRow` 纯文本 + `LyricsGeometry` 固定行高排版，**无 words 使用**。列为可选二期。

### 1.7 MCP

- `lib/mcp/tools_source.dart` `get_lyrics`（L56）：`format: plain|lrc|lines`；`lines` 只有 `startMs/text/translation`；`lrc` 给原始 `res.lrc`（插件普通 LRC，无逐字）。**目前 MCP 看不到 words**（建议加 `format:'words'` 或 `hasWords`）。
- `lib/mcp/tools_settings.dart`：`get_settings`（L502）、`set_setting`（L580）/`_applySetting`（L178），现有 key：`tvMode, reduceMotion, theme, swatch, language, debug, gainMode, eq, sleepTimerMinutes, sleepAfterTrack, libraryDefaultTab, lyricTranslation, keepRunning, miniLyric, trackChangeNotification, audioPerf, cacheLimitMB, cacheLimitBytes, mcp`。`lyricTranslation` 只是当前曲显式选择，不落盘。
- `clear_cache` categories 枚举 `api|images|audio|coverColors`（牵动 17 语言 + 设置页对话框 + 测试）→ **不要**把词级歌词塞进该枚举。

### 1.8 设置/偏好

- 持久化 `supportDir()/prefs.json`：`AppState._prefs()` 同步读、`_savePrefs({...})` 读改写合并。布尔范式（`miniLyric`）：`bool _x = _prefs()['x'] == true; set x(v) { _x = v; _savePrefs({'x': v}); }`。
- 设置页 `lib/pages/settings.dart`：`SettingsTab {general, shortcuts, plugins, mcp, about}`；`_GeneralTab`（L286）左列 `_Section(外观, _Appearance)` → `_Section(TV 性能, _TvPerf)`（tvMode/reduceMotion/debug 三行，L3380）→ 导入歌单 → `_Section(存储, _Storage)`；右列均衡器。行 `_row(height, label, right, hint:, onInfo:)`（L383），开关 `Toggle`（`lib/ui/toggle.dart` L14），三段 `Segmented`。
- l10n：`lib/l10n/app_*.arb` **17 个 locale**（zh 模板）；有测试要求新 key 存在于全部 17 个 locale 且不含 `·`。`settingsLyrics`（"歌词"）已存在但**没被引用**。
- 新开关落点：通用页左列 `_TvPerf` 之后新增 `_Section(title: l.settingsLyrics, child: _LyricsSettings())`。

### 1.9 差距清单

| 能力 | 现状 | 缺口 |
| --- | --- | --- |
| 逐字时间模型 | `m.LyricWord` 有 | UI `data.LyricLine` 没有；`_parseLyrics` 丢弃 |
| enhanced LRC `<t>` | `lrc.dart` 有 | `_parseLyrics` 丢失 |
| YRC | 网易云插件 `parseYrc` → `lines[].words` | eapi 是否返回 yrc 未证；名单行混入；宿主不消费 |
| TTML / lrclib YAML | 无 | 解析器 + 模型映射 |
| 多源探测/匹配/缓存/更新 | 无 | 全新模块 |
| 卡拉 OK 填充渲染 | 只有整行高亮 + 强调缩放 | 行内左→右裁剪填充且不重建 |
| 估算兜底 | 无 | 行时长线性 + 开关 |
| 设置 / MCP | 无 | 3 个 key + 设置行 + 文案 |

## 2. 外部数据源

### 2.1 格式对照

| 格式 | 来源 | 逐字写法 | 备注 |
| --- | --- | --- | --- |
| LRC | 通用 | 无（行级 `[mm:ss.xx]`） | 多数插件返回这个 |
| enhanced LRC (A2/ELRC) | 通用 | `<mm:ss.xx>word` | `lrc.dart` 已支持；插件没人用 |
| **YRC** | NetEase | `[lineStart,lineDur](wordStart,wordDur,0)word…`（毫秒绝对时间；第三位样本恒为 0，含义未知） | 插件已解析；无内嵌翻译（译文单独 LRC）；整行括号视为背景人声；常含名单行 |
| QRC | QQ | `text(sylStart,sylDur)`（文字在前），分发时是加密 XML+base64 | 宿主不需要（`qq:` id 可走 TTML DB `qq-lyrics/`） |
| TTML | AMLL / 苹果 | `<p begin end itunes:key ttm:agent>` + `<span begin end>`；`itunes:timing="Word|Line"` | 唯一原生支持翻译(`x-translation`)、音译(`x-roman`)、背景人声(`x-bg`)、对唱(agent)、ruby(`tts:ruby`) |
| Lyricsfile YAML | lrclib | `lines[].words[] { text, start_ms }`（**无 end_ms**） | `hasWordSync=true` 才有；无翻译 |
| LYS / ESLrc / LRC | amll-ttml-db 旁路导出 | `ncm-lyrics/{id}.lys` 等 | 可选，不必用 |

### 2.2 AMLL TTML DB（`github.com/amll-dev/amll-ttml-db`，CC0-1.0）

- 目录：`ncm-lyrics/`（ncm id）、`qq-lyrics/`（QQ songmid）、`am-lyrics/`（Apple id）、`spotify-lyrics/`（Spotify id）、`raw-lyrics/`（`[ts]-[githubId]-[rand].ttml`）、`metadata/`、`instructions/ttml-specification-en.md`。每个平台目录同时导出 `.ttml .lrc .yrc .qrc .lys .eslrc` 六种后缀（`ncm-lyrics/347230.yrc` 6,674 B）。
- `ncm-lyrics/index.jsonl`：**5,992,740 B / 3,935 行**（`{"id":"347230","metadata":[["album",["海阔天空"]],…],"rawLyricFile":"1713675230689-…ttml"}`）；`metadata/raw-lyrics-index.jsonl` 1.76 MB；`am-lyrics/index.jsonl` 4.39 MB、`qq-lyrics/index.jsonl` 2.74 MB。**太大，不适合 TV 按需拉**。
- 文件大小实测（ncm 随机 8 首 + 2 手工）：8.3 / 22 / 23.8(347230) / 27.4 / 29.2 / 31.3 / 35.2 / 42.4 / 40.4(1361348080) / 68.1 / 69.5 KB → **8–70 KB，典型 20–45 KB**。对 347230 的 5 个源 + GitHub raw 返回内容 `cmp` 逐字节相同。
- 许可：CC0-1.0（投稿人原创部分；第三方数据沿用原条款）。README 请求集成方链接仓库或展示每文件作者（`amll:meta key="ttmlAuthorGithubLogin"`）；禁止直接提交 raw Apple Music TTML；逐字误差容忍 ±100 ms。
- 真实文件特征（抽样 347230 / 1361348080 / 741291 / 411315635 / 2051253533 / 1991056669 / 1921487089）：
  - 根 `<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="…#metadata" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" xmlns:amll="http://www.example.com/ns/amll">`；**有的带 `itunes:timing="Word"`，有的完全没有 `itunes:timing`**（靠"`<p>` 里有没有带时间的 `<span>`"判定）。
  - `<head><metadata xmlns="">`：`<ttm:agent type="person|other|group" xml:id="v1|v2|v1000"/>`、`<amll:meta key="ncmMusicId|qqMusicId|appleMusicId|spotifyId|musicName|artists|album|isrc|ttmlAuthorGithub|ttmlAuthorGithubLogin" value="…"/>`（同 key 可重复；**一个文件可挂很多 ncmMusicId**，Señorita 一个文件 ~200 个 ncm id；`iTunesMetadata` 里可能有 `<songwriters>` 或 `<translations>/<transliterations>` sidecar）。
  - `<body dur="04:22.928"><div begin end>…<p begin end itunes:key="L1" ttm:agent="v1">`；`<p>` 内：带 `begin/end` 的 `<span>` 与**无时间的文本节点（空格，敏感）**；`<span ttm:role="x-translation" xml:lang="zh-CN|zh-Hans">`；`<span ttm:role="x-roman">`；`<span ttm:role="x-bg" begin end><span begin end>…</span><span ttm:role="x-translation">…</span></span>`；ruby 用 `tts:ruby="container|base|textContainer|text"`（样本 0 个用到，规范有）。
  - 时间格式：`MM:SS.fff`、`H:MM:SS.fff`（`3:56.360`）、`SS.fff`、`12.3s`；1–3 位小数（1 位=0.1 s）。
  - `x-translation` 实测：1361348080 有 84 个（`zh-CN`，**不带时间**，在 `<p>` 末尾）；741291 有 50 translation + 6 `x-bg` + sidecar `songwriters`；2051253533 有 36 translation + 36 roman；有的文件没有任何翻译。
  - 空白：文本节点里的 `" "` 是英文词间空格，必须保留；真实文件基本是单行无换行。

### 2.3 AMLL HTTP API（`https://api.amll.dev`，官方；OpenAPI `/api/ttml/openapi.yaml`）

全部匿名、`Access-Control-Allow-Origin: *`、`application/json`；**单 IP 平均 50 req/s**，超限 429。

| 方法/路径 | 参数 | 返回 | 说明 |
| --- | --- | --- | --- |
| `GET /v1/lyrics/get` | 至少一个：`id`（53 位整数，文件名派生，最高优先）、`filename`（须 `.ttml`）、`ncmMusicId`/`qqMusicId`/`appleMusicId`/`spotifyId`/`isrc`（可重复；**跨平台 AND、只返回最新一条**）；`format` 只接受 `ttml` | `{status:200, data: SongItem}`，`data.lyrics` 是完整 TTML 字符串，`format:"ttml"` | 按平台 id 的结果随库更新变化；按 `id`/`filename` 永久不变 |
| `GET /v1/lyrics/search` | 至少一个：`q`（无其它参数时生效；模糊匹配歌名/歌手/专辑/正文）、`musicName`、`artistName`、`albumName`、`lyricText`、`authorId`、`authorUsername`；`page`、`pageSize`(1–100) | `{status:200,data:{items: SongItem[], pagination}}`；**items 没有 lyrics，也没有 duration** | `SongItem`: `id, filename, createdAt, musicNames[], artistNames[], albumNames[], ncmMusicIds[], qqMusicIds[], appleMusicIds[], spotifyIds[], isrcs[], authorIds[], authorUsernames[]` |
| `GET /v1/lyrics/list` | `authorId/authorUsername/hasId/missingId/since/until/sort/order/page/pageSize/cursor/before` | 同上 | 全库浏览/增量（`since` 按 `createdAt`，来自文件名）；TV 不用 |
| `GET /v1/status` | 无 | `{status:"ok", version, build{commit,commitDate,buildTime,rustcVersion}, runtime{uptimeSeconds, lyricCount}}` | **唯一"版本/状态"接口；没有逐首 updatedAt / 更新检查接口** |
| `GET /v1/lrclib/search`、`/v1/lrclib/get?track_name&artist_name&album_name`、`/v1/lrclib/get/{id}` | LrcLib 兼容层 | **搜的是 AMLL 库不是 lrclib**；返回 `trackName/artistName/albumName/duration/plainLyrics/syncedLyrics`，**无 hasWordSync/lyricsfile**；`duration`=最高歌词时间戳；`instrumental` 恒 false | 对逐字无用，可作行级兜底 |
| `POST /v1/webhook/sync` | 需 Bearer（管理员） | — | 让服务器从 GitHub 同步，TV 不可用 |

实测（2026-01-02）：
- `GET /v1/lyrics/get?ncmMusicId=347230` → 200，26,080 B JSON；响应头 `etag: W/"dd8226e7…"`、`cache-control: public, max-age=604800, s-maxage=604800, stale-while-revalidate=604800`；**带 `If-None-Match` → 304（0 字节）✔ 支持条件请求**。
- `?ncmMusicId=1361348080` → 200，45,917 B；`?qqMusicId=0032UZe62rZk9K` → 命中同一文件。未知 id → 404 `{"status":404,"error":"Not Found",…}`。
- 延迟 0.45–0.93 s（20.198.86.114，TLS 0.23 s）。`/v1/status` → `version 0.1.0, lyricCount 3568`。
- 官方缓存建议：按 `id`/`filename` 取到的歌词"永久固定不变"，应长期缓存；按平台 id 或模糊搜索会返回新歌词，应配较短 TTL。
- **没有"这首歌有没有更新"的单曲接口**：更新只能 (a) 用平台 id 再查（有 ETag，可 304），(b) 用 `filename/id` 再查（内容不变，304 必中，只能确认没挂错），(c) `list?since=` 全库增量（不适合 TV）。

### 2.4 镜像与可达性（curl 实测 2026-01-02）

| 序 | URL 模板（`{id}`=平台 id） | ETag / 条件请求 | Content-Type / 缓存头 | 实测（347230） | 备注 |
| --- | --- | --- | --- | --- | --- |
| A | `https://api.amll.dev/v1/lyrics/get?ncmMusicId={id}`（或 `qqMusicId`） | `W/"…"`；`If-None-Match`→**304** | JSON，`max-age=604800` | 200 26 KB 0.45–0.93 s；404 JSON | 官方；50 rps/IP；`data.filename/id/createdAt/authorUsernames` 一处拿全 |
| B | `https://raw.githubusercontent.com/amll-dev/amll-ttml-db/refs/heads/main/ncm-lyrics/{id}.ttml`（或 `qq-lyrics/{qqid}.ttml`、`am-lyrics/`、`spotify-lyrics/`） | `"8a78…"`；`If-None-Match`→**304** | `text/plain; charset=utf-8`，`max-age=300` | 200 23,857 B 0.23–0.62 s；404 body 14 B | Fastly edge `sin`；**国内/电视网络可能被墙**；无 Last-Modified |
| C | `https://api.amllhub.bikonoo.com/api/v1/lyrics/ncm-lyrics/{id}.ttml` | 有 ETag 但 `If-None-Match`→**200**（不支持） | `application/ttml+xml`，`public, max-age=31536000, immutable` | 200 23,857 B 0.11 s；404 `lyric not found: 1` | 静态文件；同域另有兼容原生 API（2.5） |
| D | `https://amll.mirror.dimeta.top/api/db/ncm-lyrics/{id}.ttml` | `"…-ttml"`；`If-None-Match`→**304** | `application/ttml+xml`，`max-age=120, must-revalidate` | 200 0.84–4.0 s | 较慢 |
| E | `https://amll-ttml-db.stevexmh.net/ncm/{id}`（**无扩展名**） | `W/"…"`；`If-None-Match`→**200** | `text/plain`，`max-age=86400, stale-while-revalidate=604800` | 200 1.8 s；404 空 body | |
| F | `https://amll-ttml-db.gbclstudio.cn/ncm-lyrics/{id}.ttml` | `"69a069d6-5d31"` + `Last-Modified`；`If-Modified-Since`→**304** | `application/octet-stream`，`max-age=0` | 200 3.2 s；解析到 IPv6 | 只有 v6 的网络会不通 |
| G | `https://api.amllhub.bikonoo.com/v1/lyrics/get?ncmMusicId={id}` | 无 ETag | JSON，`max-age=3600` | 200 34.9 KB | 兼容 `api.amll.dev` 的 get/search；**无 list/status/webhook**；**30 req/min/IP**；仅偏移分页 |

README 明确说镜像列表**不是**优先级，建议多镜像 failover。推荐顺序（TV）：**A → B → C → F → E → D**（A 有 ETag/304、JSON 带 filename/author、限速最宽；B 权威但可能不可达；C 快且 immutable；F 支持 304；E/D 兜底）。G 只在 A 挂掉时当 API 备用。

### 2.5 amllhub API（`https://api.amllhub.bikonoo.com`，`/docs/api-native`）

`GET /v1/lyrics/search`、`GET /v1/lyrics/get`（参数、优先级、`ApiResponse<SongItem>` 形状同 `api.amll.dev`），但：**没有 `/v1/lyrics/list`、`/v1/status`、`/v1/webhook/sync`**；仅 `page/pageSize`（`page*pageSize ≤ 10000`），无 cursor；**限速 30 次/分钟/IP**；429 带 `Retry-After`；按平台 get `max-age=3600`，按 id/filename `public, max-age=31536000, immutable`。它是 `api.amll.dev` 的"兼容替代"。

### 2.6 lrclib.net

- Base `https://lrclib.net`；匿名可用；CORS `*`；**必须带 `User-Agent`（app 名+版本+主页/邮箱）**，不可改时用 `X-User-Agent` / `Lrclib-Client`。限速（每 IP，IPv6 按 /64）：通用/curl/浏览器 ~45/min，**带可识别 UA ~90/min**，注册客户端更高；429 带 `Retry-After`（必须遵守 + 随机抖动），建议串行 + 200–500 ms 间隔。
- `GET /api/get?track_name=&artist_name=&album_name=&duration=`：`track_name`、`artist_name` **必填**；`duration` 秒（1–3600，可选但推荐）——**服务端只在 duration 差 ≤ ±2 s 时命中**，否则 404 `TrackNotFound`；`album_name` 可选推荐。实测 `晴天/周杰伦/葉惠美/270` 命中 id 7920568（hasWordSync=true）；`duration=262` 命中另一条 (262, wordSync=false) → duration 用来分版本。
- `GET /api/get/{id}`：稳定 id；同结构；**无 ETag/Last-Modified 头**（实测只有 content-type）。
- `GET /api/search?track_name=&artist_name=`（或 `q=`）：≤20 条，返回完整记录（含 lyricsfile，一次 139 KB）；`GET /api/v2/search`（beta）只返回摘要：`id, trackName, artistName, albumName, duration, instrumental, hasWordSync, hasPlainLyrics, hasSyncedLyrics, hasLyricsfile`。
- 记录字段：`id, name, trackName, artistName, albumName, duration(秒), instrumental, hasWordSync, plainLyrics, syncedLyrics, lyricsfile`（YAML 恒有）。
- **Lyricsfile YAML**（`hasWordSync=true` 时 `lines[].words` 存在）实测（7920568）：
  ```yaml
  version: '1.0'
  metadata: {title, artist, album, duration_ms, instrumental, language}
  lines:
  - text: 故事的小黃花從出生那年就飄著
    start_ms: 29250
    end_ms: 35697
    words:
    - text: 故事的小黃花從出生那年就飄著
      start_ms: 29250
  ```
  - 字条目**只有 `text`、`start_ms`，没有 `end_ms`**（123 个 words 条目 vs 39 个 end_ms，全在行上）→ word.end 推导：下一个 word.start，最后一个 → 行 `end_ms`。
  - 粒度不一：有的行整行一个 word（等于没逐字），有的按短语（"吹著前奏望著天空 " + "我想起花瓣試著掉落"），有的按字/注音。**逐字质量参差**。
  - 没有 translation/romanization/bg 字段。
- 覆盖率：`海阔天空 Beyond` 前 6 条 hasWordSync 全 false；`晴天 周杰伦` 前 20 条里 5 条 true；`q=word sync` 0 条 → **明显低于 AMLL DB，只能当次级源**。
- 许可：文档未说数据库许可；只要求客户端标识与节制。`/docs.txt`、`/docs.md`、`/llms.txt`、`/db-dumps`（TV 不用）。

### 2.7 LDDC（`github.com/chenmozhijin/LDDC`，GPL-3.0，参考实现，**不抄代码**）

- 桌面逐字歌词下载匹配工具（Python/Qt）；源：QQ、酷狗、网易、Lrclib（`Source` 枚举 QM=1, KG=2, NE=3, LRCLIB=4；`auto_fetch` 默认 `(QM, KG, NE)`）；导出逐字 LRC/行级 LRC/enhanced LRC/SRT/ASS；格式转换覆盖 yrc/qrc/krc/lrc。
- `core/auto_fetch.py` 匹配策略（借鉴思想）：
  - 默认 `min_score = 55`（重载签名默认 60）；总超时 30 s。
  - **硬时长过滤**：`|track.duration − candidate.duration| > 4000 ms` 跳过；拿不到时长则跳过时长检查（我们按用户要求更严）。
  - 打分（同时搜 `artist-title` 与 `title` 两轮）：`title*0.5 + artist*0.5`，有专辑时 `max(上式, title*0.5 + artist*0.35 + album*0.15)`；`title_score < 30` 再 −35；`score > min_score` 才入候选。
  - 候选按分数降序，取第一个 fetch，`LyricsNotFound` 递归尝试下一个（最多 2 个）；各源并行搜；结果在"最高分 −15 以内"按 `verbatim+ts+roma` 组合择优，再按源优先级取。
  - 标题打分：`unified_symbol` 归一化+小写；相同 100；否则 `difflib.ratio*100`，并对公共前缀后的版本标签（`- Live`、`(Remix)`、`ver.`、`伴奏/纯音乐/inst/off vocal`、`tv size`…）归并加权（tag 匹配可抬到 ~0.7*sim+30）。
  - 歌手打分：拆 `/ & , 、 feat. (CV:…)` 等多家格式，逐名取最大相似度。
- 我们的简化版见 §3.3。

### 2.8 对比

| 源 | 逐字 | 翻译 | 定位 | 时长校验 | 限速 | 大小 | 许可/署名 | TV 适配 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 插件 YRC | 有（部分歌） | 有（ytlrc 等） | 同源同 id，零匹配 | 天然对齐 | 无额外请求 | 已在 `Lyrics` | 随源 | ★★★★★ |
| AMLL TTML 平台 id 直取 | ✔（人工，质量最高） | `x-translation/x-roman/x-bg` | ncm/qq id | 软校验（§3.3） | 50 rps/镜像各异 | 8–70 KB | CC0；建议展示作者 | ★★★★★ |
| AMLL 搜索匹配 | ✔ | ✔ | 歌名+歌手（+校验） | 软校验 | 50 rps | 同上 | 同上 | ★★★★ |
| lrclib | 部分（`hasWordSync`） | ✘ | 歌名+歌手+专辑+时长 ±2 s | 服务端 ±2 s | 45–90/min | 6–10 KB | 未声明；需 UA | ★★★☆ |
| 本地估算 | 假（匀速） | 用现有翻译 | 无需 | — | — | 0 | — | ★★★★（可关） |

## 3. 推荐设计

### 3.1 架构

```
插件 lyrics() ─► m.Lyrics (lines[].words 可能为空)
AppState._settleLyrics ─► _parseLyrics ─► data.LyricLine (行级: end/clearAt/translation)
                    └─(wordLyrics 开)─► WordLyricsService.resolve(track, raw)
                          0. 插件已给 words → provider=plugin（零网络）
                          1. 平台 id 直取 TTML（api.amll.dev → GitHub raw → 镜像）
                          2. title+artist 搜索 TTML → get → 校验
                          3. lrclib /api/get（±2s, hasWordSync）→ Lyricsfile YAML
                          4. 估算（estimateWordLyrics 开 时）→ 行级匀速填充
                    ▼
data.LyricLine 列表替换为胜出来源的逐字版本（带 words/end/estimated）
NpLyricsView(karaoke, position: app.pos, playing)
   └─ 仅 i == singing 的行用 _KaraokeRow 左→右填充
```

**替换而非叠加**：`lyricIndex`/`lyricAnchorIndex`/`seekLyric`/`_translationOn`/翻译默认值都读 `app.lyricLines`；叠加第二份行列表会有两套切分两套索引。代价：TTML 行切分不同时，`get_lyrics` MCP 和 `lyricsChanged` 快照会跟着变成 TTML 文本（`playerLyricsSnapshot` 目前用 `_lyricsRaw`，可保持不变）。TTML 晚到时会再 `notifyListeners()`，`rowsChanged` 让 `NpLyricsView` snap（可接受）。

### 3.2 模型与解析（新文件 `lib/music/word_lyrics.dart`，纯 Dart）

```dart
class LyricSyllable { final int start, end; final String text; }   // ms
class WordLine {
  final int start, end;            // end 0 = 未知
  final String text, translation;  // 原文（不含 x-translation/x-roman/x-bg）
  final String roman, bg;          // v1 不显示 roman；bg 不参与填充
  final List<LyricSyllable> words; // 空 = 仅行级时间（Line 模式/无逐字）
  final bool estimated;
}
class WordLyrics {
  final List<WordLine> lines;
  final String provider;      // 'plugin' | 'amll-ttml' | 'lrclib' | 'estimated'
  final String attribution;   // 'AMLL TTML DB · @EnchStudio'
  final String? ttmlId, filename; final int createdAt;
}
```

**`parseTtml(String xml)`**（用 `package:xml`，lock 已有 7.0.1，需提升为直接依赖）：

1. 根 `<tt>`；`itunes:timing` 仅提示；**逐字判定以 `<p>` 内有没有带 `begin` 的 `<span>` 为准**。按 local name 匹配、忽略前缀。
2. `<head><metadata>`：`amll:meta` → metadata（`musicName/artists/album/ncmMusicId/qqMusicId/…/ttmlAuthorGithubLogin`）；`ttm:agent` 丢；`songwriters` 丢；sidecar `translations` v1 不解析。
3. 遍历 `<body>` 下所有 `<p>`：
   - `begin` 必填；`end` 取 `end` 或 `begin+dur`，都无 → 下一行 start。
   - 直接子节点按序：文本节点 → 累加进 `text`（保留空格；`\n\r\t`→空格；行首尾 trim）；**两个 span 间文本节点的 `" "` 附到前一个 word 的 `text` 尾部**（宽度计入前词、时间不动）；首 word 之前的非空文本 → 从 `p.begin` 到首 word.start 的一个 word。
   - 带 `begin` 且无 `role` 的 `<span>` → 字/词 `{start, end(缺省→下一 span.start / p.end), text=span 全部文本}`。
   - `<span ttm:role="x-translation">` → 翻译候选 `(lang,text)`；取 `zh-Hans/zh-CN/zh/zh-Hant` 或第一个；**不进 words、不填充**。
   - `<span ttm:role="x-roman">` → `roman`（不显示）。
   - `<span ttm:role="x-bg">` → 内部递归收集（其内带时间 span 不算主 words）；去括号纯文本进 `bg`；不填充。
   - ruby（`tts:ruby="base"` 等）：只取 base 文本，标注丢弃。
   - 无任何带时间 span 的 `<p>` → `words=[]`（Line 模式）。
   - 无文本 `<p>`（空行/`amll:empty-beat`）：保留为间奏标记。
4. 时间：`hh:mm:ss.fff` / `mm:ss.fff` / `h:mm:ss.fff` / `ss.fff` / `12.3s`；1–3 位小数按十进制（`.5`=500 ms）；有冒号时 mm/ss<60。
5. 实体由 `package:xml` 解码（`&apos; &amp; &#x…;`）。
6. 后处理：按 start 稳定排序；同 start 合并；`end<=start` → 0；word end 倒挂/超出 p.end → 下一 word.start / p.end 钳制；words 早于 p.begin 钳到 p.begin。
7. 返回 `WordLyrics(provider:'amll-ttml')`；顶层纯函数，可 `Isolate.run`。

**`parseLyricsfile(String yaml)`**（`package:yaml`，lock 3.1.4）：`lines[].{text,start_ms,end_ms,words[].{text,start_ms}}`；word.end = 下一 word.start，最后一个 = 行 `end_ms`；`provider='lrclib'`。

**YRC**：宿主不解析（插件已解析成 `lines[].words`）；仅为测试/兼容在 `word_lyrics.dart` 提供 `parseYrc`（`[s,d](ws,wd,_)text`，整行括号=bg，可过滤名单行）。

**估算 `estimateLines(lineLevel)`**：只对 `words.isEmpty && !estimated` 且 `end` 可知的行（`end = 行 end>0 ? end : 下一行.start>start ? 下一行.start : start+4000ms 上限`；`end<=start` 不估）。**不做逐字切分**：填充 = 行内按字形宽度匀速 `(t−start)/(end−start)`——渲染层按已渲染字形宽度占比填充，CJK 宽/拉丁窄/空格自然体现，无需手写宽度权重表。只作用于原文行。

**对齐校验 `timingAgreement(ttml, pluginLrc)`**：插件 LRC 非空非名单行 start 列表 A，TTML 非空行 start 列表 B；每个 b 找 A 最近者 `|b−a| ≤ 500 ms` 记命中；返回命中数 / min(|A|,|B|)。347230：TTML L1 18.432 vs LRC 18.466（34 ms 差），基本逐行对齐。

### 3.3 匹配规则（用户要求：**必须同时匹配 歌名 + 歌手 + 时长**）

**归一化**：NFKC（全角→半角）、小写、去首尾空白、合并连续空格、统一 `·・•`/`&`/`and`/`、`/`×`。标题额外区分版本 tag（`- Remastered`、`(Live)`、`(Official…)`、`- 伴奏`、`(Inst.)`、`tv size`…）：先比原名；不等再比去 tag 主标题，主标题相等且 tag 集合相同 → 同版本；tag 不同降分。

- **歌名**：`titleSim = max(ratio(normA,normB), ratio(stripTags(normA), stripTags(normB)))`（自写归一化 Levenshtein，~30 行）；**要求 ≥ 0.80** 或归一化后相等。
- **歌手**：两边 `artistNames` 按 `, / 、 & feat. ft. with × x` 拆成集合；每个 track 歌手在候选里取最大 `ratio`；**至少 1 个共同歌手 sim ≥ 0.80**（或交集非空且长度 ≥ 2 字）；候选多出的合唱者不否决。
- **时长（硬条件）**：
  - lrclib：服务端 ±2 s（`duration` 传 `round(track.duration/1000)`），命中后再核 `|record.duration − trackDurSec| ≤ 2`。
  - TTML（没有真实音频时长，§0-5）必须同时满足：`track.duration > 0`（未知则**不允许**搜索源，只允许 id 直取）；`ttmlEnd ≤ trackDurMs + 5 s`；并且 (a) 插件 LRC 可用时 `timingAgreement ≥ 0.5`（防同名 Live/伴奏/试听），或 (b) 无 LRC 时 `ttmlEnd ≥ 0.4 × trackDurMs` 且 `ttmlEnd ≥ trackDurMs − 90 s`（容忍尾部名单）。不满足 → 不匹配，换下一候选/下一源。
  - 插件 YRC：同曲同 id，不做时长校验。
- **候选排序**：`createdAt` 新者优先（`/v1/lyrics/search` 本身按相关度→时间→id）；最多取前 **3** 个候选各 `get` 一次（按 `id` 或 `ncmMusicId`），验证通过即停；搜索 + ≤3 get 在 15 s 总预算内。

### 3.4 Provider 链（优先级）

| # | Provider | 何时用 | 通过条件 |
| --- | --- | --- | --- |
| 0 | **plugin**（YRC / enhanced LRC words） | `raw.lines` 任一有 `words` | 直接采用；缺翻译用 raw 自带 |
| 1 | **amll-ttml @ 平台 id** | 能映射出 `ncmMusicId`/`qqMusicId`（§1.1） | 解析成功、行非空；时长规则；有插件 LRC 时做对齐校验 |
| 2 | **amll-ttml @ 搜索** | 无 id 或 id 直取 404/校验失败，且 `duration>0`、title/artist 非空 | `/v1/lyrics/search?musicName=&artistName=&pageSize=10` → 过滤 → 前 3 个 candidate `get`；titleSim≥0.8 且歌手命中 且时长规则；TTML 自身 `musicName/artists` 元数据再核一次 |
| 3 | **lrclib** | 以上都失败/不可达 且 `duration>0` | `/api/search?v2` 只留 `hasWordSync && |dur−trackDur|≤2 && title/artist 命中` → `/api/get/{id}`；或直接 `/api/get?...duration=` | `hasWordSync==true` 且 ±2 s 且 title/artist 命中；只取真正多 word 的行 |
| 4 | **estimate** | `estimateWordLyrics` 开 且 行级歌词非空 | 行级 `WordLine` 标 `estimated` |
| 5 | 无 | `wordLyrics` 关 / 全失败 | 现状：行级高亮 |

**翻译优先级**：TTML `x-translation`（zh 优先）→ 插件 raw 行 `translation`（按 start 最近，≤ 500 ms；现有 `_near` 是 100 ms，词级行切分可能略偏）→ 空。lrclib/估算无翻译 → 用插件译文。`hideLyricTranslation` 是插件内部设置，宿主读不到，TTML 带来的翻译不受其控制；显隐仍由现有 `_translationOn`（默认中/日/韩开、英文关）决定。**翻译行、`x-roman`、`x-bg` 永远不填充。**

### 3.5 拉取、缓存与更新（"每次打开拉取更新"）

**磁盘**：`supportDir()/word-lyrics/`（不随 `cacheRoot` 变、不被 `clear_cache api` 清）：
```
word-lyrics/ttml/ncm/{ncmId}.ttml + {ncmId}.meta.json
word-lyrics/ttml/qq/{qqId}.ttml  + {qqId}.meta.json
word-lyrics/lrclib/{lrclibId}.json
word-lyrics/index.json   # 小表：track.key → {provider, file, lrclibId?, resolvedBy, checkedAt, notFoundUntil?}
```
`meta.json`：`{provider, ttmlId?, filename?, createdAt?, etag?, lastModified?, fetchedAt, checkedAt, lastOpenAt, author?, resolvedBy:'id'|'search', durationMs}`。原子写（`.tmp` + rename）。上限 64 MB / 2000 首，按 `lastOpenAt` 淘汰。解析结果内存缓存 `_wordCache[track.key]`；读盘/解析/网络结果在 `Isolate.run` 后回主 isolate。

**触发**（合并到 `AppState._maybeRefreshWordLyrics()`）：① `setNpOpen(true, …)` 且 `npTab == NpTab.lyrics`；② `setNpTab(NpTab.lyrics)` 且 `npOpen`；③ `_settleLyrics` 完成且 `npOpen && npTab == NpTab.lyrics`（歌词页开着切歌）。

**模式**（`wordLyricsUpdate`）：`open`（默认）=每次打开检查，同一 track 60 s 防抖；`daily`=`now − checkedAt ≥ 24 h`；`off`=有缓存永不检查。`wordLyrics == false` → 什么都不做。

**检查内容**：
- `plugin`/`estimated`：无。
- `amll-ttml` 且 `resolvedBy == id`：**条件 GET**，带 `If-None-Match: <etag>`（F 主机用 `If-Modified-Since`）。`304` → 只更新 `checkedAt`；`200` 内容 hash 变了 → 解析 → 校验 → 替换 + `notifyListeners()`；`200` 相同 → 只更新 `checkedAt/etag`；`404` → 保留旧缓存，记 `notFoundUntil = now + 24 h`（避免每次打 6 个 404）。`resolvedBy == search`：`open` 时重新搜索（但 lrclib 搜索最多 6 h 一次），发现更新的 `createdAt/filename` 才替换。**任意权威主机 404 = 库里没有该 id**（镜像同源）；网络错误/超时/5xx/429 不是 404 → 主机冷却 10 min（内存），继续下一主机。
- `lrclib`：没有条件请求头 → 最多每 6 h（`open` 模式下 ≥30 min）一次 `/api/get/{id}`；`hasWordSync` 仍真且内容 hash 变化才替换。
- **主机顺序**：A `api.amll.dev/v1/lyrics/get?ncmMusicId={id}` → B `raw.githubusercontent.com/…/{folder}/{id}.ttml` → C `api.amllhub.bikonoo.com/api/v1/lyrics/ncm-lyrics/{id}.ttml` → F `amll-ttml-db.gbclstudio.cn/ncm-lyrics/{id}.ttml` → E `amll-ttml-db.stevexmh.net/ncm/{id}` → D `amll.mirror.dimeta.top/api/db/ncm-lyrics/{id}.ttml`；A 挂掉时 G（amllhub `/v1/lyrics/get`）可作 API 备用。
- 超时：连接 3 s、单请求总 6 s、整链 15 s；并发 1（全局单 worker，同 key 合并）。HTTP 走全局 `HttpOverrides`（已套 `systemProxy()`，`main.dart` L65），或显式 `systemProxy()`（同 `updater.dart`）。
- 请求头：`User-Agent: JMusic/<version> (+repo URL)`（lrclib 要求；不放个人邮箱）、`Accept: text/xml, application/json;q=0.9, */*;q=0.5`。**不带任何 cookie / 账号 id / token**。
- 429 读 `Retry-After` 冷却该主机；**始终先给缓存（哪怕过期）**，更新纯后台、不弹错、不阻塞；离线/全挂 = 缓存 → 插件 words → 估算 → 行级。
- **更新状态（设置行 hint）**："上次检查 12:30 · AMLL TTML DB · @EnchStudio"，失败显示"离线，使用缓存"。`get_settings.lyrics` 也带 `{provider, checkedAt, attribution}`。

### 3.6 卡拉 OK 渲染（`lib/tv/np/np_lyrics.dart`）

```dart
class NpLyricRow { final String main; final String? sub; final int startMs;
  final int endMs;                  // 0 = 未知
  final List<LyricSyllable>? words; // null/空 = 无逐字
  final bool estimated; }
```
`NpLyricsView` 新增 `ValueListenable<double>? position`（`app.pos`）、`bool playing`、`bool wordLyrics`。`_rowsEqual` 增加 `identical(a.words, b.words)` 与 `endMs/estimated` 比较（列表由 AppState 一次性构建，身份稳定）。

**仅活动行填充**：`i == singing`（即使 `picked` 在别处）；非活动行、`sub` 译文、bg、`singing == -1`（间奏/clearAt 后）一律静态。底字 = 白 α≈0.34，亮字 = 白 α≈0.96（可选 accent）。

**布局（geom 变才重算，`_FillPlan` 缓存）**：
1. 与 `_measureHeight` **完全同参**的 `_lyricStyle(mainSize, w: w800, c, h: 1.24, ls: 0.25)` + `cjkSpan(text, style)`，`TextPainter(maxLines: 4, ellipsis: '…')`，`layout(maxWidth: textW)`；`textW` 与 `_computeGeom` 同式。
2. `computeLineMetrics()` → 每视觉行 `{top, height, width}`；`totalWidth = Σ width`。
3. 把每个 word 的字符区间用 `getBoxesForSelection(TextSelection(...))` 映射到视觉行框 `(left, top, right)`；跨行的 word 按行拆段；得到阅读顺序（行从上到下、行内左→右）的 `segments[{wordIndex, lineIndex, x0, x1, cumStart, cumWidth}]`。
4. 空格已附在前一词文本尾（宽度自动计入，时间不动）；独立空格 span 按 0 宽处理。
5. 省略号裁掉的字符 `getBoxesForSelection` 返回空 → 宽 0 → 走完剩余时间时 `fill` 停在 1.0（视觉已满）。

**`fillFraction(tMs)`**：`words` 非空 → 二分找 `w.start ≤ t < w.end`；`t < 首字.start`→0；词间隙 → `cumStart(next)/total`；`t ≥ 末字.end`→1；词内 `(cumStart + (t−start)/(end−start)·cumWidth)/total`。`estimated`/无 words → `((t−start)/(end−start)).clamp(0,1)`（end 未知 → 0）。钳制 [0,1]。

**绘制（`_KaraokeRow`，照抄 `_NpEmphasis` 的 `RenderProxyBox + ValueNotifier` 范式）**：底 `tp.paint(canvas,0)`（暗）；亮：对每个视觉行 i：若 `cumEnd_i ≤ cumFill` → `clipRect(lineRect_i)`；若 `cumStart_i < cumFill < cumEnd_i` → `clipRect(lineLeft, lineTop, width = cumFill − cumStart_i)`；否则不画；每段 `save/clipRect/tp.paint(亮色)/restore`（≤4 行）。`TextPainter` 建一次缓存，每帧只 clip + 两次 paint，不重新 layout。每帧只 `markNeedsPaint()` 该行的 `RepaintBoundary` 层（`_buildRow` 里卡拉 OK 行包一层），**不 setState、不重建 Stack**。

**时间源/帧率**：
- 输入 `ValueListenable<double> position`（`app.pos`，10 Hz）+ `playing`。
- `reduceMotion`（TV 默认开）：**不建 Ticker**；每次 `pos` 变化 → `notify` → `markNeedsPaint`：10 Hz 阶梯填充（每步 ~100 ms；一行 6 字 ≈ 300 px → 每步 ~30 px，可接受）。可选优化：每次 pos 到达时在行内 `ValueNotifier` 跑 120 ms 线性补间（仍是 markNeedsPaint）。
- `motionEnabled`：`_NpLyricsViewState` 的 `Ticker`（`TickerProviderStateMixin` 已有）只在 `singing ≥ 0 && playing && wordLyrics` 时运行：每帧 `t = lastPosMs + (frameNow − lastPosAt)` 外推；新 `pos` 到达重置 `lastPosAt`；差 > 250 ms（seek/scrub）直接对齐；每帧只更新 `fillNotifier`。不用 FrameClock（TV 上它不跑）。
- 暂停：Ticker 停，填充冻结；`playing=false` 由 app 通知重建传入。seek/拖进度条：`pos` 跳变 → 重算自动 snap。切行：旧行变回普通行，新行按绝对时间算，无需初始化。拾取模式：填的仍是 `singing` 行（picked 字号更大，geom 变 → `_FillPlan` 重建）。`clearAt`/间奏 `singing==-1` → 不填。

**data 层**：`data.LyricLine` 加可选命名参数 `{List<LyricSyllable> words = const [], int end = 0, bool estimated = false}`（保持 `(text, trans, [start, clearAt])` 位置参数兼容）。`_parseLyrics` 保留 `words`/`end`（`m.LyricWord`→`LyricSyllable`）；`clearAt`：若 `end>0 && 下一行.start > end + 100` → `clearAt = end`；下一行空行沿用现有规则；`end==0` 由估算/下一行补。`tv_now_playing._rightColumn` 传 `endMs/words/estimated` 与 `position: app.pos, playing: app.playing, wordLyrics: app.wordLyrics`。

### 3.7 设置项与 MCP

| key | 类型 | 默认 | 含义 |
| --- | --- | --- | --- |
| `wordLyrics` | bool | `true` | 逐字歌词（卡拉 OK）总开关；关 = 现状、不发任何请求 |
| `wordLyricsUpdate` | `open｜daily｜off` | `open` | 打开歌词页时 TTML 更新检查：每次打开 / 每天一次 / 不检查 |
| `estimateWordLyrics` | bool | `true` | 非 TTML/YRC 行的估算兜底（行时长匀速）；关：只整行高亮 |

默认理由：`wordLyrics=true` 是功能存在意义（关掉即回现状）；`estimateWordLyrics=true` 否则多数歌开启后"没反应"；`wordLyricsUpdate=open` 即用户要求的"每次打开拉取更新"。隐私 hint："开启后会向 AMLL TTML DB / lrclib 发送歌名、歌手、专辑与时长以查找逐字歌词（不发送账号信息）"。

**设置页**：`_GeneralTab` 左列 `_TvPerf` 之后 `_Section(title: l.settingsLyrics, child: _LyricsSettings())`，三行 `_row(72, …)` + `_rule()`：① 逐字歌词 `Toggle`；② TTML 更新 `Segmented([每次打开, 每天, 关闭], width: 216)` + 上次检查状态 hint；③ 估算逐字时间 `Toggle`。（`wordLyrics==false` 时后两行可一直显示、hint 说明。）

**l10n 17 个 `app_*.arb` 全加**（zh 模板，其余可先用英文）：`settingsWordLyrics`、`settingsWordLyricsHint`、`settingsWordLyricsUpdate`、`settingsWordLyricsUpdateOpen|Daily|Off`、`settingsWordLyricsUpdateHint`、`settingsEstimateWordLyrics`、`settingsEstimateWordLyricsHint`、`settingsWordLyricsAttribution`；然后 `flutter gen-l10n`。

**MCP `tools_settings.dart`**：`set_setting` 增 `wordLyrics`、`wordLyricsUpdate`、`estimateWordLyrics`（同步 `description`、schema 的 key 描述、`_applySetting` default 错误文案）；`get_settings` 加 `"lyrics": {wordLyrics, wordLyricsUpdate, estimateWordLyrics, provider, checkedAt, attribution}`。（可选）`tools_source.dart get_lyrics` 加 `format:'words'`。

### 3.8 隐私/许可

- 只发：AMLL 搜索（歌名/歌手/专辑/歌词关键词）或 lrclib（`track_name/artist_name/album_name/duration`）或平台 id（ncm/qq）；**从不发** user id、cookie、设备 id、MCP token。UA 固定 `JMusic/<version> (+repo URL)`。
- AMLL TTML DB CC0-1.0：无需署名但 README 请求链接/作者；设置行 hint / 关于页写"逐字歌词来自 AMLL TTML DB（CC0）与 lrclib；作者 @xxx"，`THIRD_PARTY_NOTICES(.zh-CN).md` 加一段。lrclib 未声明数据许可，按接口要求标识客户端、克制请求。LDDC 是 GPL-3.0：**只借鉴阈值/权重思路，不复制代码**。

## 4. 风险与边界

**解析**
- XML 命名空间：`ttm:role`、`itunes:key`、`itunes:timing`、`ttm:agent`、`amll:meta`、`xml:lang`、`tts:ruby`；`<metadata xmlns="">` 重置默认 ns；`itunes:songPart`/`song-part` 两种拼写。按 local name 匹配。
- 实体：`&apos; &quot; &amp; &lt; &gt; &#x…;`（1361348080 全是 `&apos;`）。
- 空白敏感：span 间文本节点 `" "` 是英文词间空格；保留、不跨 span 自动补、不合并连续空格（trim 后最多一个）。
- ruby：只取 `tts:ruby="base"`；注音时间不进主 words（样本没用过）。
- `x-bg`：自带时间 span + translation/roman，时间可能与主行重叠；**不进主 words、不填充**（v1 可丢弃）。
- `x-translation`/`x-roman`：无时间、在 `<p>` 末尾，**绝不能当词**；多语言挑 zh-Hans/zh-CN/zh/zh-Hant 或第一个；sidecar 与内联可能重复 → 只取内联。
- `itunes:timing="Line"` 或无带时间 span → `words=[]`，交给估算（估算关则整行高亮）。
- 时间格式：`H:MM:SS.fff`（`3:56.360`）、`SS.fff`、`12.3s`；1 位小数=0.1 s；只有 `dur` 无 `end`。
- 行 end 缺失/`end<=start` → 下一行 start；词 end 倒挂/超 `p.end` → 下一词 start / `p.end`。
- 一个文件挂多个平台 id（Señorita ~200 个 ncm id）：直取没问题；校验元数据时不要求唯一。
- 同 start 两个 `<p>`（不同 agent 对唱重叠，规范允许）：单列表模型只能"最后一个 start ≤ t 的行"为活动行，重叠行会提前切走；少数，接受。
- 大文件 40–70 KB：解析在 isolate；单文件上限 512 KB。
- 空 `<p>`/`amll:empty-beat` → 间奏标记。
- YRC 名单行（`作词 : …` 等）被插件保留 → 会在开头；宿主可在 `_parseLyrics` 过滤全部行都匹配名单前缀的（需测试防误杀）。

**匹配/时长**
- **TTML 没有真实时长**（§0-5）：对用户"必须匹配时长"的有意放宽（不超长 + 对齐率/下界），在实现注释与设置 hint 说明。
- 同名不同版本（Live/伴奏/Remix/试听）：靠 `timingAgreement` 与 `ttmlEnd ≤ trackDur+5 s` 拦截；仍可能误中（同录音室版时长差 <5 s 且歌词时间几乎一致——无害）。`duration==0` → 禁止搜索源。
- 歌手写法差异（大小写、简繁、`feat.`/`&`/`、`、CV 写法）：归一化 + 集合匹配；不做简繁转换。
- lrclib：`/api/get` 404 是"没这条签名"不是"库里没歌"；`/api/search` 一次 139 KB（含 lyricsfile），优先 v2 摘要；服务端 ±2 s。
- 限速：amll.dev 50 rps（单 IP 共享）；amllhub 30/min；lrclib 45–90/min → 每次打开只 1 条链 + 每 track 60 s 防抖 + 404 24 h 记忆 + lrclib 6 h 节流；429 读 `Retry-After` 冷却主机。

**网络/环境**
- 可达性未知：`raw.githubusercontent.com` 国内常见被墙；`api.amll.dev`（20.198.86.114）、amllhub（154.37.222.120）、dimeta、gbcl（IPv6）可能不通 → 多主机 + 短超时 + 404 记忆 + 失败冷却；离线/全挂 → 缓存 → 插件 words → 估算 → 行级，静默。
- TV 2 GB / Mali-G31：网络/解析不在主线程；`NpLyricsView` 只重绘活动行层；禁止 10 Hz 重建整页（现有 `_onPos` 只在 singing/anchor/lines 变时 setState，保持）；`_FillPlan` 只在 geom/宽度/行变时重算。
- `reduceMotion`（TV 默认）：`FrameClock` 不跑，不能依赖它；Ticker 只在 `motionEnabled`。
- 代理：走全局 `HttpOverrides`（`systemProxy()`）。
- 存储：Android 用 `androidSupportDir`；64 MB 上限 + 按 `lastOpenAt` 淘汰。

**渲染**
- 长行换行（maxLines 4、`…`）：按视觉行阅读顺序填充（不能用整块横向渐变——换行后第二行左端会被提前点亮）；用 `computeLineMetrics + getBoxesForSelection`；布局参数必须与 `_measureHeight` 完全一致。
- CJK/Latin 空格：保持 TTML 显式空格；不自动插；估算行宽度由真实字形决定。
- 译文不填、roman 不显、bg 不填、picked 与活动行重叠、`singing==-1`。
- 10 Hz 阶梯 vs 60 fps：暂停/seek 对齐 `pos`；Ticker 只在 `singing ≥ 0 && playing` 时跑，页面不可见/关闭要 dispose/停。
- `_rowsEqual` 若深比较 words 有 O(n·m) → 用列表身份（AppState 换歌词时新建列表）。
- 词级到达重解析 → `rowsChanged` → `_snapAll` 滚动 snap（可接受；v2 可保留锚点）。
- `TvNowPlayingPage` 是否每次 build 都重渲染 `NpLyricsView` 需实现时核对（`playing` 变化要能传到 Ticker 的开关）。

**其它**
- `data.LyricLine` 构造点在很多测试里（`test/tv/tv_now_playing_test.dart`、`test/pages/now_playing_test.dart`）→ 新字段用可选命名参数。
- 17 个 l10n + gen 产物一起提交，有测试强制。
- `state.dart` 正被并发 WIP 修改（冲突风险高）→ 新逻辑放新文件，state 只加最小接线。
- TTML 替换行后 `get_lyrics` MCP / `lyricsChanged` 文本变成 TTML（`playerLyricsSnapshot` 仍用 `_lyricsRaw`，可不变）。

## 5. 文件级实施计划

| # | 文件 | 改动 | 估时 | 风险 |
| --- | --- | --- | --- | --- |
| 1 | `lib/music/word_lyrics.dart`（新，纯 Dart） | `LyricSyllable/WordLine/WordLyrics`；`parseTtml`(xml)、`parseLyricsfile`(yaml)、`parseYrc`；`estimateLines`；`timingAgreement`；`normalizeName/titleSimilarity/artistMatch`；时间解析 | 1–1.5 d | 用真实 fixture 347230/1361348080/741291/2051253533/1921487089 做单测；纯函数、可 isolate |
| 2 | `lib/music/word_lyrics_provider.dart`（新） | 主机链、条件 GET、超时/冷却/404 记忆、`resolve`/`revalidate`、匹配（3.3）、lrclib 客户端（UA、节流、`Retry-After`）；注入 `HttpGet` 便于测试 | 1–1.5 d | 网络边界只在此；不做 UI |
| 3 | `lib/cache/word_lyrics_store.dart`（新，可并入 2） | `supportDir()/word-lyrics/` 读写、meta、`index.json`、原子写、64 MB/2000 条淘汰 | 0.5 d | 临时目录测 |
| 4 | `pubspec.yaml` | 直接依赖 `xml: ^7.0.1`、`yaml: ^3.1.4`（lock 已有传递依赖） | 0.1 d | 不改 lock 版本 |
| 5 | `lib/data.dart` | `LyricLine` 加可选命名 `words/end/estimated` | 0.2 d | 保持位置参数兼容 |
| 6 | `lib/state.dart` | `_parseLyrics` 保留 words/end、`clearAt=end` 规则、名单行过滤（可选）；`wordLyrics`/`wordLyricsUpdate`/`estimateWordLyrics` 字段+setter（`_savePrefs`）；`_wordLyricsStatus`；`_maybeRefreshWordLyrics()` 接线 `setNpOpen`/`setNpTab`/`_settleLyrics`；按 `track.key`+代际号防串台 | 1–1.5 d | **并发 WIP，冲突风险高**；改动集中 |
| 7 | `lib/tv/np/np_lyrics.dart` | `NpLyricRow` 加字段；`_rowsEqual`；`NpLyricsView` 加 `position/playing/wordLyrics`；`_FillPlan`（line metrics + boxes）；`_KaraokeRow`（两遍 paint + clip）；Ticker（仅 `motionEnabled`）；RepaintBoundary | 1.5 d | 最难点；布局参数与 `_measureHeight` 一致；TV 实测 |
| 8 | `lib/tv/tv_now_playing.dart` | `_rightColumn` 传 words/end/estimated 与 `app.pos/app.playing/app.wordLyrics` | 0.2 d | |
| 9 | `lib/pages/settings.dart` | `_LyricsSettings` Section（Toggle / Segmented / Toggle + 状态 hint） | 0.4 d | |
| 10 | `lib/mcp/tools_settings.dart` | `set_setting` 三 key；`get_settings.lyrics`；description/schema/默认错误文案 | 0.2 d | |
| 11 | `lib/l10n/app_*.arb` ×17 + gen | 新增 ~10 个 key | 0.3 d | 测试强制 17 locale |
| 12 | 测试：`test/music/word_lyrics_test.dart`、`word_lyrics_provider_test.dart`、`test/tv/np_karaoke_test.dart`，更新 `tv_now_playing_test.dart` | 解析 fixture、估算、匹配/时长（含 347230 的 63 s 例）、主机链（fake HTTP：304/404/超时/回落）、填充分数（换行/省略/估算）、`_rowsEqual`、设置/MCP | 1–1.5 d | |
| 13 | `THIRD_PARTY_NOTICES(.zh-CN).md`、`docs/` | AMLL TTML DB（CC0）与 lrclib 说明/链接 | 0.2 d | |
| 可选 | `lib/pages/now_playing.dart` + `lyrics_geometry.dart` | 手机/桌面卡拉 OK（复用 `_FillPlan`） | +1–2 d | 二期 |
| 可选 | `lib/mcp/tools_source.dart` | `get_lyrics` `format:'words'` | +0.2 d | |

合计 **约 6–8 人日**（TV 范围，含测试与文案）。顺序：1 → 4 → 解析测试 → 2/3 → 6（先做插件 words 透传 + 估算 + 设置）→ 7/8 → 9/10/11 → 13。可先落"模型透传 + 估算 + 卡拉 OK 渲染"（不联网）作为第一个 PR，再接 provider/更新检查。

## 6. 关键不确定项（实现前确认/验证）

1. **内置网易云插件今天是否真的填 `words`**：它发 eapi `yv:0/ytv:0/yrv:0`；匿名 web 接口无视 yv 都返回 yrc，但 eapi 可能遵守。验证：真机播放一首有 YRC 的歌（1361348080 / 33894312），看 `raw.lines[].words` 是否非空（MCP `get_lyrics` 加 words 输出或打日志）。这决定第 0 优先级 provider 是否实际可用。
2. **电视实际网络**对 `api.amll.dev`、GitHub raw、各镜像、`lrclib.net`（Cloudflare）的可达性与延迟（本次只从开发机探测）。
3. **TTML 时长校验的松紧**：用户要求"必须 title+singer+duration"，但 TTML `body dur` 不是音频时长（海阔天空差 63 s）。方案是"≤ trackDur+5 s 且（LRC 对齐率 ≥ 50% 或 ttmlEnd ≥ trackDur−90 s）"。需产品确认接受；否则 TTML 搜索匹配只能用于插件 LRC 对齐可用的歌。
4. **插件 YRC 与 TTML 的优先级**：本设计插件 YRC 第 0、TTML 第 1（零网络、与当前音轨完全对齐、带网易云译文）；若更看重 TTML 的 `x-translation/x-roman/x-bg` 与人工质量，应把 TTML 提前或做成可选。需确认。
5. **翻译来源**：TTML `x-translation` 与插件译文可能不同；`hideLyricTranslation` 是插件内部设置、宿主读不到，TTML 翻译不受其控制。是否要读插件设置或保持独立，需确认。
6. **lrclib 数据许可与长期稳定性**：文档未写数据库许可；word-sync 覆盖率/质量参差；是否纳入第 3 优先级（或仅可选）需再评估。
7. **"每次打开拉取更新"的效果**：只对"同一平台 id 后来收录了更好的 TTML"有效，映射变化不频繁，条件 GET 大多数时候是 304。是否需要"每天全量 `since` 增量"（TV 不建议）。
8. 是否要显示 `x-bg`/对唱重叠行；v1 全部丢弃/单行模型。
9. 手机/桌面是否也要卡拉 OK（本次只设计 TV `NpLyricsView`）。
10. 默认值（`wordLyrics=true`、`estimateWordLyrics=true`、`wordLyricsUpdate=open`）是否接受；若担心第三方网络请求/隐私可改默认 `off`。

## 7. 参考链接

- AMLL TTML 格式：https://amll.dev/guides/lyric/ttml.html ；各格式（YRC/QRC/LRC A2/LYS/TTML）：https://amll.dev/guides/lyric/formats.html
- AMLL HTTP API 概览：https://amll.dev/reference/http-api/overview ；原生接口：https://amll.dev/reference/http-api/native ；系统接口：https://amll.dev/reference/http-api/system ；LrcLib 兼容层：https://amll.dev/reference/http-api/lrclib ；OpenAPI：https://amll.dev/api/ttml/openapi.yaml
- amll-ttml-db（CC0）：https://github.com/amll-dev/amll-ttml-db ；TTML 规范：https://github.com/amll-dev/amll-ttml-db/blob/main/instructions/ttml-specification-en.md ；镜像站说明：https://amlldb.bikonoo.com/mirror.html
- AMLL Hub 原生 API：https://amllhub.bikonoo.com/docs/api-native
- lrclib：https://lrclib.net/docs · https://lrclib.net/docs.txt · https://lrclib.net/llms.txt · Lyricsfile：https://lrclib.net/lyricsfile
- LDDC（GPL-3.0，仅借鉴思路）：https://github.com/chenmozhijin/LDDC （`LDDC/core/auto_fetch.py`、`LDDC/core/algorithm.py`、`LDDC/core/api/lyrics/lrclib.py`）
- 仓库内：`lib/music/models.dart`、`lib/music/lrc.dart`、`lib/state.dart`、`lib/data.dart`、`lib/tv/np/np_lyrics.dart`、`lib/tv/tv_now_playing.dart`、`lib/pages/now_playing.dart`、`lib/pages/lyrics_geometry.dart`、`lib/pages/settings.dart`、`lib/mcp/tools_settings.dart`、`lib/mcp/tools_source.dart`、`lib/motion.dart`、`lib/ui/frame_clock.dart`、`lib/cache/requests.dart`、`lib/cache/swr.dart`、`assets/bundled_plugins/netease/index.js`、`assets/bundled_plugins/all-music/index.js`、`docs/plugins.md`
