// Adapted from AM for TV (MIT) — see THIRD_PARTY_NOTICES.md.
//
// Port of am_atv `ui/ArtworkBackdropImage.kt::rememberBlurredBackdrop` and
// `ui/BrowseBackdrop.kt`. The cover is resolved at 96 px, box-downsampled to
// 96×96, blurred with 3 iterations of a separable box blur (radius 10,
// edge-clamped, window 21 — ≈ Gaussian σ ≈ 6 px at 96 px) and then
// tone-mapped per channel:
//
//   gray = 0.2126·R + 0.7152·G + 0.0722·B
//   out  = clamp(Lt + (c - gray) · npBackdropChroma, 0, 255)
//
// (the am_atv formula desaturated to 45 %, darkened to 28 % and lifted to
// ≥ 45, which flattened most covers into a grey-brown wash; ours keeps the
// pipeline but auto-levels the cover's own luma so every cover keeps its
// colour and contrast). Luma is normalised around the blurred cover's own
// midpoint into [npBackdropLumaMin, npBackdropLumaMax], then chroma is
// re-injected at npBackdropChroma:
//
//   center = (lo + hi) / 2,  span = max(hi - lo, npBackdropMinSpan)
//   Lt     = lerp(npBackdropLumaMin, npBackdropLumaMax, clamp(0.5 + (gray - center) / span))
//   out    = clamp(Lt + (c - gray) · npBackdropChroma, 0, 255)
//
// A soft, colourful, mid-dark blurred-cover wash (luma ≈ 30..150, so white
// lyrics stay legible). The 96×96 bitmap (36 KB) is drawn
// full-screen with `RawImage(fit: BoxFit.cover, filterQuality: low)`; there
// is no live blur or BackdropFilter at runtime. Final images are cached per
// coverId in a static LRU of 8.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../data.dart' show coverImage;
import '../../motion.dart';

/// Edge length of the pre-blurred backdrop bitmap.
const int npBackdropSize = 96;

/// Box-blur radius per pass (each pass covers a 2r+1 window).
const int npBackdropBlurRadius = 10;

/// Number of cached backdrop bitmaps (static LRU).
const int npBackdropCacheCapacity = 8;

/// Darkest / brightest luma of a toned backdrop.
const double npBackdropLumaMin = 30;
const double npBackdropLumaMax = 150;

/// Chroma gain re-injected after luma normalisation (1 = keep the cover's
/// own saturation, > 1 = a little richer than the cover).
const double npBackdropChroma = 1.15;

/// Minimum luma span used for auto-levelling, so a flat / near-monochrome
/// cover maps to the middle of the range instead of being blown out.
const double npBackdropMinSpan = 56;

/// Flat fallback shown until the first bitmap is ready (or on error / empty id).
const Color npBackdropPlaceholder = Color(0xFF5B596C);

/// Debounce before a changed cover is loaded (BrowseBackdrop parity).
const Duration npBackdropDebounce = Duration(milliseconds: 300);

/// Crossfade between two prepared backdrops.
const Duration npBackdropFade = Duration(milliseconds: 700);

/// Blurs and tone-maps a square RGBA bitmap ([size]×[size], 4 bytes/pixel) as
/// described in the file header. Returns a new opaque RGBA buffer of the same
/// dimensions; the input is not modified.
Uint8List npBlurBackdropRgba(Uint8List rgba, int size) {
  final pixels = size * size;
  final src = Uint8List(pixels * 3);
  final dst = Uint8List(pixels * 3);
  for (var i = 0; i < pixels; i++) {
    final o = i * 4;
    src[i * 3] = rgba[o];
    src[i * 3 + 1] = rgba[o + 1];
    src[i * 3 + 2] = rgba[o + 2];
  }
  const radius = npBackdropBlurRadius;
  const window = radius * 2 + 1;
  final blurred = src;
  final scratch = dst;
  for (var pass = 0; pass < 3; pass++) {
    _boxBlur(
      blurred,
      scratch,
      size,
      horizontal: true,
      radius: radius,
      window: window,
    );
    _boxBlur(
      scratch,
      blurred,
      size,
      horizontal: false,
      radius: radius,
      window: window,
    );
  }
  // Auto-level on the blurred cover's own luma range.
  var lo = 255.0;
  var hi = 0.0;
  for (var i = 0; i < pixels; i++) {
    final l =
        blurred[i * 3] * 0.2126 +
        blurred[i * 3 + 1] * 0.7152 +
        blurred[i * 3 + 2] * 0.0722;
    if (l < lo) lo = l;
    if (l > hi) hi = l;
  }
  final center = (lo + hi) / 2;
  final span = math.max(hi - lo, npBackdropMinSpan);
  final out = Uint8List(pixels * 4);
  for (var i = 0; i < pixels; i++) {
    final r = blurred[i * 3].toDouble();
    final g = blurred[i * 3 + 1].toDouble();
    final b = blurred[i * 3 + 2].toDouble();
    final gray = r * 0.2126 + g * 0.7152 + b * 0.0722;
    final nl = (0.5 + (gray - center) / span).clamp(0.0, 1.0);
    final lt = npBackdropLumaMin + (npBackdropLumaMax - npBackdropLumaMin) * nl;
    int tone(double c) =>
        (lt + (c - gray) * npBackdropChroma).round().clamp(0, 255);
    final o = i * 4;
    out[o] = tone(r);
    out[o + 1] = tone(g);
    out[o + 2] = tone(b);
    out[o + 3] = 255;
  }
  return out;
}

/// One box-blur pass over the RGB channels. A sliding window visits every
/// pixel once per axis with replicated (clamped) edge samples, matching the
/// Kotlin port (integer division by the 21 px window).
void _boxBlur(
  Uint8List src,
  Uint8List dst,
  int size, {
  required bool horizontal,
  required int radius,
  required int window,
}) {
  final step = horizontal ? 3 : size * 3;
  final lineStride = horizontal ? size * 3 : 3;
  final maxIndex = size - 1;
  for (var line = 0; line < size; line++) {
    final start = line * lineStride;
    var r = 0;
    var g = 0;
    var b = 0;
    for (var offset = -radius; offset <= radius; offset++) {
      final o = offset.clamp(0, maxIndex);
      final i = start + o * step;
      r += src[i];
      g += src[i + 1];
      b += src[i + 2];
    }
    for (var pos = 0; pos < size; pos++) {
      final d = start + pos * step;
      dst[d] = r ~/ window;
      dst[d + 1] = g ~/ window;
      dst[d + 2] = b ~/ window;
      final outIdx = start + (pos - radius).clamp(0, maxIndex) * step;
      final inIdx = start + (pos + radius + 1).clamp(0, maxIndex) * step;
      r += src[inIdx] - src[outIdx];
      g += src[inIdx + 1] - src[outIdx + 1];
      b += src[inIdx + 2] - src[outIdx + 2];
    }
  }
}

/// Bilinear rescale of an RGBA bitmap ([width]×[height]) to [size]×[size].
/// Returns an opaque RGBA buffer. Mirrors Android's
/// `Bitmap.createScaledBitmap(…, filter = true)`; the heavy blur afterwards
/// hides any resampling artefacts.
Uint8List npDownsampleRgba(Uint8List rgba, int width, int height, int size) {
  final out = Uint8List(size * size * 4);
  if (width <= 0 || height <= 0 || size <= 0) return out;
  final maxX = (width - 1).toDouble();
  final maxY = (height - 1).toDouble();
  for (var y = 0; y < size; y++) {
    final sy = ((y + 0.5) * height / size - 0.5).clamp(0.0, maxY);
    final y0 = sy.floor();
    final y1 = sy.ceil();
    final fy = sy - y0;
    for (var x = 0; x < size; x++) {
      final sx = ((x + 0.5) * width / size - 0.5).clamp(0.0, maxX);
      final x0 = sx.floor();
      final x1 = sx.ceil();
      final fx = sx - x0;
      final row0 = y0 * width;
      final row1 = y1 * width;
      final o = (y * size + x) * 4;
      for (var c = 0; c < 3; c++) {
        final p00 = rgba[(row0 + x0) * 4 + c];
        final p10 = rgba[(row0 + x1) * 4 + c];
        final p01 = rgba[(row1 + x0) * 4 + c];
        final p11 = rgba[(row1 + x1) * 4 + c];
        final top = p00 + (p10 - p00) * fx;
        final bottom = p01 + (p11 - p01) * fx;
        out[o + c] = (top + (bottom - top) * fy).round().clamp(0, 255);
      }
      out[o + 3] = 255;
    }
  }
  return out;
}

/// Full pixel pipeline: arbitrary RGBA bitmap → 96×96 toned backdrop RGBA.
Uint8List npPrepareBackdropRgba(Uint8List rgba, int width, int height) {
  final square = width == npBackdropSize && height == npBackdropSize
      ? rgba
      : npDownsampleRgba(rgba, width, height, npBackdropSize);
  return npBlurBackdropRgba(square, npBackdropSize);
}

/// Top-level entry point for [compute] (the pure pixel pass is kept off the
/// UI thread; 9216 px is tiny, so the isolate hop is cheap and rare).
Uint8List _prepareBackdropInIsolate((Uint8List, int, int) input) =>
    npPrepareBackdropRgba(input.$1, input.$2, input.$3);

Future<ui.Image> _rgbaToImage(Uint8List rgba) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    npBackdropSize,
    npBackdropSize,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// Loads the cover with the app's own cover provider (at the tiny 96 px
/// variant when plugins register one), reads its pixels, downsamples + blurs
/// + tone-maps them off the UI thread and decodes the result to a [ui.Image].
/// Returns null for an empty id or any failure.
Future<ui.Image?> _loadCoverBackdrop(String coverId) async {
  final id = coverId.trim();
  if (id.isEmpty) return null;
  final ImageStream stream;
  try {
    stream = coverImage(
      id,
      px: npBackdropSize,
    ).resolve(ImageConfiguration.empty);
  } catch (_) {
    return null;
  }
  final completer = Completer<ui.Image?>();
  var finished = false;
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool synchronousCall) async {
      if (finished) {
        info.dispose();
        return;
      }
      finished = true;
      ui.Image? result;
      try {
        final image = info.image;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data != null) {
          final bytes = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
          final pixels = await compute(_prepareBackdropInIsolate, (
            bytes,
            image.width,
            image.height,
          ));
          result = await _rgbaToImage(pixels);
        }
      } catch (_) {
        result = null;
      } finally {
        info.dispose();
      }
      if (!completer.isCompleted) completer.complete(result);
    },
    onError: (Object error, StackTrace? stackTrace) {
      if (!finished) {
        finished = true;
        if (!completer.isCompleted) completer.complete(null);
      }
    },
  );
  stream.addListener(listener);
  try {
    return await completer.future;
  } finally {
    stream.removeListener(listener);
  }
}

/// Static LRU of prepared backdrops keyed by coverId. Images that are still
/// on screen (pinned by a mounted [NpBackdrop]) are retired on eviction and
/// disposed only once the last widget releases them, so a fading layer never
/// paints a disposed image.
class _NpBackdropCache {
  _NpBackdropCache._();
  static final _NpBackdropCache instance = _NpBackdropCache._();

  final Map<String, ui.Image> _entries = <String, ui.Image>{};
  final Map<ui.Image, int> _pins = <ui.Image, int>{};
  final Set<ui.Image> _retired = <ui.Image>{};

  int get length => _entries.length;

  ui.Image? get(String key) {
    final image = _entries.remove(key);
    if (image == null) return null;
    _entries[key] = image; // most recently used
    return image;
  }

  void put(String key, ui.Image image) {
    final old = _entries.remove(key);
    if (old != null && !identical(old, image)) _release(old);
    _entries[key] = image;
    while (_entries.length > npBackdropCacheCapacity) {
      final evictedKey = _entries.keys.first;
      final evicted = _entries.remove(evictedKey)!;
      _release(evicted);
    }
  }

  void pin(ui.Image image) {
    _pins[image] = (_pins[image] ?? 0) + 1;
  }

  void unpin(ui.Image image) {
    final count = _pins[image];
    if (count == null) return;
    if (count > 1) {
      _pins[image] = count - 1;
      return;
    }
    _pins.remove(image);
    if (_retired.remove(image)) image.dispose();
  }

  void _release(ui.Image image) {
    if (_pins.containsKey(image)) {
      _retired.add(image);
    } else {
      image.dispose();
    }
  }

  void clear() {
    for (final image in _entries.values) {
      if (_pins.containsKey(image)) {
        _retired.add(image);
      } else {
        image.dispose();
      }
    }
    _entries.clear();
  }
}

/// Test hook: drops every cached backdrop image (disposing unpinned ones).
@visibleForTesting
void debugClearNpBackdropCache() => _NpBackdropCache.instance.clear();

/// Full-screen cover-sampled blurred backdrop for TV Now Playing.
///
/// Fill the screen with it (e.g. `Positioned.fill(child: NpBackdrop(coverId: …))`).
/// Draws a tiny pre-blurred, tone-mapped bitmap of the cover stretched full
/// screen — no live blur. When [coverId] changes it debounces 300 ms, prepares
/// the new bitmap off the UI thread and crossfades over 700 ms
/// ([Curves.fastOutSlowIn]); under [reduceMotion] the swap is instant. At rest
/// it holds a single static bitmap and schedules no frames.
class NpBackdrop extends StatefulWidget {
  const NpBackdrop({
    super.key,
    required this.coverId,
    this.bottomVignette = true,
    this.loader,
  });

  /// Track.cover (http(s) URL, file path or file:// URI).
  final String coverId;

  /// Subtle bottom darkening (transparent → black α 0.45 over the bottom 35 %)
  /// so the progress line and labels stay legible.
  final bool bottomVignette;

  /// Test-only seam: returns the ready-to-draw backdrop image for [coverId]
  /// (null on failure), bypassing cover resolution, the pixel pipeline and the
  /// static cache. The widget takes ownership of returned images.
  @visibleForTesting
  final Future<ui.Image?> Function(String coverId)? loader;

  @override
  State<NpBackdrop> createState() => _NpBackdropState();
}

class _NpBackdropState extends State<NpBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;

  /// Settled base layer (also the old layer underneath during a crossfade).
  ui.Image? _current;

  /// Incoming layer fading in on top of [_current]; null at rest.
  ui.Image? _incoming;

  /// Images returned by [NpBackdrop.loader] (owned by this state).
  final Set<ui.Image> _owned = <ui.Image>{};

  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

  bool get _custom => widget.loader != null;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: npBackdropFade)
      ..addStatusListener(_onFadeStatus);
    _opacity = _controller.drive(CurveTween(curve: Curves.fastOutSlowIn));
    if (_custom) {
      _scheduleLoad(widget.coverId, immediate: true);
      return;
    }
    if (widget.coverId.trim().isEmpty) return;
    final hit = _NpBackdropCache.instance.get(widget.coverId);
    if (hit != null) {
      _hold(hit);
      _current = hit;
    } else {
      _scheduleLoad(widget.coverId, immediate: true);
    }
  }

  @override
  void didUpdateWidget(NpBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverId != widget.coverId) {
      _scheduleLoad(widget.coverId, immediate: false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _controller.removeStatusListener(_onFadeStatus);
    _controller.dispose();
    final held = <ui.Image>[?_current, ?_incoming];
    _current = null;
    _incoming = null;
    for (final image in held) {
      _unhold(image);
    }
    if (_owned.isNotEmpty) {
      for (final image in _owned.toList()) {
        image.dispose();
      }
      _owned.clear();
    }
    super.dispose();
  }

  void _hold(ui.Image image) {
    if (_custom) {
      _owned.add(image);
    } else {
      _NpBackdropCache.instance.pin(image);
    }
  }

  /// Releases a slot reference. Only disposes/unpins when the image is not
  /// still referenced by the other slot.
  void _unhold(ui.Image image) {
    if (identical(image, _current) || identical(image, _incoming)) return;
    if (_custom) {
      if (_owned.remove(image)) image.dispose();
    } else {
      _NpBackdropCache.instance.unpin(image);
    }
  }

  void _scheduleLoad(String coverId, {required bool immediate}) {
    final gen = ++_generation;
    _timer?.cancel();
    _timer = null;
    void run() {
      if (_disposed || !mounted || gen != _generation) return;
      if (coverId.trim().isEmpty) {
        _clear();
      } else {
        _load(coverId, gen);
      }
    }

    if (immediate) {
      run();
    } else {
      // 300 ms debounce: sweeping across tracks never starts a decode.
      _timer = Timer(npBackdropDebounce, () {
        _timer = null;
        run();
      });
    }
  }

  Future<void> _load(String coverId, int gen) async {
    ui.Image? image;
    try {
      final loader = widget.loader;
      if (loader != null) {
        image = await loader(coverId);
      } else {
        final cache = _NpBackdropCache.instance;
        image = cache.get(coverId);
        if (image == null) {
          image = await _loadCoverBackdrop(coverId);
          if (image != null) cache.put(coverId, image);
        }
      }
    } catch (_) {
      image = null;
    }
    if (_disposed || !mounted || gen != _generation) {
      if (image != null && _custom && !_owned.contains(image)) image.dispose();
      return;
    }
    if (image == null) {
      return; // keep the last complete backdrop; placeholder if none yet
    }
    _accept(image);
  }

  void _accept(ui.Image next) {
    if (identical(next, _current) || identical(next, _incoming)) {
      if (_custom && !_owned.contains(next)) next.dispose();
      return;
    }
    if (_incoming != null) _finishFade(notify: false);
    _hold(next);
    final fade = motionMs(npBackdropFade.inMilliseconds);
    // First image (placeholder underneath) appears immediately; only an
    // actual cover → cover change crossfades.
    if (fade == Duration.zero || _current == null) {
      final old = _current;
      _current = next;
      _incoming = null;
      if (old != null) _unhold(old);
      setState(() {});
      return;
    }
    _incoming = next;
    _controller.duration = fade;
    _controller.forward(from: 0);
    setState(() {});
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        _incoming != null &&
        !_disposed) {
      _finishFade();
    }
  }

  /// Promotes the incoming layer to base and releases the old base.
  void _finishFade({bool notify = true}) {
    final incoming = _incoming;
    if (incoming != null) {
      final old = _current;
      _current = incoming;
      _incoming = null;
      _controller.stop();
      _controller.value = 0;
      if (old != null) _unhold(old);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
    if (notify && mounted) setState(() {});
  }

  void _clear() {
    if (_current == null && _incoming == null) return;
    _controller.stop();
    _controller.value = 0;
    final old = <ui.Image>[?_current, ?_incoming];
    _current = null;
    _incoming = null;
    for (final image in old) {
      _unhold(image);
    }
    setState(() {});
  }

  Widget _image(ui.Image image, {Key? key}) => RawImage(
    key: key,
    image: image,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.low,
  );

  @override
  Widget build(BuildContext context) {
    final base = _current;
    final incoming = _incoming;
    final placeholder = base == null && incoming == null;
    return Container(
      key: const ValueKey('np-backdrop'),
      color: npBackdropPlaceholder,
      child: Stack(
        fit: StackFit.expand,
        // Non-directional so the backdrop also builds without a Directionality
        // ancestor (e.g. pumped bare in widget tests).
        alignment: Alignment.topLeft,
        children: <Widget>[
          if (placeholder)
            const ColoredBox(
              key: ValueKey('np-backdrop-placeholder'),
              color: npBackdropPlaceholder,
            )
          else ...[
            if (base != null)
              // During a crossfade the incoming (top) image owns the test key.
              _image(
                base,
                key: incoming == null
                    ? const ValueKey('np-backdrop-img')
                    : null,
              ),
            if (incoming != null)
              FadeTransition(
                opacity: _opacity,
                child: _image(incoming, key: const ValueKey('np-backdrop-img')),
              ),
          ],
          if (widget.bottomVignette)
            const Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  key: ValueKey('np-backdrop-vignette'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: <double>[0.65, 1.0],
                      colors: <Color>[Color(0x00000000), Color(0x73000000)],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
