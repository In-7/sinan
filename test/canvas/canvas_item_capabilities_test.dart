import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';

/// 组件能力声明（2026-12-10，对标 Heptabase/tldraw/FigJam 校准版）：
/// linkTargetId / canBind / canResize / textEdit 四项，沿用 colorSlot 范式。
/// 钉死默认值与各组件覆写；canGroup 刻意不设（groupId 是数据属性）。
void main() {
  test('基类默认能力：本地对象、可连可缩、无文本编辑', () {
    final CanvasItem local = ShapeItem(
      rect: const Rect.fromLTWH(0, 0, 100, 80),
      kind: CanvasShapeKind.rectangle,
      color: const ui.Color(0xFF000000),
    );
    expect(local.linkTargetId, isEmpty, reason: '非 CardItem 没有库身份');
    expect(local.canBind, isTrue, reason: '当前所有 item 都能连线');
    expect(local.canResize, isTrue, reason: 'resize 对当前所有 item 生效');
    expect(local.textEdit, CanvasTextEditKind.none);
  });

  test('CardItem：唯一库对象（blockId）+ 整卡文本编辑', () {
    final CardItem card = CardItem(
      rect: const Rect.fromLTWH(0, 0, 160, 110),
      blockId: 'blk-42',
    );
    expect(card.linkTargetId, 'blk-42');
    expect(card.textEdit, CanvasTextEditKind.card);
  });

  test('MindMapItem：节点级文本编辑，无库身份', () {
    final MindMapItem mind = MindMapItem(
      rect: const Rect.fromLTWH(0, 0, 200, 150),
      root: MindNode(text: '根'),
    );
    expect(mind.linkTargetId, isEmpty);
    expect(mind.textEdit, CanvasTextEditKind.mindNode,
        reason: '导图是节点级编辑，不能与整卡合并成一个 bool');
    expect(
      mind.canResize,
      isFalse,
      reason: '导图固定世界字号/节点尺寸（布局自动适配 rect）⇒ 不开放角点缩放',
    );
  });

  test('分组框/图片：无库身份、无文本编辑（能力默认值未被误覆写）', () {
    final CanvasItem group = CanvasGroupItem(
      rect: const Rect.fromLTWH(0, 0, 300, 200),
    );
    final CanvasItem image = ImageItem(
      rect: const Rect.fromLTWH(0, 0, 120, 90),
      src: 'x.png',
    );
    for (final CanvasItem item in <CanvasItem>[group, image]) {
      expect(item.linkTargetId, isEmpty);
      expect(item.textEdit, CanvasTextEditKind.none);
    }
  });

  test('canGroup 刻意不是能力位：groupId 是基类数据属性，所有 item 可归组', () {
    const Rect rect = Rect.fromLTWH(0, 0, 100, 80);
    final List<CanvasItem> all = <CanvasItem>[
      ShapeItem(
        rect: rect,
        kind: CanvasShapeKind.rectangle,
        color: const ui.Color(0xFF000000),
      ),
      CardItem(rect: rect, blockId: 'b'),
      ImageItem(rect: rect, src: 'x'),
      CanvasGroupItem(rect: rect),
      MindMapItem(rect: rect, root: MindNode(text: 'r')),
    ];
    for (final CanvasItem item in all) {
      expect(item.groupId, isNull, reason: '所有 item 都有 groupId 字段');
    }
  });
}
