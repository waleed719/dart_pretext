import 'package:pdf/widgets.dart' as pw;

void main() async {
  final pdf = pw.Document();
  // final font = pw.Font.helvetica();

  pdf.addPage(
    pw.Page(
      build: (pw.Context context) {
        // final pdfFont = font.getFont(context);
        // print(pdfFont); // If we print this, we can see what methods it might have, or maybe it has a glyphMetrics method.
        return pw.Text('test');
      },
    ),
  );
  await pdf.save();
}
