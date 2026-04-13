import 'package:test/test.dart';
import 'package:dart_pretext/dart_pretext.dart';
import 'package:dart_pretext/src/analysis.dart';

class MockFont extends Font {
  @override
  double measureWidth(String seg) {
    return seg.length * 10.0;
  }
}

void main() {
  group('Text Analysis & Segmentation', () {
    test('Basic segmentation splits words and spaces', () {
      final profile = AnalysisProfile();
      final analysis = analyzeText("Hello world! 123", profile);

      expect(analysis.len, 5);
      expect(analysis.texts[0], "Hello");
      expect(analysis.kinds[0], SegmentBreakKind.text);
      expect(analysis.texts[1], " ");
      expect(analysis.kinds[1], SegmentBreakKind.space);
      expect(analysis.texts[2], "world!");
      expect(analysis.kinds[2], SegmentBreakKind.text);
    });

    test('Sticky punctuation merges leftward', () {
      final profile = AnalysisProfile();
      final analysis = analyzeText("Wait, no!", profile);

      expect(analysis.texts[0], "Wait,");
      expect(analysis.texts[2], "no!");
    });
  });

  group('Measurement and Layout', () {
    test('prepare measures segment lengths properly', () {
      final font = MockFont();
      final prepared = prepare("Test string", font);

      expect(prepared.segments.length, 3); // "Test", " ", "string"
      expect(prepared.widths.length, 3);
      expect(prepared.widths[0] > 0, true);
    });

    test('layout calculates line breaks accurately without strings', () {
      final font = MockFont();
      const text = "This is a surprisingly long string designed to wrap.";
      final prepared = prepare(text, font);

      final naturalW = measureNaturalWidth(prepared);
      expect(naturalW > 0, true);

      final resultNarrow = layout(prepared, 100.0, 24.0);
      expect(resultNarrow.lineCount > 1, true);

      final resultWide = layout(prepared, 5000.0, 24.0);
      expect(resultWide.lineCount, 1);
    });

    test('layoutWithLines returns correct substrings mapped to lines', () {
      final font = MockFont();
      const text = "First second third";
      final prepared = prepare(text, font);

      final result = layoutWithLines(prepared, 50.0, 24.0);

      expect(result.lineCount, greaterThan(1));

      final combined =
          result.lines.map((l) => l.text).join('').replaceAll(' ', '');
      final originalNoSpace = text.replaceAll(' ', '');

      expect(combined, originalNoSpace);
    });
  });

  group('Dynamic Layout Iterators', () {
    test('layoutNextLine adapts to custom width queries', () {
      final font = MockFont();
      const text = "A really long paragraph that wraps";
      final prepared = prepare(text, font);

      var cursor = LayoutCursor(segmentIndex: 0, graphemeIndex: 0);

      final line1 = layoutNextLine(prepared, cursor, 1000.0);
      expect(line1, isNotNull);
      expect(line1!.text, text);
    });
  });
}
