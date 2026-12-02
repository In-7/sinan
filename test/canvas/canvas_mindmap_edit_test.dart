import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';

/// 思维导图节点编辑闸门（第一步：编辑 UI + 块化前的地基）。
///
/// 钉四件事：
/// ① 几何命中：nodeAt 在自然坐标 / 缩放 / 旋转下都命中正确节点，空白不命中；
/// ② 四种树操作（Enter 同级 / Tab 子级 / Shift+Tab 提升 / Delete 删子树）结构与
///    布局重算正确；
/// ③ 命令层 undo/redo 逐条还原（树快照、invalidateLayout）；
/// ④ 提交/取消语义：提交写树、取消丢弃、noop 不入栈。
void main() {
  MindMapItem newItem() => MindMapItem(
    rect: const Rect.fromLTWH(0, 0, 600, 400),
    root: MindNode(
      id: 'root',
      text: '中心',
      children: <MindNode>[
        MindNode(
          id: 'a',
          text: '甲',
          children: <MindNode>[MindNode(id: 'a1', text: '甲一')],
        ),
        MindNode(id: 'b', text: '乙'),
      ],
    ),
  );

  group('几何：命中节点', () {
    test('节点自然矩形中心命中；空白不命中', () {
      final MindMapItem item = newItem();
      // nodeAt 收的是**世界坐标** ⇒ 用 nodeRect 的中心（而非自然坐标）。
      expect(item.nodeAt(item.nodeRect('a')!.center)?.id, 'a');
      expect(item.nodeAt(const Offset(-100, -100)), isNull);
      // 节点之间的垂直缝隙不命中任何节点。
      final Rect aRect = item.nodeRect('a')!;
      expect(item.nodeAt(aRect.center + Offset(0, aRect.height / 2 + 5)),
          isNull);
    });

    test('缩放 + 旋转后仍命中同一节点（nodeRect 与 nodeAt 同一套变换）', () {
      final MindMapItem small = MindMapItem(
        rect: const Rect.fromLTWH(0, 0, 300, 200),
        root: newItem().root,
      );
      final Rect? nodeRect = small.nodeRect('a1');
      expect(nodeRect, isNotNull);
      expect(small.nodeAt(nodeRect!.center)?.id, 'a1');

      final MindMapItem rotated = MindMapItem(
        rect: const Rect.fromLTWH(0, 0, 600, 400),
        angle: 0.5,
        root: newItem().root,
      );
      final Rect? r = rotated.nodeRect('b');
      expect(r, isNotNull);
      expect(rotated.nodeAt(r!.center)?.id, 'b');
    });
  });

  group('树操作：纯函数结构正确', () {
    test('Enter 同级 → 插到目标之后、父不变', () {
      final MindMapItem item = newItem();
      final MindNode? n = mindAddSibling(item.root, 'a');
      expect(n, isNotNull);
      expect(
        item.root.children.map((MindNode x) => x.id).toList(),
        <String>['a', n!.id, 'b'],
      );
      expect(findMindNode(item.root, n.id).parent?.id, 'root');
    });

    test('Tab 子级 → 成为目标最后一个孩子', () {
      final MindMapItem item = newItem();
      final MindNode? n = mindAddChild(item.root, 'b');
      expect(n, isNotNull);
      expect(
        findMindNode(item.root, n!.id).parent?.id,
        'b',
      );
      expect(item.root.children.last.children.single.id, n.id);
    });

    test('Shift+Tab 提升 → 成为父的兄弟；根不可提升', () {
      final MindMapItem item = newItem();
      final MindNode? lifted = mindIndentLess(item.root, 'a1');
      expect(lifted?.id, 'a1');
      expect(findMindNode(item.root, 'a1').parent?.id, 'root');
      expect(mindIndentLess(item.root, 'root'), isNull);
    });

    test('Delete 删节点含整棵子树；根不可删', () {
      final MindMapItem item = newItem();
      expect(mindRemoveNode(item.root, 'a'), isTrue);
      expect(findMindNode(item.root, 'a').node, isNull);
      expect(findMindNode(item.root, 'a1').node, isNull, reason: '子树一起删');
      expect(mindRemoveNode(item.root, 'root'), isFalse);
    });
  });

  group('框选粒度（2026-12-02 用户定：框选选 item，不选节点）', () {
    test('框选矩形只圈到一个节点区域 ⇒ itemsIn 返回整张导图 item', () {
      final CanvasController c = CanvasController();
      addTearDown(c.dispose);
      final MindMapItem item = newItem();
      c.document.addItem(item);
      final Offset nodeCenter = item.nodeRect('a')!.center;
      final Rect marquee = Rect.fromCircle(center: nodeCenter, radius: 3);
      final List<CanvasItem> hit = c.document.itemsIn(marquee);
      expect(hit, <CanvasItem>[item]);
      expect(hit.single is MindMapItem, isTrue,
          reason: '框选选的是容器 item，不是内部节点');
    });

    test('框选矩形在导图外 ⇒ itemsIn 不选中导图', () {
      final CanvasController c = CanvasController();
      addTearDown(c.dispose);
      final MindMapItem item = newItem();
      c.document.addItem(item);
      expect(
        c.document.itemsIn(Rect.fromCircle(center: const Offset(-50, -50), radius: 5)),
        isEmpty,
      );
    });
  });

  group('命令层：undo/redo', () {
    test('编辑文本 → 一条命令；undo/redo 还原文本与布局', () {
      final CanvasController c = CanvasController();
      final MindMapItem item = newItem();
      c.document.addItem(item);

      final MindNode oldRoot = item.root.clone();
      final MindNode? edited = findMindNode(item.root, 'a').node;
      expect(edited, isNotNull);
      edited!.text = '甲改';
      item.invalidateLayout();
      c.document.updateMindMapTree(item.id, oldRoot, item.root.clone());

      expect(item.root.children.first.text, '甲改');
      c.undo();
      expect(item.root.children.first.text, '甲');
      expect(item.layout.positions, isNotEmpty, reason: 'undo 后布局仍可用');
      c.redo();
      expect(item.root.children.first.text, '甲改');
      c.dispose();
    });

    test('noop（树没变）不入栈', () {
      final CanvasController c = CanvasController();
      final MindMapItem item = newItem();
      c.document.addItem(item);
      c.document.updateMindMapTree(
        item.id,
        item.root.clone(),
        item.root.clone(),
      );
      // addItem 本身在栈里 ⇒ undo 一次应该回到"没有这张图"，而不是"树被改了"。
      c.undo();
      expect(c.document.itemById(item.id), isNull);
      expect(c.document.canUndo, isFalse);
      c.dispose();
    });
  });

  test('begin/commit/cancel：提交写树、取消丢弃', () {
    final CanvasController c = CanvasController();
    final MindMapItem item = newItem();
    c.document.addItem(item);

    c.beginMindNodeEdit(item.id, 'a');
    expect(c.editingNodeId, 'a');
    expect(c.textEditController?.text, '甲');
    c.textEditController!.text = '提交值';
    c.commitEdit();
    expect(item.root.children.first.text, '提交值');
    expect(c.isEditing, isFalse);

    c.beginMindNodeEdit(item.id, 'b');
    c.textEditController!.text = '丢弃值';
    c.cancelEdit();
    expect(item.root.children.last.text, '乙', reason: '取消不改树');
    c.dispose();
  });
}
