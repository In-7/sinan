import 'dart:async' show unawaited;
import 'dart:ui' as ui;

import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import '../command/commands.dart';
import '../theme/app_custom_icons.dart';
import '../theme/app_float_surface.dart';
import '../theme/app_icon_button.dart';
import '../theme/app_split_icon_button.dart';
import '../theme/app_theme.dart';
import '../theme/focus_ring.dart';
import '../theme/tokens.dart';
import '../domain/note.dart';
import 'home_hub.dart'
    show
        CalendarTagStat,
        CanvasThumbnailView,
        FilterMenuButton,
        NoteSort,
        calendarListSummaryProvider,
        homeItemsProvider,
        homeSortProvider;
import 'note_display.dart';
import 'note_import.dart';
import 'providers.dart';
import 'search_provider.dart';
import 'stream_delete.dart' show showStreamConfirm;

/// 列表头**动作带**的上/下留白（4）：与编辑页头部按钮带的上留白同值
///（`_kHeaderActionTopPadding` = 4）。两条带都从内容卡顶边起算 ⇒ 按钮
/// **同一 y、同一尺寸**（2026-10-22 用户定）。
const double _kHeadBandPadding = 4;

/// 画布行的**整图鸟瞰**高度（2026-11-21 用户定 72）：列表里一篇画布 = 一张
/// 鸟瞰总览卡（苹果无边记式），不是把画布拆成几条卡片。固定高度 ⇒ 加载完成
/// 前后等高，虚拟列表不跳行、滚动定位不偏。
const double _kCanvasOverviewHeight = 72;

/// 「更多」按钮距行块的 top / right 内缩（2026-11-21 用户定**两值一致**）：
/// - top：热区 24 vs 标题行盒 18（13×1.4），都从 4 起时中心差 3（16 vs 13）
///   ⇒ 上提 3 让两者中心都在 y=13，看着一条线；
/// - right：原 4，用户要"间距一样"⇒ 收到 1。
const double _kMoreTop = Tokens.spaceXs - (24 - 18) / 2;
const double _kMoreRight = 1;

/// 标题 / 摘要右侧的**常驻**避让宽（2026-11-21）：按钮 right:1 + 24 热区
/// ⇒ 热区左缘距行右缘 25；内容层右内距 8 ⇒ 文字有 17px 落在按钮底下。
/// 常驻预留这段，让 ellipsis 在按钮左缘截断——不等 hover 才缩，避免文字跳。
/// = 24 + right(1) − (spaceMd(12) − spaceXs(4)) = 17。
const double _kMoreHorizontalReserve =
    24 + _kMoreRight - (Tokens.spaceMd - Tokens.spaceXs);

/// 动作钮热区：与编辑页撤销 / 重做 / 双耳同一个 [Tokens.headerActionSize]（30）。
const double _kHeadButtonSize = Tokens.headerActionSize;

/// 列表头**工具行**左内缩：悬浮折叠钮（**热区**左 7〔= 标题左留白 12 − 图标
/// 居中偏移 5〕+ 28 钮）+ 4 呼吸 = **39**。
/// ⚠️ 这块只给折叠钮让位；右簇（搜索 / 新建）靠右对齐，不占左侧。
/// 📌 搜索框展开时也从这里起算 ⇒ 必须 ≥ 折叠钮热区右缘（7 + 28 = 35），
/// 否则输入框会压住折叠钮。
///
/// 钮本体不在列表里——它悬浮在内容卡左上角（`home_screen.dart` 的 Stack 顶层，
/// 折叠时不随列宽移动），这里只是给它让位。
const double _kHeadToolInset =
    Tokens.spaceMd -
    (Tokens.headerActionSize - Tokens.iconSm) / 2 +
    _kHeadButtonSize +
    _kHeadBandPadding;

// （第二行右侧内缩 `_kHeadSecondRowInset`(23) 2026-11-17 撤：它只为"漏斗中心
//   对齐第一行＋中心"存在；同日筛选钮挪到篇数右边，右留白回到 spaceMd。）

/// 240px **笔记列表列**（主从布局的"主"，Option 2 进卡）：坐在浮面卡左格，右格是详情
/// （编辑器 / 画布 / 空态）。服务「全部 / 笔记 / 画布 / 收藏」四个主从视图——
/// 灵感是一页纸时间流，由外壳直接挂 `StreamView`，不经过这里（2026-10-17 收口）；
/// 日历视图也走同一列槽几何，但列内容换成 `CalendarListColumn`（2026-11-14），
/// 同样不经过本类——本类写死了搜索 / 筛选 / 新建分半钮与笔记行数据源。
///
/// - 头（2026-10-21 用户定，复刻 ima）：**第一行 = 工具行**（左留位给悬浮折叠钮，
///   右簇 搜索 / **新建**〔新建最右〕）；**第二行 = 视图名 + 篇数 + 筛选**
///   （2026-11-09 筛选从工具行搬来本行右端）。折叠钮是独立左侧区域。
/// - 体 = 当前视图的笔记行（[homeItemsProvider]，已按视图范围 + 排序 + 标签过滤），
///   再叠一层**页内搜索**（标题 + 摘要内存过滤，见 [_NoteListColumnState]）。
/// - 行：点 / Enter 开（走 [locateProvider]，`focus` 默认 false ⇒ 焦点不被编辑器抢走）；
///   选中行（== [selectedNoteIdProvider]）铺 navSelectedTint 同款选中底（= hover 2×）。
///
/// ## 极简留白（2026-10-17 用户定）
/// 不用行间分割线（满格横线 = 表格感）——分层靠：① 留白（行 vertical padding spaceMd）；
/// ② 字重三级（标题 w600 浓墨 / 摘要 w400 淡墨 / 时间·图标 最小最淡）；③ 选中态淡色底。
class NoteListColumn extends ConsumerStatefulWidget {
  const NoteListColumn({super.key});

  @override
  ConsumerState<NoteListColumn> createState() => _NoteListColumnState();
}

class _NoteListColumnState extends ConsumerState<NoteListColumn> {
  /// 页内搜索态（2026-10-21）：点 ⌕ 展开输入框，输入即过滤。
  /// 空查询时点外部可收起（"取消"语义）；**有词时不自动关**，退出走
  /// 关闭钮 / Esc（两者都清空）——点结果查看笔记不打断搜索。
  ///
  /// 只过滤**当前列表**（标题 + 摘要），刻意不碰全局检索。
  /// 2026-11-20 起状态放 [listSearchProvider]（按空间分家）：笔记页搜的词
  /// 不带到画布页；本 State 只持有 controller / focus 这些 UI 瞬态。
  final TextEditingController _searchInput = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  /// 「⌕ 钮 + 展开后的搜索框」共用的 [TapRegion] 组：点组外任意处 = 收起
  /// 页内搜索（浮层惯例"点外部即关"）。同组是为了**排除搜索钮自己**——
  /// 否则点「⌕」开搜索时那一下会被算成"点外部"，刚展开就自己关掉
  /// （[AppPopover] 记的同一个坑）。
  final Object _searchTapGroupId = Object();

  /// 「⌕」钮的焦点节点：搜索收起后把焦点还回去（键盘用户不用再 Tab 一圈）。
  final FocusNode _searchButtonFocus = FocusNode();

  /// 键盘导航当前高亮的**笔记 id**（搜索态专用；`null` = 未高亮）。
  /// 只做视觉高亮、**不动** `selectedNoteIdProvider`——↑/↓ 移动，Enter 才打开。
  String? _activeNoteId;

  /// 当前过滤结果（build 刷新；键盘导航按同一顺序走，省得再算一遍）。
  List<Note> _shown = const <Note>[];

  /// 高亮行的锚：把键盘走到视口外的行滚进来。
  final GlobalKey _activeRowKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // 把当前空间的搜索词回填到输入框（切视图本列会按 key 重建 State，
    // 但词存在 provider 里 ⇒ 切回来还在）。
    _searchInput.text = ref.read(listSearchProvider(_space)).query;
    _searchInput.addListener(_onQueryChanged);
    // ↑/↓/Enter 挂在 focusNode 上 ⇒ 抢在 EditableText 的方向键处理之前。
    _searchFocus.onKeyEvent = _onSearchKey;
  }

  /// 本列当前服务哪个空间（单一派生点，provider 读写都走它）。
  NoteSpace get _space => ref.read(navHistoryProvider).view.space;

  @override
  void dispose() {
    _searchFocus.onKeyEvent = null;
    _searchButtonFocus.dispose();
    _searchInput.removeListener(_onQueryChanged);
    _searchInput.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// 程序化清词（[_closeSearch]）时置 true：controller.clear() 也会触发
  /// listener，不能让它把刚 close 的搜索态重新 setQuery 打开。
  bool _clearing = false;

  /// 输入变了 ⇒ 写回本空间的搜索态 + 高亮作废（结果集换了，旧的"当前项"没意义）。
  void _onQueryChanged() {
    if (_clearing) return;
    ref.read(listSearchProvider(_space).notifier).setQuery(_searchInput.text);
    setState(() => _activeNoteId = null);
  }

  void _openSearch() {
    ref.read(listSearchProvider(_space).notifier).openSearch();
    setState(() => _activeNoteId = null);
    // 帧末再要焦点：AnimatedSwitcher 的新子件当帧还没挂上焦点节点。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  /// 收起并清词（Esc / 收起钮 / 空查询时点外部），焦点还给「⌕」钮。
  void _closeSearch() {
    ref.read(listSearchProvider(_space).notifier).close();
    _clearing = true;
    _searchInput.clear();
    _clearing = false;
    setState(() => _activeNoteId = null);
    _searchButtonFocus.requestFocus();
  }

  /// 搜索框内的键盘导航：↑/↓ 移动高亮、Enter 打开当前高亮项。
  ///
  /// 挂在 [_searchFocus] 的 `onKeyEvent` 上（不是 [CallbackShortcuts]）：
  /// 焦点节点的回调**先于** EditableText 的方向键默认处理，否则 ↑/↓ 会被
  /// 当成"光标移动"吃掉。
  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveActive(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveActive(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _openActive();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 在过滤结果里移动高亮（首次按下从首 / 尾进入）。
  void _moveActive(int delta) {
    if (_shown.isEmpty) return;
    final int cur = _activeNoteId == null
        ? -1
        : _shown.indexWhere((Note n) => n.id == _activeNoteId);
    final int next = cur < 0
        ? (delta > 0 ? 0 : _shown.length - 1)
        : (cur + delta).clamp(0, _shown.length - 1);
    setState(() => _activeNoteId = _shown[next].id);
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealActive());
  }

  /// 高亮行走到视口外时滚进来（帧末做：要等新布局）。
  void _revealActive() {
    if (!mounted) return;
    final BuildContext? anchor = _activeRowKey.currentContext;
    if (anchor == null) return;
    Scrollable.ensureVisible(
      anchor,
      duration: Tokens.durationFast,
      curve: Curves.easeOut,
    );
  }

  /// Enter：打开当前高亮项；无高亮时只有"唯一结果"才代为打开（多条不猜）。
  void _openActive() {
    if (_shown.isEmpty) return;
    final String? id = _activeNoteId;
    if (id != null) {
      ref.read(locateProvider.notifier).locate(noteId: id);
      return;
    }
    if (_shown.length == 1) {
      ref.read(locateProvider.notifier).locate(noteId: _shown.first.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness b = theme.brightness;
    final HomeView view = ref.watch(
      navHistoryProvider.select((NavHistoryState s) => s.view),
    );
    final NoteSpace space = view.space;
    // 标签筛选 2026-12-02 起统一收归日历页，列表页不再按标签过滤。
    final List<Note> items = ref.watch(homeItemsProvider((view: view)));
    final String? selectedId = ref.watch(selectedNoteIdProvider);

    // 页内过滤：读本空间的搜索态（词不在本 State 里，切视图各归各家）。
    final ListSearchState searchState = ref.watch(listSearchProvider(space));
    final String query = searchState.query.trim();
    final List<Note> shown = query.isEmpty
        ? items
        : items
              .where(
                (Note n) =>
                    noteDisplayTitle(n)
                        .toLowerCase()
                        .contains(query.toLowerCase()) ||
                    n.summary.toLowerCase().contains(query.toLowerCase()),
              )
              .toList(growable: false);
    // 键盘导航用同一份顺序（见 [_moveActive]）。
    _shown = shown;

    // 归组用的分组名单（内置三项 + 自建）：排序与日历左列**同一套**
    // （最近使用 → 条数 → 名称），所以右键菜单和日历左列看到的是同一个顺序。
    final List<String> groups = ref
        .watch(calendarListSummaryProvider)
        .groups
        .map<String>((CalendarTagStat g) => g.tag)
        .toList(growable: false);

    // **按时间分组**（2026-10-21 用户定，方案 A）：组头（今天 / 昨天 / `12 月 31 日`）
    // 替行内日期说话，行内不再显示"2 天前"——那玩意儿每行重复同一天、还把右缘
    // 占成一条竖列（见 [_NoteRow]）。
    //
    // 只在**列表顺序本身是时间顺序**时分组：默认「最近编辑」；收藏视图按收藏时间
    // 排（不是 revisedAt）、标题 / 最近创建排序同理 ⇒ 那些情况退回平铺。
    final bool grouped =
        view != HomeView.favorites &&
        ref.watch(homeSortProvider(space)) == NoteSort.revised;
    // 组头与行交错成扁平列表，交给一个 ListView.builder 渲染（组头 = String，
    // 行 = Note）。
    final List<Object> rows = <Object>[];
    if (grouped) {
      String? label;
      for (final Note n in shown) {
        final String next = dayLabel(n.revisedAt);
        if (next != label) {
          rows.add(next);
          label = next;
        }
        rows.add(n);
      }
    } else {
      rows.addAll(shown);
    }
    // ⚠️ 灵感**不走这里**：它是独立的一页纸流（`StreamView`，由外壳直接挂载）。

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 第一行 = **工具行**：折叠钮悬浮在卡左上角（独立区域、位置不动，
        // 本行只给它让位）；**右簇整体靠右** = 搜索 / 新建（新建最右，
        // 2026-11-09 用户定；筛选已下移到第二行）。点「搜索」整行换成输入框，
        // 右簇一起让位。
        Padding(
          // 上/下留白 = 编辑页按钮带同值；右侧取 spaceSm(8)——2026-11-09 用户定：
          // 比编辑页右留白（spaceMd 12）再收 4，新建钮更贴右缘。
          // ⚠️ 这是**有意偏差**，别按"与编辑页一致"改回去。
          padding: const EdgeInsets.fromLTRB(
            _kHeadToolInset,
            _kHeadBandPadding,
            Tokens.spaceSm,
            _kHeadBandPadding,
          ),
          child: AnimatedSwitcher(
            duration: Tokens.durationFast,
            child: searchState.open
                ? TapRegion(
                    // "点外部即关"**只对空查询生效**：有词时点外部（含点结果
                    // 查看笔记）**不关**，否则刚搜到就断了；退出搜索只走
                    // 关闭钮 / Esc（两者都清空）。
                    // 与「⌕」钮同组 ⇒ 点搜索钮自己不算"点外部"。
                    groupId: _searchTapGroupId,
                    onTapOutside: (_) {
                      if (query.isEmpty) _closeSearch();
                    },
                    child: _ListSearchField(
                      key: const ValueKey<String>('list-search'),
                      hint: '搜索${space.label}',
                      controller: _searchInput,
                      focusNode: _searchFocus,
                      onClose: _closeSearch,
                      resultCount: shown.length,
                    ),
                  )
                : Row(
                    key: const ValueKey<String>('list-head-actions'),
                    // **右簇整体靠右**；折叠钮悬浮在卡左上角、是独立区域，不参与
                    // 这一排（2026-11-09 用户定：搜索在右、新建最右；筛选已移到
                    // 下方「视图名 + 篇数」行的右端，见下一段）。
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      // 与展开后的搜索框**同组**（[TapRegion]）：点「⌕」开搜索的那
                      // 一下不算"点外部"，否则刚展开就自己关掉。
                      TapRegion(
                        groupId: _searchTapGroupId,
                        child: AppIconButton(
                          tooltip: '搜索',
                          // 收起搜索后焦点回这枚钮（键盘用户不用再 Tab 一圈）。
                          focusNode: _searchButtonFocus,
                          // 列表顶工具行 2026-10-25 换 Fluent（见 [CustomIcons]）。
                          icon: CustomIcons.search(size: Tokens.iconSm),
                          onPressed: _openSearch,
                        ),
                      ),
                      const SizedBox(width: Tokens.spaceXxs),
                      // 新建（`+ ▾`）：左半直建当前页类型，右半开托盘；**最右端**。
                      _ListNewButton(view: view),
                    ],
                  ),
          ),
        ),
        // 第二行 = **视图名 + 筛选**（筛选 2026-11-09 从工具行搬来；2026-11-21
        // 撤掉篇数 chip——平时列表滚动自感知规模，搜索时搜索框右侧已有
        // `N 条`，chip 与它重复显示同一个 `shown.length`。现在筛选紧挨视图名，
        // 它整理的就是"当前这个列表"）。皮肤与日历小按钮同款（4px 圆角方件
        // + hairline、透明底、hover 才亮，见 [FilterMenuButton]）。
        //
        // ⚠️ 行高由 [FilterMenuButton] 的热区 20 决定（不是 28）：文字 18 居中
        // 只下沉 1px，标题行不会被撑高（2026-11-17 用户定热区维持 20）。
        // 📌 bottom = [Tokens.spaceSm](8)：2026-11-15 加回。它原本就是 8，
        // 2026-11-09 为容纳热区 28 的筛选钮临时减到 0，热区降到 20 后没跟回来。
        // 加在行**外** ⇒ 标题文字的 y 不动，只是发丝下移 8。
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Tokens.spaceMd,
            0,
            Tokens.spaceMd,
            Tokens.spaceSm,
          ),
          child: Row(
            children: <Widget>[
              Text(
                _viewLabel(view),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: Bauhaus.ink(b),
                ),
              ),
              const SizedBox(width: Tokens.spaceXs),
              // 热区 20：本行行高由它决定，28 会把标题行撑高（见组件注释）。
              // space：筛选读写本空间那份数据（2026-11-20）。
              FilterMenuButton(size: 20, space: space),
            ],
          ),
        ),
        // 头下发丝（通栏，结构线：固定头 ↔ 滚动体；非行间装饰线）。
        // 2026-11-16 改 [Bauhaus.dividerSoft]：侧栏分区线比全局发丝淡一档。
        Container(height: 1, color: Bauhaus.dividerSoft(b)),
        // 体：滚动条目 / 空态。
        Expanded(
          child: shown.isEmpty
              ? _ListEmpty(view: view, query: query)
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (BuildContext context, int i) {
                    final Object row = rows[i];
                    // 组头 = String（不可点、不进焦点链，只做分段）。
                    if (row is String) {
                      return _RowHeader(
                        // key 钉在**组名**：组头随日期变化时靠它换元素，
                        // 不会把上一个组头的 State 借给新组。
                        key: ValueKey<String>('note-row-header-$row'),
                        label: row,
                        first: i == 0,
                      );
                    }
                    final Note n = row as Note;
                    return NoteListRow(
                      // key 钉在 **noteId**（2026-10-21）：`ListView.builder` 按**下标**
                      // 复用 Element，无 key 时 `_NoteRowState` 里的 hover / 键盘焦点锚
                      // 会跟着**位置**走而不是跟着笔记走——新建一篇插到最前，所有行下移
                      // 一格，锚点就错配到别的笔记上。与网格卡片 `_NoteCard`
                      //（`note-card-$id`）同一处理。
                      key: ValueKey<String>('note-row-${n.id}'),
                      note: n,
                      selected: n.id == selectedId,
                      active: n.id == _activeNoteId,
                      query: query,
                      anchorKey: n.id == _activeNoteId ? _activeRowKey : null,
                      onOpen: () => ref
                          .read(locateProvider.notifier)
                          .locate(noteId: n.id),
                      onDelete: () => _trash(context, ref, n),
                      onToggleFavorite: () =>
                          ref.read(notesProvider.notifier).togglePromoted(n),
                      onRename: (String title) =>
                          unawaited(ref.read(notesProvider.notifier).saveTitle(n.id, title)),
                      // 归组（2026-11-29）：右键 / 「···」→「分组 ▸」。
                      // 单选语义只在 [_toggleGroup] 写一遍。
                      groups: groups,
                      onToggleGroup: (String g) =>
                          unawaited(_toggleGroup(n, g)),
                      onCreateGroup: () =>
                          unawaited(_createGroupAndAssign(n)),
                      // ↑/↓：读当前顺序 + 选中，算上/下一篇，走 [LocateNotifier.preview]
                      // （静默选中、**不入历史**，不刷爆前进/后退栈）。选中行自己在
                      // didUpdateWidget 里滚入视野 + 接管焦点（焦点锚跟着选中走）。
                      onNavigate: (int delta) {
                        final String? cur = ref.read(selectedNoteIdProvider);
                        final int i = cur == null
                            ? -1
                            : items.indexWhere((Note n) => n.id == cur);
                        final int target = i < 0
                            ? (delta > 0 ? 0 : items.length - 1)
                            : (i + delta).clamp(0, items.length - 1);
                        if (target == i) return;
                        ref
                            .read(locateProvider.notifier)
                            .preview(noteId: items[target].id);
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 删除 = 软删进**全局回收站**（30 天后自动彻底删除）。
  Future<void> _trash(BuildContext context, WidgetRef ref, Note note) async {
    final bool ok = await showStreamConfirm(
      context: context,
      title: '移入回收站',
      message: '将「${noteDisplayTitle(note)}」移入回收站？30 天后自动彻底删除。',
      confirmLabel: '移入回收站',
    );
    if (!ok) return;
    await ref.read(notesProvider.notifier).trashNote(note.id);
  }

  /// 点了一个组名：**已经在里面 ⇒ 取消**（摘掉组名），否则归到它。
  ///
  /// 单选由 [NotesNotifier.setNoteGroup] 保证（先摘掉所有旧组名再挂新的），
  /// 所以这里只判断"是 toggle 还是要换组"这一件事。
  Future<void> _toggleGroup(Note note, String name) async {
    final bool inside = note.tags.contains(name);
    await ref
        .read(notesProvider.notifier)
        .setNoteGroup(note.id, inside ? null : name);
  }

  /// 子菜单末尾的「+ 新建分组…」：就地建组并把这行归进去。
  ///
  /// 组名与标签共用命名空间，所以连"重名"都不算错误——[CustomCategoriesNotifier.add]
  /// 拒绝重名只是说不必再记一次名单，归入动作照做（内置三项同理）。
  Future<void> _createGroupAndAssign(Note note) async {
    final String? input = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => const _NewGroupDialog(),
    );
    final String name = (input ?? '').trim();
    if (name.isEmpty) return;
    ref.read(customCategoriesProvider.notifier).add(name);
    await ref.read(notesProvider.notifier).setNoteGroup(note.id, name);
  }
}

/// 「新建分组」的小弹窗（列表条目菜单 → 分组 ▸ → 新建分组…）。
///
/// 与日历左列那个「+」就地输入框是**同一个语义**，只是入口在菜单里、没有
/// 常驻位置可以展开，所以用弹窗。空名直接禁用确认键（不让用户按了才被拒）。
class _NewGroupDialog extends StatefulWidget {
  const _NewGroupDialog();

  @override
  State<_NewGroupDialog> createState() => _NewGroupDialogState();
}

class _NewGroupDialogState extends State<_NewGroupDialog> {
  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final String name = _input.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新建分组'),
      content: TextField(
        controller: _input,
        autofocus: true,
        decoration: const InputDecoration(hintText: '分组名'),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          // 空名禁用：分组名不能是空白（与日历左列「+」同一条校验）。
          onPressed: _input.text.trim().isEmpty ? null : _submit,
          child: const Text('新建'),
        ),
      ],
    );
  }
}

/// 把 [text] 里每一处命中 [query] 的片段切成 span：普通段用 [base]、命中段用
/// [hit]。大小写不敏感（中文不受影响）；[query] 为空 ⇒ 单段原文。
List<InlineSpan> _highlightSpans(
  String text,
  String query,
  TextStyle base,
  TextStyle hit,
) {
  final String q = query.trim();
  if (q.isEmpty) {
    return <InlineSpan>[TextSpan(text: text, style: base)];
  }
  final String lowerText = text.toLowerCase();
  final String lowerQuery = q.toLowerCase();
  final List<InlineSpan> spans = <InlineSpan>[];
  int start = 0;
  int at = lowerText.indexOf(lowerQuery);
  while (at >= 0) {
    if (at > start) {
      spans.add(TextSpan(text: text.substring(start, at), style: base));
    }
    spans.add(TextSpan(text: text.substring(at, at + q.length), style: hit));
    start = at + q.length;
    at = lowerText.indexOf(lowerQuery, start);
  }
  if (start < text.length) {
    spans.add(TextSpan(text: text.substring(start), style: base));
  }
  if (spans.isEmpty) {
    spans.add(TextSpan(text: text, style: base));
  }
  return spans;
}

String _viewLabel(HomeView v) => switch (v) {
  HomeView.timeline => '灵感',
  HomeView.all => '全部',
  HomeView.notes => '笔记',
  HomeView.canvas => '画布',
  HomeView.calendar => '日历',
  HomeView.favorites => '收藏',
};

/// 列表内的**日期组头**（今天 / 昨天 / `12 月 31 日`）：一句 labelSmall，左对齐
/// 行文字左缘（= 行的 horizontal padding），不可点、不进焦点链。
///
/// 读法沿用灵感页的日期组头（`stream_view._DayHeader`）：时间信息由组头承担，
/// 行内不再重复（2026-10-21 用户定，方案 A）。
class _RowHeader extends StatelessWidget {
  const _RowHeader({super.key, required this.label, this.first = false});

  final String label;

  /// 是不是**列表第一组**：第一组紧贴表头分界线，顶距收成 `spaceSm`；
  /// 其余组之间要拉开段落感，用 `spaceLg`（2026-10-21 用户定）。
  final bool first;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Tokens.spaceMd,
        first ? Tokens.spaceSm : Tokens.spaceLg,
        Tokens.spaceMd,
        Tokens.spaceXs,
      ),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: Bauhaus.inkMuted(theme.brightness),
            letterSpacing: 1,
          ),
        ),
      ),
    );
  }
}

/// 托盘宽（180：容得下最长的一条「导入 Markdown…」）。
const double _kTrayWidth = 180;

/// 列表头的**新建分半钮**（2026-10-21 用户定，复刻 ima 的 `+ ▾`）：
/// 左半 `+` 直建**当前页类型**（笔记页建笔记、画布页建画布），右半 `▾` 开托盘
/// （2026-11-09 起**只留导入**：新建两项与主区重复，已撤）。
///
/// 刻意**不复用** [NewNoteCapsule]：那个是"整块点击即开托盘"（轨上在用，交互已
/// 定型），这里要的是"主按钮直接建 + 箭头开托盘"两种分工。
class _ListNewButton extends ConsumerStatefulWidget {
  const _ListNewButton({required this.view});

  final HomeView view;

  @override
  ConsumerState<_ListNewButton> createState() => _ListNewButtonState();
}

class _ListNewButtonState extends ConsumerState<_ListNewButton> {
  /// 托盘开合（供箭头翻转）：`MenuAnchor` 的 onOpen / onClose 驱动。
  bool _menuOpen = false;

  @override
  Widget build(BuildContext context) {
    final Brightness b = Theme.of(context).brightness;
    final bool canvasPage = widget.view == HomeView.canvas;

    return MenuAnchor(
      style: MenuStyle(
        elevation: const WidgetStatePropertyAll<double?>(0),
        // 面板本体不涂色：真正的面由 menuChildren 里的 [AppFloatSurface] 画
        // （同 `NewNoteCapsule` 的口径，主题 surface 实色）。
        backgroundColor: const WidgetStatePropertyAll<Color?>(
          Colors.transparent,
        ),
        side: const WidgetStatePropertyAll<BorderSide?>(BorderSide.none),
        shape: WidgetStatePropertyAll<OutlinedBorder?>(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Tokens.radiusLg),
          ),
        ),
        padding: const WidgetStatePropertyAll<EdgeInsetsGeometry?>(
          EdgeInsets.zero,
        ),
        // 从箭头**正下方**向下展开（左缘对齐、顶边贴底边）——零布局位移。
        alignment: AlignmentDirectional.bottomStart,
        minimumSize: const WidgetStatePropertyAll<Size?>(Size(_kTrayWidth, 0)),
      ),
      alignmentOffset: const Offset(0, Tokens.spaceXxs),
      // ⚠️ `MenuAnchor` **不会**自动在点击 child 时开菜单（官方用法就是按钮的
      // `onPressed` 里自己 `controller.open()`）。所以箭头必须拿到 builder 里的
      // 控制器、自己 toggle——只挂个装饰性箭头会"点了没反应"。
      onOpen: () => setState(() => _menuOpen = true),
      onClose: () => setState(() => _menuOpen = false),
      builder: (BuildContext context, MenuController controller, Widget? _) =>
          AppSplitIconButton(
            // 左半 = 直接新建（当前页类型）；右半 = 开托盘。两半同属一枚
            // 控件外壳，整块亮 + 当前半再加深（2026-11-09 方案 A）。
            // 2026-11-09 用户定：tooltip 统一「新建」，两页不再写死类型——
            // 按钮本来就是"建当前页类型"，画布页也不必重复提示。
            primaryTooltip: '新建',
            // 列表顶新建钮 2026-10-28 换 Fluent `tab-add`（32 档 Light，
            // 用户指定）：标签页 + 圆形加号，与搜索 / 筛选同属 Fluent 家族。
            primaryIcon: CustomIcons.tabAdd(size: Tokens.iconSm),
            onPrimary: () => unawaited(
              runCommandById(ref, canvasPage ? 'canvas.new' : 'note.new'),
            ),
            // 菜单开着时三角上翻 + 整块保持激活底色（"这是个下拉"的线索）。
            // 8px 实心三角：只当角标，不再是一枚"图标"（[Tokens.iconMicro]）。
            secondaryTooltip: '更多',
            secondaryIcon: _menuOpen
                ? CustomIcons.caretUp(size: Tokens.iconMicro)
                : CustomIcons.caretDown(size: Tokens.iconMicro),
            secondaryActive: _menuOpen,
            onSecondary: () {
              if (_menuOpen) {
                controller.close();
              } else {
                controller.open();
              }
            },
          ),
      // 2026-11-09 用户定：托盘**只保留导入**。「新建笔记 / 新建画布」由主区
      // 「＋」按当前页类型直接建（画布页建画布），菜单里再列两遍是重复入口；
      // 两项与它们之间的发丝分隔线一并撤掉。
      menuChildren: <Widget>[
        AppFloatSurface(
          color: Bauhaus.surface(b),
          borderRadius: BorderRadius.circular(Tokens.radiusLg),
          width: _kTrayWidth,
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 导入 = **新建**（不覆盖）：md 走 appflowy 的 md 解析器、
              // 画布走 bundle 还原，两条链路都落在 importNote 上。
              // ⚠️ 托盘行**不放快捷键提示**：180 宽放"图标 + 标签 +
              // Ctrl+Shift+N" 会溢出 52px（实测）。键位由命令面板 / 设置
              // 里的键位表负责，这里只给动作本身。
              _TrayTile(
                icon: tabler.Download(
                  height: Tokens.iconMdSm,
                  width: Tokens.iconMdSm,
                  strokeWidth: Tokens.iconStroke,
                  colorFilter: ui.ColorFilter.mode(
                    Bauhaus.ink(b),
                    ui.BlendMode.srcIn,
                  ),
                ),
                label: canvasPage ? '导入画布文件…' : '导入 Markdown…',
                onTap: () => unawaited(_runImport(ref, canvasPage)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 跑导入并把结果接到定位 / 报错上。
  Future<void> _runImport(WidgetRef ref, bool canvasPage) async {
    final NotesNotifier notes = ref.read(notesProvider.notifier);
    final ImportOutcome outcome = canvasPage
        ? await importCanvasNote(notes, media: ref.read(mediaResolverProvider))
        : await importMarkdownNote(notes);
    if (!mounted) return;
    final String? error = outcome.error;
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    final Note? note = outcome.note;
    if (note == null) return; // 用户取消
    // 建完就打开（带焦点：导入就是为了接着看 / 改）。
    ref.read(locateProvider.notifier).locate(noteId: note.id, focus: true);
  }
}

/// 托盘里的一行：图标 + 标签，36 高，hover 铺底。
///
/// 标签走 `Expanded` + 省略号：托盘宽 180，**任何**标签都不许把行撑溢出
/// （"导入 Markdown…" 差 5px 就溢出过一次）。
class _TrayTile extends StatefulWidget {
  const _TrayTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_TrayTile> createState() => _TrayTileState();
}

class _TrayTileState extends State<_TrayTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness b = theme.brightness;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 36,
          margin: const EdgeInsets.symmetric(horizontal: Tokens.spaceXxs),
          padding: const EdgeInsets.symmetric(horizontal: Tokens.spaceSm),
          decoration: BoxDecoration(
            color: _hover ? AppTheme.hoverOverlay(b) : Colors.transparent,
            borderRadius: BorderRadius.circular(Tokens.radiusSm),
          ),
          child: Row(
            children: <Widget>[
              widget.icon,
              const SizedBox(width: Tokens.spaceSm),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Bauhaus.ink(b),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 页内搜索框（2026-10-21）：点 ⌕ 后**整行替换**工具钮（ima 同款）。
///
/// 32 高、1px 发丝边、左放大镜、右**常驻**收起钮；Esc / 点外部收起并清词。
/// 过滤逻辑在 [_NoteListColumnState]（标题 + 摘要内存过滤），本件只管输入。
class _ListSearchField extends StatelessWidget {
  const _ListSearchField({
    super.key,
    required this.hint,
    required this.controller,
    required this.focusNode,
    required this.onClose,
    required this.resultCount,
  });

  final String hint;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onClose;

  /// 当前命中条数（显示在输入框右侧、收起钮左边）。
  final int resultCount;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness b = theme.brightness;
    final Color line = Bauhaus.line(b);
    final Widget magnifier = IconTheme(
      data: IconThemeData(color: Bauhaus.inkMuted(b), size: Tokens.iconMdSm),
      // 列表顶工具行 2026-10-25 换 Fluent（仅此行，见 [CustomIcons]）。
      child: CustomIcons.search(size: Tokens.iconSm),
    );
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): onClose,
      },
      child: Container(
        height: Tokens.headerActionSize,
        padding: const EdgeInsets.symmetric(horizontal: Tokens.spaceSm),
        decoration: BoxDecoration(
          color: Bauhaus.surface(b),
          borderRadius: BorderRadius.circular(Tokens.radiusMd),
          border: Border.all(color: line),
        ),
        child: Row(
          children: <Widget>[
            magnifier,
            const SizedBox(width: Tokens.spaceXs),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                cursorColor: theme.colorScheme.primary,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Bauhaus.ink(b),
                ),
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  hintText: hint,
                  hintStyle: theme.textTheme.bodySmall?.copyWith(
                    color: Bauhaus.inkMuted(b),
                  ),
                  // 四个状态全置空：主题的 inputDecorationTheme 有描边框
                  // （表单场景），只写 border 会被 enabledBorder 盖掉。
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                ),
              ),
            ),
            // 命中计数（2026-10-28）：恒显——0 条也是信息（配下方空态）。
            const SizedBox(width: Tokens.spaceXs),
            Text(
              '$resultCount 条',
              style: theme.textTheme.labelSmall?.copyWith(
                color: Bauhaus.inkMuted(b),
              ),
            ),
            // 收起钮**常驻**（2026-10-28 用户实报"点开后关不掉"）：不输入词时
            // 也必须留一个可见的关闭入口——"点外部即关"只是兜底，可见入口是主路。
            Tooltip(
              message: '关闭搜索',
              child: GestureDetector(
                onTap: onClose,
                child: IconTheme(
                  data: IconThemeData(
                    color: Bauhaus.inkMuted(b),
                    size: Tokens.iconMdSm,
                  ),
                  // 列表顶工具行 2026-10-25 换 Fluent（仅此行，见 [CustomIcons]）。
                  child: CustomIcons.x(size: Tokens.iconSm),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 列表列空态（当前视图 / 筛选下没有笔记）。
class _ListEmpty extends StatelessWidget {
  const _ListEmpty({required this.view, this.query = ''});

  final HomeView view;

  /// 页内搜索的查询词（非空 ⇒ 空态说"没有匹配"，不说"还没有"）。
  final String query;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness b = theme.brightness;
    final String text = query.isNotEmpty
        ? '没有匹配「$query」'
        : switch (view) {
            HomeView.favorites => '还没有收藏的笔记',
            HomeView.notes => '还没有笔记',
            HomeView.canvas => '还没有画布',
            _ => '这个视图还没有笔记',
          };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Tokens.spaceLg),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: Bauhaus.inkMuted(b),
          ),
        ),
      ),
    );
  }
}

/// **单行笔记**（公共件，2026-11-26 从 `_NoteRow` 提出来）：标题（1 行 w600
/// 浓墨）+ 摘要（2 行 w400 淡墨）/ **画布行改为 72px 整图鸟瞰** + 右对齐相对时间。
/// **行首不放 kind 图标**（2026-10-21 用户定），**删除走右键菜单**（同日定，行内
/// 不再有垃圾桶按钮——常驻的时间 + 桶把右缘占成一条竖列，视觉很重）。
/// 选中 / hover 底与 60 轨同口径（选中 = hover 2×）。
///
/// 两个消费方：
/// - [NoteListColumn]：`全部 / 笔记 / 画布 / 收藏` 视图的列表列（全参数）；
/// - `CalendarListColumn`（`home_hub.dart`）：日历左列"选中日篇目"，
///   **只传 note / onOpen** ⇒ 不显示「···」、不响应右键、↑/↓ 不接管
///   （日历页只读，2026-11-26 用户定）。两者列宽同为 240（216 可用），
///   所以形态天然一致，画布行同样带鸟瞰。
///
/// ## 条目菜单里的「分组 ▸」（2026-11-29 用户定）
///
/// 归组的入口就放在这里：右键 / 「···」→ **分组**（hover 即展开子菜单）→
/// 点一个组名即归入该组（**单选**：父层先摘掉所有旧组名再挂新的）。
/// 所以菜单用的是 [MenuAnchor] + [SubmenuButton] 而不是 `showMenu` 的
/// [PopupMenuItem]——后者弹不出 hover 子菜单（`PopupMenuItem` 没有 submenu，
/// 只能再点一次开第二层）。
class NoteListRow extends StatefulWidget {
  const NoteListRow({
    super.key,
    required this.note,
    required this.onOpen,
    this.selected = false,
    this.active = false,
    this.query = '',
    this.onNavigate,
    this.onDelete,
    this.onToggleFavorite,
    this.onRename,
    this.groups = const <String>[],
    this.onToggleGroup,
    this.onCreateGroup,
    this.anchorKey,
  });

  final Note note;
  final bool selected;

  /// 键盘导航的高亮行（搜索态）。与 [selected]（真正打开的笔记）是两回事：
  /// 高亮只表示"↑/↓ 移到了这行"，按 Enter 才打开。
  final bool active;

  /// 搜索词（非空 ⇒ 标题 / 摘要里高亮命中片段）。
  final String query;

  /// 高亮行的滚动锚（只有当前高亮那行为非空，用于滚进视口）。
  final Key? anchorKey;

  final VoidCallback onOpen;

  /// ↑/↓ 由本行方向键快捷键触发，回调给父列切上/下一篇（父才知道全局顺序）。
  /// `null` ⇒ 不接管方向键（日历只读列表用）。
  final ValueChanged<int>? onNavigate;

  /// 行内「删除」（软删进全局回收站）。
  final VoidCallback? onDelete;

  /// 收藏 / 取消收藏（`Note.promotedAt` 非空 = 已收藏；收藏项在列表置顶，
  /// 见 `NoteStore.allNotes` 的 ORDER BY）。
  final VoidCallback? onToggleFavorite;

  /// 就地改名（双击标题 / 右键「重命名」→ TextField → 提交，父层落库）。
  final ValueChanged<String>? onRename;

  /// 分组名单（内置三项 + 用户自建）。空 ⇒ 菜单里不出「分组 ▸」。
  /// 顺序 = 日历左列那套「最近使用 → 条数 → 名称」，两处口径一致。
  final List<String> groups;

  /// 点了一个组名：**父层**按"点当前组 = 取消，点别的 = 归到它"处理
  /// （单选逻辑只在父层写一遍，行不做判断）。
  final ValueChanged<String>? onToggleGroup;

  /// 子菜单末尾的「+ 新建分组…」（就地建组并归入）。
  final VoidCallback? onCreateGroup;

  /// 没有任何条目动作 ⇒ 本行**没有菜单**（「···」不出现、右键不响应）。
  bool get _hasMenu =>
      onDelete != null ||
      onToggleFavorite != null ||
      onToggleGroup != null ||
      onRename != null;

  @override
  State<NoteListRow> createState() => _NoteListRowState();
}

/// ↑/↓ 的意图（带方向 delta）：行内 [SingleActivator] 快捷键映射到它，动作回调给父
/// 切上/下一篇——父才知道全局顺序，行只知道"我被按了"。
class _RowNavIntent extends Intent {
  const _RowNavIntent(this.delta);
  final int delta;
}

class _NoteListRowState extends State<NoteListRow> {
  bool _hover = false;

  /// 本行的条目菜单是否正开着（2026-11-20 修 bug：点「···」后鼠标移向菜单时
  /// `onExit` 把 [_hover] 置 false ⇒ 悬浮底色消失）。菜单开着 ⇒ 行保持 hover 底色，
  /// 与移动端 `NoteListView._menuOpen` 同一先例。
  bool _menuOpen = false;
  final FocusNode _focus = FocusNode();

  // 就地改名（2026-12-10）：双击标题 / 右键「重命名」进编辑态，
  // 提交走父层 onRename（notesProvider.saveTitle，含文件名镜像）。
  bool _renaming = false;
  final TextEditingController _renameController = TextEditingController();
  final FocusNode _renameFocus = FocusNode();
  DateTime? _lastTapAt;

  /// 条目菜单的控制器（[MenuAnchor] 自己建的那枚也行，但右键要"在指针处开"，
  /// 必须由外部调 `open(position:)` ⇒ 自己持有一枚）。
  final MenuController _menu = MenuController();

  /// 菜单面板内距对齐 `PopupMenu`（默认 `EdgeInsets.all(8)` 会整体右移 8，
  /// 与本应用其它右键菜单差一档）。底色 / 描边 / 圆角 / 投影来自 `menuTheme`。
  static const MenuStyle _menuStyle = MenuStyle(
    padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
      EdgeInsets.symmetric(vertical: Tokens.spaceSm),
    ),
  );

  @override
  void initState() {
    super.initState();
    _renameFocus.addListener(_onRenameFocusChanged);
  }

  void _onRenameFocusChanged() {
    if (!_renameFocus.hasFocus && _renaming) _commitRename();
  }

  @override
  void dispose() {
    _renameFocus.removeListener(_onRenameFocusChanged);
    _renameFocus.dispose();
    _renameController.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startRename() {
    if (widget.onRename == null) return;
    final String title = widget.note.title;
    _renameController
      ..text = title
      ..selection = TextSelection(baseOffset: 0, extentOffset: title.length);
    if (mounted) setState(() => _renaming = true);
    // 菜单刚 pop、焦点还在路由上 ⇒ 帧末再抢焦点（同旧 HubNav 先例）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _renameFocus.requestFocus();
    });
  }

  void _commitRename() {
    final String value = _renameController.text.trim();
    if (mounted) setState(() => _renaming = false);
    if (value.isNotEmpty && value != widget.note.title && widget.onRename != null) {
      widget.onRename!(value);
    }
  }

  void _handleTap() {
    if (_renaming) return;
    final DateTime now = DateTime.now();
    if (_lastTapAt != null &&
        now.difference(_lastTapAt!) < Tokens.durationNormal) {
      _lastTapAt = null;
      _startRename();
      return;
    }
    _lastTapAt = now;
    widget.onOpen();
  }

  @override
  void didUpdateWidget(NoteListRow old) {
    super.didUpdateWidget(old);
    // 被选中（点开 / ↑↓ 预览切到这篇）⇒ 帧末把自己滚进视野 + 接管焦点。这样 ↑/↓ 的
    // "键盘锚"始终跟着选中行走，连续按不会断；只抢**行**的焦点、不抢编辑器（locate
    // 不带 focus）。放 post-frame：didUpdateWidget 在 build 期，布局还没定。
    // ⚠️ 只在**有 ↑/↓ 导航**（笔记列）时才接管焦点：日历那种只读列表传
    // `onNavigate: null`，抢焦点没有收益，还会把焦点从右侧编辑器拿走
    //（2026-11-26 公共化时补的隔离）。
    if (widget.selected && !old.selected && widget.onNavigate != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _revealIfNeeded();
        _focus.requestFocus();
      });
    }
  }

  /// **只在看不见时**才滚动（2026-10-21 用户定：点一下就"置顶"太跳）。
  ///
  /// 此前直接调 `Scrollable.ensureVisible`：它默认 `alignment: 0.0`，会把目标行
  /// 对齐到视口**顶端** —— 于是点一行**当前就可见**的笔记，整列也会猛地滚到顶
  ///（用户读作"点击后这一条被置顶了"）。这里先量：整行已在视口内就一动不动，
  /// 只有键盘 ↑/↓ 走到折叠区外时才滚。
  void _revealIfNeeded() {
    final ScrollableState? scrollable = Scrollable.maybeOf(context);
    final RenderObject? box = context.findRenderObject();
    if (scrollable == null || box is! RenderBox || !box.hasSize) return;
    // 2026-11-21 bug：原用 `viewport.getOffsetToReveal(box, 0/1)` 判"整行可见"，
    // 但本行（RenderMouseRegion + FocusableActionDetector + Stack 多层包裹）上它
    // 返回**倒置**偏移（alignTop 262 / alignBottom −515）⇒ 键盘 ↓ 判成"已可见"
    // 从不滚，蓝框走出视口；点可见行又滚过头。改用**全局矩形**与视口矩形直接比：
    // 两矩形都在同一全局坐标系，不依赖 getOffsetToReveal 的锚点推导。
    final Rect rowRect = box.localToGlobal(Offset.zero) & box.size;
    final RenderBox scrollBox =
        scrollable.context.findRenderObject()! as RenderBox;
    final Rect viewRect = scrollBox.localToGlobal(Offset.zero) & scrollBox.size;
    if (rowRect.top >= viewRect.top && rowRect.bottom <= viewRect.bottom) {
      return; // 整行已在视口内：点可见行不该滚（2026-10-21 用户定）
    }

    // 2026-11-21 bug（用户实报"按住 ↑ 会在中间停住、按不动"）：原来带
    // `durationFast`(150ms) 动画，而连发 ~30ms 一次 ⇒ 每次按键都从**当前
    // 位置重启**动画，滚动只爬了几毫秒就被打断，选中却已前进一步 ⇒ 目标行
    // 迅速甩出视口、蓝框消失，读作"卡住"。改为**即时对齐**（duration 0，
    // 无动画可打断）+ **最小滚动**（哪条边越界就贴哪条边，不做"置顶"大跳）。
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: rowRect.top < viewRect.top
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  /// 条目菜单（右键 / 「···」）：收藏 / **分组 ▸** / 删除。
  ///
  /// 2026-11-29 从 `showMenu` 迁到 [MenuAnchor]：分组要**鼠标一放就展开**的
  /// 子菜单，`PopupMenuItem` 没有 submenu 槽位（只能再点一次开第二层）。
  /// 位置仍锚在指针处——`MenuController.open(position:)` 收的是**相对本组件
  /// 的局部坐标**，所以右键拿到的全局点要先 `globalToLocal`。
  void _openMenu(Offset globalPosition) {
    // 无动作（日历只读行）⇒ 根本不该弹菜单。
    if (!widget._hasMenu) return;
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    _menu.open(position: box.globalToLocal(globalPosition));
  }

  /// 本行当前所在的分组名（单选 ⇒ 最多一个；历史数据里有多个时取第一个）。
  String? _currentGroup() {
    for (final String g in widget.groups) {
      if (widget.note.tags.contains(g)) return g;
    }
    return null;
  }

  /// 条目菜单的项。`MenuStyle`（底色 / 描边 / 圆角 / 投影）来自 `menuTheme`，
  /// 这里只把内距对齐 `PopupMenuItem`（M3 的 `MenuItemButton` 默认 12，差 4）。
  List<Widget> _menuChildren(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool promoted = widget.note.promotedAt != null;
    final String? current = _currentGroup();
    const ButtonStyle itemStyle = ButtonStyle(
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: Tokens.spaceLg),
      ),
    );

    return <Widget>[
      // 重命名（2026-12-10 用户定）：标题就地可编辑，双击同入口。
      if (widget.onRename != null)
        MenuItemButton(
          style: itemStyle,
          onPressed: _startRename,
          leadingIcon: const tabler.Pencil(
            height: Tokens.iconSm,
            width: Tokens.iconSm,
            strokeWidth: Tokens.iconStroke,
          ),
          child: const Text('重命名'),
        ),
      if (widget.onRename != null && widget.onToggleFavorite != null)
        const Divider(height: 1),
      // 收藏 / 取消收藏（2026-11-20 用户定）：与移动端 `NoteListView._openMenu`
      // 同款。收藏项列表置顶（promoted_at，见 NoteStore.allNotes）。
      if (widget.onToggleFavorite != null)
        MenuItemButton(
          style: itemStyle,
          onPressed: widget.onToggleFavorite,
          leadingIcon: promoted
              ? const tabler.StarFilled(
                  height: Tokens.iconSm,
                  width: Tokens.iconSm,
                  strokeWidth: Tokens.iconStroke,
                )
              : const tabler.Star(
                  height: Tokens.iconSm,
                  width: Tokens.iconSm,
                  strokeWidth: Tokens.iconStroke,
                ),
          child: Text(promoted ? '取消收藏' : '收藏'),
        ),
      // 分组：hover 即展开（[SubmenuButton] 自带 `hoverOpenDelay: Duration.zero`
      // 的指针监听）。当前组打勾；**再点当前组 = 取消**（父层按 toggle 处理）。
      if (widget.onToggleGroup != null && widget.groups.isNotEmpty)
        SubmenuButton(
          style: itemStyle,
          menuStyle: _menuStyle,
          leadingIcon: const tabler.Folder(
            height: Tokens.iconSm,
            width: Tokens.iconSm,
            strokeWidth: Tokens.iconStroke,
          ),
          menuChildren: <Widget>[
            for (final String g in widget.groups)
              MenuItemButton(
                style: itemStyle,
                onPressed: () => widget.onToggleGroup!(g),
                // 打勾位常驻同宽（否则整列文字会跟着勾左右跳）。
                leadingIcon: SizedBox.square(
                  dimension: Tokens.iconSm,
                  child: g == current
                      ? const tabler.Check(
                          height: Tokens.iconSm,
                          width: Tokens.iconSm,
                          strokeWidth: Tokens.iconStroke,
                        )
                      : null,
                ),
                child: Text(g),
              ),
            if (widget.onCreateGroup != null) ...<Widget>[
              const Divider(height: 1),
              MenuItemButton(
                style: itemStyle,
                onPressed: widget.onCreateGroup,
                leadingIcon: const tabler.Plus(
                  height: Tokens.iconSm,
                  width: Tokens.iconSm,
                  strokeWidth: Tokens.iconStroke,
                ),
                child: const Text('新建分组…'),
              ),
            ],
          ],
          child: const Text('分组'),
        ),
      if (widget.onDelete != null)
        MenuItemButton(
          style: itemStyle,
          onPressed: widget.onDelete,
          leadingIcon: tabler.Trash(
            height: Tokens.iconSm,
            width: Tokens.iconSm,
            strokeWidth: Tokens.iconStroke,
            color: scheme.error,
          ),
          child: Text('删除', style: TextStyle(color: scheme.error)),
        ),
    ];
  }

  /// 「···」按钮的锚点（菜单贴在按钮下弹出）。
  final GlobalKey _moreKey = GlobalKey();

  /// 点「···」→ 在按钮处弹条目菜单（与右键同一 [_openMenu]）。
  void _openMenuAtButton() {
    final RenderBox? box =
        _moreKey.currentContext?.findRenderObject() as RenderBox?;
    final Offset pos =
        box?.localToGlobal(box.size.bottomRight(Offset.zero)) ?? Offset.zero;
    _openMenu(pos);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Brightness b = theme.brightness;
    final Note n = widget.note;
    final bool selected = widget.selected;
    // 选中底 = hover 的 2×（与 60 轨 [_RailButton] 同口径，2026-10-21 用户定）。

    final Color selectedBg = b == Brightness.dark
        ? Colors.white.withValues(alpha: 0.12)
        : scheme.onSurface.withValues(alpha: 0.08);
    // 键盘高亮：介于 hover 与 selected 之间 —— 与"已打开"的选中态可区分。
    final Color activeBg = b == Brightness.dark
        ? Colors.white.withValues(alpha: 0.07)
        : scheme.onSurface.withValues(alpha: 0.05);
    final Color bg = selected
        ? selectedBg
        : (widget.active
              ? activeBg
              // 菜单开着也算 hover（2026-11-20 修 bug）：点「···」后鼠标移向菜单
              // 时 onExit 会置 _hover=false，靠 _menuOpen 保住底色 ⇒ 知道点到哪行。
              : (_hover || _menuOpen
                    ? AppTheme.hoverOverlay(b)
                    : Colors.transparent));

    final String title = noteDisplayTitle(n);
    final String summary = n.summary.trim();

    // 搜索命中片段：普通段沿用原样式，命中段用主色 + 加粗（只给命中的那截
    // 上色，Apple Notes 同款）。
    final TextStyle titleStyle =
        theme.textTheme.bodyMedium?.copyWith(
          color: Bauhaus.ink(b),
          fontWeight: FontWeight.w600,
        ) ??
        const TextStyle();
    final TextStyle summaryStyle =
        theme.textTheme.bodySmall?.copyWith(color: Bauhaus.inkMuted(b)) ??
        const TextStyle();
    final TextStyle hitStyle = titleStyle.copyWith(
      color: scheme.primary,
      fontWeight: FontWeight.w700,
    );

    // 无搜索词时保持普通 [Text]（`data` 可用——现有测试与 a11y 都按 `Text.data`
    // 认行）；只有带词才切 `Text.rich` 做命中高亮。
    // 外层 Padding 常驻避让「更多」钮（见 [_kMoreHorizontalReserve]）——Text
    // 本身不变，find.text 仍命中；只是可用宽收 20，截断发生在按钮左缘。
    // 右侧预留只在**真有「···」**时才留：日历只读行没有按钮，白留 17px 会让
    // 标题无谓变短（2026-11-26 公共化时补的隔离）。
    Widget rich(String text, int maxLines, TextStyle base) => Padding(
      padding: EdgeInsets.only(
        right: widget._hasMenu ? _kMoreHorizontalReserve : 0,
      ),
      child: widget.query.isEmpty
          ? Text(
              text,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: base,
            )
          : Text.rich(
              TextSpan(
                children: _highlightSpans(text, widget.query, base, hitStyle),
              ),
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
            ),
    );

    // 行本体。菜单（[MenuAnchor]）包在**最外层**、行本体放 builder 里：
    // 右键在指针处开、子菜单 hover 展开，都由这一层负责。
    final Widget body = MouseRegion(
      onEnter: (_) {
        if (!_hover) setState(() => _hover = true);
      },
      onExit: (_) {
        if (_hover) setState(() => _hover = false);
      },
      child: FocusableActionDetector(
        focusNode: _focus,
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.arrowDown): _RowNavIntent(1),
          SingleActivator(LogicalKeyboardKey.arrowUp): _RowNavIntent(-1),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<Intent>(
            onInvoke: (_) {
              widget.onOpen();
              return null;
            },
          ),
          _RowNavIntent: CallbackAction<_RowNavIntent>(
            onInvoke: (_RowNavIntent intent) {
              widget.onNavigate?.call(intent.delta);
              return null;
            },
          ),
        },
        child: Semantics(
          button: true,
          enabled: true,
          selected: selected,
          // 标签 = 显示标题（屏幕阅读器 / 焦点顺序测试靠它认行）。
          label: title,
          // 2026-11-21：4px 内缩移到 FocusRing **外**。原实现把它放在环的内层
          // Container(margin) 上 ⇒ 环画在整宽、背景内缩 4 ⇒ 环比背景宽 8px。
          // 移到外面后环与背景同宽同高，文字左缘不变。
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tokens.spaceXs),
            child: FocusRing(
              focusNode: _focus,
              // 环只给**键盘**（2026-10-21 用户定）——鼠标点行也会抢焦点
              //（为了 ↑/↓ 的键盘锚），环若跟着焦点走就会被误读成选中态。
              keyboardOnly: true,
              borderRadius: Bauhaus.radius,
              child: GestureDetector(
                onTap: _renaming ? null : () {
                  // 点行即把键盘锚放到这行：紧接着按 ↑/↓ 能继续在列表里走。
                  _focus.requestFocus();
                  _handleTap();
                },
                // 右键（2026-10-21 用户定）：删除从行内挪进**条目菜单**——入口与
                // 样式对齐左侧旧列表 `NoteListView`（指针处弹出、危险项红字）。
                // 无动作的行（日历只读）不响应右键 —— 弹一个空菜单还不如不弹。
                onSecondaryTapDown: widget._hasMenu && !_renaming
                    ? (TapDownDetails d) => _openMenu(d.globalPosition)
                    : null,
                child: Container(
                  // 键盘高亮行挂锚（滚进视口用）；其余行为 null。
                  key: widget.anchorKey,
                  // 4px 内缩已移到 FocusRing 外的 Padding（2026-11-21）——这里不再
                  // margin，环与背景盒同宽；文字左缘仍由外层 Padding 保证不动。
                  // 按钮层与内容层平级（2026-11-20 重定方案）：原方案把按钮塞在
                  // **带 padding 的 Container 内**的 Stack 里 ⇒ `top:0` 从内容区
                  // 起算，被 12px 上内距推下去（用户实报"位置偏下"）。改为外层
                  // Stack：内容层保留原 padding，按钮相对**整个行块**定位，落进
                  // "标题到行顶"那段留白，既不上移过头也不压摘要。
                  child: Stack(
                    children: <Widget>[
                      Container(
                        // Stack 给的是 loose 约束 ⇒ 不写 width 就只包住文字，
                        // 行体空白处点不中（原结构 Container 直接吃紧约束，无此问题）。
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: Tokens.spaceMd - Tokens.spaceXs,
                          // 2026-11-21 用户定：上下都收到 4（spaceXs）——标题贴行顶
                          // 更紧凑。按钮在 top:4/right:4、24 热区，标题被它包在
                          // 垂直区间里（8 或 4 都遮）⇒ 关键在**水平**避让：
                          // rich() 右侧预留按钮宽 + 右偏 − 内容右内距，ellipsis
                          // 在按钮左缘前截断，常驻不等 hover 才跳。
                          vertical: Tokens.spaceXs,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: Bauhaus.radius,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            // 就地改名（双击 / 右键重命名）：用裸 [EditableText]
                            // 而非 TextField——后者带 InputDecorator，即便 border=none
                            // 仍会在 focus 时画蓝框/底色（用户实报"输入框感"）。
                            // EditableText 只有文字 + 光标，看起来就是普通标题在原地
                            // 被编辑（Figma / Finder / Notion 的 rename 形态）。
                            // 提交走 onEditingComplete + 焦点丢失（_onRenameFocusChanged）。
                            if (_renaming)
                              EditableText(
                                controller: _renameController,
                                focusNode: _renameFocus,
                                style: titleStyle,
                                cursorColor: Bauhaus.ink(b),
                                backgroundCursorColor: Bauhaus.ink(b).withValues(alpha: 0.2),
                                selectionColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
                                selectionControls: materialTextSelectionControls,
                                onEditingComplete: _commitRename,
                              )
                            else
                              rich(title, 1, titleStyle),
                            // 2026-11-21 用户定：画布笔记在列表里显示**整图鸟瞰**
                            // （苹果无边记式总览卡），不再显示文字摘要——画布是
                            // 自由布局，摘要文字说明不了它的内容。`all` 视图里
                            // 的画布行同样生效（视觉一致）。
                            // 固定 72px：加载 / 空 / 有数据三态等高，虚拟列表不跳。
                            if (n.kind == NoteKind.canvas) ...<Widget>[
                              const SizedBox(height: Tokens.spaceXxs),
                              SizedBox(
                                height: _kCanvasOverviewHeight,
                                child: CanvasThumbnailView(noteId: n.id),
                              ),
                            ] else if (summary.isNotEmpty) ...<Widget>[
                              const SizedBox(height: Tokens.spaceXxs),
                              rich(summary, 2, summaryStyle),
                            ],
                          ],
                        ),
                      ),
                      // 「更多」按钮浮在**行块右上角**：相对外层 Stack 定位，
                      // 不参与标题/摘要布局、不撑高行高。hover 露出，点击弹条目菜单。
                      // ⚠️ 菜单开着也算可见（点按钮后鼠标移向菜单时 onExit 置
                      // _hover=false ⇒ 按钮消失，靠 _menuOpen 保住）。
                      // ⚠️ 没有动作（日历只读行）⇒ 整枚按钮不存在，标题也不必右侧避让。
                      if (widget._hasMenu)
                        Positioned(
                          // 2026-11-21：top/right 同为 1（用户定间距一致）——top 上提
                          // 3 让 24 热区中心与 18 标题中心都在 y=13；right 收到 1，
                          // 水平避让随之从 20 改 17（见 _kMoreHorizontalReserve）。
                          top: _kMoreTop,
                          right: _kMoreRight,
                          child: Visibility(
                            visible: _hover || _menuOpen,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: IconButton(
                              key: _moreKey,
                              tooltip: '更多',
                              iconSize: Tokens.iconSm,
                              // 热区 24（触达下限）：浮层不占行高，所以能比标题行高
                              // 18 大一圈、好点。
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(24),
                                maximumSize: const Size.square(24),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                // hover 底色圆角跟行背景同一档（Bauhaus.radius=10），
                                // 不再用 IconButton 默认 CircleBorder（2026-11-20 定）。
                                shape: const RoundedRectangleBorder(
                                  borderRadius: Bauhaus.radius,
                                ),
                              ),
                              icon: const tabler.Dots(
                                height: Tokens.iconSm,
                                width: Tokens.iconSm,
                                strokeWidth: Tokens.iconStroke,
                              ),
                              onPressed: _openMenuAtButton,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // 没有条目动作的行（日历只读列表）不挂菜单：多一层 [MenuAnchor] 只是白建
    // 一个 controller。
    if (!widget._hasMenu) return body;
    return MenuAnchor(
      controller: _menu,
      style: _menuStyle,
      // `_menuOpen` 跟着**真实**开合走（不再围着 showMenu 手动置位）：
      // 菜单开着的整段时间里，行保持 hover 底色 + 「···」常显。
      onOpen: () {
        if (!_menuOpen) setState(() => _menuOpen = true);
      },
      onClose: () {
        if (_menuOpen) setState(() => _menuOpen = false);
      },
      menuChildren: _menuChildren(context),
      builder: (BuildContext context, MenuController _, Widget? _) => body,
    );
  }
}
