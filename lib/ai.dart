import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Ekran alintisini yapistirmak icin hizlica gecilen yapay zeka uygulamalari.
enum AiApp { gemini, claude, chatgpt }

extension AiAppInfo on AiApp {
  String get label {
    switch (this) {
      case AiApp.gemini:
        return 'Gemini';
      case AiApp.claude:
        return 'Claude';
      case AiApp.chatgpt:
        return 'ChatGPT';
    }
  }

  /// Android paket adi (kuruluysa uygulama acilir).
  String get package {
    switch (this) {
      case AiApp.gemini:
        return 'com.google.android.apps.bard';
      case AiApp.claude:
        return 'com.anthropic.claude';
      case AiApp.chatgpt:
        return 'com.openai.chatgpt';
    }
  }

  /// Uygulama yoksa (ve Windows'ta) acilan adres.
  String get url {
    switch (this) {
      case AiApp.gemini:
        return 'https://gemini.google.com/app';
      case AiApp.claude:
        return 'https://claude.ai/new';
      case AiApp.chatgpt:
        return 'https://chatgpt.com/';
    }
  }

  Color get color {
    switch (this) {
      case AiApp.gemini:
        return const Color(0xFF4285F4);
      case AiApp.claude:
        return const Color(0xFFD97757);
      case AiApp.chatgpt:
        return const Color(0xFF10A37F);
    }
  }
}

const MethodChannel _chan = MethodChannel('pdf_not/clipboard');

/// Uygulamayi acar. Android'de kuruluysa uygulamayi, degilse tarayicida siteyi
/// acar; ekran bolunmus (cift pencere) ise yan pencerede acilir. Windows'ta
/// kucuk bir uygulama penceresinde (Chrome / Edge) acar.
///
/// Basariliysa null, degilse hata metni doner.
Future<String?> openAiApp(AiApp app) async {
  try {
    if (Platform.isAndroid) {
      final r = await _chan.invokeMethod<String>(
          'openApp', <String, String>{'pkg': app.package, 'url': app.url});
      if (r == 'app' || r == 'web') return null;
      return r ?? 'cevap yok';
    }
    if (Platform.isWindows) {
      return await _openWindows(app.url) ? null : 'tarayici acilamadi';
    }
    return 'bu sistemde desteklenmiyor';
  } catch (e) {
    return e.toString();
  }
}

String? _firstExisting(List<String> paths) {
  for (final p in paths) {
    if (p.isNotEmpty && File(p).existsSync()) return p;
  }
  return null;
}

Future<bool> _openWindows(String url) async {
  final env = Platform.environment;
  final pf = env['ProgramFiles'] ?? r'C:\Program Files';
  final pf86 = env['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
  final local = env['LOCALAPPDATA'] ?? '';
  final browser = _firstExisting([
    '$pf\\Google\\Chrome\\Application\\chrome.exe',
    '$pf86\\Google\\Chrome\\Application\\chrome.exe',
    if (local.isNotEmpty) '$local\\Google\\Chrome\\Application\\chrome.exe',
    '$pf86\\Microsoft\\Edge\\Application\\msedge.exe',
    '$pf\\Microsoft\\Edge\\Application\\msedge.exe',
  ]);
  try {
    if (browser != null) {
      await Process.start(
        browser,
        ['--app=$url', '--window-size=520,800'],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    final r = await Process.run('cmd', ['/c', 'start', '', url]);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Alt panelde (bottom sheet) gosterilen uc dugme.
class AiButtons extends StatelessWidget {
  const AiButtons({super.key, required this.onOpen});

  final void Function(AiApp app) onOpen;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        for (final a in AiApp.values)
          ActionChip(
            avatar: CircleAvatar(radius: 7, backgroundColor: a.color),
            label: Text(a.label),
            onPressed: () => onOpen(a),
          ),
      ],
    );
  }
}
