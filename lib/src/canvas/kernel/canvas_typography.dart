import 'dart:ui' as ui;

/// 画布文字排版底层（kernel 内部，2026-12-09）。
///
/// 与 `AppTheme.cjkPalt` **同值不同定义点**：kernel 不许 import 外层 theme
/// （架构测试 §2 锁住），所以这里在 dart:ui 层复刻一份。改 palt 策略时
/// **两处必须同步**（见 project conventions §5.1.3b）。
///
/// ⚠️ 永远不要加 `halt`：思源黑体 VF 同时带 palt/halt，两者同时开
/// ⇒ 标点宽度变 0（探针实测）。
const List<ui.FontFeature> kCanvasPalt = <ui.FontFeature>[
  ui.FontFeature.enable('palt'),
];

/// 画布**块内文字的统一世界字号档**（2026-12-17 用户定）。
///
/// 规则：所有画布块（卡片 / 思维导图节点 / 分组标签 / 以后新增的组件）的字号
/// 一律从这里取，且**世界字号固定、不随 item.rect 或布局等比缩放** —— 缩放只由
/// 相机统一管。这样同一相机缩放下所有块文字一样大、能一起看完；放大看某一块时
/// 其它块的字也按同一倍率放大、依然清楚。
///
/// 两个层级（**仅此两档**，新组件别再另起字号）：
/// - [bodySize]/[bodyLineHeight]：正文（卡片正文 / 导图节点文字）；
/// - [labelSize]/[labelLineHeight]：附属标签（分组框标题等辅助信息）。
abstract final class CanvasBlockText {
  /// 正文档：14px / 行高 1.4（与旧 `CardMetrics` 同值，卡片/导图统一用它）。
  static const double bodySize = 14;
  static const double bodyLineHeight = 1.4;

  /// 附属标签档：12px / 行高 1.35（旧分组框标题的 12px，提为统一令牌）。
  static const double labelSize = 12;
  static const double labelLineHeight = 1.35;
}
