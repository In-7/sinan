import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_text_metrics.dart';

/// 统一渲染管线 P3 闸门：静态 ui.Paragraph 与唯一度量 layoutText 的**行盒口径**
/// 必须逐像素一致。这是"两套 adapter 共用一套度量"的结构性保证——
/// 未来改 fontSize / lineHeight / palt 时若只改一边，这条测试立刻红。
void main() {
  test('导图 spec：Paragraph.height == layoutText.lineBox（行盒口径一致）', () {
    const double fontSize = 13;
    const double lineHeight = 1.3;
    const double pad = 8;
    const double nodeWidth = 132;
    const double nodeHeight = 38;

    final CanvasTextLayout l = layoutText(
      boxW: nodeWidth,
      boxH: nodeHeight,
      fontSize: fontSize,
      lineHeight: lineHeight,
      pad: pad,
      mode: CanvasTextMode.singleCentered,
    );

    // 用与静态 _paragraphOf 相同的 ParagraphStyle 建段落。
    final ui.Paragraph p = (ui.ParagraphBuilder(ui.ParagraphStyle(
      fontSize: fontSize,
      height: lineHeight,
      textAlign: ui.TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
    ))
      ..addText('居中主题'))
        .build()
      ..layout(const ui.ParagraphConstraints(width: 132 - 16));

    // Skia 把行高向上取整到整像素（16.9 → 17），0.1 是正常舍入，不是口径漂移。
    expect(p.height, closeTo(l.lineBox, 0.2),
        reason: 'Paragraph 行盒必须≈layoutText.lineBox（允许整像素舍入），否则两边错位');
  });

  test('中心主题绘制 origin 落在行盒顶（与静态 drawParagraph offset 同口径）', () {
    const double fontSize = 13;
    const double lineHeight = 1.3;
    const double pad = 8;
    const double nodeWidth = 132;
    const double nodeHeight = 38;

    final CanvasTextLayout l = layoutText(
      boxW: nodeWidth,
      boxH: nodeHeight,
      fontSize: fontSize,
      lineHeight: lineHeight,
      pad: pad,
      mode: CanvasTextMode.singleCentered,
    );
    // 静态 _paintNodes 的 drawParagraph 点 = (p.x + pad, p.y + (nodeH − textH)/2)
    // 而段落内文字顶 = drawPoint.y + (paragraph.height − glyphHeight)/2 ≈ drawPoint.y
    // 关键断言：origin.y + lineBox/2 == nodeHeight/2（整行在节点里垂直居中）
    expect(l.origin.dy + l.lineBox / 2, closeTo(nodeHeight / 2, 1e-9),
        reason: '行盒中心必须落在节点几何中心——静态居中的本质');
  });

  test('卡片 spec：layoutText 返回相对坐标，shift(box.topLeft) 后 == rect.deflate', () {
    // 契约：layoutText 一切输出相对 box (0,0)，调用方若 box 不在原点须自行 shift。
    // 这条闸门钉住 P1 曾引入的 bug：CardItem._textRect 忘了 shift 导致文字平移丢失。
    const ui.Rect rect = ui.Rect.fromLTWH(10, 20, 200, 120);
    const double pad = 8;
    final CanvasTextLayout l = layoutText(
      boxW: rect.width,
      boxH: rect.height,
      fontSize: 14,
      lineHeight: 1.4,
      pad: pad,
      mode: CanvasTextMode.multiTop,
    );
    expect(l.origin, const ui.Offset(pad, pad), reason: 'origin 是相对坐标');
    expect(l.textBox, const ui.Rect.fromLTWH(8, 8, 184, 104));
    expect(l.textBox.shift(rect.topLeft), rect.deflate(pad),
        reason: 'shift 后与旧公式字节等价');
  });
}
