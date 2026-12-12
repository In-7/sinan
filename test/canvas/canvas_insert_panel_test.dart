import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/canvas_insert_panel.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 插入面板补齐卡片/分组并按能力分类（2026-12-10）：
/// 库对象（卡片）→ 画布对象（图片/导图/分组）→ 几何装饰（矩形/椭圆）。
void main() {
  Future<CanvasController> pumpPanel(WidgetTester tester) async {
    final CanvasController c = CanvasController();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: CanvasInsertButton(
              controller: c,
              onInsertImage: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('插入面板按能力分三段，卡片/分组入口齐备', (tester) async {
    final CanvasController c = await pumpPanel(tester);
    await tester.tap(find.byTooltip('插入形状（按住拖拽定尺寸）/ 图片'));
    await tester.pumpAndSettle();

    // 三段标题（能力分类）。
    expect(find.text('库对象 · 跨画布同步'), findsOneWidget);
    expect(find.text('画布对象'), findsOneWidget);
    expect(find.text('几何装饰'), findsOneWidget);
    // 5 类入口齐全（矩形/椭圆/图片/导图 + 新增卡片/分组）。
    for (final String label in <String>[
      '卡片',
      '图片',
      '思维导图',
      '分组框',
      '矩形（拖拽定尺寸）',
      '椭圆（拖拽定尺寸）',
    ]) {
      expect(find.text(label), findsOneWidget, reason: '缺少插入入口：$label');
    }
    c.dispose();
  });

  testWidgets('点「卡片」建库对象（linkTargetId 非空），点「分组框」建容器', (tester) async {
    final CanvasController c = await pumpPanel(tester);
    await tester.tap(find.byTooltip('插入形状（按住拖拽定尺寸）/ 图片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('卡片'));
    await tester.pumpAndSettle();

    expect(c.document.items, hasLength(1));
    expect(c.document.items.single, isA<CardItem>());
    expect(
      c.document.items.single.linkTargetId,
      isNotEmpty,
      reason: '卡片是库对象，插入即分配 blockId',
    );

    await tester.tap(find.byTooltip('插入形状（按住拖拽定尺寸）/ 图片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分组框'));
    await tester.pumpAndSettle();

    expect(c.document.items, hasLength(2));
    expect(c.document.items.last, isA<CanvasGroupItem>());
    expect(c.document.items.last.linkTargetId, isEmpty, reason: '分组框是画布本地对象');
    c.dispose();
  });
}
