import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import '../domain/note.dart';
import '../theme/app_icon_button.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// **翻卡视图**（2026-11-25 用户定）：一屏一条，左右两侧各露最多两条"更旧 / 更新"的
/// 卡片边缘，形成平行后移的深度感。
///
/// 方向约定（用户两次校正后定稿）：**左 = 更新，右 = 更旧**。
/// - 最新一条时左侧无卡（左箭头置灰）；最旧一条时右侧无卡（右箭头置灰）；
/// - 翻页只改**当前索引**，不写任何数据（不标已看、不归档）。
///
/// 交互：两侧箭头按钮 + `←`/`→` 键盘。**无滚轮、无拖拽**——页面本身不滚动，
/// 中央卡内容真超出时在**卡内**滚动（[SingleChildScrollView]）。
///
/// 视觉：所有卡**平行**（同向、同基线），深度由三层表达——层级（中央最上）、
/// 缩放（0.97 / 0.94）、色块透明度（0.55 / 0.35）。两侧只画**纯色圆角块**：
/// 反正只露 26-28px 的边，排版文字纯属浪费（也避开 `Opacity` 的 saveLayer）。
class StreamDeckView extends StatefulWidget {
  const StreamDeckView({
    super.key,
    required this.items,
    required this.index,
    required this.onIndexChanged,
    required this.cardBuilder,
    required this.horizontalMargin,
  });

  /// 新 → 旧排序的条目（与列表视图同一份 `flow.shown`）。
  final List<StreamItem> items;

  /// 当前索引（0 = 最新）。
  final int index;

  final ValueChanged<int> onIndexChanged;

  /// 中央卡的真身（宿主传入，复用同一套卡片交互）。
  ///
  /// 第二个参数是**卡高上限**：宿主把它传给卡片，超长内容才在卡内滚动。
  final Widget Function(StreamItem item, double maxHeight) cardBuilder;

  /// 页面两侧留白（与页眉同一档）。
  final double horizontalMargin;

  @override
  State<StreamDeckView> createState() => _StreamDeckViewState();
}

class _StreamDeckViewState extends State<StreamDeckView> {
  // 翻页节奏走令牌（`token_leak_audit` 禁止裸写时长）：
  // 位移用内容变化档（看得见过程），中央卡交叉淡入用快档（避免"双影"）。
  static const Duration _kFlip = Tokens.durationNormal;
  static const Duration _kFade = Tokens.durationFast;

  /// 第 1 / 第 2 层露出的边宽。
  static const double _kPeek1 = 28;
  static const double _kPeek2 = 26;

  final FocusNode _focus = FocusNode(debugLabel: 'stream-deck');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool get _canPrev => widget.index > 0;
  bool get _canNext => widget.index < widget.items.length - 1;

  void _go(int delta) {
    final int next = (widget.index + delta).clamp(0, widget.items.length - 1);
    if (next == widget.index) return;
    widget.onIndexChanged(next);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _go(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _go(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 第 [k] 层相对中央卡中心的横向位移（只露边，故位移很小）。
  double _dxOf(int k) {
    if (k == 0) return 0;
    final double d = k.abs() == 1 ? _kPeek1 : _kPeek1 + _kPeek2;
    return k.isNegative ? -d : d;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) {
          final double w = math.max(
            240.0,
            c.maxWidth - widget.horizontalMargin * 2,
          );
          final double h = c.maxHeight;
          // 中央卡：**宽度有上限**（太长行读不动）、**高度随内容**生长，
          // 只在内容超过 `maxCardH` 时才封顶（封顶后由卡片内部滚动）。
          // 上下各留 [Tokens.spaceXl] 呼吸（用户定"卡片上下和边框间也要留白"）。
          final double cardW = math.min(560, math.max(280, w * 0.62));
          final double maxCardH = math.max(140, h - Tokens.spaceXl * 2);

          // 槽位块：只画左右露出的边（不排版文字）。`top`/`bottom` 撑开 ⇒
          // 高度自动等于中央卡的实际高度，深度用内缩 + 透明度表达。
          final List<Widget> blocks = <Widget>[];
          for (final int k in <int>[-2, 2, -1, 1]) {
            final int i = widget.index + k;
            if (i < 0 || i >= widget.items.length) continue;
            final double alpha = k.abs() == 1 ? 0.55 : 0.35;
            final double inset = Tokens.spaceXs * k.abs();
            blocks.add(
              AnimatedPositioned(
                key: ValueKey<String>('deck-block-${widget.items[i].id}'),
                duration: _kFlip,
                curve: Curves.easeOutCubic,
                left: _dxOf(k),
                top: inset,
                bottom: inset,
                width: cardW,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      // 用 alpha 而不是 `Opacity`（后者是 saveLayer，Impeller 红线）。
                      color: scheme.surface.withValues(alpha: alpha),
                      borderRadius: BorderRadius.circular(Tokens.radiusMd),
                      border: Border.all(
                        color: AppTheme.surfaceRingColor(theme.brightness),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          final StreamItem current = widget.items[widget.index];

          return Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              // 卡组：**垂直居中**，尺寸由中央卡决定（内容多则长大，长到
              // `maxCardH` 为止）。两侧块也随之等高。
              Positioned.fill(
                child: Align(
                  child: SizedBox(
                    width: cardW,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxCardH),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          ...blocks,
                          AnimatedSwitcher(
                            duration: _kFade,
                            // 卡片必须**铺满列宽**：Stack 给的是松约束，不显式
                            // 定宽的话短文本会把卡缩成一条。
                            child: SizedBox(
                              // 测试锚点（`stream_view_test` 用它量"卡高随内容 +
                              // 上下留白 + 居中"）。
                              key: const Key('streamDeckCard'),
                              width: cardW,
                              child: widget.cardBuilder(current, maxCardH),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 两侧箭头：垂直居中，贴在卡组区左右内缘。
              Positioned(
                left: widget.horizontalMargin + Tokens.spaceXs,
                top: (h - Tokens.headerActionSize) / 2,
                child: AppIconButton(
                  icon: const tabler.ArrowLeft(
                    height: Tokens.iconMd,
                    width: Tokens.iconMd,
                    strokeWidth: Tokens.iconStroke,
                  ),
                  tooltip: '上一条（←）',
                  onPressed: _canPrev ? () => _go(-1) : null,
                ),
              ),
              Positioned(
                right: widget.horizontalMargin + Tokens.spaceXs,
                top: (h - Tokens.headerActionSize) / 2,
                child: AppIconButton(
                  icon: const tabler.ArrowRight(
                    height: Tokens.iconMd,
                    width: Tokens.iconMd,
                    strokeWidth: Tokens.iconStroke,
                  ),
                  tooltip: '下一条（→）',
                  onPressed: _canNext ? () => _go(1) : null,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
