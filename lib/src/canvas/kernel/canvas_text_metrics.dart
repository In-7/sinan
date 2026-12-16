import 'dart:ui';

/// 画布文字的**唯一布局度量权威**（2026-12-13，统一渲染管线 P0）。
///
/// 静态渲染（`ui.Paragraph`，走 [CanvasItem.paint] 与离屏导出）与编辑渲染
/// （`EditableText` widget overlay）都从本模块取 origin / textBox / lineBox，
/// 消除"置顶 / 变小"的双口径 bug。
///
/// 根因（两个独立 bug 叠加，详见 PATCHES / 规划）：
/// - **变小**：导图编辑浮层字号漏乘内部等比因子 `s`（`mapTransform().scale`）。
///   静态在 `canvas.scale(s)` 里用字号 F 画，屏幕视觉字号 = F × s × cameraScale；
///   编辑浮层此前只写 F × cameraScale。padding 同样漏乘 s。
/// - **置顶**：静态按 `(boxH − F×lineHeight)/2` 手算居中；编辑靠 TextField 的
///   `TextAlignVertical.center`——两者行盒口径不同。
///
/// **坐标口径**：本模块一切输出都是**自然/世界单位**（导图节点的 132×38 自然
/// 坐标，卡片的 rect 世界尺寸）。调用方负责换算：
/// - 静态 adapter：直接在 `canvas.scale(s)` 内使用（外层 camera 再乘 cameraScale）；
/// - 编辑 adapter：所有输出统一乘 `s × cameraScale` 得到屏幕像素。
/// 这样两边共用一套公式，结构上不可能再漂移。
///
/// **纯函数、零依赖**：只 import dart:ui（[Rect]/[Offset] 类型），不依赖
/// widget / theme / camera。富文本 span 的构造不属于本模块（adapter 各自负责）。

/// 文字布局模式。
enum CanvasTextMode {
  /// 导图节点：单行、水平垂直居中、超长省略（对应 `maxLines:1, ellipsis:'…'`）。
  singleCentered,

  /// 卡片：多行、左上顶对齐、由调用方 clip（对应 RichTextParser + clipRect）。
  multiTop,
}

/// [layoutText] 的结果（自然/世界单位，调用方再 × `s × cameraScale`）。
class CanvasTextLayout {
  const CanvasTextLayout({
    required this.origin,
    required this.textBox,
    required this.lineBox,
  });

  /// 文字绘制起点：`canvas.drawParagraph` 的 offset / 编辑浮层 Positioned.topLeft。
  final Offset origin;

  /// 文字可用矩形（已扣 padding；据此设 ParagraphConstraints.width / 浮层 width）。
  final Rect textBox;

  /// 单行行盒高度 = fontSize × lineHeight。
  /// 静态用它手算居中；编辑用它 `SizedBox(height:)` 钉死行盒（替代 TextField 的居中）。
  final double lineBox;
}

/// 计算文字布局——唯一的几何权威。
///
/// [boxW]/[boxH] 容器尺寸，[pad] 四周内边距，[mode] 决定居中还是顶对齐。
/// 公式刻意与现有静态渲染逐项对应，便于 P1 接入时验证字节等价：
/// - 导图：`origin = (pad, (boxH − lineBox)/2)`，`textBox.width = boxW − 2·pad`
///   （= `_paintNodes` 的 `Offset(p.x+textPadding, p.y+(nodeHeight−textH)/2)`）
/// - 卡片：`origin = (pad, pad)`，`textBox = box.deflate(pad)`
///   （= `CardItem.paint` 的 `rect.deflate(CardMetrics.padding)`）
CanvasTextLayout layoutText({
  required double boxW,
  required double boxH,
  required double fontSize,
  required double lineHeight,
  required double pad,
  required CanvasTextMode mode,
}) {
  final double lineBox = fontSize * lineHeight;
  final Offset origin = switch (mode) {
    CanvasTextMode.singleCentered => Offset(pad, (boxH - lineBox) / 2),
    CanvasTextMode.multiTop => Offset(pad, pad),
  };
  final Rect textBox = switch (mode) {
    // paragraph 宽度 = boxW − 2·pad；textAlign.center 在该宽度内水平居中。
    CanvasTextMode.singleCentered =>
      Rect.fromLTWH(pad, origin.dy, boxW - pad * 2, lineBox),
    CanvasTextMode.multiTop =>
      Rect.fromLTWH(pad, pad, boxW - pad * 2, boxH - pad * 2),
  };
  return CanvasTextLayout(origin: origin, textBox: textBox, lineBox: lineBox);
}
