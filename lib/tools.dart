import 'package:flutter/foundation.dart';

import 'ink.dart';

enum Tool { hand, pen, highlighter, eraser, lasso, mark, textBox, select }

/// Tum panellerin paylastigi arac durumu.
class ToolState extends ChangeNotifier {
  Tool tool = Tool.hand;
  Tool lastDrawTool = Tool.pen;
  int penSlot = 0;

  /// Soru isareti turu: 0 dogru, 1 yanlis, 2 bos, 3 yildiz.
  int markType = 1;
  bool hideInk = false;

  /// Kalemi actigindan beri yazilanlar ("Son yazdiklarimi sil").
  final Set<Stroke> recent = Set<Stroke>.identity();

  void Function(String msg)? toast;

  bool get drawing => tool != Tool.hand;

  /// Sadece dokunmayla calisan araclar (kaydirma acik kalir).
  bool get tapOnly => tool == Tool.mark || tool == Tool.textBox;

  void setTool(Tool t) {
    if (tool == Tool.hand && t != Tool.hand) recent.clear();
    if (t != Tool.hand) hideInk = false;
    tool = t;
    notifyListeners();
  }

  void changed() => notifyListeners();

  void say(String msg) => toast?.call(msg);
}
