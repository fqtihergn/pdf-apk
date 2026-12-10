import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Tek bir kalem cizgisi. Noktalar sayfa genisligine gore normalize edilir
/// (x / sayfaGenisligi, y / sayfaGenisligi), boylece zoom ve ekran boyutundan
/// bagimsiz olarak hep sayfanin ayni yerinde kalir.
class Stroke {
  Stroke({
    required this.color,
    required this.width,
    required this.highlighter,
    List<Offset>? points,
  }) : points = points ?? <Offset>[];

  final int color;
  final double width;
  final bool highlighter;
  final List<Offset> points;

  Map<String, dynamic> toJson() {
    final flat = <double>[];
    for (final p in points) {
      flat.add(double.parse(p.dx.toStringAsFixed(5)));
      flat.add(double.parse(p.dy.toStringAsFixed(5)));
    }
    return {
      'c': color,
      'w': width,
      'h': highlighter ? 1 : 0,
      'p': flat,
    };
  }

  static Stroke fromJson(Map<String, dynamic> j) {
    final flat = (j['p'] as List).map((e) => (e as num).toDouble()).toList();
    final pts = <Offset>[];
    for (var i = 0; i + 1 < flat.length; i += 2) {
      pts.add(Offset(flat[i], flat[i + 1]));
    }
    return Stroke(
      color: (j['c'] as num).toInt(),
      width: (j['w'] as num).toDouble(),
      highlighter: (j['h'] as num?) == 1,
      points: pts,
    );
  }

  /// Verilen nokta bu cizgiye r mesafesinden yakin mi?
  bool hits(Offset q, double r) {
    final rr = r + width / 2;
    if (points.length == 1) return (points.first - q).distance <= rr;
    for (var i = 1; i < points.length; i++) {
      if (_distToSegment(q, points[i - 1], points[i]) <= rr) return true;
    }
    return false;
  }

  static double _distToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    var t = ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2;
    t = math.max(0.0, math.min(1.0, t));
    final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - proj).distance;
  }
}

/// Geri al / ileri al icin bir islem: ya cizgi eklendi ya da silindi.
class InkAction {
  InkAction(this.changes, this.isAdd);
  final Map<int, List<Stroke>> changes;
  final bool isAdd;
}

/// Bir PDF'in tum notlari.
class InkDoc {
  final Map<int, List<Stroke>> pages = {};
  int lastPage = 0;
  final List<InkAction> _undo = [];
  final List<InkAction> _redo = [];

  List<Stroke> page(int i) => pages.putIfAbsent(i, () => <Stroke>[]);

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void addStroke(int p, Stroke s) {
    page(p).add(s);
    _push(InkAction({p: [s]}, true));
  }

  /// Zaten sayfalardan kaldirilmis cizgileri geri alinabilir islem olarak kaydeder.
  void recordRemoval(Map<int, List<Stroke>> removed) {
    final clean = <int, List<Stroke>>{};
    removed.forEach((k, v) {
      if (v.isNotEmpty) clean[k] = List.of(v);
    });
    if (clean.isEmpty) return;
    _push(InkAction(clean, false));
  }

  /// Bir sayfadaki tum cizgileri siler (geri alinabilir).
  void clearPage(int p) {
    final list = page(p);
    if (list.isEmpty) return;
    final removed = List.of(list);
    list.clear();
    _push(InkAction({p: removed}, false));
  }

  void _push(InkAction a) {
    _undo.add(a);
    if (_undo.length > 200) _undo.removeAt(0);
    _redo.clear();
  }

  Set<int> undo() {
    if (_undo.isEmpty) return {};
    final a = _undo.removeLast();
    _apply(a, forward: false);
    _redo.add(a);
    return a.changes.keys.toSet();
  }

  Set<int> redo() {
    if (_redo.isEmpty) return {};
    final a = _redo.removeLast();
    _apply(a, forward: true);
    _undo.add(a);
    return a.changes.keys.toSet();
  }

  void _apply(InkAction a, {required bool forward}) {
    final add = a.isAdd == forward;
    a.changes.forEach((p, strokes) {
      final list = page(p);
      if (add) {
        list.addAll(strokes);
      } else {
        final set = Set<Stroke>.identity()..addAll(strokes);
        list.removeWhere(set.contains);
      }
    });
  }

  Map<String, dynamic> toJson() {
    final pj = <String, dynamic>{};
    pages.forEach((k, v) {
      if (v.isNotEmpty) pj['$k'] = v.map((s) => s.toJson()).toList();
    });
    return {'version': 1, 'lastPage': lastPage, 'pages': pj};
  }

  Future<void> save(File f) async {
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(toJson()));
    await tmp.rename(f.path);
  }

  static Future<InkDoc> load(File f) async {
    final doc = InkDoc();
    try {
      if (!await f.exists()) return doc;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      doc.lastPage = (j['lastPage'] as num?)?.toInt() ?? 0;
      final pj = (j['pages'] as Map<String, dynamic>?) ?? {};
      pj.forEach((k, v) {
        final idx = int.tryParse(k);
        if (idx == null) return;
        doc.pages[idx] = (v as List)
            .map((e) => Stroke.fromJson(e as Map<String, dynamic>))
            .toList();
      });
    } catch (_) {
      // Bozuk dosya: bos baslat.
    }
    return doc;
  }
}

/// Bir cizgiyi cizer. [scale] = sayfanin ekrandaki genisligi.
void paintStroke(Canvas canvas, Stroke s, double scale) {
  if (s.points.isEmpty) return;
  final color = Color(s.color);
  final w = s.width * scale;
  if (s.points.length == 1) {
    final p = s.points.first * scale;
    canvas.drawCircle(
      p,
      w / 2,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
    return;
  }
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = s.highlighter ? StrokeCap.square : StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;
  if (s.highlighter) paint.blendMode = BlendMode.multiply;

  final pts = s.points;
  final path = Path();
  final first = pts.first * scale;
  path.moveTo(first.dx, first.dy);
  for (var i = 1; i < pts.length - 1; i++) {
    final c = pts[i] * scale;
    final n = pts[i + 1] * scale;
    final mid = Offset((c.dx + n.dx) / 2, (c.dy + n.dy) / 2);
    path.quadraticBezierTo(c.dx, c.dy, mid.dx, mid.dy);
  }
  final last = pts.last * scale;
  path.lineTo(last.dx, last.dy);
  canvas.drawPath(path, paint);
}

/// Bir sayfanin kayitli cizgilerini cizer.
class PageInkPainter extends CustomPainter {
  PageInkPainter(this.strokes, this.revision);
  final List<Stroke> strokes;
  final int revision;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    for (final s in strokes) {
      paintStroke(canvas, s, size.width);
    }
  }

  @override
  bool shouldRepaint(PageInkPainter old) =>
      old.revision != revision || !identical(old.strokes, strokes);
}
