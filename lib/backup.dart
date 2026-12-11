import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Otomatik yedek: notlar, ayarlar ve klasor bilgisi gunluk olarak
/// uygulama klasorundeki backups/ altina kopyalanir (son 7 gun tutulur).
/// PDF dosyalarinin kendisi yedeklenmez (orijinalleri sende).
class BackupInfo {
  BackupInfo(this.dir, this.name, this.files);
  final Directory dir;
  final String name;
  final int files;
}

Future<Directory> backupRoot() async {
  final base = await getApplicationSupportDirectory();
  final d = Directory('${base.path}/backups');
  await d.create(recursive: true);
  return d;
}

String _today() {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${n.year}-${two(n.month)}-${two(n.day)}';
}

Future<int> _copyDir(Directory from, Directory to) async {
  var n = 0;
  if (!await from.exists()) return 0;
  await to.create(recursive: true);
  await for (final e in from.list()) {
    if (e is File && e.path.endsWith('.json')) {
      await e.copy('${to.path}/${e.uri.pathSegments.last}');
      n++;
    }
  }
  return n;
}

/// Bugunun yedegini olusturur / yeniler. Kopyalanan dosya sayisini dondurur.
Future<int> runBackup() async {
  try {
    final base = await getApplicationSupportDirectory();
    final root = await backupRoot();
    final target = Directory('${root.path}/${_today()}');
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);
    var n = await _copyDir(Directory('${base.path}/notes'), Directory('${target.path}/notes'));
    for (final f in ['settings.json', 'library.json']) {
      final src = File('${base.path}/$f');
      if (await src.exists()) {
        await src.copy('${target.path}/$f');
        n++;
      }
    }
    // Eski yedekleri temizle.
    final all = await listBackups();
    for (var i = 7; i < all.length; i++) {
      await all[i].dir.delete(recursive: true);
    }
    return n;
  } catch (_) {
    return 0;
  }
}

/// Bugun yedek yoksa yapar.
Future<void> backupIfNeeded() async {
  final root = await backupRoot();
  if (!await Directory('${root.path}/${_today()}').exists()) {
    await runBackup();
  }
}

/// Yeniden eskiye sirali yedekler.
Future<List<BackupInfo>> listBackups() async {
  final root = await backupRoot();
  final out = <BackupInfo>[];
  await for (final e in root.list()) {
    if (e is! Directory) continue;
    var n = 0;
    final notes = Directory('${e.path}/notes');
    if (await notes.exists()) {
      await for (final f in notes.list()) {
        if (f is File) n++;
      }
    }
    out.add(BackupInfo(e, e.uri.pathSegments.where((s) => s.isNotEmpty).last, n));
  }
  out.sort((a, b) => b.name.compareTo(a.name));
  return out;
}

/// Yedegi geri yukler (notlar yedekteki haliyle degisir).
Future<void> restoreBackup(BackupInfo b) async {
  final base = await getApplicationSupportDirectory();
  await _copyDir(Directory('${b.dir.path}/notes'), Directory('${base.path}/notes'));
  for (final f in ['settings.json', 'library.json']) {
    final src = File('${b.dir.path}/$f');
    if (await src.exists()) await src.copy('${base.path}/$f');
  }
}
