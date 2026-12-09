// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk show DefaultMaterialLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/canvas/canvas_surface.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_media.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 编辑态键盘守卫回归闸门（2026-12-02 用户实报 bug）：
/// 导图节点编辑时按 Delete，若键盘事件冒泡到 CanvasSurface 的全局
/// deleteSelection()，整张导图 item 会被删掉。编辑态下祖先必须吞掉所有键。
void main() {
  testWidgets('编辑态按 Delete 不删导图 item（祖先键盘守卫）', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final CanvasController c = CanvasController();
    addTearDown(c.dispose);

    final MindMapItem item = MindMapItem(
      rect: const Rect.fromLTWH(50, 50, 400, 300),
      root: MindNode(
        id: 'root',
        text: '中心',
        children: <MindNode>[MindNode(id: 'a', text: '甲')],
      ),
    );
    c.document.addItem(item);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          sdk.DefaultMaterialLocalizations.delegate,
        ],
        home: Scaffold(
          body: CanvasSurface(
            controller: c,
            media: const RelativeMediaResolver('/data/sinan'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 选中导图 + 进入节点编辑（模拟"点选中→再点节点"的结果）。
    c.setTool(CanvasTool.select);
    c.beginMindNodeEdit(item.id, 'a');
    await tester.pumpAndSettle();
    expect(c.isEditing, isTrue);

    // 选中态 + Delete：若冒泡到祖先的 deleteSelection()，导图 item 会被删。
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(c.document.itemById(item.id), isNotNull, reason: '导图 item 不能被删');
  });
}
