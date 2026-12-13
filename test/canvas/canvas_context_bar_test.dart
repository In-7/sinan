import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/canvas_surface.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_media.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 选中上下文条扩容（2026-12-10）：编辑按钮按 CanvasItem.textEdit 能力显示——
/// 单选卡片/导图出现，选中形状/多选不出现；点击进编辑态（与右键同路径）。
void main() {
  Future<CanvasController> pumpSurface(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CanvasSurface(
            controller: c,
            media: const RelativeMediaResolver('/data/sinan'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  final Finder editButton = find.byTooltip('编辑（再点一次 / Enter）');

  testWidgets('选中卡片：编辑按钮出现，点击进编辑态', (tester) async {
    final CanvasController c = await pumpSurface(tester);
    final CardItem card = CardItem(
      rect: const Rect.fromLTWH(100, 100, 180, 120),
      blockId: 'blk-x',
    );
    c.document.addItem(card);
    c.selectItems(<CanvasItem>[card]);
    await tester.pumpAndSettle();

    expect(editButton, findsOneWidget, reason: '卡片 textEdit=card ⇒ 显示编辑');
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    expect(c.isEditing, isTrue);
    expect(c.editingItemId, card.id);
  });

  testWidgets('选中导图：编辑按钮出现（节点级编辑能力）', (tester) async {
    final CanvasController c = await pumpSurface(tester);
    final MindMapItem mind = MindMapItem(
      rect: const Rect.fromLTWH(100, 100, 400, 300),
      root: MindNode(
        text: '中心',
        children: <MindNode>[MindNode(text: '甲')],
      ),
    );
    c.document.addItem(mind);
    c.selectItems(<CanvasItem>[mind]);
    await tester.pumpAndSettle();

    expect(editButton, findsOneWidget, reason: '导图 textEdit=mindNode ⇒ 显示编辑');
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    expect(c.isEditing, isTrue, reason: '带子节点的导图点编辑必须真能进编辑态');
    expect(c.editingItemId, mind.id);
    expect(c.editingNodeId, mind.root.id, reason: '右键/上下文条编辑 = 编辑中心主题');
  });

  testWidgets('选中形状 / 多选：编辑按钮不出现', (tester) async {
    final CanvasController c = await pumpSurface(tester);
    final ShapeItem shape = ShapeItem(
      rect: const Rect.fromLTWH(100, 100, 100, 80),
      kind: CanvasShapeKind.rectangle,
      color: const Color(0xFF000000),
    );
    c.document.addItem(shape);
    c.selectItems(<CanvasItem>[shape]);
    await tester.pumpAndSettle();
    expect(editButton, findsNothing, reason: '形状 textEdit=none ⇒ 不显示编辑');

    final CardItem card = CardItem(
      rect: const Rect.fromLTWH(300, 100, 180, 120),
      blockId: 'blk-y',
    );
    c.document.addItem(card);
    c.selectItems(<CanvasItem>[shape, card]);
    await tester.pumpAndSettle();
    expect(editButton, findsNothing, reason: '多选不显示编辑（beginEdit 只支持单选）');
  });
}
