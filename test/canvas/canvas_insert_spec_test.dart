import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_insert_spec.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';

/// 三套插入菜单统一到一份 `CanvasInsertSpec`（2026-12-13）：
/// - 右键空白「新建」菜单
/// - 拉线落空「连接新建」菜单
/// - 插入面板（canvas_insert_panel.dart）
/// - 命令面板（commands.dart 的 canvas.insert.*）
/// 这条闸门钉两件事：① 规格覆盖全部 CanvasInsertKind（增删 kind 不会漏菜单）；
/// ② 拉线落空菜单跟着规格走——补齐了分组框（此前硬编码清单缺它）。
void main() {
  test('每个 CanvasInsertKind 恰好一条规格（不重不漏）', () {
    expect(
      kCanvasInsertSpecs.map((CanvasInsertSpec s) => s.kind).toSet(),
      CanvasInsertKind.values.toSet(),
      reason: '新增 CanvasInsertKind 必须在 kCanvasInsertSpecs 里登记规格',
    );
    expect(kCanvasInsertSpecs.length, CanvasInsertKind.values.length,
        reason: '同一 kind 不该重复登记');
    for (final CanvasInsertSpec spec in kCanvasInsertSpecs) {
      expect(spec.label, isNotEmpty);
      expect(canvasInsertSpecOf(spec.kind), spec);
    }
  });

  Widget host(CanvasController c, Widget child) => MaterialApp(
    home: Scaffold(
      body: SizedBox(width: 800, height: 600, child: child),
    ),
  );

  Widget canvasView(CanvasController c) => CanvasView(
    controller: c,
    backgroundColor: const Color(0xFFFFFFFF),
    gridColor: const Color(0xFFEEEEEE),
    accentColor: const Color(0xFF3366FF),
    staleColor: const Color(0xFFFF8800),
    inkColor: const Color(0xFF1F1F1F),
  );

  testWidgets('拉线落空「连接新建」菜单与规格同步（含分组框）', (tester) async {
    final CanvasController c = CanvasController(newBlockId: () => 'uuid-test');
    final ShapeItem from = ShapeItem(
      id: 'shape-from',
      rect: const Rect.fromLTWH(100, 100, 100, 60),
      kind: CanvasShapeKind.rectangle,
      color: const Color(0xFF000000),
    );
    c.document.addItem(from);
    c.setTool(CanvasTool.connect);

    await tester.pumpWidget(host(c, canvasView(c)));
    await tester.pump();

    // 从起点右边 (200,130) 拉到空白 (450,130)：落空 ⇒ 弹创建菜单。
    final TestGesture drag = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await drag.addPointer(location: const Offset(200, 130));
    await drag.down(const Offset(200, 130));
    await drag.moveTo(const Offset(450, 130));
    await drag.up();
    await tester.pumpAndSettle();

    expect(find.text('连接新建'), findsOneWidget, reason: '落空应弹创建菜单');
    for (final CanvasInsertSpec spec in kCanvasInsertSpecs) {
      expect(
        find.text(spec.label),
        findsOneWidget,
        reason: '落线菜单缺「${spec.label}」——未从 kCanvasInsertSpecs 驱动',
      );
    }

    // 选「分组框」：应建出容器块并自动连边（此前菜单没有这一项）。
    await tester.tap(find.text('分组框'));
    await tester.pumpAndSettle();
    expect(c.document.items, hasLength(2));
    expect(c.document.items.last, isA<CanvasGroupItem>());
    expect(c.document.edges, hasLength(1));
    expect(c.document.edges.single.fromItemId, 'shape-from');
    expect(c.document.edges.single.toItemId, c.document.items.last.id);
    c.dispose();
  });

  testWidgets('右键空白「新建」菜单与规格同步', (tester) async {
    final CanvasController c = CanvasController(newBlockId: () => 'uuid-test');
    await tester.pumpWidget(host(c, canvasView(c)));
    await tester.pump();

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.addPointer(location: const Offset(100, 100));
    await gesture.down(const Offset(100, 100));
    await tester.pumpAndSettle();

    for (final CanvasInsertSpec spec in kCanvasInsertSpecs) {
      expect(
        find.text(spec.label),
        findsOneWidget,
        reason: '右键菜单缺「${spec.label}」——未从 kCanvasInsertSpecs 驱动',
      );
    }
    await gesture.up();
    c.dispose();
  });
}
