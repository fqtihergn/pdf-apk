import 'dart:ffi'
    show
        DynamicLibrary,
        DynamicLibraryExtension,
        Int32,
        IntPtr,
        Pointer,
        Uint32,
        Uint8,
        Uint8Pointer;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

const MethodChannel _chan = MethodChannel('pdf_not/clipboard');

/// [key]'in bagli oldugu RepaintBoundary'nin ekran goruntusunu alir,
/// [region] (boundary'ye gore mantiksal piksel) kismini keser ve panoya koyar.
/// Basarili olursa true doner.
Future<bool> snipToClipboard(GlobalKey key, Rect region, double ratio) async {
  ui.Image? full;
  ui.Image? out;
  try {
    final ro = key.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary) return false;
    full = await ro.toImage(pixelRatio: ratio);
    final bounds =
        Rect.fromLTWH(0, 0, full.width.toDouble(), full.height.toDouble());
    final src = Rect.fromLTRB(region.left * ratio, region.top * ratio,
            region.right * ratio, region.bottom * ratio)
        .intersect(bounds);
    if (src.width < 4 || src.height < 4) return false;
    final w = src.width.round();
    final h = src.height.round();

    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawImageRect(
      full,
      src,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );
    final pic = rec.endRecording();
    out = await pic.toImage(w, h);
    pic.dispose();
    return await _copyImage(out);
  } catch (_) {
    return false;
  } finally {
    full?.dispose();
    out?.dispose();
  }
}

Future<bool> _copyImage(ui.Image img) async {
  if (Platform.isWindows) {
    final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bd == null) return false;
    final rgba = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
    return _winCopyDib(rgba, img.width, img.height);
  }
  if (Platform.isAndroid) {
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    if (bd == null) return false;
    final png = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
    final ok = await _chan.invokeMethod<bool>('copyImage', png);
    return ok == true;
  }
  return false;
}

/// Windows panosuna CF_DIB (24 bit) olarak resim koyar. Paket gerekmez.
bool _winCopyDib(Uint8List rgba, int w, int h) {
  try {
    final user = DynamicLibrary.open('user32.dll');
    final kernel = DynamicLibrary.open('kernel32.dll');
    final getFg = user
        .lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
    final openCb = user.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'OpenClipboard');
    final emptyCb =
        user.lookupFunction<Int32 Function(), int Function()>('EmptyClipboard');
    final setCb = user.lookupFunction<IntPtr Function(Uint32, IntPtr),
        int Function(int, int)>('SetClipboardData');
    final closeCb =
        user.lookupFunction<Int32 Function(), int Function()>('CloseClipboard');
    final gAlloc = kernel.lookupFunction<IntPtr Function(Uint32, IntPtr),
        int Function(int, int)>('GlobalAlloc');
    final gLock = kernel.lookupFunction<Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)>('GlobalLock');
    final gUnlock = kernel.lookupFunction<Int32 Function(IntPtr),
        int Function(int)>('GlobalUnlock');
    final gFree = kernel.lookupFunction<IntPtr Function(IntPtr),
        int Function(int)>('GlobalFree');

    // BITMAPINFOHEADER (40 bayt) + alttan uste satirlar, 24 bit BGR
    final stride = ((w * 3 + 3) ~/ 4) * 4;
    final imgSize = stride * h;
    final total = 40 + imgSize;
    final dib = Uint8List(total);
    final hd = ByteData.view(dib.buffer);
    hd.setUint32(0, 40, Endian.little);
    hd.setInt32(4, w, Endian.little);
    hd.setInt32(8, h, Endian.little);
    hd.setUint16(12, 1, Endian.little);
    hd.setUint16(14, 24, Endian.little);
    hd.setUint32(16, 0, Endian.little);
    hd.setUint32(20, imgSize, Endian.little);
    for (var y = 0; y < h; y++) {
      var s = (h - 1 - y) * w * 4;
      var d = 40 + y * stride;
      for (var x = 0; x < w; x++) {
        var r = rgba[s];
        var g = rgba[s + 1];
        var b = rgba[s + 2];
        final a = rgba[s + 3];
        if (a != 255) {
          r = (r * a + 255 * (255 - a)) ~/ 255;
          g = (g * a + 255 * (255 - a)) ~/ 255;
          b = (b * a + 255 * (255 - a)) ~/ 255;
        }
        dib[d] = b;
        dib[d + 1] = g;
        dib[d + 2] = r;
        s += 4;
        d += 3;
      }
    }

    const gmemMoveable = 0x0002;
    const cfDib = 8;
    final hMem = gAlloc(gmemMoveable, total);
    if (hMem == 0) return false;
    final p = gLock(hMem);
    if (p.address == 0) {
      gFree(hMem);
      return false;
    }
    p.asTypedList(total).setAll(0, dib);
    gUnlock(hMem);

    final hwnd = getFg();
    var opened = false;
    for (var i = 0; i < 10 && !opened; i++) {
      opened = openCb(hwnd) != 0;
      if (!opened) sleep(const Duration(milliseconds: 30));
    }
    if (!opened) {
      gFree(hMem);
      return false;
    }
    emptyCb();
    final ok = setCb(cfDib, hMem) != 0;
    closeCb();
    if (!ok) gFree(hMem);
    return ok;
  } catch (_) {
    return false;
  }
}
