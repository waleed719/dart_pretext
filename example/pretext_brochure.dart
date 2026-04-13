import 'dart:io';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:dart_pretext/dart_pretext.dart';
import 'package:dart_pretext/src/font.dart' as pfont;

// ─────────────────────────────────────────────
//  Simple Rect  (no dart:ui / Flutter needed)
// ─────────────────────────────────────────────

class Rect {
  final double left;
  final double top;
  final double width;
  final double height;

  const Rect.fromLTWH(this.left, this.top, this.width, this.height);

  double get right => left + width;
  double get bottom => top + height;
}

// ─────────────────────────────────────────────
//  Obstacle-aware layout
//
//  layoutNextLine() already exists in dart_pretext
//  and accepts any maxWidth per call.  We compute
//  per-line available width by checking which
//  obstacles overlap [lineTop, lineBottom) and
//  trimming from the left or right accordingly.
// ─────────────────────────────────────────────

class _ObstacleLine {
  final String text;
  final double left; // x offset to render at
  final double top; // y offset to render at
  _ObstacleLine({required this.text, required this.left, required this.top});
}

class _ObstacleLayoutResult {
  final List<_ObstacleLine> lines;
  final double height;
  _ObstacleLayoutResult({required this.lines, required this.height});
}

/// Returns the (leftIndent, rightCut) that obstacles impose on a line
/// whose vertical band is [lineTop, lineBottom).
(double leftIndent, double rightCut) _indentsForLine(
  List<Rect> obstacles,
  double blockWidth,
  double lineTop,
  double lineBottom,
) {
  double leftIndent = 0;
  double rightCut = 0;
  for (final obs in obstacles) {
    if (obs.bottom <= lineTop || obs.top >= lineBottom) continue;
    if (obs.left <= 0) {
      // Left-edge obstacle → push text right
      if (obs.right > leftIndent) leftIndent = obs.right;
    } else if (obs.right >= blockWidth) {
      // Right-edge obstacle → cut text width
      final cut = blockWidth - obs.left;
      if (cut > rightCut) rightCut = cut;
    } else {
      // Floating: push from whichever side it's closer to
      if ((blockWidth - obs.right) < obs.left) {
        final cut = blockWidth - obs.left;
        if (cut > rightCut) rightCut = cut;
      } else {
        if (obs.right > leftIndent) leftIndent = obs.right;
      }
    }
  }
  return (leftIndent, rightCut);
}

_ObstacleLayoutResult layoutWithObstacles(
  PreparedText prepared,
  double blockWidth,
  double lineHeight,
  List<Rect> obstacles,
) {
  final lines = <_ObstacleLine>[];
  LayoutCursor cursor = LayoutCursor(segmentIndex: 0, graphemeIndex: 0);
  double y = 0;

  while (cursor.segmentIndex < prepared.widths.length) {
    final (leftIndent, rightCut) =
        _indentsForLine(obstacles, blockWidth, y, y + lineHeight);

    final available = blockWidth - leftIndent - rightCut;
    if (available <= 0) {
      y += lineHeight;
      continue;
    }

    final line = layoutNextLine(prepared, cursor, available);
    if (line == null) break;

    lines.add(_ObstacleLine(text: line.text, left: leftIndent, top: y));
    cursor = line.end;
    y += lineHeight;
  }

  return _ObstacleLayoutResult(lines: lines, height: y);
}

// ─────────────────────────────────────────────
//  Font Adapter
// ─────────────────────────────────────────────

class PdfFontAdapter extends pfont.Font {
  final pw.Font pwFont;
  final pw.Context context;
  final double fontSize;
  PdfFontAdapter(this.pwFont, this.context, this.fontSize);

  @override
  double measureWidth(String seg) {
    // Helvetica is Latin-1 only. Filter out any codepoint > 0xFF so that
    // Arabic / Urdu / special Unicode chars don't crash stringMetrics.
    // For non-Latin segments we return an estimate (0.6 * fontSize per char)
    // so the layout engine still produces sensible line breaks.
    final latin = seg.runes.every((r) => r <= 0xFF);
    if (!latin) return seg.length * fontSize * 0.6;
    final pdfFont = pwFont.getFont(context);
    final metrics = pdfFont.stringMetrics(seg);
    return metrics.advanceWidth * fontSize;
  }
}

// ─────────────────────────────────────────────
//  Render helper
// ─────────────────────────────────────────────

pw.Widget pretextBlock({
  required String text,
  required pw.Font font,
  required pw.Context context,
  required double width,
  required double fontSize,
  required double lineHeight,
  required List<Rect> obstacles,
  PdfColor textColor = PdfColors.black,
}) {
  final adapter = PdfFontAdapter(font, context, fontSize);
  final prepared = prepare(text, adapter);
  final result = layoutWithObstacles(prepared, width, lineHeight, obstacles);

  return pw.SizedBox(
    width: width,
    height: result.height,
    child: pw.Stack(
      children: [
        for (final line in result.lines)
          pw.Positioned(
            top: line.top,
            left: line.left,
            child: pw.Text(
              line.text,
              style: pw.TextStyle(
                  font: font, fontSize: fontSize, color: textColor),
            ),
          ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────
//  Badge helper
// ─────────────────────────────────────────────

pw.Widget shapeLabel(String label, PdfColor color) => pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: pw.BoxDecoration(
        color: color.shade(0.15),
        border: pw.Border.all(color: color, width: 1),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      ),
      child: pw.Text(label, style: pw.TextStyle(fontSize: 7, color: color)),
    );

// ─────────────────────────────────────────────
//  Main
// ─────────────────────────────────────────────

void main() async {
  final pdf = pw.Document(
    title: 'dart_pretext · Brochure Demo',
    author: 'dart_pretext',
  );

  final regular = pw.Font.helvetica();
  final bold = pw.Font.helveticaBold();
  final oblique = pw.Font.helveticaOblique();

  // ══════════════════════════════════════════
  //  PAGE 1 — Hero + Shape Demos
  // ══════════════════════════════════════════
  pdf.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: pw.EdgeInsets.zero,
    build: (ctx) {
      // Not const — availableWidth is a getter, not a compile-time constant
      final pageW = PdfPageFormat.a4.availableWidth;

      // ── Hero banner ───────────────────────────────────────────────────────
      final heroBanner = pw.Container(
        width: pageW,
        height: 140,
        color: const PdfColor.fromInt(0xFF1A1A2E),
        child: pw.Stack(children: [
          pw.Positioned(
              right: -30,
              top: -30,
              child: pw.Container(
                  width: 160,
                  height: 160,
                  decoration: const pw.BoxDecoration(
                      shape: pw.BoxShape.circle,
                      color: PdfColor.fromInt(0xFF16213E)))),
          pw.Positioned(
              right: 60,
              bottom: -20,
              child: pw.Container(
                  width: 80,
                  height: 80,
                  decoration: const pw.BoxDecoration(
                      shape: pw.BoxShape.circle,
                      color: PdfColor.fromInt(0xFF0F3460)))),
          pw.Positioned(
              left: 32,
              top: 28,
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('dart_pretext',
                        style: pw.TextStyle(
                            font: bold,
                            fontSize: 36,
                            color: PdfColors.white,
                            letterSpacing: 1.5)),
                    pw.SizedBox(height: 6),
                    pw.Text(
                        'Obstacle-Aware Text Layout  ·  Pure Dart  ·  Any Backend',
                        style: pw.TextStyle(
                            font: oblique,
                            fontSize: 13,
                            color: const PdfColor.fromInt(0xFFE94560))),
                  ])),
          pw.Positioned(
              right: 24,
              bottom: 16,
              child: pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: const pw.BoxDecoration(
                      color: PdfColor.fromInt(0xFFE94560),
                      borderRadius:
                          pw.BorderRadius.all(pw.Radius.circular(12))),
                  child: pw.Text('v1.0.0',
                      style: pw.TextStyle(
                          font: bold, fontSize: 10, color: PdfColors.white)))),
        ]),
      );

      // ── Intro — top-right corner obstacle ────────────────────────────────
      const introText =
          'dart_pretext is a pure-Dart text layout engine that mathematically '
          'computes how text flows around arbitrary geometric obstacles. '
          'Unlike Flutter-only solutions, it works in CLI tools, PDF renderers, '
          'game engines, and server-side generators - any environment that can '
          'run Dart. Bring your own font metrics; dart_pretext handles the rest.';

      const introW = 370.0;
      const introLineH = 18.0;
      final introObs = Rect.fromLTWH(introW - 90, 0, 90, 72);

      final introBlock = pw.Container(
        padding: const pw.EdgeInsets.all(16),
        child: pw.Stack(children: [
          pw.Positioned(
              left: introObs.left,
              top: introObs.top,
              child: pw.Container(
                  width: introObs.width,
                  height: introObs.height,
                  color: const PdfColor.fromInt(0xFFE94560).shade(0.18),
                  child: pw.Center(
                      child: pw.Text('obstacle',
                          style: pw.TextStyle(
                              font: oblique,
                              fontSize: 8,
                              color: const PdfColor.fromInt(0xFFE94560)))))),
          pw.Builder(
              builder: (ctx2) => pretextBlock(
                  text: introText,
                  font: regular,
                  context: ctx2,
                  width: introW,
                  fontSize: 11,
                  lineHeight: introLineH,
                  obstacles: [introObs],
                  textColor: const PdfColor.fromInt(0xFF333333))),
        ]),
      );

      // ── Feature cards ─────────────────────────────────────────────────────
      final features = [
        ('Backend', 'Agnostic', 'PDF, CLI, game engines, servers.'),
        ('RTL', 'Support', 'Arabic, Urdu, Hebrew - bidirectional.'),
        ('Shape', 'Obstacles', 'Rects, circles, or any bounding box.'),
        ('Pure', 'Dart', 'Zero native deps. Runs everywhere.'),
      ];

      final cardRow = pw.Row(
          children: features
              .map((f) => pw.Expanded(
                  child: pw.Container(
                      margin: const pw.EdgeInsets.symmetric(horizontal: 4),
                      padding: const pw.EdgeInsets.all(10),
                      decoration: pw.BoxDecoration(
                          border: pw.Border.all(
                              color: const PdfColor.fromInt(0xFF1A1A2E),
                              width: 0.5),
                          borderRadius:
                              const pw.BorderRadius.all(pw.Radius.circular(6))),
                      child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(f.$1,
                                style: pw.TextStyle(
                                    font: bold,
                                    fontSize: 9,
                                    color: const PdfColor.fromInt(0xFFE94560))),
                            pw.Text(f.$2,
                                style: pw.TextStyle(
                                    font: bold,
                                    fontSize: 11,
                                    color: const PdfColor.fromInt(0xFF1A1A2E))),
                            pw.SizedBox(height: 3),
                            pw.Text(f.$3,
                                style: pw.TextStyle(
                                    font: regular,
                                    fontSize: 8,
                                    color: PdfColors.grey700)),
                          ]))))
              .toList());

      // ── Circle obstacle demo ──────────────────────────────────────────────
      const colW = 240.0;
      const colLineH = 16.0;

      const circleText =
          'Imagine flowing body copy around a circular author photo or logo. '
          'dart_pretext computes exact per-line offsets so every line '
          'kisses the curve - no manual tweaking required. '
          'The filled circle here is a live obstacle bounding box.';

      final circleObs = Rect.fromLTWH(colW / 2 - 44, 0, 88, 88);

      final circleDemo = pw.Container(
          padding: const pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFF5F5F5),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8))),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Circle Obstacle',
                          style: pw.TextStyle(
                              font: bold,
                              fontSize: 10,
                              color: const PdfColor.fromInt(0xFF1A1A2E))),
                      shapeLabel('LTR · Centre-Top',
                          const PdfColor.fromInt(0xFF1A1A2E)),
                    ]),
                pw.SizedBox(height: 8),
                pw.Stack(children: [
                  pw.Positioned(
                      left: circleObs.left,
                      top: circleObs.top,
                      child: pw.Container(
                          width: circleObs.width,
                          height: circleObs.height,
                          decoration: pw.BoxDecoration(
                              shape: pw.BoxShape.circle,
                              color: const PdfColor.fromInt(0xFF1A1A2E)
                                  .shade(0.2)),
                          child: pw.Center(
                              child: pw.Text('Logo',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 9,
                                      color: const PdfColor.fromInt(
                                          0xFF1A1A2E)))))),
                  pw.Builder(
                      builder: (ctx2) => pretextBlock(
                          text: circleText,
                          font: regular,
                          context: ctx2,
                          width: colW - 24,
                          fontSize: 10,
                          lineHeight: colLineH,
                          obstacles: [circleObs])),
                ]),
              ]));

      // ── Left-edge obstacle demo ───────────────────────────────────────────
      const leftText =
          'A tall left-edge block - like a decorative sidebar, chapter mark, '
          'or pull-quote bar - forces dart_pretext to indent every overlapping '
          'line by the exact width of the obstacle. '
          'The result is a clean ragged-left margin that hugs the shape naturally.';

      final leftObs = Rect.fromLTWH(0, 10, 55, 80);

      final leftDemo = pw.Container(
          padding: const pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFFFF8F0),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8))),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Left-Edge Obstacle',
                          style: pw.TextStyle(
                              font: bold,
                              fontSize: 10,
                              color: const PdfColor.fromInt(0xFFE94560))),
                      shapeLabel('LTR · Left Indent',
                          const PdfColor.fromInt(0xFFE94560)),
                    ]),
                pw.SizedBox(height: 8),
                pw.Stack(children: [
                  pw.Positioned(
                      left: leftObs.left,
                      top: leftObs.top,
                      child: pw.Container(
                          width: leftObs.width,
                          height: leftObs.height,
                          color: const PdfColor.fromInt(0xFFE94560).shade(0.18),
                          child: pw.Center(
                              child: pw.Text('BAR',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 9,
                                      color: const PdfColor.fromInt(
                                          0xFFE94560)))))),
                  pw.Builder(
                      builder: (ctx2) => pretextBlock(
                          text: leftText,
                          font: regular,
                          context: ctx2,
                          width: colW - 24,
                          fontSize: 10,
                          lineHeight: colLineH,
                          obstacles: [leftObs])),
                ]),
              ]));

      // ── Page 1 assembly ───────────────────────────────────────────────────
      return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            heroBanner,
            pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(24, 14, 24, 0),
                child: introBlock),
            pw.Padding(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                child: cardRow),
            pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 24),
                child: pw.Divider(
                    color: const PdfColor.fromInt(0xFF1A1A2E), thickness: 0.5)),
            pw.Padding(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                child: pw.Text('SHAPE OBSTACLE SHOWCASE',
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 9,
                        letterSpacing: 2,
                        color: PdfColors.grey600))),
            pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 24),
                child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.SizedBox(width: colW + 24, child: circleDemo),
                      pw.SizedBox(width: 16),
                      pw.SizedBox(width: colW + 24, child: leftDemo),
                    ])),
          ]);
    },
  ));

  // ══════════════════════════════════════════
  //  PAGE 2 — RTL + Multi-Obstacle
  // ══════════════════════════════════════════
  pdf.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: pw.EdgeInsets.zero,
    build: (ctx) {
      final pageW = PdfPageFormat.a4.availableWidth;

      // ── Page header ───────────────────────────────────────────────────────
      final pageHeader = pw.Container(
          width: pageW,
          height: 48,
          color: const PdfColor.fromInt(0xFF0F3460),
          padding: const pw.EdgeInsets.symmetric(horizontal: 32),
          child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('dart_pretext',
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 14,
                        color: PdfColors.white,
                        letterSpacing: 1)),
                pw.Text('Right-to-Left & Multi-Obstacle Demonstrations',
                    style: pw.TextStyle(
                        font: oblique, fontSize: 10, color: PdfColors.grey300)),
              ]));

      // ── Arabic ────────────────────────────────────────────────────────────
      const arabicText =
          '\u0647\u0630\u0627 \u0645\u062B\u0627\u0644 \u0639\u0644\u0649 '
          '\u062A\u062E\u0637\u064A\u0637 \u0627\u0644\u0646\u0635 '
          '\u0627\u0644\u0639\u0631\u0628\u064A \u0628\u0627\u0633\u062A\u062E'
          '\u062F\u0627\u0645 \u0645\u062D\u0631\u0643 dart_pretext. '
          '\u064A\u062A\u0639\u0627\u0645\u0644 \u0627\u0644\u0645\u062D\u0631'
          '\u0643 \u0645\u0639 \u0627\u0644\u0646\u0635 \u062B\u0646\u0627\u0626'
          '\u064A \u0627\u0644\u0627\u062A\u062C\u0627\u0647 \u0628\u062F\u0642'
          '\u0629 \u0648\u064A\u0644\u062A\u0641 \u0627\u0644\u0646\u0635 '
          '\u062A\u0644\u0642\u0627\u0626\u064A\u064B\u0627 \u062D\u0648\u0644 '
          '\u0627\u0644\u0639\u0648\u0627\u0626\u0642 \u0627\u0644\u0647\u0646'
          '\u062F\u0633\u064A\u0629 \u0645\u0639 \u0627\u0644\u0645\u062D\u0627'
          '\u0641\u0638\u0629 \u0639\u0644\u0649 \u0627\u062A\u062C\u0627\u0647 '
          '\u0627\u0644\u0642\u0631\u0627\u0621\u0629 \u0645\u0646 \u0627\u0644'
          '\u064A\u0645\u064A\u0646 \u0625\u0644\u0649 \u0627\u0644\u064A\u0633'
          '\u0627\u0631.';

      const rtlW = 270.0;
      const rtlLineH = 22.0;

      // Left-edge circle (appears on the "end" side for RTL readers)
      final arabicObs = Rect.fromLTWH(0, 5, 80, 80);

      final arabicPanel = pw.Container(
          padding: const pw.EdgeInsets.all(14),
          decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFF0F7FF),
              border: pw.Border.all(
                  color: const PdfColor.fromInt(0xFF0F3460), width: 0.8),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8))),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Arabic  \u0639\u0631\u0628\u064A',
                          style: pw.TextStyle(
                              font: bold,
                              fontSize: 11,
                              color: const PdfColor.fromInt(0xFF0F3460))),
                      shapeLabel('RTL · Circle Obstacle',
                          const PdfColor.fromInt(0xFF0F3460)),
                    ]),
                pw.SizedBox(height: 8),
                pw.Stack(children: [
                  pw.Positioned(
                      left: arabicObs.left,
                      top: arabicObs.top,
                      child: pw.Container(
                          width: arabicObs.width,
                          height: arabicObs.height,
                          decoration: pw.BoxDecoration(
                              shape: pw.BoxShape.circle,
                              color: const PdfColor.fromInt(0xFF0F3460)
                                  .shade(0.2)),
                          child: pw.Center(
                              child: pw.Text('O',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 20,
                                      color: const PdfColor.fromInt(
                                          0xFF0F3460)))))),
                  pw.Builder(
                      builder: (ctx2) => pretextBlock(
                          text: arabicText,
                          font: regular,
                          context: ctx2,
                          width: rtlW,
                          fontSize: 13,
                          lineHeight: rtlLineH,
                          obstacles: [arabicObs],
                          textColor: const PdfColor.fromInt(0xFF1A1A2E))),
                ]),
              ]));

      // ── Urdu ──────────────────────────────────────────────────────────────
      const urduText =
          '\u06CC\u06C1 dart_pretext \u0627\u0646\u062C\u0646 \u06A9\u0627 '
          '\u0627\u0631\u062F\u0648 \u0645\u062A\u0646 \u06A9\u0627 \u0645\u0638'
          '\u0627\u06C1\u0631\u06C1 \u06C1\u06D2\u06D4 \u06CC\u06C1 \u062E\u0627'
          '\u0644\u0635 \u0688\u0627\u0631\u0679 \u0644\u0627\u0626\u0628\u0631'
          '\u06CC\u0631\u06CC \u062F\u0627\u0626\u06CC\u06BA \u0633\u06D2 \u0628'
          '\u0627\u0626\u06CC\u06BA \u062A\u062D\u0631\u06CC\u0631 \u06A9\u0648 '
          '\u0645\u06A9\u0645\u0644 \u0633\u06C1\u0627\u0631\u0627 \u062F\u06CC'
          '\u062A\u06CC \u06C1\u06D2\u06D4 \u0645\u062A\u0646 \u062E\u0648\u062F '
          '\u0628\u062E\u0648\u062F \u0631\u06A9\u0627\u0648\u0679\u0648\u06BA '
          '\u06A9\u06D2 \u06AF\u0631\u062F \u0644\u067E\u06CC\u0679\u0627 \u062C'
          '\u0627\u062A\u0627 \u06C1\u06D2 \u0627\u0648\u0631 \u0633\u0637\u0631'
          '\u06CC\u06BA \u062F\u0631\u0633\u062A \u0631\u06C1\u062A\u06CC \u06C1'
          '\u06CC\u06BA\u06D4';

      // Right-edge rectangle (appears on "start" side for RTL readers)
      final urduObs = Rect.fromLTWH(rtlW - 60, 5, 60, 75);

      final urduPanel = pw.Container(
          padding: const pw.EdgeInsets.all(14),
          decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFFFF5F8),
              border: pw.Border.all(
                  color: const PdfColor.fromInt(0xFFE94560), width: 0.8),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8))),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Urdu  \u0627\u0631\u062F\u0648',
                          style: pw.TextStyle(
                              font: bold,
                              fontSize: 11,
                              color: const PdfColor.fromInt(0xFFE94560))),
                      shapeLabel('RTL · Right-Edge Rect',
                          const PdfColor.fromInt(0xFFE94560)),
                    ]),
                pw.SizedBox(height: 8),
                pw.Stack(children: [
                  pw.Positioned(
                      left: urduObs.left,
                      top: urduObs.top,
                      child: pw.Container(
                          width: urduObs.width,
                          height: urduObs.height,
                          color: const PdfColor.fromInt(0xFFE94560).shade(0.18),
                          child: pw.Center(
                              child: pw.Text('\u0627\u0631\u062F\u0648',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 10,
                                      color: const PdfColor.fromInt(
                                          0xFFE94560)))))),
                  pw.Builder(
                      builder: (ctx2) => pretextBlock(
                          text: urduText,
                          font: regular,
                          context: ctx2,
                          width: rtlW,
                          fontSize: 13,
                          lineHeight: rtlLineH,
                          obstacles: [urduObs],
                          textColor: const PdfColor.fromInt(0xFF1A1A2E))),
                ]),
              ]));

      // ── Multi-obstacle column ─────────────────────────────────────────────
      const multiText =
          'This column has three simultaneous obstacles active at once. '
          'A top-left square, a centre-right tall rectangle, and a '
          'bottom-left wide strip all co-exist, each stealing width from the '
          'lines that pass through their vertical range. '
          'dart_pretext negotiates every clearance independently - no Flutter, '
          'no canvas, just arithmetic. Real-world uses include magazine inset '
          'ads, floating callout boxes, e-book figures, and margin notes.';

      const multiW = 195.0;
      const multiLineH = 15.0;

      final obs1 = Rect.fromLTWH(0, 0, 55, 48);
      final obs2 = Rect.fromLTWH(multiW - 50, 58, 50, 85);
      final obs3 = Rect.fromLTWH(0, 165, 85, 28);

      final multiPanel = pw.Container(
          padding: const pw.EdgeInsets.all(14),
          decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFF5FFF5),
              border: pw.Border.all(color: PdfColors.green700, width: 0.8),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8))),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('3 Simultaneous Obstacles',
                          style: pw.TextStyle(
                              font: bold,
                              fontSize: 10,
                              color: PdfColors.green800)),
                      shapeLabel('LTR · Multi-Shape', PdfColors.green700),
                    ]),
                pw.SizedBox(height: 8),
                pw.Stack(children: [
                  pw.Positioned(
                      left: obs1.left,
                      top: obs1.top,
                      child: pw.Container(
                          width: obs1.width,
                          height: obs1.height,
                          color: PdfColors.green200,
                          child: pw.Center(
                              child: pw.Text('1',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 14,
                                      color: PdfColors.green800))))),
                  pw.Positioned(
                      left: obs2.left,
                      top: obs2.top,
                      child: pw.Container(
                          width: obs2.width,
                          height: obs2.height,
                          color: PdfColors.teal200,
                          child: pw.Center(
                              child: pw.Text('2',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 14,
                                      color: PdfColors.teal800))))),
                  pw.Positioned(
                      left: obs3.left,
                      top: obs3.top,
                      child: pw.Container(
                          width: obs3.width,
                          height: obs3.height,
                          color: PdfColors.lightGreen200,
                          child: pw.Center(
                              child: pw.Text('3',
                                  style: pw.TextStyle(
                                      font: bold,
                                      fontSize: 14,
                                      color: PdfColors.lightGreen800))))),
                  pw.Builder(
                      builder: (ctx2) => pretextBlock(
                          text: multiText,
                          font: regular,
                          context: ctx2,
                          width: multiW,
                          fontSize: 9.5,
                          lineHeight: multiLineH,
                          obstacles: [obs1, obs2, obs3],
                          textColor: const PdfColor.fromInt(0xFF222222))),
                ]),
              ]));

      // ── Code snippet ──────────────────────────────────────────────────────
      final codeLines = [
        '// 1. Implement Font for your backend',
        'class MyFont extends pfont.Font {',
        '  double measureWidth(String seg) =>',
        '    myFontLib.measure(seg, fontSize);',
        '}',
        '',
        '// 2. Prepare once, layout many times',
        'final prepared = prepare(text, MyFont());',
        '',
        '// 3. Walk lines with per-line width',
        'LayoutCursor cursor = LayoutCursor(',
        '  segmentIndex: 0, graphemeIndex: 0);',
        'double y = 0;',
        'while (cursor.segmentIndex < prepared.widths.length) {',
        '  final w = computeAvailableWidth(y, obstacles);',
        '  final line = layoutNextLine(prepared, cursor, w);',
        '  if (line == null) break;',
        '  render(line.text, x: indent(y), y: y);',
        '  cursor = line.end;  y += lineHeight;',
        '}',
      ];

      final codeSnippet = pw.Container(
          padding: const pw.EdgeInsets.all(14),
          decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF1A1A2E),
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(8))),
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Obstacle Layout: How It Works',
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 9,
                        color: const PdfColor.fromInt(0xFFE94560),
                        letterSpacing: 1.5)),
                pw.SizedBox(height: 6),
                for (final line in codeLines)
                  pw.Text(line.isEmpty ? ' ' : line,
                      style: pw.TextStyle(
                          font: regular,
                          fontSize: 8,
                          color: line.startsWith('//')
                              ? PdfColors.grey500
                              : PdfColors.white)),
              ]));

      // ── Footer ────────────────────────────────────────────────────────────
      final footer = pw.Container(
          width: pageW,
          height: 36,
          color: const PdfColor.fromInt(0xFF1A1A2E),
          padding: const pw.EdgeInsets.symmetric(horizontal: 32),
          child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('pub.dev/packages/dart_pretext',
                    style: pw.TextStyle(
                        font: regular,
                        fontSize: 9,
                        color: const PdfColor.fromInt(0xFFE94560))),
                pw.Text('github.com/waleed719/dart_pretext',
                    style: pw.TextStyle(
                        font: regular, fontSize: 9, color: PdfColors.grey400)),
                pw.Text('MIT License',
                    style: pw.TextStyle(
                        font: regular, fontSize: 9, color: PdfColors.grey400)),
              ]));

      // ── Page 2 assembly ───────────────────────────────────────────────────
      return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pageHeader,
            pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(24, 16, 24, 0),
                child: pw.Text('RIGHT-TO-LEFT LANGUAGE SUPPORT',
                    style: pw.TextStyle(
                        font: bold,
                        fontSize: 9,
                        letterSpacing: 2,
                        color: PdfColors.grey600))),
            pw.SizedBox(height: 10),
            pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 24),
                child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Column(children: [
                        pw.SizedBox(width: rtlW + 28, child: arabicPanel),
                        pw.SizedBox(height: 12),
                        pw.SizedBox(width: rtlW + 28, child: urduPanel),
                      ]),
                      pw.SizedBox(width: 16),
                      pw.Expanded(
                          child: pw.Column(children: [
                        multiPanel,
                        pw.SizedBox(height: 12),
                        codeSnippet,
                      ])),
                    ])),
            pw.Spacer(),
            footer,
          ]);
    },
  ));

  final file = File('pretext_brochure.pdf');
  await file.writeAsBytes(await pdf.save());
  print('\u2705  Saved \u2192 ${file.path}');
}
