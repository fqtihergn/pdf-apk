import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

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

  static final Map<String, Future<DocSession>> _cache = {};

  static Future<DocSession> open(File pdf) async {
    final f = _cache.putIfAbsent(pdf.path, () async {
      final nf = await notesFileFor(pdf);
      final ink = await InkDoc.load(nf);
      return DocSession._(pdf, nf, ink);
    });
    final s = await f;
    s._refs++;
    return s;
  }

  void release() {
    _refs--;
    if (_refs <= 0) {
      _cache.remove(pdf.path);
      _timer?.cancel();
      saveNow();
    }
  }

  /// Notlar degisti: tum panelleri yenile ve kaydet.
  void changed() {
    rev++;
    notifyListeners();
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 700), saveNow);
  }

  void saveNow() {
    ink.save(notesFile);
  }
}
