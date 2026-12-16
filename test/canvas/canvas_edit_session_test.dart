import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';

/// 编辑态状态机闸门（2026-12-13）：`EditSession` 收口后，编辑目标一旦被
/// 删除 / 撤销移除，编辑态必须自动收口（不悬空、不残留 hiddenTextNodeId）。
/// 另钉「会话不可拆分」：isEditing 为 true 时 itemId/nodeId/controller 必齐。
void main() {
  CardItem card({String id = 'c1'}) => CardItem(
        id: id,
        rect: const Rect.fromLTWH(0, 0, 200, 120),
        blockId: 'blk-$id',
      );

  MindMapItem mind() => MindMapItem(
        id: 'm1',
        rect: const Rect.fromLTWH(0, 0, 400, 300),
        root: MindNode(
          id: 'root',
          text: '中心',
          children: <MindNode>[MindNode(id: 'a', text: '甲')],
        ),
      );

  test('会话不可拆分：编辑态下 itemId / controller 齐全；未编辑时全空', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem cd = card();
    c.document.addItem(cd);

    expect(c.isEditing, isFalse);
    expect(c.editingItemId, isNull);
    expect(c.textEditController, isNull);

    c.beginEdit(cd.id);
    expect(c.isEditing, isTrue);
    expect(c.editingItemId, cd.id);
    expect(c.editingNodeId, isNull);
    expect(c.textEditController, isNotNull);

    c.cancelEdit();
    expect(c.isEditing, isFalse);
    expect(c.editingItemId, isNull);
    expect(c.textEditController, isNull);
  });

  test('编辑卡片过程中删除该卡片 ⇒ 编辑态自动收口（不再悬空）', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem cd = card();
    c.document.addItem(cd);
    c.selectItems(<CanvasItem>[cd]);
    c.beginEdit(cd.id);
    expect(c.isEditing, isTrue);

    c.deleteSelection(); // 把正在编辑的卡片删掉

    expect(c.isEditing, isFalse, reason: '目标已不在文档 ⇒ 会话必须收口');
    expect(c.editingItemId, isNull);
    expect(c.textEditController, isNull);
    // 收口后再提交不应崩，也不应写入已删除的卡片。
    c.commitEdit();
    expect(c.isEditing, isFalse);
  });

  test('编辑导图节点时撤销「新建节点」⇒ 节点没了，编辑态收口且 hidden 标记清空', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final MindMapItem m = mind();
    c.document.addItem(m);

    // 建一个新节点（进撤销栈），然后进编辑它。
    final String? newId = c.editMindNode('child', m.id, 'a');
    expect(newId, isNotNull);
    c.beginMindNodeEdit(m.id, newId!);
    expect(c.isEditing, isTrue);
    expect(m.hiddenTextNodeId, newId);

    // 撤销把新节点删掉 ⇒ 编辑目标消失。
    c.undo();

    expect(c.isEditing, isFalse, reason: '撤销后节点不存在 ⇒ 会话必须收口');
    expect(m.hiddenTextNodeId, isNull, reason: '隐藏标记也要清掉，否则原文字永久隐身');
  });

  test('编辑导图节点时撤销「添加导图」⇒ 整张导图消失，编辑态收口', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final MindMapItem m = mind();
    c.document.addItem(m); // 入撤销栈
    c.beginMindNodeEdit(m.id, 'a');
    expect(c.isEditing, isTrue);

    c.undo(); // 撤销添加 ⇒ 导图被移出文档

    expect(c.isEditing, isFalse, reason: '撤销让导图消失 ⇒ 会话必须收口');
    expect(c.editingItemId, isNull);
  });

  test('切换编辑目标：旧会话先提交（文本保存），新会话接管', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem a = card(id: 'a1');
    final CardItem b = card(id: 'b1');
    c.document.addItem(a);
    c.document.addItem(b);

    c.beginEdit(a.id);
    c.textEditController!.text = 'A 的新文本';
    c.beginEdit(b.id); // 直接切到另一张卡

    expect(a.text, 'A 的新文本', reason: '旧会话应被提交');
    expect(c.editingItemId, b.id);
    expect(c.editingNodeId, isNull);
  });

  test('对非可编辑目标 begin 是安全的 no-op（不产生半截会话）', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final ShapeItem shape = ShapeItem(
      id: 's1',
      rect: const Rect.fromLTWH(0, 0, 50, 50),
      kind: CanvasShapeKind.rectangle,
      color: const Color(0xFF000000),
    );
    c.document.addItem(shape);

    c.beginEdit('s1'); // 不是 CardItem
    expect(c.isEditing, isFalse);
    expect(c.textEditController, isNull);

    c.beginMindNodeEdit('s1', 'any'); // 不是 MindMapItem
    expect(c.isEditing, isFalse);
    expect(c.textEditController, isNull);
  });
}
