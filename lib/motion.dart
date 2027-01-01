// Global "reduce motion / low-spec mode" switch.
//
// The TV build runs on weak hardware (Mali-G31, 2 GB RAM): blurred
// backdrop filters, long springs, continuous tickers and 3D transforms are
// expensive there. When [reduceMotion] is true, animations collapse to zero
// duration and decorative effects are replaced by flat equivalents.
//
// Preference ('reduce_motion' in prefs.json):
//   'auto' (default) — on when [tvLayout] is true, off on phones
//   'on'             — always on
//   'off'            — always off (full animations)
//
// Callers inside build methods read [reduceMotion] directly; the settings
// toggle calls [setReduceMotionPref] and then triggers a rebuild.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'tv.dart' show tvLayout;

const kReduceMotionAuto = 'auto';
const kReduceMotionOn = 'on';
const kReduceMotionOff = 'off';

String _pref = kReduceMotionAuto;
String? _prefsDir;

/// Whether animations and decorative effects should be reduced right now.
bool get reduceMotion {
  final on = switch (_pref) {
    kReduceMotionOn => true,
    kReduceMotionOff => false,
    _ => tvLayout,
  };
  if (on) _tuneImageCacheOnce();
  return on;
}

bool _imageCacheTuned = false;

/// TV (reduceMotion): keep fewer decoded covers in memory (a 1080p cover is
/// ~4–8 MB decoded; Flutter's default 100 MB / 1000-image cache is a large
/// share of a 2 GB TV and triggers GC/eviction jank while scrolling lists).
void _tuneImageCacheOnce() {
  if (_imageCacheTuned) return;
  _imageCacheTuned = true;
  try {
    final cache = PaintingBinding.instance.imageCache;
    if (cache.maximumSizeBytes > 64 << 20) cache.maximumSizeBytes = 64 << 20;
    if (cache.maximumSize > 300) cache.maximumSize = 300;
  } catch (_) {
    // No binding (plain unit tests): nothing to tune.
  }
}

/// The stored preference: [kReduceMotionAuto], [kReduceMotionOn] or
/// [kReduceMotionOff].
String get reduceMotionPref => _pref;

/// Whether continuous/ambient animation (spinners, spectrum bars, the frame
/// clock) should run. The opposite of [reduceMotion].
bool get motionEnabled => !reduceMotion;

/// Reads the persisted preference from `<supportDir>/prefs.json`. Safe to call
/// once at start-up; missing or corrupted files mean [kReduceMotionAuto].
void loadMotionPrefs(String supportDir) {
  _prefsDir = supportDir;
  try {
    final raw = jsonDecode(
      File(p.join(supportDir, 'prefs.json')).readAsStringSync(),
    );
    if (raw is Map) {
      _pref = normalizeReduceMotionPref(raw['reduce_motion']);
    }
  } catch (_) {
    // No prefs yet (first launch) or unreadable: keep the default.
  }
}

String normalizeReduceMotionPref(Object? v) =>
    v == kReduceMotionOn || v == kReduceMotionOff
    ? v as String
    : kReduceMotionAuto;

/// Stores and applies the preference. The caller is responsible for rebuilding
/// the UI afterwards (e.g. notifying [AppState]).
void setReduceMotionPref(String value) {
  _pref = normalizeReduceMotionPref(value);
  final dir = _prefsDir;
  if (dir == null) return;
  try {
    final f = File(p.join(dir, 'prefs.json'));
    Map<String, Object?> cur = {};
    try {
      final raw = jsonDecode(f.readAsStringSync());
      if (raw is Map<String, Object?>) cur = raw;
    } catch (_) {}
    cur['reduce_motion'] = _pref;
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(cur));
  } on FileSystemException {
    // Best effort; the switch still applies for this session.
  }
}

/// A duration that collapses to zero when motion is reduced.
Duration motion(Duration d) => reduceMotion ? Duration.zero : d;

/// Milliseconds, collapsed to zero when motion is reduced.
Duration motionMs(int ms) =>
    reduceMotion ? Duration.zero : Duration(milliseconds: ms);

/// A curve that becomes linear when motion is reduced (a spring evaluated
/// over a zero duration is irrelevant, but Flutter still calls it).
Curve motionCurve(Curve c) => reduceMotion ? Curves.linear : c;

/// Drops decorative blur shadows when motion is reduced: a blurred box shadow
/// is re-rasterized while scrolling and is one of the heaviest effects on a
/// low-end TV GPU. Focus is never conveyed by shadows alone.
List<BoxShadow>? motionShadows(List<BoxShadow>? s) => reduceMotion ? null : s;

/// Test hook: forces the preference in memory without touching disk.
@visibleForTesting
void debugSetReduceMotionPref(String value) {
  _pref = normalizeReduceMotionPref(value);
}
