import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'ink.dart';
import 'storage.dart';

/// Bir PDF'in notlari. Ayni PDF iki panelde acilirsa ayni oturumu paylasir.
class DocSession extends ChangeNotifier {
  DocSession._(this.pdf, this.notesFile, this.ink);

  final File pdf;
  final File notesFile;
  final InkDoc ink;
  int rev = 0;
  int _refs = 0;
  Timer? _timer;
  bool _dirty = false;

  static final Set<DocSession> _live = {};
  static bool _observing = false;

  /// Bekleyen kayitlari hemen yazar (uygulama arka plana giderken).
  static void flushAll() {
    for (final s in _live.toList()) {
      if (s._dirty) {
        s._timer?.cancel();
        s.saveNow();
      }
    }
  }

  static final Map<String, Future<DocSession>> _cache = {};

  static Future<DocSession> open(File pdf) async {
    final f = _cache.putIfAbsent(pdf.path, () async {
      final nf = await notesFileFor(pdf);
      final ink = await InkDoc.load(nf);
      return DocSession._(pdf, nf, ink);
    });
    final s = await f;
    s._refs++;
    _live.add(s);
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(_Flusher());
    }
    return s;
  }

  void release() {
    _refs--;
    if (_refs <= 0) {
      _cache.remove(pdf.path);
      _live.remove(this);
      _timer?.cancel();
      saveNow();
    }
  }

  /// Notlar degisti: tum panelleri yenile ve kaydet.
  void changed() {
    rev++;
    _dirty = true;
    notifyListeners();
    _timer?.cancel();
    // Her vurusta diske yazmak pil yer: 3 sn bekle; uygulama arka plana
    // giderken ya da kapanirken zaten hemen kaydedilir.
    _timer = Timer(const Duration(seconds: 3), saveNow);
  }

  void saveNow() {
    _dirty = false;
    ink.save(notesFile);
  }
}

class _Flusher with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) DocSession.flushAll();
  }
}
