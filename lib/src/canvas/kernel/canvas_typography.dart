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
