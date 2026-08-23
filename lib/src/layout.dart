import 'package:characters/characters.dart';

import 'analysis.dart';
import 'measurement.dart';
import 'font.dart';
import 'line_break.dart';

export 'line_break.dart' show LineBreakCursor;
export 'analysis.dart' show WhiteSpaceMode;

class LayoutResult {
  final int lineCount;
  final double height;

  LayoutResult({required this.lineCount, required this.height});
}

class LayoutCursor {
  final int segmentIndex;
  final int graphemeIndex;

  LayoutCursor({required this.segmentIndex, required this.graphemeIndex});

  LineBreakCursor toLineBreak() =>
      LineBreakCursor(segmentIndex: segmentIndex, graphemeIndex: graphemeIndex);

  factory LayoutCursor.fromLineBreak(LineBreakCursor cursor) => LayoutCursor(
        segmentIndex: cursor.segmentIndex,
        graphemeIndex: cursor.graphemeIndex,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LayoutCursor &&
          segmentIndex == other.segmentIndex &&
          graphemeIndex == other.graphemeIndex;

  @override
  int get hashCode => Object.hash(segmentIndex, graphemeIndex);
}

class LayoutLineRange {
  final double width;
  final LayoutCursor start;
  final LayoutCursor end;

  LayoutLineRange({
    required this.width,
    required this.start,
    required this.end,
  });
}

class LayoutLine extends LayoutLineRange {
  /// The text to draw for this line, including the hyphen materialized by a
  /// soft-hyphen break and the spaces a tab expands to.
  final String text;

  /// Whether this line ends at a soft hyphen. The hyphen is already present in
  /// [text]; this flag is exposed for renderers that need to treat it
  /// specially (justification, for instance, should not stretch into it).
  final bool endsWithHyphen;

  LayoutLine({
    required this.text,
    required super.width,
    required super.start,
    required super.end,
    this.endsWithHyphen = false,
  });
}

class LayoutLinesResult extends LayoutResult {
  final List<LayoutLine> lines;

  LayoutLinesResult({
    required super.lineCount,
    required super.height,
    required this.lines,
  });
}

class PreparedText extends PreparedLineBreakData {
  final List<String> segments;

  PreparedText({
    required this.segments,
    required super.widths,
    required super.kinds,
    required super.breakableWidths,
    required super.breakablePrefixWidths,
    required super.breakableGraphemes,
    required super.hyphenWidth,
  });

  bool get isEmpty => widths.isEmpty;
}

/// Analyzes [text] and precomputes the widths and break opportunities the
/// layout functions need. This is the expensive step: it measures once per
/// distinct segment, then every subsequent layout at any width is arithmetic.
PreparedText prepare(
  String text,
  Font font, {
  WhiteSpaceMode whiteSpace = WhiteSpaceMode.normal,
}) {
  const profile = AnalysisProfile();
  final analysis = analyzeText(text, profile, whiteSpace: whiteSpace);

  if (analysis.len == 0) {
    return PreparedText(
      segments: const [],
      widths: const [],
      kinds: const [],
      breakableWidths: const [],
      breakablePrefixWidths: const [],
      breakableGraphemes: const [],
      hyphenWidth: 0,
    );
  }

  final cache = getSegmentMetricCache(font);
  final engineProfile = getEngineProfile();

  final List<double> widths = [];
  final List<SegmentBreakKind> kinds = [];
  final List<List<double>?> breakableWidths = [];
  final List<List<double>?> breakablePrefixWidths = [];
  final List<List<String>?> breakableGraphemes = [];
  final List<String> segments = [];

  double hyphenWidth = 0;
  double? singleTabAdvance;

  for (int m = 0; m < analysis.len; m++) {
    final segText = analysis.texts[m];
    final segKind = analysis.kinds[m];

    // A hard break has no advance. A soft hyphen has none either on the lines
    // that pass through it -- it only costs a glyph when the line actually
    // breaks there, which the breaker charges separately via [hyphenWidth].
    if (segKind == SegmentBreakKind.softHyphen ||
        segKind == SegmentBreakKind.hardBreak) {
      if (segKind == SegmentBreakKind.softHyphen && hyphenWidth == 0) {
        hyphenWidth = getSegmentMetrics('-', cache, font).width;
      }
      widths.add(0);
      kinds.add(segKind);
      breakableWidths.add(null);
      breakablePrefixWidths.add(null);
      breakableGraphemes.add(null);
      segments.add(segText);
      continue;
    }

    // True tab stops require the renderer to position each run on the line
    // independently. Until it can, a tab is a fixed advance of `tabSize`
    // spaces, which measures and draws consistently.
    if (segKind == SegmentBreakKind.tab) {
      singleTabAdvance ??=
          getSegmentMetrics(' ', cache, font).width * engineProfile.tabSize;
      widths.add(singleTabAdvance * segText.length);
      kinds.add(segKind);
      breakableWidths.add(null);
      breakablePrefixWidths.add(null);
      breakableGraphemes.add(null);
      segments.add(segText);
      continue;
    }

    final segMetrics = getSegmentMetrics(segText, cache, font);
    widths.add(segMetrics.width);
    kinds.add(segKind);
    segments.add(segText);

    // A run may be broken mid-word if it is word-like, or if it is CJK, where
    // there are no spaces to break at in the first place.
    final cjk = isCJK(segText);
    if ((analysis.isWordLike[m] || cjk) && segText.length > 1) {
      breakableWidths
          .add(getSegmentGraphemeWidths(segText, segMetrics, cache, font));
      breakablePrefixWidths.add(engineProfile.preferPrefixWidthsForBreakableRuns
          ? getSegmentGraphemePrefixWidths(segText, segMetrics, cache, font)
          : null);
      // Graphemes are retained only where a mid-run break could land on a
      // character that may not begin or end a line -- CJK runs, and the Latin
      // words the segmenter glued a bracket onto.
      breakableGraphemes.add(containsBreakProhibitedChar(segText)
          ? segText.characters.toList(growable: false)
          : null);
    } else {
      breakableWidths.add(null);
      breakablePrefixWidths.add(null);
      breakableGraphemes.add(null);
    }
  }

  return PreparedText(
    segments: segments,
    widths: widths,
    kinds: kinds,
    breakableWidths: breakableWidths,
    breakablePrefixWidths: breakablePrefixWidths,
    breakableGraphemes: breakableGraphemes,
    hyphenWidth: hyphenWidth,
  );
}

/// Counts the lines [prepared] occupies at [maxWidth] without materializing any
/// line text. This is the cheap query -- use it for fitting searches.
LayoutResult layout(PreparedText prepared, double maxWidth, double lineHeight) {
  final count = countPreparedLines(prepared, maxWidth);
  return LayoutResult(lineCount: count, height: count * lineHeight);
}

void walkLineRanges(
  PreparedText prepared,
  double maxWidth,
  void Function(LayoutLineRange) onLine,
) {
  walkPreparedLinesSimple(prepared, maxWidth, (line) {
    onLine(
      LayoutLineRange(
        width: line.width,
        start: LayoutCursor(
          segmentIndex: line.startSegmentIndex,
          graphemeIndex: line.startGraphemeIndex,
        ),
        end: LayoutCursor(
          segmentIndex: line.endSegmentIndex,
          graphemeIndex: line.endGraphemeIndex,
        ),
      ),
    );
  });
}

/// Width of the widest line when nothing constrains the text.
///
/// Hard breaks still apply, so a paragraph with newlines reports the widest of
/// its lines rather than the width of the whole string.
double measureNaturalWidth(PreparedText prepared) {
  double maxW = 0;
  walkLineRanges(prepared, double.infinity, (line) {
    if (line.width > maxW) maxW = line.width;
  });
  return maxW;
}

/// Reconstructs the display string for one laid-out line.
///
/// Cursor semantics:
///   - `(segmentIndex, 0)` is the boundary before that segment.
///   - `(segmentIndex, n)` with n > 0 is n graphemes into that segment, which
///     happens only where a line broke mid-run.
///
/// So the last segment contributing characters is `endSegment - 1` when
/// `endGraph == 0`, and `endSegment` itself otherwise. Everything is emitted
/// in a single pass that computes a `[from, to)` grapheme slice per segment;
/// the two-loop version this replaced could emit the same characters twice
/// when the start and end segments coincided.
String _buildLineText(PreparedText prepared, InternalLayoutLine line) {
  final segments = prepared.segments;
  final kinds = prepared.kinds;

  final int startSegment = line.startSegmentIndex;
  final int startGraph = line.startGraphemeIndex;
  final int endSegment = line.endSegmentIndex;
  final int endGraph = line.endGraphemeIndex;

  final int lastSeg = endGraph > 0 ? endSegment : endSegment - 1;
  if (lastSeg < startSegment) return line.endsWithHyphen ? '-' : '';

  final tabSize = getEngineProfile().tabSize;
  final buffer = StringBuffer();

  for (int i = startSegment; i <= lastSeg; i++) {
    if (i >= segments.length) break;

    final kind = kinds[i];

    // Soft hyphens and hard breaks have no glyph of their own. A break that
    // lands on a soft hyphen renders it via [line.endsWithHyphen] below.
    if (kind == SegmentBreakKind.softHyphen ||
        kind == SegmentBreakKind.hardBreak) {
      continue;
    }

    // A collapsible space that ends the line hangs past the measure and is not
    // painted, matching the width the breaker reported for the line.
    // Preserved whitespace stays, because preserving it is the point.
    if (kind == SegmentBreakKind.space && i == lastSeg && endGraph == 0) {
      continue;
    }

    // Tabs advance a fixed number of space widths, so they draw as that many
    // spaces and stay consistent with the width `prepare` charged for them.
    if (kind == SegmentBreakKind.tab) {
      buffer.write(' ' * (segments[i].length * tabSize));
      continue;
    }

    final seg = segments[i];

    // `from` is non-zero only for the first segment, when the previous line
    // broke mid-run. `to` is finite only for the last, when this line does.
    final int from = (i == startSegment) ? startGraph : 0;
    final int? to = (i == lastSeg && endGraph > 0) ? endGraph : null;

    if (from == 0 && to == null) {
      buffer.write(seg);
      continue;
    }

    final skipped = seg.characters.skip(from);
    buffer.write(to != null ? skipped.take(to - from).string : skipped.string);
  }

  if (line.endsWithHyphen) buffer.write('-');
  return buffer.toString();
}

/// Lays out one line starting at [start], fitting [maxWidth].
///
/// Pull-based: ask for each line with whatever width is available at that
/// vertical position. This is what makes flowing text around obstacles or into
/// a shape possible.
LayoutLine? layoutNextLine(
  PreparedText prepared,
  LayoutCursor start,
  double maxWidth,
) {
  final line = layoutNextLineRangeSimple(
    prepared,
    start.toLineBreak(),
    maxWidth,
  );
  if (line == null) return null;

  return LayoutLine(
    text: _buildLineText(prepared, line),
    width: line.width,
    endsWithHyphen: line.endsWithHyphen,
    start: LayoutCursor(
      segmentIndex: line.startSegmentIndex,
      graphemeIndex: line.startGraphemeIndex,
    ),
    end: LayoutCursor(
      segmentIndex: line.endSegmentIndex,
      graphemeIndex: line.endGraphemeIndex,
    ),
  );
}

LayoutLinesResult layoutWithLines(
  PreparedText prepared,
  double maxWidth,
  double lineHeight,
) {
  final lines = <LayoutLine>[];

  walkPreparedLinesSimple(prepared, maxWidth, (line) {
    lines.add(
      LayoutLine(
        text: _buildLineText(prepared, line),
        width: line.width,
        endsWithHyphen: line.endsWithHyphen,
        start: LayoutCursor(
          segmentIndex: line.startSegmentIndex,
          graphemeIndex: line.startGraphemeIndex,
        ),
        end: LayoutCursor(
          segmentIndex: line.endSegmentIndex,
          graphemeIndex: line.endGraphemeIndex,
        ),
      ),
    );
  });

  return LayoutLinesResult(
    lineCount: lines.length,
    height: lines.length * lineHeight,
    lines: lines,
  );
}
