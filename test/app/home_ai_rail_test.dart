import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sinan/src/app/ask_panel.dart';
import 'package:sinan/src/app/home_screen.dart';
import 'package:sinan/src/app/providers.dart';
import 'package:sinan/src/app/settings_panel.dart' show appNavigatorKey;
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/data/settings_store.dart';
import 'package:sinan/src/theme/app_icon_button.dart';
import 'package:sinan/src/theme/app_theme.dart';
import 'package:sinan/src/theme/tokens.dart';
// 只取 Database / sqlite3：sqlite3 还导出一个 `Row`，与 Flutter 的 Row 撞名。
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

/// **AI 问答轨 · 外壳集成**（2026-09-28；2026-10-09 修订：opencode 风外壳；
/// 2026-10-16 再修订：开关从工作区右角搬回**顶条 `trailing`**（设置右、最小化左）——
/// 它仍是 AI 轨唯一开合入口，开合走 [aiPanelOpenProvider] 单布尔）。
///
/// 组件自身的语义在 [ask_rail_test.dart] 里钉；这里钉 [HomeScreen] 外壳对
/// `aiPanelOpenProvider` 的**呈现选择**（`docs/ui_rewrite_plan.md` §2.4：
/// 断点重排，不是等比缩小）：
/// - 宽窗（≥ [Tokens.askRailBreakpoint]）：第二张浮面卡常驻，关闭时槽收宽 0
///   （裁切掉、点不着；打开 = 340 卡 + 4 左缝）；
/// - 窄窗（< 1000，2026-11-14 用户定）：入口置灰 + 开关立刻复位，**不再有
///   居中浮层**（浮层挡正文、点引用角标还得先关自己）；
/// - 开着轨把窗口拖过断点：右栏收起、开关复位，不留浮层。
void main() {
  /// `WindowStrip` / 窗控按钮在 initState 里问 window_manager（isFocused /
  /// isMaximized）。测试环境没有插件，补一个返回假值的通道 mock，其余调用
  /// 一律回 null（本测试不触发最小化 / 最大化等动作）。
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

  /// 全量内存库覆写：HomeScreen 主页分支会读 notes / settings 等真实 provider。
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

  /// 改测试视口的逻辑尺寸（dpr 锁定 1 ⇒ physical 即 logical），用完还原。
  void setSurfaceSize(WidgetTester tester, double width, double height) {
    final TestFlutterView view = tester.view;
    final Size oldSize = view.physicalSize;
    final double oldDpr = view.devicePixelRatio;
    view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, height);
    addTearDown(() {
      view
        ..physicalSize = oldSize
        ..devicePixelRatio = oldDpr;
    });
  }

  /// AI 开关的**位置闸门**（2026-11-24 用户定）：从顶条 `trailing` 搬到
  /// **内容卡右上角**——与左侧列表折叠钮同一套几何（固定槽、开合不移动），
  /// 顶条右簇因此清空。开合仍走 [aiPanelOpenProvider] 单布尔。
  testWidgets('宽窗：AI 折叠钮在内容卡右上角，与左侧折叠钮对称', (WidgetTester tester) async {
    setSurfaceSize(tester, 1200, 900);
    mockWindowManager(tester);
    final ProviderContainer container = buildContainer();
    await tester.pumpWidget(app(container));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 默认展开 ⇒ tooltip 是「收起」。
    final Finder ai = find.byTooltip('收起 AI 面板');
    expect(ai, findsOneWidget, reason: '工作区必须有可见的 AI 折叠钮');

    final Rect aiRect = tester.getRect(ai);
    expect(aiRect.top, greaterThanOrEqualTo(32), reason: '已从顶条搬进工作区');

    // 右边距 = collapseButtonInset（与左侧折叠钮同一档）。
    final double screenW =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(
      screenW - aiRect.right,
      closeTo(Tokens.collapseButtonInset, 1),
      reason: '与左侧折叠钮同边距',
    );

    // 与左侧折叠钮**同规格**：同一热区尺寸、同一条水平线（顶条 32 + 上内缩 4）。
    // 灵感页不渲染左侧折叠钮（无列表列），故按 token 断言而不是比控件。
    expect(aiRect.size, const Size.square(Tokens.headerActionSize));
    expect(
      aiRect.top,
      closeTo(32 + Tokens.spaceXs, 1),
      reason: '与左侧折叠钮同一条水平线（顶条高度 + 上内缩）',
    );

    // 2026-11-17 用户定：宽窗启动**默认展开**（灵感页与问笔记同屏对照是常态；
    // 窄窗仍由外壳立刻复位，见下面那条窄窗测试）。
    expect(container.read(aiPanelOpenProvider), isTrue);
  });

  testWidgets('宽窗：AI 折叠钮开合右轨；关闭收 0 宽、钮位置不动', (
    WidgetTester tester,
  ) async {
    setSurfaceSize(tester, 1200, 900);
    mockWindowManager(tester);
    final ProviderContainer container = buildContainer();
    await tester.pumpWidget(app(container));
    await tester.pumpAndSettle();

    // 轨始终在树里（保活问答体），由 [AnimatedContainer] 的宽度开合。
    expect(find.byType(AskRail), findsOneWidget);
    final Finder slot = find
        .ancestor(
          of: find.byType(AskRail),
          matching: find.byType(AnimatedContainer),
        )
        .first;
    // 2026-11-17 用户定：宽窗启动**默认展开**。
    expect(container.read(aiPanelOpenProvider), isTrue);
    expect(
      tester.getSize(slot).width,
      Tokens.askRailWidth + Tokens.appPanelInset,
      reason: '默认展开 ⇒ 340 卡 + 4 左缝',
    );

    // 折叠钮**位置固定**（2026-11-24 用户定：与左侧折叠钮同口径）——
    // 开合前后矩形必须逐位相同。
    final Finder ai = find.byTooltip('收起 AI 面板');
    final Rect before = tester.getRect(ai);

    // 先收起（默认是开的）——下面走一遍完整的「关 → 开 → 关」。
    await tester.tap(ai);
    await tester.pumpAndSettle(); // 200ms 宽度动画走完
    expect(container.read(aiPanelOpenProvider), isFalse);
    expect(tester.getSize(slot).width, 0, reason: '关闭收 0 宽（内容被裁掉、点不着）');
    expect(
      tester.getRect(find.byTooltip('展开 AI 面板')),
      before,
      reason: '收起后钮不移动（原地变成「展开」）',
    );

    await tester.tap(find.byTooltip('展开 AI 面板'));
    await tester.pumpAndSettle(); // 200ms 宽度动画走完

    expect(container.read(aiPanelOpenProvider), isTrue);
    expect(
      tester.getSize(slot).width,
      Tokens.askRailWidth + Tokens.appPanelInset,
      reason: '打开 ⇒ 340 卡 + 4 左缝（seam = Tokens.appPanelInset，两张浮面卡之间的缝，露窗口底）',
    );
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byType(AskRail),
              matching: find.byType(TextField),
            ),
          )
          .focusNode
          ?.hasFocus,
      isTrue,
      reason: '开轨即聚焦提问框',
    );

    // 再点一次 ⇒ 收起（同一个按钮管开也管关）。
    await tester.tap(find.byTooltip('收起 AI 面板'));
    await tester.pumpAndSettle();
    expect(container.read(aiPanelOpenProvider), isFalse);
    expect(tester.getSize(slot).width, 0);
  });

  testWidgets('窄窗：问笔记入口置灰、开关复位、不弹浮层', (WidgetTester tester) async {
    // 2026-11-14 用户定：撤掉居中浮层（挡正文、点引用得先关自己）。窄窗以
    // 阅读为主，直接禁用入口；右栏只在 ≥ [Tokens.askRailBreakpoint] 出现。
    setSurfaceSize(tester, 900, 700); // < Tokens.askRailBreakpoint
    mockWindowManager(tester);
    final ProviderContainer container = buildContainer();
    await tester.pumpWidget(app(container));
    await tester.pumpAndSettle();

    // 入口置灰：tooltip 说实话，AppIconButton.onPressed 为 null。
    final Finder ai = find.byTooltip('展开 AI 面板（窗口宽度需 ≥ 1000）');
    expect(ai, findsOneWidget, reason: '窄窗应给出可解释的禁用提示');
    expect(
      tester
          .widget<AppIconButton>(
            find.ancestor(of: ai, matching: find.byType(AppIconButton)).first,
          )
          .onPressed,
      isNull,
      reason: '窄窗禁用 AI 面板',
    );
    // 主题色也必须跟着**降档**：调用点直接给图标钉色会绕过 disabledInk，
    // 窄窗下它就会是全强度的蓝（"禁用但最显眼"）。
    final Color primary = Theme.of(
      tester.element(find.byType(AppIconButton).first),
    ).colorScheme.primary;
    expect(
      tester
          .widget<IconTheme>(
            find.descendant(of: ai, matching: find.byType(IconTheme)).first,
          )
          .data
          .color,
      AppTheme.disabledInk(primary),
      reason: '禁用态应降一档，而不是保持全强度主题色',
    );

    // 命令层仍只翻布尔（不判宽度）⇒ 外壳负责立刻复位，避免拖宽后突然弹出。
    container.read(aiPanelOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(container.read(aiPanelOpenProvider), isFalse, reason: '误开的开关必须立刻复位');

    // 不再有任何居中浮层；右栏槽保持收起。
    expect(find.byKey(const Key('askRailFloatSurface')), findsNothing);
    final Finder slot = find
        .ancestor(
          of: find.byType(AskRail),
          matching: find.byType(AnimatedContainer),
        )
        .first;
    expect(tester.getSize(slot).width, 0, reason: '窄窗右栏槽保持收起');
  });

  testWidgets('宽窗开着轨拖窄 ⇒ 右栏收起、开关复位、不留浮层', (WidgetTester tester) async {
    setSurfaceSize(tester, 1200, 900);
    mockWindowManager(tester);
    final ProviderContainer container = buildContainer();
    await tester.pumpWidget(app(container));
    await tester.pumpAndSettle();

    container.read(aiPanelOpenProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askRailFloatSurface')), findsNothing);
    final Finder slot = find
        .ancestor(
          of: find.byType(AskRail),
          matching: find.byType(AnimatedContainer),
        )
        .first;
    expect(tester.getSize(slot).width, greaterThan(0), reason: '宽窗右栏已展开');

    // 模拟用户把窗口拖窄到断点以下。
    setSurfaceSize(tester, 900, 700);
    await tester.pump(); // post-frame 复位开关
    await tester.pumpAndSettle();

    expect(
      container.read(aiPanelOpenProvider),
      isFalse,
      reason: '跨断点要复位，否则拖回宽窗会突然弹出右栏',
    );
    expect(
      find.byKey(const Key('askRailFloatSurface')),
      findsNothing,
      reason: '不再降级浮层',
    );
    expect(tester.getSize(slot).width, 0, reason: '右栏收起');
  });

  testWidgets('AI 入口的身份：主题色 + 20 档（不是次级墨色 / 18 档）', (
    WidgetTester tester,
  ) async {
    setSurfaceSize(tester, 1400, 900);
    mockWindowManager(tester);
    final ProviderContainer container = buildContainer();
    await tester.pumpWidget(app(container));
    await tester.pumpAndSettle();

    final Finder btn = find
        .ancestor(
          of: find.byTooltip('收起 AI 面板'),
          matching: find.byType(AppIconButton),
        )
        .first;
    final AppIconButton widget = tester.widget<AppIconButton>(btn);
    // 18 档下气泡墨迹只有 13.5×10.5（左邻 panel-left ≈15.4 见方）⇒ 小一圈，
    // 这是"看着轻"的真正原因；20 档实得 15×11.7 才齐平。
    expect(widget.iconSize, Tokens.iconMdSm);
    expect(
      widget.accent,
      isNotNull,
      reason: 'AI 是这一排唯一的"入口"，要自证身份；落回 onSurfaceVariant 就没这层意思了',
    );

    final ColorScheme scheme = Theme.of(tester.element(btn)).colorScheme;
    expect(widget.accent, scheme.primary, reason: '身份色 = 主题色（用户 2026-11-30 定）');

    // 真正下发到 tabler 图标的那层 IconTheme（经 AppIconTheme 桥取色 / 取尺寸）。
    final IconTheme it = tester.widget<IconTheme>(
      find.descendant(of: btn, matching: find.byType(IconTheme)).first,
    );
    expect(it.data.color, scheme.primary);
    expect(it.data.size, Tokens.iconMdSm);
  });
}
