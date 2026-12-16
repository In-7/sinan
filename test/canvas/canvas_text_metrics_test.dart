import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_text_metrics.dart';

/// 统一渲染管线 P0 闸门：唯一度量模块的公式必须与**现有静态渲染**逐项等价，
/// 这样 P1（静态 adapter 接入）能做到行为不变、P2（编辑 adapter）有权威可依。
void main() {
  group('导图单行居中（对应 MindMapItem._paintNodes / _paragraphOf）', () {
    // MindMapMetrics: nodeWidth=132, nodeHeight=38, fontSize=13, lineHeight=1.3, textPadding=8
    CanvasTextLayout mind() => layoutText(
      boxW: 132,
      boxH: 38,
      fontSize: 13,
      lineHeight: 1.3,
      pad: 8,
      mode: CanvasTextMode.singleCentered,
    );

    test('lineBox = fontSize × lineHeight = 16.9', () {
      expect(mind().lineBox, closeTo(13 * 1.3, 1e-9));
    });

    test('origin = (pad, (boxH − lineBox)/2) —— 与静态手算偏移字节等价', () {
      final CanvasTextLayout l = mind();
      expect(l.origin.dx, 8);
      expect(l.origin.dy, closeTo((38 - 13 * 1.3) / 2, 1e-9));
      // 静态原文：p.dy + (MindMapMetrics.nodeHeight − textH) / 2
      const double textH = 13 * 1.3;
      expect(l.origin.dy, closeTo((38 - textH) / 2, 1e-9));
    });

    test('textBox = 扣 padding 后整宽、行盒高（textAlign.center 在其中水平居中）', () {
      final Rect box = mind().textBox;
      expect(box.left, 8);
      expect(box.width, 132 - 16);
      expect(box.height, closeTo(13 * 1.3, 1e-9));
    });
  });

  group('卡片多行顶对齐（对应 CardItem.paint 的 rect.deflate(padding)）', () {
    // CardMetrics: fontSize=14, lineHeight=1.4, padding=8
    CanvasTextLayout card({
      double boxW = 200,
      double boxH = 120,
    }) =>
        layoutText(
          boxW: boxW,
          boxH: boxH,
          fontSize: 14,
          lineHeight: 1.4,
          pad: 8,
          mode: CanvasTextMode.multiTop,
        );

    test('origin = (pad, pad)', () {
      expect(card().origin, const Offset(8, 8));
    });

    test('textBox = box.deflate(pad) —— 与静态 clipRect 区域字节等价', () {
      final Rect box = card(boxW: 200, boxH: 120).textBox;
      expect(box, const Rect.fromLTWH(8, 8, 184, 104));
    });

    test('lineBox 是单行高度 19.6（多行总高由 adapter 按实际行数累加）', () {
      expect(card().lineBox, closeTo(14 * 1.4, 1e-9));
    });
  });

  test('纯函数口径：swap mode 不改变 lineBox（lineBox 只依赖字号与行高）', () {
    final CanvasTextLayout a = layoutText(
      boxW: 132,
      boxH: 38,
      fontSize: 13,
      lineHeight: 1.3,
      pad: 8,
      mode: CanvasTextMode.singleCentered,
    );
    final CanvasTextLayout b = layoutText(
      boxW: 132,
      boxH: 38,
      fontSize: 13,
      lineHeight: 1.3,
      pad: 8,
      mode: CanvasTextMode.multiTop,
    );
    expect(a.lineBox, b.lineBox);
  });

  test('坐标口径契约：输出是自然单位，不含 s / cameraScale（由 adapter 统一乘）', () {
    // 这条钉死 seam 契约：度量模块永远不感知缩放，避免 s 漏乘再次发生。
    final CanvasTextLayout l = layoutText(
      boxW: 132,
      boxH: 38,
      fontSize: 13,
      lineHeight: 1.3,
      pad: 8,
      mode: CanvasTextMode.singleCentered,
    );
    // 若度量模块错误地把某个缩放常量烤进去，这些值会变。
    expect(l.origin.dx, 8);
    expect(l.textBox.width, 116);
  });
}
