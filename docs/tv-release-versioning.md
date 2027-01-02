# TV 发布与版本号（Versioning & Releases）

Applies to the JMusic TV fork (`rzbdz/JMusic-TV`). This is the source of
truth for how TV builds are numbered, built and published.

## 版本号规则

版本号形如 `vX.Y.Z`（预发布为 `vX.Y.Z-rc.N`），语义化版本：

| 位 | 什么时候递增 |
| --- | --- |
| `Z`（修订号） | 修 bug、小改进（minor improvements） |
| `Y`（次版本号） | 新的主要功能或界面改版（major features / UI changes） |
| `X`（主版本号） | 大重构、大改版（big refactor / massive change） |

### rc 阶段（当前）

- **每一次部署的构建都是 `v1.0.0-rc.N`**：每次部署 N 加一，一天可以发多个 rc。
- 稳定并冻结（freeze）后，这个版本去掉 `-rc.N` 成为正式版 `v1.0.0`。
- 之后的新一轮改动从 `v1.0.1-rc.1` / `v1.1.0-rc.1` 开始，按上表选位，冻结后去掉 rc 后缀。

例：`v1.0.0-rc.1` → `v1.0.0-rc.2` → … → `v1.0.0`。

## GitHub Releases 发布

- **rc 和正式版都发布在 GitHub Releases**，tag 与版本号一致（`v1.0.0-rc.1`），资产文件名必须是 **`app-release.apk`**。
- 应用内更新轮询 `https://api.github.com/repos/rzbdz/JMusic-TV/releases/latest`（`lib/update/update_check.dart`）。GitHub 的 "latest" **不包含 prerelease**，所以 **rc 必须按普通 Release 发布（不要勾选 / 不要用 `--prerelease`）**；否则 `/releases/latest` 仍指向旧版本，电视收不到 rc。若以后要把 rc 标成 prerelease，必须同时改更新检查（读 `/releases` 列表并自己挑最新）。
- 资产先匹配 `app-release.apk`，没有时取第一个 `.apk`，所以资产名不要改。
- 版本比较（`compareVersionStrings` / `isNewerVersion`）：`1.0.0-rc.10` > `1.0.0-rc.9`（数字按数值比较），正式版 `1.0.0` > 任何 `1.0.0-rc.N`，构建元数据（`+N`）忽略；旧的 TV `rN` 标签按 `0.N` 处理，所以 `1.0.0-rc.1` > `r10`。数值部分按位比较：上游 JMusic 的 `3.x` 版本号（如 `3.1.2`）数值上仍高于 `1.0.0-rc.N`，所以 TV 仓库的 Release 只用本节的 `v1.0.0-rc.N` / `vX.Y.Z` 编号，不要把上游 `v3.x` 发布进 `rzbdz/JMusic-TV` 的 Releases。

## 构建

开发机 `xps15` 上的 `/tmp/build_rc.sh <N> <version>` 把仓库 rsync 到 `~/workspace/yesmusic-tv-r<N>` 再构建（这是临时脚本，重启后若不存在，按下面的等价命令手动构建）：

```sh
/tmp/build_rc.sh 11 v1.0.0-rc.1
```

它等价于：

```sh
flutter build apk --release --target-platform android-arm \
  --build-name=1.0.0-rc.1 \
  --build-number=$((800 + N)) \
  --dart-define=APP_VERSION=v1.0.0-rc.1 \
  --dart-define=YPM_BUNDLE_PLUGINS=false
```

- `APP_VERSION` 是安装后显示的版本，也是更新比较用的版本（`installedVersion()`）；`--build-name` 是 `APP_VERSION` 未提供时的回退。
- 产物复制到 `~/workspace/build-r<N>.apk`（例如 `build-r11.apk`）。
- 需要内置插件时给脚本第三个参数 `bundle`（`YPM_BUNDLE_PLUGINS=true`）。

## 发布

在 Mac 上（`gh` 以 `rzbdz` 登录）：

```sh
gh release create v1.0.0-rc.1 ~/workspace/build-r11.apk \
  --title "v1.0.0-rc.1" --notes "<release notes>"
# 上传的资产名必须是 app-release.apk：
gh release create v1.0.0-rc.1 <path>/app-release.apk ...
```

**不要加 `--prerelease`**（见上）。资产名必须为 `app-release.apk`。`--notes` 用 `CHANGELOG.md` 对应小节即可。
