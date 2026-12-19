import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ai.dart';
import 'settings.dart';
import 'tools.dart';

/// Silgi simgesi; kosedeki rakam silgi modunu gosterir:
/// 1 = parca parca siler, 2 = tek dokunusta tum cizgiyi siler.
Widget eraserIcon(bool whole, {Color? color}) {
  return Stack(
    clipBehavior: Clip.none,
    alignment: Alignment.center,
    children: [
      Icon(Icons.cleaning_services_outlined, color: color),
      Positioned(
        right: -4,
        bottom: -3,
        child: Container(
          width: 13,
          height: 13,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFF3B6EA8),
            shape: BoxShape.circle,
          ),
          child: Text(
            whole ? '2' : '1',
            style: const TextStyle(
              fontSize: 9,
              height: 1,
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    ],
  );
}

/// Ekranda serbestce tasinabilen kucuk arac cubugu: kaydir, kalem, silgi, ekran
/// alintisi ve acilir "yapay zeka kisayollari" bolmesi.
/// Ustundeki tutamaktan surukle; tutamaga dokunursan daralir / acilir.
/// Bir Stack'in cocugu olmali (Positioned.fill dondurur).
class FloatingTools extends StatefulWidget {
  const FloatingTools({
    super.key,
    required this.tools,
    required this.canUndo,
    required this.canRedo,
    required this.onPen,
    required this.onTool,
    required this.onUndo,
    required this.onRedo,
    required this.onSnip,
    required this.onAiApp,
  });

  final ToolState tools;
  final bool canUndo;
  final bool canRedo;
  final void Function(int slot) onPen;
  final void Function(Tool t) onTool;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onSnip;
  final void Function(AiApp app) onAiApp;

  @override
  State<FloatingTools> createState() => _FloatingToolsState();
}

class _FloatingToolsState extends State<FloatingTools> {
  static const double _btnH = 38;
  static const double _gripH = 26;
  static const double _w = 44;

  /// Yapay zeka kisayollari bolmesi acik mi (varsayilan kapali).
  bool _aiOpen = false;

  double _frac(double v) => v < 0 ? 0.0 : (v > 1 ? 1.0 : v);

  void _drag(Offset delta, double areaW, double areaH, double w, double h) {
    final freeW = math.max(1.0, areaW - w);
    final freeH = math.max(1.0, areaH - h);
    setState(() {
      settings.floatX = _frac(settings.floatX + delta.dx / freeW);
      settings.floatY = _frac(settings.floatY + delta.dy / freeH);
    });
  }

  void _toggleCollapsed() {
    setState(() => settings.floatCollapsed = !settings.floatCollapsed);
    settings.save();
  }

  IconData _toolIcon(Tool t) {
    switch (t) {
      case Tool.pen:
        return Icons.edit_rounded;
      case Tool.highlighter:
        return Icons.border_color_rounded;
      case Tool.eraser:
        return Icons.cleaning_services_outlined;
      case Tool.lasso:
        return Icons.gesture_rounded;
      case Tool.textBox:
        return Icons.text_fields_rounded;
      case Tool.select:
        return Icons.subject_rounded;
      case Tool.mark:
        return Icons.check_circle_outline;
      case Tool.hand:
        return Icons.pan_tool_alt_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (ctx, c) {
          final collapsed = settings.floatCollapsed;
          // kaydir, kalem, silgi, alinti, yapay zeka dugmesi (+ acikken 3 kisayol)
          final count = 5 + (_aiOpen ? 3 : 0);
          final fullH = _gripH + count * _btnH + 8;
          final maxH = math.max(60.0, c.maxHeight - 8);
          final h = collapsed ? 44.0 : math.min(fullH, maxH);
          const w = _w;
          final left = _frac(settings.floatX) * math.max(0.0, c.maxWidth - w);
          final top = _frac(settings.floatY) * math.max(0.0, c.maxHeight - h);
          return Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                width: w,
                height: h,
                child: _panel(collapsed, c.maxWidth, c.maxHeight, w, h),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _panel(bool collapsed, double areaW, double areaH, double w, double h) {
    final cs = Theme.of(context).colorScheme;
    final t = widget.tools.tool;

    if (collapsed) {
      final penColor = Color(settings.pens[widget.tools.penSlot].color);
      return Material(
        elevation: 6,
        color: cs.surface,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) => _drag(d.delta, areaW, areaH, w, h),
          onPanEnd: (_) => settings.save(),
          onTap: _toggleCollapsed,
          child: Center(
            child: Icon(
              _toolIcon(t),
              color: t == Tool.pen ? penColor : cs.primary,
            ),
          ),
        ),
      );
    }

    Widget btn({
      required Widget icon,
      required bool selected,
      required String tip,
      required VoidCallback? onTap,
    }) {
      return SizedBox(
        width: _w,
        height: _btnH,
        child: IconButton(
          tooltip: tip,
          iconSize: 22,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(36, 34),
            backgroundColor: selected ? cs.primaryContainer : null,
            foregroundColor: selected ? cs.primary : null,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          icon: icon,
          onPressed: onTap,
        ),
      );
    }

    Widget aiBtn(AiApp a, String letter) {
      return btn(
        selected: false,
        icon: CircleAvatar(
          radius: 11,
          backgroundColor: a.color,
          child: Text(
            letter,
            style: const TextStyle(
              fontSize: 11,
              height: 1,
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        tip: a.label,
        onTap: () => widget.onAiApp(a),
      );
    }

    final slot = widget.tools.penSlot;
    return Material(
      elevation: 10,
      shadowColor: const Color(0x66000000),
      color: cs.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (d) => _drag(d.delta, areaW, areaH, w, h),
            onPanEnd: (_) => settings.save(),
            onTap: _toggleCollapsed,
            child: SizedBox(
              width: _w,
              height: _gripH,
              child: Icon(Icons.drag_handle, size: 20, color: cs.outline),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  btn(
                    selected: t == Tool.hand,
                    icon: const Icon(Icons.pan_tool_alt_rounded),
                    tip: 'Kaydır',
                    onTap: () => widget.onTool(Tool.hand),
                  ),
                  btn(
                    selected: t == Tool.pen,
                    icon: Icon(Icons.edit_rounded, color: Color(settings.pens[slot].color)),
                    tip: 'Kalem ${slot + 1}',
                    onTap: () => widget.onPen(slot),
                  ),
                  btn(
                    selected: t == Tool.eraser,
                    icon: eraserIcon(settings.eraserWhole),
                    tip: settings.eraserWhole
                        ? 'Silgi 2 (tek dokunuşta sil)'
                        : 'Silgi 1 (parça parça)',
                    onTap: () => widget.onTool(Tool.eraser),
                  ),
                  btn(
                    selected: false,
                    icon: const Icon(Icons.crop_rounded),
                    tip: 'Ekran alıntısı (panoya kopyala)',
                    onTap: widget.onSnip,
                  ),
                  btn(
                    selected: _aiOpen,
                    icon: const Icon(Icons.auto_awesome_rounded),
                    tip: 'Yapay zekâ kısayolları',
                    onTap: () => setState(() => _aiOpen = !_aiOpen),
                  ),
                  if (_aiOpen) ...[
                    aiBtn(AiApp.gemini, 'G'),
                    aiBtn(AiApp.claude, 'C'),
                    aiBtn(AiApp.chatgpt, 'O'),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
