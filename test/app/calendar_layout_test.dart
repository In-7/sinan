import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;
import 'package:sinan/src/app/home_hub.dart';
import 'package:sinan/src/app/home_screen.dart';
import 'package:sinan/src/app/providers.dart';
import 'package:sinan/src/app/settings_panel.dart' show appNavigatorKey;
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/data/settings_store.dart';
import 'package:sinan/src/domain/note.dart';
import 'package:sinan/src/theme/app_theme.dart';
import 'package:sinan/src/theme/tokens.dart';
// 只取 Database / sqlite3：sqlite3 还导出一个 `Row`，与 Flutter 的 Row 撞名。
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

import 'dart:ui' show PointerDeviceKind;

/// **日历视图布局契约**（2026-11-14 用户定）。
///
/// 日期面板搬到笔记列表列的位置：同样 [Tokens.noteListWidth](240) 宽、同样
/// 可折叠，但内容是月份网格而不是笔记行 ⇒ 不复用 [NoteListColumn]（它写死了
/// 搜索 / 筛选 / 新建分半钮）。日历页**不要筛选与搜索**。
///
/// 数据口径是「日记」：按 `createdAt` 归组、笔记与画布混排显示、不受后来
/// 修改日期影响；写日记入口只新建笔记。
void main() {
  void mockWindowManager(WidgetTester tester) {
    const MethodChannel channel = MethodChannel('window_manager');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall call,
    ) async {
      return switch (call.method) {
        'isFocused' || 'isMaximized' || 'isFullScreen' => false,
        _ => null,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  ProviderContainer buildContainer() {
    final Database db = sqlite3.openInMemory();
    AppDatabase.migrateForTesting(db);
    db.execute('PRAGMA foreign_keys = ON;');
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        noteStoreProvider.overrideWithValue(NoteStore(db)),
        settingsStoreProvider.overrideWithValue(SettingsStore(db)),
        appDataDirProvider.overrideWithValue(r'C:\test\sinan'),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(db.close);
    return container;
  }

  Widget app(ProviderContainer container) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      navigatorKey: appNavigatorKey,
      theme: AppTheme.light(),
      home: const HomeScreen(),
    ),
  );

  /// 右格结果页里的卡片（_CardsGrid 给每张卡钉的 key 前缀）。
  Finder resultCards() => find.byWidgetPredicate((Widget w) {
    final Object? key = w.key;
    return key is ValueKey<String> && key.value.startsWith('note-card-');
  });

  Finder inResults(Finder of) =>
      find.descendant(of: find.byType(CalendarListResults), matching: of);

  Future<ProviderContainer> pumpCalendar(
    WidgetTester tester, {
    List<String> titles = const <String>[],
    List<String> canvasTitles = const <String>[],
  }) async {
    final TestFlutterView view = tester.view;
    view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    mockWindowManager(tester);

    final ProviderContainer container = buildContainer();
    final List<String> ids = <String>[];
    for (final String t in titles) {
      final Note n = await container.read(notesProvider.notifier).createNote();
      await container.read(notesProvider.notifier).saveTitle(n.id, t);
      ids.add(n.id);
    }
    for (final String t in canvasTitles) {
      final Note n = await container
          .read(notesProvider.notifier)
          .createNote(kind: NoteKind.canvas);
      await container.read(notesProvider.notifier).saveTitle(n.id, t);
      ids.add(n.id);
    }
    container.read(navHistoryProvider.notifier).selectHome(HomeView.calendar);
    await tester.pumpWidget(app(container));
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('日历文字启用 palt 标点压缩（2026-12-09 底层统一）', (
    WidgetTester tester,
  ) async {
    await pumpCalendar(tester);
    // 月份标题（"YYYY 年 M 月"）走日历自己的 titleLarge 样式。
    final Finder month = find.textContaining('月').first;
    final Text title = tester.widget<Text>(month);
    expect(
      title.style?.fontFeatures?.map((f) => f.feature),
      contains('palt'),
      reason: '日历月份标题与编辑器/灵感共用 AppTheme.cjkPalt',
    );
  });

  testWidgets('日历：左 240 列做导航、右格卡片结果页、可折叠、无筛选与搜索', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(tester);

    expect(find.byType(CalendarListColumn), findsOneWidget);
    // 2026-11-28：左列只放月历 + 列表导航；结果到右侧整格看卡片。
    expect(find.byType(CalendarListResults), findsOneWidget);
    expect(
      inResults(find.textContaining('这天没有新建内容')),
      findsOneWidget,
      reason: '空态在右格结果页',
    );
    expect(resultCards(), findsNothing, reason: '空库时没有卡片');
    expect(
      tester.getSize(find.byType(CalendarListColumn)).width,
      Tokens.noteListWidth,
      reason: '列宽与笔记页一致（240）',
    );
    expect(find.byTooltip('筛选与排序'), findsNothing, reason: '日历页不需要筛选');
    expect(find.byTooltip('搜索'), findsNothing, reason: '日历页不需要搜索');

    // 折叠钮文案按视图变，且按下去真的生效（旧整卡日历里它按了没反应）。
    final Finder collapse = find.byTooltip('收起日历');
    expect(collapse, findsOneWidget);
    await tester.tap(collapse);
    await tester.pumpAndSettle();
    expect(container.read(listCollapsedProvider), isTrue);
    expect(find.byTooltip('展开日历'), findsOneWidget);
  });

  testWidgets('日历列头部与笔记列同构：折叠位留空、标题同位、列内同底', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(tester);
    final DateTime now = DateTime.now();
    final String title = '${now.month}月${now.day}日';
    final Rect column = tester.getRect(find.byType(CalendarListColumn));
    final Rect month = tester.getRect(find.text(title));

    // ① 折叠钮占 y=4..32、x=7..35 ⇒ 日期标题必须在它下方（工具行留 36）。
    expect(month.top, greaterThanOrEqualTo(36), reason: '工具行要把折叠钮的位置空出来');
    // ② 标题左缘与笔记列「视图名」同为 spaceMd(12)。
    expect(month.left, closeTo(column.left + Tokens.spaceMd, 1));
    // 标题行**只有日期文本**：曾在月份后放篇数被读成「10 月 54 日」
    //（2026-11-14 用户实报）；现在标题本身就是「11月14日」，篇数交给
    // 网格浅绿底与左列篇目区表达。
    final Finder titleRow = find
        .ancestor(of: find.text(title), matching: find.byType(Row))
        .first;
    expect(
      find.descendant(of: titleRow, matching: find.byType(Text)),
      findsOneWidget,
      reason: '标题行不该再有篇数文字',
    );

    // ③ 内容区与标题头**同底**（2026-11-16 用户定，回退 11-14 的底色区分）：
    //    不再另铺 surface，左列整列读作一张卡。
    expect(
      find.byWidgetPredicate(
        (Widget w) =>
            w is ColoredBox && w.color == Bauhaus.surface(Brightness.light),
      ),
      findsNothing,
      reason: '日历列整列同底，颜色和标题头统一',
    );

    // ④ 切到笔记视图，标题基线一致。
    container.read(navHistoryProvider.notifier).selectHome(HomeView.notes);
    await tester.pumpAndSettle();
    final Rect noteLabel = tester.getRect(find.text('笔记'));
    expect(
      (month.center.dy - noteLabel.center.dy).abs(),
      lessThan(2),
      reason: '日历的月份标题与「笔记」标题同一 y',
    );
  });

  testWidgets('日记口径：同一天笔记 + 画布都显示，改标题也不会挪到别的日期', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲笔记'],
      canvasTitles: const <String>['乙画布'],
    );

    // 篇目在**右格卡片结果页**，且不再显示「新建 N 篇」小标题。
    Finder dayCards() => resultCards();
    expect(dayCards(), findsNWidgets(2), reason: '笔记 + 画布两张卡都在右格');
    expect(find.textContaining('新建 2 篇'), findsNothing, reason: '不显示篇数小标题');
    // 二元标记：有内容的那天铺**一整块浅绿圆角方底**；绿点已撤、
    // 也不编码篇数（2026-11-14 用户定「只要这天写了就行」）。
    final Color entryFill = AppTheme.calendarEntryFill(Brightness.light);
    Finder entryFills() => find.descendant(
      of: find.byType(CalendarListColumn),
      matching: find.byWidgetPredicate(
        (Widget w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == entryFill,
      ),
    );
    expect(entryFills(), findsOneWidget, reason: '有新建的那天铺浅绿底');
    expect(
      find.byWidgetPredicate((Widget w) => w is Positioned && w.bottom == 2),
      findsNothing,
      reason: '绿点已撤',
    );
    expect(
      find.descendant(
        of: find.byType(CalendarListColumn),
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      ),
      findsNothing,
      reason: '状态底与今天描边都改成圆角方形',
    );

    expect(find.textContaining('甲笔记'), findsOneWidget, reason: '笔记结果要显示');
    expect(find.textContaining('乙画布'), findsOneWidget, reason: '画布结果也要显示');

    // 改标题会推进 revisedAt，但日历按 createdAt 归组 ⇒ 仍留在今天。
    final List<Note> all = container.read(notesProvider).value!;
    final Note first = all.firstWhere((Note n) => n.title == '甲笔记');
    await container.read(notesProvider.notifier).saveTitle(first.id, '甲笔记改');
    await tester.pumpAndSettle();
    expect(inResults(find.textContaining('甲笔记改')), findsOneWidget);
    expect(dayCards(), findsNWidgets(2), reason: '改过的内容仍算今天新建');

    // 再加 3 篇（同一天）⇒ 2→5 行，网格标记仍是同一块浅绿底：
    // 二元标记不随篇数变化，篇数由左列列表行数自然表达。
    for (int i = 0; i < 3; i++) {
      await container.read(notesProvider.notifier).createNote();
    }
    await tester.pumpAndSettle();
    expect(entryFills(), findsOneWidget, reason: '二元标记不随篇数变化');
    expect(dayCards(), findsNWidgets(5), reason: '右格卡片数如实增长');
    expect(find.textContaining('新建 5 篇'), findsNothing);

    // 点右格卡片 ⇒ 唯一跳转通道 ⇒ 右格切成详情（主从一致）。
    await tester.tap(inResults(find.text('甲笔记改')));
    await tester.pumpAndSettle();
    expect(
      container.read(selectedNoteIdProvider),
      isNotNull,
      reason: '点卡片才出编辑器 / 画布',
    );
  });

  testWidgets('右格卡片结果页：画布走几何鸟瞰、只读无「更多」、卡片无墨边', (WidgetTester tester) async {
    await pumpCalendar(
      tester,
      titles: const <String>['甲笔记'],
      canvasTitles: const <String>['乙画布'],
    );

    expect(resultCards(), findsNWidgets(2));
    expect(
      inResults(find.byType(CanvasThumbnailView)),
      findsOneWidget,
      reason: '画布卡在右格复用缩略图视图',
    );

    Finder cardBorders() => find.descendant(
      of: find.byWidgetPredicate((Widget w) {
        final Object? key = w.key;
        return key is ValueKey<String> && key.value.startsWith('note-card-');
      }),
      matching: find.byWidgetPredicate((Widget w) {
        if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
        return (w.decoration as BoxDecoration).border != null;
      }),
    );
    expect(cardBorders(), findsNothing, reason: '日历只读结果卡的墨边太重');

    // 只读：不传删除 / 收藏 ⇒ 卡片上没有「···」入口，也没有写日记。
    expect(find.byTooltip('更多'), findsNothing, reason: '日历页只读');
    expect(find.byTooltip('写日记'), findsNothing, reason: '日历页只读');
  });

  testWidgets('空态：没有新建内容（文案同时涵盖笔记与画布）', (WidgetTester tester) async {
    await pumpCalendar(tester);
    expect(
      inResults(find.textContaining('这天没有新建内容')),
      findsOneWidget,
      reason: '空态在右格结果页',
    );
  });

  testWidgets('今天：选中态也保留纯绿字 + 1.5px 绿描边', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(tester);
    final Color todayInk = AppTheme.calendarTodayInk(Brightness.light);
    final DateTime now = DateTime.now();

    // 2026-11-14 修：旧条件 `isToday && !isSelected` 让默认态（选中 = 今天）
    // 的今天标识整个消失，只剩 w600 ⇒ 用户实报「加粗不明显，看不出来」。
    Finder todayBorder() => find.byWidgetPredicate((Widget w) {
      if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
      final BoxBorder? boxBorder = (w.decoration as BoxDecoration).border;
      if (boxBorder is! Border) return false;
      return boxBorder.top.color == todayInk && boxBorder.top.width == 1.5;
    });
    expect(todayBorder(), findsOneWidget, reason: '今天=选中时也必须画绿描边');

    // ⚠️ 不能 `find.text('${now.day}')` 取单条：月历首/尾常带**上月或下月的
    // 同号日期**（例：2026-11 的格子从 10-26 开始，26 号会出现两次），
    // 一旦今天恰好是那个号就会 "Too many elements"（2026-11-26 实测）。
    // 改为在候选里**按今天绿字**筛出那一条，语义不变且与日期无关。
    Text todayText() {
      final Iterable<Text> cells = tester.widgetList<Text>(
        find.descendant(
          of: find.byType(CalendarListColumn),
          matching: find.text('${now.day}'),
        ),
      );
      return cells.singleWhere(
        (Text t) => t.style?.color == todayInk,
        orElse: () => throw StateError('没有找到今天的绿字格（day=${now.day}）'),
      );
    }

    expect(todayText().style?.color, todayInk, reason: '今天数字纯绿');
    expect(todayText().style?.fontWeight, FontWeight.w600);

    // 选中别的一天：今天的绿描边与绿字仍在（不再被 !isSelected 吃掉）。
    container
        .read(calendarSelectionProvider.notifier)
        .pickDay(
          DateTime(
            now.year,
            now.month,
            now.day > 10 ? now.day - 1 : now.day + 1,
          ),
        );
    await tester.pumpAndSettle();
    expect(todayBorder(), findsOneWidget, reason: '今天不选中也保留绿描边');
    expect(todayText().style?.color, todayInk);
  });

  testWidgets('回到今天：本月选中别天也出现，点击后拨回月份与选中日', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(tester);
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final notifier = container.read(calendarSelectionProvider.notifier);

    // 静止态**常驻浅底**（2026-11-15 拟态背景）：本月只显示两枚切月钮。
    // 形态契约（2026-11-16 用户定）：4px 圆角的**方件** + 1px hairline 边框、
    // **常态透明**（背景色只在悬浮时叠）。20×20 里用 radiusSm(10) 是半宽 =
    // 正圆，读不出方形。
    Finder tinyButtons() => find.descendant(
      of: find.byType(CalendarListColumn),
      matching: find.byWidgetPredicate((Widget w) {
        if (w is! DecoratedBox || w.decoration is! BoxDecoration) return false;
        final BoxDecoration d = w.decoration as BoxDecoration;
        return d.color == Colors.transparent &&
            d.border != null &&
            d.borderRadius == BorderRadius.circular(Tokens.radiusXxs);
      }),
    );
    expect(tinyButtons(), findsNWidgets(2), reason: '两枚切月钮各一层常驻底');

    // 默认就在今天 ⇒ 不需要返回入口。
    expect(find.text('回到今天'), findsNothing);

    // 仍在本月，但选中别的一天 ⇒ 入口必须出现（旧条件只看月份会漏掉）。
    notifier.pickDay(
      DateTime(now.year, now.month, now.day > 10 ? now.day - 1 : now.day + 1),
    );
    await tester.pumpAndSettle();
    expect(find.text('回到今天'), findsOneWidget, reason: '只要不在今天就该有返回入口');
    expect(tinyButtons(), findsNWidgets(3), reason: '「回到今天」与切月钮同款常驻底');

    await tester.tap(find.text('回到今天'));
    await tester.pumpAndSettle();
    expect(container.read(calendarSelectionProvider).selected, today);
    expect(find.text('回到今天'), findsNothing);

    // 翻到上个月 ⇒ 入口也在，点击后月份与选中日一起回今天。
    final DateTime prevMonth = DateTime(now.year, now.month - 1);
    notifier.pickMonth(prevMonth);
    await tester.pumpAndSettle();
    expect(find.text('回到今天'), findsOneWidget);
    expect(
      container.read(calendarSelectionProvider).selected.month,
      prevMonth.month,
      reason: '切月时选中日跟着移到新月，M月D日标题与网格不脱节',
    );
    await tester.tap(find.text('回到今天'));
    await tester.pumpAndSettle();
    expect(
      container.read(calendarSelectionProvider).month,
      DateTime(now.year, now.month),
    );
    expect(container.read(calendarSelectionProvider).selected, today);
  });

  testWidgets('分组区：无智能列表，24px 留白，标题可折叠、子行无箭头、内置三类顺序固定', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(tester);

    expect(find.text('智能列表'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('calendar_section_smart')),
      findsNothing,
    );
    for (final String key in <String>[
      'calendar_list_today',
      'calendar_list_recent7',
      'calendar_list_favorites',
    ]) {
      expect(find.byKey(ValueKey<String>(key)), findsNothing);
    }
    expect(
      find.descendant(
        of: find.byType(CalendarListColumn),
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is SizedBox && w.width == null && w.height == Tokens.spaceXl,
        ),
      ),
      findsOneWidget,
      reason: '月历与分类之间是 24px 日式留白，不是日记内容位',
    );

    expect(find.text('我的分组'), findsOneWidget);
    final Finder work = find.byKey(
      const ValueKey<String>('calendar_list_group_工作'),
    );
    final Finder life = find.byKey(
      const ValueKey<String>('calendar_list_group_生活'),
    );
    final Finder reading = find.byKey(
      const ValueKey<String>('calendar_list_group_阅读'),
    );
    expect(work, findsOneWidget);
    expect(life, findsOneWidget);
    expect(reading, findsOneWidget);
    for (final Finder row in <Finder>[work, life, reading]) {
      expect(
        find.descendant(of: row, matching: find.text('0')),
        findsOneWidget,
        reason: '内置 0 篇仍露，淡墨 0 且可点',
      );
    }
    expect(tester.getRect(work).top, lessThan(tester.getRect(life).top));
    expect(
      tester.getRect(life).top,
      lessThan(tester.getRect(reading).top),
      reason: '固定顺序：工作 → 生活 → 阅读',
    );
    expect(
      tester.getRect(life).top - tester.getRect(work).bottom,
      closeTo(Tokens.spaceXs, 1),
      reason: '每行之间留一档呼吸',
    );

    final Rect headerText = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('calendar_section_groups')),
        matching: find.text('我的分组'),
      ),
    );
    final Rect childText = tester.getRect(
      find.descendant(of: work, matching: find.text('#工作')),
    );
    expect(
      childText.left - headerText.left,
      closeTo(Tokens.spaceSm, 1),
      reason: '子行标题比分组标题右移一档',
    );

    const ValueKey<String> sectionKey = ValueKey<String>(
      'calendar_section_groups',
    );
    final Semantics header = tester.widget<Semantics>(find.byKey(sectionKey));
    expect(header.properties.button, isTrue, reason: '分区标题自己可折叠');
    expect(header.properties.expanded, isTrue);
    expect(
      find.descendant(
        of: find.byKey(sectionKey),
        matching: find.byType(RotatedBox),
      ),
      findsOneWidget,
      reason: '分区标题带折叠箭头',
    );
    for (final Finder row in <Finder>[work, life, reading]) {
      expect(
        find.descendant(of: row, matching: find.byType(RotatedBox)),
        findsNothing,
        reason: '子行是叶子，不画折叠箭头',
      );
    }

    await tester.tap(find.text('我的分组'));
    await tester.pumpAndSettle();
    expect(work, findsNothing, reason: '点标题可把整个分类区折起来');
    await tester.tap(find.text('我的分组'));
    await tester.pumpAndSettle();
    expect(work, findsOneWidget);
    expect(life, findsOneWidget);
    expect(reading, findsOneWidget);

    await tester.tap(work);
    await tester.pumpAndSettle();
    final CalendarListTarget target = container.read(
      calendarListTargetProvider,
    );
    expect(target.kind, CalendarListKind.tag);
    expect(target.tag, '工作');
    expect(resultCards(), findsNothing);
    expect(
      inResults(find.textContaining('这里还没有内容')),
      findsOneWidget,
      reason: '点空的内置分组进右格空态',
    );
  });

  testWidgets('分组区标题：悬浮才露出「+」，带悬浮提示，点它就地新建分组', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(tester);

    // ⚠️ 不能 `find.byTooltip`：`material_ui` 自带一份 `Tooltip`（不是 SDK
    // `flutter/material` 的那个类），而已这里开了 `excludeFromSemantics`
    // ⇒ 没有 `RawTooltip` 语义可供 byTooltip 匹配，一律查不到。按 message 直查。
    Finder addTooltip() => find.byWidgetPredicate(
      (Widget w) => w is Tooltip && w.message == '新建分组',
    );

    expect(find.byType(tabler.Plus), findsNothing, reason: '不悬浮时不露「+」');
    expect(addTooltip(), findsNothing, reason: '不露就没有提示');

    // 手动派发鼠标移动（驱动 MouseRegion.onEnter）——须先 addPointer 登记指针。
    final Offset at = tester.getCenter(find.text('我的分组'));
    final TestPointer pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.addPointer(location: at));
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.pump();
    expect(find.byType(tabler.Plus), findsOneWidget, reason: '悬浮才露出「+」');
    expect(
      addTooltip(),
      findsOneWidget,
      reason: '「+」只有图标，必须有悬浮提示说明用途',
    );

    // 鼠标移开 ⇒ 「+」收回去，不留残影。
    await tester.sendEventToBinding(pointer.hover(const Offset(4, 4)));
    await tester.pump();
    expect(find.byType(tabler.Plus), findsNothing);
    expect(addTooltip(), findsNothing);

    await tester.sendEventToBinding(pointer.hover(at));
    await tester.pump();
    await tester.tap(find.byType(tabler.Plus));
    await tester.pumpAndSettle();
    // 输入框在日历左列里（页面别处还有 AI 问答框，得按列限定）。
    Finder newCategoryInput() => find.descendant(
      of: find.byType(CalendarListColumn),
      matching: find.byType(TextField),
    );
    expect(newCategoryInput(), findsOneWidget, reason: '就地一行输入框');

    await tester.enterText(newCategoryInput(), '项目');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(newCategoryInput(), findsNothing, reason: '建完就收输入框');
    expect(
      find.byKey(const ValueKey<String>('calendar_list_group_项目')),
      findsOneWidget,
      reason: '新分组进「我的分组」段（0 篇也露）',
    );
    expect(container.read(customCategoriesProvider), contains('项目'));
    expect(
      container
          .read(calendarListSummaryProvider)
          .groups
          .map((CalendarTagStat s) => s.tag),
      contains('项目'),
    );
    expect(
      container.read(calendarListSummaryProvider).tags,
      isEmpty,
      reason: '分组不是标签：它不进「标签」段',
    );

    // 重名 / 内置名不再建（内置三项是固定分类）。
    expect(
      container.read(customCategoriesProvider.notifier).add('项目'),
      isFalse,
    );
    expect(
      container.read(customCategoriesProvider.notifier).add('工作'),
      isFalse,
    );
  });

  testWidgets('标签段：标签云铺满宽度（一排多枚）、不缩进、宽度跟着名字走', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲灵感', '乙资料'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    await container.read(notesProvider.notifier).saveTags(
      all.firstWhere((Note n) => n.title == '甲灵感').id,
      const <String>['灵感'],
    );
    await container.read(notesProvider.notifier).saveTags(
      all.firstWhere((Note n) => n.title == '乙资料').id,
      const <String>['资料'],
    );
    await tester.pumpAndSettle();

    // ⚠️ 只用**两枚短标签**：标签按「最近使用 → 条数 → 名称」排，位置与顺序
    // 有关；掺进长名字 / 第三枚会让"同一排""左缘"这类几何断言随排序漂移。
    // 长名字的截断单独一个用例（下面那条）。
    final Finder idea = find.byKey(
      const ValueKey<String>('calendar_list_tag_灵感'),
    );
    final Finder doc = find.byKey(
      const ValueKey<String>('calendar_list_tag_资料'),
    );
    expect(idea, findsOneWidget, reason: '标签段的名字是小标签');
    expect(doc, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('calendar_list_tag_工作')),
      findsNothing,
      reason: '分组有自己的一行（calendar_list_group_工作），不在标签云里',
    );

    // ① **不是一行一个**：两枚短标签落在同一排（top 相同）。
    expect(
      tester.getRect(idea).top,
      closeTo(tester.getRect(doc).top, 0.5),
      reason: '标签云：短的并排铺满，不各占一行',
    );

    // ② **不缩进**：标签左缘 = 「标签」标题折叠箭头的左缘（2026-11-28 用户定）。
    final Rect chevron = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('calendar_section_tags')),
        matching: find.byType(RotatedBox),
      ),
    );
    final double chipLeft = <double>[
      tester.getRect(idea).left,
      tester.getRect(doc).left,
    ].reduce((double a, double b) => a < b ? a : b);
    expect(
      chipLeft,
      closeTo(chevron.left, 0.5),
      reason: '标签从折叠图标那一列开始，不吃子行缩进',
    );
    expect(
      chipLeft,
      lessThan(tester.getRect(find.text('#工作')).left),
      reason: '分组行仍缩进一档，两者左缘刻意不等',
    );

    // ③ 宽度跟着名字走：都只包住「#名字 + 篇数」，没铺满整列。
    final double columnWidth = tester
        .getSize(find.byType(CalendarListColumn))
        .width;
    for (final Finder chip in <Finder>[idea, doc]) {
      expect(
        tester.getSize(chip).width,
        lessThan(columnWidth / 3),
        reason: '小标签不拉成整行',
      );
    }

    // ④ 底色是**原色淡染**：色相一致于蓝 / 绿 / 黄三选一。
    final Material chip = tester.widget<Material>(
      find.descendant(of: idea, matching: find.byType(Material)).first,
    );
    final Color fill = chip.color!;
    expect(fill.a, closeTo(0.20, 0.01), reason: '亮色 20% 淡染，不烤实');
    expect(
      <Color>[
        Bauhaus.blue(Brightness.light),
        Bauhaus.green(Brightness.light),
        Bauhaus.yellow(Brightness.light),
      ],
      contains(fill.withValues(alpha: 1)),
      reason: '红不入标签调色板（删除语义）',
    );

    // ⑤ 点标签照样切右格目标（同一批 key，交互不变）。
    await tester.ensureVisible(idea);
    await tester.tap(idea);
    await tester.pumpAndSettle();
    final CalendarListTarget target = container.read(
      calendarListTargetProvider,
    );
    expect(target.kind, CalendarListKind.tag);
    expect(target.tag, '灵感');
    expect(inResults(find.text('甲灵感')), findsOneWidget);
  });

  testWidgets('超长标签名：撑满可用宽就截断，绝不撑破 240 列', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲长名'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    await container.read(notesProvider.notifier).saveTags(
      all.first.id,
      const <String>['一个非常非常长的标签名字'],
    );
    await tester.pumpAndSettle();

    final Finder chip = find.byKey(
      const ValueKey<String>('calendar_list_tag_一个非常非常长的标签名字'),
    );
    expect(chip, findsOneWidget);
    final Rect column = tester.getRect(find.byType(CalendarListColumn));
    final Rect chipRect = tester.getRect(chip);
    expect(
      chipRect.right,
      lessThanOrEqualTo(column.right + 0.5),
      reason: '再长的标签也不撑破 240 列',
    );
    expect(
      chipRect.left,
      greaterThanOrEqualTo(column.left),
      reason: '也不向左溢出',
    );
  });

  testWidgets('新建分组输入框：空着点外部就收起，已输入则留着不误建', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(tester);

    // 输入框在日历左列里（页面别处还有 AI 问答框，得按列限定）。
    Finder input() => find.descendant(
      of: find.byType(CalendarListColumn),
      matching: find.byType(TextField),
    );
    // 右格空态文案：非交互，拿来当"外部"落点。
    final Finder outside = inResults(find.textContaining('这天没有新建内容'));

    final Offset at = tester.getCenter(find.text('我的分组'));
    final TestPointer pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.addPointer(location: at));
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.pump();

    // ① 打开后**什么都没打**就点外部 ⇒ 自己收起（用户报的正是这一条）。
    await tester.tap(find.byType(tabler.Plus));
    await tester.pumpAndSettle();
    expect(input(), findsOneWidget);
    await tester.tap(outside);
    await tester.pumpAndSettle();
    expect(input(), findsNothing, reason: '空着点外部自动关闭');

    // ② 打了字再点外部 ⇒ 留着（分组没有删除入口，误点不该落盘），Esc 才丢弃。
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.pump();
    await tester.tap(find.byType(tabler.Plus));
    await tester.pumpAndSettle();
    await tester.enterText(input(), '项目');
    await tester.tap(outside);
    await tester.pumpAndSettle();
    expect(input(), findsOneWidget, reason: '有字不关');
    expect(
      tester.widget<TextField>(input()).controller!.text,
      '项目',
      reason: '打的字不能被点外部吞掉',
    );
    expect(container.read(customCategoriesProvider), isNot(contains('项目')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input(), findsNothing, reason: 'Esc 丢弃');
    expect(container.read(customCategoriesProvider), isNot(contains('项目')));
  });

  testWidgets('分组右键：自建分组可删（名字落回标签段），内置三项无菜单', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲项目'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    // 笔记上打了「项目」标签 + 又把它建成同名分组 ⇒ 只露分组行。
    await container.read(notesProvider.notifier).saveTags(
      all.first.id,
      const <String>['项目'],
    );
    container.read(customCategoriesProvider.notifier).add('项目');
    container.read(customCategoriesProvider.notifier).add('临时');
    await tester.pumpAndSettle();

    final Finder project = find.byKey(
      const ValueKey<String>('calendar_list_group_项目'),
    );
    expect(project, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('calendar_list_tag_项目')),
      findsNothing,
      reason: '同名标签先归分组',
    );

    // ① 右键自建分组 ⇒ 出「删除分组」（红字 = 删除语义），点了**还要二次确认**。
    await tester.tap(project, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text('删除分组'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('删除分组'));
    await tester.pumpAndSettle();
    // 确认框：标题也叫「删除分组」，正文说明"只删结构、不动标签"。
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('笔记上的标签不受影响'), findsOneWidget);
    expect(
      container.read(customCategoriesProvider),
      contains('项目'),
      reason: '还没确认，先不能删',
    );

    // 取消 ⇒ 分组留着。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(container.read(customCategoriesProvider), contains('项目'));
    expect(project, findsOneWidget);

    // 再来一次并确认 ⇒ 真的删掉。
    await tester.tap(project, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除分组'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(container.read(customCategoriesProvider), isNot(contains('项目')));
    expect(project, findsNothing, reason: '删掉后从「我的分组」消失');
    expect(
      find.byKey(const ValueKey<String>('calendar_list_group_工作')),
      findsOneWidget,
      reason: '内置三项不受影响',
    );
    // 笔记上的标签没被删 ⇒ 名字落回「标签」段继续可用。
    expect(
      find.byKey(const ValueKey<String>('calendar_list_tag_项目')),
      findsOneWidget,
      reason: '删分组只删结构入口，不动笔记上的标签',
    );

    // ② 内置三项没有右键菜单（没有可删的东西）。
    await tester.tap(
      find.byKey(const ValueKey<String>('calendar_list_group_工作')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    // ③ 删掉的正是右格目标时，目标退回当天（不停在已不存在的分组上）。
    final Finder custom = find.byKey(
      const ValueKey<String>('calendar_list_group_临时'),
    );
    await tester.tap(custom);
    await tester.pumpAndSettle();
    expect(container.read(calendarListTargetProvider).tag, '临时');

    await tester.tap(custom, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除分组'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(
      container.read(calendarListTargetProvider).kind,
      CalendarListKind.day,
      reason: '目标分组被删 ⇒ 右格回当天',
    );
  });

  testWidgets('空库：左侧只有固定分组，空态只在右格结果页', (WidgetTester tester) async {
    await pumpCalendar(tester);

    expect(find.text('智能列表'), findsNothing);
    expect(find.text('我的分组'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('calendar_list_group_工作')),
      findsOneWidget,
    );
    expect(find.byType(CalendarListResults), findsOneWidget);
    expect(inResults(find.textContaining('这天没有新建内容')), findsOneWidget);
  });

  testWidgets('分组与标签分家：自由标签在标签段且按最近使用排序', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲未归组', '乙工作', '丙灵感', '丁项目'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    final Note work = all.firstWhere((Note n) => n.title == '乙工作');
    final Note idea = all.firstWhere((Note n) => n.title == '丙灵感');
    final Note project = all.firstWhere((Note n) => n.title == '丁项目');
    await container.read(notesProvider.notifier).saveTags(
      work.id,
      const <String>['工作'],
    );
    await container.read(notesProvider.notifier).saveTags(
      idea.id,
      const <String>['灵感'],
    );
    await container.read(notesProvider.notifier).saveTags(
      project.id,
      const <String>['项目'],
    );
    // 最近一次编辑把「灵感」顶到自定义分类首位，不靠创建顺序猜。
    await container.read(notesProvider.notifier).saveTitle(idea.id, '丙灵感改');
    await tester.pumpAndSettle();

    final CalendarListSummary summary = container.read(
      calendarListSummaryProvider,
    );
    expect(summary.groups.map((CalendarTagStat s) => s.tag), <String>[
      '工作',
      '生活',
      '阅读',
    ], reason: '内置三项是固定的分组');
    expect(summary.tags.map((CalendarTagStat s) => s.tag), <String>[
      '灵感',
      '项目',
    ], reason: '自由标签按最近使用 → 条数 → 名称排，且不混进分组');

    // 2026-11-29 用户定：**没有「未分类」这一行**（派生补集不是结构）。
    expect(
      find.text('未分类'),
      findsNothing,
      reason: '未分类已撤：分组段只放用户建的结构',
    );

    final Finder workRow = find.byKey(
      const ValueKey<String>('calendar_list_group_工作'),
    );
    final Finder ideaRow = find.byKey(
      const ValueKey<String>('calendar_list_tag_灵感'),
    );
    expect(workRow, findsOneWidget);
    expect(ideaRow, findsOneWidget);

    await tester.ensureVisible(workRow);
    await tester.tap(workRow);
    await tester.pumpAndSettle();
    final CalendarListTarget target = container.read(
      calendarListTargetProvider,
    );
    expect(target.kind, CalendarListKind.tag);
    expect(target.tag, '工作');
    expect(resultCards(), findsOneWidget);
    expect(inResults(find.text('乙工作')), findsOneWidget);

    await tester.ensureVisible(ideaRow);
    await tester.tap(ideaRow);
    await tester.pumpAndSettle();
    expect(
      container.read(calendarListTargetProvider).tag,
      '灵感',
      reason: '自定义分类也走同一条右格结果通道',
    );
    expect(resultCards(), findsOneWidget);
    expect(inResults(find.text('丙灵感改')), findsOneWidget);
  });

  testWidgets('标签超过 10 条才出「查看全部」，点开后全列', (WidgetTester tester) async {
    const ValueKey<String> showAllKey = ValueKey<String>(
      'calendar_list_show_all_tags',
    );
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: <String>[for (int i = 0; i < 10; i++) '甲$i'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    for (int i = 0; i < 10; i++) {
      final Note note = all.firstWhere((Note n) => n.title == '甲$i');
      await container.read(notesProvider.notifier).saveTags(note.id, <String>[
        '标签$i',
      ]);
    }
    await tester.pumpAndSettle();

    // skipOffstage:false —— 滚动区外的行也要算；这里只数「标签」段的行
    // （分组段的 key 是 calendar_list_group_*，不混进来）。
    Finder tagRows() => find.byWidgetPredicate((Widget w) {
      final Object? key = w.key;
      return w is Semantics &&
          key is ValueKey<String> &&
          key.value.startsWith('calendar_list_tag_');
    }, skipOffstage: false);

    expect(tagRows(), findsNWidgets(10));
    expect(find.byKey(showAllKey), findsNothing, reason: '10 条时不需要查看全部');

    final Note extra = await container
        .read(notesProvider.notifier)
        .createNote();
    await container.read(notesProvider.notifier).saveTitle(extra.id, '甲10');
    await container.read(notesProvider.notifier).saveTags(
      extra.id,
      const <String>['标签10'],
    );
    await tester.pumpAndSettle();
    expect(tagRows(), findsNWidgets(10), reason: '第 11 条先收起');
    expect(find.byKey(showAllKey), findsOneWidget);

    final Finder showAll = find.byKey(showAllKey);
    await tester.ensureVisible(showAll);
    await tester.pumpAndSettle();
    await tester.tap(showAll);
    await tester.pumpAndSettle();
    expect(tagRows(), findsNWidgets(11), reason: '展开后 11 条自由标签');
    expect(find.text('收起'), findsOneWidget);
  });

  testWidgets('同名标签归分组：标签段不再重复露一次', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲笔记'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    final Note note = all.first;
    // 「经营」既是笔记上的标签，又被用户建成同名分组 ⇒ 只在分组段出现。
    await container.read(notesProvider.notifier).saveTags(
      note.id,
      const <String>['经营'],
    );
    container.read(customCategoriesProvider.notifier).add('经营');
    await tester.pumpAndSettle();

    final CalendarListSummary summary = container.read(
      calendarListSummaryProvider,
    );
    expect(
      summary.groups
          .where((CalendarTagStat s) => s.tag == '经营')
          .map((CalendarTagStat s) => s.count),
      <int>[1],
      reason: '同名分组吸收该标签的篇数',
    );
    expect(
      summary.tags.map((CalendarTagStat s) => s.tag),
      isNot(contains('经营')),
      reason: '标签段不重复露同名标签',
    );
    expect(
      find.byKey(const ValueKey<String>('calendar_list_group_经营')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('calendar_list_tag_经营')),
      findsNothing,
    );
  });

  testWidgets('点卡片进编辑，面包屑回结果页', (WidgetTester tester) async {
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲笔记'],
    );

    await tester.tap(inResults(find.text('甲笔记')));
    await tester.pumpAndSettle();
    expect(container.read(selectedNoteIdProvider), isNotNull);
    expect(find.byType(CalendarListResults), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('calendar_result_breadcrumb')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('calendar_result_breadcrumb')),
    );
    await tester.pumpAndSettle();
    expect(container.read(selectedNoteIdProvider), isNull);
    expect(find.byType(CalendarListResults), findsOneWidget);
  });

  testWidgets('分组结果页右键卡片：移出分组（只读页唯一的写入口）', (WidgetTester tester) async {
    // 2026-11-29 用户定：取消归组的入口放在**分组内**。日历右格仍是只读页，
    // 只开这一条结构动作；内容（标题 / 正文）一个字不写。
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲工作'],
    );
    final Note work = container
        .read(notesProvider)
        .value!
        .firstWhere((Note n) => n.title == '甲工作');
    await container.read(notesProvider.notifier).saveTags(work.id, <String>[
      '工作',
    ]);
    await tester.pumpAndSettle();

    // 进「工作」分组。
    final Finder workRow = find.byKey(
      const ValueKey<String>('calendar_list_group_工作'),
    );
    await tester.ensureVisible(workRow);
    await tester.tap(workRow);
    await tester.pumpAndSettle();
    expect(inResults(find.text('甲工作')), findsOneWidget);

    // 右键卡片 ⇒ 一条「移出「工作」」。
    await tester.tap(
      inResults(find.text('甲工作')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('移出「工作」'), findsOneWidget);

    await tester.tap(find.text('移出「工作」'));
    await tester.pumpAndSettle();

    expect(
      container.read(notesProvider).value!.firstWhere(
        (Note n) => n.id == work.id,
      ).tags,
      isEmpty,
      reason: '移出后不再带分组名',
    );
    expect(
      inResults(find.text('甲工作')),
      findsNothing,
      reason: '这篇已不在该分组 ⇒ 结果页随之清掉',
    );
  });

  testWidgets('结果页头躲开两枚折叠钮：左列展开 / 折叠都压不到「今天」和「只读」', (
    WidgetTester tester,
  ) async {
    final ProviderContainer container = await pumpCalendar(tester);
    // AI 轨默认开着 ⇒ 那枚钮其实落在右轨上，右侧断言会变成空的。
    // 关掉它，钮才真的压到内容卡右缘（用户截图那一帧）。
    container.read(aiPanelOpenProvider.notifier).close();
    await tester.pumpAndSettle();

    // 按**控件**取（tooltip 文案随开合变：收起日历 / 展开日历）。
    Rect leftButton() => tester.getRect(find.byType(SidebarCollapseButton));
    Rect aiButton() => tester.getRect(find.byType(AiCollapseButton));

    void expectClear(String state) {
      final Rect title = tester.getRect(inResults(find.text('今天')));
      final Rect readOnly = tester.getRect(inResults(find.text('只读')));
      // 两枚钮占 y=4..32 ⇒ 页头必须从让位带（36）之后开始。
      expect(
        title.top,
        greaterThanOrEqualTo(Tokens.panelHeaderBand),
        reason: '$state：结果页标题没落在让位带下方',
      );
      expect(
        title.overlaps(leftButton()),
        isFalse,
        reason: '$state：左折叠钮压住「今天」（2026-11-30 用户实报）',
      );
      expect(
        readOnly.overlaps(aiButton()),
        isFalse,
        reason: '$state：AI 折叠钮压住「只读」',
      );
    }

    expectClear('左列展开');

    // 折叠后结果页成为**最左的页**，左钮正好落在它的标题上（截图那一帧）。
    await tester.tap(find.byTooltip('收起日历'));
    await tester.pumpAndSettle();
    expectClear('左列折叠');
  });

  testWidgets('管理模式删标签：× 取代篇数 + 二次确认 + 全库同名一起摘', (
    WidgetTester tester,
  ) async {
    // 笔记 + 画布都打同一个标签 ⇒ 删一次两边都摘掉（全库同名口径）。
    final ProviderContainer container = await pumpCalendar(
      tester,
      titles: const <String>['甲笔记'],
      canvasTitles: const <String>['乙画布'],
    );
    final List<Note> all = container.read(notesProvider).value!;
    for (final Note n in all) {
      await container
          .read(notesProvider.notifier)
          .saveTags(n.id, const <String>['共享标签', '保留标签']);
    }
    await tester.pumpAndSettle();

    // 进标签结果页（左列标签云）。
    final Finder tagRow = find.byKey(
      const ValueKey<String>('calendar_list_tag_共享标签'),
    );
    expect(tagRow, findsOneWidget);
    await tester.tap(tagRow);
    await tester.pumpAndSettle();
    expect(container.read(calendarListTargetProvider).tag, '共享标签');
    expect(inResults(find.text('甲笔记')), findsOneWidget);
    expect(inResults(find.text('乙画布')), findsOneWidget);

    // ① 标签段标题的常驻管理钮（不是三点、不靠 hover）：点进去 chip 的篇数
    //    变红色 ×，右格不再有删除钮。
    final Finder manageButton = find.byKey(
      const ValueKey<String>('calendar.manage_tags'),
    );
    expect(manageButton, findsOneWidget);
    expect(
      find.descendant(
        of: manageButton,
        matching: find.byWidgetPredicate((Widget w) => w is tabler.EditBulk),
      ),
      findsOneWidget,
      reason: '管理钮用「批量编辑」图标（复选框 + 铅笔），不是纯铅笔',
    );
    expect(inResults(find.byKey(const ValueKey<String>('calendar.delete_tag'))),
        findsNothing, reason: '右格删标签入口已撤，统一到左列管理');
    await tester.tap(manageButton);
    await tester.pumpAndSettle();
    final Finder chipX = find.descendant(
      of: tagRow,
      matching: find.byWidgetPredicate((Widget w) => w is tabler.X),
    );
    expect(chipX, findsOneWidget, reason: '管理模式下篇数变 ×');
    expect(
      find.descendant(of: tagRow, matching: find.text('2')),
      findsNothing,
      reason: '篇数在管理模式下不显示',
    );
    // × 与篇数同档（iconXs=14 框 ≈ 10.5px 视觉，对 labelSmall 约 11px 字高），
    // 且必须带 tooltip（用户实报 10 框太小 + 无提示）。
    final RenderBox chipXBox = tester.renderObject<RenderBox>(chipX);
    expect(
      chipXBox.size.width,
      closeTo(Tokens.iconXs, 0.5),
      reason: '× 不能退回 iconXxs(10)——太小看不清',
    );
    expect(
      find.ancestor(
        of: chipX,
        matching: find.byWidgetPredicate(
          (Widget w) => w is Tooltip && w.message == '删除标签',
        ),
      ),
      findsOneWidget,
      reason: '× 必须带「删除标签」tooltip',
    );

    // ② 二次确认：文案写清影响篇数；取消不删。
    await tester.tap(tagRow);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('全部 2 篇'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      container.read(notesProvider).value!.every(
        (Note n) => n.tags.contains('共享标签'),
      ),
      isTrue,
      reason: '取消 ⇒ 标签还在',
    );

    // ③ 确认 ⇒ 笔记 + 画布的同名标签一起摘，其他标签保留，目标退回当天。
    await tester.tap(tagRow);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    final List<Note> after = container.read(notesProvider).value!;
    expect(
      after.every((Note n) => !n.tags.contains('共享标签')),
      isTrue,
      reason: '全库同名一起摘（笔记页 + 画布页都不豁免）',
    );
    expect(
      after.every((Note n) => n.tags.contains('保留标签')),
      isTrue,
      reason: '其他标签不受影响',
    );
    expect(tagRow, findsNothing, reason: '标签云不再露这个标签');
    expect(
      container.read(calendarListTargetProvider).kind,
      CalendarListKind.day,
      reason: '删完目标退回当天',
    );

    // ④「保留标签」还在 ⇒ 管理模式保留；再删掉它 ⇒ 标签清空自动退出管理态。
    expect(
      find.byKey(const ValueKey<String>('calendar.manage_tags')),
      findsOneWidget,
    );
    final Finder keepTag = find.byKey(
      const ValueKey<String>('calendar_list_tag_保留标签'),
    );
    expect(
      find.descendant(
        of: keepTag,
        matching: find.byWidgetPredicate((Widget w) => w is tabler.X),
      ),
      findsOneWidget,
      reason: '另一枚标签仍在管理态',
    );
    await tester.tap(keepTag);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((Widget w) {
        final Object? key = w.key;
        return key is ValueKey<String> &&
            key.value == 'calendar.manage_tags';
      }),
      findsNothing,
      reason: '标签清空 ⇒ 标签段整段消失，管理模式自然退出',
    );
  });
}
