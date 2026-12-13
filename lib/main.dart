import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'backup.dart';
import 'library.dart';
import 'reader_page.dart';
import 'settings.dart';
import 'storage.dart';
import 'transfer.dart';

const appVersion = '4.3';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await settings.load();
  await libraryMeta.load();
  runApp(const PdfNotApp());
}

class PdfNotApp extends StatelessWidget {
  const PdfNotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: themeRev,
      builder: (context, _, __) {
        const seed = Color(0xFF3B6EA8);
        return MaterialApp(
          title: 'PDF Not',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
          darkTheme: ThemeData(
            colorSchemeSeed: seed,
            brightness: Brightness.dark,
            useMaterial3: true,
          ),
          themeMode: settings.themeMode == 1
              ? ThemeMode.light
              : (settings.themeMode == 2 ? ThemeMode.dark : ThemeMode.system),
          home: const LibraryPage(),
        );
      },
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
  final Map<String, int> _pages = {};
  bool _loading = true;
  String? _folder; // null = ana liste

  @override
  void initState() {
    super.initState();
    _refresh();
    backupIfNeeded();
  }

  Future<void> _refresh() async {
    final dir = await pdfDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.pdf'))
        .toList();
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    for (final f in files) {
      final p = await lastPageOf(f);
      if (p != null) _pages[f.path] = p;
    }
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
    if (_folder != null) {
      libraryMeta.move(fileName(target.path), _folder);
      await libraryMeta.save();
    }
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
    backupIfNeeded();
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
    libraryMeta.move(fileName(f.path), null);
    await libraryMeta.save();
    _refresh();
  }

  Future<String?> _askName(String title, {String initial = ''}) async {
    final ctrl = TextEditingController(text: initial);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Klasör adı'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Tamam')),
        ],
      ),
    );
    return r?.trim().isEmpty ?? true ? null : r!.trim();
  }

  Future<void> _newFolder() async {
    final n = await _askName('Yeni klasör');
    if (n == null) return;
    if (!libraryMeta.addFolder(n)) {
      _snack('Bu isimde klasör var');
      return;
    }
    await libraryMeta.save();
    setState(() {});
  }

  Future<void> _folderMenu(String name) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.drive_file_rename_outline),
            title: const Text('Yeniden adlandır'),
            onTap: () => Navigator.pop(ctx, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Klasörü sil (PDF\'ler silinmez)'),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ],
      ),
    );
    if (v == 'rename') {
      final n = await _askName('Klasörü adlandır', initial: name);
      if (n == null) return;
      libraryMeta.renameFolder(name, n);
      if (_folder == name) _folder = n;
      await libraryMeta.save();
      setState(() {});
    } else if (v == 'delete') {
      libraryMeta.deleteFolder(name);
      if (_folder == name) _folder = null;
      await libraryMeta.save();
      setState(() {});
    }
  }

  Future<void> _moveTo(File f) async {
    final cur = libraryMeta.folderOf(fileName(f.path));
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Klasöre taşı',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: Icon(cur == null ? Icons.check : Icons.home_outlined),
            title: const Text('Ana liste'),
            onTap: () => Navigator.pop(ctx, ''),
          ),
          for (final n in libraryMeta.folders)
            ListTile(
              leading: Icon(cur == n ? Icons.check : Icons.folder_outlined),
              title: Text(n),
              onTap: () => Navigator.pop(ctx, n),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('Yeni klasör…'),
            onTap: () => Navigator.pop(ctx, '\u0000new'),
          ),
        ],
      ),
    );
    if (picked == null) return;
    String? target = picked.isEmpty ? null : picked;
    if (picked == '\u0000new') {
      final n = await _askName('Yeni klasör');
      if (n == null) return;
      libraryMeta.addFolder(n);
      target = n;
    }
    libraryMeta.move(fileName(f.path), target);
    await libraryMeta.save();
    setState(() {});
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _openTransfer() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const TransferPage()));
    _refresh();
  }

  Future<void> _openBackups() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const BackupPage()));
    await settings.load();
    await libraryMeta.load();
    if (mounted) {
      setState(() {});
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final inFolder = _folder != null;
    final visible = _files
        .where((f) => libraryMeta.folderOf(fileName(f.path)) == _folder)
        .toList();
    final folders = inFolder ? <String>[] : libraryMeta.folders;
    final total = folders.length + visible.length;
    return PopScope(
      canPop: !inFolder,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inFolder) setState(() => _folder = null);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: inFolder
              ? IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => setState(() => _folder = null),
                )
              : null,
          title: Text(inFolder ? _folder! : 'PDF Not  v$appVersion'),
          actions: [
            if (!inFolder)
              IconButton(
                tooltip: 'Yeni klasör',
                icon: const Icon(Icons.create_new_folder_outlined),
                onPressed: _newFolder,
              ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'transfer') _openTransfer();
                if (v == 'backup') _openBackups();
                if (v == 'theme') {
                  settings.setTheme((settings.themeMode + 1) % 3);
                }
                if (v == 'about') {
                  showAboutDialog(
                    context: context,
                    applicationName: 'PDF Not',
                    applicationVersion: appVersion,
                  );
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'theme',
                    child: Text('Karanlık mod: ${themeNames[settings.themeMode]}')),
                const PopupMenuItem(value: 'transfer', child: Text('Telefon ↔ PC aktarım')),
                const PopupMenuItem(value: 'backup', child: Text('Yedekler')),
                const PopupMenuItem(value: 'about', child: Text('Hakkında')),
              ],
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _import,
          icon: const Icon(Icons.add),
          label: const Text('PDF Ekle'),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : total == 0
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        inFolder
                            ? 'Bu klasör boş.\n"PDF Ekle" ile buraya ekleyebilirsin.'
                            : 'Henüz PDF yok.\nAşağıdaki "PDF Ekle" ile başla.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: total,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      if (i < folders.length) {
                        final n = folders[i];
                        return ListTile(
                          leading: const Icon(Icons.folder,
                              color: Color(0xFFF9A825)),
                          title: Text(n),
                          subtitle: Text('${libraryMeta.countIn(n)} PDF'),
                          onTap: () => setState(() => _folder = n),
                          trailing: IconButton(
                            icon: const Icon(Icons.more_vert),
                            onPressed: () => _folderMenu(n),
                          ),
                        );
                      }
                      final f = visible[i - folders.length];
                      return ListTile(
                        leading: const Icon(Icons.picture_as_pdf,
                            color: Color(0xFFC62828)),
                        title: Text(displayName(f.path),
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: _pages[f.path] == null
                            ? null
                            : Text('Sayfa ${_pages[f.path]}'),
                        onTap: () => _open(f),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'move') _moveTo(f);
                            if (v == 'delete') _delete(f);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'move', child: Text('Klasöre taşı')),
                            PopupMenuItem(value: 'delete', child: Text('Sil')),
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  List<BackupInfo> _list = [];
  String _root = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await listBackups();
    final r = await backupRoot();
    if (!mounted) return;
    setState(() {
      _list = l;
      _root = r.path;
    });
  }

  Future<void> _now() async {
    setState(() => _busy = true);
    await runBackup();
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _restore(BackupInfo b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${b.name} yedeği geri yüklensin mi?'),
        content: const Text(
            'Notlar bu yedekteki haline döner. Yedekte olmayan notlar silinmez, '
            'ama aynı PDF\'in notları yedektekiyle değişir.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Geri yükle')),
        ],
      ),
    );
    if (ok != true) return;
    await restoreBackup(b);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Geri yüklendi')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Yedekler')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
              'Notların, ayarların ve klasörlerin günlük olarak otomatik yedeklenir '
              '(son 7 gün). PDF dosyalarının kendisi yedeklenmez. '
              'Başka cihaza kopyalamak için "Telefon ↔ PC aktarım"ı kullan.'),
          const SizedBox(height: 8),
          SelectableText(_root, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.backup),
            label: const Text('Şimdi yedekle'),
            onPressed: _busy ? null : _now,
          ),
          const SizedBox(height: 12),
          for (final b in _list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: Text(b.name),
              subtitle: Text('${b.files} not dosyası'),
              trailing: TextButton(
                onPressed: () => _restore(b),
                child: const Text('Geri yükle'),
              ),
            ),
        ],
      ),
    );
  }
}
