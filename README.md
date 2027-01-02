<div align="center">

# JMusic TV

**你的音乐，搬上大屏。**

面向电视遥控器的 Android TV 音乐播放器，基于 [JMusic](https://github.com/zhuzhengjundev/JMusic) 的 Android 框架搭建；JMusic 本身是 [YesPlayMusic](https://github.com/qier222/YesPlayMusic) 的 Flutter 重写版。

[![License](https://img.shields.io/badge/license-GPL--3.0-8FE3C0?style=flat-square)](./LICENSE)

简体中文 | [English](README.en.md)

</div>

## 界面预览

TV 实拍截图放在 [`docs/tv/shots/`](docs/tv/shots/)。

| 首页 | 发现 | 音乐库 | 正在播放 |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/home.jpg" width="320" alt="首页"> | <img src="docs/tv/shots/discover.jpg" width="320" alt="发现"> | <img src="docs/tv/shots/library.jpg" width="320" alt="音乐库"> | <img src="docs/tv/shots/now-playing.jpg" width="320" alt="正在播放"> |

| 正在播放（控件） | 歌单 | 搜索 | 设置 |
| :---: | :---: | :---: | :---: |
| <img src="docs/tv/shots/now-playing-controls.jpg" width="320" alt="正在播放（控件）"> | <img src="docs/tv/shots/playlist.jpg" width="320" alt="歌单"> | <img src="docs/tv/shots/search.jpg" width="320" alt="搜索"> | <img src="docs/tv/shots/settings.jpg" width="320" alt="设置"> |

## 这是什么

JMusic TV 是 JMusic 的 TV 分支。界面延续 PC 版 YesPlayMusic 的布局并针对 16:9 大屏调整——左侧导航栏、宽幅内容区、全屏播放详情页——而不是 JMusic 的手机布局。交互层则为遥控器重新设计，并内置网易云音乐插件，登录后即可使用，无需另外挑选音源。

目前主要面向 Android TV（Android 9 / API 28 及以上，包含 `armeabi-v7a`，32 位电视盒子也能安装）。

### 为遥控器重新设计的交互

- **游戏手柄式方向键导航**：标签页、排序/筛选条、分段控件采用「焦点即选中」——高亮进入这一条时，左右键立即切换选中项并带动画，不需要按 OK 确认。卡片、歌曲行与按钮保留经典的焦点环 + OK 确认。左侧导航与内容区各自记住上次焦点；行首按左回到导航栏，行尾按右不动，边界明确。左侧栏上下不循环：顶部封面再往上、底部头像再往下是「碰壁」回弹（焦点不动）；在音乐库页面从左栏按右先落到顶部《歌曲｜专辑｜歌单｜艺人》标签行，而不是直接跳到专辑卡片；顶部 ♫ logo 只有放大的图标、没有底色块。
- **播放详情页状态机**：控件隐藏时，左右切歌，上下选歌词，短按 OK 切换播放/暂停并显示控件。控件显示时，左右在按钮间移动（长按仍然切歌），上下按空间顺序移动：红心 ↕ 按钮行 ↕ 底部常驻进度条（进度条聚焦时左右 ±5 秒快进/快退），上移到红心时红心外出现圆角矩形高亮框，短按 OK 即可喜欢/取消喜欢（也可以直接点红心）。**任意状态下长按 OK 满 0.8 秒进入喜欢手势**：全屏轻微压暗 + 屏幕中央的圆形毛玻璃透镜（实时高斯模糊页面）+ 悬浮大红心，小红心隐藏；喜欢时红心描边顺时针点亮并填满，取消喜欢时逆时针抽走；再按住 2 秒（总 2.8 秒）完成并爆开，停留约 0.35 秒后淡出；中途松手或方向键/切歌/返回则取消、不改变状态。播放/暂停不再有长按快捷方式。播放中控件 5 秒后自动隐藏，暂停时常驻；返回键先隐藏控件。背景是封面采样后的模糊图；歌词区铺满右侧、是无边界瀑布流——全部行首尾相接排成一列、按屏幕高度硬裁切，历史歌词留在上方连续滑出屏幕顶部，当前句行盒顶比封面顶低 0.5 行高（选词时居中），邻句约 0.85 倍字号、行距约 49px，阴影更轻；封面居中三级微缩放（无控件播放 1.0 / 有控件播放 0.95 / 暂停 0.91），控件固定在底部同一位置；非当前歌词按距离逐级变模糊、变暗；暂停时艺人旁的跳动条收成三个圆点；英语歌词默认关闭翻译，其他语言默认开启。各区块独立重绘层（进度条每 100ms 的更新不再重绘整页）。
- **首页**：心动模式右侧的「继续播放」卡片进入播放详情页；首页按返回键进入播放详情页并在艺人下方显示「再按下返回退出」，3 秒内再按一次返回退出应用。
- **不打断听歌**：播放歌单/专辑不会自动跳进播放详情页，只有点单曲播放才会。

完整的导航与状态机说明见 [`docs/tv-dpad-navigation.md`](docs/tv-dpad-navigation.md) 与 [`docs/tv-now-playing-state-machine.md`](docs/tv-now-playing-state-machine.md)。

### 内置能力

- **网易云音乐插件**随 APK 内置，首次启动通过 provisioning 写入登录 cookie；默认无损 FLAC 音质，遇到不可用时沿音质阶梯自动降级。喜欢、歌单与听歌记录都写回同一登录账号。
- **MCP 控制服务**（默认关闭，可在「设置 → MCP」或 provisioning 中开启）：Streamable HTTP，端口 18888，地址 `http://<tv-ip>:18888/mcp`；工具目录分组折叠，默认只列 `core`（播放、搜索、队列、导航、按键），其余 `lyrics`、`playlist`、`library`、`discovery`、`radio`、`comments`、`sources`、`navigation`、`ui`、`settings`、`debug` 分组通过 `ypm_discover_tools` 获取。可选 Bearer Token 鉴权。
- **继承自 JMusic 的能力**：libmpv 播放内核、QuickJS 插件沙箱、本地音乐扫描、多音源插件、主题与强调色、17 种界面语言。

## 安装

到 [Releases](https://github.com/rzbdz/JMusic-TV/releases) 下载最新 APK，或按下文从源码构建。

Release APK 使用调试证书签名，包含 `armeabi-v7a`。不碰遥控器也能完成初始配置：把 `ypm-provision.json` 放到应用外部文件目录（`/sdcard/Android/data/com.yesplaymusic.yesplaymusic/files/`），启动时读取一次并删除。可用键：`prefs.mcp`（如 `{"lan": true, "requireAuth": false}`），以及网易云插件的 `plugin` + `settings`（如 `{"plugin": "youradoptyd.netease", "settings": {"quality": "lossless"}}`）。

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

本仓库修改自 JMusic，并经由 JMusic 源自 YesPlayMusic。界面继续采用 PC 版 YesPlayMusic 的布局并适配 TV；交互层（方向键导航、播放详情页状态机、首页返回逻辑）是本分支特有的改动。

## 许可证

[GPL-3.0](LICENSE)。第三方组件及其许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。本仓库或插件中提到的第三方音乐服务名称是其各自所有者的商标，仅用于说明兼容性。
