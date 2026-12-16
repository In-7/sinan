import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';
import 'package:sinan/src/canvas/kernel/canvas_text_metrics.dart';

/// 导图节点编辑的**UI 集成闸门**：验证真键盘分发（不是只调 controller API）。
///
/// 重点钉“Tab/Shift+Tab/Enter/Delete 是否真能到达 [_CardTextEditor] 的
/// Focus.onKeyEvent”——TextField 自己会消费部分键，必须实测。
void main() {
  Future<(WidgetTester, CanvasController, MindMapItem)> pump(WidgetTester tester) async {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final MindMapItem item = MindMapItem(
      rect: const Rect.fromLTWH(50, 50, 600, 400),
      root: MindNode(
        id: 'root',
        text: '中心',
        children: <MindNode>[
          MindNode(id: 'a', text: '甲'),
          MindNode(id: 'b', text: '乙'),
        ],
      ),
    );
    c.document.addItem(item);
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
    return (tester, c, item);
  }

  testWidgets('Enter 提交文本 → 加同级节点且自动进入编辑', (tester) async {
    final (_, CanvasController c, MindMapItem item) = await pump(tester);
    c.beginMindNodeEdit(item.id, 'a');
    await tester.pump();
    final Finder input = find.byKey(const ValueKey<String>('mind-node-editor'));
    expect(input, findsOneWidget);
    await tester.tap(input);
    await tester.pump();
    await tester.enterText(input, '甲改');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(
      item.root.children.map((MindNode n) => n.text).toList(),
      <String>['甲改', '', '乙'],
      reason: '提交 + 在后面插一枚空同级节点',
    );
    expect(c.editingNodeId, isNotNull, reason: '新节点自动进入编辑');
    expect(c.editingNodeId, isNot('a'));
  });

  testWidgets('Tab 加子级、Shift+Tab 提升（真键盘）', (tester) async {
    final (_, CanvasController c, MindMapItem item) = await pump(tester);
    c.beginMindNodeEdit(item.id, 'a');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(findMindNode(item.root, c.editingNodeId!).parent?.id, 'a',
        reason: 'Tab ⇒ 新节点是 a 的孩子');

    // 再按 Shift+Tab 提升（此时编辑的是新孩子）。
    final String childId = c.editingNodeId!;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.pumpAndSettle();
    expect(findMindNode(item.root, childId).parent?.id, 'root',
        reason: 'Shift+Tab ⇒ 提升为 a 的兄弟');
  });

  testWidgets('空文本 Delete 删节点（含子树）并退出编辑', (tester) async {
    final (_, CanvasController c, MindMapItem item) = await pump(tester);
    // 给 a 加个子节点，验证整棵子树一起删。
    mindAddChild(item.root, 'a', text: '子');
    c.beginMindNodeEdit(item.id, 'a');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('mind-node-editor')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('mind-node-editor')),
      '',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();

    expect(findMindNode(item.root, 'a').node, isNull);
    expect(c.isEditing, isFalse);
  });

  testWidgets('编辑浮层逐像素贴合节点文字区，原节点文字被隐藏', (tester) async {
    final (_, CanvasController c, MindMapItem item) = await pump(tester);
    c.beginMindNodeEdit(item.id, 'a');
    await tester.pump();

    // ① 原节点文字由 paint 隐藏（hiddenTextNodeId 标记）。
    expect(item.hiddenTextNodeId, 'a');

    // ② 浮层必须与静态段落**同口径**（统一渲染管线 P2）：
    //    旧版只乘 cameraScale、漏了导图内部 s ⇒ "变小/置顶" bug。
    //    现用唯一度量 layoutText × k（k = s × cameraScale）算期望，
    //    这样任何一边漂移这条测试都会红。
    final Rect nodeScreen = Rect.fromPoints(
      c.camera.worldToScreen(item.nodeRect('a')!.topLeft),
      c.camera.worldToScreen(item.nodeRect('a')!.bottomRight),
    );
    final CanvasTextLayout metrics = layoutText(
      boxW: MindMapMetrics.nodeWidth,
      boxH: MindMapMetrics.nodeHeight,
      fontSize: MindMapMetrics.fontSize,
      lineHeight: MindMapMetrics.lineHeight,
      pad: MindMapMetrics.textPadding,
      mode: CanvasTextMode.singleCentered,
    );
    final double k = item.mapTransform().scale * c.camera.scale;
    final Finder input = find.byKey(const ValueKey<String>('mind-node-editor'));
    expect(
      tester.getRect(input).left,
      closeTo(nodeScreen.left + metrics.textBox.left * k, 0.5),
      reason: '浮层左缘 = 节点屏幕左缘 + textBox.left × k（含内部 s）',
    );
    expect(
      tester.getRect(input).width,
      closeTo(metrics.textBox.width * k, 0.5),
      reason: '浮层宽 = 静态段落宽（扣 pad）× k',
    );
    // 行盒高度 = fontSize×lineHeight×k（SizedBox 钉死，静态居中同口径）。
    expect(
      tester.getRect(input).height,
      closeTo(metrics.lineBox * k, 0.5),
      reason: '浮层高 = 单行行盒，不再用TextField的整节点高',
    );

    c.cancelEdit();
    await tester.pump();
    expect(item.hiddenTextNodeId, isNull, reason: '退出编辑后原文字恢复');
  });

  testWidgets('非空文本按 Delete 不删整张导图（祖先守卫）', (tester) async {
    final (_, CanvasController c, MindMapItem item) = await pump(tester);
    c.beginMindNodeEdit(item.id, 'a');
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('mind-node-editor')),
      '甲乙',
    );
    // 光标在末尾按 Delete：TextField 无字符可删 ⇒ 事件冒泡。祖先必须吞掉，
    // 否则 CanvasSurface.deleteSelection() 会把整张导图 item 删掉。
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(
      c.document.itemById(item.id),
      isNotNull,
      reason: '编辑态 Delete 绝不能删掉导图 item',
    );
    // 文本没提交 ⇒ 树里还是旧值（TextField 内部的 '甲' 只是编辑草稿）。
    expect(item.root.children.first.text, '甲');
  });

  testWidgets('Esc 取消文本改动', (tester) async {
    final (_, CanvasController c, MindMapItem item) = await pump(tester);
    c.beginMindNodeEdit(item.id, 'b');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('mind-node-editor')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey<String>('mind-node-editor')),
      '不该留下',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(item.root.children.last.text, '乙');
    expect(c.isEditing, isFalse);
  });
}
