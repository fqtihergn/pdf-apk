import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'covers.dart';
import 'design.dart';
import 'library.dart';
import 'reader_page.dart';
import 'settings.dart';
import 'storage.dart';
import 'textindex.dart' show fold;
import 'transfer.dart';

const appVersion = '5.0';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Sayfa resimleri buyuk; varsayilan 100 MB onbellek kaydirirken tasiyor.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 320 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 200;
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
  ));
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
        return MaterialApp(
          title: 'PDF Not',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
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
  final TextEditingController _searchCtl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _refresh().then((_) => _checkShared());
    backupIfNeeded();
    if (Platform.isAndroid) {
      // Uygulama acikken baska uygulamadan PDF paylasilirsa.
      _shareChan.setMethodCallHandler((call) async {
        if (call.method == 'sharedPdf' && call.arguments is String) {
          await _importShared(call.arguments as String);
        }
      });
    }
  }

  static const MethodChannel _shareChan = MethodChannel('pdf_not/clipboard');

  /// Uygulama "Paylas" / "Birlikte ac" ile acildiysa o PDF'i kitapliga alip acar.
  Future<void> _checkShared() async {
    if (!Platform.isAndroid || !mounted) return;
    try {
      final p = await _shareChan.invokeMethod<String>('takeSharedPdf');
      if (p != null && p.isNotEmpty) await _importShared(p);
    } catch (_) {}
  }

  Future<void> _importShared(String path) async {
    try {
      final target = await _addToLibrary(path, reuse: true);
      await _refresh();
      if (mounted) _open(target);
    } catch (_) {}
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
    final target = await _addToLibrary(path);
    await _refresh();
    if (mounted) _open(target);
  }

  /// PDF'i kitapliga kopyalar. [reuse]: ayni ad ve boyutta varsa yenisini
  /// olusturmaz, var olani doner.
  Future<File> _addToLibrary(String path, {bool reuse = false}) async {
    final dir = await pdfDir();
    var name = fileName(path);
    if (!name.toLowerCase().endsWith('.pdf')) name = '$name.pdf';
    var target = File('${dir.path}/$name');
    if (reuse &&
        await target.exists() &&
        await target.length() == await File(path).length()) {
      return target;
    }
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
    return target;
  }

  Future<void> _open(File f) async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => ReaderPage(file: f),
        transitionsBuilder: (_, anim, __, child) {
          final c = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: c,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1).animate(c),
              child: child,
            ),
          );
        },
      ),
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

  void _libMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget tile(IconData i, String t, VoidCallback f, {String? sub}) =>
            ListTile(
              leading: Icon(i),
              title: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: sub == null ? null : Text(sub),
              onTap: () {
                Navigator.pop(ctx);
                f();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              tile(Icons.dark_mode_rounded, 'Karanlık mod', () {
                settings.setTheme((settings.themeMode + 1) % 3);
              }, sub: themeNames[settings.themeMode]),
              tile(Icons.sync_alt_rounded, 'Telefon ↔ PC aktarım', _openTransfer),
              tile(Icons.backup_rounded, 'Yedekler', _openBackups),
              tile(Icons.info_outline_rounded, 'Hakkında', () {
                showAboutDialog(
                  context: context,
                  applicationName: 'PDF Not',
                  applicationVersion: appVersion,
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _fileMenu(File f) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(displayName(f.path),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('Klasöre taşı'),
              onTap: () {
                Navigator.pop(ctx);
                _moveTo(f);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded,
                  color: Color(0xFFE5484D)),
              title:
                  const Text('Sil', style: TextStyle(color: Color(0xFFE5484D))),
              onTap: () {
                Navigator.pop(ctx);
                _delete(f);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(bool inFolder, bool searching) {
    final b = Theme.of(context).brightness;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: surface2For(b),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Icon(
                  searching
                      ? Icons.search_off_rounded
                      : Icons.picture_as_pdf_rounded,
                  size: 40,
                  color: mutedFor(b)),
            ),
            const SizedBox(height: 20),
            Text(
              searching
                  ? 'Sonuç yok'
                  : (inFolder ? 'Bu klasör boş' : 'Henüz PDF yok'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              searching
                  ? 'Başka bir şey ara.'
                  : 'Aşağıdaki "PDF Ekle" ile başla.',
              textAlign: TextAlign.center,
              style: TextStyle(color: mutedFor(b)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(bool inFolder, int count) {
    final b = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (inFolder)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                    onPressed: () => setState(() => _folder = null),
                  ),
                ),
              Expanded(
                child: Text(
                  inFolder ? _folder! : 'Kitaplık',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    height: 1.1,
                  ),
                ),
              ),
              if (!inFolder)
                RoundBtn(
                  icon: Icons.create_new_folder_rounded,
                  tooltip: 'Yeni klasör',
                  onTap: _newFolder,
                ),
              RoundBtn(
                icon: Icons.more_horiz_rounded,
                tooltip: 'Menü',
                onTap: _libMenu,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '$count PDF  ·  v$appVersion',
            style: TextStyle(color: mutedFor(b), fontSize: 13.5),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: surfaceFor(b),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: b == Brightness.dark
                    ? const Color(0x14FFFFFF)
                    : const Color(0x0F000000),
              ),
            ),
            child: TextField(
              controller: _searchCtl,
              onChanged: (v) => setState(() => _query = v.trim()),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'PDF ara',
                border: InputBorder.none,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchCtl.clear();
                          setState(() => _query = '');
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 22, 20, 10),
      child: Text(
        t,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _cover(File f, {double radius = 16}) {
    final b = Theme.of(context).brightness;
    return FutureBuilder<CoverInfo>(
      future: coverFor(f),
      builder: (ctx, snap) {
        final bytes = snap.data?.bytes;
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: bytes == null
              ? ColoredBox(
                  color: surface2For(b),
                  child: Center(
                    child: Icon(Icons.picture_as_pdf_rounded,
                        size: 32, color: mutedFor(b)),
                  ),
                )
              : Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  gaplessPlayback: true,
                  cacheWidth: 400,
                ),
        );
      },
    );
  }

  /// 0..1 okuma ilerlemesi (bilinmiyorsa 0).
  double _progress(File f, CoverInfo? info) {
    final last = _pages[f.path];
    final total = info?.pages ?? 0;
    if (last == null || total <= 0) return 0;
    return (last / total).clamp(0.0, 1.0).toDouble();
  }

  Widget _recentCard(File f) {
    final b = Theme.of(context).brightness;
    return GestureDetector(
      onTap: () => _open(f),
      onLongPress: () => _fileMenu(f),
      child: Container(
        width: 250,
        margin: const EdgeInsets.only(right: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: surfaceFor(b),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: b == Brightness.dark
                ? const Color(0x14FFFFFF)
                : const Color(0x0F000000),
          ),
        ),
        child: Row(
          children: [
            SizedBox(width: 64, height: 88, child: _cover(f, radius: 12)),
            const SizedBox(width: 12),
            Expanded(
              child: FutureBuilder<CoverInfo>(
                future: coverFor(f),
                builder: (ctx, snap) {
                  final pr = _progress(f, snap.data);
                  final total = snap.data?.pages ?? 0;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(displayName(f.path),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14)),
                      const SizedBox(height: 6),
                      Text(
                        total > 0
                            ? 'Sayfa ${_pages[f.path] ?? 1} / $total'
                            : 'Sayfa ${_pages[f.path] ?? 1}',
                        style: TextStyle(color: mutedFor(b), fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: pr,
                          minHeight: 5,
                          backgroundColor: surface2For(b),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _folderCard(String n) {
    final b = Theme.of(context).brightness;
    return GestureDetector(
      onTap: () => setState(() => _folder = n),
      onLongPress: () => _folderMenu(n),
      child: Container(
        width: 170,
        margin: const EdgeInsets.only(right: 12),
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        decoration: BoxDecoration(
          color: surfaceFor(b),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: b == Brightness.dark
                ? const Color(0x14FFFFFF)
                : const Color(0x0F000000),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: const Color(0x33F9A825),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.folder_rounded, color: Color(0xFFF9A825)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(n,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 14)),
                  Text('${libraryMeta.countIn(n)} PDF',
                      style: TextStyle(color: mutedFor(b), fontSize: 12)),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.more_vert_rounded, size: 18, color: mutedFor(b)),
              onPressed: () => _folderMenu(n),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pdfCard(File f) {
    final b = Theme.of(context).brightness;
    return GestureDetector(
      onTap: () => _open(f),
      onLongPress: () => _fileMenu(f),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: Color(b == Brightness.dark ? 0x66000000 : 0x22000000),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _cover(f, radius: 18),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: FutureBuilder<CoverInfo>(
                      future: coverFor(f),
                      builder: (ctx, snap) {
                        final pr = _progress(f, snap.data);
                        if (pr <= 0) return const SizedBox.shrink();
                        return ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(18)),
                          child: LinearProgressIndicator(
                            value: pr,
                            minHeight: 5,
                            backgroundColor: const Color(0x66000000),
                          ),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Material(
                      color: const Color(0x80000000),
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _fileMenu(f),
                        child: const SizedBox(
                          width: 30,
                          height: 30,
                          child: Icon(Icons.more_horiz_rounded,
                              size: 18, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(displayName(f.path),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.25)),
          const SizedBox(height: 2),
          FutureBuilder<CoverInfo>(
            future: coverFor(f),
            builder: (ctx, snap) {
              final total = snap.data?.pages ?? 0;
              final last = _pages[f.path];
              final t = total > 0
                  ? (last != null ? 'Sayfa $last / $total' : '$total sayfa')
                  : (last != null ? 'Sayfa $last' : ' ');
              return Text(t,
                  style: TextStyle(color: mutedFor(b), fontSize: 12));
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inFolder = _folder != null;
    final b = Theme.of(context).brightness;
    final q = fold(_query);
    final searching = q.isNotEmpty;
    var visible = _files
        .where((f) =>
            searching || libraryMeta.folderOf(fileName(f.path)) == _folder)
        .toList();
    if (searching) {
      visible = visible
          .where((f) => fold(displayName(f.path)).contains(q))
          .toList();
    }
    final folders =
        (inFolder || searching) ? const <String>[] : libraryMeta.folders;
    final recents = (inFolder || searching)
        ? const <File>[]
        : _files.where((f) => _pages[f.path] != null).take(5).toList();
    final total = folders.length + visible.length;
    final pdfCount = inFolder
        ? libraryMeta.countIn(_folder!)
        : _files.length;

    return PopScope(
      canPop: !inFolder,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inFolder) setState(() => _folder = null);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: b == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: Scaffold(
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _import,
            icon: const Icon(Icons.add_rounded),
            label: const Text('PDF Ekle'),
          ),
          body: SafeArea(
            bottom: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics()),
              slivers: [
                SliverToBoxAdapter(child: _header(inFolder, pdfCount)),
                if (_loading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (total == 0 && recents.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _emptyState(inFolder, searching),
                  )
                else ...[
                  if (recents.isNotEmpty) ...[
                    SliverToBoxAdapter(child: _sectionLabel('Devam et')),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 112,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.only(left: 20, right: 8),
                          children: [for (final f in recents) _recentCard(f)],
                        ),
                      ),
                    ),
                  ],
                  if (folders.isNotEmpty) ...[
                    SliverToBoxAdapter(child: _sectionLabel('Klasörler')),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 66,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.only(left: 20, right: 8),
                          children: [for (final n in folders) _folderCard(n)],
                        ),
                      ),
                    ),
                  ],
                  if (visible.isNotEmpty) ...[
                    SliverToBoxAdapter(
                        child: _sectionLabel(
                            searching ? 'Sonuçlar' : (inFolder ? 'PDF\'ler' : 'Tüm PDF\'ler'))),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 120),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 190,
                          mainAxisSpacing: 20,
                          crossAxisSpacing: 16,
                          childAspectRatio: 0.52,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (ctx, i) => _pdfCard(visible[i]),
                          childCount: visible.length,
                        ),
                      ),
                    ),
                  ] else
                    const SliverToBoxAdapter(child: SizedBox(height: 120)),
                ],
              ],
            ),
          ),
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
            icon: const Icon(Icons.backup_rounded),
            label: const Text('Şimdi yedekle'),
            onPressed: _busy ? null : _now,
          ),
          const SizedBox(height: 12),
          for (final b in _list)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: surfaceFor(Theme.of(context).brightness),
                borderRadius: BorderRadius.circular(20),
              ),
              child: ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(b.name,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${b.files} not dosyası'),
                trailing: TextButton(
                  onPressed: () => _restore(b),
                  child: const Text('Geri yükle'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
