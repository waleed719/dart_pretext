import 'dart:math';

import 'package:test/test.dart';
import 'package:dart_pretext/dart_pretext.dart';
import 'package:dart_pretext/src/analysis.dart';

/// Ten pixels per UTF-16 code unit. Crude, but deterministic, which is what a
/// layout test wants -- real font metrics would make every expectation a
/// platform-specific magic number.
class MockFont extends Font {
  @override
  double measureWidth(String seg) => seg.length * 10.0;
}

/// A second font that measures differently, to prove the cache keys on font.
class WideMockFont extends Font {
  @override
  double measureWidth(String seg) => seg.length * 20.0;
}

List<String> linesOf(PreparedText prepared, double width) =>
    layoutWithLines(prepared, width, 10).lines.map((l) => l.text).toList();

void main() {
  group('Text analysis and segmentation', () {
    test('splits words and spaces', () {
      final analysis = analyzeText('Hello world! 123', AnalysisProfile());

      expect(analysis.len, 5);
      expect(analysis.texts[0], 'Hello');
      expect(analysis.kinds[0], SegmentBreakKind.text);
      expect(analysis.texts[1], ' ');
      expect(analysis.kinds[1], SegmentBreakKind.space);
      expect(analysis.texts[2], 'world!');
    });

    test('trailing punctuation glues onto the preceding word', () {
      final analysis = analyzeText('Wait, no!', AnalysisProfile());
      expect(analysis.texts[0], 'Wait,');
      expect(analysis.texts[2], 'no!');
    });

    test('an opening bracket glues onto the word it introduces', () {
      final analysis = analyzeText('see (this) now', AnalysisProfile());
      expect(analysis.texts.where((t) => t.trim().isNotEmpty).toList(),
          ['see', '(this)', 'now']);
    });

    test('a trailing opening bracket survives as its own segment', () {
      final analysis = analyzeText('open (', AnalysisProfile());
      expect(analysis.texts.last, '(');
    });

    test('normal mode collapses runs of whitespace', () {
      final analysis = analyzeText('a  \n\t b', AnalysisProfile());
      expect(analysis.normalized, 'a b');
    });
  });

  group('Measurement and layout', () {
    test('prepare measures each segment', () {
      final prepared = prepare('Test string', MockFont());

      expect(prepared.segments.length, 3); // 'Test', ' ', 'string'
      expect(prepared.widths.length, 3);
      expect(prepared.widths[0], 40.0);
      expect(prepared.widths[2], 60.0);
    });

    test('layout counts lines without materializing them', () {
      final prepared =
          prepare('This is a surprisingly long string designed to wrap.',
              MockFont());

      expect(measureNaturalWidth(prepared), greaterThan(0));
      expect(layout(prepared, 100.0, 24.0).lineCount, greaterThan(1));
      expect(layout(prepared, 5000.0, 24.0).lineCount, 1);
      expect(layout(prepared, 100.0, 24.0).height,
          layout(prepared, 100.0, 24.0).lineCount * 24.0);
    });

    test('layoutWithLines maps substrings onto lines', () {
      const text = 'First second third';
      final result = layoutWithLines(prepare(text, MockFont()), 50.0, 24.0);

      expect(result.lineCount, greaterThan(1));
      expect(
        result.lines.map((l) => l.text).join('').replaceAll(' ', ''),
        text.replaceAll(' ', ''),
      );
    });

    test('layoutNextLine adapts to a per-line width', () {
      const text = 'A really long paragraph that wraps';
      final prepared = prepare(text, MockFont());

      final line = layoutNextLine(
          prepared, LayoutCursor(segmentIndex: 0, graphemeIndex: 0), 1000.0);

      expect(line, isNotNull);
      expect(line!.text, text);
    });

    test('a word longer than the measure breaks mid-word', () {
      expect(linesOf(prepare('supercalifragilistic', MockFont()), 50),
          ['super', 'calif', 'ragil', 'istic']);
    });
  });

  group('Hard breaks', () {
    test('preWrap breaks the line at a newline', () {
      final prepared =
          prepare('abc\ndef', MockFont(), whiteSpace: WhiteSpaceMode.preWrap);
      expect(linesOf(prepared, 1000), ['abc', 'def']);
    });

    test('a blank line between two newlines survives', () {
      final prepared =
          prepare('a\n\nb', MockFont(), whiteSpace: WhiteSpaceMode.preWrap);
      expect(linesOf(prepared, 1000), ['a', '', 'b']);
    });

    test('normal mode collapses a newline into a space', () {
      expect(linesOf(prepare('abc\ndef', MockFont()), 1000), ['abc def']);
    });

    test('natural width is the widest line, not the whole string', () {
      final prepared = prepare('ab\ncdef', MockFont(),
          whiteSpace: WhiteSpaceMode.preWrap);
      expect(measureNaturalWidth(prepared), 40.0);
    });
  });

  group('Soft hyphens', () {
    test('a break at a soft hyphen materializes a hyphen', () {
      final lines = linesOf(prepare('extra­ordinary', MockFont()), 60);
      expect(lines.first, 'extra-');
      expect(lines.join('').replaceAll('-', ''), 'extraordinary');
    });

    test('an unused soft hyphen is invisible', () {
      expect(linesOf(prepare('extra­ordinary', MockFont()), 1000),
          ['extraordinary']);
    });

    test('the hyphen is charged to the line width', () {
      final result =
          layoutWithLines(prepare('extra­ordinary', MockFont()), 60, 10);
      expect(result.lines.first.width, 60.0); // 'extra' + '-'
      expect(result.lines.first.endsWithHyphen, isTrue);
    });

    test('a soft hyphen is not used when the hyphen itself would not fit', () {
      // 'extra' is 50 wide; at a measure of 50 the hyphen has nowhere to go.
      final lines = linesOf(prepare('extra­ordinary', MockFont()), 50);
      expect(lines.first, isNot(endsWith('-')));
    });

    test('a soft hyphen at the end of the text is never drawn', () {
      expect(linesOf(prepare('trailing­', MockFont()), 1000),
          ['trailing']);
    });
  });

  group('Tabs', () {
    test('a tab occupies tabSize space advances', () {
      final prepared =
          prepare('a\tb', MockFont(), whiteSpace: WhiteSpaceMode.preWrap);
      expect(prepared.widths, [10.0, 80.0, 10.0]);
    });

    test('a tab renders as the spaces it measures', () {
      final prepared =
          prepare('a\tb', MockFont(), whiteSpace: WhiteSpaceMode.preWrap);
      expect(linesOf(prepared, 1000), ['a${' ' * 8}b']);
    });

    test('tabSize is configurable', () {
      setEngineProfile(const EngineProfile(tabSize: 4));
      addTearDown(() => setEngineProfile(null));

      final prepared =
          prepare('a\tb', MockFont(), whiteSpace: WhiteSpaceMode.preWrap);
      expect(prepared.widths[1], 40.0);
    });
  });

  group('CJK and line-break prohibition', () {
    test('a CJK run wraps between characters', () {
      expect(linesOf(prepare('これは長い文', MockFont()), 30),
          ['これは', '長い文']);
    });

    test('no line begins with a full stop', () {
      final lines = linesOf(prepare('あいう。えお', MockFont()), 30);
      expect(lines.any((l) => l.startsWith('。')), isFalse);
      expect(lines.join(''), 'あいう。えお');
    });

    test('no line ends with an opening bracket', () {
      final lines = linesOf(prepare('あい「うえお」か', MockFont()), 30);
      expect(lines.any((l) => l.endsWith('「')), isFalse);
      expect(lines.join(''), 'あい「うえお」か');
    });
  });

  group('Hanging whitespace', () {
    test('a trailing space is not charged to the line width', () {
      final result =
          layoutWithLines(prepare('the lazy dog cat', MockFont()), 120, 10);
      for (final line in result.lines) {
        expect(line.width, lessThanOrEqualTo(120.0));
      }
    });

    test('a trailing collapsible space is not painted', () {
      final lines = linesOf(prepare('the lazy dog cat', MockFont()), 120);
      expect(lines.first, isNot(endsWith(' ')));
    });
  });

  group('Edge cases', () {
    test('empty text produces no lines', () {
      final prepared = prepare('', MockFont());
      expect(prepared.isEmpty, isTrue);
      expect(layout(prepared, 100, 10).lineCount, 0);
      expect(measureNaturalWidth(prepared), 0);
    });

    test('whitespace-only text produces no lines in normal mode', () {
      expect(layout(prepare('   ', MockFont()), 100, 10).lineCount, 0);
    });

    test('an unbounded measure produces a single line', () {
      expect(
        layout(prepare('a b c d e f g', MockFont()), double.infinity, 10)
            .lineCount,
        1,
      );
    });

    test('a zero measure still terminates', () {
      final prepared = prepare('abc def', MockFont());
      expect(layout(prepared, 0, 10).lineCount, greaterThan(0));
      expect(linesOf(prepared, 0).join('').replaceAll(' ', ''), 'abcdef');
    });

    test('a single character lays out', () {
      expect(linesOf(prepare('x', MockFont()), 100), ['x']);
    });
  });

  group('Properties', () {
    const corpus = [
      'The quick brown fox jumps over the lazy dog while typesetting.',
      'Supercalifragilisticexpialidocious antidisestablishmentarianism.',
      'a b c d e f g h i j k l m n o p q r s t u v w x y z',
      'Wait, no! Really? Yes -- absolutely (and definitively) so.',
      'これは日本語のテキストです。折り返しを確認します。',
      'Mixed これは text with 日本語 interleaved throughout the line.',
    ];

    test('no line exceeds the measure', () {
      final random = Random(20260823);
      for (final text in corpus) {
        final prepared = prepare(text, MockFont());
        for (var i = 0; i < 40; i++) {
          final width = 20.0 + random.nextInt(400);
          for (final line in layoutWithLines(prepared, width, 10).lines) {
            expect(
              line.width,
              lessThanOrEqualTo(width + 0.01),
              reason: 'text "$text" at width $width, line "${line.text}"',
            );
          }
        }
      }
    });

    test('no character is lost or duplicated', () {
      final random = Random(20260824);
      for (final text in corpus) {
        final prepared = prepare(text, MockFont());
        final expected = text.replaceAll(' ', '');
        for (var i = 0; i < 40; i++) {
          final width = 20.0 + random.nextInt(400);
          final joined = layoutWithLines(prepared, width, 10)
              .lines
              .map((l) => l.text)
              .join('')
              .replaceAll(' ', '');
          expect(joined, expected, reason: 'text "$text" at width $width');
        }
      }
    });

    test('a narrower measure never produces fewer lines', () {
      for (final text in corpus) {
        final prepared = prepare(text, MockFont());
        var previous = 0;
        for (var width = 400.0; width >= 30.0; width -= 10.0) {
          final count = layout(prepared, width, 10).lineCount;
          expect(count, greaterThanOrEqualTo(previous),
              reason: 'text "$text" at width $width');
          previous = count;
        }
      }
    });

    test('layoutNextLine agrees with layoutWithLines', () {
      for (final text in corpus) {
        final prepared = prepare(text, MockFont());
        const width = 120.0;

        final bulk =
            layoutWithLines(prepared, width, 10).lines.map((l) => l.text);

        final pulled = <String>[];
        var cursor = LayoutCursor(segmentIndex: 0, graphemeIndex: 0);
        while (cursor.segmentIndex < prepared.widths.length) {
          final line = layoutNextLine(prepared, cursor, width);
          if (line == null) break;
          pulled.add(line.text);
          cursor = line.end;
        }

        expect(pulled, bulk.toList(), reason: 'text "$text"');
      }
    });
  });

  group('Measurement cache', () {
    tearDown(() {
      clearMeasurementCaches();
      setMeasurementCacheBudget(segmentsPerFont: 4096, fonts: 8);
    });

    test('stays within its budget', () {
      setMeasurementCacheBudget(segmentsPerFont: 32);
      final font = MockFont();

      for (var i = 0; i < 500; i++) {
        prepare('word$i filler text here', font);
      }

      expect(debugSegmentCacheSize(font), lessThanOrEqualTo(32));
    });

    test('clears on demand', () {
      final font = MockFont();
      prepare('some text to measure', font);
      expect(debugSegmentCacheSize(font), greaterThan(0));

      clearMeasurementCaches();
      expect(debugSegmentCacheSize(font), 0);
    });

    test('keys on the font, not just the string', () {
      final narrow = MockFont();
      final wide = WideMockFont();

      expect(prepare('hello', narrow).widths.first, 50.0);
      expect(prepare('hello', wide).widths.first, 100.0);
    });

    test('rejects a non-positive budget', () {
      expect(() => setMeasurementCacheBudget(segmentsPerFont: 0),
          throwsArgumentError);
      expect(() => setMeasurementCacheBudget(fonts: -1), throwsArgumentError);
    });
  });
}
