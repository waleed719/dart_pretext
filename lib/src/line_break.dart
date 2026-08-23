import 'analysis.dart';
import 'measurement.dart';

class LineBreakCursor {
  final int segmentIndex;
  final int graphemeIndex;

  LineBreakCursor({required this.segmentIndex, required this.graphemeIndex});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LineBreakCursor &&
          segmentIndex == other.segmentIndex &&
          graphemeIndex == other.graphemeIndex;

  @override
  int get hashCode => Object.hash(segmentIndex, graphemeIndex);
}

class PreparedLineBreakData {
  final List<double> widths;
  final List<SegmentBreakKind> kinds;
  final List<List<double>?> breakableWidths;
  final List<List<double>?> breakablePrefixWidths;

  /// Grapheme text for runs where line-break prohibition has to be enforced at
  /// the break site -- CJK runs, and words the segmenter glued a bracket onto.
  /// `null` everywhere else, so ordinary Latin text pays nothing for it.
  final List<List<String>?> breakableGraphemes;

  /// Advance of the hyphen that materializes when a line breaks at a soft
  /// hyphen. Zero when the text contains no soft hyphens.
  final double hyphenWidth;

  PreparedLineBreakData({
    required this.widths,
    required this.kinds,
    required this.breakableWidths,
    required this.breakablePrefixWidths,
    required this.breakableGraphemes,
    required this.hyphenWidth,
  });
}

class InternalLayoutLine {
  final int startSegmentIndex;
  final int startGraphemeIndex;
  final int endSegmentIndex;
  final int endGraphemeIndex;
  final double width;

  /// Whether this line ends at a soft hyphen and must render a hyphen glyph.
  final bool endsWithHyphen;

  InternalLayoutLine({
    required this.startSegmentIndex,
    required this.startGraphemeIndex,
    required this.endSegmentIndex,
    required this.endGraphemeIndex,
    required this.width,
    this.endsWithHyphen = false,
  });
}

bool canBreakAfter(SegmentBreakKind kind) {
  return kind == SegmentBreakKind.space ||
      kind == SegmentBreakKind.preservedSpace ||
      kind == SegmentBreakKind.tab ||
      kind == SegmentBreakKind.zeroWidthBreak ||
      kind == SegmentBreakKind.softHyphen;
}

double _getBreakableAdvance(
  List<double> graphemeWidths,
  List<double>? graphemePrefixWidths,
  int graphemeIndex,
  bool preferPrefix,
) {
  if (!preferPrefix || graphemePrefixWidths == null) {
    return graphemeWidths[graphemeIndex];
  }
  return graphemePrefixWidths[graphemeIndex] -
      (graphemeIndex > 0 ? graphemePrefixWidths[graphemeIndex - 1] : 0);
}

int normalizeSimpleLineStartSegmentIndex(
  PreparedLineBreakData prepared,
  int segmentIndex,
) {
  while (segmentIndex < prepared.widths.length) {
    final kind = prepared.kinds[segmentIndex];
    if (kind != SegmentBreakKind.space &&
        kind != SegmentBreakKind.zeroWidthBreak &&
        kind != SegmentBreakKind.softHyphen) {
      break;
    }
    segmentIndex++;
  }
  return segmentIndex;
}

LineBreakCursor normalizeLineStart(
  PreparedLineBreakData prepared,
  LineBreakCursor start,
) {
  int segmentIndex = start.segmentIndex;

  if (segmentIndex >= prepared.widths.length) return start;

  if (start.graphemeIndex > 0) return start;

  segmentIndex = normalizeSimpleLineStartSegmentIndex(prepared, segmentIndex);
  return LineBreakCursor(segmentIndex: segmentIndex, graphemeIndex: 0);
}

InternalLayoutLine? layoutNextLineRangeSimple(
  PreparedLineBreakData prepared,
  LineBreakCursor startRaw,
  double maxWidth,
) {
  final normalizedStart = normalizeLineStart(prepared, startRaw);
  if (normalizedStart.segmentIndex >= prepared.widths.length) return null;

  final widths = prepared.widths;
  final kinds = prepared.kinds;
  final breakableWidths = prepared.breakableWidths;
  final breakablePrefixWidths = prepared.breakablePrefixWidths;
  final breakableGraphemes = prepared.breakableGraphemes;
  final hyphenWidth = prepared.hyphenWidth;

  final engineProfile = getEngineProfile();
  final double lineFitEpsilon = engineProfile.lineFitEpsilon;
  final bool preferPrefix = engineProfile.preferPrefixWidthsForBreakableRuns;

  double lineW = 0.0;
  bool hasContent = false;
  final int lineStartSegmentIndex = normalizedStart.segmentIndex;
  final int lineStartGraphemeIndex = normalizedStart.graphemeIndex;
  int lineEndSegmentIndex = lineStartSegmentIndex;
  int lineEndGraphemeIndex = lineStartGraphemeIndex;
  int pendingBreakSegmentIndex = -1;
  double pendingBreakPaintWidth = 0;

  bool endsAtSoftHyphen(int endSegmentIndex, int endGraphemeIndex) {
    if (endGraphemeIndex != 0) return false;
    final last = endSegmentIndex - 1;
    if (last < 0 || last >= kinds.length) return false;
    if (kinds[last] != SegmentBreakKind.softHyphen) return false;
    // A soft hyphen at the very end of the text is never rendered.
    return endSegmentIndex < kinds.length;
  }

  InternalLayoutLine? finishLine({
    int? endSegmentIndex,
    int? endGraphemeIndex,
    double? width,
  }) {
    if (!hasContent) return null;
    final es = endSegmentIndex ?? lineEndSegmentIndex;
    final eg = endGraphemeIndex ?? lineEndGraphemeIndex;
    final hyphenated = endsAtSoftHyphen(es, eg);
    return InternalLayoutLine(
      startSegmentIndex: lineStartSegmentIndex,
      startGraphemeIndex: lineStartGraphemeIndex,
      endSegmentIndex: es,
      endGraphemeIndex: eg,
      // The hyphen is charged here, in one place, so that every path that can
      // end a line at a soft hyphen reports a width matching what it draws.
      width: (width ?? lineW) + (hyphenated ? hyphenWidth : 0),
      endsWithHyphen: hyphenated,
    );
  }

  void startLineAtSegment(int segmentIndex, double width) {
    hasContent = true;
    lineEndSegmentIndex = segmentIndex + 1;
    lineEndGraphemeIndex = 0;
    lineW = width;
  }

  void startLineAtGrapheme(int segmentIndex, int graphemeIndex, double width) {
    hasContent = true;
    lineEndSegmentIndex = segmentIndex;
    lineEndGraphemeIndex = graphemeIndex + 1;
    lineW = width;
  }

  void appendWholeSegment(int segmentIndex, double width) {
    if (!hasContent) {
      startLineAtSegment(segmentIndex, width);
      return;
    }
    lineW += width;
    lineEndSegmentIndex = segmentIndex + 1;
    lineEndGraphemeIndex = 0;
  }

  void updatePendingBreak(int segmentIndex, double segmentWidth) {
    if (!canBreakAfter(kinds[segmentIndex])) return;
    pendingBreakSegmentIndex = segmentIndex + 1;
    pendingBreakPaintWidth = lineW - segmentWidth;
  }

  bool pendingBreakIsBehindCursor() {
    return lineEndSegmentIndex > pendingBreakSegmentIndex ||
        (lineEndSegmentIndex == pendingBreakSegmentIndex &&
            lineEndGraphemeIndex > 0);
  }

  // Walks the break point backwards while it would strand a character that may
  // not begin a line, or leave one that may not end a line. Bounded, so a run
  // of nothing but prohibited characters degrades to breaking anyway rather
  // than shunting the entire run onto the next line.
  void retreatForProhibition(
    int segmentIndex,
    int breakAt,
    List<double> gWidths,
    List<double>? gPrefixWidths,
  ) {
    final graphemes = breakableGraphemes[segmentIndex];
    if (graphemes == null) return;

    final floor = (lineStartSegmentIndex == segmentIndex)
        ? lineStartGraphemeIndex + 1
        : 0;

    int g = breakAt;
    int guard = 0;
    while (g > floor && guard < 8) {
      final startsBad =
          g < graphemes.length && isProhibitedLineStart(graphemes[g]);
      final endsBad = g > 0 && isProhibitedLineEnd(graphemes[g - 1]);
      if (!startsBad && !endsBad) break;
      g--;
      guard++;
    }

    if (g == breakAt) return;

    for (int k = g; k < breakAt; k++) {
      lineW -= _getBreakableAdvance(gWidths, gPrefixWidths, k, preferPrefix);
    }
    lineEndSegmentIndex = segmentIndex;
    lineEndGraphemeIndex = g;
  }

  InternalLayoutLine? appendBreakableSegmentFrom(
    int segmentIndex,
    int startGraphemeIndex,
  ) {
    final gWidths = breakableWidths[segmentIndex]!;
    final gPrefixWidths = breakablePrefixWidths[segmentIndex];
    for (int g = startGraphemeIndex; g < gWidths.length; g++) {
      final gw = _getBreakableAdvance(gWidths, gPrefixWidths, g, preferPrefix);

      if (!hasContent) {
        startLineAtGrapheme(segmentIndex, g, gw);
        continue;
      }

      if (lineW + gw > maxWidth + lineFitEpsilon) {
        retreatForProhibition(segmentIndex, g, gWidths, gPrefixWidths);
        return finishLine();
      }

      lineW += gw;
      lineEndSegmentIndex = segmentIndex;
      lineEndGraphemeIndex = g + 1;
    }

    if (hasContent &&
        lineEndSegmentIndex == segmentIndex &&
        lineEndGraphemeIndex == gWidths.length) {
      lineEndSegmentIndex = segmentIndex + 1;
      lineEndGraphemeIndex = 0;
    }
    return null;
  }

  for (int i = normalizedStart.segmentIndex; i < widths.length; i++) {
    final w = widths[i];
    final kind = kinds[i];
    final startGraphemeIndex = (i == normalizedStart.segmentIndex)
        ? normalizedStart.graphemeIndex
        : 0;

    // A hard break terminates the line unconditionally and is consumed, so the
    // next line starts after it. `hasContent` is forced true so that a blank
    // line between two consecutive breaks is still emitted.
    if (kind == SegmentBreakKind.hardBreak) {
      hasContent = true;
      return finishLine(
        endSegmentIndex: i + 1,
        endGraphemeIndex: 0,
        width: lineW,
      );
    }

    // Ending a line at a soft hyphen draws a hyphen, so the hyphen has to fit
    // inside the measure. When it does not, prefer an earlier break; when
    // there is no earlier one, step over this break point entirely and let the
    // word break somewhere further along.
    if (kind == SegmentBreakKind.softHyphen &&
        hasContent &&
        lineW + hyphenWidth > maxWidth + lineFitEpsilon) {
      if (pendingBreakSegmentIndex >= 0 && !pendingBreakIsBehindCursor()) {
        return finishLine(
          endSegmentIndex: pendingBreakSegmentIndex,
          endGraphemeIndex: 0,
          width: pendingBreakPaintWidth,
        );
      }
      continue;
    }

    if (!hasContent) {
      if (startGraphemeIndex > 0) {
        final line = appendBreakableSegmentFrom(i, startGraphemeIndex);
        if (line != null) return line;
      } else if (w > maxWidth && breakableWidths[i] != null) {
        final line = appendBreakableSegmentFrom(i, 0);
        if (line != null) return line;
      } else {
        startLineAtSegment(i, w);
      }
      updatePendingBreak(i, w);
      continue;
    }

    final newW = lineW + w;
    if (newW > maxWidth + lineFitEpsilon) {
      if (canBreakAfter(kind)) {
        appendWholeSegment(i, w);
        // The break character that pushed the line over hangs past the
        // measure: the line consumes it, but it is not part of the painted
        // width. Charging it would make the line report wider than it draws
        // and would throw off right- and centre-alignment.
        return finishLine(
          endSegmentIndex: i + 1,
          endGraphemeIndex: 0,
          width: lineW - w,
        );
      }

      if (pendingBreakSegmentIndex >= 0) {
        if (pendingBreakIsBehindCursor()) {
          return finishLine();
        }
        return finishLine(
          endSegmentIndex: pendingBreakSegmentIndex,
          endGraphemeIndex: 0,
          width: pendingBreakPaintWidth,
        );
      }

      if (w > maxWidth && breakableWidths[i] != null) {
        final currentLine = finishLine();
        if (currentLine != null) return currentLine;
        final line = appendBreakableSegmentFrom(i, 0);
        if (line != null) return line;
      }

      return finishLine();
    }

    appendWholeSegment(i, w);
    updatePendingBreak(i, w);
  }

  return finishLine();
}

int walkPreparedLinesSimple(
  PreparedLineBreakData prepared,
  double maxWidth,
  void Function(InternalLayoutLine line)? onLine,
) {
  int lineCount = 0;
  LineBreakCursor cursor = LineBreakCursor(segmentIndex: 0, graphemeIndex: 0);

  while (true) {
    if (cursor.segmentIndex >= prepared.widths.length) break;
    final line = layoutNextLineRangeSimple(prepared, cursor, maxWidth);
    if (line == null) break;

    final next = LineBreakCursor(
      segmentIndex: line.endSegmentIndex,
      graphemeIndex: line.endGraphemeIndex,
    );

    // Every line must consume at least one grapheme. Bailing out here rather
    // than asserting keeps a pathological input from hanging the UI thread.
    if (next == cursor) break;

    lineCount++;
    if (onLine != null) onLine(line);
    cursor = next;
  }

  return lineCount;
}

int countPreparedLines(PreparedLineBreakData prepared, double maxWidth) {
  return walkPreparedLinesSimple(prepared, maxWidth, null);
}
