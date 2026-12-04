import 'package:flutter/widgets.dart';

/// 统一动效：220ms easeOutCubic，尊重系统"减少动画"与应用内开关。
class Motion {
  Motion._();

  static const int defaultMs = 220;

  static bool reduced(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    return media?.disableAnimations ?? false;
  }

  static Duration of(BuildContext context, {int ms = defaultMs}) =>
      reduced(context) ? Duration.zero : Duration(milliseconds: ms);

  static const Curve curve = Curves.easeOutCubic;
}
