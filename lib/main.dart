import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'reader_page.dart';
import 'storage.dart';

void main() {
  runApp(const PdfNotApp());
}

class PdfNotApp extends StatelessWidget {
  const PdfNotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PDF Not',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF3B6EA8),
        useMaterial3: true,
      ),
      home: const LibraryPage(),
    );
  }
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<File> _files = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final dir = await pdfDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.pdf'))
        .toList();
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    if (!mounted) return;
    setState(() {
      _files = files;
      _loading = false;
    });
  }

  Future<void> _import() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    final path = res?.files.single.path;
    if (path == null) return;
    final dir = await pdfDir();
    var name = fileName(path);
    if (!name.toLowerCase().endsWith('.pdf')) name = '$name.pdf';
    var target = File('${dir.path}/$name');
    var i = 2;
    while (await target.exists()) {
      final base = name.substring(0, name.length - 4);
      target = File('${dir.path}/$base ($i).pdf');
      i++;
    }
    await File(path).copy(target.path);
    await _refresh();
    if (mounted) _open(target);
  }

  Future<void> _open(File f) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ReaderPage(file: f)),
    );
    // Son acilani en uste almak icin tarihini guncelle.
    try {
      await f.setLastModified(DateTime.now());
    } catch (_) {}
    _refresh();
  }

  Future<void> _delete(File f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Silinsin mi?'),
        content: Text(
            '"${displayName(f.path)}" ve üzerindeki tüm notlar silinecek.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Sil')),
        ],
      ),
    );
    if (ok != true) return;
    final notes = await notesFileFor(f);
    if (await notes.exists()) await notes.delete();
    if (await f.exists()) await f.delete();
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PDF Not')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _import,
        icon: const Icon(Icons.add),
        label: const Text('PDF Ekle'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _files.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'Henüz PDF yok.\nAşağıdaki "PDF Ekle" ile başla.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: _files.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final f = _files[i];
                    return ListTile(
                      leading: const Icon(Icons.picture_as_pdf,
                          color: Color(0xFFC62828)),
                      title: Text(displayName(f.path),
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: () => _open(f),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(f),
                      ),
                    );
                  },
                ),
    );
  }
}
