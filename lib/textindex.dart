import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'dart:ui' show Rect;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

/// Sayfadaki bir kelime. [rect] sayfa genisligine gore normalize edilir
/// (x / genislik, y / genislik), donmemis sayfa uzerinde.
class TextWord {
  TextWord(this.text, this.rect, this.line);
  final String text;
  final Rect rect;
  final int line;
}

class PageText {
  PageText(this.aspect, this.words);

  /// Donmemis sayfanin genislik / yukseklik orani.
  final double aspect;
  final List<TextWord> words;
}

class SearchHit {
  SearchHit(this.page, this.first, this.last);
  final int page;
  final int first;
  final int last;
}

/// Turkce harfleri ve buyuk/kucuk farkini yok sayan, uzunlugu koruyan sadelestirme.
String fold(String s) {
  const from = 'İIıiĞğŞşÇçÖöÜü';
  const to = 'iiiigg' 'sscc' 'oouu';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final k = from.indexOf(ch);
    b.write(k >= 0 ? to[k] : ch.toLowerCase());
  }
  return b.toString();
}

/// Arka planda (isolate) tum sayfalarin kelimelerini cikarir.
List<Map<String, dynamic>> _extractAll(Uint8List bytes) {
  final out = <Map<String, dynamic>>[];
  final doc = sf.PdfDocument(inputBytes: bytes);
  try {
    final ex = sf.PdfTextExtractor(doc);
    for (var i = 0; i < doc.pages.count; i++) {
      final size = doc.pages[i].size;
      final texts = <String>[];
      final rects = <double>[];
      final lines = <int>[];
      try {
        final ls = ex.extractTextLines(startPageIndex: i, endPageIndex: i);
        var li = 0;
        for (final line in ls) {
          for (final w in line.wordCollection) {
            if (w.text.trim().isEmpty) continue;
            texts.add(w.text);
            rects.addAll([
              w.bounds.left,
              w.bounds.top,
              w.bounds.width,
              w.bounds.height
            ]);
            lines.add(li);
          }
          li++;
        }
      } catch (_) {}
      out.add({
        'w': size.width,
        'h': size.height,
        't': texts,
        'r': rects,
        'l': lines,
      });
    }
  } finally {
    doc.dispose();
  }
  return out;
}

class TextIndex {
  TextIndex(this.pages);
  final List<PageText?> pages;

  bool get hasText => pages.any((p) => p != null && p.words.isNotEmpty);

  static TextIndex _fromRaw(List raw) {
    final pages = <PageText?>[];
    for (final e in raw) {
      final m = e as Map;
      final w = (m['w'] as num).toDouble();
      final h = (m['h'] as num).toDouble();
      final texts = (m['t'] as List).cast<String>();
      final r = (m['r'] as List).map((x) => (x as num).toDouble()).toList();
      final l = (m['l'] as List).map((x) => (x as num).toInt()).toList();
      final words = <TextWord>[];
      if (w > 0 && h > 0) {
        for (var i = 0; i < texts.length; i++) {
          words.add(TextWord(
            texts[i],
            Rect.fromLTWH(
                r[i * 4] / w, r[i * 4 + 1] / w, r[i * 4 + 2] / w, r[i * 4 + 3] / w),
            l[i],
          ));
        }
      }
      pages.add(PageText(h > 0 ? w / h : 1, words));
    }
    return TextIndex(pages);
  }

  /// PDF'ten yazi dizinini kurar; once diskteki onbellege bakar.
  static Future<TextIndex?> build(File pdf, File cache) async {
    try {
      final len = await pdf.length();
      if (await cache.exists()) {
        final j = jsonDecode(await cache.readAsString()) as Map<String, dynamic>;
        if ((j['len'] as num?)?.toInt() == len && (j['v'] as num?)?.toInt() == 2) {
          return _fromRaw(j['pages'] as List);
        }
      }
      final bytes = await pdf.readAsBytes();
      final raw = await compute(_extractAll, bytes);
      // Hic kelime cikmadiysa (hata ya da taranmis PDF) bos sonucu kalici
      // yapma; bir sonraki acilista tekrar denensin.
      final anyWords = raw.any((m) => (m['t'] as List).isNotEmpty);
      if (anyWords) {
        try {
          await cache.parent.create(recursive: true);
          await cache.writeAsString(jsonEncode({'v': 2, 'len': len, 'pages': raw}));
        } catch (_) {}
      }
      return _fromRaw(raw);
    } catch (_) {
      return null;
    }
  }

  /// [ok] false dondururse o sayfa atlanir.
  List<SearchHit> search(String query, bool Function(int page) ok,
      {int limit = 500}) {
    final q = fold(query.trim());
    if (q.isEmpty) return const [];
    final hits = <SearchHit>[];
    for (var p = 0; p < pages.length && hits.length < limit; p++) {
      final pt = pages[p];
      if (pt == null || pt.words.isEmpty || !ok(p)) continue;
      final starts = <int>[];
      final buf = StringBuffer();
      for (final w in pt.words) {
        starts.add(buf.length);
        buf.write(fold(w.text));
        buf.write(' ');
      }
      final text = buf.toString();
      var from = 0;
      while (hits.length < limit) {
        final i = text.indexOf(q, from);
        if (i < 0) break;
        final end = i + q.length;
        var a = _wordAt(starts, i);
        var b = _wordAt(starts, end - 1);
        if (b < a) b = a;
        hits.add(SearchHit(p, a, b));
        from = end;
      }
    }
    return hits;
  }

  static int _wordAt(List<int> starts, int pos) {
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= pos) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }
}
