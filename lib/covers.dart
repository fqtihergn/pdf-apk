import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import 'storage.dart';

/// PDF'in ilk sayfasi (kapak) ve sayfa sayisi.
class CoverInfo {
  const CoverInfo(this.bytes, this.pages);
  final Uint8List? bytes;
  final int pages;
}

final Map<String, Future<CoverInfo>> _covers = <String, Future<CoverInfo>>{};
Future<void> _chain = Future<void>.value();

String _hash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16);
}

/// Kapak resmini bir kez uretir, diske kaydeder (sonraki acilista aninda gelir).
Future<CoverInfo> coverFor(File pdf) {
  int len = 0;
  try {
    len = pdf.lengthSync();
  } catch (_) {}
  final key = '${fileName(pdf.path)}|$len';
  return _covers.putIfAbsent(key, () => _load(pdf, key));
}

Future<CoverInfo> _load(File pdf, String key) async {
  try {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/covers');
    await dir.create(recursive: true);
    final h = _hash(key);
    final img = File('${dir.path}/$h.jpg');
    final meta = File('${dir.path}/$h.n');
    if (await img.exists() && await meta.exists()) {
      return CoverInfo(
          await img.readAsBytes(), int.tryParse(await meta.readAsString()) ?? 0);
    }
    final c = Completer<CoverInfo>();
    _chain = _chain.then((_) async {
      try {
        final doc = await PdfDocument.openFile(pdf.path);
        final n = doc.pagesCount;
        final page = await doc.getPage(1);
        const w = 360.0;
        final r = await page.render(
          width: w,
          height: w * page.height / page.width,
          format: PdfPageImageFormat.jpeg,
          backgroundColor: '#FFFFFF',
          quality: 80,
        );
        await page.close();
        await doc.close();
        final bytes = r?.bytes;
        if (bytes != null) {
          await img.writeAsBytes(bytes);
          await meta.writeAsString('$n');
        }
        c.complete(CoverInfo(bytes, n));
      } catch (_) {
        if (!c.isCompleted) c.complete(const CoverInfo(null, 0));
      }
    });
    return c.future;
  } catch (_) {
    return const CoverInfo(null, 0);
  }
}
