import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/canvas/canvas_surface.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_media.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 画布「空白处回车建节点」（2026-12-09）：画布 = 无限输入图，裸回车即建卡
/// 并进编辑态，补齐键盘输入闭环。
void main() {
  Future<CanvasController> pumpSurface(WidgetTester tester) async {
    final CanvasController controller = CanvasController();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: CanvasSurface(
            controller: controller,
            media: const RelativeMediaResolver('/data/sinan'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('非编辑态裸回车 ⇒ 建卡 + 自动进编辑；编辑态回车不重复建',
      (tester) async {
    final CanvasController c = await pumpSurface(tester);
    expect(c.document.items, isEmpty, reason: '前置：空画布');
    expect(c.isEditing, isFalse);

    // CanvasSurface 的 Focus autofocus=true ⇒ 键盘事件落到它。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(c.document.items, hasLength(1), reason: '裸回车应在视口中心建一张卡');
    expect(c.isEditing, isTrue, reason: '建完应立刻进编辑态');
    final String? editingId = c.editingItemId;
    expect(editingId, c.document.items.single.id);
    // 落点 = 视口中心（世界坐标）。
    expect(
      c.document.items.single.rect.center,
      c.camera.screenToWorld(c.viewport.center(Offset.zero)),
    );

    // 编辑态回车：由浮层 TextField 消费（提交），不能冒泡建第二张卡。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.document.items, hasLength(1), reason: '编辑态回车不该再建卡');

    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets('带修饰键的回车不建卡（Ctrl/Shift 留给将来）', (tester) async {
    final CanvasController c = await pumpSurface(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(c.document.items, isEmpty, reason: 'Ctrl+Enter 不该建卡');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(c.document.items, isEmpty, reason: 'Shift+Enter 不该建卡');

    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
