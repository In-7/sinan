import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_edit_session.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_rich_text.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';

/// 卡片编辑体验收口闸门（2026-12-17 第一批）：
/// 1. 编辑浮层与静态渲染**同口径**（`layoutText` + `CardMetrics`，透明无边框）；
/// 2. 多行编辑（Enter 换行 / Ctrl+Enter 提交 / Esc 取消 / 点外提交）+ 提交后卡片
///    按文本自动长高（只增不减，与文本同一条撤销）；
/// 3. 编辑态「所见即所得」：markdown 定界符隐藏、强调段上样式，与静态解析共用
///    `parseCanvasInline`；Ctrl+B/I 做 toggle（不再插裸标记；Ctrl+U 摘掉）；
/// 4. 新建卡片自动进入编辑；编辑期间隐藏静态文字（`CardItem.hideText`）。
void main() {
  CardItem card({String text = ''}) => CardItem(
    id: 'c1',
    rect: const Rect.fromLTWH(50, 50, 200, 100),
    blockId: 'b1',
    text: text,
  );

  // ── 纯函数：markdown token / 编辑态 span / 标记 toggle ─────────────

  test('parseCanvasInline：token 拼接逐字节等于原文；语法标记识别正确', () {
    const List<String> samples = <String>[
      '你好世界',
      '**粗体**与*斜体*和_另一个斜体_',
      '`code` 与 [链接](https://a.b/c)',
      '**粗** *斜* `码` [链](u) 尾巴',
      '未闭合 ** 和 * 和 ` 和 [ 原样留着',
      '',
      '****',
    ];
    for (final String s in samples) {
      final List<CanvasInlineToken> tokens = parseCanvasInline(s);
      expect(
        tokens.map((CanvasInlineToken t) => t.text).join(),
        s,
        reason: 'token 拼接必须等于原文（编辑态光标偏移不漂移）：$s',
      );
    }
    expect(
      parseCanvasInline('**粗**').map((CanvasInlineToken t) => t.kind).toList(),
      <CanvasInlineKind>[
        CanvasInlineKind.hiddenMarker,
        CanvasInlineKind.bold,
        CanvasInlineKind.hiddenMarker,
      ],
    );
    expect(
      parseCanvasInline('*斜*').map((CanvasInlineToken t) => t.kind).toList(),
      <CanvasInlineKind>[
        CanvasInlineKind.hiddenMarker,
        CanvasInlineKind.italic,
        CanvasInlineKind.hiddenMarker,
      ],
    );
    expect(
      parseCanvasInline('`码`').map((CanvasInlineToken t) => t.kind).toList(),
      <CanvasInlineKind>[
        CanvasInlineKind.hiddenMarker,
        CanvasInlineKind.code,
        CanvasInlineKind.hiddenMarker,
      ],
    );
    expect(
      parseCanvasInline('[链](u)').map((CanvasInlineToken t) => t.kind).toList(),
      <CanvasInlineKind>[
        CanvasInlineKind.hiddenMarker,
        CanvasInlineKind.link,
        CanvasInlineKind.hiddenMarker,
      ],
    );
  });

  test('buildCanvasMarkdownSpan：定界符隐藏（透明极小），强调段带样式，纯文本完整', () {
    const TextStyle base = TextStyle(
      fontSize: 14,
      color: Color(0xFF112233),
    );
    const String source = '**粗** *斜* `码` [链](url)';
    final TextSpan span = buildCanvasMarkdownSpan(source, base);
    expect(span.toPlainText(), source, reason: 'span 纯文本必须仍等于原文');

    final List<TextSpan> children = span.children!.cast<TextSpan>();
    final TextSpan bold = children.firstWhere((TextSpan c) => c.text == '粗');
    expect(bold.style?.fontWeight, FontWeight.w700);
    expect(bold.style?.color, base.color, reason: '强调段应继承基样式颜色');

    final TextSpan italic = children.firstWhere((TextSpan c) => c.text == '斜');
    expect(italic.style?.fontStyle, FontStyle.italic);

    final TextSpan code = children.firstWhere((TextSpan c) => c.text == '码');
    expect(code.style?.fontFamily, 'monospace');
    expect(code.style?.backgroundColor, isNotNull);

    final TextSpan link = children.firstWhere((TextSpan c) => c.text == '链');
    expect(link.style?.decoration, TextDecoration.underline);

    final TextSpan marker = children.firstWhere(
      (TextSpan c) => c.text == '**',
    );
    expect(marker.style?.fontSize, 0.01, reason: '定界符以极小字号隐藏');
    expect(marker.style?.color, const Color(0x00000000));
  });

  test('toggleMarkdownMarker：空选区插入、选区包裹/解包裹、非法选区原样', () {
    const TextEditingValue collapsed = TextEditingValue(
      text: 'ab',
      selection: TextSelection.collapsed(offset: 1),
    );
    final TextEditingValue inserted = toggleMarkdownMarker(collapsed, '**');
    expect(inserted.text, 'a****b');
    expect(inserted.selection, const TextSelection.collapsed(offset: 3));

    const TextEditingValue selected = TextEditingValue(
      text: '粗体',
      selection: TextSelection(baseOffset: 0, extentOffset: 2),
    );
    final TextEditingValue wrapped = toggleMarkdownMarker(selected, '**');
    expect(wrapped.text, '**粗体**');
    expect(
      wrapped.selection,
      const TextSelection(baseOffset: 2, extentOffset: 4),
    );
    final TextEditingValue unwrapped = toggleMarkdownMarker(wrapped, '**');
    expect(unwrapped.text, '粗体');
    expect(
      unwrapped.selection,
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );

    final TextEditingValue italic = toggleMarkdownMarker(selected, '*');
    expect(italic.text, '*粗体*');
    final TextEditingValue italicOff = toggleMarkdownMarker(italic, '*');
    expect(italicOff.text, '粗体');

    const TextEditingValue invalid = TextEditingValue(text: 'x');
    expect(toggleMarkdownMarker(invalid, '**'), same(invalid));
  });

  // ── Controller：隐藏静态文字 / 多行长高 / 一条撤销 / 新建自动编辑 ────

  test('编辑态隐藏静态文字；提交后恢复正常', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem cd = card(text: '旧');
    c.document.addItem(cd);

    expect(cd.hideText, isFalse);
    c.beginEdit(cd.id);
    expect(cd.hideText, isTrue, reason: '编辑时静态文字应隐藏，避免与浮层叠影');
    c.cancelEdit();
    expect(cd.hideText, isFalse);

    c.beginEdit(cd.id);
    c.textEditController!.text = '新';
    c.commitEdit();
    expect(cd.hideText, isFalse);
  });

  test('多行提交：卡片自动长高；一条撤销同时回退文本与高度；缩短不回缩', () {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem cd = card(text: '短');
    c.document.addItem(cd);

    const String sixLines = '1\n2\n3\n4\n5\n6';
    c.beginEdit(cd.id);
    c.textEditController!.text = sixLines;
    c.commitEdit();

    expect(cd.text, sixLines);
    expect(cd.rect.width, 200, reason: '长高只动高度');
    expect(cd.rect.topLeft, const Offset(50, 50), reason: '顶边不动（向下生长）');
    const double lineBox = CardMetrics.fontSize * CardMetrics.lineHeight;
    expect(
      cd.rect.height,
      greaterThanOrEqualTo(
        CardMetrics.padding * 2 + lineBox * 6 - 0.01,
      ),
      reason: '高度要装下 6 行文本（不被 clipRect 裁字）',
    );
    final double grown = cd.rect.height;
    expect(grown, greaterThan(100), reason: '原高 100 装不下 6 行 14px/1.4 文本');

    c.undo();
    expect(cd.text, '短', reason: '撤销回退文本');
    expect(
      cd.rect,
      const Rect.fromLTWH(50, 50, 200, 100),
      reason: '撤销同一条命令一起回退高度（不能只退字不退高）',
    );

    // 再长一次后写短：高度只增不减（避免手动拉大的卡片被一次提交弹回）。
    c.beginEdit(cd.id);
    c.textEditController!.text = sixLines;
    c.commitEdit();
    final double tall = cd.rect.height;
    c.beginEdit(cd.id);
    c.textEditController!.text = '短';
    c.commitEdit();
    expect(cd.rect.height, tall, reason: '缩短不回缩');
  });

  test('新建卡片自动进入编辑；silent 路径 / 其它块不抢焦点', () {
    final CanvasController c = CanvasController(
      newBlockId: () => 'block-u',
    );
    addTearDown(c.dispose);

    final CanvasItem created = c.insertBlock(CanvasInsertKind.card);
    expect(c.isEditing, isTrue, reason: '新建卡片落地即可写字');
    expect(c.editingItemId, created.id);
    c.cancelEdit();

    final CanvasItem shape = c.insertBlock(CanvasInsertKind.shape);
    expect(c.isEditing, isFalse, reason: '形状没有文本编辑能力');
    expect(c.selectedItems, <CanvasItem>[shape]);

    final CanvasController c2 = CanvasController();
    addTearDown(c2.dispose);
    c2.insertBlock(CanvasInsertKind.card, silent: true);
    expect(c2.isEditing, isFalse, reason: 'silent 路径（拉线落空等）不自动聚焦');
  });

  // ── Widget：浮层几何 / 多行键盘 / Ctrl+B·I ────────────────────────

  Future<(CanvasController, CardItem)> pump(
    WidgetTester tester, {
    String text = '',
  }) async {
    final CanvasController c = CanvasController();
    addTearDown(c.dispose);
    final CardItem cd = card(text: text);
    c.document.addItem(cd);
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
    return (c, cd);
  }

  testWidgets('编辑浮层与静态渲染同口径：落在文字区、透明无边框、多行、无 fills', (
    tester,
  ) async {
    final (CanvasController c, CardItem cd) = await pump(tester, text: '旧');
    c.beginEdit(cd.id);
    await tester.pump();
    expect(cd.hideText, isTrue);

    final Finder input = find.byKey(
      const ValueKey<String>('card-text-editor'),
    );
    expect(input, findsOneWidget);
    final Rect r = tester.getRect(input);
    expect(
      r.left,
      closeTo(50 + CardMetrics.padding, 0.5),
      reason: '浮层左缘 = 卡片左 + padding（与静态文字区同口径）',
    );
    expect(r.top, closeTo(50 + CardMetrics.padding, 0.5));
    expect(r.width, closeTo(200 - CardMetrics.padding * 2, 0.5));

    final TextField field = tester.widget<TextField>(input);
    expect(field.maxLines, isNull, reason: '卡片必须多行编辑');
    expect(field.decoration?.isCollapsed, isTrue);
    expect(field.decoration?.border, InputBorder.none);
    expect(field.decoration?.enabledBorder, InputBorder.none);
    expect(field.decoration?.focusedBorder, InputBorder.none);
    expect(field.decoration?.filled, isFalse, reason: '不再铺底色盖住卡片');
    expect(field.decoration?.fillColor, isNull);
    expect(field.style?.fontSize, CardMetrics.fontSize);
    expect(field.style?.height, CardMetrics.lineHeight);

    c.cancelEdit();
    await tester.pump();
    expect(cd.hideText, isFalse, reason: '退出编辑后静态文字恢复');
  });

  testWidgets('多行编辑：Enter 不提交、Ctrl+Enter 提交、Esc 取消', (tester) async {
    final (CanvasController c, CardItem cd) = await pump(tester, text: '初始');
    c.beginEdit(cd.id);
    await tester.pump();
    final Finder input = find.byKey(
      const ValueKey<String>('card-text-editor'),
    );
    await tester.tap(input);
    await tester.pump();
    await tester.enterText(input, '第一行\n第二行');
    await tester.pump();

    // ⚠️ 真设备上 Enter 由引擎翻成 newline action（插 \n）；测试框架的
    // sendKeyEvent 只把键发给 framework、不注入引擎文本 ⇒ 这里只能钉"祖先不再
    // 把 Enter 拦成提交"（旧版会直接 commitEdit）。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(c.isEditing, isTrue, reason: 'Enter 不再提交卡片（多行编辑里是换行）');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(c.isEditing, isFalse, reason: 'Ctrl+Enter 提交');
    expect(cd.text, '第一行\n第二行', reason: '多行文本完整落账（不丢换行）');
    expect(cd.hideText, isFalse);

    // Esc 取消：草稿不写回。
    final String committed = cd.text;
    c.beginEdit(cd.id);
    await tester.pump();
    final Finder input2 = find.byKey(
      const ValueKey<String>('card-text-editor'),
    );
    await tester.tap(input2);
    await tester.pump();
    await tester.enterText(input2, '不该留下');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(c.isEditing, isFalse);
    expect(cd.text, committed, reason: 'Esc 应丢弃改动');
    expect(cd.hideText, isFalse);
  });

  testWidgets('右键「新建 → 卡片」后自动进入编辑并拿到输入焦点', (tester) async {
    final CanvasController c = CanvasController(newBlockId: () => 'b-auto');
    addTearDown(c.dispose);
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
    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.addPointer(location: const Offset(100, 100));
    await gesture.down(const Offset(100, 100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('卡片'));
    await tester.pumpAndSettle();

    expect(c.isEditing, isTrue, reason: '新建卡片落地即进入编辑');
    final EditableText editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('card-text-editor')),
        matching: find.byType(EditableText),
      ),
    );
    expect(
      editable.focusNode.hasFocus,
      isTrue,
      reason: '菜单关闭后输入焦点必须留在卡片编辑框（否则打字打到画布上）',
    );
    await gesture.up();
  });

  testWidgets('Ctrl+B 切换粗体标记（再按一次拆掉）；Ctrl+U 不再插入假下划线', (
    tester,
  ) async {
    final (CanvasController c, CardItem cd) = await pump(tester, text: '粗体');
    c.beginEdit(cd.id);
    await tester.pump();
    final Finder input = find.byKey(
      const ValueKey<String>('card-text-editor'),
    );
    await tester.tap(input);
    await tester.pump();

    final TextEditingController tc = c.textEditController!;
    tc.value = const TextEditingValue(
      text: '粗体',
      selection: TextSelection(baseOffset: 0, extentOffset: 2),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(tc.text, '**粗体**');
    expect(
      tc.selection,
      const TextSelection(baseOffset: 2, extentOffset: 4),
      reason: '包上标记后内文仍选中',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(tc.text, '粗体', reason: '再按一次拆掉标记');
    expect(tc.selection, const TextSelection(baseOffset: 0, extentOffset: 2));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(tc.text, '粗体', reason: 'Ctrl+U 已移除（静态渲染不认下划线）');
    c.cancelEdit();
  });
}
