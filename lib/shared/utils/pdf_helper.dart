import 'dart:io';
import 'dart:typed_data';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

class PdfHelper {
  static Future<void> saveAndOpen(
    Uint8List bytes, {
    required String filename,
  }) async {
    final dir = await getTemporaryDirectory();
    final safeName = _withPdfExtension(filename);
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    await OpenFilex.open(file.path);
  }

  /// Save any designer export (PDF / PNG / SVG) and open it.
  /// Keeps the original extension; defaults to `.pdf` only when missing.
  static Future<void> saveAndOpenBytes(
    Uint8List bytes, {
    required String filename,
  }) async {
    final dir = await getTemporaryDirectory();
    final safeName = _sanitizeFilename(filename);
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    await OpenFilex.open(file.path);
  }

  static String _withPdfExtension(String filename) {
    final trimmed = filename.trim();
    if (trimmed.toLowerCase().endsWith('.pdf')) return trimmed;
    return trimmed.isEmpty ? 'document.pdf' : '$trimmed.pdf';
  }

  static String _sanitizeFilename(String filename) {
    final cleaned = filename
        .trim()
        .replaceAll(RegExp(r'[^\w.-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (cleaned.isEmpty) return 'Solar-Design-export.pdf';
    final lower = cleaned.toLowerCase();
    if (lower.endsWith('.pdf') ||
        lower.endsWith('.png') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg')) {
      return cleaned;
    }
    return '$cleaned.pdf';
  }
}
