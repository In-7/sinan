import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';

/// 右键创建菜单的落点闸门（2026-12-03）：菜单弹出位置用全局坐标，
/// 块落点用**画布局部坐标**——两者差侧栏/标题栏偏移，混用会错位。
void main() {
  testWidgets('画布有布局偏移时，右键创建的块落在点击的局部坐标', (tester) async {
    final CanvasController c = CanvasController(
      newBlockId: () => 'uuid-test',
    );
    // 模拟真实布局：画布不在窗口左上角，而是被侧栏/标题栏推到 (280, 60)。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: <Widget>[
              const Positioned(left: 0, top: 0, width: 280, height: 600, child: SizedBox()),
              Positioned(
                left: 280,
                top: 60,
                width: 800,
                height: 600,
                child: CanvasView(
                  controller: c,
                  backgroundColor: const Color(0xFFFFFFFF),
                  gridColor: const Color(0xFFEEEEEE),
                  accentColor: const Color(0xFF3366FF),
                  staleColor: const Color(0xFFFF8800),
                  inkColor: const Color(0xFF1F1F1F),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // 在画布内的局部 (100, 100) 右键 ⇒ 全局 (380, 160)。
    const Offset local = Offset(100, 100);
    const Offset global = Offset(380, 160);
    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.addPointer(location: global);
    await gesture.down(global);
    await tester.pumpAndSettle();

    // 菜单里选「卡片」——落点应是局部坐标换算出的世界坐标。
    await tester.tap(find.text('卡片'));
    await tester.pumpAndSettle();

    expect(c.document.items, hasLength(1));
    expect(c.document.items.single.rect.center, local);
    await gesture.up();
    c.dispose();
  });

  testWidgets('拉线落空弹创建菜单，选形状⇒建块并自动连边', (tester) async {
    final CanvasController c = CanvasController(newBlockId: () => 'uuid-test');
    // 先放一个起点形状（屏幕/世界坐标一致，无相机偏移）。
    final ShapeItem from = ShapeItem(
      id: 'shape-from',
      rect: const Rect.fromLTWH(100, 100, 100, 60),
      kind: CanvasShapeKind.rectangle,
      color: const Color(0xFF000000),
    );
    c.document.addItem(from);
    c.setTool(CanvasTool.connect);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: CanvasView(
              controller: c,
              backgroundColor: const Color(0xFFFFFFFF),
              gridColor: const Color(0xFFEEEEEE),
              accentColor: const Color(0xFF3366FF),
              staleColor: const Color(0xFFFF8800),
              inkColor: const Color(0xFF1F1F1F),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 从起点右边 (200,130) 拉到空白 (450,130)：落空 ⇒ 应弹菜单。
    final TestGesture drag = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await drag.addPointer(location: const Offset(200, 130));
    await drag.down(const Offset(200, 130));
    await drag.moveTo(const Offset(450, 130));
    await drag.up();
    await tester.pumpAndSettle();

    expect(find.text('连接新建'), findsOneWidget, reason: '落空应弹创建菜单');
    await tester.tap(find.text('形状').last);
    await tester.pumpAndSettle();

    expect(c.document.items, hasLength(2));
    expect(c.document.edges, hasLength(1));
    expect(c.document.edges.single.fromItemId, 'shape-from');
    expect(c.document.edges.single.toItemId, c.document.items.last.id);
    c.dispose();
  });
}
