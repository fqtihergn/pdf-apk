import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<Directory> pdfDir() async {
  final base = await getApplicationSupportDirectory();
  final d = Directory('${base.path}/pdfs');
  await d.create(recursive: true);
  return d;
}

Future<File> notesFileFor(File pdf) async {
  final base = await getApplicationSupportDirectory();
  return File('${base.path}/notes/${fileName(pdf.path)}.json');
}

String fileName(String path) => path.split(RegExp(r'[\\/]')).last;

String displayName(String path) {
  final n = fileName(path);
  return n.toLowerCase().endsWith('.pdf') ? n.substring(0, n.length - 4) : n;
}

/// Notlar dosyasindan kaldigin sayfayi okur (1'den baslar).
Future<int?> lastPageOf(File pdf) async {
  try {
    final f = await notesFileFor(pdf);
    if (!await f.exists()) return null;
    final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    final p = (j['lastPage'] as num?)?.toInt();
    return p == null ? null : p + 1;
  } catch (_) {
    return null;
  }
}
