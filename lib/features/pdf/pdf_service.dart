import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../core/models/models.dart';
import '../math_ocr/latex_math_view.dart';

/// Complete PDF import, page rasterization, text search extraction, and
/// annotated PDF export engine built on permissive Apache-2.0 libraries.
class PdfDocumentService {
  PdfDocumentService._();

  /// Copies an imported PDF into the app's private storage so the original
  /// PDF is preserved untouched while annotations remain editable vector overlays.
  static Future<String> importPdfCopy(String sourcePath, String notebookId) async {
    final docs = await getApplicationDocumentsDirectory();
    final pdfDir = Directory(p.join(docs.path, 'imported_pdfs'));
    if (!pdfDir.existsSync()) {
      await pdfDir.create(recursive: true);
    }
    final destPath = p.join(pdfDir.path, '${notebookId}_original.pdf');
    await File(sourcePath).copy(destPath);
    return destPath;
  }

  /// Counts pages inside a PDF file using structural `/Type /Page` heuristic
  /// (fast & pure Dart) with fallback to 1.
  static Future<int> estimatePageCount(Uint8List pdfBytes) async {
    try {
      final raw = String.fromCharCodes(pdfBytes);
      final matches = RegExp(r'/Type\s*/Page(?![sA-Za-z])').allMatches(raw);
      final count = matches.length;
      if (count > 0) return count;
    } catch (_) {}
    return 1;
  }

  /// Rasterizes a single page of a PDF to PNG bytes using Android native PdfRenderer
  /// via `printing`. Cached by callers for smooth scrolling and zooming.
  static Future<Uint8List?> renderPdfPagePng(
    String pdfPath,
    int pageIndex, {
    double dpi = 144,
  }) async {
    try {
      final file = File(pdfPath);
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      await for (final raster in Printing.raster(bytes, pages: [pageIndex], dpi: dpi)) {
        return await raster.toPng();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Pure-Dart offline PDF text extraction for searching imported PDFs.
  /// Decompresses FlateDecode streams and extracts parenthesized PDF text tokens.
  static String extractSearchableText(Uint8List pdfBytes) {
    final buffer = StringBuffer();
    final raw = String.fromCharCodes(pdfBytes);

    // 1. Direct literal text operators in uncompressed streams
    _extractParenthesizedStrings(raw, buffer);

    // 2. FlateDecode compressed streams
    final streamRegex = RegExp(r'stream\r?\n');
    final endRegex = RegExp(r'\r?\nendstream');
    for (final match in streamRegex.allMatches(raw)) {
      final start = match.end;
      final endMatch = endRegex.firstMatch(raw.substring(start));
      if (endMatch == null) continue;
      final end = start + endMatch.start;
      if (end <= start || end > pdfBytes.length) continue;
      try {
        final slice = pdfBytes.sublist(start, end);
        final decoded = zlib.decode(slice);
        final text = String.fromCharCodes(decoded);
        _extractParenthesizedStrings(text, buffer);
      } catch (_) {
        // Not a zlib stream (e.g., image stream); safely skip.
      }
    }
    return buffer.toString().trim();
  }

  static void _extractParenthesizedStrings(String source, StringBuffer out) {
    final tokenRegex = RegExp(r'\(([^()\\]{2,120})\)\s*Tj|\[([^\]]{2,300})\]\s*TJ');
    for (final m in tokenRegex.allMatches(source)) {
      final literal = m.group(1);
      if (literal != null) {
        out.write(literal);
        out.write(' ');
      } else if (m.group(2) != null) {
        for (final sub in RegExp(r'\(([^()\\]+)\)').allMatches(m.group(2)!)) {
          out.write(sub.group(1));
        }
        out.write(' ');
      }
    }
  }

  /// Generates a complete multi-page PDF containing all pages of [notebook],
  /// including optional rasterized source PDF backgrounds AND crisp vector
  /// handwriting strokes, highlights, shapes, text boxes, equations, and images.
  static Future<Uint8List> exportNotebookToPdfBytes({
    required NotebookModel notebook,
    required List<PageModel> pages,
    Map<int, Uint8List>? rasterizedPdfPages,
  }) async {
    final doc = pw.Document(
      title: notebook.title,
      author: 'Notes by Utsav',
      creator: 'Notes by Utsav (com.utsav.notesbyutsav)',
    );

    for (final page in pages) {
      final pageFormat = PdfPageFormat(page.width, page.height);
      final pdfIdx = page.pdfPageIndex;
      final bgImageBytes =
          (pdfIdx != null && rasterizedPdfPages != null)
              ? rasterizedPdfPages[pdfIdx]
              : null;
      final bgImage =
          bgImageBytes != null ? pw.MemoryImage(bgImageBytes) : null;

      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: pw.EdgeInsets.zero,
          build: (pw.Context ctx) {
            return pw.Stack(
              children: [
                // Background color or original PDF page
                pw.Positioned.fill(
                  child: bgImage != null
                      ? pw.Image(bgImage, fit: pw.BoxFit.contain)
                      : pw.Container(
                          color: PdfColor.fromInt(page.paperColorValue),
                        ),
                ),
                // Paper lines for non-PDF pages
                if (bgImage == null &&
                    (page.paperType == PaperType.ruled ||
                        page.paperType == PaperType.wideRuled ||
                        page.paperType == PaperType.collegeRuled ||
                        page.paperType == PaperType.graph))
                  pw.Positioned.fill(
                    child: pw.CustomPaint(
                      size: PdfPoint(page.width, page.height),
                      painter: (canvas, size) {
                        canvas.setStrokeColor(const PdfColor(0.75, 0.78, 0.84));
                        canvas.setLineWidth(0.6);
                        final step = page.paperType == PaperType.graph
                            ? 24.0
                            : (page.paperType == PaperType.wideRuled ? 40.0 : 32.0);
                        for (double y = 72; y < size.y - 24; y += step) {
                          canvas.drawLine(0, size.y - y, size.x, size.y - y);
                        }
                        if (page.paperType == PaperType.graph) {
                          for (double x = step; x < size.x; x += step) {
                            canvas.drawLine(x, 0, x, size.y);
                          }
                        }
                        canvas.strokePath();
                      },
                    ),
                  ),
                // Vector handwriting strokes & annotations (preserving visibility!)
                pw.Positioned.fill(
                  child: pw.CustomPaint(
                    size: PdfPoint(page.width, page.height),
                    painter: (canvas, size) {
                      for (final stroke in page.strokes) {
                        if (stroke.points.length < 2) continue;
                        final c = PdfColor.fromInt(stroke.colorValue);
                        canvas.setStrokeColor(PdfColor(
                          c.red,
                          c.green,
                          c.blue,
                          stroke.opacity.clamp(0.15, 1.0),
                        ));
                        canvas.setLineWidth(stroke.width);
                        canvas.setLineCap(PdfLineCap.round);
                        canvas.setLineJoin(PdfLineJoin.round);
                        final first = stroke.points.first;
                        canvas.moveTo(first.x, size.y - first.y);
                        for (int i = 1; i < stroke.points.length; i++) {
                          final pt = stroke.points[i];
                          canvas.lineTo(pt.x, size.y - pt.y);
                        }
                        canvas.strokePath();
                      }
                    },
                  ),
                ),
                // Typed text boxes, sticky notes, equations, checklists & images
                for (final el in page.elements)
                  pw.Positioned(
                    left: el.x,
                    top: el.y,
                    child: _buildPdfElement(el),
                  ),
                // Converted & aligned font TextBoxItems (v2.3+ / v3.2+)
                for (final tb in page.textBoxes)
                  pw.Positioned(
                    left: tb.x,
                    top: tb.y,
                    child: pw.Text(
                      tb.text,
                      style: pw.TextStyle(
                        fontSize: tb.fontSize,
                        color: PdfColor.fromInt(tb.color),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }

  static pw.Widget _buildPdfElement(PageElementModel el) {
    if (el.type == PageElementType.image &&
        el.imagePath != null &&
        File(el.imagePath!).existsSync()) {
      final bytes = File(el.imagePath!).readAsBytesSync();
      return pw.SizedBox(
        width: el.width,
        height: el.height,
        child: pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.contain),
      );
    }
    final displayText = el.type == PageElementType.equation
        ? LatexMathView.formatLatexToReadable(el.latex ?? el.text)
        : (el.type == PageElementType.checklist
            ? el.checklistItems
                .map((i) => '${i.checked ? "[x]" : "[ ]"} ${i.text}')
                .join('\n')
            : el.text);
    return pw.Container(
      width: el.width,
      padding: const pw.EdgeInsets.all(6),
      decoration: el.backgroundColorValue != 0
          ? pw.BoxDecoration(
              color: PdfColor.fromInt(el.backgroundColorValue),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            )
          : null,
      child: pw.Text(
        displayText,
        style: pw.TextStyle(
          fontSize: el.fontSize,
          color: PdfColor.fromInt(el.colorValue),
          fontWeight: el.isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontStyle: el.isItalic ? pw.FontStyle.italic : pw.FontStyle.normal,
        ),
      ),
    );
  }

  /// Writes the exported PDF to a file and returns its path.
  static Future<File> saveExportedPdf({
    required NotebookModel notebook,
    required List<PageModel> pages,
    String? customDirectory,
  }) async {
    Map<int, Uint8List>? rasterized;
    if (notebook.isPdfDocument && notebook.sourcePdfPath != null) {
      rasterized = {};
      for (final page in pages) {
        if (page.pdfPageIndex != null) {
          final png =
              await renderPdfPagePng(notebook.sourcePdfPath!, page.pdfPageIndex!);
          if (png != null) rasterized[page.pdfPageIndex!] = png;
        }
      }
    }
    final bytes = await exportNotebookToPdfBytes(
      notebook: notebook,
      pages: pages,
      rasterizedPdfPages: rasterized,
    );
    final dirPath =
        customDirectory ?? (await getTemporaryDirectory()).path;
    final safeName =
        notebook.title.replaceAll(RegExp(r'[^a-zA-Z0-9_\- ]'), '_').trim();
    final outFile = File(p.join(
      dirPath,
      '${safeName.isEmpty ? 'notebook' : safeName}_annotated.pdf',
    ));
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile;
  }
}
