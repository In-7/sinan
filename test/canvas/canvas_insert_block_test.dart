import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_insert_defaults.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';

/// 统一插入入口的闸门（2026-12-03）：右键/命令面板/快捷键共用 [insertBlock]，
/// 保证每类块的尺寸、落点、选中、撤销口径一致。
void main() {
  CanvasController makeController() => CanvasController(
    newBlockId: () => 'block-uuid-${DateTime.now().microsecondsSinceEpoch}',
  );

  test('每类块都落进文档、固定世界尺寸、落地即选中、可撤销', () {
    for (final CanvasInsertKind kind in CanvasInsertKind.values) {
      final CanvasController c = makeController();
      final CanvasItem item = c.insertBlock(kind, worldPosition: const Offset(100, 200));

      expect(c.document.items, <CanvasItem>[item]);
      expect(c.selectedItems, <CanvasItem>[item]);
      expect(c.tool, CanvasTool.select);
      expect(item.rect.center, const Offset(100, 200));

      final Size expected = switch (kind) {
        CanvasInsertKind.card => CanvasInsertDefaults.card,
        CanvasInsertKind.image => const Size.square(CanvasInsertDefaults.imageLongEdge),
        CanvasInsertKind.shape => CanvasInsertDefaults.shapeClick,
        CanvasInsertKind.mindMap => CanvasInsertDefaults.mindMap,
        CanvasInsertKind.group => CanvasInsertDefaults.shapeClick,
      };
      expect(item.rect.size, expected, reason: '$kind 尺寸应走固定世界值');

      c.undo();
      expect(c.document.items, isEmpty, reason: '$kind 插入应可撤销');
      c.dispose();
    }
  });

  test('卡片 blockId 由注入的生成器提供（宿主注入 uuid）', () {
    int seq = 0;
    final CanvasController c = CanvasController(
      newBlockId: () => 'uuid-${++seq}',
    );
    final CanvasItem item = c.insertBlock(CanvasInsertKind.card);
    expect(item, isA<CardItem>());
    expect((item as CardItem).blockId, 'uuid-1');
    c.dispose();
  });

  test('不传落点时落在视口中心（命令面板口径）', () {
    final CanvasController c = makeController();
    c.setViewport(const Size(800, 600));
    final CanvasItem item = c.insertBlock(CanvasInsertKind.shape);
    expect(
      item.rect.center,
      c.camera.screenToWorld(const Offset(400, 300)),
    );
    c.dispose();
  });

  test('右键按下不进入平移流水线（不泄漏 panPointer）', () {
    final CanvasController c = makeController();
    c.onPointerDown(const PointerDownEvent(
      pointer: 1,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
      position: Offset(100, 100),
    ));
    c.onPointerMove(const PointerMoveEvent(
      pointer: 1,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
      position: Offset(200, 200),
    ));
    expect(c.camera.translation, Offset.zero, reason: '右键拖不该平移画布');
    c.dispose();
  });
}
