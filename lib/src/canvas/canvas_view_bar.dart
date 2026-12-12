import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import '../theme/app_float_surface.dart';
import '../theme/focus_ring.dart';
import '../theme/tokens.dart';
import 'kernel/canvas_controller.dart';

/// 画布**右下角视图组**（2026-11-21）：缩小 / 倍数 / 放大 / 适应内容，
/// 加一枚「更多」收文件级动作（导出 PNG / 导出包 / 导入包）。
///
/// 为什么在右下而不是顶部：缩放改的是**视角**，不是画布内容，和"画什么"
/// 不同层（Figma / Miro / tldraw 同款位置）。左下留给删除通知条（`showUndoToast`）。
///
/// 尺寸用 [Tokens.headerActionSize]（28，辅助档），比顶部主工具（32）小一档，
/// 自动退为次级、不跟顶部抢注意力。
class CanvasViewBar extends StatelessWidget {
  const CanvasViewBar({
    super.key,
    required this.controller,
    this.onExport,
    this.onExportBundle,
    this.onImport,
  });

  final CanvasController controller;

  /// 导出 PNG / 自包含 `.canvas.json` / 导入（会替换当前画布）。
  final VoidCallback? onExport;
  final VoidCallback? onExportBundle;
  final Future<void> Function()? onImport;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    // 倍数徽标 / 禁用态都随控制器变化 ⇒ 整条订阅（与旧底部工具条同一条路）。
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) => _buildBar(scheme, context),
    );
  }

  Widget _buildBar(ColorScheme scheme, BuildContext context) {
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: Tokens.iconSm,
          fixedSize: const Size.square(Tokens.headerActionSize),
          minimumSize: const Size.square(Tokens.headerActionSize),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Tokens.radiusSm),
          ),
          foregroundColor: scheme.onSurfaceVariant,
        ),
      ),
      child: AppFloatSurface(
        padding: const EdgeInsets.symmetric(horizontal: Tokens.spaceXs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FocusRingIconButton(
              // 2026-11-21 用户定：用纯符号 −/+，比放大镜系列更小、更"纯操作"。
              icon: const tabler.Minus(
                height: Tokens.iconSm,
                width: Tokens.iconSm,
                strokeWidth: Tokens.iconStroke,
              ),
              tooltip: '缩小',
              borderRadius: BorderRadius.circular(Tokens.radiusSm),
              onPressed: () => controller.zoomBy(1 / 1.25),
            ),
            _ZoomBadge(
              controller: controller,
              foreground: scheme.onSurfaceVariant,
              textStyle: Theme.of(context).textTheme.labelMedium,
            ),
            FocusRingIconButton(
              icon: const tabler.Plus(
                height: Tokens.iconSm,
                width: Tokens.iconSm,
                strokeWidth: Tokens.iconStroke,
              ),
              tooltip: '放大',
              borderRadius: BorderRadius.circular(Tokens.radiusSm),
              onPressed: () => controller.zoomBy(1.25),
            ),
            FocusRingIconButton(
              icon: const tabler.FocusCentered(
                height: Tokens.iconSm,
                width: Tokens.iconSm,
                strokeWidth: Tokens.iconStroke,
              ),
              tooltip: '适应内容',
              borderRadius: BorderRadius.circular(Tokens.radiusSm),
              onPressed: controller.fitToContent,
            ),
            if (onExport != null || onExportBundle != null || onImport != null)
              _MoreMenuButton(
                onExport: onExport,
                onExportBundle: onExportBundle,
                onImport: onImport,
              ),
          ],
        ),
      ),
    );
  }
}

/// 右下角「更多」菜单（导出 PNG / 画布文件 / 导入）。
///
/// ⚠️ 不用 `PopupMenuButton(position: over)`（2026-12-10 用户实报"面板盖住按钮"）：
/// `over` 的顶边对齐按钮**顶边**、菜单往下画 ⇒ 整块盖在按钮上；`under` 又会在
/// 屏幕底部溢出。改用 `showMenu` + 按钮 RenderBox 的零高度矩形——route 会把
/// 菜单钳进屏幕、自动向上展开，底边贴按钮顶边。与右键菜单同一范式。
class _MoreMenuButton extends StatelessWidget {
  const _MoreMenuButton({
    required this.onExport,
    required this.onExportBundle,
    required this.onImport,
  });

  final VoidCallback? onExport;
  final VoidCallback? onExportBundle;
  final Future<void> Function()? onImport;

  /// 菜单项高度（显式指定，供锚点上抬量精确计算）。
  static const double _itemHeight = 40;
  static const double _dividerHeight = 8;
  static const double _gap = 6;

  Future<void> _open(BuildContext context) async {
    final RenderBox button = context.findRenderObject()! as RenderBox;
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final Offset topLeft = button.localToGlobal(Offset.zero, ancestor: overlay);

    final List<PopupMenuEntry<String>> items = <PopupMenuEntry<String>>[
      if (onExport != null)
        const PopupMenuItem<String>(
          value: 'png',
          height: _itemHeight,
          child: Text('导出 PNG'),
        ),
      if (onExportBundle != null)
        const PopupMenuItem<String>(
          value: 'bundle',
          height: _itemHeight,
          child: Text('导出画布文件（含图片）'),
        ),
      if (onImport != null) ...<PopupMenuEntry<String>>[
        const PopupMenuDivider(height: _dividerHeight),
        const PopupMenuItem<String>(
          value: 'import',
          height: _itemHeight,
          child: Text('导入画布文件（替换当前）'),
        ),
      ],
    ];
    // ⚠️ 必须分别数 item / divider：divider 也在 items 列表里，若用
    // items.length * _itemHeight 会把 divider 当 40px 项多算一次（实测多算
    // 40px ⇒ 菜单上抬过头、与按钮间留一道大缝）。
    final int itemCount = items.whereType<PopupMenuItem<String>>().length;
    final int dividers = items.whereType<PopupMenuDivider>().length;
    final double menuHeight = itemCount * _itemHeight + dividers * _dividerHeight;

    final String? action = await showMenu<String>(
      context: context,
      // showMenu 的 _fitInsideScreen 会把 y+菜单高度 超出屏幕的菜单推到贴底
      // （bottom sheet 感）。把锚点上抬一整个菜单高 + 间距 ⇒ 既不被贴底钳制，
      // 菜单底边又正好停在按钮顶边上方——桌面菜单的就位感。
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft.translate(0, -menuHeight - _gap), topLeft.translate(0, -menuHeight - _gap)),
        Offset.zero & overlay.size,
      ),
      // 去掉默认 vertical 8px padding，menuHeight 才算得准。
      menuPadding: EdgeInsets.zero,
      items: items,
    );
    if (action == null) return;
    switch (action) {
      case 'png':
        onExport?.call();
      case 'bundle':
        onExportBundle?.call();
      case 'import':
        unawaited(onImport?.call() ?? Future<void>.value());
    }
  }

  @override
  Widget build(BuildContext context) => FocusRingIconButton(
    tooltip: '更多',
    borderRadius: BorderRadius.circular(Tokens.radiusSm),
    onPressed: () => unawaited(_open(context)),
    icon: const tabler.Dots(
      height: Tokens.iconSm,
      width: Tokens.iconSm,
      strokeWidth: Tokens.iconStroke,
    ),
  );
}

/// 缩放倍数徽标：点一下回到 100%。
///
/// 单独一件而非复用 [FocusRingIconButton]：形状不同（`TextButton` 的圆角来自
/// 全局主题）。固定最小宽度 ⇒ 位数变化时按钮不左右抖。
class _ZoomBadge extends StatefulWidget {
  const _ZoomBadge({
    required this.controller,
    required this.foreground,
    required this.textStyle,
  });

  final CanvasController controller;
  final Color foreground;
  final TextStyle? textStyle;

  @override
  State<_ZoomBadge> createState() => _ZoomBadgeState();
}

class _ZoomBadgeState extends State<_ZoomBadge> {
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusRing(
      focusNode: _focus,
      borderRadius: BorderRadius.circular(Tokens.radiusSm),
      child: Tooltip(
        message: '当前缩放（点击回到 100%）',
        child: TextButton(
          focusNode: _focus,
          onPressed: widget.controller.resetZoom,
          style: TextButton.styleFrom(
            minimumSize: const Size(48, Tokens.headerActionSize),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: Tokens.spaceXs),
            foregroundColor: widget.foreground,
            textStyle: widget.textStyle,
          ),
          child: Text('${(widget.controller.camera.scale * 100).round()}%'),
        ),
      ),
    );
  }
}
