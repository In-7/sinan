import 'dart:async';
import 'dart:ui' as ui;

import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import 'package:flutter/gestures.dart' show kBackMouseButton, kForwardMouseButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../canvas/canvas_switch.dart';
import 'app_menu.dart';
import '../command/commands.dart';
import '../domain/note.dart';
import 'app_icon_rail.dart';
import 'home_hub.dart';
import 'note_list_column.dart';
import '../editor/core/editor_switch.dart';
import '../notes/note_list_view.dart';
import 'ask_panel.dart';
import 'providers.dart';
import 'stream_view.dart';
import '../theme/app_custom_icons.dart';
import '../theme/app_icon_button.dart';
import '../theme/app_theme.dart';
import '../theme/noise_texture.dart';
import '../theme/tokens.dart';
import '../window/app_title_bar.dart';
import '../window/window_service.dart';

import '../domain/settings.dart';

/// 应用主外壳：桌面端自绘 chrome + 内嵌浮面，移动端标准单栏。
///
/// 桌面端（[WindowService.isSupported]）：
/// - 桌面外壳（2026-10-09 用户定，opencode 风"内嵌浮面"）：由
///   [Tokens.titleBarHeightMain] 定高（当前 **32**）的全宽 [WindowStrip]，仅含
///   拖拽带（可选应用名）+ 右端 `trailing` 问笔记钮（紧贴最小化左、与窗控成组）+
///   窗控按钮，**标题栏内不含导航**；导航（四枚目的地图标：灵感 / 笔记 / 画布 /
///   日历）落在最左 60 图标轨 [AppIconRail]（常驻脊梁、平铺窗口底），轨底另有
///   回收站与设置。**问笔记（AI）是标题栏 `trailing` 钮**——2026-10-16 从工作区
///   右角搬来；AI 轨由这枚钮开合（单一开合入口，其余入口走同一条
///   [aiPanelOpenProvider]）；无分割线。
/// - 条下 4px 环缝内是一张（AI 打开时两张并排）圆角 8 的浮面卡，
///   `AppTheme.panelFill` 实色、**无投影**（主页 / 编辑器同色，点进笔记不"变色"）：
///   立体感来自环缝露出的窗口底 vs 面板的明度差；描边按明暗分治——
///   **暗色零边框**（Linear 暗色语言），**亮色 1px 发丝边**（亮面与底只差
///   ~4 L\*，无边糊成一片；见 [_FloatingPanel]，2026-10-14 定）。
/// - 更早的轨迹：50 宽最左图标轨（同日下午撤入顶条）、导航板 [HubNav]
///   （2026-09-30）。
///
/// 移动端：标准 [AppBar] + 列表 / 编辑器二选一（由 [selectedNoteIdProvider]
/// 决定）。

/// 鼠标侧键 → 导航命令 id（2026-11-24）。**纯函数**，可单测。
///
/// Windows 的 XButton1 / XButton2（浏览器"后退/前进"键）在 Flutter 里表现为
/// [kBackMouseButton] / [kForwardMouseButton] 位。浏览器、Finder、VS Code 都
/// 把这个入口当作历史导航的标配；它不占任何 UI，是重度用户最顺手的路径。
///
/// 返回 `null` ⇒ 不是侧键，调用方不做任何事（**不要** return 一个空串，
/// 命令层收到未知 id 会记一条"未知命令"日志）。
String? navCommandForMouseButtons(int buttons) {
  if (buttons & kBackMouseButton != 0) return 'nav.back';
  if (buttons & kForwardMouseButton != 0) return 'nav.forward';
  return null;
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? selectedId = ref.watch(selectedNoteIdProvider);
    // 右格分发既看「有没有打开笔记」，也看当前是不是日历视图：
    // 日历未选中时不是空态，而是当前保存查询的卡片结果页（2026-11-28 用户定）。
    final HomeView view = ref.watch(
      navHistoryProvider.select((NavHistoryState s) => s.view),
    );

    // ★ §5.6 阶段 2：**未选中 = 主页**（窗口底 + 卡片入口分区）；选中 = 笔记 /
    // 画布页。同一个 `selectedNoteIdProvider` 驱动，不新增页面栈——切换，不是叠加。
    //
    // 2026-09-25 统一桌面布局：右栏随 `selectedId` 在主页 / 编辑器之间切换——
    // **不进新路由**（旧的 [NoteListView] 侧栏已删）。导航（四枚目的地图标 + 新建
    // 胶囊）2026-10-12 起落左侧导航（今为 [AppIconRail] 60 图标轨），标题栏只留
    // 拖拽带 + 问笔记 + 窗控（设置 2026-11-01 也搬进图标轨底部）；更早的 50 宽
    // `_AppIconRail`（2026-10-09 上午）、导航板
    // [HubNav]（2026-09-30）均已是历史。
    // 具体分支见下方 `WindowService.isSupported`。

    final Widget listPane = NoteListView(
      selectedId: selectedId,
      // 不带 focus：从列表点开一篇时若把焦点抢进编辑器，键盘上下选笔记就断了。
      onPick: (id) => ref.read(locateProvider.notifier).locate(noteId: id),
    );

    // 切换笔记/页面时淡入淡出，避免内容瞬跳。
    // M3 动效规范：过渡使用 emphasized easing（先快后缓收尾）。
    Widget withFade(Widget child) => AnimatedSwitcher(
      duration: Tokens.durationNormal,
      switchInCurve: Curves.easeInOutCubicEmphasized,
      switchOutCurve: Curves.easeInOutCubicEmphasized.flipped,
      child: child,
    );

    // 主区内容：空态 ↔ 笔记视图。笔记视图**按形态二选一**——画布笔记 →
    // 画布，其余（spark/note）→ 块编辑器。两者共用同一个内容面板，即
    // "在同一个页面里切换"：点列表里的文档笔记出编辑器，点画布笔记出画布。
    //
    // key 随笔记 id 变化强制重建视图 State，否则会残留上一篇的内容、防抖把
    // 旧内容写进新笔记 id 数据串台；外层 KeyedSubtree key 恒定——笔记↔笔记
    // 切换不触发淡入淡出。
    //
    // ⚠️ 取不到笔记（列表尚未装载 / 极短竞争窗口）时按"文档"处理，
    // 保持既有行为，不会闪空态。
    final bool isCanvas =
        _noteById(ref.watch(notesProvider).value, selectedId)?.kind ==
        NoteKind.canvas;
    Widget detailPane() => withFade(
      selectedId == null
          ? view == HomeView.calendar
              ? const CalendarListResults(
                  key: ValueKey<String>('calendar-list-results'),
                )
              : const _EmptyDetail(key: ValueKey<String>('empty'))
          : KeyedSubtree(
              key: const ValueKey<String>('editor-pane'),
              child: isCanvas
                  ? buildNoteCanvasView(
                      key: ValueKey<String>(selectedId),
                      noteId: selectedId,
                    )
                  : buildNoteEditorView(
                      key: ValueKey<String>(selectedId),
                      noteId: selectedId,
                    ),
            ),
    );

    if (WindowService.isSupported) {
      // 桌面统一布局（2026-09-25）：随 `selectedId` 切换主页（[CalendarPage]）/
      // 笔记·画布编辑器，不进新路由。
      //
      // 2026-10-09 用户定（opencode 风"内嵌浮面"，替代当日早上的 50 图标轨）：
      // 顶条由 [Tokens.titleBarHeightMain] 定高（当前 **32**）全宽——仅拖拽带 +
      // 右端 `trailing` 问笔记钮（紧贴最小化左、与窗控成组）+ 窗控按钮，**不含导航**
      // （四枚目的地图标 2026-10-12 起移入左侧导航，今在最左 [AppIconRail]）；
      // 问笔记（AI）是顶条 `trailing` 钮（2026-10-16 从工作区右角搬来）；
      // 设置 2026-11-01 也从顶条搬去图标轨底部（与回收站同组）。
      // 条下不再画 1px 分隔线：内容是 8px 环缝内的圆角浮面卡。分层三件套 =
      // 窗口底 vs panelFill 的明度差 + 卡缘 1px panelEdge 光边 + 4px 暗缝
      //（无投影；2026-10-09 量 opencode 像素定，量值与理由见 surface_ladder）。
      //
      // 2026-09-28 加 **AI 问答轨**（[AskRail]）：宽窗常驻右缘，呈现为第二张
      // 浮面卡。2026-11-14 用户定：窄窗（< [Tokens.askRailBreakpoint]）**禁用**
      // 入口、不再降级成居中浮层（浮层会挡住正文且点引用得先关自己）。
      // 状态只有 [aiPanelOpenProvider] 一个布尔，右栏只在这个布尔为 true
      // 且宽度够时出现。
      //
      // 窗口底**不在这里铺**，而且现在也**不是** `MaterialApp.builder` 铺的
      // ——`WindowBase` 早在 2026-09-23 就删掉了那层自绘底（省掉每帧全屏 fill）。
      // 窗口底现在由**平台层**负责，两种互斥的走法（见 `WindowService`
      // `applyWindowBackground`）：
      //   · 开成 Mica ⇒ 平台窗口透明，DWM 在最底下画材质，这里透出的是**材质**；
      //   · 没开成（Win10 等）⇒ 平台铺不透明 `AppTheme.windowBackground`。
      // 两种都是"底下有底"，所以这里一律保持透明。

      final bool aiWanted = ref.watch(aiPanelOpenProvider);
      final bool railFits =
          MediaQuery.sizeOf(context).width >= Tokens.askRailBreakpoint;
      final bool aiInline = aiWanted && railFits;
      // 列表列折叠态：标题栏最左折叠钮（Ctrl+B）手动折 + 窄窗自动折，合一显隐。
      // 窄窗（< [Tokens.noteListBreakpoint]）强制收起列表、把宽度让给编辑器；切笔记走
      // Ctrl+K 搜索面板（列表收起时也能跳）。
      final bool narrow =
          MediaQuery.sizeOf(context).width < Tokens.noteListBreakpoint;
      final bool listCollapsed = narrow || ref.watch(listCollapsedProvider);

      // 窄窗**禁用** AI（2026-11-14 用户定）：居中浮层已撤，右栏只在宽度够时
      // 出现。这里只把误开的开关复位——否则在窄窗按过 Ctrl+J、再把窗口拖宽时，
      // 残留的 true 会让右栏突然弹出。
      // 放在 post-frame 里、且进入时再读一次当前值：一道机制同时覆盖
      // ① 窄窗里按 Ctrl+J（命令层只翻布尔，不判宽度）；② 开着轨把窗口拖过断点。
      if (aiWanted && !railFits) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!ref.read(aiPanelOpenProvider)) return;
          ref.read(aiPanelOpenProvider.notifier).close();
        });
      }

      // 主从布局（2026-10-16 Option 2 进卡）：60 轨常驻（唯一平铺窗口底的脊梁，不折叠）；
      // 轨右边一张浮面卡，卡内两格 = [列表列 ┃ 详情]。列表列可折叠（标题栏最左折叠钮 /
      // Ctrl+B，走 [listCollapsedProvider]）——折叠时右格占满卡。**2026-11-14 起
      // 日历不再例外**：同一骨架，左列换 [CalendarListColumn]（月份网格 +
      // 列表导航），右格在未选中时显示 [CalendarListResults] 卡片结果页、
      // 选中后显示详情；折叠 / 发丝 / 焦点语义全部复用。
      // 详情实例只取一次（避免 rebuild）；折叠是**瞬时**的
      //（2026-10-28 方案②，无宽度补间）⇒ 编辑器只 relayout 一次，不会每帧重排全文。
      final Brightness brightness = Theme.of(context).brightness;
      // 历史钮：**内容卡左缘 + 12px 呼吸**（2026-10-21 用户定：所有视图同一位置，
      // 不再随"列表列折叠钮在不在条内"而左右跳）。2026-10-19 起从固定锚点回到左缘
      // 但留呼吸；列表列折叠钮已于同日搬进内容卡左上角（见下方 Stack 顶层）。
      const double historyInset = Tokens.railWidth + Tokens.spaceMd;
      // 日历详情上方留一枚回到结果页的面包屑；其余视图右格仍是「空态 / 详情」。
      final Widget detail =
          view == HomeView.calendar && selectedId != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _CalendarResultBreadcrumb(
                      title: ref.watch(calendarListTitleProvider),
                      onBack: () =>
                          ref.read(locateProvider.notifier).goHome(),
                    ),
                    Expanded(child: detailPane()),
                  ],
                )
              : detailPane();
      final Widget cardChild = switch (view) {
        // **灵感**：一页纸流，**不走主从布局**。
        // 灵感没有"详情页"——右侧没有可展示的东西，240 列表列在这里只会与
        // 灵感自己的时间流打架（2026-10-17 用户实报"打开没有任何变化"：
        // 灵感页当年挂在日历页（原名 HomeHub）的 timeline 分支里，而新外壳
        // 早已改走 NoteListColumn ⇒ 那份实现成了孤儿。现在由外壳直接挂载）。
        HomeView.timeline => const StreamView(),
        // 日历（2026-11-14 用户定）：与笔记 / 画布**同一骨架**——左 240 列放
        // 月份网格（同样可折叠），右内容放选中日新建的笔记 / 画布。布局一致、
        // 内容不同；日历页不要筛选与搜索。选中某篇后右格仍出详情。
        // 全部 / 笔记 / 画布 / 收藏：主从（240 列表列 + 详情）。笔记 / 画布
        // 2026-10-21 用户定升为视图，布局与「全部」同，只是池子按类型收
        //（见 [homeItemsProvider]）。
        HomeView.calendar ||
        HomeView.all ||
        HomeView.notes ||
        HomeView.canvas ||
        HomeView.favorites => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 列表列：**瞬时**宽度切换（2026-10-28 用户定，方案②）。
            // 此前是 250ms 宽度补间 ⇒ 编辑器宽度约束每帧变化 ⇒ 全文重新折行，
            // 长笔记掉帧。桌面惯例（VS Code / Finder 侧栏）本就是瞬时开合：
            // 只付一次 layout；且列表本体由 OverflowBox 钉死 240 宽 ⇒ 展开时
            // 不必重排，只是裁剪区变化。收起按**布尔**移出焦点 / 读屏。**第 2 段**。
            FocusTraversalOrder(
              order: const NumericFocusOrder(20),
              child: ExcludeFocus(
                excluding: listCollapsed,
                child: ExcludeSemantics(
                  excluding: listCollapsed,
                  child: ClipRect(
                    child: SizedBox(
                      width: listCollapsed ? 0 : Tokens.noteListWidth,
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth: Tokens.noteListWidth,
                        maxWidth: Tokens.noteListWidth,
                        // 列槽按视图换内容：日历放月份网格，其余放笔记行。
                        // 宽度 / 折叠 / 裁剪 / 焦点语义全部复用同一套几何。
                        child: view == HomeView.calendar
                            ? const CalendarListColumn()
                            // key 按空间（2026-11-20）：切笔记 ↔ 画布时重建 State，
                            // 让 controller / focus 这些 UI 瞬态跟着当前空间走；
                            // 搜索词本身存在 listSearchProvider，切回来还在。
                            : NoteListColumn(key: ValueKey(view.space)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 列表↔详情发丝：折叠时不占宽（不再做逐帧 alpha 淡出）。
            // 2026-11-16 用 [Bauhaus.dividerSoft]——侧栏分区线比全局发丝淡一档。
            if (!listCollapsed)
              Container(width: 1, color: Bauhaus.dividerSoft(brightness)),
            // 详情（编辑器 / 画布 / 空态）：**第 3 段**。编辑器内部的块、
            // 工具条等未编号节点由 secondary 策略按几何排，语义仍是"详情之内"。
            Expanded(
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(30),
                // 日历：未选中 = 当前列表的卡片结果页，选中 = 编辑器 / 画布。
                // 其余视图仍是「空态 / 详情」二选一，与笔记、画布页一致。
                child: detail,
              ),
            ),
          ],
        ),
      };

      return Listener(
        // **鼠标侧键** → 上一步 / 下一步（2026-11-24）：浏览器 / Finder / VS Code
        // 同款，重度用户的肌肉记忆，且零 UI 占用。走**命令层**——与 Alt+←/→、
        // 标题栏两枚钮完全同一条路（命令是权威面）。
        onPointerDown: (PointerDownEvent event) {
          final String? id = navCommandForMouseButtons(event.buttons);
          if (id != null) unawaited(runCommandById(ref, id));
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 标题栏不放导航（2026-10-12 用户定：四枚目的地 + 新建胶囊在最左
              // [AppIconRail] 图标轨）；**上一步 / 下一步 在条内左簇**
              // （`leading`，内容卡左缘 + 12px 呼吸；2026-10-19 定）。
              // 问笔记（AI）是条内 `trailing` 钮（紧贴最小化左，2026-10-16 搬入）；
              // 条内只剩：拖拽区 + 最右 `trailing`（问笔记，紧贴最小化左，与窗控成组）
              // + 窗控按钮。
              // 拖拽带正中不放搜索入口（Ctrl+K 统一口径）。
              WindowStrip(
                // 最左缘不放任何钮：列表列折叠钮 2026-10-21 搬进**内容卡左上角**
                //（悬浮件，折叠/展开位置不变），顶条只剩历史簇与右簇。
                leading: _historyNavButtons(context, ref),
                // 内容卡左缘 + 12px 呼吸（见上方 [historyInset]）；位置稳定，
                // 不随列表折叠 / 视图切换移动。
                leadingInset: historyInset,
                // 右簇**空**（2026-11-24 用户定）：问笔记开合已由内容卡右上角的
                // [AiCollapseButton] 接管（与左侧折叠钮对称、固定槽）。设置
                // 2026-11-01 搬去最左 [AppIconRail] 底部（与回收站同组）。
                trailing: const <Widget>[],
              ),
              // 工作区：浮面卡**右 / 下各 4px 环缝**（顶与左 0——2026-10-15 用户定），
              // 四角 8px 圆角；AI 打开时主卡 + 4 缝 + AI 卡（右 dock、推开内容）。
              // 左 dock 面板 2026-10-12 取消，主卡占满全宽。
              // 问笔记（AI）开合入口 2026-10-16 从工作区右角搬进顶条 `trailing`
              // （紧贴最小化左）；工作区不再浮角钮。开合仍走 [aiPanelOpenProvider]
              // 单布尔：宽窗常驻右轨，窄窗按钮置灰 + 开关复位（2026-11-14）。
              Expanded(
                // 左：扁平导航（无面板，贴窗口底）；右：内容浮面卡（4px 环缝内）。
                //
                // ⚠️ 焦点顺序必须按**控件树**走：默认的 ReadingOrder 策略按**几何位置**
                // 排序 ⇒ 侧栏与内容区会**交错**（实测：灵感→全部→日历→卡片乙→收藏→
                // 卡片甲），读屏/键盘用户会在导航和内容间乱跳。改成 WidgetOrder 后是
                // 侧栏（新建→笔记→画布→四视图）→ 内容区。
                child: FocusTraversalGroup(
                  // **显式编号**取代 widget 树序（2026-10-21，P0）：
                  // 树序一旦被重排（加一层包装、挪一个分支）Tab 顺序会悄悄变，而
                  // 这里的顺序是"先导航、再列表、最后详情"的**产品决定**，不该由
                  // 实现细节决定。未编号的节点（编辑器内部块、日历等）由策略的
                  // secondary（默认 ReadingOrder，按几何）兜底。
                  policy: OrderedTraversalPolicy(),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 60 图标轨：常驻脊梁，平铺窗口底，不折叠。**第 1 段**。
                      const FocusTraversalOrder(
                        order: NumericFocusOrder(10),
                        child: AppIconRail(),
                      ),
                      Expanded(
                        // 环缝已**全部取消**（2026-10-20 用户定）：顶 0 / 左 0 之后，
                        // 右 / 下边距也去掉 ⇒ 卡片右缘贴窗右、下缘贴窗底；贴窗的那
                        // 三只角随之改直角，只有左上角留圆角（见 [_kPanelRadius]）。
                        child: Stack(
                          children: <Widget>[
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Expanded(
                                  child: _FloatingPanel(child: cardChild),
                                ),
                                // AI 右栏：**最后一段**（导航 → 列表 → 详情 → AI）。
                                FocusTraversalOrder(
                                  order: const NumericFocusOrder(40),
                                  child: _AiRailSlot(open: aiInline),
                                ),
                              ],
                            ),
                            // **列表列折叠钮**：悬浮在内容卡左上角的固定件，2026-10-21
                            // 用户定从标题栏搬来。它**不随列表列宽度动画移动**（列表
                            // 240 → 0 时它仍在原坐标，只是落点从列表头变成编辑页），
                            // 这样"记住按钮位置"。Tab 序给 15（轨 10 之后、列表 20 之前）。
                            //
                            // 灵感页没有列表列 ⇒ 不渲染（按了什么都不动的钮不如没有）。
                            if (view != HomeView.timeline)
                              const Positioned(
                                left: _kCollapseButtonLeft,
                                top: _kCollapseButtonTop,
                                child: FocusTraversalOrder(
                                  order: NumericFocusOrder(15),
                                  child: SidebarCollapseButton(),
                                ),
                              ),
                            // **AI 折叠钮**：悬浮在内容卡右上角的固定件（2026-11-24
                            // 用户定：与左侧折叠钮对称，固定位置不随面板开合移动）。
                            // Tab 序给 45（AI 轨 40 之后）。
                            const Positioned(
                              right: _kCollapseButtonRight,
                              top: _kCollapseButtonTop,
                              child: FocusTraversalOrder(
                                order: NumericFocusOrder(45),
                                child: AiCollapseButton(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 移动端：标准 AppBar。
    return Scaffold(
      appBar: AppBar(
        title: const Text('sinan'),
        actions: _chromeActions(context, ref),
      ),
      body: withFade(
        selectedId == null
            ? KeyedSubtree(key: const ValueKey<String>('list'), child: listPane)
            : _ContentPanel(child: detailPane()),
      ),
    );
  }

  ///
  static Note? _noteById(List<Note>? notes, String? id) {
    if (notes == null || id == null) return null;
    for (final Note n in notes) {
      if (n.id == id) return n;
    }
    return null;
  }

  ///
  ///
  List<Widget> _sidebarActions(BuildContext context, WidgetRef ref) => <Widget>[
    // 走命令层而不是就地调 notifier：按钮与 `Ctrl+N` 必须是**同一条路**
    // （§3.2 命令是权威面）——各留一份实现迟早漂移成"按钮能建、快捷键不能"。
    IconButton(
      icon: const tabler.Plus(
        height: Tokens.iconMd,
        width: Tokens.iconMd,
        strokeWidth: 1.5,
      ),
      tooltip: '新建笔记',
      onPressed: () => unawaited(runCommandById(ref, 'note.new')),
    ),
    IconButton(
      icon: const tabler.Search(
        height: Tokens.iconMd,
        width: Tokens.iconMd,
        strokeWidth: 1.5,
      ),
      tooltip: '搜索（开发中）',
      onPressed: () {},
    ),
    // 新建画布笔记（[NoteKind.canvas]）：建好即选中，右栏直接出画布。
    // 不再是"全屏路由的实验页"——画布已与块编辑器同页共存。
    IconButton(
      icon: const tabler.Crop(
        height: Tokens.iconMd,
        width: Tokens.iconMd,
        strokeWidth: 1.5,
      ),
      tooltip: '新建画布',
      onPressed: () => unawaited(runCommandById(ref, 'canvas.new')),
    ),
  ];

  ///
  List<Widget> _chromeActions(BuildContext context, WidgetRef ref) => <Widget>[
    ..._sidebarActions(context, ref),
    const AppMenuButton(),
  ];

  /// 标题栏**左簇**：上一步 / 下一步（2026-10-15 用户定加回条内，左缘由
  /// [WindowStrip.leadingInset] 推到与内容卡对齐）。
  ///
  /// 两条纪律：
  /// 1. 走**命令层**（`nav.back` / `nav.forward`）而不是就地调 notifier——按钮与
  ///    `Alt+←/→` 必须是同一条路（§3.2 命令是权威面）；
  /// 2. 可用态取 [navHistoryProvider] 的 `canGoBack` / `canGoForward` 置灰
  ///    （命令自身在栈空时是 no-op，置灰只是反馈；且**禁用态不进 Tab 链**，
  ///    启动时两枚都灰 ⇒ 不改变既有的焦点顺序）。
  List<Widget> _historyNavButtons(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final NavHistoryState nav = ref.watch(navHistoryProvider);
    final AppSettings settings = ref.watch(settingsProvider);
    final Color? seed = settings.themeSeed == 0
        ? null
        : Color(settings.themeSeed);
    // 条内图标吃 onChrome（按 chrome 明度翻转的墨色）；⚠️ [CustomIcons] 是裸
    // SVG 资产、不读 IconTheme ⇒ 必须显式传色，不传就是死黑。
    final Color onChrome = AppTheme.onChrome(seed, theme.brightness);
    // 不可用态 = 同字形淡出到 0.38（[AppTheme.disabledInk]，VS Code / Chrome /
    // Finder 的 back·forward 口径：置灰不隐藏、几何稳定）。⚠️ 必须显式换色——
    // `onPressed: null` 只禁点击，SVG 不吃 disabledForegroundColor。
    final Color backInk = nav.canGoBack
        ? onChrome
        : AppTheme.disabledInk(onChrome);
    final Color forwardInk = nav.canGoForward
        ? onChrome
        : AppTheme.disabledInk(onChrome);
    // 24×24 按钮 + 18px 图标（2026-11-24 用户定：比原来小一圈，更紧凑）。
    // hover 底统一为 `onChrome@10%`（2026-11-24）：与撤销/重做的"可用即亮 +
    // 悬浮只铺热区"同口径，不再用 M3 默认的水波纹（在 chrome 色上偏亮）。
    final ButtonStyle smallStyle = IconButton.styleFrom(
      minimumSize: const Size.square(24),
      maximumSize: const Size.square(24),
      padding: EdgeInsets.zero,
      iconSize: Tokens.iconSm,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ).copyWith(
      // 关掉 M3 水波纹（2026-11-24 用户实报"按下去还是水波纹"）：24px 的小钮
      // 上那团扩散圆太抢眼，且与全站"只铺热区底"的语言冲突。按下改走同一档
      // 10% 平底 —— 有反馈、无扩散。
      splashFactory: NoSplash.splashFactory,
      overlayColor: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused) ||
            states.contains(WidgetState.pressed)) {
          return onChrome.withValues(alpha: 0.10);
        }
        return null;
      }),
    );
    return <Widget>[
      IconButton(
        tooltip: '上一步（Alt+←）',
        style: smallStyle,
        onPressed: nav.canGoBack
            ? () => unawaited(runCommandById(ref, 'nav.back'))
            : null,
        icon: tabler.ArrowLeft(
          height: Tokens.iconSm,
          width: Tokens.iconSm,
          colorFilter: ui.ColorFilter.mode(backInk, ui.BlendMode.srcIn),
        ),
      ),
      IconButton(
        tooltip: '下一步（Alt+→）',
        style: smallStyle,
        onPressed: nav.canGoForward
            ? () => unawaited(runCommandById(ref, 'nav.forward'))
            : null,
        icon: tabler.ArrowRight(
          height: Tokens.iconSm,
          width: Tokens.iconSm,
          colorFilter: ui.ColorFilter.mode(forwardInk, ui.BlendMode.srcIn),
        ),
      ),
    ];
  }
}

/// 移动端窄屏的卡片式内容面板（桌面端 2026-10-09 起统一走 [_FloatingPanel]）。
class _ContentPanel extends StatelessWidget {
  const _ContentPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    // 窄屏/移动端：卡片式面板，右/下与窗口边缘打通（直接顶到
    // 窗口右下角，视觉上是一整块工作区）。
    //
    // 圆角只留左侧两个（左上/左下），右侧两个收直：
    // - 右上：紧贴窗口顶边与窗控按钮区，直角让顶边连贯；
    // - 右下：交给窗口自己的原生圆角去裁。面板若自留圆角，会在窗口圆角
    //   **内侧**多出一块深色空三角（实测观感："右下角有点空"）。
    const BorderRadius radius = BorderRadius.only(
      topLeft: Radius.circular(Tokens.radiusMd),
      bottomLeft: Radius.circular(Tokens.radiusMd),
    );
    // 内层裁切比外框小 1px：描边占掉的那一圈不该被内容压住。
    const BorderRadius innerRadius = BorderRadius.only(
      topLeft: Radius.circular(Tokens.radiusMd - 1),
      bottomLeft: Radius.circular(Tokens.radiusMd - 1),
    );
    // 描边只留左/上：右、下已与窗口边缘打通，窗口边框本身就是界线，
    // 再画一道会成双线。
    final Border border = Border(
      left: BorderSide(color: AppTheme.divider(scheme)),
      top: BorderSide(color: AppTheme.divider(scheme)),
    );

    return Stack(
      fit: .expand,
      children: <Widget>[
        // 底色 + 形状（**不画描边**——描边在上一层，见下）。
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppTheme.contentCanvas(theme.brightness),
            borderRadius: radius,
          ),
          child: Stack(
            fit: .expand,
            children: <Widget>[
              // 纸面噪点（暗 2% / 亮 0）：夹在**纸色与内容之间**，见 [_PaperNoise]。
              // 圆角处必须一起裁，否则四个角会露出方形颗粒。
              _PaperNoise(
                brightness: theme.brightness,
                clipRadius: innerRadius,
              ),
              ClipRRect(borderRadius: innerRadius, child: child),
            ],
          ),
        ),
        // ⚠️ 描边**必须画在子层之上**：`DecoratedBox` 的边框画在子层之下，
        // 而编辑器顶部工具栏铺的是**不透明**的画布色（与面板同色）⇒ 边框被
        // 整条盖掉：顶边直接消失，左上圆角只剩裁切区外那 1px 的月牙，
        // 看着就像"圆角没加"。
        //
        // 这一层用**与外框同一个** `borderRadius`（不是内缩的那套）：圆角弧线
        // 与底色严丝合缝、和顶边/左边连成一条；`IgnorePointer` 保证它不抢
        // 正文的点击与悬停（它只是一圈线）。
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(border: border, borderRadius: radius),
          ),
        ),
      ],
    );
  }
}

///
///
///
///
///
///
///
///
///
///
///
///
///
///
class _PaperNoise extends StatelessWidget {
  const _PaperNoise({required this.brightness, this.clipRadius});

  final Brightness brightness;

  ///
  final BorderRadius? clipRadius;

  @override
  Widget build(BuildContext context) {
    final double intensity = AppTheme.paperNoiseAlpha(brightness);
    if (intensity <= 0) return const SizedBox.shrink();
    final Widget noise = NoiseTexture(
      intensity: intensity,
      grain: AppTheme.windowNoiseGrain(brightness),
    );
    return clipRadius == null
        ? noise
        : ClipRRect(borderRadius: clipRadius!, child: noise);
  }
}

/// 日历详情上方的「← 列表名」面包屑：点它回到右格结果页。
/// 只出现在日历视图且打开了某篇笔记时；走 [locateProvider.goHome]（会记入历史）。
class _CalendarResultBreadcrumb extends StatelessWidget {
  const _CalendarResultBreadcrumb({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness b = theme.colorScheme.brightness;
    return Semantics(
      key: const ValueKey<String>('calendar_result_breadcrumb'),
      button: true,
      label: '返回$title列表',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          hoverColor: AppTheme.hoverOverlay(b),
          onTap: onBack,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Tokens.spaceLg,
              Tokens.spaceSm,
              Tokens.spaceLg,
              Tokens.spaceSm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                tabler.ChevronLeft(
                  height: Tokens.iconXs,
                  width: Tokens.iconXs,
                  strokeWidth: Tokens.iconStroke,
                  colorFilter: ui.ColorFilter.mode(
                    Bauhaus.inkMuted(b),
                    ui.BlendMode.srcIn,
                  ),
                ),
                const SizedBox(width: Tokens.spaceXs),
                Text(
                  title,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Bauhaus.inkMuted(b),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyDetail extends StatelessWidget {
  const _EmptyDetail({super.key});

  @override
  Widget build(BuildContext context) =>
      const Center(child: Text('选择左侧笔记，或新建一篇'));
}

/// 浮面卡圆角：**只留左上角**（2026-10-20 用户定）——它是唯一的内嵌角，上接
/// 标题栏、左邻 60 图标轨，留出圆角才有"卡嵌在工作区里"的读法。
///
/// 其余三角 —— **右上 / 右下 / 左下** —— 在右 / 下边距取消后都贴着窗口沿：
/// 贴窗的角若留圆角，窗口角会露出两块窗口底的**月牙**，看着就不像一整块
///（与左侧导航板底同一条规矩，见 `hub_nav` 那条测试）。主卡与 AI 卡共用。
const BorderRadius _kPanelRadius = BorderRadius.only(
  topLeft: Radius.circular(Tokens.radiusMd),
);

/// **AI 问答右栏的圆角：四角全直角**（2026-10-20 用户定）。
///
/// 它四周都不"悬空"：上接标题栏、右贴窗右、下贴窗底、左是 4px 拼缝（邻主卡，
/// 而主卡那一侧已是直角）⇒ 任何一只角留圆角都会露出窗口底的**月牙**或拼缝
/// 缺口，看着就不像一整块。收边仍是同一条 1px 内描边。
const BorderRadius _kRailRadius = BorderRadius.zero;

/// 工作区的**内嵌浮面卡**（2026-10-14 统一到 surface_ladder 的 panel 档）：
/// [AppTheme.panelFill] 实色 + [Tokens.radiusMd] 圆角，**无柔影 / 无 bevel**；
/// 内容用 [ClipRRect] 裁进圆角，滚动条 / 铺底色块不会顶出方角。
///
/// 📌 底色**必须走 panelFill**（不再 Bauhaus.surface）：画布页
/// （`canvas_surface`）早就涂这一档，两处不同色 ⇒ 切笔记类型时卡片"变色"。
///
/// 收边 = **1px 内描边**（2026-10-20 用户定：内描边比外扩光环好看），颜色走
/// [AppTheme.surfaceRingColor]，明暗同规则；走 `foregroundDecoration` 画在内容
/// **之上**——编辑器等子树会把底色铺到卡缘，背景层 border 会被盖住。
///
/// 📌 2026-10-15 起**暗色内容区也是浮面**（不垫的凹陷已废）：阶梯两侧单调向上
/// （底最深 → 面板 → 卡片 → 浮层），与 Linear 一致。
class _FloatingPanel extends StatelessWidget {
  const _FloatingPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    final Color line = AppTheme.surfaceRingColor(brightness);
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.panelFill(brightness),
        borderRadius: _kPanelRadius,
      ),
      // 1px 内描边画在**前层**：不占布局、无 saveLayer，且不会被编辑器等子树
      // 铺到卡缘的底色盖住（背景层 border 会被盖）。
      //
      // **只画顶 / 左两条**（2026-10-21 用户定）：描边只用在"与邻面相接"的边上
      // ——顶接标题栏、左接 60 图标轨。**右 / 下都贴窗沿**（环缝已为 0），
      // 窗沿本身就是边界，再画一条等于在窗口最后一行像素上画线，多余；
      // 右缘在 AI 打开时变成拼缝，缝露出的窗口底就是分界，同样不该画。
      foregroundDecoration: BoxDecoration(
        borderRadius: _kPanelRadius,
        border: Border(
          top: BorderSide(color: line),
          left: BorderSide(color: line),
        ),
      ),
      child: ClipRRect(borderRadius: _kPanelRadius, child: child),
    );
  }
}

/// 右侧 **AI 问答轨**的动画槽：关闭收为 0；打开时是第二张浮面卡——
/// 宽 [Tokens.askRailWidth]，左缘自带 [Tokens.appPanelInset](4) 卡缝（槽宽合计
/// askRailWidth + 4），故总宽在 0 ↔ 344 之间插值。
///
/// 做法与旧槽一致（[AnimatedContainer] 布局插值 + [ClipRect] 裁切 +
/// [OverflowBox] 固定满宽布局）：纯 layout 动画、不触发 saveLayer；
/// 收起过渡期内部也不被窄约束顶出 overflow。问答体因此在开合之间**不销毁**
/// ——问题、答案、输入都保留。
///
/// 关闭时 [ExcludeFocus] 把整列移出 Tab 链：宽 0 的隐藏控件不许被键盘聚焦
///（打开聚焦由 [AskRail] 自己在开关翻转时处理）。
class _AiRailSlot extends StatelessWidget {
  const _AiRailSlot({required this.open});

  final bool open;

  @override
  Widget build(BuildContext context) {
    const double seam = Tokens.appPanelInset;
    const double fullWidth = Tokens.askRailWidth + seam;
    final Brightness brightness = Theme.of(context).brightness;
    final Color line = AppTheme.surfaceRingColor(brightness);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      width: open ? fullWidth : 0,
      child: ExcludeFocus(
        excluding: !open,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxWidth: fullWidth,
            child: Padding(
              // 左 4 = 两张浮面卡之间的缝（露窗口底），与外环缝同档。
              padding: const EdgeInsets.only(left: seam),
              child: Container(
                // 与主卡同底同边（panelFill 实面 + 1px 发丝边、无柔影），
                // 但圆角取自己的 **四角直角**（见 [_kRailRadius]）。
                decoration: BoxDecoration(
                  color: AppTheme.panelFill(brightness),
                  borderRadius: _kRailRadius,
                ),
                // 边必须画在**前层**：`_AiRailSlot` 外面套着 `ClipRect` 给宽度
                // 动画裁切，外扩 1px 的 `surfaceRing` 会在顶/底/右被裁掉、只剩
                // 左边一条线（2026-10-20 用户实报"顶部和底部没有边框线"）。
                foregroundDecoration: BoxDecoration(
                  borderRadius: _kRailRadius,
                  // 与主卡同一口径：**只画顶一条**（接标题栏）。
                  // 左 = 拼缝（缝露出的窗口底就是分界）；右 / 下 = 贴窗沿
                  //（窗沿本身即边界）⇒ 都不画。
                  border: Border(top: BorderSide(color: line)),
                ),
                // 直角卡不需要 `ClipRRect`（它默认就是 zero 圆角）⇒ 少一层裁剪。
                child: const SizedBox(
                  width: Tokens.askRailWidth,
                  child: AskRail(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶条右簇的「问笔记（AI）」开合钮：2026-10-16 用户定从工作区右角搬来，落在
/// `trailing` 的设置之后、最小化之前。仍是 AI 面板（[AskRail]）的**唯一**开合入口，
/// 始终露出（未配 AI 时点按由 `ai.ask` 命令兜底报错，同原右角钮口径）；开态披中性 tint。
/// 折叠钮在内容卡左上角的**纵向内缩**（4px）：一是卡片左上角是 [_kPanelRadius] 的
/// 圆角、钮贴边会被切掉一角；二是**与编辑页按钮带的上留白同值**
///（`note_editor_view_appflowy` 的 `_kHeaderActionTopPadding` = 4）⇒ 列表头这枚钮
/// 与详情页的撤销 / 重做落在**同一条竖向位置**（2026-10-22 用户定）。
const double _kCollapseButtonTop = 4;

/// 折叠钮**热区**的横向内缩：**7** = 标题左留白 12 − 图标在 28 热区里居中的 5。
///
/// 2026-11-10 用户按截图实报"没对齐"：要对齐的是**图标的左缘**，不是热区左缘。
/// 热区 28、图标 18 ⇒ 居中后左右各 5，所以热区要从 7 起算才对得上标题的 12。
///
/// ⚠️ 与纵向**拆开**：纵向必须留在 4（对齐按钮带的中心线），不能跟着变。
/// 📌 `note_list_column.dart` 的 `_kHeadToolInset` 依赖同一算式（7 + 28 + 4 = 39），
/// 改这里要同步那边，否则工具行 / 搜索框会压到钮上。
const double _kCollapseButtonLeft = Tokens.collapseButtonInset;

/// AI 折叠钮**热区**的横向内缩（右侧，与 [_kCollapseButtonLeft] 对称）。
const double _kCollapseButtonRight = Tokens.collapseButtonInset;

/// 标题栏**最左缘**的「折叠 / 展开**列表列**」钮（2026-10-16 起改折卡内列表列；60 轨
/// 常驻不折）。点按切 [listCollapsedProvider]——本钮与 [HomeScreen] 卡内列表列
/// 共用这一个布尔（单一真相源）。
///
/// 📌 2026-10-21 用户定：从标题栏搬进**内容卡左上角的固定悬浮位**（见 [HomeScreen]
/// 的 Stack 顶层）——列表列 240 → 0 折叠时它仍停在原坐标，只是落点从列表头变成
/// 编辑页，"按钮位置不变，好记"。也因此它不再吃标题栏的 `IconTheme(onChrome)`，
/// 改为显式用面板上的 [ColorScheme.onSurfaceVariant]。
///
/// 窄窗（< [Tokens.noteListBreakpoint]）时列表被强制收起（见 [HomeScreen]）⇒ 钮置灰、
/// 给一句实话；宽窗才可手动折 / 展。
class SidebarCollapseButton extends ConsumerWidget {
  const SidebarCollapseButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool narrow =
        MediaQuery.sizeOf(context).width < Tokens.noteListBreakpoint;
    final bool collapsed = narrow || ref.watch(listCollapsedProvider);
    // 2026-11-14 日历列与笔记列共用同一枚折叠钮 ⇒ 文案跟着视图变，别在
    // 日历页说"收起列表"。
    final String noun = ref.watch(navHistoryProvider).view == HomeView.calendar
        ? '日历'
        : '列表';
    // 宿主与列表头三枚**同为 [AppIconButton]**（2026-10-26 统一）：色源、图标
    // 档、hover 底、焦点环全在那边单点，不再走 M3 IconButton 的组件下发链路
    // （那正是同一行出现两档灰的根因）。
    return AppIconButton(
      // 热区取 [AppIconButton] 默认 [Tokens.headerActionSize]（28）——与列表头
      // 三枚、编辑页撤销 / 重做同档。
      // 列表顶工具行 2026-10-25 换 Fluent（见 [CustomIcons]）。
      // ⚠️ **不传 color**：色由 [AppIconButton] 单点下发；禁用态（窄窗）自动
      // 降一档，显式传色会绕过它、图标保持全强度（AppTheme.disabledInk 坑注）。
      icon: CustomIcons.panelLeft(size: Tokens.iconSm),
      tooltip: narrow ? '放宽窗口可展开$noun' : (collapsed ? '展开$noun' : '收起$noun'),
      onPressed: narrow
          ? null
          : () => ref.read(listCollapsedProvider.notifier).toggle(),
    );
  }
}

/// 标题栏**右缘**的「折叠 / 展开 **AI 面板**」钮（2026-11-24 用户定：与左侧
/// [SidebarCollapseButton] 对称，固定位置不随面板开合移动）。
///
/// **图标与用色 2026-11-30 用户定：`message-chatbot` + 主题色 + 20 档。**
/// 这是 AI 面板**唯一的开合入口**，也是"AI 在哪"的唯一线索 ⇒ 用图形与颜色自证
/// 身份，比几何镜像更值得（左钮仍走 panel-left，两者只在位置上对称、不再同款）。
///
/// 尺寸账：气泡墨迹在 24 画板里是 **18 宽 × 14 高** ⇒ 20 档实得 15 × 11.7、
/// 描边 1.25px；18 档只有 13.5 × 10.5，比左侧 Fluent 那枚（≈15.4 见方）小一圈
/// ——**"看着轻"的根因是光学尺寸不齐，不是缺颜色**。24 档只把气泡拉宽到 18、
/// 高度仍是 14（在 28 热区里只剩 5px 边），故取 20 档（[Tokens.iconMdSm]）。
/// 与设置 / 画布 / 命令面板的 `Sparkles` 分工：那边是"AI 能力"的分类标，
/// 这边是"能对话"的入口，不再共用一枚。
class AiCollapseButton extends ConsumerWidget {
  const AiCollapseButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool railFits =
        MediaQuery.sizeOf(context).width >= Tokens.askRailBreakpoint;
    final bool open = ref.watch(aiPanelOpenProvider);
    return AppIconButton(
      // 尺寸交给容器（[AppIconButton.iconSize] 经 AppIconTheme 转发给 tabler）：
      // 不写 height/width，改档位只改一处。
      icon: const tabler.MessageChatbot(strokeWidth: 1.5),
      iconSize: Tokens.iconMdSm,
      // 主题色 = 身份点缀（[AppIconButton.accent]）：这一排里只有 AI 是"入口"。
      // 禁用（窄窗）仍由 AppIconButton 走 disabledInk，不在这里分叉。
      accent: Theme.of(context).colorScheme.primary,
      tooltip: railFits
          ? (open ? '收起 AI 面板' : '展开 AI 面板')
          : '展开 AI 面板（窗口宽度需 ≥ ${Tokens.askRailBreakpoint.toInt()}）',
      onPressed: railFits
          ? () => ref.read(aiPanelOpenProvider.notifier).toggle()
          : null,
    );
  }
}
