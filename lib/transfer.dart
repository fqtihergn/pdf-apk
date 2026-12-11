import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'storage.dart';

// ---------------------------------------------------------------- sunucu

/// Ayni Wi-Fi'deki baska cihazin (tarayici ya da baska PDF Not) PDF'leri ve
/// notlari alip gondermesi icin kucuk bir yerel sunucu.
class TransferServer {
  HttpServer? _server;
  String key = '';

  bool get running => _server != null;
  int get port => _server?.port ?? 0;

  Future<void> start() async {
    if (_server != null) return;
    final rnd = math.Random.secure();
    key = List.generate(6, (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[rnd.nextInt(31)]).join();
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
    } catch (_) {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server!.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<List<String>> addresses() async {
    final out = <String>[];
    try {
      final ifs = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      for (final i in ifs) {
        for (final a in i.addresses) {
          out.add('http://${a.address}:$port/?k=$key');
        }
      }
    } catch (_) {}
    out.sort((a, b) {
      int rank(String s) =>
          s.contains('//192.168.') ? 0 : (s.contains('//10.') ? 1 : 2);
      return rank(a).compareTo(rank(b));
    });
    return out;
  }

  bool _safe(String? n) =>
      n != null &&
      n.isNotEmpty &&
      !n.contains('/') &&
      !n.contains('\\') &&
      !n.contains('..');

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.uri.queryParameters['k'] != key) {
        res.statusCode = 403;
        res.write('Anahtar yanlış');
        await res.close();
        return;
      }
      final path = req.uri.path;
      final name = req.uri.queryParameters['n'];
      if (req.method == 'GET' && path == '/') {
        res.headers.contentType = ContentType.html;
        res.write(_page());
      } else if (req.method == 'GET' && path == '/list') {
        final dir = await pdfDir();
        final list = <Map<String, dynamic>>[];
        for (final f in dir.listSync().whereType<File>()) {
          if (!f.path.toLowerCase().endsWith('.pdf')) continue;
          list.add({
            'name': fileName(f.path),
            'size': f.lengthSync(),
            'notes': (await notesFileFor(f)).existsSync(),
          });
        }
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(list));
      } else if (req.method == 'GET' && path == '/pdf' && _safe(name)) {
        final f = File('${(await pdfDir()).path}/$name');
        if (!await f.exists()) {
          res.statusCode = 404;
        } else {
          res.headers.contentType = ContentType('application', 'pdf');
          res.headers.set('Content-Disposition',
              'attachment; filename*=UTF-8\'\'${Uri.encodeComponent(name!)}');
          await res.addStream(f.openRead());
        }
      } else if (req.method == 'GET' && path == '/notes' && _safe(name)) {
        final f = await notesFileFor(File('${(await pdfDir()).path}/$name'));
        if (!await f.exists()) {
          res.statusCode = 404;
        } else {
          res.headers.contentType = ContentType.json;
          await res.addStream(f.openRead());
        }
      } else if (req.method == 'POST' && path == '/upload' && _safe(name)) {
        var n = name!;
        if (!n.toLowerCase().endsWith('.pdf')) n = '$n.pdf';
        final dir = await pdfDir();
        var target = File('${dir.path}/$n');
        var i = 2;
        while (await target.exists()) {
          final base = n.substring(0, n.length - 4);
          target = File('${dir.path}/$base ($i).pdf');
          i++;
        }
        final tmp = File('${target.path}.part');
        final sink = tmp.openWrite();
        await sink.addStream(req);
        await sink.close();
        await tmp.rename(target.path);
        res.write(fileName(target.path));
      } else if (req.method == 'POST' && path == '/notes' && _safe(name)) {
        final nf = await notesFileFor(File('${(await pdfDir()).path}/$name'));
        await nf.parent.create(recursive: true);
        final tmp = File('${nf.path}.part');
        final sink = tmp.openWrite();
        await sink.addStream(req);
        await sink.close();
        await tmp.rename(nf.path);
        res.write('ok');
      } else {
        res.statusCode = 404;
      }
    } catch (e) {
      try {
        res.statusCode = 500;
        res.write('Hata: $e');
      } catch (_) {}
    }
    try {
      await res.close();
    } catch (_) {}
  }

  String _page() => '''<!doctype html><html lang="tr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>PDF Not</title>
<style>body{font-family:sans-serif;max-width:640px;margin:24px auto;padding:0 16px}
li{margin:6px 0}#log{color:#2e7d32;white-space:pre-line}</style></head><body>
<h2>PDF Not aktarım</h2>
<h3>Bu cihazdaki PDF'ler</h3><ul id="l">Yükleniyor…</ul>
<h3>PDF gönder</h3>
<input type="file" id="f" accept=".pdf" multiple>
<button onclick="up()">Gönder</button><div id="log"></div>
<script>
var K=${jsonEncode(key)};
function q(n){return '?k='+K+(n?'&n='+encodeURIComponent(n):'')}
async function load(){var r=await fetch('/list'+q());var j=await r.json();
var h='';j.forEach(function(x){h+='<li>'+x.name.replace(/</g,'&lt;')+' ('+Math.round(x.size/1024)+' KB) <a href="/pdf'+q(x.name)+'">PDF</a>'+(x.notes?' · <a href="/notes'+q(x.name)+'">notlar</a>':'')+'</li>'});
document.getElementById('l').innerHTML=h||'Henüz PDF yok';}
async function up(){var fs=document.getElementById('f').files;var log=document.getElementById('log');log.textContent='';
for(var i=0;i<fs.length;i++){log.textContent+=fs[i].name+' gönderiliyor…\\n';
var r=await fetch('/upload'+q(fs[i].name),{method:'POST',body:fs[i]});
log.textContent+=(r.ok?'Tamam: ':'Hata: ')+fs[i].name+'\\n';}
load();}
load();
</script></body></html>''';
}

// ---------------------------------------------------------------- istemci

class RemoteFile {
  RemoteFile(this.name, this.size, this.notes);
  final String name;
  final int size;
  final bool notes;
}

class RemoteDevice {
  RemoteDevice(this.base, this.key);
  final Uri base; // http://ip:port
  final String key;

  static RemoteDevice? parse(String text) {
    text = text.trim();
    if (text.isEmpty) return null;
    final u = Uri.tryParse(text.startsWith('http') ? text : 'http://$text');
    if (u == null || u.host.isEmpty) return null;
    final k = u.queryParameters['k'];
    if (k == null || k.isEmpty) return null;
    return RemoteDevice(Uri(scheme: 'http', host: u.host, port: u.hasPort ? u.port : 8080), k);
  }

  Uri _u(String path, [String? name]) => base.replace(
      path: path, queryParameters: {'k': key, if (name != null) 'n': name});

  Future<List<RemoteFile>> list() async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final r = await (await c.getUrl(_u('/list'))).close();
      if (r.statusCode != 200) throw 'Bağlanılamadı (${r.statusCode})';
      final j = jsonDecode(await utf8.decodeStream(r)) as List;
      return [
        for (final e in j)
          RemoteFile((e as Map)['name'] as String, (e['size'] as num).toInt(),
              e['notes'] == true)
      ];
    } finally {
      c.close(force: true);
    }
  }

  Future<void> _download(Uri u, File to) async {
    final c = HttpClient();
    try {
      final r = await (await c.getUrl(u)).close();
      if (r.statusCode != 200) {
        await r.drain<void>();
        throw 'İndirilemedi (${r.statusCode})';
      }
      await to.parent.create(recursive: true);
      final tmp = File('${to.path}.part');
      final sink = tmp.openWrite();
      await sink.addStream(r);
      await sink.close();
      await tmp.rename(to.path);
    } finally {
      c.close(force: true);
    }
  }

  /// PDF'i (ve istenirse notlarini) indirir.
  Future<void> fetch(RemoteFile f, {required bool withNotes}) async {
    final dir = await pdfDir();
    var target = File('${dir.path}/${f.name}');
    if (!(await target.exists() && await target.length() == f.size)) {
      var i = 2;
      while (await target.exists()) {
        final base = f.name.substring(0, f.name.length - 4);
        target = File('${dir.path}/$base ($i).pdf');
        i++;
      }
      await _download(_u('/pdf', f.name), target);
    }
    if (withNotes && f.notes) {
      await _download(_u('/notes', f.name), await notesFileFor(target));
    }
  }

  Future<void> _post(Uri u, File f) async {
    final c = HttpClient();
    try {
      final req = await c.postUrl(u);
      req.contentLength = await f.length();
      await req.addStream(f.openRead());
      final r = await req.close();
      final body = await utf8.decodeStream(r);
      if (r.statusCode != 200) throw 'Gönderilemedi (${r.statusCode})';
      lastName = body;
    } finally {
      c.close(force: true);
    }
  }

  String lastName = '';

  Future<void> push(File pdf, {required bool withNotes}) async {
    await _post(_u('/upload', fileName(pdf.path)), pdf);
    if (withNotes) {
      final nf = await notesFileFor(pdf);
      if (await nf.exists()) {
        // Karsi taraf ayni adi baska adla kaydetmis olabilir.
        await _post(_u('/notes', lastName.isEmpty ? fileName(pdf.path) : lastName), nf);
      }
    }
  }
}

// ---------------------------------------------------------------- arayuz

class TransferPage extends StatefulWidget {
  const TransferPage({super.key});

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  final TransferServer _server = TransferServer();
  List<String> _addrs = [];
  final TextEditingController _addr = TextEditingController();
  RemoteDevice? _dev;
  List<RemoteFile> _remote = [];
  final Set<String> _pickRemote = {};
  List<File> _local = [];
  final Set<String> _pickLocal = {};
  bool _withNotes = true;
  bool _busy = false;
  String _status = '';

  @override
  void dispose() {
    _server.stop();
    _addr.dispose();
    super.dispose();
  }

  Future<void> _toggleServer() async {
    if (_server.running) {
      await _server.stop();
      setState(() => _addrs = []);
      return;
    }
    try {
      await _server.start();
      final a = await _server.addresses();
      setState(() => _addrs = a);
    } catch (e) {
      setState(() => _status = 'Sunucu açılamadı: $e');
    }
  }

  Future<void> _connect() async {
    final d = RemoteDevice.parse(_addr.text);
    if (d == null) {
      setState(() => _status = 'Adres geçersiz. Örnek: 192.168.1.5:8080/?k=abc123');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Bağlanılıyor…';
    });
    try {
      final r = await d.list();
      final dir = await pdfDir();
      final local = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.pdf'))
          .toList();
      setState(() {
        _dev = d;
        _remote = r;
        _local = local;
        _pickRemote.clear();
        _pickLocal.clear();
        _status = '${r.length} PDF bulundu';
      });
    } catch (e) {
      setState(() => _status = 'Bağlanamadı: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final d = _dev;
    if (d == null || _pickRemote.isEmpty) return;
    setState(() {
      _busy = true;
      _status = 'İndiriliyor…';
    });
    var ok = 0;
    try {
      for (final f in _remote.where((f) => _pickRemote.contains(f.name))) {
        await d.fetch(f, withNotes: _withNotes);
        ok++;
        setState(() => _status = '$ok / ${_pickRemote.length} indirildi');
      }
      setState(() => _status = '$ok PDF indirildi');
    } catch (e) {
      setState(() => _status = 'Hata: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    final d = _dev;
    if (d == null || _pickLocal.isEmpty) return;
    setState(() {
      _busy = true;
      _status = 'Gönderiliyor…';
    });
    var ok = 0;
    try {
      for (final f in _local.where((f) => _pickLocal.contains(f.path))) {
        await d.push(f, withNotes: _withNotes);
        ok++;
        setState(() => _status = '$ok / ${_pickLocal.length} gönderildi');
      }
      setState(() => _status = '$ok PDF gönderildi');
    } catch (e) {
      setState(() => _status = 'Hata: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  String _kb(int b) => b > 1048576
      ? '${(b / 1048576).toStringAsFixed(1)} MB'
      : '${(b / 1024).round()} KB';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Telefon ↔ PC aktarım')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('1) Bu cihaz sunucu olsun',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
              'İki cihaz aynı Wi-Fi\'de olmalı. Aşağıdaki adresi PC\'nin tarayıcısına yaz '
              '(PDF yükle / indir) ya da diğer cihazdaki PDF Not\'ta "2) Başka cihaza bağlan" kısmına gir.'),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _toggleServer,
            child: Text(_server.running ? 'Sunucuyu kapat' : 'Sunucuyu aç'),
          ),
          for (final a in _addrs)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText(a,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          const Divider(height: 32),
          Text('2) Başka cihaza bağlan',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _addr,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '192.168.1.5:8080/?k=abc123',
              labelText: 'Diğer cihazın adresi',
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _connect,
            child: const Text('Bağlan'),
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_status),
            ),
          if (_dev != null) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Notları da aktar'),
              subtitle: const Text('Aynı isimde not varsa üzerine yazılır'),
              value: _withNotes,
              onChanged: (v) => setState(() => _withNotes = v),
            ),
            const Text('Karşı cihazdan al',
                style: TextStyle(fontWeight: FontWeight.w600)),
            for (final f in _remote)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _pickRemote.contains(f.name),
                title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${_kb(f.size)}${f.notes ? ' · notlu' : ''}'),
                onChanged: (v) => setState(() =>
                    v == true ? _pickRemote.add(f.name) : _pickRemote.remove(f.name)),
              ),
            FilledButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Seçilenleri indir'),
              onPressed: _busy || _pickRemote.isEmpty ? null : _download,
            ),
            const SizedBox(height: 16),
            const Text('Karşı cihaza gönder',
                style: TextStyle(fontWeight: FontWeight.w600)),
            for (final f in _local)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _pickLocal.contains(f.path),
                title: Text(displayName(f.path),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                onChanged: (v) => setState(() =>
                    v == true ? _pickLocal.add(f.path) : _pickLocal.remove(f.path)),
              ),
            FilledButton.icon(
              icon: const Icon(Icons.upload),
              label: const Text('Seçilenleri gönder'),
              onPressed: _busy || _pickLocal.isEmpty ? null : _upload,
            ),
          ],
        ],
      ),
    );
  }
}
