# dart_pretext

A high-performance text analysis and line-layout engine for pure Dart.

This package contains the core pretext logic with zero Flutter UI dependencies, so it can run in:
- Dart CLI tools
- Server-side Dart
- PDF/document generators
- Any other pure Dart environment

`flutter_pretext` can build on top of this package for Flutter widget rendering while keeping layout math reusable everywhere.

## Why this package exists

`dart_pretext` is the engine layer.

It separates text analysis, segmentation, measuring, and line breaking from framework-specific rendering, so you can reuse the same behavior across Flutter and non-Flutter runtimes.

## Features

- Pure Dart core (no Flutter SDK required)
- Unicode-aware segmentation and grapheme handling
- Configurable whitespace modes (`normal`, `preWrap`)
- Cached text measurement for speed
- Fast line counting without materializing line text
- Optional line materialization with start/end cursors for custom rendering pipelines
- Friendly to adapters (PDF, canvas, terminal, custom engines)

## Installation

Add to your package dependencies:

```yaml
dependencies:
  dart_pretext: ^1.2.0
```

## Quick Start

### 1) Provide a Font adapter

`dart_pretext` only needs one method: segment width measurement.

```dart
import 'package:dart_pretext/dart_pretext.dart';

class MonospaceFont extends Font {
  final double charWidth;
  MonospaceFont(this.charWidth);

  @override
  double measureWidth(String seg) => seg.length * charWidth;
}
```

### 2) Prepare once, layout many times

```dart
import 'package:dart_pretext/dart_pretext.dart';

void main() {
  final font = MonospaceFont(8);

  final prepared = prepare(
    'This is a long paragraph that should wrap predictably.',
    font,
  );

  final summary = layout(prepared, 120, 20);
  print('lines: ${summary.lineCount}, height: ${summary.height}');

  final lines = layoutWithLines(prepared, 120, 20);
  for (final line in lines.lines) {
    print(line.text);
  }
}
```

## API Overview

Main exports from `package:dart_pretext/dart_pretext.dart`:

**Layout**

- `Font`: measurement abstraction — the one method you implement
- `prepare(...)`: analyze text and precompute widths and break opportunities
- `layout(...)`: line count and total height, without building any line strings
- `layoutWithLines(...)`: full line texts plus cursor ranges
- `layoutNextLine(...)`: pull-based iteration, one line at a time, at whatever
  width is free at that position — this is what makes non-rectangular layout
  possible
- `walkLineRanges(...)`: iterate ranges without allocating line strings
- `measureNaturalWidth(...)`: widest line when nothing constrains the text

**Configuration**

- `WhiteSpaceMode`: `normal` collapses whitespace, `preWrap` preserves spaces,
  tabs and hard line breaks
- `EngineProfile` / `setEngineProfile(...)`: line-fit epsilon, tab size, and
  whether mid-word breaks use prefix widths (slower, but captures kerning)
- `setMeasurementCacheBudget(...)` / `clearMeasurementCaches()`: bound or drop
  the per-font measurement cache
- `SegmentBreakKind`, `isProhibitedLineStart`, `isProhibitedLineEnd`: analysis
  metadata and the kinsoku tables

## Behaviour worth knowing

- **Hard breaks.** In `preWrap`, a newline ends the line and a blank line
  between two newlines is preserved. In `normal` it collapses to a space.
- **Soft hyphens.** A line that breaks at `U+00AD` renders a hyphen and is
  charged its width. When the hyphen would not fit, an earlier break is
  preferred; `LayoutLine.endsWithHyphen` tells you which lines got one.
- **Tabs.** A tab advances `EngineProfile.tabSize` space widths. These are
  fixed advances, not absolute tab stops — true stops need the renderer to
  position each run independently.
- **Hanging whitespace.** A trailing space at a break is consumed by the line
  but excluded from its width, so `LayoutLine.width` is what the line draws.
- **Line-break prohibition.** No line begins with a closing bracket, trailing
  punctuation or a small kana, and none ends with an opening bracket.

## Limitations

Each of these is a real gap rather than an edge case, and several decide
whether the engine fits a given job.

### Not implemented

- **No bidirectional reordering.** The Unicode bidirectional algorithm
  (UAX #9) is absent, so break positions in mixed Arabic/Latin/digit runs are
  decided on logical order rather than visual order. Reordering *within* a line
  is left to whatever renders it.
- **No hyphenation dictionary.** Only explicit soft hyphens (`U+00AD`) create
  break opportunities inside a word; there is no automatic hyphenation.
- **No rich text.** `prepare` takes one string measured with one `Font`. There
  is no way to give part of the text a different style.

### Approximations

- **Line breaking is greedy, not optimal.** Lines are filled first-fit. A
  total-fit breaker (Knuth–Plass) would produce more even paragraphs and make
  better use of hyphenation.
- **Segments are measured in isolation and summed**, so a kerning pair spanning
  a segment boundary is measured slightly wide. Sub-pixel for most Latin fonts;
  more significant for scripts with contextual shaping, where a join across a
  boundary is measured as if it were not joined.
- **Segmentation is regex-based, not UAX #14.** The splitter plus the kinsoku
  tables approximate the Unicode line-breaking property table. It is accurate
  for English and common CJK punctuation and drifts elsewhere.
- **Tabs are fixed advances, not tab stops.** A tab advances
  `EngineProfile.tabSize` space widths. Absolute tab stops need the renderer to
  position each run on a line independently, which this API does not express.
- **Kinsoku retreat is bounded** to eight graphemes, so a longer run of
  characters that may not begin a line breaks anyway rather than moving the
  whole run down.

### Behaviour worth knowing

- **A trailing newline does not produce a trailing empty line.** In `preWrap`,
  `"abc\n"` is one line. This is deliberate and consistent between the counting
  and materializing APIs, but it differs from `TextPainter`.
- **The measurement cache is global**, keyed by `Font` and bounded by
  `setMeasurementCacheBudget`. It is shared process-wide, so a `Font` whose
  `==` is unstable will thrash it.
- **`Font.measureWidth` decides everything.** The engine is exactly as accurate
  as the adapter you give it.

## Using with package:pdf

See [example/pdf_example.dart](example/pdf_example.dart) for a complete adapter that maps `package:pdf` font metrics into `dart_pretext`.

## Relationship with flutter_pretext

- `dart_pretext`: core text engine for Dart SDK targets
- `flutter_pretext`: Flutter widget layer that depends on `dart_pretext`

This separation keeps core layout deterministic and reusable in servers, CLI pipelines, and document rendering.

## Credits

Inspired by the original pretext ideas and geometry-first text layout approach by chenglou.
