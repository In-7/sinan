import 'dart:async';
import 'dart:ui' as ui;

import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/llm_client.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../window/window_service.dart';
import 'providers.dart';

/// **问笔记 · 常驻右栏**（[AskRail]）是本 app AI 问答的**唯一形态**。
///
/// 2026-11-14 用户定：撤掉窄窗的居中浮层。理由——宽 [Tokens.askRailWidth](340)
/// 的右栏只占窗口 47%，答案与正文同屏、引用角标点了不关面板；而 560 宽的居中
/// 浮层在 720 最低窗下盖掉 78% 且带遮罩，点引用还得先关掉自己 ⇒ 把问答最核心
/// 的"跳回原文对照"废掉了。窄窗本就是阅读优先（编辑器正文列最窄档 728，
/// 720 窗下主区已只有 660），不该再为低频 AI 切走宽度。
///
/// 现在窗口宽度 < [Tokens.askRailBreakpoint](1000) 时 [HomeScreen] 直接**禁用**
/// 问笔记入口（按钮灰掉、开关立刻复位），不弹任何浮层；拉宽后自然可用。

/// **问笔记 · 常驻右栏**（唯一形态，宽窗 ≥ [Tokens.askRailBreakpoint]）。
///
/// 与左导航同色平铺（[AppTheme.windowBackground]），只靠左侧 1px 分隔线
/// 与主区分界——它是与编辑区**并排工作**的一列，不是浮在窗口上的卡片：
/// - 头部固定（Sparkles + 标题），下面挂 [AskPanelBody]；
/// - 打开（`aiPanelOpenProvider` 变 true）即把焦点送进提问框，
///   命令 / 图标 / 快捷键三条入口都能直接打字；
/// - 焦点在栏内按 **Esc** 收起整栏（先 unfocus，避免键盘落进宽 0 的隐藏控件）；
/// - 点引用角标只跳转、**不关栏**——答案要留在屏上和原文对照。
///
/// 槽位动画与卸载策略由 `HomeScreen` 的 `_AiRailSlot` 负责
///（开合之间问答体不销毁 ⇒ 问题与答案保留）。
class AskRail extends ConsumerStatefulWidget {
  const AskRail({super.key});

  @override
  ConsumerState<AskRail> createState() => _AskRailState();
}

class _AskRailState extends ConsumerState<AskRail> {
  /// 挂在问答体上：打开时用它把焦点递进输入框（不必让 body 自己 watch 开关）。
  final GlobalKey<AskPanelBodyState> _bodyKey = GlobalKey<AskPanelBodyState>();

  void _close() {
    // 先摘焦点再收起：否则焦点留在宽度动画到 0 的输入框里，键盘事件没有可见落点。
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(aiPanelOpenProvider.notifier).close();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    // 每一次 false → true 都聚焦输入框（首帧布局完成后再要，节点才已挂上）。
    ref.listen<bool>(aiPanelOpenProvider, (bool? _, bool open) {
      if (open) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _bodyKey.currentState?.focusInput();
        });
      }
    });

    return SizedBox(
      width: Tokens.askRailWidth,
      // 底色 / 圆角 / 裁切由外壳的**浮面卡**统一给（home_screen.dart 的
      // _AiRailSlot，2026-10-09 opencode 风）：本体透明、不再画左边线——
      // 主卡与 AI 卡之间的 4px 缝隙（[Tokens.appPanelInset]，露窗口底）
      // 就是分界，不用分割线。
      child: Focus(
        // Esc 只在焦点位于本栏子树时触发（事件沿焦点祖先链冒泡到这里），
        // 不会与画布 / 编辑器的 Esc 语义相撞。
        onKeyEvent: (FocusNode _, KeyEvent event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            _close();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 头部条（2026-11-24）：行高 = headerActionSize（28）⇒ 标题中心与
            // 右上折叠钮中心**同 y**；上下留白都取 spaceXs（4/4，与折叠钮的
            // 上边距一致，2026-11-24 用户定"下边距缩到和上边距一样"）；
            // 右留白 = 折叠钮内缩 + 热区 + 一档呼吸 ⇒ 标题不钻到折叠钮底下。
            Padding(
              padding: const EdgeInsets.only(
                left: Tokens.spaceMd,
                top: Tokens.spaceXs,
                right:
                    Tokens.collapseButtonInset +
                    Tokens.headerActionSize +
                    Tokens.spaceSm,
                bottom: Tokens.spaceXs,
              ),
              child: SizedBox(
                height: Tokens.headerActionSize,
                child: Row(
                  children: <Widget>[
                    tabler.Sparkles(
                      height: Tokens.iconMdSm,
                      width: Tokens.iconMdSm,
                      strokeWidth: 1.5,
                      colorFilter: ui.ColorFilter.mode(
                        scheme.onSurfaceVariant,
                        ui.BlendMode.srcIn,
                      ),
                    ),
                    const SizedBox(width: Tokens.spaceSm),
                    Text('问笔记', style: theme.textTheme.titleSmall),
                  ],
                ),
              ),
            ),
            // 与**列表**同一条淡分割线（2026-11-24 用户定）：
            // 用 `Bauhaus.dividerSoft`（墨 7%/8%）而不是 `AppTheme.divider`
            // （outlineVariant@0.6 + 保底对比度，太重，在大面积白面上像一条框）。
            Container(
              height: 1,
              color: Bauhaus.dividerSoft(scheme.brightness),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Tokens.spaceLg,
                  Tokens.spaceMd,
                  Tokens.spaceLg,
                  Tokens.spaceLg,
                ),
                child: AskPanelBody(key: _bodyKey, fillExpanded: true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 问答体本身：答案（含引用角标）+ 错误 + 钉底的提问区。
///
/// 无头部、无遮罩、无 Esc——**宿主无关**，由 [AskRail] 挂进右栏；也可被
/// 测试独立挂载（[fillExpanded] 因此保留，独立挂载时传 true）。
/// 点引用角标只跳转、**不关栏**，答案要留在屏上和原文对照——这也是
/// 2026-11-14 撤掉居中浮层的直接原因。
class AskPanelBody extends ConsumerStatefulWidget {
  const AskPanelBody({super.key, this.fillExpanded = false});

  /// true ⇒ 答案区用 `Expanded` 占满剩余高度（右栏形态）。
  final bool fillExpanded;

  @override
  AskPanelBodyState createState() => AskPanelBodyState();
}

class AskPanelBodyState extends ConsumerState<AskPanelBody> {
  final TextEditingController _question = TextEditingController();
  late final FocusNode _focus = FocusNode(onKeyEvent: _onComposerKey);
  bool _busy = false;
  bool _canSend = false;
  Answer? _answer;
  String? _error;

  /// 发送成功的**一次性**反馈（与灵感「记下」同款方案）：按钮绿勾
  /// [Tokens.durationFeedback] 后回纸飞机——确认信号主要由"答案落位"承担，
  /// 按钮只做瞬时应答。
  bool _justSent = false;
  Timer? _sentTimer;

  @override
  void initState() {
    super.initState();
    _question.addListener(_onQuestionChanged);
  }

  @override
  void dispose() {
    _sentTimer?.cancel();
    _question.removeListener(_onQuestionChanged);
    _question.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 右栏打开时由 [AskRail] 调用：把键盘焦点递交给提问框。
  void focusInput() {
    if (mounted) _focus.requestFocus();
  }

  void _onQuestionChanged() {
    final bool canSend = _question.text.trim().isNotEmpty;
    if (canSend != _canSend) {
      setState(() => _canSend = canSend);
    }
  }

  /// **Enter 发送 / Shift+Enter 换行**（桌面）：挂在输入框自己的
  /// [FocusNode] 上——焦点节点先于编辑器收到键，返回 `handled` 后
  /// 换行符不会被插进文本。手机端没有物理 Enter，走圆形发送钮即可。
  /// （长按产生的是独立的 [KeyRepeatEvent]，这里只认 [KeyDownEvent]，
  /// 忙等也由 [_ask] 自身兜住，不会因连发重入。）
  KeyEventResult _onComposerKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed) {
      unawaited(_ask());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _ask() async {
    final String q = _question.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      // 一问发出即清空、焦点留在框里（focusNode 不动），方便连续追问。
      _question.clear();
    });
    try {
      final Answer answer = await ref.read(answerServiceProvider).ask(q);
      if (!mounted) return;
      setState(() {
        _answer = answer;
        _busy = false;
        _justSent = true;
      });
      _sentTimer?.cancel();
      _sentTimer = Timer(Tokens.durationFeedback, () {
        if (mounted) setState(() => _justSent = false);
      });
    } on LlmUnavailableException catch (e) {
      // 服务没配 / 打不通：给可操作的报错（文案来自 LLM 客户端），不静默。
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    } on LlmResponseException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  /// 点引用角标：经唯一跳转通道 `locateProvider` 定位到原文块。
  /// **不关右栏**——答案要留在屏上和原文对照。
  void _jumpTo(Citation citation) {
    ref
        .read(locateProvider.notifier)
        .locate(
          noteId: citation.noteId,
          blockId: citation.blockId,
          focus: true,
        );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Answer? answer = _answer;

    final Widget answerArea = SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 空答案**不渲染**空 SelectableText：空文本节点仍是一个可长按的
          // TextField 语义（实测 3×23、贴在答案区左上角），a11y 24×24 闸门会红
          // （2026-11-17）。有文本才给可选文本。
          if (answer != null && answer.text.isNotEmpty)
            SelectableText(answer.text, style: theme.textTheme.bodyMedium),
          if (answer?.vectorFallbackReason != null) ...<Widget>[
            const SizedBox(height: Tokens.spaceSm),
            // 直接展示检索层给的降级原因（与主页搜索同一口径，见
            // search_provider.dart）：那句话本身就是可操作的说明。
            Text(
              answer!.vectorFallbackReason!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (answer?.unknownCitations.isNotEmpty ?? false) ...<Widget>[
            const SizedBox(height: Tokens.spaceSm),
            Text(
              '模型引用了不存在的编码'
              '${answer!.unknownCitations.map((int n) => '[$n]').join()}'
              '（已忽略）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (answer?.citations.isNotEmpty ?? false) ...<Widget>[
            const SizedBox(height: Tokens.spaceMd),
            Text('来源', style: theme.textTheme.labelMedium),
            const SizedBox(height: Tokens.spaceXs),
            Wrap(
              spacing: Tokens.spaceSm,
              runSpacing: Tokens.spaceXs,
              children: <Widget>[
                for (final Citation c in answer!.citations)
                  ActionChip(
                    label: Text(
                      '[${c.index}] ${_preview(c.snippet)}',
                      style: theme.textTheme.bodySmall,
                    ),
                    tooltip: '跳到原文',
                    onPressed: () => _jumpTo(c),
                  ),
              ],
            ),
          ],
        ],
      ),
    );

    return Column(
      mainAxisSize: widget.fillExpanded ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 答案在上、提问区钉底（2026-09-29 用户定，聊天面板惯例）：右栏里
        // 答案占输入框以上的全部高度——空态就是一整块留白，有答案从顶往下读。
        // `fillExpanded: false` 只用于问答体被独立挂载（测试）时随内容收缩。
        if (widget.fillExpanded)
          Expanded(child: answerArea)
        else if (answer != null) ...<Widget>[
          Flexible(child: answerArea),
          const SizedBox(height: Tokens.spaceMd),
        ],
        // 报错（服务没配 / 打不通）压在 composer 之上、答案之下，不挤进输入区。
        if (_error != null) ...<Widget>[
          if (answer == null) const SizedBox(height: Tokens.spaceMd),
          Padding(
            padding: const EdgeInsets.only(bottom: Tokens.spaceMd),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
        // 钉底的一体化 composer（输入区与发送钮同容器，见 [_AskComposer]）。
        _AskComposer(
          controller: _question,
          focusNode: _focus,
          canSend: _canSend,
          busy: _busy,
          justSent: _justSent,
          onSend: _ask,
        ),
      ],
    );
  }

  static String _preview(String snippet) {
    final String flat = snippet.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length <= 16 ? flat : '${flat.substring(0, 16)}…';
  }
}

/// 一体化**提问 Composer**（ChatGPT / Claude 范式，2026-09-29 用户定）。
///
/// 取代旧的"描边输入框 + 独立『提问』按钮"：
/// - 输入区与发送钮合并进同一板形容器（[AppTheme.boardFill] + 1px
///   [AppTheme.divider] + 圆角 [Tokens.radiusLg]），层次靠板色不靠粗描边；
/// - 聚焦态**只提亮描边**（onSurfaceVariant 50%，150ms），不染主色、不发光；
/// - 多行自适应（1–6 行），超出内部滚动；
/// - 右下角发送钮**与灵感「记下」同款**（2026-11-18 用户定）：24 方钮 +
///   24 框朝上纸飞机（[tabler.Send2] 旋转 90°）+ 三态底（绿勾确认 /
///   primary / 灰底禁用）；`busy` 原位换转圈，发送成功绿勾瞬时确认；
/// - 桌面键位提示「Enter 发送 · Shift+Enter 换行」只在桌面显示。
class _AskComposer extends StatefulWidget {
  const _AskComposer({
    required this.controller,
    required this.focusNode,
    required this.canSend,
    required this.busy,
    required this.justSent,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool canSend;
  final bool busy;
  final bool justSent;
  final VoidCallback onSend;

  @override
  State<_AskComposer> createState() => _AskComposerState();
}

class _AskComposerState extends State<_AskComposer> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool focused = widget.focusNode.hasFocus;

    return AnimatedContainer(
      duration: Tokens.durationFast,
      decoration: BoxDecoration(
        color: AppTheme.boardFill(theme.brightness),
        borderRadius: BorderRadius.circular(Tokens.radiusLg),
        border: Border.all(
          // 静止态淡线（墨 7%/8%，与面板顶部分割线同档）；focus 态不变。
          color: focused
              ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
              : Bauhaus.dividerSoft(theme.brightness),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(
        Tokens.spaceMd,
        Tokens.spaceXs,
        Tokens.spaceXs,
        Tokens.spaceXs,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            minLines: 1,
            maxLines: 6,
            style: theme.textTheme.bodyMedium,
            cursorColor: scheme.primary,
            decoration: const InputDecoration(
              hintText: '问一句，答案带原文引用',
              isDense: true,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(vertical: Tokens.spaceSm),
            ),
          ),
          Row(
            children: <Widget>[
              // 物理键位只在桌面有意义；移动端这行留给发送钮即可。
              // Flexible 兜底：340 栏宽在大字号/长翻译下也只能省略号，不能溢出。
              if (WindowService.isSupported)
                Flexible(
                  child: Text(
                    'Enter 发送 · Shift+Enter 换行',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const Spacer(),
              _SendButton(
                active: widget.canSend && !widget.busy,
                busy: widget.busy,
                justSent: widget.justSent,
                onSend: widget.onSend,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// composer 右下角的发送钮：**与灵感「记下」同款样式、方案与图标**
/// （2026-11-18 用户定，图标也统一为 [tabler.Send2] 纸飞机）——两处差异：
/// ① 按钮尺寸收到 **24**（AI 的 composer 更紧凑）；② 纸飞机**旋转朝上**
/// （灵感朝右上，AI 用 [RotatedBox] 逆时针转 90° 让尖端指向正上）。
///
/// ⚠️ 24 是真的渲染尺寸：默认 [IconButton] 有 48×48 的 tap-target 下限，
/// 光设 `minimumSize: Size(24,24)` 仍是 48（量测实测）⇒ 必须同时给
/// `padding: zero` + `tapTargetSize: shrinkWrap` 才落到 24×24。
///
/// 同款的四条：
/// - `IconButton` + [Tokens.iconSm](18) 框（2026-11-19 用户定：图标 18，
///   比灵感 24 小一号 —— 24 钮配 24 图标太满，18 留 ~3px 呼吸）；
/// - **三态底**：绿勾确认（[Bauhaus.green]）/ 可发 [ColorScheme.primary] /
///   禁用 [ColorScheme.surfaceContainerHighest] **灰底**（不是透明度——
///   与灵感同一套 disabled 语言）；
/// - **发送成功绿勾瞬时确认**（[Tokens.durationFeedback] 后回纸飞机）；
/// - `busy` 原位换 14px 转圈（AI 特有：灵感无检索态），期间底色保持
///   primary（"正在办"不是"不可用"）。
class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.active,
    required this.busy,
    required this.justSent,
    required this.onSend,
  });

  final bool active;
  final bool busy;
  final bool justSent;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool sent = justSent && !busy;
    return IconButton(
      onPressed: active ? onSend : null,
      tooltip: sent ? '已发送' : '发送（Enter）',
      iconSize: Tokens.iconSm,
      style: IconButton.styleFrom(
        // 24 = AI 输入框自己的档（灵感是 36）。默认 IconButton 有 48 的
        // tap-target 下限，必须 padding:zero + shrinkWrap 才真落到 24×24。
        minimumSize: const Size(24, 24),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: sent
            ? Bauhaus.green(theme.brightness)
            : active || busy
            ? scheme.primary
            : scheme.surfaceContainerHighest,
        foregroundColor: sent
            ? Bauhaus.onAccent(theme.brightness)
            : active || busy
            ? scheme.onPrimary
            : scheme.onSurfaceVariant,
      ),
      icon: busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : sent
          ? const tabler.Check()
          // 与灵感「记下」同一枚纸飞机，但尖端朝上：Send2 原始尖端在右
          // （SVG 顶点 M21 12），逆时针 90°（quarterTurns -1）转到正上。
          : const RotatedBox(quarterTurns: -1, child: tabler.Send2()),
    );
  }
}
