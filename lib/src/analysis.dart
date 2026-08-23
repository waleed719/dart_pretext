import 'package:characters/characters.dart';

enum WhiteSpaceMode { normal, preWrap }

enum SegmentBreakKind {
  text,
  space,
  preservedSpace,
  tab,
  glue,
  zeroWidthBreak,
  softHyphen,
  hardBreak
}

class MergedSegmentation {
  final int len;
  final List<String> texts;
  final List<bool> isWordLike;
  final List<SegmentBreakKind> kinds;
  final List<int> starts;

  MergedSegmentation({
    required this.len,
    required this.texts,
    required this.isWordLike,
    required this.kinds,
    required this.starts,
  });
}

class AnalysisChunk {
  final int startSegmentIndex;
  final int endSegmentIndex;
  final int consumedEndSegmentIndex;

  AnalysisChunk({
    required this.startSegmentIndex,
    required this.endSegmentIndex,
    required this.consumedEndSegmentIndex,
  });
}

class TextAnalysis extends MergedSegmentation {
  final String normalized;
  final List<AnalysisChunk> chunks;

  TextAnalysis({
    required this.normalized,
    required this.chunks,
    required super.len,
    required super.texts,
    required super.isWordLike,
    required super.kinds,
    required super.starts,
  });
}

class AnalysisProfile {
  const AnalysisProfile();
}

class WhiteSpaceProfile {
  final WhiteSpaceMode mode;
  final bool preserveOrdinarySpaces;
  final bool preserveHardBreaks;

  WhiteSpaceProfile({
    required this.mode,
    required this.preserveOrdinarySpaces,
    required this.preserveHardBreaks,
  });
}

WhiteSpaceProfile getWhiteSpaceProfile(WhiteSpaceMode? mode) {
  final resolvedMode = mode ?? WhiteSpaceMode.normal;
  return resolvedMode == WhiteSpaceMode.preWrap
      ? WhiteSpaceProfile(
          mode: resolvedMode,
          preserveOrdinarySpaces: true,
          preserveHardBreaks: true)
      : WhiteSpaceProfile(
          mode: resolvedMode,
          preserveOrdinarySpaces: false,
          preserveHardBreaks: false);
}

final _collapsibleWhitespaceRunRe = RegExp(r'[ \t\n\r\f]+');
final _needsWhitespaceNormalizationRe = RegExp(r'[\t\n\r\f]| {2,}|^ | $');

String normalizeWhitespaceNormal(String text) {
  if (!_needsWhitespaceNormalizationRe.hasMatch(text)) return text;
  var normalized = text.replaceAll(_collapsibleWhitespaceRunRe, ' ');
  if (normalized.isNotEmpty && normalized.codeUnitAt(0) == 0x20) {
    normalized = normalized.substring(1);
  }
  if (normalized.isNotEmpty &&
      normalized.codeUnitAt(normalized.length - 1) == 0x20) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  return normalized;
}

String normalizeWhitespacePreWrap(String text) {
  if (!RegExp(r'[\r\f]').hasMatch(text)) {
    return text.replaceAll('\r\n', '\n');
  }
  return text.replaceAll('\r\n', '\n').replaceAll(RegExp(r'[\r\f]'), '\n');
}

final _wordLikeRe = RegExp(r'^[\p{L}\p{N}_\-]+$', unicode: true);
final _segmentSplitterRe = RegExp(r'[\p{L}\p{N}_]+|[^\p{L}\p{N}_\s]+|\s+', unicode: true);

bool isCJK(String s) {
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if ((c >= 0x4E00 && c <= 0x9FFF) ||
        (c >= 0x3400 && c <= 0x4DBF) ||
        (c >= 0x3000 && c <= 0x303F) ||
        (c >= 0x3040 && c <= 0x309F) ||
        (c >= 0x30A0 && c <= 0x30FF) ||
        (c >= 0xAC00 && c <= 0xD7AF) ||
        (c >= 0xFF00 && c <= 0xFFEF)) {
      return true;
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// Line-break prohibition (kinsoku shori)
//
// Some characters may never begin a line -- closing brackets, trailing
// punctuation, the Japanese small kana and sound marks -- and some may never
// end one. For Latin text the segmenter glues `word,` into a single segment so
// the question never arises. CJK runs are broken per-grapheme, so the same
// rules have to be enforced at the break site as well; see
// `appendBreakableSegmentFrom` in line_break.dart.
// ---------------------------------------------------------------------------

const prohibitedLineStart = {
  // Latin trailing punctuation.
  '.', ',', '!', '?', ':', ';', ')', ']', '}', '%',
  '"', '”', '’', '»', '›', '…',
  // CJK trailing punctuation and closing brackets.
  '。', '、', '，', '．', '！', '？', '：', '；',
  '）', '］', '｝', '」', '』', '〉', '》',
  '】', '〕', '・', '･',
  // Japanese small kana, sound marks and iteration marks.
  'ー', '々', 'ゝ', 'ゞ', 'ヽ', 'ヾ',
  'っ', 'ッ', 'ゃ', 'ゅ', 'ょ', 'ャ', 'ュ', 'ョ',
  'ぁ', 'ぃ', 'ぅ', 'ぇ', 'ぉ',
  'ァ', 'ィ', 'ゥ', 'ェ', 'ォ',
  '゛', '゜',
};

const prohibitedLineEnd = {
  '(', '[', '{', '“', '‘', '«', '‹',
  '（', '［', '｛', '「', '『', '〈', '《',
  '【', '〔',
};

/// Whether [grapheme] is forbidden from starting a line.
bool isProhibitedLineStart(String grapheme) =>
    prohibitedLineStart.contains(grapheme);

/// Whether [grapheme] is forbidden from ending a line.
bool isProhibitedLineEnd(String grapheme) =>
    prohibitedLineEnd.contains(grapheme);

/// Whether [segment] contains any character that constrains where a line may
/// break inside it. Used to decide whether a breakable run needs its graphemes
/// retained for the prohibition check.
bool containsBreakProhibitedChar(String segment) {
  for (final ch in segment.characters) {
    if (prohibitedLineStart.contains(ch) || prohibitedLineEnd.contains(ch)) {
      return true;
    }
  }
  return false;
}

bool isLeftStickyPunctuationSegment(String segment) {
  bool sawPunctuation = false;
  for (final ch in segment.characters) {
    if (!prohibitedLineStart.contains(ch)) return false;
    sawPunctuation = true;
  }
  return sawPunctuation;
}

bool isRightStickyPunctuationSegment(String segment) {
  bool sawPunctuation = false;
  for (final ch in segment.characters) {
    if (!prohibitedLineEnd.contains(ch)) return false;
    sawPunctuation = true;
  }
  return sawPunctuation;
}

SegmentBreakKind classifySegmentBreakChar(String ch, WhiteSpaceProfile profile) {
  if (profile.preserveOrdinarySpaces || profile.preserveHardBreaks) {
    if (ch == ' ') return SegmentBreakKind.preservedSpace;
    if (ch == '\t') return SegmentBreakKind.tab;
    if (profile.preserveHardBreaks && ch == '\n') return SegmentBreakKind.hardBreak;
  }
  if (ch == ' ') return SegmentBreakKind.space;
  if (ch == '\u00A0' || ch == '\u202F' || ch == '\u2060' || ch == '\uFEFF') {
    return SegmentBreakKind.glue;
  }
  if (ch == '\u200B') return SegmentBreakKind.zeroWidthBreak;
  if (ch == '\u00AD') return SegmentBreakKind.softHyphen;
  return SegmentBreakKind.text;
}

class SegmentationPiece {
  final String text;
  final bool isWordLike;
  final SegmentBreakKind kind;
  final int start;

  SegmentationPiece({
    required this.text,
    required this.isWordLike,
    required this.kind,
    required this.start,
  });
}

List<SegmentationPiece> splitSegmentByBreakKind(
    String segment, bool isWordLike, int start, WhiteSpaceProfile profile) {
  final List<SegmentationPiece> pieces = [];
  SegmentBreakKind? currentKind;
  String currentText = '';
  int currentStart = start;
  bool currentWordLike = false;
  int offset = 0;

  for (final ch in segment.characters) {
    final kind = classifySegmentBreakChar(ch, profile);
    final wordLike = kind == SegmentBreakKind.text && isWordLike;

    // Consecutive characters of the same kind coalesce into one segment --
    // except hard breaks, where each newline has to stay addressable so that a
    // blank line between two of them survives layout.
    if (currentKind != null &&
        kind == currentKind &&
        wordLike == currentWordLike &&
        kind != SegmentBreakKind.hardBreak) {
      currentText += ch;
      offset += ch.length;
      continue;
    }

    if (currentKind != null) {
      pieces.add(SegmentationPiece(
          text: currentText,
          isWordLike: currentWordLike,
          kind: currentKind,
          start: currentStart));
    }

    currentKind = kind;
    currentText = ch;
    currentStart = start + offset;
    currentWordLike = wordLike;
    offset += ch.length;
  }

  if (currentKind != null) {
    pieces.add(SegmentationPiece(
        text: currentText,
        isWordLike: currentWordLike,
        kind: currentKind,
        start: currentStart));
  }

  return pieces;
}

MergedSegmentation buildMergedSegmentation(
  String normalized,
  AnalysisProfile profile,
  WhiteSpaceProfile whiteSpaceProfile,
) {
  final List<String> mergedTexts = [];
  final List<bool> mergedWordLike = [];
  final List<SegmentBreakKind> mergedKinds = [];
  final List<int> mergedStarts = [];

  // An opening bracket may not end a line, so it is held back and glued onto
  // the text it introduces rather than emitted as a segment of its own.
  String? pendingOpener;
  int pendingOpenerStart = 0;

  void flushPendingOpener() {
    if (pendingOpener == null) return;
    mergedTexts.add(pendingOpener!);
    mergedWordLike.add(false);
    mergedKinds.add(SegmentBreakKind.text);
    mergedStarts.add(pendingOpenerStart);
    pendingOpener = null;
  }

  final matches = _segmentSplitterRe.allMatches(normalized);
  int globalIndex = 0;

  for (final match in matches) {
    final String segmentText = match.group(0)!;
    final bool wordLike = _wordLikeRe.hasMatch(segmentText);

    for (var piece in splitSegmentByBreakKind(
        segmentText, wordLike, globalIndex, whiteSpaceProfile)) {
      final bool isText = piece.kind == SegmentBreakKind.text;

      if (!isText) {
        // A space or a break ends the opener's reach.
        flushPendingOpener();
        mergedTexts.add(piece.text);
        mergedWordLike.add(piece.isWordLike);
        mergedKinds.add(piece.kind);
        mergedStarts.add(piece.start);
        continue;
      }

      // Trailing punctuation glues onto the preceding word so that no line can
      // begin with it.
      if (pendingOpener == null &&
          mergedTexts.isNotEmpty &&
          mergedKinds.last == SegmentBreakKind.text &&
          !piece.isWordLike &&
          isLeftStickyPunctuationSegment(piece.text)) {
        mergedTexts.last += piece.text;
        continue;
      }

      // An opening bracket waits for whatever text follows it.
      if (!piece.isWordLike && isRightStickyPunctuationSegment(piece.text)) {
        flushPendingOpener();
        pendingOpener = piece.text;
        pendingOpenerStart = piece.start;
        continue;
      }

      if (pendingOpener != null) {
        mergedTexts.add(pendingOpener! + piece.text);
        // Keep the word's own breakability: gluing a bracket on must not turn
        // a breakable word into an unbreakable run that overflows a narrow
        // measure. The bracket is kept off a line end by the prohibition
        // check at the break site instead.
        mergedWordLike.add(piece.isWordLike);
        mergedKinds.add(SegmentBreakKind.text);
        mergedStarts.add(pendingOpenerStart);
        pendingOpener = null;
        continue;
      }

      mergedTexts.add(piece.text);
      mergedWordLike.add(piece.isWordLike);
      mergedKinds.add(piece.kind);
      mergedStarts.add(piece.start);
    }
    globalIndex += segmentText.length;
  }

  flushPendingOpener();

  return MergedSegmentation(
      len: mergedTexts.length,
      texts: mergedTexts,
      isWordLike: mergedWordLike,
      kinds: mergedKinds,
      starts: mergedStarts);
}

List<AnalysisChunk> compileAnalysisChunks(
    MergedSegmentation segmentation, WhiteSpaceProfile profile) {
  if (segmentation.len == 0) return [];
  if (!profile.preserveHardBreaks) {
    return [
      AnalysisChunk(
          startSegmentIndex: 0,
          endSegmentIndex: segmentation.len,
          consumedEndSegmentIndex: segmentation.len)
    ];
  }

  final List<AnalysisChunk> chunks = [];
  int startSegmentIndex = 0;

  for (int i = 0; i < segmentation.len; i++) {
    if (segmentation.kinds[i] != SegmentBreakKind.hardBreak) continue;

    chunks.add(AnalysisChunk(
        startSegmentIndex: startSegmentIndex,
        endSegmentIndex: i,
        consumedEndSegmentIndex: i + 1));
    startSegmentIndex = i + 1;
  }

  if (startSegmentIndex < segmentation.len) {
    chunks.add(AnalysisChunk(
        startSegmentIndex: startSegmentIndex,
        endSegmentIndex: segmentation.len,
        consumedEndSegmentIndex: segmentation.len));
  }

  return chunks;
}

TextAnalysis analyzeText(String text, AnalysisProfile profile,
    {WhiteSpaceMode whiteSpace = WhiteSpaceMode.normal}) {
  final whiteSpaceProfile = getWhiteSpaceProfile(whiteSpace);
  final normalized = whiteSpaceProfile.mode == WhiteSpaceMode.preWrap
      ? normalizeWhitespacePreWrap(text)
      : normalizeWhitespaceNormal(text);

  if (normalized.isEmpty) {
    return TextAnalysis(
        normalized: normalized,
        chunks: [],
        len: 0,
        texts: [],
        isWordLike: [],
        kinds: [],
        starts: []);
  }

  final segmentation =
      buildMergedSegmentation(normalized, profile, whiteSpaceProfile);
  final chunks = compileAnalysisChunks(segmentation, whiteSpaceProfile);

  return TextAnalysis(
      normalized: normalized,
      chunks: chunks,
      len: segmentation.len,
      texts: segmentation.texts,
      isWordLike: segmentation.isWordLike,
      kinds: segmentation.kinds,
      starts: segmentation.starts);
}
