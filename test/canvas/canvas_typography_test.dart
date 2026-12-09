import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_typography.dart';

import '../support/app_font.dart';

/// 画布文字排版底层（2026-12-09）：palt 标点半宽化，与 AppTheme.cjkPalt 同值。
/// 画布走 ui.Paragraph（不经过 TextSpan），所以单独钉这条路径。
void main() {
  test('画布 palt 常量只有 palt，绝不含 halt', () {
    expect(
      kCanvasPalt.map((ui.FontFeature f) => f.feature).toList(),
      <String>['palt'],
      reason: 'palt+halt 同时开会让标点宽度变 0（探针实测）',
    );
  });

  testWidgets('ui.Paragraph 路径下 palt 把全角标点压到半宽', (tester) async {
    await loadAppFont();

    double width(String text, List<ui.FontFeature>? features) {
      final ui.ParagraphBuilder builder = ui.ParagraphBuilder(
        ui.ParagraphStyle(fontSize: 100),
      );
      builder.pushStyle(
        ui.TextStyle(fontFamily: 'SourceHanSansSC-VF', fontFeatures: features),
      );
      builder.addText(text);
      final ui.Paragraph p = builder.build()
        ..layout(const ui.ParagraphConstraints(width: 2000));
      return p.maxIntrinsicWidth;
    }

    expect(width('。', kCanvasPalt), lessThan(width('。', null)));
    expect(width('国', kCanvasPalt), closeTo(width('国', null), 0.5));
  });
}
