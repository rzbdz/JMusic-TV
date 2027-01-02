<div align="center">

# JMusic TV

**你的音乐，搬上大屏。**

面向电视遥控器的 Android TV 音乐播放器，基于 [JMusic](https://github.com/zhuzhengjundev/JMusic) 的 Android 框架搭建；JMusic 本身是 [YesPlayMusic](https://github.com/qier222/YesPlayMusic) 的 Flutter 重写版。

[![License](https://img.shields.io/badge/license-GPL--3.0-8FE3C0?style=flat-square)](./LICENSE)

简体中文 | [English](README.en.md)

</div>

## 界面预览

TV 实拍截图放在 [`docs/tv/shots/`](docs/tv/shots/)。

<p align="center">
  <img src="docs/tv/shots/np-karaoke.gif" width="720" alt="逐词歌词 (TTML / YRC karaoke)">
  <br>
  <sub><b>逐词歌词（TTML / YRC karaoke）</b>：歌词按词逐个扫色，每个词按自己的时间点推进；封面右下角的 <code>TTML</code> 徽标表示当前曲目用的是逐词歌词（根据封面亮度自适应浅色 / 深色毛玻璃）。</sub>
</p>

| 首页 | 发现 | 音乐库 | 正在播放 |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/home.jpg" width="320" alt="首页"> | <img src="docs/tv/shots/discover.jpg" width="320" alt="发现"> | <img src="docs/tv/shots/library.jpg" width="320" alt="音乐库"> | <img src="docs/tv/shots/now-playing.jpg" width="320" alt="正在播放"> |

| 正在播放（控件） | 歌单 | 搜索 | 设置 |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/now-playing-controls.jpg" width="320" alt="正在播放（控件）"> | <img src="docs/tv/shots/playlist.jpg" width="320" alt="歌单"> | <img src="docs/tv/shots/search.jpg" width="320" alt="搜索"> | <img src="docs/tv/shots/settings.jpg" width="320" alt="设置"> |

| 逐词歌词 · TTML 徽标 | 前奏 · · · | INFO 单曲详情面板 |
| :---: | :---: | :---: |
| <img src="docs/tv/shots/np-ttml.jpg" width="320" alt="逐词歌词：封面右下角 TTML 徽标"> | <img src="docs/tv/shots/np-prelude.jpg" width="320" alt="前奏 · · · 行"> | <img src="docs/tv/shots/np-track-panel.jpg" width="320" alt="INFO 键打开的单曲详情面板"> |

- **逐词歌词 · TTML 徽标**：歌词按词逐个扫色；`TTML` 徽标显示在封面右下角，玻璃底色根据封面亮度自适应（浅色 / 深色）。
- **前奏 `· · ·` 行**：第一句歌词之前如果还有前奏，会先显示一行 `· · ·` 占位。
- **INFO 单曲详情面板**：在播放详情页按 INFO（MENU）键打开浮层，可播放、下一首播放、加入队列、喜欢、加入歌单、前往专辑/艺人、查看相似歌曲与歌曲信息。

## 这是什么

JMusic TV 是一个面向 Android TV 的大屏音乐播放器，是 JMusic 的 TV 分支。它不内置任何在线音乐服务：开箱就能播放本地音乐；在线曲库、歌单、歌词、评论等能力全部来自插件。插件运行在 App 内置的 QuickJS 沙箱里，manifest 声明它可以访问哪些网站、本地通道和外部程序。

界面延续 PC 版 YesPlayMusic 的布局并针对 16:9 大屏调整——左侧导航栏、宽幅内容区、全屏播放详情页——而不是 JMusic 的手机布局。交互层则为遥控器重新设计。

目前主要面向 Android TV（Android 9 / API 28 及以上，包含 `armeabi-v7a`，32 位电视盒子也能安装）。

### 为遥控器重新设计的交互

- **游戏手柄式方向键导航**：标签页、排序/筛选条、分段控件采用「焦点即选中」——高亮进入这一条时，左右键立即切换选中项并带动画，不需要按 OK 确认。卡片、歌曲行与按钮保留经典的焦点环 + OK 确认。左侧导航与内容区各自记住上次焦点；行首按左回到导航栏，行尾按右不动，边界明确。左侧栏上下不循环：顶部封面再往上、底部头像再往下是「碰壁」回弹（焦点不动）；在音乐库页面从左栏按右先落到顶部《歌单｜专辑｜艺人｜歌曲》标签行，而不是直接跳到专辑卡片；顶部 ♫ logo 只有放大的图标、没有底色块。
- **播放详情页状态机**：控件隐藏时，左右切歌，上下选歌词，短按 OK 切换播放/暂停并显示控件。控件显示时，左右在按钮间移动（长按仍然切歌），上下按空间顺序移动：红心 ↕ 按钮行 ↕ 底部常驻进度条（进度条聚焦时左右 ±5 秒快进/快退），上移到红心时红心外出现圆角矩形高亮框（红心焦点区，从控件行按 ↑ 可达），短按 OK 即可喜欢/取消喜欢（也可以直接点红心）。**任意状态下长按 OK 满 0.8 秒进入喜欢手势**：全屏轻微压暗 + 屏幕中央的圆形毛玻璃透镜（实时高斯模糊页面）+ 悬浮大红心，小红心隐藏；喜欢时红色描边顺时针描完并填满，取消喜欢时逆时针描回且大红心为灰色；再按住 2 秒（总 2.8 秒）完成并爆开，停留约 0.35 秒后淡出；中途松手或方向键/切歌/返回则取消、不改变状态。播放/暂停不再有长按快捷方式。播放中控件 5 秒后自动隐藏，暂停时常驻；返回键先隐藏控件。背景是封面采样后的模糊图；歌词区铺满右侧、是无边界瀑布流——全部行首尾相接排成一列、按屏幕高度硬裁切，历史歌词留在上方连续滑出屏幕顶部，当前句行盒顶比封面顶低 1.5 行高（更无边界：顶边把半行历史歌词直接裁掉；选词时居中），邻句约 0.85 倍字号、行距约 49px，阴影更轻；封面居中三级微缩放（无控件播放 1.0 / 有控件播放 0.95 / 暂停 0.91），控件固定在底部同一位置；非当前歌词按距离逐级变模糊、变暗；暂停时艺人旁的跳动条收成三个圆点；播放中的跳动条（3 根）即使在减少动态效果（reduce-motion）下也持续动画，定时在 3 种电平图案间循环；歌词翻译每次播放按曲目解析、不保存——翻译默认只对日文、韩文开启，中文（含粤语）、英文及其他语言默认关闭，播放详情页里按「译」按钮的选择只对当前曲目生效，MCP `set_setting lyricTranslation`（`true`/`false`/`null`）修改默认值。各区块独立重绘层（进度条每 100ms 的更新不再重绘整页）。
- **首页**：左侧是「继续播放」卡片，文字为「继续播放：歌名 歌手」，进入播放详情页；右侧是心动模式（Heartbeat）卡片。在首页根节点按返回键会打开播放详情页并弹出 toast「再按返回退出」：1 秒内再按一次返回退出应用；超过 1 秒 toast 消失、播放照常继续，下一次返回按正常路径回到首页。播放详情页中按 MENU / INFO 键会打开浮层的单曲详情面板（播放、下一首播放、加入队列、喜欢、加入歌单、前往专辑/艺人、相似歌曲、歌曲信息；按返回或再按 INFO 关闭），不再回到首页。
- **导航与页面历史**：左侧导航栏顺序为 首页 · 音乐库 · 发现 · 搜索 · 设置。音乐库标签依次为 歌单 · 专辑 · 艺人 · 歌曲，默认停在歌单，可在「设置」或通过 MCP `libraryDefaultTab` 修改。每个分区独立维护历史栈：离开某个分区（例如艺人页）再回来会恢复原处，返回键沿栈逐条回退；在播放详情页停留满 1 分钟且未离开，会清空所有分区的历史栈。
- **不打断听歌**：播放歌单/专辑不会自动跳进播放详情页，只有点单曲播放才会。
- **TTML / 逐词歌词（核心特性）**：歌词按词逐个扫色（karaoke sweep），每个词按自己的时间点推进，而不是整句一起变色。词级时间来自插件的 YRC / TTML / 增强 LRC；如果当前曲目的歌词没有词级时间，App 会在线查找：先按网易云歌曲 id 查 [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db)，再查 [lrc.red](https://lrc.red)，最后 [lrcmux](https://api.lrcmux.dev)，结果按曲目缓存。使用逐词歌词时，封面右下角显示一枚 `TTML` 徽标，玻璃底色根据封面亮度自适应（封面偏亮用深色玻璃，偏暗用浅色玻璃）。第一句之前若还有前奏，会先显示一行 `· · ·` 作为前奏占位（见 `np-prelude.jpg`）。

完整的导航与状态机说明见 [`docs/tv-dpad-navigation.md`](docs/tv-dpad-navigation.md) 与 [`docs/tv-now-playing-state-machine.md`](docs/tv-now-playing-state-machine.md)。

版本号规则、构建与 GitHub Release 发布流程（每个部署版本 `v1.0.0-rc.N`，资产 `app-release.apk`）见 [`docs/tv-release-versioning.md`](docs/tv-release-versioning.md)。

### 插件（Plugins）

- **插件由用户自行安装**：App 不内置任何在线音乐服务；在线曲库、歌单、歌词、评论等能力全部来自插件。
- **QuickJS 沙箱**：插件运行在 App 内置的 QuickJS 沙箱里，其 manifest 声明可以访问哪些网站、本地通道和外部程序，由用户按需授予。
- **MCP 控制服务**（默认关闭，可在「设置 → MCP」或 provisioning 中开启）：Streamable HTTP，端口 18888，地址 `http://<tv-ip>:18888/mcp`；工具目录分组折叠，默认只列 `core`（播放、搜索、队列、导航、按键），其余 `lyrics`、`playlist`、`library`、`discovery`、`radio`、`comments`、`sources`、`navigation`、`ui`、`settings`、`debug` 分组通过 `ypm_discover_tools` 获取。可选 Bearer Token 鉴权。
- **继承自 JMusic 的能力**：libmpv 播放内核、本地音乐扫描、主题与强调色、17 种界面语言。

## 安装

到 [Releases](https://github.com/rzbdz/JMusic-TV/releases) 下载最新 APK，或按下文从源码构建。

Release APK 使用调试证书签名，包含 `armeabi-v7a`。不碰遥控器也能完成初始配置：把 `ypm-provision.json` 放到应用外部文件目录（`/sdcard/Android/data/com.yesplaymusic.yesplaymusic/files/`），启动时读取一次并删除。可用键：`prefs.mcp`（如 `{"lan": true, "requireAuth": false}`），以及通用插件设置 `{"plugin": "<plugin-id>", "settings": {...}}`（`<plugin-id>` 为已安装插件的 id，设置键值由该插件的 manifest 定义）。

## 从源码构建

需要 Flutter 3.50.1 或更高版本（Dart 3.14，自带 QuickJS 的 Build Hooks）、JDK 17 和 Android SDK。

```sh
git clone https://github.com/rzbdz/JMusic-TV.git
cd JMusic-TV
flutter pub get
flutter build apk --release --target-platform android-arm
```

产物在 `build/app/outputs/flutter-apk/app-release.apk`。

## 后续计划

- 视情况从上游 JMusic 回合（backport）修复与功能。
- 支持 Android Pad、双屏设备，以及同时适配手机、TV 与双屏设备的自适应版本。

## 致谢与上游关系

- [zhuzhengjundev/JMusic](https://github.com/zhuzhengjundev/JMusic)：本分支搭建在其 Android 应用框架之上——Flutter 应用壳、libmpv 播放、插件运行时、MCP 服务等，感谢作者与贡献者。
- [qier222/YesPlayMusic](https://github.com/qier222/YesPlayMusic)：JMusic 与本分支界面所基于的原始桌面播放器。

### 致谢：TTML / 逐词歌词

逐词歌词离不开这些开放项目与数据：

- [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db)（[amll-dev](https://github.com/amll-dev)）：社区维护的 TTML 逐词歌词库，在线查找时优先按网易云歌曲 id 匹配。
- [lrc.red](https://lrc.red)：词级 TTML 歌词来源之一；使用时歌词署名 "Lyrics from lrc.red"。
- [lrcmux](https://api.lrcmux.dev)：词级 JSON 歌词接口，在线查找的最后一路。
- [WordByWord](https://github.com/mbs0ft/WordByWord)：逐词歌词的研究先导。
- Unison、Better Lyrics：TTML 逐词歌词格式与渲染的先行探索。
- [AM for TV (am_atv)](https://github.com/Sam20060720/am_atv)、[JMusic](https://github.com/zhuzhengjundev/JMusic)、[YesPlayMusic](https://github.com/qier222/YesPlayMusic)：播放详情页动效与整体界面所基于的项目（见上文）。

项目主页：[github.com/rzbdz/JMusic-TV](https://github.com/rzbdz/JMusic-TV) · GitHub Pages：[rzbdz.github.io/JMusic-TV](https://rzbdz.github.io/JMusic-TV/) · [Releases](https://github.com/rzbdz/JMusic-TV/releases)

本仓库修改自 JMusic，并经由 JMusic 源自 YesPlayMusic。界面继续采用 PC 版 YesPlayMusic 的布局并适配 TV；交互层（方向键导航、播放详情页状态机、首页返回逻辑）是本分支特有的改动。

## 许可证

[GPL-3.0](LICENSE)。第三方组件及其许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。本仓库或插件中提到的第三方音乐服务名称是其各自所有者的商标，仅用于说明兼容性。
