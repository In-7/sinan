import 'package:material_ui/material_ui.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import '../theme/focus_ring.dart';
import '../theme/tokens.dart';
import 'canvas_ai_button.dart';
import 'canvas_insert_panel.dart';
import 'kernel/canvas_controller.dart';

/// 画布**绘制工具组**（2026-12-10 按"无限关系输入图"定位再简化）。
///
/// 只留**关系图的核心动作**：选择 / 连线 + 插入 / AI。
/// - 抓手降级为空格临时态（默认任意位置拖动=平移，无需常驻按钮）；
/// - 形状降级进「插入」面板（它是几何装饰，不与卡片/导图平级）。
/// 缩放属"看哪里"（右下视图组）、导出导入属"文件级"（右下"更多"菜单）。
///
/// 规格：按钮 [Tokens.toolbarButtonSize]（32，主操作档，比两端的 28 高一档），
/// **方角** [Tokens.radiusSm]（与顶部两端的耳统一；不再用 M3 默认圆底，
/// 否则"圆对方"在一条带上一眼可见）。单行 `Row`，**不换行**——换行会把
/// 40 高的顶部带撑成 80，直接压掉画布一条。
class CanvasToolStrip extends StatelessWidget {
  const CanvasToolStrip({
    super.key,
    required this.controller,
    this.onInsertImage,
    this.onAiRun,
  });

  final CanvasController controller;

  /// 插入图片（拾取 + 落盘）。为 null 时按钮仍渲染但空实现。
  final Future<void> Function()? onInsertImage;

  /// 跑一次 AI 指令；为 null（未在设置里启用）时按钮不渲染。
  final Future<void> Function(String instruction)? onAiRun;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? _) {
        Widget toolButton(CanvasTool tool, Widget icon, String tooltip) {
          final bool selected = controller.tool == tool;
          return FocusRingIconButton(
            icon: icon,
            tooltip: tooltip,
            borderRadius: BorderRadius.circular(Tokens.radiusSm),
            style: ButtonStyle(
              // 选中态用主题主色（不借派生色角色）；onPrimary 由 M3 算法
              // 保证 ≥4.5:1。
              backgroundColor: WidgetStatePropertyAll<Color>(
                selected ? scheme.primary : Colors.transparent,
              ),
              foregroundColor: WidgetStatePropertyAll<Color>(
                selected ? scheme.onPrimary : scheme.onSurfaceVariant,
              ),
              // 方角：与顶部两端按钮同一套形状语言（见类文档）。
              shape: WidgetStatePropertyAll<OutlinedBorder>(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(Tokens.radiusSm),
                ),
              ),
            ),
            onPressed: () => controller.setTool(tool),
          );
        }

        // 统一热区：布局尺寸 = 热区尺寸（48 的 padded 目标会顶出浮岛边缘）。
        return IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              iconSize: Tokens.iconMd,
              fixedSize: const Size(
                Tokens.toolbarButtonSize,
                Tokens.toolbarButtonSize,
              ),
              minimumSize: const Size(
                Tokens.toolbarButtonSize,
                Tokens.toolbarButtonSize,
              ),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // 关系图核心两动作：选择 / 连线。抓手=空格临时态、形状=插入面板。
              // 组内留白 8（2026-12-01 用户实报"太挤"后补）：贴死的方块热区
              // 会连成一片；8 后彻底分开。
              toolButton(
                CanvasTool.select,
                const tabler.Mouse(
                  height: Tokens.iconMd,
                  width: Tokens.iconMd,
                  strokeWidth: Tokens.iconStroke,
                ),
                '选择 / 框选',
              ),
              const SizedBox(width: Tokens.spaceSm),
              toolButton(
                CanvasTool.connect,
                const tabler.Hierarchy(
                  height: Tokens.iconMd,
                  width: Tokens.iconMd,
                  strokeWidth: Tokens.iconStroke,
                ),
                '连线（从一个 item 拖到另一个）',
              ),
              // 分隔：绘制工具 │ 插入 / AI。宽 16：线两侧各留 7.5 ≈ 组内 8，
              // 线"浮"在缝里；窄于 2×组内 时线比按钮彼此还近、读作拥挤。
              const SizedBox(
                height: 20,
                child: VerticalDivider(width: Tokens.spaceLg),
              ),
              CanvasInsertButton(
                controller: controller,
                onInsertImage: onInsertImage ?? () async {},
              ),
              if (onAiRun != null) ...<Widget>[
                const SizedBox(width: Tokens.spaceSm),
                CanvasAiButton(onRun: onAiRun!),
              ],
            ],
          ),
        );
      },
    );
  }
}
