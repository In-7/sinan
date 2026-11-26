import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/app/providers.dart';
import 'package:sinan/src/app/stream_deck_view.dart';
import 'package:sinan/src/app/stream_view.dart';
import 'package:sinan/src/media/attachment_file_chip.dart';
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/data/settings_store.dart';
import 'package:sinan/src/data/stream_store.dart';
import 'package:sinan/src/domain/note.dart';
import 'package:sinan/src/theme/app_icon_button.dart';
import 'package:sinan/src/theme/app_theme.dart';
import 'package:sinan/src/theme/tokens.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

/// 灵感界面：卡片墙（2026-11-17 由按日分组的时间流改版）、灵感内搜索、
/// 多选合并、Enter 即录。时间顺序不重要，一眼概览优先——等高卡 + 卡内
/// 日期脚注 + 点击就地展开看全部。
void main() {
  late Database db;
  late NoteStore store;
  late StreamStore stream;
  late ProviderContainer container;

  setUp(() {
    db = sqlite3.openInMemory();
    AppDatabase.migrateForTesting(db);
    db.execute('PRAGMA foreign_keys = ON;');
    store = NoteStore(db);
    stream = StreamStore(db);
    container = ProviderContainer(
      overrides: [
        noteStoreProvider.overrideWithValue(store),
        settingsStoreProvider.overrideWithValue(SettingsStore(db)),
        appDataDirProvider.overrideWithValue('C:\\test\\sinan'),
        databaseProvider.overrideWithValue(db),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  /// 直接插行以便钉住 `created_at`（分组与合并顺序都靠它）。
  void seed(String id, String text, DateTime at, {bool archived = false}) {
    db.execute(
      'INSERT INTO stream_items (id, text, created_at, updated_at, archived_at) '
      'VALUES (?, ?, ?, ?, ?)',
      <Object?>[
        id,
        text,
        at.millisecondsSinceEpoch,
        at.millisecondsSinceEpoch,
        archived ? at.millisecondsSinceEpoch : null,
      ],
    );
  }

  /// 双击进编辑。⚠️ 两次 tap 之间必须 `pump` 越过 `kDoubleTapMinTime`(40ms)：
  /// 时间戳完全相同的两次 tap 会被 `DoubleTapGestureRecognizer` 当"抖动误触"
  /// 重置（`hasElapsedMinTime()` 判定），onDoubleTap 永远不触发（2026-11-17 实测）。
  Future<void> doubleTap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> pumpView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: StreamView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('读态纯内容：无日期组标、无时间，时间在编辑态', (WidgetTester tester) async {
    // 2026-11-17 二次定稿：内容是主要的 ⇒ 读态卡连脚注都不带（时间 / 更多
    // 挪进编辑态底部条）；排序仍按 createdAt 倒序（时间管"排"不管"显"）。
    final DateTime now = DateTime.now();
    seed('a', '今天的想法', now);
    seed('b', '昨天的想法', now.subtract(const Duration(days: 1)));
    await pumpView(tester);

    expect(find.text('今天'), findsNothing, reason: '不再有日期组标');
    expect(find.text('昨天'), findsNothing, reason: '不再有日期组标');
    expect(find.text('今天的想法'), findsOneWidget);
    expect(find.text('昨天的想法'), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'\d{1,2}-\d{1,2} \d{2}:\d{2}')),
      findsNothing,
      reason: '读态卡不带时间',
    );

    // 双击就地编辑 ⇒ 时间出现在底部条（`11-14 17:52`）。
    await doubleTap(tester, find.text('今天的想法'));
    expect(
      find.textContaining(RegExp(r'\d{1,2}-\d{1,2} \d{2}:\d{2}')),
      findsOneWidget,
      reason: '时间在编辑态的底部条',
    );
  });

  testWidgets('真瀑布卡片墙：自适应高、全文零截断、点击就地编辑', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    // 短卡 + 多行长卡：验证"两边各自自适应高度，不要等高"（2026-11-17 用户定
    // ——行对齐会在矮卡旁留大片白）。
    const String longText = '长的一条\n第二行\n第三行\n第四行\n第五行';
    seed('a', '短', now);
    seed('b', longText, now.subtract(const Duration(seconds: 5)));
    await pumpView(tester); // 1400 宽 ⇒ 可用 1352 ⇒ 3 列（列数按可用宽自适应）

    // 全文零截断（"看全部"是原始目标）：预览 Text 不带 maxLines。
    expect(
      tester.widget<Text>(find.text(longText)).maxLines,
      isNull,
      reason: '全文上墙，不截断',
    );

    // 自适应高：长卡远高于短卡（高度由内容决定，不拉齐）。
    Finder cardOf(String text) => find
        .ancestor(of: find.text(text), matching: find.byType(AnimatedContainer))
        .first;
    final Size shortCard = tester.getSize(cardOf('短'));
    final Size longCard = tester.getSize(cardOf(longText));
    expect(
      longCard.height,
      greaterThan(shortCard.height * 2),
      reason: '真瀑布：短卡不被高卡拉齐（留白问题的根治点）',
    );

    // 双击就地编辑：同列宽、不跨列（单列 ~440 @3 列 / 1400 宽）。
    await doubleTap(tester, find.text('短'));
    // 页面上还有灵感内搜索框 / 捕获输入框两个 TextField ⇒ 按 controller 文本锁定。
    final Rect field = tester.getRect(
      find.byWidgetPredicate(
        (Widget w) => w is TextField && w.controller?.text == '短',
      ),
    );
    expect(field.width, inInclusiveRange(300, 600), reason: '就地编辑：同列宽、不跨列');
  });

  testWidgets('灵感内搜索：即时过滤，不命中给"没有匹配"', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '今天的想法', now);
    seed('b', '昨天的想法', now.subtract(const Duration(days: 1)));
    await pumpView(tester);

    // 搜索**常驻**在列表头（Apple 备忘录 / Bear 口径）。2026-10-18 起工具栏
    // 挪到输入框之上 ⇒ 树里第一个输入框就是搜索框。
    await tester.enterText(find.byType(TextField).at(0), '昨天');
    await tester.pumpAndSettle();
    expect(find.text('今天的想法'), findsNothing);
    expect(find.text('昨天的想法'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), '不存在');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的灵感'), findsOneWidget);
  });

  testWidgets('已处理：默认不显示，点表头计数跳到台账页', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '待处理', now);
    seed('b', '已归档', now.subtract(const Duration(days: 2)), archived: true);
    await pumpView(tester);

    expect(find.text('已归档'), findsNothing);
    // 计数是入口；归档走**浮层**（2026-10-18 定稿：低频功能，不换页、不占导航）。
    // 本文件只挂 StreamView（没有 appNavigatorKey 的宿主）⇒ 这里只验证"流里不留"。
    // 浮层本身的开/关/跳转由 stream_ledger_panel_test.dart 钉。
    expect(find.text('灵感 1 条'), findsOneWidget);
  });

  testWidgets('多选合并：勾一条 → 合并为新笔记，条目仍留在灵感（不归档）', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '要合并的想法', now);
    await pumpView(tester);

    // 列表头（2026-10-17）：搜索常驻输入框，选择是文字钮（图标版本实机认不出）。
    expect(find.text('灵感 1 条'), findsOneWidget, reason: '列表头报灵感条数');
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('要合并的想法'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 / 1 条'), findsOneWidget);

    await tester.tap(find.text('合并为新笔记'));
    await tester.pumpAndSettle();

    expect(
      db.select("SELECT id FROM notes WHERE kind = 'note'"),
      hasLength(1),
      reason: '合并要真的建出一篇笔记',
    );
    // 合并只是"整理"，不算使用 ⇒ **不归档**，条目仍留在灵感（2026-10-18 用户定）。
    expect(stream.list(), hasLength(1), reason: '合并后条目仍待处理');
    expect(stream.byId('a')!.archived, isFalse);
    expect(find.text('要合并的想法'), findsOneWidget);
  });

  testWidgets('聚焦：从引用跳来只显示那一条，可"显示全部"', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '被引用的那条', now);
    seed('b', '别的灵感', now);
    container.read(streamFocusProvider.notifier).focusOn('a');
    await pumpView(tester);

    expect(find.text('正在查看被引用的灵感'), findsOneWidget);
    expect(find.text('被引用的那条'), findsOneWidget);
    expect(find.text('别的灵感'), findsNothing);

    await tester.tap(find.text('显示全部'));
    await tester.pumpAndSettle();
    expect(find.text('别的灵感'), findsOneWidget);
  });

  testWidgets('聚焦到已归档条目：仍然看得见、只读且不设删除', (WidgetTester tester) async {
    // 2026-11-17 用户定：归档 = 已转为笔记/画布，内容有落地 ⇒ 归档条目是
    // 历史记录，不设删除入口（旧行尾红字「删除」撤）。
    seed(
      'b',
      '已归档的被引用条目',
      DateTime.now().subtract(const Duration(days: 1)),
      archived: true,
    );
    container.read(streamFocusProvider.notifier).focusOn('b');
    await pumpView(tester);

    expect(find.text('已归档的被引用条目'), findsOneWidget);
    expect(find.text('删除'), findsNothing, reason: '归档条目不设删除');
    expect(find.text('正在查看被引用的灵感'), findsOneWidget);
  });

  testWidgets('归档不是死路：只剩已处理时入口仍在、能跳过去', (WidgetTester tester) async {
    seed(
      'b',
      '已归档的那条',
      DateTime.now().subtract(const Duration(days: 1)),
      archived: true,
    );
    await pumpView(tester);

    // 待处理 0 条 + 归档 1 条：不能再被空态吞掉（2026-10-17 复查的 P0）。
    expect(find.text('还没有灵感'), findsNothing);
    expect(find.text('待处理清空了'), findsOneWidget, reason: '清空 ≠ 没开始');
    // 入口仍在：图标 + 「归档 N」（点它弹台账浮层，见 stream_ledger_panel_test.dart）。
    expect(find.text('归档 1'), findsOneWidget);
  });

  testWidgets('编辑清空：空卡保留（flomo 式），不弹错、落库空', (WidgetTester tester) async {
    seed('a', '原文', DateTime.now());
    await pumpView(tester);

    await doubleTap(tester, find.text('原文'));
    // 搜索框(0，工具栏在输入框之上) / 捕获条(1) / 行内编辑框(2)
    await tester.enterText(find.byType(TextField).at(2), '');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(find.text('灵感不能为空'), findsNothing, reason: '清空不再弹"不能为空"');
    expect(stream.byId('a')!.text, '', reason: '空文本应落库、卡片保留');
    expect(find.text('（空）'), findsOneWidget, reason: '空卡收起态显示占位');
  });

  testWidgets('多选只看待处理：勾选框不落在已处理上', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '待处理', now);
    seed('b', '已归档', now.subtract(const Duration(days: 1)), archived: true);
    await pumpView(tester);

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();

    expect(find.text('选择灵感'), findsOneWidget);
    // 流里只剩下待处理的那条，已处理的不在合并池里（它在浮层里）。
    expect(find.text('已归档'), findsNothing);
    expect(find.text('待处理'), findsOneWidget);
  });

  testWidgets('hover 不再浮出操作簇：正文几何完全不变', (WidgetTester tester) async {
    // 2026-11-17 二次定稿：内容是主要的 ⇒ hover 不在卡上浮出任何按钮（时间 /
    // 更多都挪进展开态底部条）。连"占位换内容"都不需要了——正文几何按构造
    // 就不会变；卡上最快的快捷操作是**右键菜单**（零版面成本，保留）。
    const String text = '这一行足够长，用来量宽度是否会被悬浮出现的图标挤动';
    seed('a', text, DateTime.now());
    await pumpView(tester);

    final Size before = tester.getSize(find.text(text));
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text(text)));
    await tester.pumpAndSettle();

    expect(find.byTooltip('复制'), findsNothing);
    expect(find.byTooltip('更多'), findsNothing, reason: '更多只在展开态');
    expect(find.byTooltip('归档（已处理）'), findsNothing);
    expect(tester.getSize(find.text(text)).width, before.width);
    expect(tester.getSize(find.text(text)).height, before.height);

    // hover 效果是**放大 1.025**（2026-11-17 用户定，替换旧的轻推左移）——
    // 变换是 paint 层的（getSize 读数不变），这里直接量变换矩阵。
    final Iterable<Transform> transforms = tester.widgetList<Transform>(
      find.ancestor(of: find.text(text), matching: find.byType(Transform)),
    );
    expect(
      transforms.any((Transform w) => w.transform.getMaxScaleOnAxis() > 1.001),
      isTrue,
      reason: 'hover 该有 1.025 档的放大变换',
    );
  });

  test('便签色映射：不同 id ⇒ 不同色，同 id ⇒ 稳定同色', () {
    // 2026-11-19 用户定：满墙同色毫无区分，改 Google Keep 式多彩便签——每条按
    // id 稳定分配便签色，相邻几乎必然不同色。这里钉映射语义：确定性 + 分布。
    expect(
      noteIndexOf('alpha'),
      isNot(noteIndexOf('beta')),
      reason: '不同 id 不同色',
    );
    expect(noteIndexOf('gamma'), noteIndexOf('gamma'), reason: '同 id 稳定同色');
    expect(
      noteIndexOf('alpha'),
      inInclusiveRange(0, Bauhaus.noteSwatchCount - 1),
      reason: '下标取模落在 [0, noteSwatchCount)',
    );
  });

  test('便签纸底：5 档粉彩纸片、实色', () {
    const Brightness b = Brightness.light;
    final List<Color> swatches = <Color>[
      for (int i = 0; i < Bauhaus.noteSwatchCount; i++)
        Bauhaus.noteSwatch(b, i),
    ];
    expect(swatches.toSet().length, Bauhaus.noteSwatchCount, reason: '5 档不同色');
    expect(Bauhaus.noteSwatch(b, 0).a, 1, reason: '便签纸是实色纸片（Keep 式粉彩底）');
  });

  testWidgets('空库：邀请文案 + 输入条常驻', (WidgetTester tester) async {
    await pumpView(tester);
    expect(find.text('还没有灵感'), findsOneWidget);
    expect(find.text('按 Ctrl+Shift+M 随时记一条，或在上面写第一句'), findsOneWidget);
    expect(find.text('记下此刻的想法…'), findsOneWidget, reason: '输入框常驻，空库也能写');
  });

  testWidgets('单向：笔记绝不漏进灵感页', (WidgetTester tester) async {
    // 文库里的甲 / 乙（普通笔记）与灵感是两条数据线，灵感页只读 `stream_items`。
    store.create(title: '甲');
    store.create(title: '乙');
    seed('a', '一条灵感', DateTime.now());
    await pumpView(tester);

    expect(find.text('一条灵感'), findsOneWidget);
    expect(find.text('甲'), findsNothing, reason: '灵感不读笔记数据（单向）');
    expect(find.text('乙'), findsNothing);
  });

  testWidgets('两侧留白恒 50：AI 开合 / 窗口宽窄都不变', (WidgetTester tester) async {
    seed('a', '一条灵感', DateTime.now());
    await pumpView(tester); // 默认 aiPanelOpenProvider = true

    double horizontalMargin() {
      final MasonryGridView grid = tester.widget<MasonryGridView>(
        find.byType(MasonryGridView),
      );
      return (grid.padding! as EdgeInsets).left;
    }

    expect(horizontalMargin(), Tokens.streamMargin, reason: 'AI 打开 ⇒ 50');

    // 关掉 AI：仍是 50。
    container.read(aiPanelOpenProvider.notifier).close();
    await tester.pumpAndSettle();
    expect(horizontalMargin(), Tokens.streamMargin, reason: 'AI 关 ⇒ 50');

    // 窄窗（900）：仍是 50 —— 2026-11-24 用户定「宽窄统一」。
    tester.view.physicalSize = const Size(900, 900);
    await tester.pumpAndSettle();
    expect(horizontalMargin(), Tokens.streamMargin, reason: '窄窗 ⇒ 50');
  });

  test('版式闸门：灵感页零外投影 / 零模糊 / 零 Opacity（Bauhaus 口径）', () {
    final String src = File('lib/src/app/stream_view.dart').readAsStringSync();
    // 允许 `BoxShadow(blurStyle: BlurStyle.inner)`（十字内斜边，2026-11-23），
    // 但禁止外投影（drop shadow）——"浮起靠边线与留白"不变。
    // 判据：每个 BoxShadow 都必须是 BlurStyle.inner（计数相等）。
    final int shadowCount = RegExp(r'BoxShadow\(').allMatches(src).length;
    final int innerCount = RegExp(r'BlurStyle\.inner').allMatches(src).length;
    expect(
      shadowCount,
      innerCount,
      reason: '全站零外投影：每个 BoxShadow 都必须是 BlurStyle.inner（内斜边）',
    );
    expect(src.contains('BackdropFilter'), isFalse);
    expect(
      RegExp(r'\bOpacity\(').hasMatch(src),
      isFalse,
      reason: 'Opacity 会触发 saveLayer',
    );
  });

  testWidgets('输入条：Enter 即落库（不跳页）', (WidgetTester tester) async {
    await pumpView(tester);
    await tester.enterText(find.byType(TextField).first, '刚想到的一句');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(stream.list().map((i) => i.text), contains('刚想到的一句'));
    expect(find.text('刚想到的一句'), findsOneWidget);
  });

  testWidgets('贴图入口：单枚图钉按钮，不再有来源子菜单', (WidgetTester tester) async {
    await pumpView(tester);
    // 用户要最简：图钉就是直接开系统文件框（默认桌面），不再弹
    // 「选文件 / 粘贴剪贴板」的来源选择器；截图走输入框里的 Ctrl+V。
    // 2026-11-17 视频 Tier 0：文件框同时放行视频（tooltip 同步更名）。
    expect(find.byTooltip('贴图片/视频'), findsOneWidget);
    expect(find.text('选择图片文件…'), findsNothing);
    expect(find.text('粘贴剪贴板图片'), findsNothing);
  });

  testWidgets('附件角标：图与视频分开计数', (WidgetTester tester) async {
    // 视频是**内容信号**，混成一个数会把"这条有视频"抹掉（2026-11-17 Tier 0）。
    seed('a', '带附件的', DateTime.now());
    stream.addAttachment(
      streamId: 'a',
      kind: 'image',
      path: r'C:\test\sinan\x.png',
    );
    stream.addAttachment(
      streamId: 'a',
      kind: 'video',
      path: r'C:\test\sinan\y.mp4',
    );
    await pumpView(tester);

    expect(find.text('1 图'), findsOneWidget);
    expect(find.text('1 视频'), findsOneWidget);
    // 停在读态：图片缩略图是 Image.file，测试环境没有真文件会抛图解码错。
  });

  testWidgets('编辑态：视频出文件片（双击系统播放器），不出缩略图', (WidgetTester tester) async {
    // Tier 0（2026-11-17）：视频不内联播放、不生成缩略图——文件片双击交给
    // 系统播放器。这里只钉"渲染的是文件片"；真拉起播放器进手点清单。
    seed('b', '只有视频', DateTime.now());
    stream.addAttachment(
      streamId: 'b',
      kind: 'video',
      path: r'C:\test\sinan\y.mp4',
    );
    await pumpView(tester);

    await doubleTap(tester, find.text('只有视频'));
    await tester.pumpAndSettle();
    expect(find.byType(AttachmentFileChip), findsOneWidget);
    expect(find.byType(Image), findsNothing, reason: '视频不生成缩略图');
  });

  testWidgets('全选：只选当前可见（搜索过滤后的）条目', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '苹果 想法', now);
    seed('b', '香蕉 想法', now.subtract(const Duration(seconds: 1)));
    await pumpView(tester);

    // 搜索到只剩一条（选择模式的候选 = open 过滤结果）。
    await tester.enterText(find.byType(TextField).at(0), '苹果');
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();

    expect(find.text('已选 1 / 1 条'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);
  });

  testWidgets('页头：搜索框/占位符/归档/选择 中心线一致（28 高）', (WidgetTester tester) async {
    seed('a', '一条', DateTime.now());
    seed('b', '归档的', DateTime.now(), archived: true);
    await pumpView(tester);

    final Rect search = tester.getRect(find.byType(TextField).at(0));
    final Rect hint = tester.getRect(find.text('搜索'));
    final Rect arch = tester.getRect(find.text('归档 1'));
    final Rect sel = tester.getRect(find.text('选择'));

    // 主题 `inputDecorationTheme` 会用 OutlineInputBorder 兜底 enabled/focused；
    // 必须显式 none，否则会画出"第二个搜索框"（2026-10-20 实报）。
    final TextField field = tester.widget<TextField>(
      find.byType(TextField).at(0),
    );
    expect(field.decoration?.enabledBorder, InputBorder.none);
    expect(field.decoration?.focusedBorder, InputBorder.none);

    final Rect editable = tester.getRect(find.byType(EditableText).first);
    expect(
      editable.center.dy,
      closeTo(search.center.dy, 1.0),
      reason: '输入行垂直居中（不能顶到上沿）',
    );
    expect(
      editable.center.dy,
      closeTo(hint.center.dy, 1.0),
      reason: '输入行与占位符对齐',
    );

    expect(search.height, 28, reason: '搜索框与按钮同高');
    expect(hint.center.dy, closeTo(search.center.dy, 0.5), reason: '占位符居中');
    expect(arch.center.dy, closeTo(search.center.dy, 0.5), reason: '归档标签对齐');
    expect(sel.center.dy, closeTo(search.center.dy, 0.5), reason: '选择标签对齐');

    final Rect count = tester.getRect(find.text('灵感 1 条'));
    expect(arch.center.dx, lessThan(search.center.dx), reason: '归档在最左');
    expect(search.center.dx, lessThan(count.center.dx), reason: '搜索框在归档右侧');
    expect(count.center.dx, lessThan(sel.center.dx), reason: '灵感计数在最右、「选择」更右');
  });

  testWidgets('搜索时归档入口不消失（计数用归档总数）', (WidgetTester tester) async {
    seed('a', '一条', DateTime.now());
    seed('b', '归档的', DateTime.now(), archived: true);
    await pumpView(tester);

    expect(find.text('归档 1'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), '一条');
    await tester.pump();

    expect(
      find.text('归档 1'),
      findsOneWidget,
      reason: '归档入口不参与搜索过滤，不能因为搜不到归档条目就消失',
    );
  });

  testWidgets('批量删除：确认后进回收站，主列表清空', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '第一条', now);
    seed('b', '第二条', now.subtract(const Duration(seconds: 1)));
    await pumpView(tester);

    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 / 2 条'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    // 确认框：点实色确认按钮（标题与按钮同名，用 FilledButton 精确定位）。
    await tester.tap(find.widgetWithText(FilledButton, '移入回收站'));
    await tester.pumpAndSettle();

    expect(stream.list(), isEmpty, reason: '两条都软删');
    expect(stream.listTrash(), hasLength(2), reason: '进回收站而不是硬删');
  });

  test('回收站：软删 → 恢复 → 彻底删除', () {
    final String a = stream.add('要删的')!.id;
    final String b = stream.add('要留的')!.id;
    expect(stream.list().map((i) => i.id), containsAll(<String>[a, b]));

    expect(stream.trash(a), isTrue);
    expect(stream.byId(a), isNull, reason: '回收站不参与正向读取');
    expect(stream.list().map((i) => i.id), <String>[b]);
    expect(stream.listTrash().map((i) => i.id), <String>[a]);

    expect(stream.restore(a), isTrue);
    expect(stream.listTrash(), isEmpty);
    expect(stream.list().map((i) => i.id), containsAll(<String>[a, b]));

    expect(stream.trashMany(<String>[a, b]), isTrue);
    expect(stream.listTrash(), hasLength(2));
    expect(stream.removeMany(<String>[a, b]), isTrue);
    expect(stream.listTrash(), isEmpty);
    expect(stream.byId(a), isNull);
  });

  test('使用即归档：复制到笔记 / 复制到画布后，源灵感自动进归档', () {
    // 先用一条灵感建出合法的文档目标（createSpark 的默认 content 不是块树）。
    final Note target = store.streamToNewNote(stream.add('目标笔记内容')!.id)!;
    final Note canvas = store.streamToNewCanvas(stream.add('目标画布内容')!.id)!;

    final String copied = stream.add('要复制到笔记的')!.id;
    expect(store.copyStreamIntoNote(copied, target.id), isTrue);
    expect(stream.byId(copied)!.archived, isTrue, reason: '复制=使用，应自动归档');

    final String onCanvas = stream.add('要复制到画布的')!.id;
    expect(store.copyStreamOntoCanvas(onCanvas, canvas.id), isTrue);
    expect(stream.byId(onCanvas)!.archived, isTrue, reason: '复制到画布=使用，应自动归档');
  });

  testWidgets('列表行带稳定 ValueKey：state 跟条目走，不跟索引走', (WidgetTester tester) async {
    // `_StreamRow` 有展开态 / 编辑 controller：没有 key 时 Sliver 按**索引**
    // 匹配，搜索过滤、新增、重排都会让这些 state 落到别的条目上（同
    // `note_list_view.dart` 修过的那个数据正确性问题）。
    seed('a', '甲', DateTime.now());
    seed('b', '乙', DateTime.now().subtract(const Duration(seconds: 1)));
    await pumpView(tester);

    final Set<String> keys = tester
        .widgetList(
          find.byWidgetPredicate((Widget w) => w.key is ValueKey<String>),
        )
        .map((Widget w) => (w.key! as ValueKey<String>).value)
        .toSet();
    expect(keys, containsAll(<String>['a', 'b']));
  });

  testWidgets('派生结果缓存：搜索 / 增删后都读到新结果，不读旧缓存', (WidgetTester tester) async {
    // 2026-11-16 把过滤 / 计数 / 拍平整份缓存（`_flowSlice`）后，必须钉住
    // "缓存会正确失效"：数据或搜索词一变就要重算。
    seed('a', '苹果', DateTime.now());
    seed('b', '香蕉', DateTime.now().subtract(const Duration(seconds: 1)));
    await pumpView(tester);

    await tester.enterText(find.byType(TextField).at(0), '苹果');
    await tester.pump();
    // 不用 `find.text('苹果')`：搜索框里的输入也叫「苹果」，会撞成两个。
    expect(find.text('香蕉'), findsNothing, reason: '搜索过滤掉非命中');

    // 新增：provider 换新 List ⇒ 缓存必须失效、新条目要出来。
    await container.read(streamProvider.notifier).add('苹果汁');
    await tester.pumpAndSettle();
    expect(find.text('苹果汁'), findsOneWidget);

    // 清空搜索词：缓存跟着回到全量。
    await tester.enterText(find.byType(TextField).at(0), '');
    await tester.pump();
    expect(find.text('香蕉'), findsOneWidget);
  });

  testWidgets('更多菜单：删除是红字（与批量工具条同色）', (WidgetTester tester) async {
    // 2026-11-16 用户定：破坏性动作要有视觉警示。删除入口统一 `scheme.error`。
    // （2026-11-17 起归档条目不设删除 ⇒ 剩本菜单 / 批量工具条两处。）
    // 2026-11-17 起「更多」只在**编辑态**（读态纯内容）⇒ 先双击进编辑再进菜单。
    seed('a', '一条', DateTime.now());
    await pumpView(tester);

    await doubleTap(tester, find.text('一条'));
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();

    // 复制确实收在同一个「更多」菜单里。
    expect(find.text('复制'), findsOneWidget);
    final Text deleteItem = tester.widget<Text>(find.text('删除'));
    expect(
      deleteItem.style?.color,
      AppTheme.light().colorScheme.error,
      reason: '菜单里的删除要用错误色红字',
    );
  });

  testWidgets('双击才编辑、单击不进编辑；右键菜单含「编辑」', (WidgetTester tester) async {
    // 2026-11-17 用户定：单击不编辑（防误触）；双击 / 右键「编辑」/ 键盘 Enter
    // 是同一入口的三个触发方式。
    seed('a', '一条', DateTime.now());
    await pumpView(tester);

    Finder editor() => find.byWidgetPredicate(
      (Widget w) => w is TextField && w.controller?.text == '一条',
    );

    await tester.tap(find.text('一条'));
    await tester.pumpAndSettle();
    expect(editor(), findsNothing, reason: '单击不进编辑');

    await tester.tapAt(
      tester.getCenter(find.text('一条')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget, reason: '右键菜单给「编辑」首项');
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(editor(), findsOneWidget, reason: '右键「编辑」进编辑态');

    // 收起后双击也进编辑。
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await doubleTap(tester, find.text('一条'));
    expect(editor(), findsOneWidget, reason: '双击进编辑');
  });

  testWidgets('编辑态点「更多」：菜单开出来、卡片不收（bug 回归）', (WidgetTester tester) async {
    // 2026-11-17 用户实报"点更多就关卡"：输入框在按下瞬间失焦、旧逻辑失焦
    // 即收，按钮还没弹菜单就连编辑态一起卸载。`delete` 的确认框同理（在卡外）。
    seed('a', '一条', DateTime.now());
    await pumpView(tester);
    await doubleTap(tester, find.text('一条'));

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();

    expect(find.text('复制'), findsOneWidget, reason: '菜单要开出来');
    expect(find.text('完成'), findsOneWidget, reason: '卡片仍在编辑态（不收）');

    // 菜单里的「删除」也点得动：确认框（卡外）打开期间卡片同样不收。
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(
      find.text('将 1 条灵感移入回收站？可在回收站恢复或彻底删除。'),
      findsOneWidget,
      reason: '确认框开出来',
    );
    expect(find.text('完成'), findsOneWidget, reason: '确认框期间卡片仍在');
  });

  testWidgets('右键弹同款菜单：点删除走确认框，确认后进回收站', (WidgetTester tester) async {
    seed('a', '右键的', DateTime.now());
    await pumpView(tester);

    await tester.tapAt(
      tester.getCenter(find.text('右键的')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();

    expect(find.text('转为新笔记'), findsOneWidget, reason: '右键弹出同款菜单');
    expect(find.text('转为新画布'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(
      find.text('将 1 条灵感移入回收站？可在回收站恢复或彻底删除。'),
      findsOneWidget,
      reason: '点删除先过确认框（软删进回收站，不是立即销毁）',
    );

    await tester.tap(find.widgetWithText(FilledButton, '移入回收站'));
    await tester.pumpAndSettle();

    expect(stream.list(), isEmpty, reason: '确认后软删');
    expect(stream.listTrash(), hasLength(1), reason: '进回收站而不是硬删');
  });

  testWidgets('右键对归档行与多选模式照常弹', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '普通的', now);
    seed('b', '已归档的', now.subtract(const Duration(days: 1)), archived: true);

    // 归档行只在**聚焦态**渲染（主列表只收待处理；台账页是另一套卡片）。
    // 右键照样弹菜单；但归档条目**不给「删除」**（2026-11-17 用户定）。
    container.read(streamFocusProvider.notifier).focusOn('b');
    await pumpView(tester);
    await tester.tapAt(
      tester.getCenter(find.text('已归档的')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('转为新笔记'), findsOneWidget, reason: '归档行右键也弹');
    expect(find.text('删除'), findsNothing, reason: '归档条目不设删除');
    await tester.tapAt(const Offset(1, 1)); // 点空白关菜单
    await tester.pumpAndSettle();

    // 多选模式：左键是勾选，右键照常弹菜单。
    await tester.tap(find.text('显示全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getCenter(find.text('普通的')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('转为新笔记'), findsOneWidget, reason: '多选模式右键照常弹');
  });

  // ─────────────────────── 翻卡视图（2026-11-25） ───────────────────────

  /// 读某枚箭头钮的可用态（[AppIconButton] 的 `onPressed == null` 即禁用）。
  VoidCallback? arrowOnPressed(WidgetTester tester, String tooltip) {
    final Finder b = find
        .ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(AppIconButton),
        )
        .first;
    return tester.widget<AppIconButton>(b).onPressed;
  }

  testWidgets('翻卡视图：切过去只剩中央卡 + 两侧箭头，到头各自置灰', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '第一条', now);
    seed('b', '第二条', now.subtract(const Duration(minutes: 1)));
    seed('c', '第三条', now.subtract(const Duration(minutes: 2)));
    await pumpView(tester);

    // 列表态：瀑布墙在，卡组不在。
    expect(find.byType(MasonryGridView), findsOneWidget);
    expect(find.byType(StreamDeckView), findsNothing);

    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();

    expect(container.read(streamViewModeProvider), StreamViewMode.deck);
    expect(find.byType(StreamDeckView), findsOneWidget);
    expect(find.byType(MasonryGridView), findsNothing, reason: '卡组态不渲染墙');

    // 起点（最新）：中央是第一条；左箭头到头置灰、右箭头可用。
    expect(find.text('第一条'), findsOneWidget, reason: '只有中央卡渲染文字');
    expect(arrowOnPressed(tester, '上一条（←）'), isNull, reason: '最新一条左侧无卡');
    expect(arrowOnPressed(tester, '下一条（→）'), isNotNull);

    // 点右箭头 → 第二条；两侧都有卡了。
    await tester.tap(find.byTooltip('下一条（→）'));
    await tester.pumpAndSettle();
    expect(find.text('第二条'), findsOneWidget);
    expect(find.text('第一条'), findsNothing, reason: '旧中央卡已换下');
    expect(arrowOnPressed(tester, '上一条（←）'), isNotNull);
    expect(arrowOnPressed(tester, '下一条（→）'), isNotNull);

    // 再翻到最旧：右箭头到头置灰。
    await tester.tap(find.byTooltip('下一条（→）'));
    await tester.pumpAndSettle();
    expect(find.text('第三条'), findsOneWidget);
    expect(arrowOnPressed(tester, '下一条（→）'), isNull, reason: '最旧一条右侧无卡');

    // 切回列表：墙回来，模式落库。
    await tester.tap(find.byTooltip('切换到列表视图'));
    await tester.pumpAndSettle();
    expect(find.byType(MasonryGridView), findsOneWidget);
    expect(container.read(streamViewModeProvider), StreamViewMode.list);
  });

  testWidgets('翻卡视图：←/→ 键盘翻页（Alt+方向键留给页面历史）', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '甲', now);
    seed('b', '乙', now.subtract(const Duration(minutes: 1)));
    await pumpView(tester);

    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();
    expect(find.text('甲'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('乙'), findsOneWidget, reason: '→ 往更旧翻');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('甲'), findsOneWidget, reason: '← 往更新翻');

    // 到头再按不动作、不抛异常。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('甲'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('翻卡视图：卡高恒定、宽高居中（内容长短不改变画框）', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    seed('a', '短句', now);
    seed('b', '很长的一条' * 40, now.subtract(const Duration(minutes: 1)));
    await pumpView(tester);
    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();

    final Rect shortCard = tester.getRect(
      find.byKey(const Key('streamDeckCard')),
    );
    final Rect deck = tester.getRect(find.byType(StreamDeckView));

    // 画框有上限、不铺满整屏；上下留白相等（垂直居中）。
    // P2 公式：宽 `min(680, 区宽 × 0.70)`、高 `min(580, 区高 × 0.75)`。
    // 卡组区高会被输入框吃掉一部分，所以高按公式算而不是写死。
    expect(shortCard.width, closeTo(680, 1), reason: '宽取上限 680');
    expect(
      shortCard.height,
      closeTo(math.min(580.0, deck.height * 0.75), 1),
      reason: '高按 P2 公式（受可用高限制）',
    );
    expect(
      (shortCard.top - deck.top) - (deck.bottom - shortCard.bottom),
      closeTo(0, 1),
      reason: '卡片垂直居中',
    );
    expect(
      (shortCard.left - deck.left) - (deck.right - shortCard.right),
      closeTo(0, 1),
      reason: '卡片水平居中',
    );

    // 翻到长文本那条：**画框尺寸完全不变**（内容在卡内滚动/居中）。
    await tester.tap(find.byTooltip('下一条（→）'));
    await tester.pumpAndSettle();
    final Rect longCard = tester.getRect(
      find.byKey(const Key('streamDeckCard')),
    );
    expect(longCard.size, shortCard.size, reason: '卡高恒定，内容长短不影响画框');
  });

  testWidgets('翻卡视图：两侧露边紧贴卡片外缘 + 扇形角度（坐标系/扇形回归）', (WidgetTester tester) async {
    // 2026-11-25 实报"完全错位"：侧块被放进整宽 Stack，负偏移落到页面左缘、
    // top 又叠了一次外层偏移。这条闸门盯住"露边必须紧贴卡片"。
    // 2026-11-26 起侧块改为**扇形**（底部中心轴心旋转），角度也一并钉住。
    final DateTime now = DateTime.now();
    seed('a', '最新', now);
    seed('b', '次新', now.subtract(const Duration(minutes: 1)));
    seed('c', '更旧', now.subtract(const Duration(minutes: 2)));
    await pumpView(tester);
    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();

    final Rect card = tester.getRect(find.byKey(const Key('streamDeckCard')));
    final Finder block1 = find.byKey(const ValueKey<String>('deck-block-b'));
    final Finder block2 = find.byKey(const ValueKey<String>('deck-block-c'));
    // 起点是最新一条 ⇒ 左侧无卡，右侧两层露边。
    final Rect peek1 = tester.getRect(block1);
    final Rect peek2 = tester.getRect(block2);

    // 水平偏移：第 1 层 +8、第 2 层 +16（扇形的主要露出量来自旋转）。
    expect(peek1.left, closeTo(card.left + 8, 1), reason: '第 1 层水平偏移 = 8');
    expect(peek1.right, closeTo(card.right + 8, 1), reason: '第 1 层与卡同宽');
    expect(peek2.left, closeTo(card.left + 16, 1), reason: '第 2 层水平偏移 = 16');
    // 顶部内缩 4/8（反正被裁掉），**底部反向伸出**同量 ⇒ 底角越过卡下沿露出来。
    expect(peek1.top, closeTo(card.top + 4, 1), reason: '第 1 层顶部内缩 4');
    expect(peek1.bottom, closeTo(card.bottom + 4, 1), reason: '第 1 层底部伸出 4');
    expect(peek2.top, closeTo(card.top + 8, 1), reason: '第 2 层顶部内缩 8');
    expect(peek2.bottom, closeTo(card.bottom + 8, 1), reason: '第 2 层底部伸出 8');

    // 扇形：第 1 层 3°、第 2 层 6°（轴心在底部中心 ⇒ 顶部露出多于底部）。
    double angleOf(Finder block) {
      final Transform t = tester.widget<Transform>(
        find.descendant(of: block, matching: find.byType(Transform)).first,
      );
      return math.atan2(t.transform.storage[1], t.transform.storage[0]);
    }

    expect(
      angleOf(block1),
      closeTo(3 * math.pi / 180, 0.001),
      reason: '第 1 层 3°',
    );
    expect(
      angleOf(block2),
      closeTo(6 * math.pi / 180, 0.001),
      reason: '第 2 层 6°',
    );
  });

  testWidgets('翻卡视图：侧卡顶部被裁（去顶角）、底部保留', (WidgetTester tester) async {
    // 2026-11-26 用户定：扇形只留"下角"，顶部切一条直边，减少抢视线的边角。
    seed('a', '一条', DateTime.now());
    seed('b', '二条', DateTime.now().subtract(const Duration(minutes: 1)));
    await pumpView(tester);
    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();

    final Finder clip = find.byWidgetPredicate(
      (Widget w) => w is ClipRect && w.clipper is DeckTopCutClipper,
    );
    expect(clip, findsOneWidget, reason: '侧卡层必须有顶部裁切');

    final DeckTopCutClipper clipper =
        tester.widget<ClipRect>(clip).clipper! as DeckTopCutClipper;
    expect(clipper.top, Tokens.spaceSm, reason: '裁切线 = 卡顶 + 8（避开圆角）');
    // 水平 / 底部都放宽：露边和底角都在卡片外，不能被一起裁掉。
    expect(
      clipper.getClip(const Size(100, 200)),
      const Rect.fromLTRB(-1000, 8, 1100, 1200),
      reason: '只裁顶部；左右 + 底部放宽，底角才露得出来',
    );
  });

  testWidgets('翻卡视图：中央卡用主题色微渐变，列表卡不加', (WidgetTester tester) async {
    seed('a', '一条', DateTime.now());
    await pumpView(tester);

    BoxDecoration cardDecoration() =>
        tester
                .widget<AnimatedContainer>(
                  find
                      .ancestor(
                        of: find.text('一条'),
                        matching: find.byType(AnimatedContainer),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;

    expect(cardDecoration().gradient, isNull, reason: '列表卡是纯色');

    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();

    final Gradient? g = cardDecoration().gradient;
    expect(g, isA<LinearGradient>(), reason: '中央卡用微渐变');
    expect(
      (g! as LinearGradient).colors.first,
      AppTheme.light().colorScheme.surface,
      reason: '顶部起于 surface',
    );
  });

  testWidgets('翻卡视图也保留输入框（切换视图只换下面的列表）', (WidgetTester tester) async {
    seed('a', '一条', DateTime.now());
    await pumpView(tester);

    // 列表态：搜索框 + 书写区 = 2 个 TextField。
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.tap(find.byTooltip('切换到翻卡视图'));
    await tester.pumpAndSettle();

    expect(
      find.byType(TextField),
      findsNWidgets(2),
      reason: '卡组态仍有搜索框 + 书写区（页眉与书写区是固定骨架）',
    );
    expect(
      find.byKey(const Key('streamDeckCard')),
      findsOneWidget,
      reason: '下面那段换成了卡组',
    );
  });
}
