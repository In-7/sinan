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
  /// 卡片被放进**固定尺寸的画框**（见 [_cardSize]），内部滚动由卡片自己处理。
  final Widget Function(StreamItem item) cardBuilder;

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

  /// 第 1 / 第 2 层的**水平**偏移（扇形的主要露出量来自旋转，这里只补一点）。
  static const double _kPeek1 = 8;
  static const double _kPeek2 = 16;

  /// 第 1 / 第 2 层的扇形角度（度）。轴心在底部中心 ⇒ 顶部露出远多于底部。
  static const double _kFanDeg1 = 3;
  static const double _kFanDeg2 = 6;

  /// 侧卡**顶部裁切线**（相对卡片顶边的 y）：8px。
  ///
  /// 侧卡是扇形甩开的，顶角会伸到中央卡轮廓外抢视线；在中央卡顶下方 8px 处
  /// 切一刀，顶部就变成一条直边。留 8px 是为了让开中央卡自己的圆角半径，
  /// 否则切线贴着圆角会露出三角缝。底部不裁（用户定"下面的角可以留"）。
  static const double _kTopCutInset = Tokens.spaceSm;

  final FocusNode _focus = FocusNode(debugLabel: 'stream-deck');

  @override
  void initState() {
    super.initState();
    // **切进卡组就把焦点接过来**（2026-11-26）：`Focus(autofocus: true)` 只在
    // 首帧无焦点时才生效，而这一刻焦点通常还在页眉切换钮 / 书写区上，光靠
    // autofocus 会拿不到 ⇒ `←`/`→` 落空。帧末显式请求一次最稳。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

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

  /// 第 [k] 层的**水平**位移（扇形里只留一点点，主视觉交给旋转）。
  double _dxOf(int k) {
    if (k == 0) return 0;
    final double d = k.abs() == 1 ? _kPeek1 : _kPeek2;
    return k.isNegative ? -d : d;
  }

  /// 第 [k] 层的**旋转角**（弧度，正值 = 顺时针）。
  ///
  /// 轴心在卡片**底部中心**（[Alignment.bottomCenter]）⇒ 顶边甩出去多、底边
  /// 几乎不动，于是"上面露出的比下面多"——这就是用户要的扇形。
  /// 580 高的卡转 3° ⇒ 顶边横移 ≈ 580 × sin3° ≈ 30px；叠加水平偏移 8
  /// ⇒ 顶部露 ≈ 38、底部露 ≈ 8。
  double _angleOf(int k) {
    if (k == 0) return 0;
    final double deg = k.abs() == 1 ? _kFanDeg1 : _kFanDeg2;
    return (k.isNegative ? -deg : deg) * math.pi / 180;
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
          // **卡高恒定 + P2「大画框」**（2026-11-26 用户定；同日把比例放宽到
          // 0.70 / 0.75 —— 上限 680×580 由此基本不再生效，尺寸实际由比例控制）：
          //   宽 = min(680, 可用宽 × 0.70)
          //   高 = min(580, 可用高 × 0.75)
          // 实测（AI 展开）：1400×900 ⇒ 571×490；1200×800 ⇒ 431×415；
          // 720×560 最小窗 ⇒ 336×240（高度触底）。
          //
          // 为什么 680×580：中央卡是唯一全渲染的对象，是主角——600 以下在宽窗里
          // 显小、四周空得发慌；680 宽减左右内边距 24×2 = 632，约 40 个中文字/行，
          // 居中长句读起来正好。
          //
          // 内容短时在卡内**垂直居中**，长时从顶部开始**卡内滚动**（卡高不变）。
          final double cardW = math.min(680.0, w * 0.70).clamp(280.0, 680.0);
          final double cardH = math
              .min(580.0, h * 0.75)
              .clamp(240.0, math.max(240.0, h - Tokens.spaceXl * 2));
          // 槽位块：只画左右露出的边（不排版文字）。它们在**卡片坐标系**里
          // 定位（`left: ±28 / ±54`，Stack 宽度就是卡宽）⇒ 露出的是卡片外侧
          // 那一条；`top/bottom` 用内缩表达"后退"，高度自动等于卡高 − 2×内缩。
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
                // 顶部内缩（反正会被裁切线切掉，留个余量）；**底部反向伸出**
                // `inset`，让底角越过卡片下沿露出来（2026-11-26 用户定：
                // "上面的角不要、下面的可以留"）。
                top: inset,
                bottom: -inset,
                width: cardW,
                child: IgnorePointer(
                  // 扇形旋转：轴心在**底部中心**，所以顶边甩出去、底边几乎不动。
                  // 角度随层变化 ⇒ 用 Tween 过渡（同一张卡从第 1 层变第 2 层时
                  // 角度 3° → 6° 是连续动画，不是跳变）。
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: _angleOf(k)),
                    duration: _kFlip,
                    curve: Curves.easeOutCubic,
                    builder: (BuildContext context, double angle, Widget? _) =>
                        Transform.rotate(
                          angle: angle,
                          alignment: Alignment.bottomCenter,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              // 用 alpha 而不是 `Opacity`（后者是 saveLayer，Impeller 红线）。
                              color: scheme.surface.withValues(alpha: alpha),
                              borderRadius: BorderRadius.circular(
                                Tokens.radiusMd,
                              ),
                              border: Border.all(
                                color: AppTheme.surfaceRingColor(
                                  theme.brightness,
                                ),
                              ),
                            ),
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
              // 卡组：固定尺寸画框，**水平 + 垂直居中**。
              //
              // ⚠️ 内层 Stack 的尺寸 = **卡片尺寸**（`SizedBox(width/height)`），
              // 侧块的 `left: ±28` 才是相对卡片左缘算的。若把侧块放进"整宽
              // Stack"里，负偏移会落到页面左缘、`top` 还会和内层偏移叠一次
              //（2026-11-25 实报"完全错位"就是这么来的）。
              Positioned.fill(
                child: Align(
                  child: SizedBox(
                    width: cardW,
                    height: cardH,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        // **侧卡层**：只裁顶部（2026-11-26 用户定："上面的角不要，
                        // 下面的可以留"）。裁切线 = 中央卡顶 + 8px —— 抬 8 是为了
                        // 避开中央卡自身的圆角，否则裁切边和圆角之间会露一条三角缝。
                        //
                        // 裁切器把左右各放宽 1000px：侧卡本来就靠负偏移在卡片外面
                        // 露出，若只裁到卡片宽度，露边会被一起裁没。
                        Positioned.fill(
                          child: ClipRect(
                            clipper: const DeckTopCutClipper(
                              top: _kTopCutInset,
                            ),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: blocks,
                            ),
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: _kFade,
                          child: SizedBox(
                            // 测试锚点（`stream_view_test` 用它量"卡高恒定 + 居中"）。
                            key: const Key('streamDeckCard'),
                            width: cardW,
                            height: cardH,
                            child: widget.cardBuilder(current),
                          ),
                        ),
                      ],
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

/// **只裁顶部**的矩形裁切器（2026-11-26：扇形侧卡"去顶角、留底角"）。
///
/// - 竖直：只切 [top] **以上**那一段（含顶角）；底边放开 [bleed]，
///   让侧卡**伸出卡片下沿**露出自己的底角（否则底角会被这条边切平，
///   2026-11-26 实报"底部也给裁掉了"）；
/// - 水平：左右各放宽 [bleed]，因为侧卡靠**负偏移**在卡片外面露出，
///   若按容器宽度裁，露边会被一起裁没（这是本方案最容易踩的坑）。
class DeckTopCutClipper extends CustomClipper<Rect> {
  const DeckTopCutClipper({required this.top, this.bleed = 1000});

  /// 裁切起始 y（相对容器顶边）。
  final double top;

  /// 左右 / 底部额外放宽量。
  final double bleed;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-bleed, top, size.width + bleed, size.height + bleed);

  @override
  bool shouldReclip(DeckTopCutClipper oldClipper) =>
      oldClipper.top != top || oldClipper.bleed != bleed;
}
