import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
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
}
