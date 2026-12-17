import 'dart:async';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;
import 'package:material_ui/material_ui.dart';

import '../theme/app_popover.dart';
import '../theme/focus_ring.dart';
import '../theme/tokens.dart';
import 'kernel/canvas_controller.dart';
import 'kernel/canvas_insert_spec.dart';
import 'kernel/canvas_item.dart';

/// 工具条上的「插入」按钮：形状（矩形 / 椭圆）+ 图片。
///
/// ## 形状是"工具"，不是"一次性插入"（2026-09-17 用户反馈修正）
/// 上一版点"矩形"就落一个固定大小的矩形、并立刻切回选择工具，于是用户接着拖拽
/// 出来的是**框选**——"矩形工具像假的"。现在选形状 = 进入 [CanvasTool.shape]：
/// **按住拖拽定尺寸**，点一下则落一个默认大小；画完**停在形状工具**里可以接着画。
/// 落账仍走既有命令（`_AddItem`），撤销栈不受影响。
///
/// 图片项也走统一入口 `controller.insertImageBlock()`：拾取器由宿主注入到控制
/// 器（`pickImagePaths`），与右键「新建」/ 拉线落空 / 命令面板同一实现。
class CanvasInsertButton extends StatelessWidget {
  const CanvasInsertButton({
    super.key,
    required this.controller,
  });

  final CanvasController controller;

  /// 面板固定宽度（同时供 [AppPopover] 做屏幕内钳制）。
  static const double panelWidth = 168;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) => AppPopover(
        panelWidth: panelWidth,
        anchorBuilder:
            (BuildContext context, VoidCallback toggle, bool isOpen) =>
                FocusRingIconButton(
                  tooltip: '插入形状（按住拖拽定尺寸）/ 图片',
                  // 形状工具生效期间按钮保持"选中"：否则用户看不出自己现在是在画
                  // 形状、还是已经回到选择工具（这正是"矩形像框选"的知觉根源）。
                  isSelected: isOpen || controller.tool == CanvasTool.shape,
                  onPressed: toggle,
                  icon: const tabler.Shape(height: Tokens.iconMd, width: Tokens.iconMd, strokeWidth: 1.5),
                ),
        builder: (BuildContext context, VoidCallback close) {
          // 插入项来自统一规格（canvas_insert_spec.dart），与右键「新建」、
          // 拉线落空「连接新建」共用同一份 kind/文案/图标——一处增删三处同步。
          _MenuItem specItem(CanvasInsertKind kind, VoidCallback onTap) {
            final CanvasInsertSpec spec = canvasInsertSpecOf(kind);
            return _MenuItem(icon: spec.icon, label: spec.label, onTap: onTap);
          }

          return Padding(
            padding: const EdgeInsets.all(Tokens.spaceXs),
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: <Widget>[
                // 按 CanvasItem 能力声明分组（2026-12-10）：库对象 → 画布对象
                // → 几何装饰。新增组件按 linkTargetId/textEdit 归位即可。
                const _SectionLabel('库对象 · 跨画布同步'),
                specItem(CanvasInsertKind.card, () {
                  controller.insertBlock(CanvasInsertKind.card);
                  close();
                }),
                const Divider(height: 1, thickness: 1),
                const _SectionLabel('画布对象'),
                specItem(CanvasInsertKind.image, () {
                  close();
                  // 拾取是异步的：先收起浮层（否则文件对话框会压在浮层上）；
                  // 有意不 await——这里只是发起，结果由宿主自己提示。
                  unawaited(controller.insertImageBlock());
                }),
                specItem(CanvasInsertKind.mindMap, () {
                  controller.insertBlock(CanvasInsertKind.mindMap);
                  close();
                }),
                specItem(CanvasInsertKind.group, () {
                  controller.insertBlock(CanvasInsertKind.group);
                  close();
                }),
                const Divider(height: 1, thickness: 1),
                const _SectionLabel('几何装饰'),
                _MenuItem(
                  icon: const tabler.Square(height: Tokens.iconMd, width: Tokens.iconMd, strokeWidth: 1.5),
                  label: '矩形（拖拽定尺寸）',
                  onTap: () {
                    controller.setShapeTool(CanvasShapeKind.rectangle);
                    close();
                  },
                ),
                _MenuItem(
                  icon: const tabler.Circle(height: Tokens.iconMd, width: Tokens.iconMd, strokeWidth: 1.5),
                  label: '椭圆（拖拽定尺寸）',
                  onTap: () {
                    controller.setShapeTool(CanvasShapeKind.ellipse);
                    close();
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 分组标题（按组件能力分类，2026-12-10）。
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      Tokens.spaceSm,
      Tokens.spaceXs,
      Tokens.spaceSm,
      Tokens.spaceXxs,
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// 浮层里的一行菜单项（图标 + 文字，整行可点）。
class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Tokens.radiusSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Tokens.spaceSm,
          vertical: Tokens.spaceSm,
        ),
        child: Row(
          children: <Widget>[
            icon,
            const SizedBox(width: Tokens.spaceSm),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
