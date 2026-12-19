import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';
import 'package:sinan/src/canvas/kernel/canvas_typography.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';

/// 画布块文字**统一世界字号**闸门（2026-12-17 用户定）：
/// 卡片 / 导图节点 / 将来所有块共用 `CanvasBlockText`（正文 14/1.4、附属 12/1.35），
/// 且**世界字号固定、不随 item.rect / 布局缩放**——缩放只由相机管。这样同一相机
/// 缩放下卡片与导图字一样大（能一起看完），放大看一个时别的也按同倍率放大。
void main() {
  group('字号令牌单一来源', () {
    test('卡片与导图节点同一档正文 14 / 1.4，且都来自 CanvasBlockText', () {
      expect(CanvasBlockText.bodySize, 14);
      expect(CanvasBlockText.bodyLineHeight, 1.4);
      expect(CardMetrics.fontSize, CanvasBlockText.bodySize);
      expect(CardMetrics.lineHeight, CanvasBlockText.bodyLineHeight);
      expect(MindMapMetrics.fontSize, CanvasBlockText.bodySize);
      expect(MindMapMetrics.lineHeight, CanvasBlockText.bodyLineHeight);
      expect(CanvasBlockText.labelSize, 12);
      expect(CanvasBlockText.labelLineHeight, 1.35);
    });
  });

  group('导图固定世界尺寸（不再按 rect 等比缩放字号）', () {
    MindMapItem map(Rect rect) => MindMapItem(
      rect: rect,
      root: MindNode(
        id: 'root',
        text: '中心',
        children: <MindNode>[
          MindNode(id: 'a', text: '甲'),
          MindNode(id: 'b', text: '乙'),
        ],
      ),
    );

    test('rect 大 / 小都 scale == 1，节点世界尺寸恒为 132×38', () {
      for (final Rect rect in <Rect>[
        const Rect.fromLTWH(0, 0, 300, 200),
        const Rect.fromLTWH(0, 0, 600, 400),
        const Rect.fromLTWH(0, 0, 1600, 900),
      ]) {
        final MindMapItem m = map(rect);
        expect(m.mapTransform().scale, 1, reason: '字号/节点不随 rect 缩放');
        final Rect r = m.nodeRect('a')!;
        expect(r.width, MindMapMetrics.nodeWidth);
        expect(r.height, MindMapMetrics.nodeHeight);
        expect(m.nodeAt(r.center)?.id, 'a', reason: '命中仍用同一套变换');
      }
    });

    test('树变大：rect 自动撑到装下布局（围绕中心扩张），字号/节点不变', () {
      final CanvasController c = CanvasController();
      addTearDown(c.dispose);
      final MindMapItem item = newMindMapItem(
        rect: const Rect.fromLTWH(0, 0, 420, 260),
      );
      c.document.addItem(item);
      final Offset centerBefore = item.rect.center;
      const Size nodeSize = Size(
        MindMapMetrics.nodeWidth,
        MindMapMetrics.nodeHeight,
      );

      for (int i = 0; i < 8; i++) {
        final String? id = c.editMindNode('child', item.id, item.root.id);
        expect(id, isNotNull);
      }
      final Size layoutSize = item.layout.size;
      expect(item.rect.height, greaterThan(260), reason: '8 个孩子撑高布局');
      expect(item.rect.height, greaterThanOrEqualTo(layoutSize.height));
      expect(item.rect.width, greaterThanOrEqualTo(layoutSize.width));
      expect(item.rect.center, centerBefore, reason: '围绕中心扩张，不跳');
      expect(item.mapTransform().scale, 1, reason: '树长字号不缩');
      expect(item.nodeRect(item.root.id)!.size, nodeSize);
      expect(item.rect.width, 420, reason: '宽度本来就够装，不必撑');
    });

    test('旧存档 rect 偏小：载入时内存自动撑到装得下（零迁移）', () {
      final CanvasController origin = CanvasController();
      addTearDown(origin.dispose);
      final MindMapItem small = newMindMapItem(
        rect: const Rect.fromLTWH(0, 0, 120, 80),
      );
      origin.document.addItem(small);
      final Map<String, dynamic> saved = origin.toJson();
      // 存档里仍是旧值（不改数据）：120×80。
      final CanvasController restored = CanvasController.fromJson(saved);
      addTearDown(restored.dispose);
      final MindMapItem m = restored.document.items.single as MindMapItem;
      expect(m.rect.width, greaterThanOrEqualTo(m.layout.size.width));
      expect(m.rect.height, greaterThanOrEqualTo(m.layout.size.height));
      expect(m.rect.center, const Offset(60, 40), reason: '仍以原中心扩张');
      expect(m.mapTransform().scale, 1);
    });

    test('导图不可角点缩放：拖角点不改 rect（固定世界尺寸块）', () {
      final CanvasController c = CanvasController();
      addTearDown(c.dispose);
      c.setViewport(const Size(800, 600));
      final MindMapItem item = newMindMapItem(
        rect: const Rect.fromLTWH(100, 100, 420, 260),
      );
      c.document.addItem(item);
      c.selectItems(<CanvasItem>[item]);
      expect(item.canResize, isFalse);

      // 在左上角（以前是角点缩放手柄）按下拖动。
      c.onPointerDown(const PointerDownEvent(
        pointer: 7,
        kind: PointerDeviceKind.mouse,
        position: Offset(100, 100),
      ));
      c.onPointerMove(const PointerMoveEvent(
        pointer: 7,
        kind: PointerDeviceKind.mouse,
        position: Offset(160, 150),
      ));
      c.onPointerUp(const PointerUpEvent(
        pointer: 7,
        kind: PointerDeviceKind.mouse,
        position: Offset(160, 150),
      ));
      expect(
        item.rect,
        const Rect.fromLTWH(100, 100, 420, 260),
        reason: '导图 canResize=false ⇒ 角点不再缩放它',
      );
    });
  });

  test('源码扫描：画布组件禁止写死数字 fontSize（新增块也必须走 CanvasBlockText）', () {
    final List<String> offenders = <String>[];
    final RegExp literal = RegExp(r'fontSize:\s*\d');
    for (final FileSystemEntity e
        in Directory('lib/src/canvas').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      // 唯一豁免：编辑态 markdown 隐藏定界符的极小透明字号（0.01，不是正文）。
      if (e.path.endsWith('canvas_edit_session.dart')) continue;
      final List<String> lines = e.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        final String line = lines[i];
        if (line.trimLeft().startsWith('//')) continue;
        if (literal.hasMatch(line)) {
          offenders.add('${e.path}:${i + 1}: ${line.trim()}');
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: '画布块字号只能来自 CanvasBlockText（14/1.4 正文、12/1.35 标签）；'
          '写死数字会再次出现"卡片与导图字号对不齐"：\n${offenders.join('\n')}',
    );
  });

  testWidgets('同相机缩放下：卡片与导图编辑浮层字号一致（都是 14×camera）', (
    tester,
  ) async {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem card = CardItem(
      id: 'c1',
      rect: const Rect.fromLTWH(40, 40, 200, 100),
      blockId: 'b1',
      text: '卡片',
    );
    final MindMapItem mind = MindMapItem(
      id: 'm1',
      rect: const Rect.fromLTWH(40, 200, 600, 400),
      root: MindNode(
        id: 'root',
        text: '中心',
        children: <MindNode>[MindNode(id: 'a', text: '甲')],
      ),
    );
    c.document
      ..addItem(card)
      ..addItem(mind);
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

    c.beginEdit(card.id);
    await tester.pump();
    final TextField cardField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('card-text-editor')),
    );
    final double? cardFontSize = cardField.style?.fontSize;
    c.cancelEdit();
    await tester.pump();

    c.beginMindNodeEdit(mind.id, 'a');
    await tester.pump();
    final EditableText nodeField = tester.widget<EditableText>(
      find.byKey(const ValueKey<String>('mind-node-editor')),
    );
    final double? nodeFontSize = nodeField.style.fontSize;

    expect(cardFontSize, CanvasBlockText.bodySize);
    expect(
      nodeFontSize,
      cardFontSize,
      reason: '卡片与导图节点编辑浮层字号必须一致（同一相机缩放）',
    );
  });
}
