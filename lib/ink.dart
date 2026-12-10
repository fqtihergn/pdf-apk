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

  Stroke copyWith(List<Offset> pts) =>
      Stroke(color: color, width: width, highlighter: highlighter, points: pts);

  Map<String, dynamic> toJson() {
    final flat = <double>[];
    for (final p in points) {
      flat.add(double.parse(p.dx.toStringAsFixed(5)));
      flat.add(double.parse(p.dy.toStringAsFixed(5)));
    }
    return {'c': color, 'w': width, 'h': highlighter ? 1 : 0, 'p': flat};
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

  /// Silginin daire icinde kalan kismini keser, kalan parcalari dondurur.
  List<Stroke> cutCircle(Offset q, double r) {
    if (points.length < 2) return const [];
    final rr = r + width / 2;
    final step = math.max(r / 3, 0.0005);
    // Noktalari sik hale getir ki kesim duzgun olsun.
    final dense = <Offset>[points.first];
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final d = (b - a).distance;
      final n = (d / step).floor();
      for (var k = 1; k <= n; k++) {
        final t = k / (n + 1);
        dense.add(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t));
      }
      dense.add(b);
    }
    final pieces = <Stroke>[];
    var cur = <Offset>[];
    for (final p in dense) {
      if ((p - q).distance <= rr) {
        if (cur.length >= 2) pieces.add(copyWith(cur));
        cur = <Offset>[];
      } else {
        cur.add(p);
      }
    }
    if (cur.length >= 2) pieces.add(copyWith(cur));
    return pieces;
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

/// Soru isareti: 0 dogru, 1 yanlis, 2 bos, 3 yildiz.
class Marker {
  Marker(this.pos, this.type);
  Offset pos;
  int type;
}

/// Sayfa i'nin karalama sayfasinin not anahtari.
int scratchKey(int page) => -(page + 1);

/// Geri al / ileri al: degisen sayfalarin onceki ve sonraki hali.
class InkAction {
  InkAction(this.before, this.after);
  final Map<int, List<Stroke>> before;
  final Map<int, List<Stroke>> after;
}

/// Bir PDF'in tum notlari.
class InkDoc {
  final Map<int, List<Stroke>> pages = {};
  final Set<int> bookmarks = {};
  final Map<int, List<Marker>> markers = {};
  final Map<int, int> rotation = {};
  final Set<int> openScratch = {};
  int lastPage = 0;

  List<Marker> marks(int key) => markers.putIfAbsent(key, () => <Marker>[]);

  bool hasScratchInk(int page) =>
      (pages[scratchKey(page)]?.isNotEmpty ?? false) ||
      (markers[scratchKey(page)]?.isNotEmpty ?? false);

  bool hasNotes(int page) =>
      (pages[page]?.isNotEmpty ?? false) ||
      (markers[page]?.isNotEmpty ?? false) ||
      hasScratchInk(page);
  final List<InkAction> _undo = [];
  final List<InkAction> _redo = [];

  List<Stroke> page(int i) => pages.putIfAbsent(i, () => <Stroke>[]);

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Bir sayfanin su anki halini (degistirmeden once) kaydeder.
  void snap(Map<int, List<Stroke>> before, int p) {
    before.putIfAbsent(p, () => List.of(page(p)));
  }

  /// [before] ile kaydedilen sayfalarin yeni halini geri alinabilir yapar.
  void commit(Map<int, List<Stroke>> before) {
    if (before.isEmpty) return;
    final after = <int, List<Stroke>>{};
    before.forEach((p, _) => after[p] = List.of(page(p)));
    _undo.add(InkAction(before, after));
    if (_undo.length > 200) _undo.removeAt(0);
    _redo.clear();
  }

  void addStroke(int p, Stroke s) {
    final before = <int, List<Stroke>>{};
    snap(before, p);
    page(p).add(s);
    commit(before);
  }

  void clearPage(int p) {
    if (page(p).isEmpty) return;
    final before = <int, List<Stroke>>{};
    snap(before, p);
    page(p).clear();
    commit(before);
  }

  /// Verilen cizgileri tum sayfalardan siler. Degisen sayfalari dondurur.
  Set<int> removeStrokes(Set<Stroke> strokes) {
    final before = <int, List<Stroke>>{};
    pages.forEach((p, list) {
      if (list.any(strokes.contains)) {
        snap(before, p);
      }
    });
    for (final p in before.keys) {
      page(p).removeWhere(strokes.contains);
    }
    commit(before);
    return before.keys.toSet();
  }

  /// Silgi. [whole] ise dokunulan cizginin tamami, degilse sadece o kisim
  /// silinir. Degisiklik olduysa true.
  bool eraseAt(int p, Offset q, double r,
      {required bool whole,
      required Map<int, List<Stroke>> before,
      Set<Stroke>? recent}) {
    final list = page(p);
    var changed = false;
    for (var i = list.length - 1; i >= 0; i--) {
      final s = list[i];
      if (!s.hits(q, r)) continue;
      if (!changed) {
        snap(before, p);
        changed = true;
      }
      if (whole) {
        list.removeAt(i);
      } else {
        final pieces = s.cutCircle(q, r);
        list.removeAt(i);
        list.insertAll(i, pieces);
        if (recent != null && recent.contains(s)) recent.addAll(pieces);
      }
    }
    return changed;
  }

  Set<int> undo() {
    if (_undo.isEmpty) return {};
    final a = _undo.removeLast();
    a.before.forEach((p, l) => pages[p] = List.of(l));
    _redo.add(a);
    return a.before.keys.toSet();
  }

  Set<int> redo() {
    if (_redo.isEmpty) return {};
    final a = _redo.removeLast();
    a.after.forEach((p, l) => pages[p] = List.of(l));
    _undo.add(a);
    return a.after.keys.toSet();
  }

  Map<String, dynamic> toJson() {
    final pj = <String, dynamic>{};
    pages.forEach((k, v) {
      if (v.isNotEmpty) pj['$k'] = v.map((s) => s.toJson()).toList();
    });
    return {
      'version': 1,
      'lastPage': lastPage,
      'bookmarks': bookmarks.toList()..sort(),
      'scratch': openScratch.toList(),
      'rot': rotation.map((k, v) => MapEntry('$k', v)),
      'marks': markers.map((k, v) => MapEntry(
          '$k',
          v
              .map((m) => [
                    double.parse(m.pos.dx.toStringAsFixed(4)),
                    double.parse(m.pos.dy.toStringAsFixed(4)),
                    m.type
                  ])
              .toList())),
      'pages': pj,
    };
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
      final bm = (j['bookmarks'] as List?) ?? const [];
      doc.bookmarks.addAll(bm.map((e) => (e as num).toInt()));
      final sc = (j['scratch'] as List?) ?? const [];
      doc.openScratch.addAll(sc.map((e) => (e as num).toInt()));
      final rj = (j['rot'] as Map<String, dynamic>?) ?? {};
      rj.forEach((k, v) {
        final i = int.tryParse(k);
        if (i != null) doc.rotation[i] = (v as num).toInt();
      });
      final mj = (j['marks'] as Map<String, dynamic>?) ?? {};
      mj.forEach((k, v) {
        final i = int.tryParse(k);
        if (i == null) return;
        doc.markers[i] = (v as List).map((e) {
          final l = e as List;
          return Marker(
              Offset((l[0] as num).toDouble(), (l[1] as num).toDouble()),
              (l[2] as num).toInt());
        }).toList();
      });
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
    final dot = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (s.highlighter) dot.blendMode = BlendMode.multiply;
    canvas.drawCircle(p, w / 2, dot);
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
  PageInkPainter(this.strokes, this.revision, {this.exclude});
  final List<Stroke> strokes;
  final int revision;
  final Set<Stroke>? exclude;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final ex = exclude;
    for (final s in strokes) {
      if (ex != null && ex.contains(s)) continue;
      paintStroke(canvas, s, size.width);
    }
  }

  @override
  bool shouldRepaint(PageInkPainter old) =>
      old.revision != revision ||
      !identical(old.strokes, strokes) ||
      !identical(old.exclude, exclude);
}
