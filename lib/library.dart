import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Klasorler: PDF'ler duz durur, hangi klasorde oldugu burada tutulur.
class LibraryMeta {
  List<String> folders = [];
  Map<String, String> assign = {}; // dosya adi -> klasor

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/library.json');
  }

  Future<void> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      folders = ((j['folders'] as List?) ?? const []).cast<String>().toList();
      assign = ((j['assign'] as Map?) ?? const {})
          .map((k, v) => MapEntry(k as String, v as String));
    } catch (_) {}
  }

  Future<void> save() async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({'folders': folders, 'assign': assign}));
    } catch (_) {}
  }

  String? folderOf(String fileName) {
    final f = assign[fileName];
    return f != null && folders.contains(f) ? f : null;
  }

  int countIn(String folder) => assign.values.where((v) => v == folder).length;

  bool addFolder(String name) {
    name = name.trim();
    if (name.isEmpty || folders.contains(name)) return false;
    folders.add(name);
    return true;
  }

  void renameFolder(String old, String name) {
    name = name.trim();
    if (name.isEmpty || folders.contains(name)) return;
    final i = folders.indexOf(old);
    if (i < 0) return;
    folders[i] = name;
    assign.updateAll((k, v) => v == old ? name : v);
  }

  void deleteFolder(String name) {
    folders.remove(name);
    assign.removeWhere((k, v) => v == name);
  }

  void move(String fileName, String? folder) {
    if (folder == null) {
      assign.remove(fileName);
    } else {
      assign[fileName] = folder;
    }
  }
}

final libraryMeta = LibraryMeta();
