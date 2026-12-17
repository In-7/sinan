import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 「主题预设」配色家族闸门（2026-12-17 重配）。
///
/// 预设只染窗口 / 标题条（强调色恒定包豪斯蓝），所以它们的唯一职责是"放在
/// 同一排 8 个圆点里看着是一家人"：
/// - **明度齐**（L\* 80±1，落在设计的 75~88 中等偏浅区间）：旧 8 色跨 70.6~83.7，
///   雾蓝明显重一截；且必须与白面板卡（L\* 99）拉开才能让环缝可见；
/// - **彩度齐**（C\* 15~19；两个「微色」档 灰蓝 / 橄榄 放宽到 8~16）：旧 8 色跨
///   10.5~39.4（浅琥珀过艳、灰蓝太小像默认中性）；
/// - **不重复**：任意两色不能是同一色（无重复 RGB）。
void main() {
  ({double l, double c}) lab(Color color) {
    double lin(double v) =>
        v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    final double r = lin(color.r);
    final double g = lin(color.g);
    final double b = lin(color.b);
    final double x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
    final double y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    final double z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
    double f(double t) =>
        t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
    final double fx = f(x), fy = f(y), fz = f(z);
    final double l = 116 * fy - 16;
    final double a = 500 * (fx - fy);
    final double b2 = 200 * (fy - fz);
    return (l: l, c: math.sqrt(a * a + b2 * b2));
  }

  test('主题预设统一在「中等偏浅 + 低饱和」家族（L* ∈ [75,88]，C* ≤ 20）', () {
    const List<Color> presets = AppTheme.themePresets;
    expect(presets, hasLength(8));

    for (final Color seed in presets) {
      final String hex =
          '#${seed.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
      final ({double l, double c}) m = lab(seed);
      expect(
        m.l,
        inInclusiveRange(75, 88),
        reason: '$hex 的 L*=${m.l.toStringAsFixed(1)} 不在中等偏浅档（75~88）',
      );
      expect(
        m.c,
        lessThanOrEqualTo(20),
        reason: '$hex 的 C*=${m.c.toStringAsFixed(1)} 太艳（应 ≤20，低饱和家族）',
      );
    }
  });

  test('明度 / 彩度收敛：8 个预设像同一个调色板（L* 跨 ≤4，C* 跨 ≤12）', () {
    final List<({double l, double c})> ms =
        AppTheme.themePresets.map(lab).toList();
    final double lMin = ms.map((m) => m.l).reduce(math.min);
    final double lMax = ms.map((m) => m.l).reduce(math.max);
    final double cMin = ms.map((m) => m.c).reduce(math.min);
    final double cMax = ms.map((m) => m.c).reduce(math.max);
    expect(
      lMax - lMin,
      lessThanOrEqualTo(4),
      reason: '明度跨度过大（${lMin.toStringAsFixed(1)}~${lMax.toStringAsFixed(1)}）'
          '——同一排圆点会有的轻有的重',
    );
    expect(
      cMax - cMin,
      lessThanOrEqualTo(12),
      reason: '彩度跨度过大（${cMin.toStringAsFixed(1)}~${cMax.toStringAsFixed(1)}）'
          '——会有偏艳（糖果感）与偏灰（像默认中性）混在一起',
    );
  });

  test('无重复色', () {
    final Set<int> seen = <int>{};
    for (final Color seed in AppTheme.themePresets) {
      expect(seen.add(seed.toARGB32()), isTrue, reason: '主题预设出现重复色 $seed');
    }
  });

  ({double l, double c, double h}) labh(Color color) {
    double lin(double v) =>
        v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    final double r = lin(color.r);
    final double g = lin(color.g);
    final double b = lin(color.b);
    final double x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
    final double y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    final double z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
    double f(double t) =>
        t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
    final double fx = f(x), fy = f(y), fz = f(z);
    final double l = 116 * fy - 16;
    final double a = 500 * (fx - fy);
    final double b2 = 200 * (fy - fz);
    return (
      l: l,
      c: math.sqrt(a * a + b2 * b2),
      h: (math.atan2(b2, a) * 180 / math.pi) % 360,
    );
  }

  double hueDiff(double h1, double h2) {
    final double d = (h1 - h2).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  test('彩色预设 = 同色相微渐变；中性默认档仍是纯色（gradient == null）', () {
    expect(AppTheme.chromeGradient(null, Brightness.light), isNull);
    expect(AppTheme.chromeGradient(null, Brightness.dark), isNull);

    for (final Color seed in AppTheme.themePresets) {
      final LinearGradient? light =
          AppTheme.chromeGradient(seed, Brightness.light);
      expect(light, isNotNull, reason: '彩色预设应生成同色相微渐变');
      expect(light!.colors, hasLength(2));
      final ({double l, double c, double h}) a = labh(light.colors[0]);
      final ({double l, double c, double h}) b = labh(light.colors[1]);
      // 亮色两端都留在「中等偏浅」档（75~88），不能一端掉出档外。
      expect(a.l, inInclusiveRange(75, 88));
      expect(b.l, inInclusiveRange(75, 88));
      expect(a.c, lessThanOrEqualTo(22));
      expect(b.c, lessThanOrEqualTo(22));
      // 同色相：HSL 保 hue；8-bit 往返在 Lab 色相上仍有 ~2-3° 换算漂移
      // （远小于可辨阈），放宽到 4° —— 不是两种颜色硬接。
      expect(
        hueDiff(a.h, b.h),
        lessThanOrEqualTo(4),
        reason: '微渐变两端色相漂了（${a.h.toStringAsFixed(1)}° vs ${b.h.toStringAsFixed(1)}°）',
      );
      // 微：总明度差 3~6 L*（有渐变味道但不喧宾夺主）。
      final double dl = (a.l - b.l).abs();
      expect(dl, inInclusiveRange(3, 6));

      // 暗色：同样是渐变、同色相，且两端仍是「暗底」（onChrome 翻浅墨）。
      final LinearGradient? dark =
          AppTheme.chromeGradient(seed, Brightness.dark);
      expect(dark, isNotNull);
      expect(dark!.colors, hasLength(2));
      final ({double l, double c, double h}) da = labh(dark.colors[0]);
      final ({double l, double c, double h}) db = labh(dark.colors[1]);
      expect(hueDiff(da.h, db.h), lessThanOrEqualTo(4));
      expect(
        ThemeData.estimateBrightnessForColor(dark.colors[0]),
        Brightness.dark,
      );
      expect(
        ThemeData.estimateBrightnessForColor(dark.colors[1]),
        Brightness.dark,
      );
    }
  });
}
