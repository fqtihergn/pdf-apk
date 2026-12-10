import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<Directory> pdfDir() async {
  final base = await getApplicationDocumentsDirectory();
  final d = Directory('${base.path}/pdfs');
  await d.create(recursive: true);
  return d;
}

Future<File> notesFileFor(File pdf) async {
  final base = await getApplicationDocumentsDirectory();
  return File('${base.path}/notes/${fileName(pdf.path)}.json');
}

String fileName(String path) => path.split(Platform.pathSeparator).last;

String displayName(String path) {
  final n = fileName(path);
  return n.toLowerCase().endsWith('.pdf') ? n.substring(0, n.length - 4) : n;
}
