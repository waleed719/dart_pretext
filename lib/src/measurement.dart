import 'package:characters/characters.dart';

import 'font.dart';

/// Cached metrics for a single analyzed segment.
class SegmentMetrics {
  final double width;

  /// Per-grapheme advances, populated lazily for segments that may be broken
  /// mid-run. `null` for segments that are never broken internally.
  List<double>? graphemeWidths;

  /// Cumulative widths of each grapheme prefix, populated lazily only when
  /// [EngineProfile.preferPrefixWidthsForBreakableRuns] is on.
  List<double>? graphemePrefixWidths;

  SegmentMetrics({required this.width});
}

/// Tunables for the line-breaking engine.
///
/// Install a custom profile with [setEngineProfile]; pass `null` to restore the
/// defaults. The profile is read once per [prepare] call, so changing it does
/// not invalidate already-prepared text.
class EngineProfile {
  /// Slack allowed when testing whether a segment still fits on the line.
  /// Absorbs floating-point drift in accumulated advances.
  final double lineFitEpsilon;

  /// Measure grapheme advances as differences of prefix widths rather than in
  /// isolation. Slower, but captures kerning inside a word, so mid-word breaks
  /// land where the renderer will actually draw them.
  final bool preferPrefixWidthsForBreakableRuns;

  /// How many space advances a tab occupies. Mirrors CSS `tab-size`.
  ///
  /// Tabs currently advance a fixed amount rather than snapping to absolute
  /// tab stops; see `prepare` for the rationale.
  final int tabSize;

  const EngineProfile({
    this.lineFitEpsilon = 0.005,
    this.preferPrefixWidthsForBreakableRuns = false,
    this.tabSize = 8,
  });
}

const EngineProfile _defaultEngineProfile = EngineProfile();
EngineProfile _engineProfile = _defaultEngineProfile;

EngineProfile getEngineProfile() => _engineProfile;

/// Replaces the active engine profile. Pass `null` to restore the defaults.
void setEngineProfile(EngineProfile? profile) {
  _engineProfile = profile ?? _defaultEngineProfile;
}

// ---------------------------------------------------------------------------
// Measurement cache
//
// Measuring a segment means asking the host to lay out a string, which is by
// far the most expensive thing this package does, so results are cached per
// font. The cache is bounded: an app that renders user-generated text would
// otherwise grow it without limit for the lifetime of the process.
// ---------------------------------------------------------------------------

int _segmentBudget = 4096;
int _fontBudget = 8;

/// Bounds the measurement cache.
///
/// [segmentsPerFont] caps how many distinct segments are retained for each
/// font; [fonts] caps how many fonts are tracked at once. Both must be
/// positive. Lowering a budget does not evict eagerly — it takes effect on the
/// next insertion.
void setMeasurementCacheBudget({int? segmentsPerFont, int? fonts}) {
  if (segmentsPerFont != null) {
    if (segmentsPerFont <= 0) {
      throw ArgumentError.value(
          segmentsPerFont, 'segmentsPerFont', 'must be positive');
    }
    _segmentBudget = segmentsPerFont;
  }
  if (fonts != null) {
    if (fonts <= 0) {
      throw ArgumentError.value(fonts, 'fonts', 'must be positive');
    }
    _fontBudget = fonts;
  }
}

final _segmentMetricCaches = <Font, Map<String, SegmentMetrics>>{};

Map<String, SegmentMetrics> getSegmentMetricCache(Font font) {
  final existing = _segmentMetricCaches[font];
  if (existing != null) return existing;

  if (_segmentMetricCaches.length >= _fontBudget) {
    // Dart maps iterate in insertion order, so the first key is the oldest.
    _segmentMetricCaches.remove(_segmentMetricCaches.keys.first);
  }

  final created = <String, SegmentMetrics>{};
  _segmentMetricCaches[font] = created;
  return created;
}

// Evicting a quarter of the cache in one pass keeps lookups allocation-free.
// A strict LRU would need a remove+reinsert on every hit, which is too much
// bookkeeping for the hottest path in the engine.
void _evictOldest(Map<String, SegmentMetrics> cache) {
  final drop = (cache.length / 4).ceil();
  final doomed = cache.keys.take(drop).toList(growable: false);
  for (final key in doomed) {
    cache.remove(key);
  }
}

SegmentMetrics getSegmentMetrics(
    String seg, Map<String, SegmentMetrics> cache, Font font) {
  final cached = cache[seg];
  if (cached != null) return cached;

  final metrics = SegmentMetrics(width: font.measureWidth(seg));

  if (cache.length >= _segmentBudget) _evictOldest(cache);
  cache[seg] = metrics;
  return metrics;
}

List<double>? getSegmentGraphemeWidths(String seg, SegmentMetrics metrics,
    Map<String, SegmentMetrics> cache, Font font) {
  if (metrics.graphemeWidths != null) return metrics.graphemeWidths;

  final widths = <double>[];
  for (final gs in seg.characters) {
    widths.add(getSegmentMetrics(gs, cache, font).width);
  }

  metrics.graphemeWidths = widths.length > 1 ? widths : null;
  return metrics.graphemeWidths;
}

List<double>? getSegmentGraphemePrefixWidths(String seg, SegmentMetrics metrics,
    Map<String, SegmentMetrics> cache, Font font) {
  if (metrics.graphemePrefixWidths != null) return metrics.graphemePrefixWidths;

  final prefixWidths = <double>[];
  var prefix = '';
  for (final gs in seg.characters) {
    prefix += gs;
    prefixWidths.add(getSegmentMetrics(prefix, cache, font).width);
  }

  metrics.graphemePrefixWidths =
      prefixWidths.length > 1 ? prefixWidths : null;
  return metrics.graphemePrefixWidths;
}

/// Drops every cached measurement. Call after a font asset swaps at runtime,
/// or to reclaim memory under pressure.
void clearMeasurementCaches() {
  _segmentMetricCaches.clear();
}

/// Number of segments currently cached for [font]. Exposed for tests.
int debugSegmentCacheSize(Font font) =>
    _segmentMetricCaches[font]?.length ?? 0;
