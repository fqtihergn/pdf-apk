import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfx/pdfx.dart';

import 'ink.dart';
import 'storage.dart';

enum Tool { hand, pen, highlighter, eraser }

const _penColors = <int>[
  0xFF111111, // siyah
  0xFF1E4FD8, // mavi
  0xFFD32F2F, // kirmizi
  0xFF2E7D32, // yesil
  0xFF7B1FA2, // mor
];

const _hlColors = <int>[
  0x66FFEB3B, // sari
  0x6676FF03, // yesil
  0x66FF4081, // pembe
  0x6640C4FF, // mavi
];

const _penSizes = <double>[1.5, 3.0, 5.0];
const _hlSizes = <double>[12.0, 20.0, 30.0];
const _sizeNames = <String>['İnce', 'Orta', 'Kalın'];

final bool _desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

const double _gap = 10;
const double _maxScale = 6;
const double _eraserRadiusPx = 14;

class _PageImg {
  _PageImg(this.bytes, this.quality);
  final Uint8List bytes;
  final double quality;
}

class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.file});
  final File file;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  PdfDocument? _doc;
  String? _error;
  List<Size> _sizes = [];
  List<Rect> _rects = [];
  double _layoutW = 0;
  double _totalH = 0;
  Size _viewport = Size.zero;

  final TransformationController _tc = TransformationController();

  // Sayfa goruntuleri
  final Map<int, _PageImg> _imgs = {};
  final Map<int, double> _queue = {};
  bool _rendering = false;
  int _wantFirst = 0;
  int _wantLast = -1;
  int _visFirst = 0;
  int _visLast = -1;
  double _dpr = 2;

  // Notlar
  InkDoc _ink = InkDoc();
  File? _notesFile;
  Timer? _saveTimer;
  final Map<int, int> _rev = {};

  // Araclar
  Tool _tool = Tool.hand;
  int _penColor = _penColors[1];
  int _hlColor = _hlColors[0];
  int _penSizeIdx = 1;
  int _hlSizeIdx = 1;

  int _currentPage = 0;
  int? _pendingJump;

  // Dokunma takibi (kalem/silgi modunda)
  final Map<int, Offset> _pointers = {};
  bool _multi = false;
  Stroke? _live;
  int _livePage = -1;
  final ValueNotifier<int> _liveTick = ValueNotifier<int>(0);
  Map<int, List<Stroke>>? _erased;

  // Iki parmakla kaydirma/yakinlastirma
  Offset _startFocal = Offset.zero;
  double _startDist = 1;
  double _startScale = 1;
  Offset _sceneFocal = Offset.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tc.addListener(_onTransform);
    _open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5).toDouble();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _saveNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveNow();
    _tc.removeListener(_onTransform);
    _tc.dispose();
    _liveTick.dispose();
    _doc?.close();
    super.dispose();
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
      final nf = await notesFileFor(widget.file);
      final ink = await InkDoc.load(nf);
      if (!mounted) {
        doc.close();
        return;
      }
      setState(() {
        _doc = doc;
        _sizes = sizes;
        _notesFile = nf;
        _ink = ink;
        _pendingJump = ink.lastPage.clamp(0, math.max(0, sizes.length - 1));
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'PDF açılamadı:\n$e');
    }
  }

  void _layout(double w) {
    if (w == _layoutW || _sizes.isEmpty) return;
    final hadLayout = _layoutW > 0;
    _layoutW = w;
    var y = _gap;
    final rects = <Rect>[];
    for (final s in _sizes) {
      final h = w * s.height / s.width;
      rects.add(Rect.fromLTWH(0, y, w, h));
      y += h + _gap;
    }
    _rects = rects;
    _totalH = y;
    _imgs.clear(); // genislik degisti, yeniden ciz
    if (hadLayout) _pendingJump ??= _currentPage;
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

  void _jumpToPage(int p) {
    if (_rects.isEmpty) return;
    p = p.clamp(0, _rects.length - 1);
    _tc.value = _matrix(1, Offset(0, -(_rects[p].top - _gap)));
    _onTransform();
  }

  void _onTransform() {
    if (_rects.isEmpty || _viewport.isEmpty) return;
    final s = _scale;
    final ty = _tc.value.storage[13];
    final top = -ty / s;
    final bottom = top + _viewport.height / s;
    final center = (top + bottom) / 2;

    var first = -1, last = -1, cur = _currentPage;
    for (var i = 0; i < _rects.length; i++) {
      final r = _rects[i];
      if (r.bottom >= top && r.top <= bottom) {
        if (first < 0) first = i;
        last = i;
      }
      if (r.top - _gap <= center && r.bottom + _gap >= center) cur = i;
    }
    if (first < 0) {
      first = 0;
      last = 0;
    }

    final changed = first != _visFirst || last != _visLast || cur != _currentPage;
    _visFirst = first;
    _visLast = last;
    if (changed) {
      setState(() => _currentPage = cur);
    }
    _scheduleRender();
  }

  // --------------------------------------------------------------- render

  void _scheduleRender() {
    final doc = _doc;
    if (doc == null) return;
    final s = _scale;
    final q = s < 1.6 ? 1.0 : (s < 3.2 ? 2.0 : 3.0);
    final n = _rects.length;
    _wantFirst = math.max(0, _visFirst - 1);
    _wantLast = math.min(n - 1, _visLast + 1);

    for (var p = _visFirst; p <= _visLast; p++) {
      if ((_imgs[p]?.quality ?? 0) < q) _queue[p] = q;
    }
    for (final p in [_visFirst - 1, _visLast + 1]) {
      if (p >= 0 && p < n && _imgs[p] == null) _queue[p] = 1.0;
    }
    _imgs.removeWhere((k, _) => k < _visFirst - 4 || k > _visLast + 4);
    _pump();
  }

  Future<void> _pump() async {
    if (_rendering) return;
    final doc = _doc;
    if (doc == null) return;
    _rendering = true;
    try {
      while (_queue.isNotEmpty && mounted) {
        // Once gorunen sayfalar
        int p = _queue.keys.first;
        for (final k in _queue.keys) {
          if (k >= _visFirst && k <= _visLast) {
            p = k;
            break;
          }
        }
        final q = _queue.remove(p)!;
        if (p < _wantFirst || p > _wantLast) continue;
        if ((_imgs[p]?.quality ?? 0) >= q) continue;

        final page = await doc.getPage(p + 1);
        try {
          var tw = _layoutW * _dpr * q;
          tw = math.min(tw, 2400);
          final th = tw * page.height / page.width;
          final img = await page.render(
            width: tw,
            height: th,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 88,
          );
          if (img != null && mounted) {
            setState(() => _imgs[p] = _PageImg(img.bytes, q));
          }
        } finally {
          await page.close();
        }
      }
    } catch (_) {
      // Render hatasi: sessizce gec
    } finally {
      _rendering = false;
    }
  }

  // ------------------------------------------------------------- kaydetme

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _saveNow);
  }

  void _saveNow() {
    final f = _notesFile;
    if (f == null) return;
    _ink.lastPage = _currentPage;
    _ink.save(f);
  }

  void _bump(Iterable<int> pages) {
    for (final p in pages) {
      _rev[p] = (_rev[p] ?? 0) + 1;
    }
  }

  // ----------------------------------------------------------- dokunmalar

  int? _pageAt(Offset scene) {
    for (var i = 0; i < _rects.length; i++) {
      if (_rects[i].contains(scene)) return i;
    }
    return null;
  }

  Offset _norm(Offset scene, int page) {
    final r = _rects[page];
    return Offset((scene.dx - r.left) / r.width, (scene.dy - r.top) / r.width);
  }

  void _onDown(PointerDownEvent e) {
    if (_tool == Tool.hand || _rects.isEmpty) return;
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
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_multi) {
      if (_pointers.length >= 2) _updateTwo();
    } else {
      _continueDraw(e.localPosition);
    }
  }

  void _onUp(PointerEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers.remove(e.pointer);
    if (_multi) {
      if (_pointers.length >= 2) {
        _beginTwo();
      } else if (_pointers.isEmpty) {
        _multi = false;
      }
    } else {
      _endDraw();
    }
  }

  void _beginDraw(Offset pos) {
    final scene = _tc.toScene(pos);
    if (_tool == Tool.eraser) {
      _erased = {};
      _eraseAt(scene);
      return;
    }
    final p = _pageAt(scene);
    if (p == null) return;
    final hl = _tool == Tool.highlighter;
    final px = hl ? _hlSizes[_hlSizeIdx] : _penSizes[_penSizeIdx];
    _live = Stroke(
      color: hl ? _hlColor : _penColor,
      width: px / _scale / _rects[p].width,
      highlighter: hl,
      points: [_norm(scene, p)],
    );
    _livePage = p;
    _liveTick.value++;
  }

  void _continueDraw(Offset pos) {
    final scene = _tc.toScene(pos);
    if (_tool == Tool.eraser) {
      if (_erased != null) _eraseAt(scene);
      return;
    }
    final s = _live;
    if (s == null) return;
    final n = _norm(scene, _livePage);
    final minStep = 0.8 / _scale / _rects[_livePage].width;
    if ((n - s.points.last).distance < minStep) return;
    s.points.add(n);
    _liveTick.value++;
  }

  void _endDraw() {
    if (_tool == Tool.eraser) {
      final er = _erased;
      _erased = null;
      if (er != null && er.isNotEmpty) {
        _ink.recordRemoval(er);
        setState(() {});
        _scheduleSave();
      }
      return;
    }
    final s = _live;
    if (s == null) return;
    _live = null;
    setState(() {
      _ink.addStroke(_livePage, s);
      _bump([_livePage]);
    });
    _liveTick.value++;
    _scheduleSave();
  }

  void _cancelDraw() {
    if (_live != null) {
      _live = null;
      _liveTick.value++;
    }
    if (_erased != null) {
      // Iki parmak gelmeden once silinenleri yine de kaydet
      _endDraw();
    }
  }

  void _eraseAt(Offset scene) {
    final p = _pageAt(scene);
    if (p == null) return;
    final n = _norm(scene, p);
    final r = _eraserRadiusPx / _scale / _rects[p].width;
    final list = _ink.page(p);
    final hits = list.where((s) => s.hits(n, r)).toList();
    if (hits.isEmpty) return;
    final set = Set<Stroke>.identity()..addAll(hits);
    setState(() {
      list.removeWhere(set.contains);
      _erased!.putIfAbsent(p, () => []).addAll(hits);
      _bump([p]);
    });
  }

  /// PC: fare tekerlegi kaydirir, Ctrl + teker yakinlastirir.
  void _onSignal(PointerSignalEvent e) {
    if (!_desktop || e is! PointerScrollEvent || _rects.isEmpty) return;
    final s = _scale;
    final m = _tc.value.storage;
    if (HardwareKeyboard.instance.isControlPressed) {
      final ns = (s * math.exp(-e.scrollDelta.dy / 300))
          .clamp(1.0, _maxScale)
          .toDouble();
      final scene = _tc.toScene(e.localPosition);
      _tc.value = _matrix(ns, e.localPosition - scene * ns);
    } else {
      _tc.value = _matrix(s, Offset(m[12], m[13]) - e.scrollDelta);
    }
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
    ns = ns.clamp(1.0, _maxScale).toDouble();
    final t = focal - _sceneFocal * ns;
    _tc.value = _matrix(ns, t);
  }

  // ------------------------------------------------------------- islemler

  void _undo() {
    final pages = _ink.undo();
    if (pages.isEmpty) return;
    setState(() => _bump(pages));
    _scheduleSave();
  }

  void _redo() {
    final pages = _ink.redo();
    if (pages.isEmpty) return;
    setState(() => _bump(pages));
    _scheduleSave();
  }

  Future<void> _clearPage() async {
    final p = _currentPage;
    if (_ink.page(p).isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bu sayfada not yok.')),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Sayfa ${p + 1} temizlensin mi?'),
        content: const Text(
            'Bu sayfadaki tüm yazılar silinir. Geri al ile geri getirebilirsin.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Temizle')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _ink.clearPage(p);
      _bump([p]);
    });
    _scheduleSave();
  }

  Future<void> _goToPageDialog() async {
    final ctrl = TextEditingController();
    final res = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sayfaya git'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: '1 - ${_rects.length}'),
          onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text)),
              child: const Text('Git')),
        ],
      ),
    );
    if (res != null) _jumpToPage(res - 1);
  }

  void _openStyleSheet() {
    final hl = _tool == Tool.highlighter;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final colors = hl ? _hlColors : _penColors;
          final selColor = hl ? _hlColor : _penColor;
          final selSize = hl ? _hlSizeIdx : _penSizeIdx;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(hl ? 'Fosforlu kalem' : 'Kalem',
                    style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 14,
                  children: [
                    for (final c in colors)
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            if (hl) {
                              _hlColor = c;
                            } else {
                              _penColor = c;
                            }
                          });
                          setSheet(() {});
                        },
                        child: _ColorDot(
                            color: Color(c | 0xFF000000),
                            selected: c == selColor,
                            size: 38),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  children: [
                    for (var i = 0; i < 3; i++)
                      ChoiceChip(
                        label: Text(_sizeNames[i]),
                        selected: i == selSize,
                        onSelected: (_) {
                          setState(() {
                            if (hl) {
                              _hlSizeIdx = i;
                            } else {
                              _penSizeIdx = i;
                            }
                          });
                          setSheet(() {});
                        },
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _selectTool(Tool t) {
    if (_tool == t && (t == Tool.pen || t == Tool.highlighter)) {
      _openStyleSheet();
      return;
    }
    _pointers.clear();
    _multi = false;
    _live = null;
    _erased = null;
    setState(() => _tool = t);
  }

  // ---------------------------------------------------------------- arayuz

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
        const SingleActivator(LogicalKeyboardKey.digit1): () => _selectTool(Tool.hand),
        const SingleActivator(LogicalKeyboardKey.digit2): () => _selectTool(Tool.pen),
        const SingleActivator(LogicalKeyboardKey.digit3): () => _selectTool(Tool.highlighter),
        const SingleActivator(LogicalKeyboardKey.digit4): () => _selectTool(Tool.eraser),
      },
      child: Focus(autofocus: true, child: _buildScaffold()),
    );
  }

  Widget _buildScaffold() {
    return Scaffold(
      backgroundColor: const Color(0xFFE6E8EB),
      appBar: AppBar(
        title: Text(displayName(widget.file.path),
            maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (_rects.isNotEmpty)
            TextButton(
              onPressed: _goToPageDialog,
              child: Text('${_currentPage + 1} / ${_rects.isEmpty ? _sizes.length : _rects.length}'),
            ),
          IconButton(
            tooltip: 'Sayfayı temizle',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _doc == null ? null : _clearPage,
          ),
        ],
      ),
      body: _buildBody(),
      bottomNavigationBar: _doc == null ? null : _buildToolbar(),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    if (_doc == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (ctx, c) {
        _viewport = c.biggest;
        _layout(c.maxWidth);
        if (_pendingJump != null) {
          final p = _pendingJump!;
          _pendingJump = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _jumpToPage(p);
          });
        }
        final drawing = _tool != Tool.hand;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          onPointerSignal: _onSignal,
          child: InteractiveViewer(
            transformationController: _tc,
            constrained: false,
            minScale: 1,
            maxScale: _maxScale,
            panEnabled: !drawing,
            scaleEnabled: !drawing && !_desktop,
            boundaryMargin: EdgeInsets.zero,
            child: SizedBox(
              width: _layoutW,
              height: _totalH,
              child: Stack(
                children: [
                  for (var i = 0; i < _rects.length; i++)
                    Positioned.fromRect(
                      rect: _rects[i],
                      child: _buildPage(i),
                    ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _LivePainter(this),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPage(int i) {
    final near = i >= _visFirst - 2 && i <= _visLast + 2;
    final img = _imgs[i];
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(color: Color(0x22000000), blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: !near
          ? const SizedBox.expand()
          : Stack(
              fit: StackFit.expand,
              children: [
                if (img != null)
                  Image.memory(
                    img.bytes,
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                  )
                else
                  const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                CustomPaint(
                  painter: PageInkPainter(_ink.page(i), _rev[i] ?? 0),
                ),
              ],
            ),
    );
  }

  Widget _buildToolbar() {
    final hl = _tool == Tool.highlighter;
    final showStyle = _tool == Tool.pen || hl;
    final cs = Theme.of(context).colorScheme;
    Widget toolBtn(Tool t, IconData icon, String tip) {
      final sel = _tool == t;
      return IconButton(
        tooltip: tip,
        isSelected: sel,
        style: IconButton.styleFrom(
          backgroundColor: sel ? cs.primaryContainer : null,
        ),
        icon: Icon(icon),
        onPressed: () => _selectTool(t),
      );
    }

    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: cs.surface,
        child: SizedBox(
          height: 60,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                toolBtn(Tool.hand, Icons.pan_tool_outlined, 'Kaydır'),
                toolBtn(Tool.pen, Icons.edit, 'Kalem'),
                toolBtn(Tool.highlighter, Icons.border_color, 'Fosforlu'),
                toolBtn(Tool.eraser, Icons.cleaning_services_outlined, 'Silgi'),
                const SizedBox(width: 6),
                if (showStyle)
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _openStyleSheet,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: _ColorDot(
                        color: Color((hl ? _hlColor : _penColor) | 0xFF000000),
                        selected: true,
                        size: 28,
                      ),
                    ),
                  ),
                Container(
                  width: 1,
                  height: 28,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  color: cs.outlineVariant,
                ),
                IconButton(
                  tooltip: 'Geri al',
                  icon: const Icon(Icons.undo),
                  onPressed: _ink.canUndo ? _undo : null,
                ),
                IconButton(
                  tooltip: 'İleri al',
                  icon: const Icon(Icons.redo),
                  onPressed: _ink.canRedo ? _redo : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// O an cizilmekte olan cizgiyi cizer (her harekette tum sayfayi yeniden
/// kurmamak icin ayri katman).
class _LivePainter extends CustomPainter {
  _LivePainter(this.state) : super(repaint: state._liveTick);
  final _ReaderPageState state;

  @override
  void paint(Canvas canvas, Size size) {
    final s = state._live;
    final p = state._livePage;
    if (s == null || p < 0 || p >= state._rects.length) return;
    final r = state._rects[p];
    canvas.save();
    canvas.translate(r.left, r.top);
    canvas.clipRect(Rect.fromLTWH(0, 0, r.width, r.height));
    paintStroke(canvas, s, r.width);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LivePainter old) => true;
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, required this.selected, this.size = 32});
  final Color color;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? Theme.of(context).colorScheme.primary : Colors.black12,
          width: selected ? 3 : 1,
        ),
      ),
    );
  }
}
