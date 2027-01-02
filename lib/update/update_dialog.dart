// In-app update UI: the "new version" dialog and a Settings row.
//
// Self-contained so the Lead only needs to call [checkAndPromptForUpdate] at
// startup (or from Settings) and drop [UpdateSettingsTile] into the About tab.
// Strings reuse the existing updater/about l10n keys where there is one; the
// few TV-only ones (稍后 / 下载并安装 / 进度) are inline zh/en here so the
// shared .arb files don't have to be changed for the TV port.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../theme.dart';
import '../ui.dart';
import 'update_check.dart';
import 'update_installer.dart';

/// App strings when the locale is initialized; null in bare widget tests.
AppLocalizations? _l10n(BuildContext context) =>
    Localizations.of<AppLocalizations>(context, AppLocalizations);

/// TV-only strings without a key in the shared .arb files. zh / en.
class _S {
  const _S(this.lang);
  final String lang;

  bool get _zh => lang.toLowerCase().startsWith('zh');

  String get installNow => _zh ? '下载并安装' : 'Download & install';
  String get later => _zh ? '稍后' : 'Later';
  String get downloading => _zh ? '正在下载…' : 'Downloading…';
  String get permission => _zh
      ? '请在系统设置中允许「安装未知应用」，然后重试'
      : 'Allow "install unknown apps" for JMusic, then retry';
  String get openPage => _zh ? '打开发布页' : 'Open release page';
  String get failed => _zh ? '下载或安装失败' : 'Download or install failed';
  String get checkFailed => _zh ? '检查更新失败' : 'Could not check for updates';
  String get upToDate => _zh ? '已是最新版本' : 'You are up to date';
  String get autoCheck => _zh ? '自动检查更新' : 'Check for updates automatically';
  String get checkNow => _zh ? '检查更新' : 'Check for updates';
  String get checking => _zh ? '正在检查…' : 'Checking…';
}

_S _strings(BuildContext context) =>
    _S(_l10n(context)?.localeName ?? currentLocale.languageCode);

/// Shows the "发现新版本 vX" card for [info] with 下载并安装 / 稍后.
///
/// Uses the app's shared card dialog ([showDialogCard]); while downloading,
/// the card shows progress and turns into 重试 on failure. [installer] is
/// injectable for tests; [onSkip] is called when the user picks 稍后.
void showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  UpdateInstaller? installer,
  VoidCallback? onSkip,
}) {
  final s = _strings(context);
  final title =
      _l10n(context)?.updaterNewVersion(info.version) ??
      '${s._zh ? '发现新版本' : 'Update available'} ${info.version}';
  showDialogCard(
    context,
    title: title,
    width: 520,
    onClose: onSkip,
    body: (close) => _UpdateDialogBody(
      info: info,
      installer: installer ?? UpdateInstaller(),
      strings: s,
      close: close,
    ),
  );
}

class _UpdateDialogBody extends StatefulWidget {
  const _UpdateDialogBody({
    required this.info,
    required this.installer,
    required this.strings,
    required this.close,
  });

  final UpdateInfo info;
  final UpdateInstaller installer;
  final _S strings;
  final VoidCallback close;

  @override
  State<_UpdateDialogBody> createState() => _UpdateDialogBodyState();
}

class _UpdateDialogBodyState extends State<_UpdateDialogBody> {
  UpdateInstallResult? _result;
  bool _started = false;

  UpdateInstaller get _inst => widget.installer;

  @override
  void initState() {
    super.initState();
    _inst.addListener(_onInstaller);
  }

  @override
  void dispose() {
    _inst.removeListener(_onInstaller);
    super.dispose();
  }

  void _onInstaller() {
    if (mounted) setState(() {});
  }

  Future<void> _install() async {
    if (_inst.busy) return;
    setState(() {
      _started = true;
      _result = null;
    });
    final r = await _inst.downloadAndInstall(widget.info);
    if (!mounted) return;
    setState(() => _result = r);
    if (r == UpdateInstallResult.noApk ||
        r == UpdateInstallResult.unsupported) {
      openUpdatePage(widget.info);
      widget.close();
    }
  }

  Widget _progressRow() {
    final pct = (_inst.progress * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Spinner(size: 20, delay: Duration.zero),
            const SizedBox(width: 10),
            Expanded(
              child: tx(
                _inst.progress > 0
                    ? '${widget.strings.downloading} $pct%'
                    : widget.strings.downloading,
                14,
                w: w600,
                c: P.muted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            height: 6,
            child: Stack(
              children: [
                Container(color: P.raised),
                FractionallySizedBox(
                  widthFactor: _inst.progress.clamp(0.0, 1.0),
                  child: Container(color: accent),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final l = _l10n(context);
    final busy = _inst.busy;
    final failed = _result == UpdateInstallResult.failed;
    final needsPermission = _result == UpdateInstallResult.needsPermission;
    final notes = widget.info.notes.trim();
    final String? status = needsPermission
        ? s.permission
        : failed
        ? (l?.updaterInstallFailed ?? s.failed)
        : null;
    // On a TV the remote has no pointer: the primary action is the first
    // focusable so OK starts the download; 稍后 sits beside it.
    final primary = Btn(
      label: _started && (failed || needsPermission)
          ? (l?.actionRetry ?? 'Retry')
          : s.installNow,
      size: BtnSize.m,
      kind: BtnKind.primary,
      onTap: widget.info.hasApk ? _install : null,
    );
    final openPage = Btn(
      label: s.openPage,
      size: BtnSize.m,
      kind: BtnKind.primary,
      onTap: () {
        openUpdatePage(widget.info);
        widget.close();
      },
    );
    final later = Btn(
      label: s.later,
      size: BtnSize.m,
      kind: BtnKind.secondary,
      onTap: widget.close,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (notes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: ScrollEdgeFade(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: CjkText(
                    notes,
                    maxLines: null,
                    style: ts(13, w: w500, c: P.muted, h: 20 / 13),
                  ),
                ),
              ),
            ),
          ),
        if (busy)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _progressRow(),
          )
        else if (status != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: tx(status, 14, w: w600, c: P.muted, lines: 3),
          ),
        if (!busy)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (widget.info.hasApk) ...[primary, const SizedBox(width: 12)],
              if (!widget.info.hasApk) ...[openPage, const SizedBox(width: 12)],
              later,
            ],
          ),
      ],
    );
  }
}

/// Startup / Settings hook: checks GitHub unless [manual] is false and the
/// auto-check preference is off; when a newer release exists, shows the dialog.
///
/// Returns the found [UpdateInfo], or null when up to date / failed / skipped.
/// [supportDir] is where `update_prefs.json` lives (AppState.supportDir()).
/// [currentVersion] defaults to [installedVersion].
Future<UpdateInfo?> checkAndPromptForUpdate(
  BuildContext context, {
  String? supportDir,
  String? currentVersion,
  bool manual = false,
  UpdateFetcher fetcher = fetchLatestRelease,
  UpdateInstaller? installer,
}) async {
  if (!manual && supportDir != null && !readAutoCheckUpdate(supportDir)) {
    return null;
  }
  final info = await checkForUpdate(
    currentVersion: currentVersion ?? installedVersion(),
    fetcher: fetcher,
  );
  if (info == null) return null;
  if (!context.mounted) return info;
  showUpdateDialog(context, info, installer: installer);
  return info;
}

/// Settings row: an auto-check toggle plus a "check now" button.
///
/// Drop it into the About card; self-contained (no AppState fields): the
/// toggle is stored in `update_prefs.json` under [supportDir]. "Check now"
/// opens the same update dialog when a newer release exists, otherwise shows
/// a toast.
class UpdateSettingsTile extends StatefulWidget {
  const UpdateSettingsTile({
    super.key,
    required this.supportDir,
    this.currentVersion,
    this.fetcher = fetchLatestRelease,
    this.installer,
  });

  final String supportDir;
  final String? currentVersion;
  final UpdateFetcher fetcher;
  final UpdateInstaller? installer;

  @override
  State<UpdateSettingsTile> createState() => _UpdateSettingsTileState();
}

class _UpdateSettingsTileState extends State<UpdateSettingsTile> {
  late bool _auto = readAutoCheckUpdate(widget.supportDir);
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final info = await checkForUpdate(
        currentVersion: widget.currentVersion ?? installedVersion(),
        fetcher: widget.fetcher,
      );
      if (!mounted) return;
      final s = _strings(context);
      if (info == null) {
        showToast(s.upToDate);
      } else {
        showUpdateDialog(context, info, installer: widget.installer);
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _strings(context);
    final l = _l10n(context);
    return SizedBox(
      height: 72,
      child: Row(
        children: [
          Expanded(
            child: tx(l?.aboutAutoCheck ?? s.autoCheck, 15, w: w700, lines: 2),
          ),
          Btn(
            label: _checking
                ? (l?.aboutChecking ?? s.checking)
                : (l?.aboutCheckUpdate ?? s.checkNow),
            size: BtnSize.m,
            kind: BtnKind.secondary,
            enabled: !_checking,
            onTap: _check,
          ),
          const SizedBox(width: 12),
          Toggle(
            value: _auto,
            onChanged: (v) {
              setState(() => _auto = v);
              unawaited(writeAutoCheckUpdate(widget.supportDir, v));
            },
          ),
        ],
      ),
    );
  }
}
