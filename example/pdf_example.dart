import 'dart:io';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:dart_pretext/dart_pretext.dart';
import 'package:dart_pretext/src/layout.dart';
import 'package:dart_pretext/src/font.dart' as pfont;

/// A simple font adapter combining pdf font and text styling
class PdfFontAdapter extends pfont.Font {
  final pw.Font pwfont;
  final pw.Context context;
  final double fontSize;

  PdfFontAdapter(this.pwfont, this.context, this.fontSize);

  @override
  double measureWidth(String seg) {
    final pdfFont = pwfont.getFont(context);
    final metrics = pdfFont.stringMetrics(seg);
    return metrics.advanceWidth * fontSize;
  }
}

void main() async {
  final pdf = pw.Document();

  // Load a standard font
  final font = pw.Font.helvetica();

  const text =
      "This is a demonstration of the dart_pretext layout engine mathematically wrapping text natively in a pure Dart environment. We are outputting directly to a PDF file without any dependency on the Flutter SDK or flutter widget tree.";

  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (pw.Context context) {
        // Define a narrow text area constraint
        final adapter = PdfFontAdapter(font, context, 18);
        final prepared = prepare(text, adapter);

        final maxWidth = 250.0;
        final lineHeight = 24.0;

        // Let pretext layout the text
        final result = layoutWithLines(prepared, maxWidth, lineHeight);

        return pw.Center(
          child: pw.Container(
            width: maxWidth,
            height: result.height,
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.blue),
            ),
            child: pw.Stack(
              children: [
                for (int i = 0; i < result.lines.length; i++)
                  pw.Positioned(
                    top: i * lineHeight,
                    left: 0,
                    child: pw.Text(
                      result.lines[i].text,
                      style: pw.TextStyle(
                        font: font,
                        fontSize: 18,
                        color: PdfColors.black,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );

  final file = File('pretext_demo.pdf');
  await file.writeAsBytes(await pdf.save());
  // print("Saved PDF output to ${file.path}");
}
