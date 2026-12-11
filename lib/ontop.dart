import 'dart:ffi';
import 'dart:io';

typedef _GetFgNative = IntPtr Function();
typedef _GetFg = int Function();
typedef _SetPosNative = Int32 Function(
    IntPtr hwnd, IntPtr after, Int32 x, Int32 y, Int32 cx, Int32 cy, Uint32 f);
typedef _SetPos = int Function(
    int hwnd, int after, int x, int y, int cx, int cy, int f);

int _hwnd = 0;

/// Windows'ta pencereyi hep ustte tutar / birakir (window_manager gerekmez).
bool setAlwaysOnTop(bool on) {
  if (!Platform.isWindows) return false;
  try {
    final u = DynamicLibrary.open('user32.dll');
    final setPos = u.lookupFunction<_SetPosNative, _SetPos>('SetWindowPos');
    if (_hwnd == 0) {
      final fg = u.lookupFunction<_GetFgNative, _GetFg>('GetForegroundWindow');
      _hwnd = fg();
    }
    if (_hwnd == 0) return false;
    // HWND_TOPMOST = -1, HWND_NOTOPMOST = -2
    // SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
    return setPos(_hwnd, on ? -1 : -2, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010) !=
        0;
  } catch (_) {
    return false;
  }
}
