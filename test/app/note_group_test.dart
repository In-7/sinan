import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/app/home_screen.dart';
import 'package:sinan/src/app/providers.dart';
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/data/settings_store.dart';
import 'package:sinan/src/domain/note.dart';
import 'package:sinan/src/theme/app_theme.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

/// 归组（2026-11-29 用户定）：**笔记 / 画布列表行右键 →「分组 ▸」→ 点一个组名**。
///
/// 钉五条：
/// ① 右键菜单里有「分组」，**hover 即展开**子菜单（不用先点一下）；
/// ② 点一个组名 = 归入该组（单选：换组时自动摘掉旧组名）；
/// ③ **再点当前组 = 取消**（摘掉组名）；
/// ④ 普通标签（非分组名）原样保留——分组是结构，标签是正交元数据；
/// ⑤ 子菜单末尾「+ 新建分组…」：就地建组并归入。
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

  /// 搭台：宽面（列表常开）+ 内存库 + 若干篇笔记，视图停在「全部」。
  Future<ProviderContainer> pumpList(
    WidgetTester tester,
    List<String> titles,
  ) async {
    final TestFlutterView view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(1200, 900);
    addTearDown(() {
      view.devicePixelRatio = 3;
      view.physicalSize = const Size(2400, 1800);
    });
    mockWindowManager(tester);

    final Database db = sqlite3.openInMemory();
    AppDatabase.migrateForTesting(db);
    db.execute('PRAGMA foreign_keys = ON;');
    final NoteStore store = NoteStore(db);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        noteStoreProvider.overrideWithValue(store),
        settingsStoreProvider.overrideWithValue(SettingsStore(db)),
        appDataDirProvider.overrideWithValue(r'C:\test\sinan'),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(db.close);

    for (final String t in titles) {
      store.create(title: t);
    }
    container.read(navHistoryProvider.notifier).selectHome(HomeView.all);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.light(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Note noteOf(ProviderContainer c, String title) => c
      .read(notesProvider)
      .value!
      .firstWhere((Note n) => n.title == title);

  Finder rowOf(String id) => find.byKey(ValueKey<String>('note-row-$id'));

  /// 右键某行 → 菜单弹出。
  Future<void> openRowMenu(WidgetTester tester, String id) async {
    await tester.tap(rowOf(id), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
  }

  /// 建一枚鼠标指针（**每个测试只建一次**：`addPointer` 对同一 id 调两次会
  /// 撞 `MouseTracker` 的 added/removed 配对断言）。
  Future<TestGesture> newMouse(WidgetTester tester) async {
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    return mouse;
  }

  /// 鼠标移到「分组」上（hover 展开子菜单）。
  Future<void> hoverGroupItem(WidgetTester tester, TestGesture mouse) async {
    final Finder item = find.text('分组');
    expect(item, findsOneWidget, reason: '条目菜单里有「分组」');
    await mouse.moveTo(tester.getRect(item).center);
    await tester.pumpAndSettle();
  }

  testWidgets('右键 →「分组」hover 展开 → 点组名归组；换组与取消', (tester) async {
    final ProviderContainer c = await pumpList(tester, <String>['甲']);
    final Note note = noteOf(c, '甲');
    final TestGesture mouse = await newMouse(tester);

    // ① 菜单里有「分组」，但**没 hover 时子菜单不展开**（分组名还没进树）。
    await openRowMenu(tester, note.id);
    expect(find.text('分组'), findsOneWidget);
    expect(find.text('工作'), findsNothing, reason: '子菜单还没展开');

    // ② hover ⇒ 展开，三枚内置分组都在。
    await hoverGroupItem(tester, mouse);
    expect(find.text('工作'), findsOneWidget, reason: 'hover 即展开子菜单');
    expect(find.text('生活'), findsOneWidget);
    expect(find.text('阅读'), findsOneWidget);

    await tester.tap(find.text('工作'));
    await tester.pumpAndSettle();
    expect(noteOf(c, '甲').tags, <String>['工作'], reason: '点组名即归入');

    // ③ 换成「生活」：单选 ⇒ 旧组名「工作」被摘掉。
    await openRowMenu(tester, note.id);
    await hoverGroupItem(tester, mouse);
    await tester.tap(find.text('生活'));
    await tester.pumpAndSettle();
    expect(
      noteOf(c, '甲').tags,
      <String>['生活'],
      reason: '单选：换组时旧的组名被摘掉',
    );

    // ④ 再点当前组 = 取消（摘掉组名）。
    await openRowMenu(tester, note.id);
    await hoverGroupItem(tester, mouse);
    await tester.tap(find.text('生活'));
    await tester.pumpAndSettle();
    expect(noteOf(c, '甲').tags, isEmpty, reason: '再点当前组即移出分组');
  });

  testWidgets('归组不动普通标签，也不改 revised_at', (tester) async {
    final ProviderContainer c = await pumpList(tester, <String>['乙']);
    final Note before = noteOf(c, '乙');
    final TestGesture mouse = await newMouse(tester);
    await c.read(notesProvider.notifier).saveTags(before.id, <String>['灵感']);
    await tester.pumpAndSettle();
    final DateTime revised = noteOf(c, '乙').revisedAt;

    await openRowMenu(tester, before.id);
    await hoverGroupItem(tester, mouse);
    await tester.tap(find.text('工作'));
    await tester.pumpAndSettle();

    final Note after = noteOf(c, '乙');
    expect(
      after.tags,
      <String>['灵感', '工作'],
      reason: '普通标签保留、分组名追加（分组与标签正交）',
    );
    expect(after.revisedAt, revised, reason: '归组是整理元数据，不算编辑');
  });

  testWidgets('子菜单「+ 新建分组…」：建组并归入', (tester) async {
    final ProviderContainer c = await pumpList(tester, <String>['丙']);
    final Note note = noteOf(c, '丙');
    final TestGesture mouse = await newMouse(tester);

    await openRowMenu(tester, note.id);
    await hoverGroupItem(tester, mouse);
    await tester.tap(find.text('新建分组…'));
    await tester.pumpAndSettle();

    // 弹窗里的输入框（页面上还有别的输入控件 ⇒ 限定在 AlertDialog 内找）。
    final Finder field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '我的项目');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '新建'));
    await tester.pumpAndSettle();

    expect(noteOf(c, '丙').tags, <String>['我的项目'], reason: '新建即归入');
    expect(
      c.read(customCategoriesProvider),
      contains('我的项目'),
      reason: '新建的分组进了名单（空组也不会丢）',
    );
  });

  testWidgets('画布行同样能归组（NoteListRow 一份代码覆盖两种形态）', (tester) async {
    final TestFlutterView view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(1200, 900);
    addTearDown(() {
      view.devicePixelRatio = 3;
      view.physicalSize = const Size(2400, 1800);
    });
    mockWindowManager(tester);

    final Database db = sqlite3.openInMemory();
    AppDatabase.migrateForTesting(db);
    db.execute('PRAGMA foreign_keys = ON;');
    final NoteStore store = NoteStore(db);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        noteStoreProvider.overrideWithValue(store),
        settingsStoreProvider.overrideWithValue(SettingsStore(db)),
        appDataDirProvider.overrideWithValue(r'C:\test\sinan'),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(db.close);

    final Note canvas = store.create(kind: NoteKind.canvas, title: '画布甲');
    container.read(navHistoryProvider.notifier).selectHome(HomeView.canvas);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.light(), home: const HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final TestGesture mouse = await newMouse(tester);
    await openRowMenu(tester, canvas.id);
    await hoverGroupItem(tester, mouse);
    await tester.tap(find.text('阅读'));
    await tester.pumpAndSettle();

    expect(
      container.read(notesProvider).value!.firstWhere((Note n) => n.id == canvas.id).tags,
      <String>['阅读'],
      reason: '画布与笔记共用同一条归组通道',
    );
  });
}
