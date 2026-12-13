import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path_provider/path_provider.dart';

/// Tema degisince MaterialApp'i yeniden cizdirmek icin.
final ValueNotifier<int> themeRev = ValueNotifier<int>(0);

const themeNames = <String>['Sistem', 'Açık', 'Koyu'];

class PenPreset {
  PenPreset(this.color, this.sizeIdx);
  int color;
  int sizeIdx;
}

/// Uygulama genelindeki ayarlar (kalemler, silgi, okuma modu...).
class AppSettings {
  List<PenPreset> pens = [
    PenPreset(0xFF111111, 1),
    PenPreset(0xFF1E4FD8, 1),
    PenPreset(0xFFD32F2F, 1),
  ];
  int hlColor = 0x66FFEB3B;
  int hlSizeIdx = 1;
  int eraserSizeIdx = 1;
  bool eraserWhole = false;

  /// 0 = normal, 1 = sepya, 2 = karanlik
  int readMode = 0;

  /// Uygulama temasi: 0 = sistem, 1 = acik, 2 = koyu.
  int themeMode = 0;
  bool palmGuard = true;

  /// Fosforlu kalem yazinin uzerinden gecince kelimelere oturur.
  bool smartHl = true;

  /// Ust / alt cubuklar dokununca ve bir sure sonra kendiliginden kapanir.
  bool autoHideBars = true;

  /// Hic dokunulmazsa menuler kac saniye sonra kapansin (5 / 10 / 20 / 40).
  int barHideSecs = 10;

  /// Tasinabilir kucuk arac cubugu. Konum 0..1 arasi oran (bos alana gore).
  bool floatTools = true;
  bool floatCollapsed = false;
  double floatX = 0.98;
  double floatY = 0.35;

  File? _file;

  Future<void> load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/settings.json');
      if (!await _file!.exists()) return;
      final j = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
      final pl = j['pens'] as List?;
      if (pl != null && pl.length == 3) {
        pens = pl.map((e) {
          final m = e as Map<String, dynamic>;
          return PenPreset((m['c'] as num).toInt(), (m['s'] as num).toInt());
        }).toList();
      }
      hlColor = (j['hlColor'] as num?)?.toInt() ?? hlColor;
      hlSizeIdx = (j['hlSize'] as num?)?.toInt() ?? hlSizeIdx;
      eraserSizeIdx = (j['eraserSize'] as num?)?.toInt() ?? eraserSizeIdx;
      eraserWhole = j['eraserWhole'] == true;
      readMode = (j['readMode'] as num?)?.toInt() ?? readMode;
      themeMode = (j['themeMode'] as num?)?.toInt() ?? themeMode;
      if (themeMode < 0 || themeMode > 2) themeMode = 0;
      palmGuard = j['palmGuard'] != false;
      smartHl = j['smartHl'] != false;
      autoHideBars = j['autoHideBars'] != false;
      barHideSecs = (j['barHideSecs'] as num?)?.toInt() ?? barHideSecs;
      if (barHideSecs < 3) barHideSecs = 10;
      floatTools = j['floatTools'] != false;
      floatCollapsed = j['floatCollapsed'] == true;
      floatX = (j['floatX'] as num?)?.toDouble() ?? floatX;
      floatY = (j['floatY'] as num?)?.toDouble() ?? floatY;
    } catch (_) {}
  }

  /// Temayi degistirir. Koyu secilince PDF sayfalari da kararir, acik secilince
  /// (karanlik okuma modundaysa) normale doner.
  void setTheme(int m) {
    themeMode = m;
    if (m == 2) {
      readMode = 2;
    } else if (m == 1 && readMode == 2) {
      readMode = 0;
    }
    save();
    themeRev.value++;
  }

  Future<void> save() async {
    final f = _file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({
        'pens': pens.map((p) => {'c': p.color, 's': p.sizeIdx}).toList(),
        'hlColor': hlColor,
        'hlSize': hlSizeIdx,
        'eraserSize': eraserSizeIdx,
        'eraserWhole': eraserWhole,
        'readMode': readMode,
        'themeMode': themeMode,
        'palmGuard': palmGuard,
        'smartHl': smartHl,
        'autoHideBars': autoHideBars,
        'barHideSecs': barHideSecs,
        'floatTools': floatTools,
        'floatCollapsed': floatCollapsed,
        'floatX': floatX,
        'floatY': floatY,
      }));
    } catch (_) {}
  }
}

final settings = AppSettings();
