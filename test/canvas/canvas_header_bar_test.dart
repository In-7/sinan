import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/app/providers.dart';
import 'package:sinan/src/canvas/canvas_header_bar.dart';
import 'package:sinan/src/canvas/canvas_surface.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_media.dart';
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/data/settings_store.dart';
import 'package:sinan/src/theme/app_float_surface.dart';
import 'package:sinan/src/theme/app_theme.dart';
import 'package:sinan/src/theme/tokens.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

/// 画布顶部动作带（2026-11-21 用户定）：与笔记标题行**同款同位置**——
/// 左撤销/重做，右 搜索/反链/标签；**不含目录**（画布没有大纲）。
void main() {
  late Database db;
  late ProviderContainer container;

  setUp(() {
    db = sqlite3.openInMemory();
    AppDatabase.migrateForTesting(db);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        noteStoreProvider.overrideWithValue(NoteStore(db)),
        settingsStoreProvider.overrideWithValue(SettingsStore(db)),
        appDataDirProvider.overrideWithValue(r'C:\test\sinan'),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Future<CanvasController> pumpSurface(
    WidgetTester tester, {
    String? noteId,
  }) async {
    final CanvasController controller = CanvasController();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: CanvasSurface(
              controller: controller,
              media: const RelativeMediaResolver('/data/sinan'),
              noteId: noteId,
            ),
          ),
        ),
      ),
    );
    return controller;
  }

  Future<void> teardown(WidgetTester tester, CanvasController c) async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  }

  testWidgets('无 noteId：只有撤销/重做（演示壳）', (tester) async {
    final CanvasController c = await pumpSurface(tester);
    expect(find.byKey(const ValueKey<String>('canvas.undo')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('canvas.redo')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('canvas.ear.find')), findsNothing);
    expect(find.byKey(const ValueKey<String>('canvas.ear.backlink')), findsNothing);
    expect(find.byKey(const ValueKey<String>('canvas.ear.tags')), findsNothing);
    await teardown(tester, c);
  });

  testWidgets('有 noteId：左撤销重做 + 右 搜索/反链/标签，且同一 y 同一热区', (
    tester,
  ) async {
    final CanvasController c = await pumpSurface(tester, noteId: 'n1');

    for (final String k in <String>[
      'canvas.undo',
      'canvas.redo',
      'canvas.ear.find',
      'canvas.ear.backlink',
      'canvas.ear.tags',
    ]) {
      expect(find.byKey(ValueKey<String>(k)), findsOneWidget, reason: k);
    }
    // 不含目录（画布没有大纲）。
    expect(find.byTooltip('目录'), findsNothing);

    final Rect undo = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.undo')),
    );
    final Rect find_ = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.ear.find')),
    );
    final Rect tags = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.ear.tags')),
    );

    // 同一条按钮带：同一 y。
    expect(find_.top, closeTo(undo.top, 0.5), reason: '左右两组同一 y');
    expect(tags.top, closeTo(undo.top, 0.5));
    // 热区 = 笔记同档（Tokens.headerActionSize）。
    expect(undo.width, closeTo(Tokens.headerActionSize, 0.5));
    expect(find_.width, closeTo(Tokens.headerActionSize, 0.5));
    // 浮岛内边距 2 + (32-28)/2 ⇒ 两端 28 按钮顶缘回到 **4**（与加浮岛前一致）。
    expect(undo.top, closeTo(4, 0.5), reason: '两端按钮位置不变（顶缘 4）');
    expect(find_.top, closeTo(4, 0.5), reason: '右端同样在 4');
    // 撤销在左、三只耳在右（标签最靠右）。
    // 左端：折叠钮槽 40 + 浮岛内距 12 + 胶囊内呼吸 12 ⇒ 撤销距屏幕左边 = 64。
    // （2026-12-01 留白调档：胶囊内呼吸 8 → 12，见 canvas_header_bar。）
    const double leftSafeInset =
        Tokens.collapseButtonSlotWidth + Tokens.spaceMd + Tokens.spaceMd;
    expect(undo.left, closeTo(leftSafeInset, 1));
    // 右端**不再对齐屏幕右缘**（2026-12-01 用户定：按内容宽，不撑满）——
    // 标签右缘只跟浮岛的右内呼吸对齐。
    final Rect island = tester.getRect(
      find
          .descendant(
            of: find.byType(CanvasHeaderBar),
            matching: find.byType(AppFloatSurface),
          )
          .first,
    );
    expect(tags.right, closeTo(island.right - Tokens.spaceMd, 1));
    final double screenRight =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(
      island.width,
      lessThan(screenRight - Tokens.collapseButtonSlotWidth * 2),
      reason: '浮岛要贴内容宽：撑满整条带会留下大片空白（用户 2026-12-01 实报）',
    );
    expect(find_.right, lessThan(tags.left), reason: '顺序：搜索 → 反链 → 标签');

    await teardown(tester, c);
  });

  testWidgets('留白档：组内 8 / 组间 16 / 工具条组内 8（2026-12-01 "太挤"调档）', (
    tester,
  ) async {
    final CanvasController c = await pumpSurface(tester, noteId: 'n1');

    Rect rectOf(String tooltip) => tester.getRect(find.byTooltip(tooltip));
    final Rect undo = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.undo')),
    );
    final Rect redo = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.redo')),
    );
    final Rect find_ = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.ear.find')),
    );
    final Rect backlink = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.ear.backlink')),
    );
    final Rect tags = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.ear.tags')),
    );
    final Rect select = rectOf('选择 / 框选');
    final Rect pan = rectOf('抓手（空格）');
    final Rect shape = rectOf('形状');
    final Rect connect = rectOf('连线（从一个 item 拖到另一个）');
    final Rect insert = rectOf('插入形状（按住拖拽定尺寸）/ 图片');

    // 组内 8：同组相邻按钮的净间距（含撤销/重做与三只耳）。
    expect(redo.left - undo.right, closeTo(Tokens.spaceSm, 1), reason: '撤销│重做');
    expect(
      backlink.left - find_.right,
      closeTo(Tokens.spaceSm, 1),
      reason: '搜索│反链',
    );
    expect(tags.left - backlink.right, closeTo(Tokens.spaceSm, 1), reason: '反链│标签');
    // 工具条组内同样 8（六枚 32 方块原 0 隔贴死，hover 连成一片）。
    expect(pan.left - select.right, closeTo(Tokens.spaceSm, 1), reason: '选择│抓手');
    expect(shape.left - pan.right, closeTo(Tokens.spaceSm, 1), reason: '抓手│形状');
    expect(
      connect.left - shape.right,
      closeTo(Tokens.spaceSm, 1),
      reason: '形状│连线',
    );

    // 组间 16（VerticalDivider 宽 16：线两侧各 ≈7.5 ≈ 组内，线浮在缝里）：
    // 文档级 │ 绘制工具 │ 插入/AI │ 文档信息，三道分隔。
    expect(
      select.left - redo.right,
      closeTo(Tokens.spaceLg, 1),
      reason: '撤销/重做 │ 绘制工具',
    );
    expect(
      insert.left - connect.right,
      closeTo(Tokens.spaceLg, 1),
      reason: '绘制工具 │ 插入',
    );
    expect(
      find_.left - insert.right,
      closeTo(Tokens.spaceLg, 1),
      reason: '插入/AI │ 搜索/反链/标签',
    );

    await teardown(tester, c);
  });

  testWidgets('搜索：输入卡片文字 → 命中并可选中该卡片', (tester) async {
    final CanvasController c = await pumpSurface(tester, noteId: 'n1');
    final CardItem card = CardItem(
      id: 'c1',
      rect: const Rect.fromLTWH(0, 0, 200, 100),
      blockId: 'b1',
      text: '番茄工作法',
    );
    c.document.addItem(card);
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('canvas.ear.find')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '番茄');
    await tester.pumpAndSettle();
    expect(find.text('番茄工作法'), findsWidgets, reason: '结果列表有这条');

    await tester.tap(find.text('番茄工作法').last);
    await tester.pumpAndSettle();
    expect(c.hasSelection, isTrue, reason: '选中命中的卡片');
    expect(c.selectedItems.single.id, 'c1');

    await teardown(tester, c);
  });

  testWidgets('浮岛两端各让出折叠钮槽：贴卡片左缘也不落在钮的落点上', (
    WidgetTester tester,
  ) async {
    final CanvasController c = await pumpSurface(tester, noteId: 'n');
    // 折叠钮：热区 28、左边距 7 ⇒ 占「卡片边缘 + 7 .. + 35」，y 4..32。
    // 浮岛（含它的左右内距）必须整条排在 40 之外，才既不压钮、也不被钮压。
    const double slot = Tokens.collapseButtonSlotWidth;
    final Rect island = tester.getRect(
      find
          .descendant(
            of: find.byType(CanvasHeaderBar),
            matching: find.byType(AppFloatSurface),
          )
          .first,
    );
    final double screenRight =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(island.left, greaterThanOrEqualTo(slot));
    // 右端不再"吃满到屏幕右缘"：浮岛宽度 = 内容宽（只在窄窗时才被夹到 max）。
    expect(island.width, lessThan(screenRight - slot * 2));
    // 首尾按钮也要整枚落在槽外（hover 方角不被钮的落点盖住）。
    final Rect undo = tester.getRect(
      find.byKey(const ValueKey<String>('canvas.undo')),
    );
    expect(undo.left, greaterThanOrEqualTo(slot));
    await teardown(tester, c);
  });
}
