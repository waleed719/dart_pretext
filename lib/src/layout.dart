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
  final String text;

  LayoutLine({
    required this.text,
    required super.width,
    required super.start,
    required super.end,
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
  });
}

PreparedText prepare(
  String text,
  Font font, {
  WhiteSpaceMode whiteSpace = WhiteSpaceMode.normal,
}) {
  final profile = AnalysisProfile();
  final analysis = analyzeText(text, profile, whiteSpace: whiteSpace);

  if (analysis.len == 0) {
    return PreparedText(
      segments: [],
      widths: [],
      kinds: [],
      breakableWidths: [],
      breakablePrefixWidths: [],
    );
  }

  final cache = getSegmentMetricCache(font);
  final engineProfile = getEngineProfile();

  final List<double> widths = [];
  final List<SegmentBreakKind> kinds = [];
  final List<List<double>?> breakableWidths = [];
  final List<List<double>?> breakablePrefixWidths = [];
  final List<String> segments = [];

  for (int m = 0; m < analysis.len; m++) {
    final segText = analysis.texts[m];
    final segKind = analysis.kinds[m];

    if (segKind == SegmentBreakKind.softHyphen ||
        segKind == SegmentBreakKind.hardBreak ||
        segKind == SegmentBreakKind.tab) {
      widths.add(0);
      kinds.add(segKind);
      breakableWidths.add(null);
      breakablePrefixWidths.add(null);
      segments.add(segText);
      continue;
    }

    final segMetrics = getSegmentMetrics(segText, cache, font);
    widths.add(segMetrics.width);
    kinds.add(segKind);
    segments.add(segText);

    if (analysis.isWordLike[m] && segText.length > 1) {
      final gWidths = getSegmentGraphemeWidths(
        segText,
        segMetrics,
        cache,
        font,
      );
      breakableWidths.add(gWidths);
      final gpuPrefixWidths = engineProfile.preferPrefixWidthsForBreakableRuns
          ? getSegmentGraphemePrefixWidths(segText, segMetrics, cache, font)
          : null;
      breakablePrefixWidths.add(gpuPrefixWidths);
    } else {
      breakableWidths.add(null);
      breakablePrefixWidths.add(null);
    }
  }

  return PreparedText(
    segments: segments,
    widths: widths,
    kinds: kinds,
    breakableWidths: breakableWidths,
    breakablePrefixWidths: breakablePrefixWidths,
  );
}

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

double measureNaturalWidth(PreparedText prepared) {
  double maxW = 0;
  walkLineRanges(prepared, double.infinity, (line) {
    if (line.width > maxW) maxW = line.width;
  });
  return maxW;
}

/// Reconstructs the display string for a layout line defined by a cursor range.
///
/// Cursor semantics:
///   - (segmentIndex, graphemeIndex=0)  → start of that segment
///   - (segmentIndex, graphemeIndex=N)  → N graphemes into that segment (used
///     only for the start cursor when mid-word breaking occurred)
///
/// End cursor semantics (endSegment, endGraph):
///   - endGraph == 0  → line ends at the boundary BEFORE segment[endSegment];
///                       the inclusive range is segments[startSegment..endSegment-1]
///   - endGraph >  0  → line ends after the first `endGraph` graphemes of
///                       segment[endSegment]; segments[startSegment..endSegment]
///                       are all (partially) included
///
/// The old implementation had a subtle double-emission bug: it ran the
/// `for i < endSegment` loop (which included full segments up to endSegment-1)
/// AND then fired an `endGraph > 0` block for `segments[endSegment]`.  When
/// the two regions overlapped — e.g. startSegment == endSegment and both the
/// loop and the tail block targeted the same segment — characters were emitted
/// twice.  The fix is to unify everything into a single segment-by-segment
/// pass that computes [from, to) grapheme slices per segment consistently.
String _buildLineTextFromRange(
  List<String> segments,
  List<SegmentBreakKind> kinds,
  int startSegment,
  int startGraph,
  int endSegment,
  int endGraph,
) {
  // Determine the index of the last segment that contributes characters.
  //   endGraph == 0  → last contributing segment is endSegment - 1
  //   endGraph >  0  → last contributing segment is endSegment itself
  final int lastSeg = endGraph > 0 ? endSegment : endSegment - 1;

  if (lastSeg < startSegment) return ''; // empty / degenerate line

  String text = '';

  for (int i = startSegment; i <= lastSeg; i++) {
    if (i >= segments.length) break;

    // Soft hyphens are invisible; hard breaks / tabs have zero width and are
    // not rendered as glyphs.
    if (kinds[i] == SegmentBreakKind.softHyphen ||
        kinds[i] == SegmentBreakKind.hardBreak ||
        kinds[i] == SegmentBreakKind.tab) {
      continue;
    }

    final seg = segments[i];

    // The grapheme range [from, to) within this segment:
    //   • `from` is non-zero only for the very first segment when we started
    //     mid-word (i.e. after a mid-word line break on the previous line).
    //   • `to` is finite only for the very last segment when the line ends
    //     mid-word.
    final int from = (i == startSegment) ? startGraph : 0;
    final int? to = (i == lastSeg && endGraph > 0) ? endGraph : null;

    if (from == 0 && to == null) {
      // Common fast path: include the entire segment string directly.
      text += seg;
    } else {
      final chars = seg.characters;
      final skipped = chars.skip(from);
      text += (to != null) ? skipped.take(to - from).string : skipped.string;
    }
  }

  return text;
}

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

  final text = _buildLineTextFromRange(
    prepared.segments,
    prepared.kinds,
    line.startSegmentIndex,
    line.startGraphemeIndex,
    line.endSegmentIndex,
    line.endGraphemeIndex,
  );

  return LayoutLine(
    text: text,
    width: line.width,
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
  List<LayoutLine> lines = [];
  LayoutCursor cursor = LayoutCursor(segmentIndex: 0, graphemeIndex: 0);

  while (cursor.segmentIndex < prepared.widths.length) {
    final nLine = layoutNextLine(prepared, cursor, maxWidth);
    if (nLine == null) break;
    lines.add(nLine);
    cursor = nLine.end;
  }
  return LayoutLinesResult(
    lineCount: lines.length,
    height: lines.length * lineHeight,
    lines: lines,
  );
}
