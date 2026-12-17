import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/kernel/canvas_camera.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_painters.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';

/// 画布选中物体的**移动手柄**（顶边中点 ⠿）可读性闸门（2026-12-17 用户实报
/// "看不出来"）：
/// - 旧画法 = 6 颗裸蓝点（r=1.05、无背板、与 1.5px 蓝描边同色同位置）⇒ 融进边框；
/// - 新画法 = 白底药丸 20×14（圆角 4）+ accent 蓝描边 + 6 颗更大蓝点（r=1.4）
///   —— 与四角白底方块 / 旋转白底圆统一成「白底 + accent 描边」视觉语言。
/// - 悬停移动手柄 cursor 变 `move`（可拖信号）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ShapeItem shape() => ShapeItem(
    id: 's1',
    rect: const Rect.fromLTWH(100, 100, 160, 80),
    kind: CanvasShapeKind.rectangle,
    color: const Color(0xFF000000),
  );

  test('移动手柄画成白底药丸（不再是裸蓝点）', () async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(recorder);
    OverlayPainter(
      camera: CanvasCamera(),
      color: const Color(0xFF3366FF),
      selectedItems: <CanvasItem>[shape()],
    ).paint(canvas, const Size(400, 300));

    final ui.Image image = await recorder.endRecording().toImage(400, 300);
    final ByteData? data = await image.toByteData();
    // 移动手柄在顶边中点 (180, 100)；药丸 20×14 覆盖 x 170..190, y 93..107
    // （取 169..191 / 92..108 含 1px 余量）。
    int white = 0;
    int blue = 0;
    for (int y = 92; y <= 108; y++) {
      for (int x = 169; x <= 191; x++) {
        final int o = (y * 400 + x) * 4;
        final int r = data!.getUint8(o);
        final int g = data.getUint8(o + 1);
        final int b = data.getUint8(o + 2);
        final int a = data.getUint8(o + 3);
        if (a > 240 && r > 240 && g > 240 && b > 240) white++;
        if (a > 200 && b > 150 && b > r + 30) blue++;
      }
    }
    expect(
      white,
      greaterThan(80),
      reason: '移动手柄区域应有白底药丸（旧画法是裸蓝点、没有任何白色）',
    );
    expect(blue, greaterThan(10), reason: '白底上应有 accent 蓝点 / 蓝描边');
    image.dispose();
  });

  test('isOverMoveHandle：命中顶边中点（与拖拽同源 hitMove），别处不命中', () {
    final CanvasController c = CanvasController();
    final ShapeItem item = shape();
    c.document.addItem(item);
    c.setViewport(const Size(400, 300));

    // 没选中 ⇒ 不命中。
    expect(c.isOverMoveHandle(const Offset(180, 100)), isFalse);

    c.selectItems(<CanvasItem>[item]);
    expect(
      c.isOverMoveHandle(const Offset(180, 100)),
      isTrue,
      reason: '选中后顶边中点应是移动手柄命中区',
    );
    expect(c.isOverMoveHandle(const Offset(180, 90)), isTrue, reason: '10px 命中半径内');
    expect(c.isOverMoveHandle(const Offset(180, 140)), isFalse, reason: '物体中心不是手柄');
    c.dispose();
  });

  testWidgets('悬停移动手柄 ⇒ cursor 变 move；移开后回 basic', (tester) async {
    final CanvasController c = CanvasController();
    final ShapeItem item = shape();
    c.document.addItem(item);
    c.setViewport(const Size(800, 600));
    c.selectItems(<CanvasItem>[item]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: CanvasView(
              controller: c,
              backgroundColor: const Color(0xFF1A1A1A),
              gridColor: const Color(0xFF2A2A2A),
              accentColor: const Color(0xFF3366FF),
              staleColor: const Color(0xFFFF8800),
              inkColor: const Color(0xFFEEEEEE),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    MouseCursor cursorNow() => tester
        .widget<MouseRegion>(
          find
              .descendant(
                of: find.byType(CanvasView),
                matching: find.byType(MouseRegion),
              )
              .first,
        )
        .cursor;

    expect(cursorNow(), SystemMouseCursors.basic);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: const Offset(400, 300));
    await tester.pump();

    // 顶边中点 (180, 100) = 移动手柄。
    await mouse.moveTo(const Offset(180, 100));
    await tester.pump();
    expect(cursorNow(), SystemMouseCursors.move, reason: '悬停移动手柄应给可拖信号');

    // 移开 ⇒ 回 basic。
    await mouse.moveTo(const Offset(400, 300));
    await tester.pump();
    expect(cursorNow(), SystemMouseCursors.basic);
    await mouse.removePointer();
    c.dispose();
  });
}
