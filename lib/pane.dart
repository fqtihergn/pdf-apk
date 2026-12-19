import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfx/pdfx.dart';

import 'ink.dart';
import 'session.dart';
import 'settings.dart';
import 'textindex.dart';
import 'tools.dart';

// ------------------------------------------------------------ sabitler

const penColors = <int>[
  0xFF111111, // siyah
  0xFF1E4FD8, // mavi
  0xFFD32F2F, // kirmizi
  0xFF2E7D32, // yesil
  0xFF7B1FA2, // mor
  0xFFEF6C00, // turuncu
];

const hlColors = <int>[
  0x66FFEB3B, // sari
  0x6676FF03, // yesil
  0x66FF4081, // pembe
  0x6640C4FF, // mavi
];

const penSizes = <double>[1.5, 3.0, 5.0];
const hlSizes = <double>[12.0, 20.0, 30.0];
const eraserSizes = <double>[8.0, 16.0, 32.0];
const sizeNames = <String>['İnce', 'Orta', 'Kalın'];
const readModeNames = <String>['Normal', 'Sepya', 'Karanlık'];

const markIcons = <IconData>[
  Icons.check_circle,
  Icons.cancel,
  Icons.radio_button_unchecked,
  Icons.star,
];
const markColors = <Color>[
  Color(0xFF2E7D32),
  Color(0xFFD32F2F),
  Color(0xFFEF6C00),
  Color(0xFFFFB300),
];
const markNames = <String>['Doğru', 'Yanlış', 'Boş', 'Yıldız'];

const double _gap = 14;
const double maxScale = 6;

/// Sayfa en fazla %25'e kadar kucultulebilir.
const double minScale = 0.25;
const double _palmRadius = 26;
const double _markSize = 0.055; // sayfa genisligine oranla
const double _btnSize = 0.075;

final bool isDesktop =
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

const _sepia = ColorFilter.matrix(<double>[
  0.98, 0, 0, 0, 0, //
  0, 0.93, 0, 0, 0, //
  0, 0, 0.80, 0, 0, //
  0, 0, 0, 1, 0, //
]);
const _invert = ColorFilter.matrix(<double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255, //
  0, 0, -1, 0, 255, //
  0, 0, 0, 1, 0, //
]);

// ------------------------------------------------------------ yardimcilar

class _PageImg {
  _PageImg(this.bytes, this.px);
  final Uint8List bytes;
  final double px;
}

class _Dot {
  _Dot(this.key, this.stroke);
  final int key;
  final Stroke stroke;
}

/// Ekranda bir kutu: ya PDF sayfasi ya da bir sayfanin karalama sayfasi.
class _Item {
  _Item(this.key, this.page, this.scratch, this.rect);
  final int key;
  final int page;
  final bool scratch;
  final Rect rect;
}

/// PDF sayfalarini sirayla (ayni anda tek sayfa) cizer.
class _Renderer {
  _Renderer(this.doc);
  final PdfDocument doc;
  Future<void> _chain = Future<void>.value();
  bool closed = false;

  Future<Uint8List?> render(int idx, double width, {int quality = 88}) {
    final c = Completer<Uint8List?>();
    _chain = _chain.then((_) async {
      if (closed) {
        c.complete(null);
        return;
      }
      try {
        final page = await doc.getPage(idx + 1);
        try {
          final h = width * page.height / page.width;
          final img = await page.render(
            width: width,
            height: h,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: quality,
          );
          c.complete(img?.bytes);
        } finally {
          await page.close();
        }
      } catch (_) {
        if (!c.isCompleted) c.complete(null);
      }
    });
    return c.future;
  }
}

class MarkRef {
  MarkRef(this.page, this.key, this.marker);
  final int page;
  final int key;
  final Marker marker;
}

bool _inPolygon(Offset p, List<Offset> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
      inside = !inside;
    }
  }
  return inside;
}

Rect _bboxOf(Iterable<Stroke> strokes) {
  var l = double.infinity, t = double.infinity;
  var r = -double.infinity, b = -double.infinity;
  for (final s in strokes) {
    final hw = s.width / 2;
    for (final p in s.points) {
      l = math.min(l, p.dx - hw);
      t = math.min(t, p.dy - hw);
      r = math.max(r, p.dx + hw);
      b = math.max(b, p.dy + hw);
    }
  }
  if (l == double.infinity) return Rect.zero;
  return Rect.fromLTRB(l, t, r, b);
}

// ------------------------------------------------------------ panel

class PdfPane extends StatefulWidget {
  const PdfPane({
    super.key,
    required this.file,
    required this.tools,
    required this.onActivate,
    required this.onChanged,
    this.onTouch,
    this.onDoubleTap,
    this.initialPage,
  });

  final File file;
  final ToolState tools;
  final VoidCallback onActivate;
  final VoidCallback onChanged;

  /// Sayfaya her dokunuldugunda (menuleri gizlemek icin).
  final VoidCallback? onTouch;

  /// Sayfaya cift dokunulunca (uc dokunusta cagrilmaz).
  final VoidCallback? onDoubleTap;
  final int? initialPage;

  @override
  State<PdfPane> createState() => PdfPaneState();
}

class PdfPaneState extends State<PdfPane> {
  PdfDocument? _doc;
  _Renderer? _r;
  DocSession? session;
  String? _error;

  List<Size> _base = [];
  List<_Item> _items = [];
  final Map<int, int> _pageItem = {};
  double _layoutW = 0;
  int _layoutCols = 1;
  double _totalH = 0;
  Size _viewport = Size.zero;
  bool _layoutDirty = true;
  int cols = 1;

  final TransformationController _tc = TransformationController();

  final Map<int, _PageImg> _imgs = {};
  final Map<int, double> _queue = {};
  final Map<int, Uint8List> _thumbs = {};
  bool _rendering = false;
  int _wantFirst = 0;
  int _wantLast = -1;
  int _visFirst = 0;
  int _visLast = -1;
  double _dpr = 2;

  // Kaydirma / yakinlastirma sirasinda sadece hizli dusuk cozunurluk cizilir,
  // hareket durunca (kisa bir bekleyisten sonra) keskin surum uretilir.
  Timer? _idleTimer;
  bool _moving = false;
  double _lastScaleSeen = 1;

  int currentPage = 0;
  int? _pendingJump;
  Tool _seenTool = Tool.hand;

  // Dokunma
  final Map<int, Offset> _pointers = {};
  final Set<int> _ignored = {};
  int _activePointers = 0;
  bool _multi = false;
  Stroke? _live;
  int _liveKey = 0;
  bool _snapped = false;
  int _snapKind = 0; // 1 = duz cizgi, 2 = elips
  Offset _holdAnchor = Offset.zero;
  bool _hlWarned = false;
  Timer? _holdTimer;
  final ValueNotifier<int> _liveTick = ValueNotifier<int>(0);

  // Silgi
  Map<int, List<Stroke>>? _eraseBefore;
  Offset? _eraseStart;
  bool _erasing = false;
  bool _tapErased = false;
  bool _erasedMark = false;

  // Dokunus algilama
  int? _tapPointer;
  Offset _tapDownPos = Offset.zero;
  DateTime _tapDownTime = DateTime.now();
  bool _tapMoved = false;
  int _tapCount = 0;
  DateTime _lastTapTime = DateTime.fromMillisecondsSinceEpoch(0);
  Offset _lastTapPos = Offset.zero;
  Timer? _tapTimer;
  final List<_Dot> _pendingDots = [];
  Timer? _dotTimer;

  // Iki parmak
  Offset _startFocal = Offset.zero;
  double _startDist = 1;
  double _startScale = 1;
  Offset _sceneFocal = Offset.zero;

  // Kement / secim
  String _drag = '';
  List<Offset> _lassoPts = [];
  int _lassoKey = 0;
  int? _selKey;
  Set<Stroke> _sel = Set<Stroke>.identity();
  Rect _selBox = Rect.zero;
  Offset _selOff = Offset.zero;
  double _selScale = 1;
  Offset _dragStart = Offset.zero;
  Offset _dragStartOff = Offset.zero;
  double _dragStartScale = 1;

  // Yazi dizini (arama / secim / akilli fosforlu)
  TextIndex? _tidx;
  bool textLoading = true;
  final Map<int, List<Rect>> _wordRects = {};

  // Arama
  String searchQuery = '';
  List<SearchHit> hits = [];
  int hitPos = -1;
  final Map<int, List<int>> _hitsOnPage = {};

  // Metin secimi
  int _tsPage = -1;
  int _tsA = -1;
  int _tsB = -1;

  // Yazi kutusu tasima
  TextBox? _movingText;
  int _movingKey = 0;
  double _lastTextSize = 0.03;

  ToolState get tools => widget.tools;
  InkDoc get ink => session!.ink;
  bool get ready => _doc != null && session != null;
  int get pageCount => _base.length;
  bool get hasSelection => _selKey != null && _sel.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _tc.addListener(_onTransform);
    tools.addListener(_onTools);
    _seenTool = tools.tool;
    _open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5).toDouble();
  }

  @override
  void dispose() {
    tools.removeListener(_onTools);
    session?.removeListener(_onSession);
    _tapTimer?.cancel();
    _holdTimer?.cancel();
    if (session != null) {
      _commitDots(rebuild: false);
      _commitSelection(silent: true);
      ink.lastPage = currentPage;
      session!.release();
    }
    _dotTimer?.cancel();
    _idleTimer?.cancel();
    _tc.removeListener(_onTransform);
    _tc.dispose();
    _liveTick.dispose();
    _r?.closed = true;
    _doc?.close();
    super.dispose();
  }

  void _onTools() {
    if (tools.tool != _seenTool) {
      _commitDots();
      if (_seenTool == Tool.lasso) _commitSelection();
      if (_seenTool == Tool.select) clearTextSel();
      _movingText = null;
      _pointers.clear();
      _multi = false;
      _live = null;
      _eraseBefore = null;
      _lassoPts = [];
      _drag = '';
      _seenTool = tools.tool;
    }
    if (mounted) setState(() {});
  }

  void _onSession() {
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
  }

  // ---------------------------------------------------------------- acma

  Future<void> _open() async {
    try {
      final doc = await PdfDocument.openFile(widget.file.path);
      final sizes = <Size>[];
      for (var i = 1; i <= doc.pagesCount; i++) {
        final p = await doc.getPage(i);
        sizes.add(Size(p.width, p.height));
        await p.close();
      }
      final s = await DocSession.open(widget.file);
      if (!mounted) {
        s.release();
        doc.close();
        return;
      }
      s.addListener(_onSession);
      setState(() {
        _doc = doc;
        _r = _Renderer(doc);
        _base = sizes;
        session = s;
        _layoutDirty = true;
        _pendingJump = (widget.initialPage ?? s.ink.lastPage)
            .clamp(0, math.max(0, sizes.length - 1));
      });
      widget.onChanged();
      _loadText();
    } catch (e) {
      if (mounted) setState(() => _error = 'PDF açılamadı:\n$e');
    }
  }

  Future<void> _loadText() async {
    final nf = session!.notesFile;
    final cache = File('${nf.parent.parent.path}/text/${nf.uri.pathSegments.last}');
    final idx = await TextIndex.build(widget.file, cache);
    if (!mounted) return;
    setState(() {
      _tidx = idx;
      textLoading = false;
      _wordRects.clear();
    });
    widget.onChanged();
  }

  Size _pageSize(int i) {
    final b = _base[i];
    final r = ink.rotation[i] ?? 0;
    return r.isOdd ? Size(b.height, b.width) : b;
  }

  /// Gorunen (dondurulmus) sayfanin en/boy orani.
  double pageAspect(int i) {
    final s = _pageSize(i);
    return s.width / s.height;
  }

  int rotationOf(int i) => ink.rotation[i] ?? 0;

  void _layout(double w) {
    if (!ready) return;
    if (!_layoutDirty && w == _layoutW) return;
    final reposition = _layoutW > 0 && (w != _layoutW || cols != _layoutCols);
    _layoutW = w;
    _layoutCols = cols;
    _layoutDirty = false;
    final c = cols;
    final colW = c == 1 ? w : (w - _gap) / c;
    final items = <_Item>[];
    _pageItem.clear();
    var y = _gap;
    for (var r = 0; r < _base.length; r += c) {
      var rowH = 0.0;
      for (var k = 0; k < c && r + k < _base.length; k++) {
        final i = r + k;
        final s = _pageSize(i);
        final h = colW * s.height / s.width;
        _pageItem[i] = items.length;
        items.add(_Item(i, i, false, Rect.fromLTWH(k * (colW + _gap), y, colW, h)));
        rowH = math.max(rowH, h);
      }
      y += rowH + _gap;
      var sh = 0.0;
      for (var k = 0; k < c && r + k < _base.length; k++) {
        final i = r + k;
        if (!ink.openScratch.contains(i)) continue;
        final h = colW * 1.414;
        items.add(_Item(
            scratchKey(i), i, true, Rect.fromLTWH(k * (colW + _gap), y, colW, h)));
        sh = math.max(sh, h);
      }
      if (sh > 0) y += sh + _gap;
    }
    _items = items;
    _totalH = y;
    if (reposition) _pendingJump ??= currentPage;
  }

  _Item? _itemForKey(int key) {
    for (final it in _items) {
      if (it.key == key) return it;
    }
    return null;
  }

  // ------------------------------------------------------- donusum / gorunum

  double get _scale => _tc.value.storage[0];

  Matrix4 _matrix(double s, Offset t) {
    final vw = _viewport.width, vh = _viewport.height;
    final cw = _layoutW * s, ch = _totalH * s;
    final tx = cw <= vw ? (vw - cw) / 2 : t.dx.clamp(vw - cw, 0.0).toDouble();
    final ty = ch <= vh ? 0.0 : t.dy.clamp(vh - ch, 0.0).toDouble();
    return Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
  }

  /// Sayfa kucukken ortalar, buyukken ekran disina tasmasini engeller.
  void _normalizeView() {
    if (_viewport.isEmpty || _items.isEmpty) return;
    final m = _tc.value.storage;
    final f = _matrix(m[0], Offset(m[12], m[13])).storage;
    if ((f[12] - m[12]).abs() > 0.01 || (f[13] - m[13]).abs() > 0.01) {
      _tc.value = Matrix4.fromList(f);
    }
  }

  void _zoomTo(double ns, Offset focal) {
    ns = ns.clamp(minScale, maxScale).toDouble();
    final scene = _tc.toScene(focal);
    _tc.value = _matrix(ns, focal - scene * ns);
  }

  void zoomBy(double f) => _zoomTo(_scale * f, _viewport.center(Offset.zero));

  /// Mevcut yakinlastirma (1 = sayfa ekran genisligine sigar).
  double get zoom => _scale;

  /// Yakinlastirma degisince haber verir (menudeki gosterge icin).
  Listenable get zoomListenable => _tc;

  void setZoom(double z) => _zoomTo(z, _viewport.center(Offset.zero));

  /// Sayfayi ekran genisligine sigdirir.
  void fitWidth() {
    if (_items.isEmpty) return;
    setZoom(1);
    jumpToPage(currentPage);
  }

  /// Tum sayfayi (boyuna da) ekrana sigdirir; gerekirse kucultur.
  void fitPage() {
    if (_items.isEmpty || _viewport.isEmpty) return;
    final idx = _pageItem[currentPage];
    if (idx == null) return;
    final r = _items[idx].rect;
    final s = (_viewport.height / (r.height + _gap * 2))
        .clamp(minScale, 1.0)
        .toDouble();
    _tc.value = _matrix(s, Offset(0, -(r.top - _gap) * s));
    _onTransform();
  }

  void jumpToPage(int p) {
    if (_items.isEmpty) return;
    p = p.clamp(0, _base.length - 1);
    final idx = _pageItem[p];
    if (idx == null) return;
    final s = _scale;
    final tx = _tc.value.storage[12];
    _tc.value = _matrix(s, Offset(tx, -(_items[idx].rect.top - _gap) * s));
    _onTransform();
  }

  void _onTransform() {
    if (_items.isEmpty || _viewport.isEmpty) return;
    final s = _scale;
    final ty = _tc.value.storage[13];
    final top = -ty / s;
    final bottom = top + _viewport.height / s;
    final center = (top + bottom) / 2;

    // Ogeler yukaridan asagi sirali; gorunur bolgeyi gectikten sonra dur.
    var first = -1, last = -1, cur = currentPage;
    var best = double.infinity;
    for (var i = 0; i < _items.length; i++) {
      final r = _items[i].rect;
      if (r.bottom >= top && r.top <= bottom) {
        if (first < 0) first = i;
        last = i;
      }
      final d = center < r.top
          ? r.top - center
          : (center > r.bottom ? center - r.bottom : 0.0);
      if (d < best) {
        best = d;
        cur = _items[i].page;
      }
      if (r.top > bottom) break;
    }
    if (first < 0) {
      first = 0;
      last = 0;
    }
    final changed = first != _visFirst || last != _visLast || cur != currentPage;
    _visFirst = first;
    _visLast = last;
    if (changed) {
      setState(() => currentPage = cur);
      widget.onChanged();
    }

    // Hareket sirasinda: sadece hizli dusuk cozunurluk. Durunca: keskin.
    _moving = true;
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(milliseconds: 170), () {
      _moving = false;
      if (mounted) _scheduleRender();
    });
    _scheduleRender();
  }

  // --------------------------------------------------------------- render

  double _pagePx(int page) {
    final it = _items[_pageItem[page]!];
    return rotationOf(page).isOdd ? it.rect.height : it.rect.width;
  }

  /// Keskin (hareket durunca) hedef genislik.
  double _needPx(int page) {
    final s = _scale;
    final q = s < 1.6 ? 1.0 : (s < 3.2 ? 2.0 : 3.0);
    return math.min(_pagePx(page) * _dpr * q, 2400);
  }

  /// Kaydirirken kullanilan hizli, dusuk cozunurluklu hedef.
  double _lowPx(int page) {
    return math.min(_pagePx(page) * _dpr * 0.55, 900);
  }

  int _prioLo = 0;
  int _prioHi = -1;

  void _scheduleRender() {
    if (!ready || _items.isEmpty) return;
    var lo = 1 << 30, hi = -1;
    for (var k = _visFirst; k <= _visLast && k < _items.length; k++) {
      lo = math.min(lo, _items[k].page);
      hi = math.max(hi, _items[k].page);
    }
    if (hi < 0) return;
    final n = _base.length;
    _wantFirst = math.max(0, lo - 2);
    _wantLast = math.min(n - 1, hi + 2);
    _prioLo = lo;
    _prioHi = hi;
    // Pencere disina dusen eski istekleri at.
    _queue.removeWhere((k, _) => k < _wantFirst || k > _wantLast);
    for (var p = lo; p <= hi; p++) {
      final need = _moving ? _lowPx(p) : _needPx(p);
      if ((_imgs[p]?.px ?? 0) < need * 0.9) _queue[p] = need;
    }
    // Komsu sayfalar: dusuk cozunurlukle onceden hazirla.
    for (final p in [hi + 1, lo - 1, hi + 2, lo - 2]) {
      if (p >= 0 && p < n && _imgs[p] == null) _queue[p] = _lowPx(p);
    }
    // Uzaktaki sayfalarin resmini bellekten at.
    _imgs.removeWhere((k, _) => k < lo - 3 || k > hi + 3);
    _pump();
  }

  Future<void> _pump() async {
    if (_rendering) return;
    final r = _r;
    if (r == null) return;
    _rendering = true;
    try {
      while (_queue.isNotEmpty && mounted) {
        int p = _queue.keys.first;
        for (final k in _queue.keys) {
          if (k >= _prioLo && k <= _prioHi) {
            p = k;
            break;
          }
        }
        final px = _queue.remove(p)!;
        if (p < _wantFirst || p > _wantLast) continue;
        if ((_imgs[p]?.px ?? 0) >= px * 0.9) continue;
        final bytes = await r.render(p, px, quality: px > 1200 ? 85 : 80);
        if (bytes != null && mounted && p >= _wantFirst && p <= _wantLast) {
          setState(() => _imgs[p] = _PageImg(bytes, px));
        }
      }
    } finally {
      _rendering = false;
    }
  }

  /// Kucuk sayfa resmi (izgara ve kenar cubugu icin).
  Future<Uint8List?> thumb(int i) async {
    final c = _thumbs[i];
    if (c != null) return c;
    final r = _r;
    if (r == null) return null;
    final b = await r.render(i, 220);
    if (b != null) _thumbs[i] = b;
    return b;
  }

  // ----------------------------------------------------------- dokunmalar

  int? _itemAt(Offset scene) {
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].rect.contains(scene)) return i;
    }
    return null;
  }

  Offset _normIn(Offset scene, _Item it) => Offset(
      (scene.dx - it.rect.left) / it.rect.width,
      (scene.dy - it.rect.top) / it.rect.width);

  /// Sag ust kosedeki dugmeye mi dokunuldu?
  bool _onButton(_Item it, Offset n) {
    final b = _btnSize;
    return n.dx > 1 - b * 1.6 && n.dy < b * 1.6;
  }

  void _onDown(PointerDownEvent e) {
    widget.onActivate();
    widget.onTouch?.call();
    if (_items.isEmpty) return;
    _activePointers++;

    if (settings.palmGuard &&
        e.kind == PointerDeviceKind.touch &&
        e.radiusMajor > _palmRadius) {
      _ignored.add(e.pointer);
      return;
    }

    if (_activePointers == 1) {
      _tapPointer = e.pointer;
      _tapDownPos = e.localPosition;
      _tapDownTime = DateTime.now();
      _tapMoved = false;
    } else {
      _tapPointer = null;
      _tapCount = 0;
    }

    if (!tools.drawing || tools.tapOnly) return;
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 1 && !_multi) {
      _beginDraw(e.localPosition);
    } else if (_pointers.length >= 2) {
      _cancelDraw();
      _multi = true;
      _beginTwo();
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer == _tapPointer &&
        (e.localPosition - _tapDownPos).distance > 12) {
      _tapMoved = true;
    }
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_multi) {
      if (_pointers.length >= 2) _updateTwo();
    } else {
      _continueDraw(e.localPosition);
    }
  }

  void _onUp(PointerEvent e) {
    _activePointers = math.max(0, _activePointers - 1);
    if (_ignored.remove(e.pointer)) return;

    final isTap = e.pointer == _tapPointer &&
        !_tapMoved &&
        DateTime.now().difference(_tapDownTime).inMilliseconds < 300 &&
        e is PointerUpEvent;
    if (e.pointer == _tapPointer) _tapPointer = null;

    if (_pointers.containsKey(e.pointer)) {
      _pointers.remove(e.pointer);
      if (_multi) {
        if (_pointers.length >= 2) {
          _beginTwo();
        } else if (_pointers.isEmpty) {
          _multi = false;
        }
      } else {
        _endDraw(isTap: isTap);
      }
    }

    if (isTap && tools.tool == Tool.mark) {
      _placeMark(e.localPosition);
      return;
    }
    if (isTap && tools.tool == Tool.textBox) {
      _tapTextBox(e.localPosition);
      return;
    }
    if (isTap && tools.tool != Tool.lasso && tools.tool != Tool.select) {
      _registerTap(e.localPosition);
    } else if (_tapCount > 0 && _activePointers == 0) {
      _tapCount = 0;
    }
  }

  void _registerTap(Offset pos) {
    // Silgiyle tek dokunusta bir sey silindiyse bu dokunus cift / uc dokunus
    // sayilmaz (yoksa art arda silerken yakinlastirir ya da kalemi degistirir).
    if (tools.tool == Tool.eraser && _tapErased) {
      _tapErased = false;
      _tapCount = 0;
      return;
    }
    final now = DateTime.now();
    if (_tapCount > 0 &&
        now.difference(_lastTapTime).inMilliseconds < 350 &&
        (pos - _lastTapPos).distance < 40) {
      _tapCount++;
    } else {
      _tapCount = 1;
    }
    _lastTapTime = now;
    _lastTapPos = pos;

    if (_tapCount == 2) {
      _discardDots();
      _tapTimer?.cancel();
      _tapTimer = Timer(const Duration(milliseconds: 280), () {
        _tapCount = 0;
        if (mounted) widget.onDoubleTap?.call();
      });
    } else if (_tapCount >= 3) {
      _tapTimer?.cancel();
      _tapCount = 0;
      _discardDots();
      _toggleEraser();
    }
  }

  void _toggleEraser() {
    final t = tools.tool;
    if (t == Tool.pen || t == Tool.highlighter) {
      tools.lastDrawTool = t;
      tools.setTool(Tool.eraser);
      tools.say(settings.eraserWhole
          ? 'Silgi 2 · tek dokunuşta sil'
          : 'Silgi 1 · parça parça');
    } else if (t == Tool.eraser) {
      tools.setTool(tools.lastDrawTool);
      tools.say(tools.lastDrawTool == Tool.highlighter ? 'Fosforlu' : 'Kalem');
    }
  }

  void _beginDraw(Offset pos) {
    final scene = _tc.toScene(pos);
    final t = tools.tool;
    if (t == Tool.eraser) {
      _eraseStart = scene;
      _erasing = false;
      _tapErased = false;
      _erasedMark = false;
      _eraseBefore = {};
      return;
    }
    if (t == Tool.lasso) {
      _beginLasso(scene);
      return;
    }
    if (t == Tool.select) {
      _beginTextSel(scene);
      return;
    }
    final idx = _itemAt(scene);
    if (idx == null) return;
    final it = _items[idx];
    final n = _normIn(scene, it);
    if (_onButton(it, n)) return;
    final hl = t == Tool.highlighter;
    final px = hl
        ? hlSizes[settings.hlSizeIdx]
        : penSizes[settings.pens[tools.penSlot].sizeIdx];
    _live = Stroke(
      color: hl ? settings.hlColor : settings.pens[tools.penSlot].color,
      width: px / _scale / it.rect.width,
      highlighter: hl,
      points: [n],
    );
    _liveKey = it.key;
    _snapped = false;
    _snapKind = 0;
    _holdAnchor = pos;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 550), _trySnap);
    _liveTick.value++;
  }

  void _continueDraw(Offset pos) {
    final scene = _tc.toScene(pos);
    final t = tools.tool;
    if (t == Tool.eraser) {
      if (_eraseBefore == null) return;
      if (!_erasing) {
        final start = _eraseStart;
        if (start != null && (scene - start).distance * _scale < 4) return;
        _erasing = true;
        if (start != null) _eraseAt(start);
      }
      _eraseAt(scene);
      return;
    }
    if (t == Tool.lasso) {
      _moveLasso(scene);
      return;
    }
    if (t == Tool.select) {
      _moveTextSel(scene);
      return;
    }
    final s = _live;
    if (s == null) return;
    final it = _itemForKey(_liveKey);
    if (it == null) return;
    final n = _normIn(scene, it);
    if (_snapped) {
      // Duz cizgiye donustuyse kalemi oynatinca cizginin ucu onu izler.
      if (_snapKind == 1 && s.points.length == 2) {
        s.points[1] = n;
        _liveTick.value++;
      }
      return;
    }
    final minStep = 0.8 / _scale / it.rect.width;
    if ((n - s.points.last).distance >= minStep) {
      s.points.add(n);
      _liveTick.value++;
    }
    // Basili tutma sayaci sadece kalem gercekten oynayinca sifirlanir; kalemin
    // kucuk titremesi sayaci surekli sifirlayip donusumu engelliyordu.
    if ((pos - _holdAnchor).distance > 7) {
      _holdAnchor = pos;
      _holdTimer?.cancel();
      _holdTimer = Timer(const Duration(milliseconds: 550), _trySnap);
    }
  }

  /// Kalemi basili tutunca cizgiyi duz cizgiye / elipse cevirir.
  void _trySnap() {
    final s = _live;
    final it = _itemForKey(_liveKey);
    if (s == null || it == null || _snapped || !mounted) return;
    final pts = s.points;
    if (pts.length < 4) return;
    var len = 0.0;
    for (var i = 1; i < pts.length; i++) {
      len += (pts[i] - pts[i - 1]).distance;
    }
    if (len * it.rect.width * _scale < 25) return;
    final a = pts.first, b = pts.last;
    final chord = (b - a).distance;
    List<Offset>? res;
    var kind = 0;
    if (chord > 0.8 * len) {
      var maxDev = 0.0;
      final d = b - a;
      for (final p in pts) {
        final dev =
            ((p.dx - a.dx) * d.dy - (p.dy - a.dy) * d.dx).abs() / chord;
        maxDev = math.max(maxDev, dev);
      }
      if (maxDev < 0.1 * chord) {
        res = [a, b];
        kind = 1;
      }
    } else if (chord < 0.25 * len) {
      final box = _bboxOf([s.copyWith(pts)]).deflate(s.width / 2);
      final rx = box.width / 2, ry = box.height / 2;
      if (rx > 0 && ry > 0) {
        final c = box.center;
        var err = 0.0;
        for (final p in pts) {
          final dx = (p.dx - c.dx) / rx, dy = (p.dy - c.dy) / ry;
          err += (math.sqrt(dx * dx + dy * dy) - 1).abs();
        }
        err /= pts.length;
        if (err < 0.22) {
          kind = 2;
          res = [
            for (var k = 0; k <= 64; k++)
              Offset(c.dx + rx * math.cos(k / 64 * 2 * math.pi),
                  c.dy + ry * math.sin(k / 64 * 2 * math.pi)),
          ];
        }
      }
    }
    if (res == null) return;
    s.points
      ..clear()
      ..addAll(res);
    _snapped = true;
    _snapKind = kind;
    HapticFeedback.selectionClick();
    _liveTick.value++;
  }

  void _endDraw({bool isTap = false}) {
    _holdTimer?.cancel();
    final t = tools.tool;
    if (t == Tool.eraser) {
      _tapErased = false;
      // Surukleme olmadan tek dokunus: dokunulan yeri sil.
      final tapAt = _eraseStart;
      if (isTap && !_erasing && tapAt != null && _eraseBefore != null) {
        _eraseAt(tapAt);
        _tapErased = _eraseBefore!.isNotEmpty || _erasedMark;
      }
      final before = _eraseBefore;
      _eraseBefore = null;
      _eraseStart = null;
      _erasing = false;
      if (before != null && before.isNotEmpty) {
        ink.commit(before);
        session!.changed();
      }
      return;
    }
    if (t == Tool.lasso) {
      _endLasso();
      return;
    }
    if (t == Tool.select) {
      _endTextSel();
      return;
    }
    final s = _live;
    if (s == null) return;
    _live = null;
    if (isTap) {
      _pendingDots.add(_Dot(_liveKey, s));
      _dotTimer?.cancel();
      _dotTimer = Timer(const Duration(milliseconds: 420), () {
        if (mounted) _commitDots();
      });
      _liveTick.value++;
      return;
    }
    if (t == Tool.highlighter && settings.smartHl && _liveKey >= 0) {
      final snapped = _smartHighlight(s, _liveKey);
      if (snapped != null) {
        ink.addStrokes(_liveKey, snapped);
        tools.recent.addAll(snapped);
        session!.changed();
        _liveTick.value++;
        return;
      }
      // Neden kelimeye oturmadigini bir kez soyle (bos alana cizmekten ayir).
      if (!_hlWarned) {
        String? why;
        if (textLoading) {
          why = 'Akıllı fosforlu: yazı hazırlanıyor, birkaç saniye bekle';
        } else if (!hasTextIndex) {
          why = 'Akıllı fosforlu: bu PDF\'de seçilebilir yazı yok (taranmış olabilir)';
        } else if (_pageText(_liveKey) == null) {
          why = 'Akıllı fosforlu: bu sayfanın yazısı okunamadı';
        }
        if (why != null) {
          _hlWarned = true;
          tools.say(why);
        }
      }
    }
    ink.addStroke(_liveKey, s);
    tools.recent.add(s);
    session!.changed();
    _liveTick.value++;
  }

  void _commitDots({bool rebuild = true}) {
    _dotTimer?.cancel();
    if (_pendingDots.isEmpty || session == null) return;
    final dots = List.of(_pendingDots);
    _pendingDots.clear();
    for (final d in dots) {
      ink.addStroke(d.key, d.stroke);
      tools.recent.add(d.stroke);
    }
    if (rebuild && mounted) {
      session!.changed();
      _liveTick.value++;
    } else {
      session!.rev++;
    }
  }

  void _discardDots() {
    _dotTimer?.cancel();
    if (_pendingDots.isEmpty) return;
    _pendingDots.clear();
    _liveTick.value++;
  }

  void _cancelDraw() {
    _holdTimer?.cancel();
    if (_live != null) {
      _live = null;
      _liveTick.value++;
    }
    if (_eraseBefore != null) _endDraw();
    if (_drag == 'lasso') {
      _lassoPts = [];
      _drag = '';
      _liveTick.value++;
    }
    if (_drag == 'text') {
      _drag = '';
    }
  }

  void _eraseAt(Offset scene) {
    final idx = _itemAt(scene);
    final before = _eraseBefore;
    if (idx == null || before == null) return;
    final it = _items[idx];
    final n = _normIn(scene, it);
    // "Tek dokunusta sil" modunda biraz daha genis dokunma payi.
    final px = eraserSizes[settings.eraserSizeIdx] / 2 +
        (settings.eraserWhole ? 6.0 : 0.0);
    final r = px / _scale / it.rect.width;
    var changed = ink.eraseAt(it.key, n, r,
        whole: settings.eraserWhole, before: before, recent: tools.recent);
    // Soru isaretleri (dogru / yanlis / bos / yildiz) de silgiyle kalkar.
    final marks = ink.markers[it.key];
    if (marks != null && marks.isNotEmpty) {
      final hit = _markSize * 0.6 + r;
      final gone = marks.where((m) => (m.pos - n).distance < hit).toList();
      for (final m in gone) {
        ink.removeMarker(it.key, m);
        changed = true;
        _erasedMark = true;
      }
    }
    if (changed) setState(() => session!.rev++);
  }

  void _beginTwo() {
    final pts = _pointers.values.toList();
    final a = pts[0], b = pts[1];
    _startFocal = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    _startDist = (a - b).distance;
    _startScale = _scale;
    _sceneFocal = _tc.toScene(_startFocal);
  }

  void _updateTwo() {
    final pts = _pointers.values.toList();
    final a = pts[0], b = pts[1];
    final focal = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    final dist = (a - b).distance;
    var ns = _startDist < 1 ? _startScale : _startScale * dist / _startDist;
    ns = ns.clamp(minScale, maxScale).toDouble();
    _tc.value = _matrix(ns, focal - _sceneFocal * ns);
  }

  void _onSignal(PointerSignalEvent e) {
    if (!isDesktop || e is! PointerScrollEvent || _items.isEmpty) return;
    final s = _scale;
    final m = _tc.value.storage;
    if (HardwareKeyboard.instance.isControlPressed) {
      _zoomTo(s * math.exp(-e.scrollDelta.dy / 300), e.localPosition);
    } else {
      _tc.value = _matrix(s, Offset(m[12], m[13]) - e.scrollDelta);
    }
  }

  // ---------------------------------------------------------------- kement

  Rect get _selRect => Rect.fromLTWH(
      _selBox.left + _selOff.dx,
      _selBox.top + _selOff.dy,
      _selBox.width * _selScale,
      _selBox.height * _selScale);

  Stroke _transformed(Stroke s) {
    final o = _selBox.topLeft;
    return Stroke(
      color: s.color,
      width: s.width * _selScale,
      highlighter: s.highlighter,
      points: [for (final p in s.points) o + (p - o) * _selScale + _selOff],
    );
  }

  void _beginLasso(Offset scene) {
    if (hasSelection) {
      final it = _itemForKey(_selKey!);
      if (it != null) {
        final n = _normIn(scene, it);
        final r = _selRect;
        final h = 22 / (_scale * it.rect.width);
        if ((n - r.bottomRight).distance < h * 1.4) {
          _drag = 'scale';
          _dragStart = n;
          _dragStartScale = _selScale;
          return;
        }
        if (r.inflate(h * 0.5).contains(n)) {
          _drag = 'move';
          _dragStart = n;
          _dragStartOff = _selOff;
          return;
        }
      }
      _commitSelection();
    }
    final idx = _itemAt(scene);
    if (idx == null) return;
    _drag = 'lasso';
    _lassoKey = _items[idx].key;
    _lassoPts = [_normIn(scene, _items[idx])];
    _liveTick.value++;
  }

  void _moveLasso(Offset scene) {
    if (_drag == 'lasso') {
      final it = _itemForKey(_lassoKey);
      if (it == null) return;
      _lassoPts.add(_normIn(scene, it));
      _liveTick.value++;
    } else if (_drag == 'move' || _drag == 'scale') {
      final it = _itemForKey(_selKey ?? 0);
      if (it == null) return;
      final n = _normIn(scene, it);
      if (_drag == 'move') {
        _selOff = _dragStartOff + (n - _dragStart);
      } else {
        final o = _selBox.topLeft + _selOff;
        final d0 = (_dragStart - o).distance;
        final d = (n - o).distance;
        if (d0 > 0) {
          _selScale = (_dragStartScale * d / d0).clamp(0.2, 5.0).toDouble();
        }
      }
      _liveTick.value++;
    }
  }

  void _endLasso() {
    if (_drag == 'lasso' && _lassoPts.length > 2) {
      final poly = _lassoPts;
      final found = Set<Stroke>.identity();
      for (final s in ink.page(_lassoKey)) {
        if (s.points.isEmpty) continue;
        var inside = 0;
        for (final p in s.points) {
          if (_inPolygon(p, poly)) inside++;
        }
        if (inside >= s.points.length * 0.6) found.add(s);
      }
      if (found.isNotEmpty) {
        _selKey = _lassoKey;
        _sel = found;
        _selBox = _bboxOf(found);
        _selOff = Offset.zero;
        _selScale = 1;
      }
      setState(() {});
      widget.onChanged();
    }
    _lassoPts = [];
    _drag = '';
    _liveTick.value++;
  }

  /// Tasima/boyutlandirmayi notlara yazar. [keep] ise secim surer.
  void _commitSelection({bool silent = false, bool keep = false}) {
    if (!hasSelection) {
      _clearSel();
      return;
    }
    if (_selOff != Offset.zero || _selScale != 1) {
      final key = _selKey!;
      final list = ink.page(key);
      final before = <int, List<Stroke>>{};
      ink.snap(before, key);
      final repl = Set<Stroke>.identity();
      for (var i = 0; i < list.length; i++) {
        if (_sel.contains(list[i])) {
          final t = _transformed(list[i]);
          if (tools.recent.contains(list[i])) tools.recent.add(t);
          list[i] = t;
          repl.add(t);
        }
      }
      ink.commit(before);
      if (keep) {
        _sel = repl;
        _selBox = _bboxOf(repl);
        _selOff = Offset.zero;
        _selScale = 1;
      }
      if (silent) {
        session!.rev++;
      } else {
        session!.changed();
      }
    }
    if (!keep) _clearSel();
    if (!silent && mounted) {
      setState(() {});
      widget.onChanged();
    }
  }

  void _clearSel() {
    _selKey = null;
    _sel = Set<Stroke>.identity();
    _selOff = Offset.zero;
    _selScale = 1;
    _liveTick.value++;
  }

  void commitSelection() => _commitSelection();

  void copySelection() {
    if (!hasSelection) return;
    _commitSelection(keep: true);
    final key = _selKey!;
    final before = <int, List<Stroke>>{};
    ink.snap(before, key);
    const d = Offset(0.03, 0.03);
    final copies = Set<Stroke>.identity();
    for (final s in _sel) {
      final c = s.copyWith([for (final p in s.points) p + d]);
      copies.add(c);
      ink.page(key).add(c);
    }
    ink.commit(before);
    _sel = copies;
    _selBox = _bboxOf(copies);
    session!.changed();
    tools.say('Kopyalandı');
  }

  void deleteSelection() {
    if (!hasSelection) return;
    final key = _selKey!;
    final before = <int, List<Stroke>>{};
    ink.snap(before, key);
    final gone = _sel;
    ink.page(key).removeWhere(gone.contains);
    ink.commit(before);
    _clearSel();
    session!.changed();
    widget.onChanged();
  }

  // --------------------------------------------------------------- isaretler

  void _placeMark(Offset pos) {
    final scene = _tc.toScene(pos);
    final idx = _itemAt(scene);
    if (idx == null) return;
    final it = _items[idx];
    final n = _normIn(scene, it);
    if (_onButton(it, n)) return;
    final list = ink.marks(it.key);
    for (var i = 0; i < list.length; i++) {
      if ((list[i].pos - n).distance < _markSize * 0.7) {
        ink.removeMarker(it.key, list[i]);
        session!.changed();
        return;
      }
    }
    ink.addMarker(it.key, Marker(n, tools.markType));
    session!.changed();
  }

  List<MarkRef> markerList() {
    final out = <MarkRef>[];
    ink.markers.forEach((key, list) {
      final page = key >= 0 ? key : -key - 1;
      for (final m in list) {
        out.add(MarkRef(page, key, m));
      }
    });
    out.sort((a, b) {
      final c = a.page.compareTo(b.page);
      if (c != 0) return c;
      if (a.key != b.key) return b.key.compareTo(a.key);
      return a.marker.pos.dy.compareTo(b.marker.pos.dy);
    });
    return out;
  }

  void goToMarker(MarkRef m) {
    if (m.key < 0 && !ink.openScratch.contains(m.page)) {
      toggleScratch(m.page);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final it = _itemForKey(m.key);
      if (it == null || !mounted) return;
      final s = _scale;
      final y = it.rect.top + m.marker.pos.dy * it.rect.width;
      final tx = _tc.value.storage[12];
      _tc.value = _matrix(s, Offset(tx, -(y * s - _viewport.height / 3)));
      _onTransform();
    });
    setState(() {});
  }

  // ------------------------------------------------------------- islemler

  void undo() {
    _commitDots();
    _commitSelection();
    if (ink.undo().isNotEmpty) session!.changed();
  }

  void redo() {
    _commitDots();
    _commitSelection();
    if (ink.redo().isNotEmpty) session!.changed();
  }

  void deleteRecent() {
    _commitDots();
    _commitSelection();
    if (tools.recent.isEmpty) {
      tools.say('Silinecek yazı yok');
      return;
    }
    ink.removeStrokes(Set<Stroke>.identity()..addAll(tools.recent));
    tools.recent.clear();
    session!.changed();
    tools.say('Son yazdıkların silindi');
  }

  bool clearPage(int p) {
    _commitDots();
    _commitSelection();
    if (ink.page(p).isEmpty) return false;
    ink.clearPage(p);
    session!.changed();
    return true;
  }

  void toggleBookmark() {
    final p = currentPage;
    if (!ink.bookmarks.remove(p)) ink.bookmarks.add(p);
    session!.changed();
    tools.say(ink.bookmarks.contains(p) ? 'Yer imi eklendi' : 'Yer imi kaldırıldı');
  }

  void toggleScratch(int p) {
    if (!ink.openScratch.remove(p)) ink.openScratch.add(p);
    _layoutDirty = true;
    session!.changed();
  }

  void rotatePage(int p) {
    _commitDots();
    _commitSelection();
    clearTextSel();
    // Yazilar, isaretler ve yazi kutulari sayfayla birlikte donsun.
    final map = ink.rotateContent(p, pageAspect(p));
    map.forEach((o, n) {
      if (tools.recent.contains(o)) tools.recent.add(n);
    });
    _wordRects.remove(p);
    ink.rotation[p] = (rotationOf(p) + 1) % 4;
    _layoutDirty = true;
    _pendingJump = p;
    session!.changed();
  }

  void setCols(int c) {
    if (c == cols) return;
    setState(() {
      cols = c;
      _layoutDirty = true;
    });
  }

  // ------------------------------------------------------------ yazi dizini

  bool get hasTextIndex => _tidx != null && _tidx!.hasText;

  PageText? _pageText(int page) {
    final t = _tidx;
    if (t == null || page < 0 || page >= t.pages.length || page >= _base.length) {
      return null;
    }
    final pt = t.pages[page];
    if (pt == null || pt.words.isEmpty) return null;
    final ba = _base[page].width / _base[page].height;
    if ((pt.aspect - ba).abs() > 0.03 * ba) return null;
    return pt;
  }

  /// Sayfadaki kelimelerin, gorunen (donmus) sayfaya gore normalize kutulari.
  List<Rect> _rects(int page) {
    return _wordRects.putIfAbsent(page, () {
      final pt = _pageText(page);
      if (pt == null) return const <Rect>[];
      final turns = rotationOf(page);
      return [for (final w in pt.words) rotateRectNorm(w.rect, pt.aspect, turns)];
    });
  }

  int _nearestWord(int page, Offset n, {double? maxDist}) {
    final rs = _rects(page);
    var best = -1;
    var bd = double.infinity;
    for (var i = 0; i < rs.length; i++) {
      final r = rs[i];
      final dx = n.dx < r.left ? r.left - n.dx : (n.dx > r.right ? n.dx - r.right : 0.0);
      final dy = n.dy < r.top ? r.top - n.dy : (n.dy > r.bottom ? n.dy - r.bottom : 0.0);
      final d = math.sqrt(dx * dx + dy * dy);
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    if (maxDist != null && bd > maxDist) return -1;
    return best;
  }

  void _scrollToY(double y) {
    final s = _scale;
    final tx = _tc.value.storage[12];
    _tc.value = _matrix(s, Offset(tx, -(y * s - _viewport.height / 3)));
    _onTransform();
  }

  // ------------------------------------------------------------------ arama

  void runSearch(String q) {
    searchQuery = q;
    hits = [];
    hitPos = -1;
    _hitsOnPage.clear();
    final t = _tidx;
    if (t != null && q.trim().isNotEmpty) {
      hits = t.search(q, (p) => _pageText(p) != null);
      for (var i = 0; i < hits.length; i++) {
        _hitsOnPage.putIfAbsent(hits[i].page, () => []).add(i);
      }
      if (hits.isNotEmpty) {
        hitPos = 0;
        _goToHit();
      }
    }
    setState(() {});
    widget.onChanged();
  }

  void stepHit(int d) {
    if (hits.isEmpty) return;
    hitPos = (hitPos + d) % hits.length;
    if (hitPos < 0) hitPos += hits.length;
    _goToHit();
    setState(() {});
    widget.onChanged();
  }

  void _goToHit() {
    if (hitPos < 0 || hitPos >= hits.length) return;
    final h = hits[hitPos];
    final idx = _pageItem[h.page];
    if (idx == null) return;
    final rs = _rects(h.page);
    if (h.first >= rs.length) return;
    final it = _items[idx];
    _scrollToY(it.rect.top + rs[h.first].top * it.rect.width);
  }

  void clearSearch() {
    searchQuery = '';
    hits = [];
    hitPos = -1;
    _hitsOnPage.clear();
    if (mounted) setState(() {});
    widget.onChanged();
  }

  // ----------------------------------------------------------- metin secimi

  bool get hasTextSel => _tsPage >= 0 && _tsA >= 0 && _tsB >= 0;

  List<int> get _tsRange {
    final a = math.min(_tsA, _tsB), b = math.max(_tsA, _tsB);
    return [for (var i = a; i <= b; i++) i];
  }

  List<Rect> _tsRects() {
    if (!hasTextSel) return const [];
    final rs = _rects(_tsPage);
    return [
      for (final i in _tsRange)
        if (i < rs.length) rs[i]
    ];
  }

  void clearTextSel() {
    final had = hasTextSel;
    _tsPage = -1;
    _tsA = -1;
    _tsB = -1;
    _liveTick.value++;
    if (had && mounted) widget.onChanged();
  }

  void _beginTextSel(Offset scene) {
    final wasSel = hasTextSel;
    _tsPage = -1;
    _tsA = -1;
    _tsB = -1;
    final idx = _itemAt(scene);
    if (idx == null) {
      _liveTick.value++;
      if (wasSel) widget.onChanged();
      return;
    }
    final it = _items[idx];
    if (it.scratch) return;
    if (textLoading) {
      tools.say('Metin hazırlanıyor…');
      return;
    }
    if (_rects(it.page).isEmpty) {
      tools.say('Bu sayfada seçilebilir yazı yok');
      return;
    }
    final n = _normIn(scene, it);
    final w = _nearestWord(it.page, n, maxDist: 0.06);
    if (w < 0) {
      _liveTick.value++;
      if (wasSel) widget.onChanged();
      return;
    }
    _tsPage = it.page;
    _tsA = w;
    _tsB = w;
    _drag = 'text';
    _liveTick.value++;
  }

  void _moveTextSel(Offset scene) {
    if (_drag != 'text' || _tsPage < 0) return;
    final it = _itemForKey(_tsPage);
    if (it == null) return;
    final b = _nearestWord(_tsPage, _normIn(scene, it));
    if (b >= 0 && b != _tsB) {
      _tsB = b;
      _liveTick.value++;
    }
  }

  void _endTextSel() {
    _drag = '';
    _liveTick.value++;
    widget.onChanged();
  }

  String textSelString() {
    final pt = _pageText(_tsPage);
    if (pt == null) return '';
    final b = StringBuffer();
    var lastLine = -1;
    for (final i in _tsRange) {
      if (i >= pt.words.length) continue;
      final w = pt.words[i];
      if (lastLine >= 0) b.write(w.line != lastLine ? '\n' : ' ');
      b.write(w.text);
      lastLine = w.line;
    }
    return b.toString();
  }

  Future<void> copyTextSel() async {
    final t = textSelString();
    if (t.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: t));
    tools.say('Kopyalandı');
  }

  void highlightTextSel() {
    if (!hasTextSel) return;
    final page = _tsPage;
    final strokes = _bandStrokes(_tsRange, page, settings.hlColor);
    if (strokes.isEmpty) return;
    ink.addStrokes(page, strokes);
    tools.recent.addAll(strokes);
    clearTextSel();
    session!.changed();
    tools.say('Vurgulandı');
  }

  // --------------------------------------------------------- akilli fosforlu

  /// Verilen kelimeleri satir satir tek bir fosforlu seride toplar.
  List<Stroke> _bandStrokes(List<int> words, int page, int color) {
    final pt = _pageText(page);
    final rs = _rects(page);
    if (pt == null || rs.isEmpty) return const [];
    final vertical = rotationOf(page).isOdd;
    final byLine = <int, List<int>>{};
    for (final i in words) {
      if (i < 0 || i >= rs.length) continue;
      byLine.putIfAbsent(pt.words[i].line, () => []).add(i);
    }
    final out = <Stroke>[];
    for (final e in byLine.entries) {
      var l = double.infinity, r = -double.infinity;
      var t = double.infinity, b = -double.infinity;
      for (final i in e.value) {
        final q = rs[i];
        l = math.min(l, q.left);
        r = math.max(r, q.right);
        t = math.min(t, q.top);
        b = math.max(b, q.bottom);
      }
      final Offset p1, p2;
      final double thick;
      if (!vertical) {
        thick = (b - t) * 1.1;
        final cy = (t + b) / 2;
        var x1 = l + thick / 2, x2 = r - thick / 2;
        if (x2 < x1) {
          final c = (l + r) / 2;
          x1 = c - 0.0005;
          x2 = c + 0.0005;
        }
        p1 = Offset(x1, cy);
        p2 = Offset(x2, cy);
      } else {
        thick = (r - l) * 1.1;
        final cx = (l + r) / 2;
        var y1 = t + thick / 2, y2 = b - thick / 2;
        if (y2 < y1) {
          final c = (t + b) / 2;
          y1 = c - 0.0005;
          y2 = c + 0.0005;
        }
        p1 = Offset(cx, y1);
        p2 = Offset(cx, y2);
      }
      out.add(Stroke(color: color, width: thick, highlighter: true, points: [p1, p2]));
    }
    return out;
  }

  /// Fosforlu cizgi yazinin uzerinden gectiyse kelimelere oturtur.
  List<Stroke>? _smartHighlight(Stroke s, int page) {
    final rs = _rects(page);
    if (rs.isEmpty) return null;
    final pts = <Offset>[];
    for (var i = 0; i < s.points.length; i++) {
      pts.add(s.points[i]);
      if (i > 0) {
        final a = s.points[i - 1], b = s.points[i];
        final n = ((b - a).distance / 0.004).floor();
        for (var k = 1; k <= n; k++) {
          final t = k / (n + 1);
          pts.add(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t));
        }
      }
    }
    final hit = <int>[];
    for (var i = 0; i < rs.length; i++) {
      final r = rs[i];
      final tol = math.min(s.width / 2, math.min(r.height, r.width) * 0.5);
      final box = Rect.fromLTRB(r.left - 0.002, r.top - tol, r.right + 0.002, r.bottom + tol);
      if (pts.any(box.contains)) hit.add(i);
    }
    if (hit.isEmpty) return null;
    final res = _bandStrokes(hit, page, s.color);
    return res.isEmpty ? null : res;
  }

  // -------------------------------------------------------------- yazi kutusu

  Future<void> _tapTextBox(Offset pos) async {
    final scene = _tc.toScene(pos);
    final idx = _itemAt(scene);
    if (idx == null) return;
    final it = _items[idx];
    final n = _normIn(scene, it);
    if (_onButton(it, n)) return;
    final mv = _movingText;
    if (mv != null) {
      ink.boxes(_movingKey).remove(mv);
      mv.pos = n;
      ink.boxes(it.key).add(mv);
      _movingText = null;
      session!.changed();
      return;
    }
    final list = ink.boxes(it.key);
    for (var i = list.length - 1; i >= 0; i--) {
      if (list[i].text.isEmpty) continue;
      if (textBoxRect(list[i], it.rect.width).inflate(0.01).contains(n)) {
        await _editTextBox(it, list[i], false);
        return;
      }
    }
    final tb = TextBox(n, '',
        color: settings.pens[tools.penSlot].color, size: _lastTextSize);
    await _editTextBox(it, tb, true);
  }

  Future<void> _editTextBox(_Item it, TextBox tb, bool isNew) async {
    final ctrl = TextEditingController(text: tb.text);
    var size = tb.size;
    var color = tb.color;
    const sizes = <double>[0.02, 0.03, 0.045];
    const names = <String>['Küçük', 'Orta', 'Büyük'];
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(isNew ? 'Yazı kutusu' : 'Yazıyı düzenle'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(hintText: 'Yaz…'),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < 3; i++)
                      ChoiceChip(
                        label: Text(names[i]),
                        selected: (size - sizes[i]).abs() < 0.001,
                        onSelected: (_) => setD(() => size = sizes[i]),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    for (final c in penColors)
                      GestureDetector(
                        onTap: () => setD(() => color = c),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: c == color
                                  ? const Color(0xFF3B6EA8)
                                  : Colors.black12,
                              width: c == color ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            if (!isNew)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'delete'),
                  child: const Text('Sil')),
            if (!isNew)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'move'),
                  child: const Text('Taşı')),
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Vazgeç')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, 'ok'),
                child: const Text('Tamam')),
          ],
        ),
      ),
    );
    if (res == null || !mounted) return;
    final list = ink.boxes(it.key);
    if (res == 'delete') {
      list.remove(tb);
      session!.changed();
      return;
    }
    final text = ctrl.text.trim();
    if (text.isEmpty) {
      list.remove(tb);
      session!.changed();
      return;
    }
    tb.text = text;
    tb.size = size;
    tb.color = color;
    _lastTextSize = size;
    if (isNew) list.add(tb);
    if (res == 'move') {
      _movingText = tb;
      _movingKey = it.key;
      tools.say('Yeni yere dokun');
    }
    session!.changed();
  }

  // ---------------------------------------------------------------- arayuz

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    if (!ready) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(
      builder: (ctx, c) {
        _viewport = c.biggest;
        _layout(c.maxWidth);
        if (_pendingJump != null) {
          final p = _pendingJump!;
          _pendingJump = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) jumpToPage(p);
          });
        }
        final drawing = tools.drawing;
        return ClipRect(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onUp,
            onPointerSignal: _onSignal,
            child: InteractiveViewer(
              transformationController: _tc,
              constrained: false,
              minScale: minScale,
              maxScale: maxScale,
              onInteractionUpdate: (_) => _normalizeView(),
              onInteractionEnd: (_) => _normalizeView(),
              panEnabled: !drawing || tools.tapOnly,
              scaleEnabled: (!drawing || tools.tapOnly) && !isDesktop,
              // Sinirsiz: InteractiveViewer sayfayi ekrandan kucuk yapmayi
              // engellemesin; sinirlari _normalizeView tutar.
              boundaryMargin: const EdgeInsets.all(double.infinity),
              child: SizedBox(
                width: _layoutW,
                height: _totalH,
                child: Stack(
                  children: [
                    // Ekran disi sayfalar icin ucuz, tek katmanli beyaz zemin.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(painter: _PlaceholderPainter(this)),
                        ),
                      ),
                    ),
                    // Sadece gorunen sayfanin yakinindaki kutular uretilir.
                    for (var i = math.max(0, _visFirst - 6);
                        i <= math.min(_items.length - 1, _visLast + 6);
                        i++)
                      Positioned.fromRect(
                        key: ValueKey<int>(_items[i].key),
                        rect: _items[i].rect,
                        child: RepaintBoundary(
                          child: _buildItem(_items[i],
                              i >= _visFirst - 2 && i <= _visLast + 2),
                        ),
                      ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(painter: _LivePainter(this)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildItem(_Item it, bool near) {
    final mode = settings.readMode;
    final w = it.rect.width;
    if (!near) {
      return DecoratedBox(
        decoration: BoxDecoration(
            color: mode == 2 ? const Color(0xFF121212) : Colors.white),
      );
    }
    final children = <Widget>[];
    if (it.scratch) {
      children.add(Positioned(
        left: w * 0.03,
        top: w * 0.025,
        child: Text('Sayfa ${it.page + 1} notu',
            style: TextStyle(fontSize: w * 0.03, color: Colors.black38)),
      ));
    } else {
      final img = _imgs[it.page];
      children.add(img != null
          ? RotatedBox(
              quarterTurns: rotationOf(it.page),
              child: Image.memory(
                img.bytes,
                fit: BoxFit.fill,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                // Gereginden buyuk resmi (uzaklasinca) kucuk cozerek bellegi ve
                // cizim yukunu azalt.
                cacheWidth: img.px > _needPx(it.page) * 1.25
                    ? _needPx(it.page).round()
                    : null,
              ),
            )
          : const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, value: 0.25),
              ),
            ));
    }
    final hp = _hitsOnPage[it.page];
    if (!it.scratch && hp != null && hp.isNotEmpty) {
      final rs = _rects(it.page);
      final normal = <Rect>[], current = <Rect>[];
      for (final hi in hp) {
        final h = hits[hi];
        for (var k = h.first; k <= h.last && k < rs.length; k++) {
          (hi == hitPos ? current : normal).add(rs[k]);
        }
      }
      children.add(IgnorePointer(
        child: CustomPaint(painter: _HitPainter(normal, current)),
      ));
    }
    if (!tools.hideInk) {
      children.add(CustomPaint(
        painter: PageInkPainter(ink.page(it.key), session!.rev,
            exclude: _selKey == it.key ? _sel : null,
            texts: ink.texts[it.key] ?? const <TextBox>[],
            outline: tools.tool == Tool.textBox),
      ));
      final ms = _markSize * w;
      for (final m in ink.markers[it.key] ?? const <Marker>[]) {
        children.add(Positioned(
          left: m.pos.dx * w - ms / 2,
          top: m.pos.dy * w - ms / 2,
          width: ms,
          height: ms,
          child: IgnorePointer(
            child: Icon(markIcons[m.type % 4],
                size: ms, color: markColors[m.type % 4]),
          ),
        ));
      }
    }
    // Sag ust dugme: sayfada karalama ac/kapa, karalamada kapat.
    final bs = _btnSize * w;
    final hasScratch = ink.hasScratchInk(it.page);
    final open = ink.openScratch.contains(it.page);
    children.add(Positioned(
      right: bs * 0.25,
      top: bs * 0.25,
      width: bs,
      height: bs,
      child: GestureDetector(
        onTap: () => toggleScratch(it.page),
        child: Container(
          decoration: BoxDecoration(
            color: it.scratch
                ? const Color(0x22000000)
                : (open
                    ? const Color(0xFF3B6EA8)
                    : (hasScratch
                        ? const Color(0xFFFFE082)
                        : const Color(0x22000000))),
            shape: BoxShape.circle,
          ),
          child: Icon(
            it.scratch
                ? Icons.close
                : (hasScratch ? Icons.sticky_note_2 : Icons.note_add_outlined),
            size: bs * 0.6,
            color: open && !it.scratch ? Colors.white : Colors.black54,
          ),
        ),
      ),
    ));

    Widget content = Stack(fit: StackFit.expand, children: children);
    if (mode == 1) {
      content = ColorFiltered(colorFilter: _sepia, child: content);
    } else if (mode == 2) {
      content = ColorFiltered(colorFilter: _invert, child: content);
    }
    final paper = it.scratch ? const Color(0xFFFFFDF5) : Colors.white;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: mode == 2 ? const Color(0xFF121212) : paper,
        border: it.scratch
            ? Border.all(color: const Color(0x553B6EA8), width: 1.5)
            : null,
        boxShadow: const [
          BoxShadow(color: Color(0x2E000000), blurRadius: 14, offset: Offset(0, 4)),
        ],
      ),
      child: content,
    );
  }
}

/// Henuz resmi olmayan / ekran disi sayfalar icin beyaz zemin.
class _PlaceholderPainter extends CustomPainter {
  _PlaceholderPainter(this.st) : super(repaint: st._tc);
  final PdfPaneState st;

  @override
  void paint(Canvas canvas, Size size) {
    final vp = st._viewport;
    if (vp.isEmpty || st._items.isEmpty) return;
    final s = st._scale;
    final top = -st._tc.value.storage[13] / s;
    final bottom = top + vp.height / s;
    final paint = Paint()
      ..color = settings.readMode == 2 ? const Color(0xFF121212) : Colors.white;
    for (final it in st._items) {
      if (it.rect.bottom < top) continue;
      if (it.rect.top > bottom) break;
      canvas.drawRect(it.rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PlaceholderPainter old) => true;
}

/// Cizilmekte olan cizgi, bekleyen noktalar, kement ve secim.
class _LivePainter extends CustomPainter {
  _LivePainter(this.st) : super(repaint: st._liveTick);
  final PdfPaneState st;

  @override
  void paint(Canvas canvas, Size size) {
    for (final d in st._pendingDots) {
      final it = st._itemForKey(d.key);
      if (it != null) _inItem(canvas, it, (c, w) => paintStroke(c, d.stroke, w));
    }
    final s = st._live;
    if (s != null) {
      final it = st._itemForKey(st._liveKey);
      if (it != null) _inItem(canvas, it, (c, w) => paintStroke(c, s, w));
    }
    if (st._lassoPts.length > 1) {
      final it = st._itemForKey(st._lassoKey);
      if (it != null) {
        _inItem(canvas, it, (c, w) {
          final path = Path()
            ..addPolygon([for (final p in st._lassoPts) p * w], true);
          c.drawPath(
              path,
              Paint()
                ..color = const Color(0x223B6EA8)
                ..style = PaintingStyle.fill);
          c.drawPath(
              path,
              Paint()
                ..color = const Color(0xFF3B6EA8)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5);
        });
      }
    }
    if (st.hasTextSel) {
      final it = st._itemForKey(st._tsPage);
      if (it != null) {
        final rects = st._tsRects();
        _inItem(canvas, it, (c, w) {
          final paint = Paint()..color = const Color(0x553B6EA8);
          for (final r in rects) {
            c.drawRect(
                Rect.fromLTRB(r.left * w, r.top * w, r.right * w, r.bottom * w),
                paint);
          }
        });
      }
    }
    if (st.hasSelection) {
      final it = st._itemForKey(st._selKey!);
      if (it != null) {
        _inItem(canvas, it, (c, w) {
          for (final x in st._sel) {
            paintStroke(c, st._transformed(x), w);
          }
          final r = st._selRect;
          final rr = Rect.fromLTRB(r.left * w, r.top * w, r.right * w, r.bottom * w);
          c.drawRect(
              rr,
              Paint()
                ..color = const Color(0xFF3B6EA8)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5);
          final hr = 9 / st._scale;
          c.drawCircle(rr.bottomRight, hr, Paint()..color = const Color(0xFF3B6EA8));
          c.drawCircle(rr.bottomRight, hr * 0.5, Paint()..color = Colors.white);
        });
      }
    }
  }

  void _inItem(Canvas canvas, _Item it, void Function(Canvas c, double w) f) {
    canvas.save();
    canvas.translate(it.rect.left, it.rect.top);
    canvas.clipRect(Rect.fromLTWH(0, 0, it.rect.width, it.rect.height));
    f(canvas, it.rect.width);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LivePainter old) => true;
}

/// Arama sonuclarini boyar.
class _HitPainter extends CustomPainter {
  _HitPainter(this.normal, this.current);
  final List<Rect> normal;
  final List<Rect> current;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final a = Paint()..color = const Color(0x77FFEB3B);
    final b = Paint()..color = const Color(0x99FF9800);
    for (final r in normal) {
      canvas.drawRect(
          Rect.fromLTRB(r.left * w, r.top * w, r.right * w, r.bottom * w), a);
    }
    for (final r in current) {
      canvas.drawRect(
          Rect.fromLTRB(r.left * w, r.top * w, r.right * w, r.bottom * w), b);
    }
  }

  @override
  bool shouldRepaint(_HitPainter old) => true;
}
