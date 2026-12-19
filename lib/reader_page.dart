import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'ai.dart';
import 'design.dart';
import 'exporter.dart';
import 'floating.dart';
import 'ontop.dart';
import 'pane.dart';
import 'settings.dart';
import 'snip.dart';
import 'storage.dart';
import 'tools.dart';

class _PaneSpec {
  _PaneSpec(this.file, this.initialPage);
  final File file;
  final int? initialPage;
  final GlobalKey<PdfPaneState> key = GlobalKey<PdfPaneState>();
}

class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.file});
  final File file;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final ToolState tools = ToolState();
  final GlobalKey<ScaffoldState> _scaffold = GlobalKey<ScaffoldState>();
  late final List<_PaneSpec> _panes = [_PaneSpec(widget.file, null)];
  int _active = 0;
  double _split = 0.5;

  bool _clean = false;
  bool _rotLocked = false;
  bool _onTop = false;
  bool _searching = false;
  final TextEditingController _searchCtl = TextEditingController();

  // Ust / alt cubuk otomatik gizleme
  bool _barsVisible = true;
  Timer? _hideTimer;

  // Alintidan sonra cikan "Gemini / Claude / ChatGPT'ye git" seridi
  bool _aiBar = false;
  Timer? _aiTimer;

  // Ekran alintisi
  final GlobalKey _captureKey = GlobalKey();
  bool _snipping = false;
  Offset? _snipStart;
  Rect? _snipRect;

  // Odak
  Rect? _focus;
  bool _focusDark = false;

  // Kronometre
  bool _swVisible = false;
  final Stopwatch _sw = Stopwatch();
  Timer? _swTimer;

  PdfPaneState? get _pane => _panes[_active].key.currentState;

  @override
  void initState() {
    super.initState();
    tools.toast = _toast;
    tools.addListener(_onTools);
    WakelockPlus.enable().catchError((_) {});
    _scheduleHide();
  }

  @override
  void dispose() {
    _pillTimer?.cancel();
    tools.removeListener(_onTools);
    _swTimer?.cancel();
    _hideTimer?.cancel();
    _aiTimer?.cancel();
    _searchCtl.dispose();
    WakelockPlus.disable().catchError((_) {});
    if (!isDesktop) {
      SystemChrome.setPreferredOrientations(const []);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else if (_onTop) {
      setAlwaysOnTop(false);
    }
    super.dispose();
  }

  void _onTools() {
    if (mounted) setState(() {});
  }

  // Kaydirirken beliren sayfa gostergesi (surukleyerek hizli atlanir).
  bool _pillVisible = false;
  bool _pillDrag = false;
  int _lastPillPage = -1;
  Timer? _pillTimer;

  void _hidePillLater([int ms = 1400]) {
    _pillTimer?.cancel();
    _pillTimer = Timer(Duration(milliseconds: ms), () {
      if (mounted && !_pillDrag) setState(() => _pillVisible = false);
    });
  }

  void _refresh() {
    if (!mounted) return;
    final pn = _pane;
    if (pn != null && pn.ready && pn.currentPage != _lastPillPage) {
      _lastPillPage = pn.currentPage;
      _pillVisible = true;
      if (!_pillDrag) _hidePillLater();
    }
    setState(() {});
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, textAlign: TextAlign.center),
        duration: const Duration(milliseconds: 900),
        behavior: SnackBarBehavior.floating,
        width: 200,
      ));
  }

  // ------------------------------------------------- otomatik gizlenen cubuklar

  bool get _autoBars => settings.autoHideBars && !_clean;

  bool get _showBars =>
      !_clean && (!settings.autoHideBars || _barsVisible || _searching);

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!settings.autoHideBars || _clean) return;
    _hideTimer = Timer(Duration(seconds: settings.barHideSecs), () {
      if (!mounted || _searching || _clean) return;
      _setBars(false);
    });
  }

  void _setBars(bool v) {
    if (_barsVisible != v) {
      setState(() => _barsVisible = v);
      if (!isDesktop && settings.autoHideBars && !_clean) {
        SystemChrome.setEnabledSystemUIMode(
            v ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
      }
    }
    if (v) {
      _scheduleHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  /// Sayfaya dokunuldu: menuler aciksa kapanma sayaci basa doner
  /// (artik dokununca kapanmaz, sadece bir sure dokunulmazsa kapanir).
  void _onPaneTouch() {
    if (_snipping || !_autoBars || _searching) return;
    if (_barsVisible) _scheduleHide();
  }

  /// Sayfaya cift dokunus: menuleri ac / kapa.
  void _onDoubleTap() {
    if (_snipping || _searching || _clean) return;
    _setBars(!_barsVisible);
  }

  void _cycleHideTime() {
    const opts = <int>[5, 10, 20, 40];
    final i = opts.indexOf(settings.barHideSecs);
    settings.barHideSecs = opts[(i + 1) % opts.length];
    settings.save();
    _scheduleHide();
    _toast('Menü ${settings.barHideSecs} sn sonra kapanır');
  }

  void _toggleAutoHide() {
    settings.autoHideBars = !settings.autoHideBars;
    settings.save();
    _hideTimer?.cancel();
    setState(() => _barsVisible = true);
    if (!isDesktop && !_clean) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (settings.autoHideBars) _scheduleHide();
    _toast(settings.autoHideBars ? 'Menüler otomatik gizlenir' : 'Menüler hep açık');
  }

  void _toggleFloat() {
    setState(() => settings.floatTools = !settings.floatTools);
    settings.save();
    _toast(settings.floatTools ? 'Yüzen araçlar açık' : 'Yüzen araçlar kapalı');
  }

  // ------------------------------------------------------------ ekran alintisi

  void _startSnip() {
    if (_snipping) return;
    _pane?.commitSelection();
    _pane?.clearTextSel();
    if (_autoBars) _setBars(false);
    setState(() {
      _snipping = true;
      _snipStart = null;
      _snipRect = null;
    });
  }

  void _cancelSnip() {
    if (!_snipping) return;
    setState(() {
      _snipping = false;
      _snipStart = null;
      _snipRect = null;
    });
  }

  Future<void> _finishSnip() async {
    final r = _snipRect;
    _snipStart = null;
    if (r == null || r.width < 16 || r.height < 16) {
      setState(() => _snipRect = null);
      _toast('Alan çok küçük, tekrar sürükle');
      return;
    }
    setState(() {
      _snipping = false;
      _snipRect = null;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final ratio = dpr < 2.0 ? 2.0 : (dpr > 3.0 ? 3.0 : dpr);
    final ok = await snipToClipboard(_captureKey, r, ratio);
    if (!mounted) return;
    _toast(ok ? 'Alıntı panoya kopyalandı' : 'Panoya kopyalanamadı');
    if (ok) _showAiBar();
  }

  // ------------------------------------------------ yapay zeka kisayollari

  void _showAiBar() {
    _aiTimer?.cancel();
    setState(() => _aiBar = true);
    _aiTimer = Timer(const Duration(seconds: 12), () {
      if (mounted) setState(() => _aiBar = false);
    });
  }

  Future<void> _openAi(AiApp app) async {
    _aiTimer?.cancel();
    if (_aiBar) setState(() => _aiBar = false);
    final err = await openAiApp(app);
    if (!mounted) return;
    if (err != null) _toast('${app.label} açılamadı: $err');
  }

  void _openAiSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Yapay zekâya git',
                style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              Platform.isWindows
                  ? 'Küçük bir pencerede açılır; istediğin gibi büyütebilirsin.'
                  : 'Ekranı böldüysen (çoklu pencere) yan pencerede açılır. '
                      'Sonra alıntıyı uzun basıp yapıştır.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            AiButtons(onOpen: (a) {
              Navigator.pop(ctx);
              _openAi(a);
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildAiBar() {
    final botPad = MediaQuery.paddingOf(context).bottom;
    return Positioned(
      left: 8,
      right: 8,
      bottom: botPad + 72,
      child: Center(
        child: Material(
          elevation: 8,
          color: const Color(0xFF263238),
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                const Text('Panoya kopyalandı →',
                    style: TextStyle(color: Colors.white, fontSize: 13)),
                for (final a in AiApp.values)
                  ActionChip(
                    avatar: CircleAvatar(radius: 6, backgroundColor: a.color),
                    label: Text(a.label),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _openAi(a),
                  ),
                IconButton(
                  tooltip: 'Kapat',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                  onPressed: () {
                    _aiTimer?.cancel();
                    setState(() => _aiBar = false);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSnipLayer() {
    return [
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (d) => setState(() {
            _snipStart = d.localPosition;
            _snipRect = Rect.fromPoints(d.localPosition, d.localPosition);
          }),
          onPanUpdate: (d) {
            final s = _snipStart;
            if (s == null) return;
            setState(() => _snipRect = Rect.fromPoints(s, d.localPosition));
          },
          onPanEnd: (_) => _finishSnip(),
          onPanCancel: () => setState(() {
            _snipStart = null;
            _snipRect = null;
          }),
          child: CustomPaint(painter: _SnipPainter(_snipRect)),
        ),
      ),
      Positioned(
        top: MediaQuery.paddingOf(context).top + 10,
        left: 0,
        right: 0,
        child: Center(
          child: Material(
            color: const Color(0xEE212121),
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(
                    child: Text('Kopyalanacak alanı sürükleyerek seç',
                        style: TextStyle(color: Colors.white)),
                  ),
                  IconButton(
                    tooltip: 'Vazgeç',
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: _cancelSnip,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }

  // ------------------------------------------------------------- araclar

  void _selectPen(int slot) {
    if (tools.tool == Tool.pen && tools.penSlot == slot) {
      _openPenSheet(slot);
      return;
    }
    tools.penSlot = slot;
    tools.setTool(Tool.pen);
  }

  void _selectTool(Tool t) {
    if (tools.tool == t) {
      if (t == Tool.highlighter) return _openPenSheet(-1);
      if (t == Tool.eraser) return _openEraserSheet();
      if (t == Tool.mark) return _openMarkSheet();
    }
    tools.setTool(t);
    if (t == Tool.eraser) {
      _toast(settings.eraserWhole
          ? 'Silgi 2 · dokun: çizgiyi komple sil'
          : 'Silgi 1 · parça parça sil');
    }
    if (t == Tool.textBox) _toast('Dokun: yazı ekle · yazıya dokun: düzenle');
    if (t == Tool.select) _toast('Yazının üstünden sürükle: seç');
    if (t == Tool.mark && !_markHintShown) {
      _markHintShown = true;
      _toast('Dokun: işaret koy · tekrar dokun: kaldır');
    }
  }

  bool _markHintShown = false;

  void _openPenSheet(int slot) {
    final hl = slot < 0;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final colors = hl ? hlColors : penColors;
          final selColor = hl ? settings.hlColor : settings.pens[slot].color;
          final selSize = hl ? settings.hlSizeIdx : settings.pens[slot].sizeIdx;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(hl ? 'Fosforlu kalem' : 'Kalem ${slot + 1}',
                    style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 14,
                  runSpacing: 10,
                  children: [
                    for (final c in colors)
                      GestureDetector(
                        onTap: () {
                          if (hl) {
                            settings.hlColor = c;
                          } else {
                            settings.pens[slot].color = c;
                          }
                          settings.save();
                          setSheet(() {});
                          _refresh();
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
                        label: Text(sizeNames[i]),
                        selected: i == selSize,
                        onSelected: (_) {
                          if (hl) {
                            settings.hlSizeIdx = i;
                          } else {
                            settings.pens[slot].sizeIdx = i;
                          }
                          settings.save();
                          setSheet(() {});
                        },
                      ),
                  ],
                ),
                if (hl)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Akıllı fosforlu'),
                    subtitle: const Text('Yazının üstünden geçince kelimelere oturur'),
                    value: settings.smartHl,
                    onChanged: (v) {
                      settings.smartHl = v;
                      settings.save();
                      setSheet(() {});
                    },
                  ),
                const SizedBox(height: 12),
                Text('İpucu: Çizip kalemi bir an basılı tutarsan düz çizgi ya da daire olur.',
                    style: Theme.of(ctx).textTheme.bodySmall),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openEraserSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Silgi', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                children: [
                  for (var i = 0; i < 3; i++)
                    ChoiceChip(
                      label: Text(sizeNames[i]),
                      selected: i == settings.eraserSizeIdx,
                      onSelected: (_) {
                        settings.eraserSizeIdx = i;
                        settings.save();
                        setSheet(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                children: [
                  ChoiceChip(
                    label: const Text('Silgi 1 · parça parça'),
                    selected: !settings.eraserWhole,
                    onSelected: (_) {
                      settings.eraserWhole = false;
                      settings.save();
                      setSheet(() {});
                      _refresh();
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Silgi 2 · tek dokunuşta sil'),
                    selected: settings.eraserWhole,
                    onSelected: (_) {
                      settings.eraserWhole = true;
                      settings.save();
                      setSheet(() {});
                      _refresh();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                settings.eraserWhole
                    ? 'Yazıya tek dokun: dokunduğun çizgi komple silinir.'
                    : 'Üstünden geçtiğin kısım silinir (nokta nokta).',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.history),
                  label: const Text('Son yazdıklarımı sil'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _pane?.deleteRecent();
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Bu sayfayı temizle'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _clearPage();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openMarkSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Soru işareti', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (var i = 0; i < 4; i++)
                  ChoiceChip(
                    avatar: Icon(markIcons[i], color: markColors[i], size: 18),
                    label: Text(markNames[i]),
                    selected: tools.markType == i,
                    onSelected: (_) {
                      tools.markType = i;
                      tools.changed();
                      Navigator.pop(ctx);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.list),
                label: const Text('İşaretlerim'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _showMarks();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- islemler

  Future<void> _clearPage() async {
    final pane = _pane;
    if (pane == null || !pane.ready) return;
    final p = pane.currentPage;
    if (pane.ink.page(p).isEmpty) {
      _toast('Bu sayfada yazı yok');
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
    if (ok == true) pane.clearPage(p);
  }

  Future<void> _goToPageDialog() async {
    final pane = _pane;
    if (pane == null) return;
    final ctrl = TextEditingController();
    final res = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sayfaya git'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: '1 - ${pane.pageCount}'),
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
    if (res != null) pane.jumpToPage(res - 1);
  }

  Future<void> _showBookmarks() async {
    final pane = _pane;
    if (pane == null || !pane.ready) return;
    final list = pane.ink.bookmarks.toList()..sort();
    if (list.isEmpty) {
      _toast('Henüz yer imi yok');
      return;
    }
    final p = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final b in list)
            ListTile(
              leading: const Icon(Icons.bookmark),
              title: Text('Sayfa ${b + 1}'),
              onTap: () => Navigator.pop(ctx, b),
            ),
        ],
      ),
    );
    if (p != null) pane.jumpToPage(p);
  }

  Future<void> _showMarks() async {
    final pane = _pane;
    if (pane == null || !pane.ready) return;
    final all = pane.markerList();
    if (all.isEmpty) {
      _toast('Henüz işaret yok');
      return;
    }
    final picked = await showModalBottomSheet<MarkRef>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        var filter = -1;
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final list =
                all.where((m) => filter < 0 || m.marker.type == filter).toList();
            return SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.6,
              child: Column(
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: Text('Hepsi (${all.length})'),
                          selected: filter < 0,
                          onSelected: (_) => setSheet(() => filter = -1),
                        ),
                        for (var i = 0; i < 4; i++)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: ChoiceChip(
                              avatar: Icon(markIcons[i],
                                  color: markColors[i], size: 18),
                              label: Text(
                                  '${markNames[i]} (${all.where((m) => m.marker.type == i).length})'),
                              selected: filter == i,
                              onSelected: (_) => setSheet(() => filter = i),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final m in list)
                          ListTile(
                            leading: Icon(markIcons[m.marker.type % 4],
                                color: markColors[m.marker.type % 4]),
                            title: Text('Sayfa ${m.page + 1}'
                                '${m.key < 0 ? ' (not sayfası)' : ''}'),
                            onTap: () => Navigator.pop(ctx, m),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (picked != null) pane.goToMarker(picked);
  }

  Future<void> _chooseReadMode() async {
    final m = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Okuma modu'),
        children: [
          for (var i = 0; i < 3; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, i),
              child: Row(
                children: [
                  Icon(i == settings.readMode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked),
                  const SizedBox(width: 12),
                  Text(readModeNames[i]),
                ],
              ),
            ),
        ],
      ),
    );
    if (m == null) return;
    setState(() => settings.readMode = m);
    settings.save();
    tools.changed();
  }

  void _toggleRotLock() {
    if (isDesktop) return;
    final lock = !_rotLocked;
    if (lock) {
      final o = MediaQuery.orientationOf(context);
      SystemChrome.setPreferredOrientations(o == Orientation.portrait
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight
            ]);
    } else {
      SystemChrome.setPreferredOrientations(const []);
    }
    setState(() => _rotLocked = lock);
    _toast(lock ? 'Döndürme kilitlendi' : 'Döndürme açık');
  }

  void _toggleOnTop() {
    final v = !_onTop;
    setAlwaysOnTop(v);
    setState(() => _onTop = v);
    _toast(v ? 'Pencere hep üstte' : 'Hep üstte kapalı');
  }

  void _setClean(bool v) {
    setState(() {
      _clean = v;
      if (!v) _barsVisible = true;
    });
    if (!isDesktop) {
      SystemChrome.setEnabledSystemUIMode(
          v ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
    if (v) {
      _hideTimer?.cancel();
    } else {
      _scheduleHide();
    }
  }

  void _toggleStopwatch() {
    setState(() {
      _swVisible = !_swVisible;
      if (_swVisible) {
        _sw
          ..reset()
          ..start();
        _swTimer?.cancel();
        _swTimer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
      } else {
        _sw.stop();
        _swTimer?.cancel();
      }
    });
  }

  void _toggleFocus() {
    setState(() {
      if (_focus != null) {
        _focus = null;
      } else {
        _focus = Rect.zero; // ilk cizimde ortalanir
      }
    });
  }

  Future<void> _openSplit() async {
    final dir = await pdfDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.pdf'))
        .toList();
    if (!mounted) return;
    final cur = _panes[_active].file;
    final picked = await showModalBottomSheet<File>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: ListView(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Diğer tarafta ne açılsın?',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.copy_all),
              title: const Text('Aynı PDF (başka sayfa)'),
              subtitle: Text(displayName(cur.path)),
              onTap: () => Navigator.pop(ctx, cur),
            ),
            const Divider(),
            for (final f in files)
              if (f.path != cur.path)
                ListTile(
                  leading: const Icon(Icons.picture_as_pdf,
                      color: Color(0xFFC62828)),
                  title: Text(displayName(f.path)),
                  onTap: () => Navigator.pop(ctx, f),
                ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    final same = picked.path == cur.path;
    setState(() {
      _panes.add(_PaneSpec(picked, same ? _pane?.currentPage : null));
      _active = 1;
    });
  }

  void _closePane(int i) {
    if (_panes.length < 2) return;
    _panes[i].key.currentState?.commitSelection();
    setState(() {
      _panes.removeAt(i);
      _active = 0;
    });
  }

  Future<void> _openGrid() async {
    final pane = _pane;
    if (pane == null || !pane.ready) return;
    final p = await Navigator.of(context).push<int>(
      MaterialPageRoute(builder: (_) => _GridPage(pane: pane)),
    );
    if (p != null) pane.jumpToPage(p);
  }

  // ------------------------------------------------------------ arama / disa aktar

  void _startSearch() {
    _hideTimer?.cancel();
    _setBars(true);
    setState(() => _searching = true);
  }

  void _stopSearch() {
    _searchCtl.clear();
    _pane?.clearSearch();
    setState(() => _searching = false);
    _scheduleHide();
  }

  Future<void> _export() async {
    final pane = _pane;
    if (pane == null || !pane.ready) return;
    pane.commitSelection();
    final file = _panes[_active].file;
    final ink = pane.ink;
    final progress = ValueNotifier<double>(0);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Notlu PDF hazırlanıyor'),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, v, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: v),
              const SizedBox(height: 12),
              Text('%${(v * 100).round()}'),
            ],
          ),
        ),
      ),
    );
    Uint8List? bytes;
    Object? err;
    try {
      bytes = await exportAnnotatedPdf(file, ink, (v) => progress.value = v);
    } catch (e) {
      err = e;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    progress.dispose();
    if (bytes == null) {
      _toast('Hazırlanamadı: $err');
      return;
    }
    try {
      final path =
          await saveBytesAs('${displayName(file.path)}_notlu.pdf', bytes);
      if (path != null) _toast('Kaydedildi');
    } catch (e) {
      _toast('Kaydedilemedi: $e');
    }
  }

  // ---------------------------------------------------------------- arayuz

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
            _pane?.undo(),
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
            _pane?.redo(),
        const SingleActivator(LogicalKeyboardKey.digit1): () =>
            tools.setTool(Tool.hand),
        const SingleActivator(LogicalKeyboardKey.digit2): () => _selectPen(0),
        const SingleActivator(LogicalKeyboardKey.digit3): () =>
            tools.setTool(Tool.highlighter),
        const SingleActivator(LogicalKeyboardKey.digit4): () =>
            tools.setTool(Tool.eraser),
        const SingleActivator(LogicalKeyboardKey.digit5): () =>
            tools.setTool(Tool.lasso),
        const SingleActivator(LogicalKeyboardKey.digit6): () =>
            tools.setTool(Tool.mark),
        const SingleActivator(LogicalKeyboardKey.digit7): () =>
            tools.setTool(Tool.textBox),
        const SingleActivator(LogicalKeyboardKey.digit8): () =>
            tools.setTool(Tool.select),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _startSearch(),
        const SingleActivator(LogicalKeyboardKey.keyS,
            control: true, shift: true): _startSnip,
        const SingleActivator(LogicalKeyboardKey.delete): () =>
            _pane?.deleteSelection(),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_snipping) {
            _cancelSnip();
            return;
          }
          _pane?.commitSelection();
          _pane?.clearTextSel();
          if (_searching) _stopSearch();
          _setClean(false);
        },
      },
      child: Focus(autofocus: true, child: _buildScaffold()),
    );
  }

  Color get _bgColor {
    switch (settings.readMode) {
      case 1:
        return const Color(0xFFD9D2C3);
      case 2:
        return const Color(0xFF16171B);
      default:
        return Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF1B1C20)
            : const Color(0xFFE9EBEF);
    }
  }

  Widget _buildScaffold() {
    final pane = _pane;
    final ready = pane != null && pane!.ready;
    final bookmarked = ready && pane!.ink.bookmarks.contains(pane!.currentPage);
    return Scaffold(
      key: _scaffold,
      backgroundColor: _bgColor,
      drawer: ready ? _SideBar(pane: pane!) : null,
      appBar: (_clean || _autoBars) ? null : _buildTopBar(pane, ready, bookmarked),
      body: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(key: _captureKey, child: _buildPanes()),
          ),
          if (_focus != null) Positioned.fill(child: _buildFocus()),
          if (_swVisible)
            Positioned(
              left: 8,
              top: _clean ? MediaQuery.paddingOf(context).top + 8 : 8,
              child: _buildStopwatch(),
            ),
          if (_clean)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              right: 8,
              child: Material(
                color: const Color(0x66000000),
                shape: const CircleBorder(),
                child: IconButton(
                  icon: const Icon(Icons.fullscreen_exit_rounded, color: Colors.white),
                  onPressed: () => _setClean(false),
                ),
              ),
            ),
          if (tools.hideInk)
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(
                child: ActionChip(
                  avatar: const Icon(Icons.visibility_off, size: 18),
                  label: const Text('Notlar gizli · göster'),
                  onPressed: () {
                    tools.hideInk = false;
                    tools.changed();
                  },
                ),
              ),
            ),
          if (ready && pane!.hasSelection)
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(child: _buildSelectionBar(pane!)),
            ),
          if (ready && pane!.hasTextSel)
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(child: _buildTextSelBar(pane!)),
            ),
          if (ready && !_snipping) _buildPagePill(pane!),
          if (_autoBars) ..._buildAutoBars(pane, ready, bookmarked),
          if (settings.floatTools && !_snipping)
            FloatingTools(
              tools: tools,
              canUndo: ready && pane!.ink.canUndo,
              canRedo: ready && pane!.ink.canRedo,
              onPen: _selectPen,
              onTool: _selectTool,
              onUndo: () => _pane?.undo(),
              onRedo: () => _pane?.redo(),
              onSnip: _startSnip,
              onAiApp: _openAi,
            ),
          if (_aiBar && !_snipping) _buildAiBar(),
          if (_snipping) ..._buildSnipLayer(),
        ],
      ),
      bottomNavigationBar:
          (_clean || _autoBars) ? null : _buildToolbar(pane),
    );
  }

  /// Kaydirirken sagda beliren sayfa baloncugu; dikey surukleyince sayfa atlar.
  Widget _buildPagePill(PdfPaneState pane) {
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (lctx, c) {
          final n = pane.pageCount;
          if (n < 2 || !c.hasBoundedHeight) return const SizedBox.shrink();
          final top = MediaQuery.paddingOf(context).top + 70;
          final span = math.max(1.0, c.maxHeight - top - 130);
          final frac = pane.currentPage / (n - 1);
          final y = top + span * frac;
          double fracAt(Offset g) {
            final box = lctx.findRenderObject() as RenderBox;
            return ((box.globalToLocal(g).dy - top) / span)
                .clamp(0.0, 1.0)
                .toDouble();
          }

          return Stack(
            children: [
              Positioned(
                right: 10,
                top: y - 17,
                child: IgnorePointer(
                  ignoring: !_pillVisible,
                  child: AnimatedOpacity(
                    opacity: _pillVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragStart: (_) {
                        _pillDrag = true;
                        _pillTimer?.cancel();
                      },
                      onVerticalDragUpdate: (d) {
                        pane.jumpToPage((fracAt(d.globalPosition) * (n - 1)).round());
                      },
                      onVerticalDragEnd: (_) {
                        _pillDrag = false;
                        _hidePillLater(900);
                      },
                      onVerticalDragCancel: () {
                        _pillDrag = false;
                        _hidePillLater(900);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xE6202226),
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: const [
                            BoxShadow(
                                color: Color(0x33000000),
                                blurRadius: 10,
                                offset: Offset(0, 3)),
                          ],
                        ),
                        child: Text(
                          '${pane.currentPage + 1} / $n',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _barBg() {
    final b = Theme.of(context).brightness;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: ColoredBox(color: surfaceFor(b).withOpacity(0.84)),
      ),
    );
  }

  PreferredSizeWidget _buildTopBar(
      PdfPaneState? pane, bool ready, bool bookmarked) {
    if (_searching && ready) return _buildSearchBar(pane!);
    final cs = Theme.of(context).colorScheme;
    return AppBar(
      flexibleSpace: _barBg(),
      automaticallyImplyLeading: false,
      leading: IconButton(
        tooltip: 'Geri',
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        onPressed: () => Navigator.maybePop(context),
      ),
      title: Text(displayName(_panes[_active].file.path),
          maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        if (ready)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            child: Material(
              color: cs.primaryContainer,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: _goToPageDialog,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    child: Text(
                      '${pane!.currentPage + 1} / ${pane!.pageCount}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: cs.onPrimaryContainer,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: 'Ara',
          icon: const Icon(Icons.search_rounded),
          onPressed: ready ? _startSearch : null,
        ),
        IconButton(
          tooltip: 'Yer imi',
          icon: Icon(bookmarked
              ? Icons.bookmark_rounded
              : Icons.bookmark_border_rounded),
          onPressed: ready ? pane!.toggleBookmark : null,
        ),
        _buildMenu(pane, ready),
      ],
    );
  }

  /// Otomatik gizleme acikken ust / alt cubuklar sayfanin ustunde kayar,
  /// boylece gizlenince sayfa yerinden oynamaz.
  List<Widget> _buildAutoBars(PdfPaneState? pane, bool ready, bool bookmarked) {
    final show = _showBars;
    final topPad = MediaQuery.paddingOf(context).top;
    final botPad = MediaQuery.paddingOf(context).bottom;
    final topH = kToolbarHeight + topPad;
    const dur = Duration(milliseconds: 180);
    return [
      AnimatedPositioned(
        duration: dur,
        curve: Curves.easeOut,
        left: 0,
        right: 0,
        height: topH,
        top: show ? 0.0 : -(topH + 12),
        child: IgnorePointer(
          ignoring: !show,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _scheduleHide(),
            child: _buildTopBar(pane, ready, bookmarked),
          ),
        ),
      ),
      AnimatedPositioned(
        duration: dur,
        curve: Curves.easeOut,
        left: 0,
        right: 0,
        bottom: show ? 0.0 : -(110 + botPad),
        child: IgnorePointer(
          ignoring: !show,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _scheduleHide(),
            child: _buildToolbar(pane),
          ),
        ),
      ),
      if (!show && !_snipping)
        Positioned(
          top: topPad + 2,
          left: 0,
          right: 0,
          child: Center(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _setBars(true),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Container(
                  width: 52,
                  height: 20,
                  decoration: BoxDecoration(
                    color: const Color(0x66000000),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.keyboard_arrow_down_rounded,
                      size: 18, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      // Bilgisayarda: fareyi ust / alt kenara goturunce menuler gelir.
      if (isDesktop && !show && !_snipping && tools.tool == Tool.hand) ...[
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 6,
          child: MouseRegion(opaque: false, onEnter: (_) => _setBars(true)),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: 6,
          child: MouseRegion(opaque: false, onEnter: (_) => _setBars(true)),
        ),
      ],
    ];
  }

  PreferredSizeWidget _buildSearchBar(PdfPaneState pane) {
    final total = pane.hits.length;
    return AppBar(
      flexibleSpace: _barBg(),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        onPressed: _stopSearch,
      ),
      title: TextField(
        controller: _searchCtl,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          border: InputBorder.none,
          hintText: pane.textLoading
              ? 'Metin hazırlanıyor…'
              : (pane.hasTextIndex
                  ? 'PDF içinde ara'
                  : 'Bu PDF\'de aranabilir yazı yok'),
        ),
        onChanged: (v) => pane.runSearch(v),
        onSubmitted: (v) {
          if (pane.searchQuery == v) {
            pane.stepHit(1);
          } else {
            pane.runSearch(v);
          }
        },
      ),
      actions: [
        if (pane.searchQuery.trim().isNotEmpty)
          Center(
            child: Text(total == 0 ? 'Yok' : '${pane.hitPos + 1}/$total'),
          ),
        IconButton(
          tooltip: 'Önceki',
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
          onPressed: total > 0 ? () => pane.stepHit(-1) : null,
        ),
        IconButton(
          tooltip: 'Sonraki',
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: total > 0 ? () => pane.stepHit(1) : null,
        ),
      ],
    );
  }

  Widget _buildTextSelBar(PdfPaneState pane) {
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(24),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Kopyala'),
              onPressed: pane.copyTextSel,
            ),
            TextButton.icon(
              icon: const Icon(Icons.border_color_rounded),
              label: const Text('Vurgula'),
              onPressed: pane.highlightTextSel,
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: pane.clearTextSel,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMenu(PdfPaneState? pane, bool ready) {
    return IconButton(
      tooltip: 'Menü',
      icon: const Icon(Icons.more_vert),
      onPressed: _openMenuSheet,
    );
  }

  void _menuAction(String v) {
    final pn = _pane;
    switch (v) {
      case 'cols':
        if (pn != null) pn.setCols(pn.cols == 1 ? 2 : 1);
        _refresh();
        break;
      case 'grid':
        _openGrid();
        break;
      case 'side':
        _scaffold.currentState?.openDrawer();
        break;
      case 'scratch':
        if (pn != null) pn.toggleScratch(pn.currentPage);
        break;
      case 'rotate':
        if (pn != null) pn.rotatePage(pn.currentPage);
        break;
      case 'split':
        if (_panes.length > 1) {
          _closePane(_active == 0 ? 1 : 0);
        } else {
          _openSplit();
        }
        break;
      case 'focus':
        _toggleFocus();
        break;
      case 'sw':
        _toggleStopwatch();
        break;
      case 'marks':
        _showMarks();
        break;
      case 'bm':
        _showBookmarks();
        break;
      case 'hide':
        tools.hideInk = !tools.hideInk;
        tools.changed();
        break;
      case 'theme':
        settings.setTheme((settings.themeMode + 1) % 3);
        setState(() {});
        tools.changed();
        break;
      case 'read':
        _chooseReadMode();
        break;
      case 'rot':
        _toggleRotLock();
        break;
      case 'top':
        _toggleOnTop();
        break;
      case 'clean':
        _setClean(true);
        break;
      case 'palm':
        settings.palmGuard = !settings.palmGuard;
        settings.save();
        _refresh();
        break;
      case 'clear':
        _clearPage();
        break;
      case 'search':
        _startSearch();
        break;
      case 'export':
        _export();
        break;
      case 'snip':
        _startSnip();
        break;
      case 'autohide':
        _toggleAutoHide();
        break;
      case 'hidetime':
        _cycleHideTime();
        break;
      case 'ai':
        _openAiSheet();
        break;
      case 'float':
        _toggleFloat();
        break;
    }
  }

  /// Modern, koyu, yuvarlak kose menu paneli (ikon + etiket karolari).
  void _openMenuSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x66000000),
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (sheetCtx) {
        return StatefulBuilder(builder: (ctx, setSheet) {
          final pane = _pane;
          final ready = pane != null && pane.ready;
          final p = ready ? pane!.currentPage : 0;

          void act(String v, {bool keepOpen = false}) {
            if (!keepOpen) Navigator.pop(sheetCtx);
            _menuAction(v);
            if (keepOpen) setSheet(() {});
          }

          Widget tile(String v, IconData icon, String label,
                  {bool active = false, bool keepOpen = false}) =>
              _MenuTile(
                icon: icon,
                label: label,
                active: active,
                onTap: () => act(v, keepOpen: keepOpen),
              );

          Widget grid(List<Widget> t) => GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 0.95,
                padding: EdgeInsets.zero,
                children: t,
              );

          Widget label(String t) => Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 0, 8),
                child: Text(
                  t,
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w600,
                    color: Color(0x80FFFFFF),
                  ),
                ),
              );

          Widget chip(String t, VoidCallback f) => ActionChip(
                label: Text(t, style: const TextStyle(fontSize: 12.5)),
                onPressed: f,
                visualDensity: VisualDensity.compact,
                side: BorderSide.none,
                backgroundColor: const Color(0x1FFFFFFF),
              );

          Widget zoomCard(PdfPaneState pn) => AnimatedBuilder(
                animation: pn.zoomListenable,
                builder: (_, __) {
                  final z = pn.zoom.clamp(minScale, 3.0).toDouble();
                  return Container(
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
                    decoration: BoxDecoration(
                      color: const Color(0x14FFFFFF),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Küçült',
                              icon: const Icon(Icons.remove),
                              onPressed: () => pn.zoomBy(1 / 1.25),
                            ),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Sayfa boyutu  %${(pn.zoom * 100).round()}',
                                    style: const TextStyle(
                                        fontSize: 12.5, color: Colors.white70),
                                  ),
                                  Slider(
                                    value: z,
                                    min: minScale,
                                    max: 3.0,
                                    onChanged: (v) => pn.setZoom(v),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Büyüt',
                              icon: const Icon(Icons.add),
                              onPressed: () => pn.zoomBy(1.25),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            chip('Genişliğe sığdır', pn.fitWidth),
                            chip('Tüm sayfa', pn.fitPage),
                            chip('%50', () => pn.setZoom(0.5)),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              );

          return Theme(
            data: ThemeData(
              brightness: Brightness.dark,
              useMaterial3: true,
              colorSchemeSeed: const Color(0xFF4C8DF6),
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: Material(
                    color: const Color(0xF21C1D21),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(ctx).height * 0.82,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: const Color(0x33FFFFFF),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            if (ready) zoomCard(pane!),
                            if (ready) ...[
                              label('GEZİN'),
                              grid([
                                tile('grid', Icons.grid_view_rounded, 'Önizleme'),
                                tile('side', Icons.view_sidebar_outlined,
                                    'Sayfa listesi'),
                                tile('search', Icons.search_rounded, 'Ara'),
                                tile('bm', Icons.bookmarks_outlined, 'Yer imleri'),
                                tile('marks', Icons.checklist, 'İşaretlerim'),
                                tile('snip', Icons.crop_rounded, 'Alıntı'),
                                tile('export', Icons.ios_share, 'Dışa aktar'),
                                tile('ai', Icons.auto_awesome_rounded, 'Yapay zekâ'),
                              ]),
                              label('SAYFA'),
                              grid([
                                tile(
                                    'cols',
                                    pane!.cols == 1
                                        ? Icons.view_column_outlined
                                        : Icons.view_agenda_outlined,
                                    pane!.cols == 1 ? 'İki sayfa' : 'Tek sayfa',
                                    active: pane!.cols != 1,
                                    keepOpen: true),
                                tile('rotate', Icons.rotate_right, 'Döndür'),
                                tile(
                                    'scratch',
                                    Icons.note_add_outlined,
                                    'Not sayfası',
                                    active: pane!.ink.openScratch.contains(p)),
                                tile('clear', Icons.delete_sweep_outlined,
                                    'Temizle'),
                              ]),
                            ],
                            label('GÖRÜNÜM'),
                            grid([
                              tile(
                                  'hide',
                                  tools.hideInk
                                      ? Icons.visibility
                                      : Icons.visibility_off_outlined,
                                  tools.hideInk ? 'Notları göster' : 'Notları gizle',
                                  active: tools.hideInk,
                                  keepOpen: true),
                              tile('theme', Icons.dark_mode_outlined,
                                  'Tema: ${themeNames[settings.themeMode]}',
                                  keepOpen: true),
                              tile('read', Icons.contrast,
                                  'Okuma: ${readModeNames[settings.readMode]}'),
                              tile('clean', Icons.fullscreen, 'Sade mod'),
                              tile('focus', Icons.center_focus_strong_outlined,
                                  'Odak modu',
                                  active: _focus != null),
                              tile('split', Icons.vertical_split_outlined,
                                  'Bölünmüş ekran',
                                  active: _panes.length > 1),
                              tile('sw', Icons.timer_outlined, 'Kronometre',
                                  active: _swVisible),
                            ]),
                            label('AYARLAR'),
                            grid([
                              tile('autohide', Icons.unfold_less,
                                  'Menüyü otomatik gizle',
                                  active: settings.autoHideBars, keepOpen: true),
                              if (settings.autoHideBars)
                                tile('hidetime', Icons.hourglass_bottom,
                                    'Gizlenme: ${settings.barHideSecs} sn',
                                    keepOpen: true),
                              tile('float', Icons.widgets_outlined,
                                  'Yüzen araçlar',
                                  active: settings.floatTools, keepOpen: true),
                              if (!isDesktop)
                                tile('palm', Icons.back_hand_outlined,
                                    'Avuç koruması',
                                    active: settings.palmGuard, keepOpen: true),
                              if (!isDesktop)
                                tile(
                                    'rot',
                                    _rotLocked
                                        ? Icons.screen_lock_rotation
                                        : Icons.screen_rotation,
                                    'Dönme kilidi',
                                    active: _rotLocked,
                                    keepOpen: true),
                              if (Platform.isWindows)
                                tile('top', Icons.push_pin_outlined, 'Hep üstte',
                                    active: _onTop, keepOpen: true),
                            ]),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        });
      },
    );
  }

  Widget _paneView(int i) {
    final spec = _panes[i];
    final pane = PdfPane(
      key: spec.key,
      file: spec.file,
      tools: tools,
      initialPage: spec.initialPage,
      onActivate: () {
        if (_active != i) setState(() => _active = i);
      },
      onChanged: _refresh,
      onTouch: _onPaneTouch,
      onDoubleTap: _onDoubleTap,
    );
    if (_panes.length == 1) return pane;
    final st = spec.key.currentState;
    final active = i == _active;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: active ? const Color(0xFF3B6EA8) : Colors.transparent,
          width: 2,
        ),
      ),
      child: Column(
        children: [
          Container(
            height: 30,
            color: active ? const Color(0xFFDCE6F2) : const Color(0xFFEEEEEE),
            padding: const EdgeInsets.only(left: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${displayName(spec.file.path)}'
                    '${st != null && st.ready ? '  ·  ${st.currentPage + 1}/${st.pageCount}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => _closePane(i),
                ),
              ],
            ),
          ),
          Expanded(child: pane),
        ],
      ),
    );
  }

  Widget _buildPanes() {
    if (_panes.length == 1) return _paneView(0);
    return LayoutBuilder(builder: (ctx, c) {
      final horizontal = c.maxWidth >= c.maxHeight;
      const bar = 14.0;
      final total = (horizontal ? c.maxWidth : c.maxHeight) - bar;
      final first = (total * _split).clamp(80.0, total - 80.0).toDouble();
      final divider = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (d) {
          final delta = horizontal ? d.delta.dx : d.delta.dy;
          setState(() {
            _split = ((first + delta) / total).clamp(0.15, 0.85).toDouble();
          });
        },
        child: Container(
          width: horizontal ? bar : null,
          height: horizontal ? null : bar,
          color: const Color(0xFFBDBDBD),
          child: Center(
            child: Container(
              width: horizontal ? 4 : 36,
              height: horizontal ? 36 : 4,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      );
      final children = <Widget>[
        SizedBox(
          width: horizontal ? first : null,
          height: horizontal ? null : first,
          child: _paneView(0),
        ),
        divider,
        Expanded(child: _paneView(1)),
      ];
      return horizontal ? Row(children: children) : Column(children: children);
    });
  }

  Widget _buildFocus() {
    return LayoutBuilder(builder: (ctx, c) {
      var r = _focus!;
      if (r == Rect.zero) {
        r = Rect.fromCenter(
            center: Offset(c.maxWidth / 2, c.maxHeight / 2),
            width: c.maxWidth * 0.8,
            height: c.maxHeight * 0.3);
        _focus = r;
      }
      const minSize = 60.0;
      void update(Rect n) {
        var nr = Rect.fromLTRB(
          n.left.clamp(0.0, c.maxWidth - minSize).toDouble(),
          n.top.clamp(0.0, c.maxHeight - minSize).toDouble(),
          n.right.clamp(minSize, c.maxWidth).toDouble(),
          n.bottom.clamp(minSize, c.maxHeight).toDouble(),
        );
        if (nr.width < minSize) nr = Rect.fromLTWH(nr.left, nr.top, minSize, nr.height);
        if (nr.height < minSize) nr = Rect.fromLTWH(nr.left, nr.top, nr.width, minSize);
        setState(() => _focus = nr);
      }

      Widget corner(Alignment a) {
        final pos = a.withinRect(r);
        return Positioned(
          left: pos.dx - 16,
          top: pos.dy - 16,
          width: 32,
          height: 32,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (d) {
              final f = _focus!;
              update(Rect.fromLTRB(
                a.x < 0 ? f.left + d.delta.dx : f.left,
                a.y < 0 ? f.top + d.delta.dy : f.top,
                a.x > 0 ? f.right + d.delta.dx : f.right,
                a.y > 0 ? f.bottom + d.delta.dy : f.bottom,
              ));
            },
            child: Center(
              child: Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF3B6EA8), width: 3),
                ),
              ),
            ),
          ),
        );
      }

      return Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _FocusPainter(r, _focusDark),
              ),
            ),
          ),
          corner(Alignment.topLeft),
          corner(Alignment.topRight),
          corner(Alignment.bottomLeft),
          corner(Alignment.bottomRight),
          Positioned(
            left: r.center.dx - 66,
            top: (r.top - 40).clamp(0.0, c.maxHeight - 36).toDouble(),
            width: 132,
            height: 34,
            child: Material(
              color: const Color(0xFF3B6EA8),
              borderRadius: BorderRadius.circular(17),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) => update(_focus!.shift(d.delta)),
                    child: const Padding(
                      padding: EdgeInsets.all(5),
                      child: Icon(Icons.open_with, color: Colors.white, size: 20),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _focusDark = !_focusDark),
                    child: const Padding(
                      padding: EdgeInsets.all(5),
                      child: Icon(Icons.contrast, color: Colors.white, size: 20),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _focus = null),
                    child: const Padding(
                      padding: EdgeInsets.all(5),
                      child: Icon(Icons.close_rounded, color: Colors.white, size: 20),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildStopwatch() {
    final s = _sw.elapsed.inSeconds;
    final text = s >= 3600
        ? '${s ~/ 3600}:${((s % 3600) ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}'
        : '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
    return GestureDetector(
      onTap: () => setState(() => _sw.isRunning ? _sw.stop() : _sw.start()),
      onLongPress: () {
        setState(() => _sw.reset());
        _toast('Kronometre sıfırlandı');
      },
      child: Material(
        color: _sw.isRunning ? const Color(0xDD3B6EA8) : const Color(0xDD757575),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_sw.isRunning ? Icons.timer_outlined : Icons.pause,
                  color: Colors.white, size: 18),
              const SizedBox(width: 6),
              Text(text,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionBar(PdfPaneState pane) {
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(24),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Kopyala'),
              onPressed: pane.copySelection,
            ),
            TextButton.icon(
              icon: const Icon(Icons.delete_outline),
              label: const Text('Sil'),
              onPressed: pane.deleteSelection,
            ),
            TextButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('Tamam'),
              onPressed: pane.commitSelection,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(PdfPaneState? pane) {
    final cs = Theme.of(context).colorScheme;
    final ready = pane != null && pane!.ready;
    Widget btn({
      required bool selected,
      required Widget icon,
      required String tip,
      required VoidCallback onTap,
    }) {
      return IconButton(
        tooltip: tip,
        isSelected: selected,
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          backgroundColor: selected ? cs.primaryContainer : null,
          foregroundColor: selected ? cs.primary : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          minimumSize: const Size(44, 44),
        ),
        icon: icon,
        onPressed: onTap,
      );
    }

    Widget divider() => Container(
          width: 1,
          height: 24,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color: cs.outlineVariant,
        );

    final t = tools.tool;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Glass(
              radius: 30,
              opacity: 0.96,
              child: SizedBox(
                height: 60,
                child: Center(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  btn(
                    selected: t == Tool.hand,
                    icon: const Icon(Icons.pan_tool_alt_rounded),
                    tip: 'Kaydır',
                    onTap: () => tools.setTool(Tool.hand),
                  ),
                  for (var i = 0; i < 3; i++)
                    btn(
                      selected: t == Tool.pen && tools.penSlot == i,
                      icon: Icon(Icons.edit_rounded, color: Color(settings.pens[i].color)),
                      tip: 'Kalem ${i + 1}',
                      onTap: () => _selectPen(i),
                    ),
                  btn(
                    selected: t == Tool.highlighter,
                    icon: Icon(Icons.border_color_rounded,
                        color: Color(settings.hlColor | 0xFF000000)),
                    tip: 'Fosforlu',
                    onTap: () => _selectTool(Tool.highlighter),
                  ),
                  btn(
                    selected: t == Tool.eraser,
                    icon: eraserIcon(settings.eraserWhole),
                    tip: settings.eraserWhole
                        ? 'Silgi 2 (tek dokunuşta sil) · tekrar dokun: ayarlar'
                        : 'Silgi 1 (parça parça) · tekrar dokun: ayarlar',
                    onTap: () => _selectTool(Tool.eraser),
                  ),
                  btn(
                    selected: t == Tool.lasso,
                    icon: const Icon(Icons.gesture_rounded),
                    tip: 'Seç (kement)',
                    onTap: () => _selectTool(Tool.lasso),
                  ),
                  btn(
                    selected: t == Tool.mark,
                    icon: Icon(markIcons[tools.markType],
                        color: markColors[tools.markType]),
                    tip: 'Soru işareti',
                    onTap: () => _selectTool(Tool.mark),
                  ),
                  // İşaret modunda tür dört dokunuşla değişir, kutu açmaya gerek yok.
                  if (t == Tool.mark)
                    for (var i = 0; i < 4; i++)
                      btn(
                        selected: tools.markType == i,
                        icon: Icon(markIcons[i], color: markColors[i]),
                        tip: markNames[i],
                        onTap: () {
                          tools.markType = i;
                          tools.changed();
                        },
                      ),
                  btn(
                    selected: t == Tool.textBox,
                    icon: const Icon(Icons.text_fields_rounded),
                    tip: 'Yazı kutusu',
                    onTap: () => _selectTool(Tool.textBox),
                  ),
                  btn(
                    selected: t == Tool.select,
                    icon: const Icon(Icons.subject_rounded),
                    tip: 'Metin seç / kopyala',
                    onTap: () => _selectTool(Tool.select),
                  ),
                  btn(
                    selected: _snipping,
                    icon: const Icon(Icons.crop_rounded),
                    tip: 'Ekran alıntısı (panoya kopyala)',
                    onTap: _startSnip,
                  ),
                  btn(
                    selected: false,
                    icon: const Icon(Icons.auto_awesome_rounded),
                    tip: 'Gemini · Claude · ChatGPT',
                    onTap: _openAiSheet,
                  ),
                  divider(),
                  IconButton(
                    tooltip: 'Geri al',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.undo_rounded),
                    onPressed: ready && pane!.ink.canUndo ? pane!.undo : null,
                  ),
                  IconButton(
                    tooltip: 'İleri al',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.redo_rounded),
                    onPressed: ready && pane!.ink.canRedo ? pane!.redo : null,
                  ),
                  divider(),
                  IconButton(
                    tooltip: 'Uzaklaştır',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.zoom_out_rounded),
                    onPressed: ready ? () => pane!.zoomBy(1 / 1.3) : null,
                  ),
                  IconButton(
                    tooltip: 'Yakınlaştır',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.zoom_in_rounded),
                    onPressed: ready ? () => pane!.zoomBy(1.3) : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  ),
),
);
  }
}

// ------------------------------------------------------------ alinti boyasi

class _SnipPainter extends CustomPainter {
  _SnipPainter(this.rect);
  final Rect? rect;

  @override
  void paint(Canvas canvas, Size size) {
    final dim = Paint()..color = const Color(0x77000000);
    final r = rect;
    if (r == null) {
      canvas.drawRect(Offset.zero & size, dim);
      return;
    }
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(r);
    canvas.drawPath(path, dim);
    canvas.drawRect(
        r,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_SnipPainter old) => old.rect != rect;
}

// ------------------------------------------------------------ odak boyasi

class _FocusPainter extends CustomPainter {
  _FocusPainter(this.rect, this.dark);
  final Rect rect;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(rect);
    canvas.drawPath(
        path, Paint()..color = dark ? const Color(0xF0000000) : Colors.white);
    canvas.drawRect(
        rect,
        Paint()
          ..color = const Color(0xFF3B6EA8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_FocusPainter old) => old.rect != rect || old.dark != dark;
}

// ------------------------------------------------------- kucuk sayfa resmi

class _Thumb extends StatefulWidget {
  const _Thumb({required this.pane, required this.index, required this.onTap});
  final PdfPaneState pane;
  final int index;
  final VoidCallback onTap;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    widget.pane.thumb(widget.index).then((b) {
      if (mounted && b != null) setState(() => _bytes = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pane = widget.pane;
    final i = widget.index;
    final current = pane.currentPage == i;
    final notes = pane.ink.hasNotes(i);
    final bm = pane.ink.bookmarks.contains(i);
    return GestureDetector(
      onTap: widget.onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: AspectRatio(
              aspectRatio: pane.pageAspect(i),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(
                    color: current ? const Color(0xFF3B6EA8) : Colors.black12,
                    width: current ? 3 : 1,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_bytes != null)
                      RotatedBox(
                        quarterTurns: pane.rotationOf(i),
                        child: Image.memory(_bytes!, fit: BoxFit.fill),
                      ),
                    if (bm)
                      const Positioned(
                        top: 2,
                        left: 2,
                        child: Icon(Icons.bookmark, color: Color(0xFFD32F2F), size: 18),
                      ),
                    if (notes)
                      const Positioned(
                        top: 2,
                        right: 2,
                        child: Icon(Icons.edit_note, color: Color(0xFF3B6EA8), size: 20),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text('${i + 1}',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: current ? FontWeight.bold : FontWeight.normal)),
        ],
      ),
    );
  }
}

/// Onizleme: tum sayfalar buyuk kartlar halinde (Samsung onizlemesi gibi).
/// Acik olan sayfa mavi cerceveli; dokunulan sayfaya gider.
class _GridPage extends StatefulWidget {
  const _GridPage({required this.pane});
  final PdfPaneState pane;

  @override
  State<_GridPage> createState() => _GridPageState();
}

class _GridPageState extends State<_GridPage> {
  ScrollController? _sc;

  @override
  void dispose() {
    _sc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF1B1B1F);
    final pane = widget.pane;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Önizleme'),
      ),
      body: LayoutBuilder(
        builder: (ctx, c) {
          const pad = 12.0, gap = 12.0, aspect = 0.72;
          final cols = math.max(2, ((c.maxWidth - pad * 2) / 230).floor());
          final tw = (c.maxWidth - pad * 2 - (cols - 1) * gap) / cols;
          final th = tw / aspect;
          // Acilista acik olan sayfanin satirina kaydir.
          _sc ??= ScrollController(
            initialScrollOffset:
                math.max(0.0, (pane.currentPage ~/ cols) * (th + gap) - th * 0.3),
          );
          return GridView.builder(
            controller: _sc,
            padding: const EdgeInsets.all(pad),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              childAspectRatio: aspect,
              mainAxisSpacing: gap,
              crossAxisSpacing: gap,
            ),
            itemCount: pane.pageCount,
            itemBuilder: (ctx, i) => _PreviewCard(
              pane: pane,
              index: i,
              onTap: () => Navigator.pop(ctx, i),
            ),
          );
        },
      ),
    );
  }
}

class _PreviewCard extends StatefulWidget {
  const _PreviewCard(
      {required this.pane, required this.index, required this.onTap});
  final PdfPaneState pane;
  final int index;
  final VoidCallback onTap;

  @override
  State<_PreviewCard> createState() => _PreviewCardState();
}

class _PreviewCardState extends State<_PreviewCard> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    widget.pane.thumb(widget.index).then((b) {
      if (mounted && b != null) setState(() => _bytes = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pane = widget.pane;
    final i = widget.index;
    final current = pane.currentPage == i;
    final notes = pane.ink.hasNotes(i);
    final bm = pane.ink.bookmarks.contains(i);
    const blue = Color(0xFF3B6EA8);
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B30),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: current ? const Color(0xFF4C8DF6) : const Color(0xFF3A3A40),
            width: current ? 3 : 1.5,
          ),
        ),
        child: Stack(
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: pane.pageAspect(i),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ColoredBox(
                    color: Colors.white,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_bytes != null)
                          RotatedBox(
                            quarterTurns: pane.rotationOf(i),
                            child: Image.memory(_bytes!, fit: BoxFit.fill),
                          ),
                        if (bm)
                          const Positioned(
                            top: 2,
                            left: 2,
                            child: Icon(Icons.bookmark,
                                color: Color(0xFFD32F2F), size: 20),
                          ),
                        if (notes)
                          const Positioned(
                            top: 2,
                            right: 2,
                            child: Icon(Icons.edit_note, color: blue, size: 22),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: current ? const Color(0xFF4C8DF6) : const Color(0xCC000000),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${i + 1}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideBar extends StatelessWidget {
  const _SideBar({required this.pane});
  final PdfPaneState pane;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      width: 170,
      child: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: pane.pageCount,
          itemBuilder: (ctx, i) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              height: 190,
              child: _Thumb(
                pane: pane,
                index: i,
                onTap: () {
                  Navigator.pop(ctx);
                  pane.jumpToPage(i);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot(
      {required this.color, required this.selected, this.size = 32});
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

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    final fg = active ? const Color(0xFF8AB4FF) : Colors.white;
    return Material(
      color: active ? const Color(0x334C8DF6) : const Color(0x14FFFFFF),
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: fg),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.15,
                  color: active ? fg : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
