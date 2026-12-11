import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart' as lp;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart';

import 'ink.dart';

const _expIcons = <IconData>[
  Icons.check_circle,
  Icons.cancel,
  Icons.radio_button_unchecked,
  Icons.star,
];
const _expColors = <Color>[
  Color(0xFF2E7D32),
  Color(0xFFD32F2F),
  Color(0xFFEF6C00),
  Color(0xFFFFB300),
];

bool _pageHasNotes(InkDoc ink, int p) =>
    (ink.pages[p]?.isNotEmpty ?? false) ||
    (ink.markers[p]?.isNotEmpty ?? false) ||
    (ink.texts[p]?.isNotEmpty ?? false);

/// Notlariyla birlikte PDF olusturur. Notlu / donmus sayfalar goruntu olarak
/// islenir (yazi secilemez), notsuz sayfalar JPEG olarak eklenir.
Future<Uint8List> exportAnnotatedPdf(
  File file,
  InkDoc ink,
  void Function(double progress) onProgress,
) async {
  const outW = 1600.0;
  final src = await PdfDocument.openFile(file.path);
  final out = pw.Document();
  try {
    final count = src.pagesCount;
    for (var i = 1; i <= count; i++) {
      final page = await src.getPage(i);
      try {
        final bw = page.width, bh = page.height;
        final rot = (ink.rotation[i - 1] ?? 0) % 4;
        final dw = rot.isOdd ? bh : bw;
        final dh = rot.isOdd ? bw : bh;
        Uint8List? bytes;
        if (rot == 0 && !_pageHasNotes(ink, i - 1)) {
          final img = await page.render(
            width: 1400,
            height: 1400 * bh / bw,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: 85,
          );
          bytes = img?.bytes;
        } else {
          bytes = await _compose(page, ink, i - 1, rot, outW, dw, dh);
        }
        if (bytes != null) {
          final image = pw.MemoryImage(bytes);
          out.addPage(pw.Page(
            pageFormat: lp.PdfPageFormat(dw, dh),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.SizedBox(
              width: dw,
              height: dh,
              child: pw.Image(image, fit: pw.BoxFit.fill),
            ),
          ));
        }
      } finally {
        await page.close();
      }
      onProgress(i / count);
    }
    return await out.save();
  } finally {
    await src.close();
  }
}

Future<Uint8List?> _compose(PdfPage page, InkDoc ink, int p, int rot,
    double outW, double dw, double dh) async {
  final outH = (outW * dh / dw).roundToDouble();
  final bgW = rot.isOdd ? outH : outW;
  final bgH = rot.isOdd ? outW : outH;
  final img = await page.render(
    width: bgW,
    height: bgH,
    format: PdfPageImageFormat.jpeg,
    backgroundColor: '#FFFFFF',
    quality: 88,
  );
  if (img == null) return null;
  final codec = await ui.instantiateImageCodec(img.bytes);
  final frame = await codec.getNextFrame();
  final bg = frame.image;

  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec, Rect.fromLTWH(0, 0, outW, outH));
  c.save();
  switch (rot) {
    case 1:
      c.translate(outW, 0);
      c.rotate(math.pi / 2);
      break;
    case 2:
      c.translate(outW, outH);
      c.rotate(math.pi);
      break;
    case 3:
      c.translate(0, outH);
      c.rotate(-math.pi / 2);
      break;
  }
  c.drawImageRect(
    bg,
    Rect.fromLTWH(0, 0, bg.width.toDouble(), bg.height.toDouble()),
    Rect.fromLTWH(0, 0, bgW, bgH),
    Paint()..filterQuality = FilterQuality.medium,
  );
  c.restore();

  for (final s in ink.pages[p] ?? const <Stroke>[]) {
    paintStroke(c, s, outW);
  }
  final ms = 0.055 * outW;
  for (final m in ink.markers[p] ?? const <Marker>[]) {
    final icon = _expIcons[m.type % 4];
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: ms,
          color: _expColors[m.type % 4],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, Offset(m.pos.dx * outW - tp.width / 2, m.pos.dy * outW - tp.height / 2));
  }
  for (final t in ink.texts[p] ?? const <TextBox>[]) {
    paintTextBox(c, t, outW);
  }

  final pic = rec.endRecording();
  final outImg = await pic.toImage(outW.round(), outH.round());
  final data = await outImg.toByteData(format: ui.ImageByteFormat.png);
  bg.dispose();
  outImg.dispose();
  return data?.buffer.asUint8List();
}

/// Dosyayi kullanicinin sectigi yere kaydeder. Kaydedilen yolu dondurur.
Future<String?> saveBytesAs(String name, Uint8List bytes) async {
  final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Kaydet',
    fileName: name,
    type: FileType.custom,
    allowedExtensions: ['pdf'],
    bytes: desktop ? null : bytes,
  );
  if (path == null) return null;
  if (desktop) await File(path).writeAsBytes(bytes);
  return path;
}
