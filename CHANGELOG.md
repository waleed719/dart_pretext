## 1.2.0

Correctness fixes to the layout engine. Several of these change output for
existing callers -- in every case the previous output was wrong.

* **Fixed:** `WhiteSpaceMode.preWrap` silently dropped hard line breaks. A
  newline neither broke the line nor rendered, so `"abc\ndef"` laid out as the
  single line `"abcdef"`. Newlines now break, and a blank line between two of
  them is preserved.
* **Fixed:** a line breaking at a soft hyphen (`U+00AD`) rendered no hyphen, so
  a split word looked like an arbitrary mid-word break. The hyphen now renders
  and its width is charged to the line. When the hyphen would not fit, an
  earlier break is preferred.
* **Fixed:** tabs were dropped entirely -- zero width, no glyph. A tab now
  advances `EngineProfile.tabSize` space widths and renders accordingly.
* **Fixed:** a trailing break character was charged to the line width, so lines
  reported wider than they drew and could exceed the measure. Trailing
  whitespace now hangs.
* **Fixed:** the measurement cache was global, unbounded and unreachable --
  `clearMeasurementCaches` existed but was not exported. It is now bounded
  (see `setMeasurementCacheBudget`) and exported.
* **Added:** line-break prohibition (kinsoku shori). No line begins with a
  closing bracket, trailing punctuation or a small kana, and none ends with an
  opening bracket.
* **Added:** CJK runs are now explicitly breakable rather than breakable by
  accident of matching the word-like pattern.
* **Added:** `setEngineProfile` -- `EngineProfile` was previously impossible to
  configure, leaving every option permanently at its default.
* **Added:** `LayoutLine.endsWithHyphen`, and `==`/`hashCode` on cursors.
* **Removed:** dead configuration that was computed but never read --
  `SegmentMetrics.containsCJK`, `AnalysisProfile.carryCJKAfterClosingQuote` and
  `EngineProfile.preferEarlySoftHyphenBreak`.
* Test suite expanded from 7 tests to 40, including round-trip and
  measure-containment properties over a mixed-script corpus.
* The README gains a **Limitations** section covering what the engine does not
  do (bidi reordering, hyphenation dictionaries, rich text) and where it
  approximates (greedy rather than optimal breaking, kerning lost across
  segment boundaries, regex segmentation rather than UAX #14, fixed tab
  advances, bounded kinsoku retreat).

## 1.1.0

* Extracted and maintained a pure Dart text layout engine in `dart_pretext`.
* Added framework-agnostic `Font` abstraction for custom measurement adapters.
* Added text preparation, line breaking, and line materialization APIs.
* Added examples and tests for Dart SDK usage.
