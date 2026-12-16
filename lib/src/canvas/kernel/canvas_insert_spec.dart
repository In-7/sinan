import 'package:flutter/widgets.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import 'canvas_controller.dart';

/// 可插入画布块的**规格**：kind + 文案 + 图标 —— 一处定义，多处菜单共用。
///
/// 消费方：
/// - 右键空白「新建」菜单（`canvas_view._showContextMenu`）
/// - 拉线落空「连接新建」菜单（`canvas_view._showConnectDropMenu`）
/// - 工具条「插入」面板（`canvas_insert_panel.dart`）
/// - 命令面板 `canvas.insert.*`（`commands.dart`）
///
/// 增删一类插入项只改 [kCanvasInsertSpecs]（图标勿写死尺寸，交给 IconTheme）。
class CanvasInsertSpec {
  const CanvasInsertSpec({
    required this.kind,
    required this.label,
    required this.icon,
  });

  final CanvasInsertKind kind;
  final String label;
  final Widget icon;
}

/// 全部可插入项。顺序即菜单顺序；前 3 项（卡片/图片/形状）为基础对象，
/// 后 2 项（思维导图/分组框）为结构对象——菜单在它们之间插一条分隔线，
/// 见 [kCanvasInsertMenuDividerBefore]。
const List<CanvasInsertSpec> kCanvasInsertSpecs = <CanvasInsertSpec>[
  CanvasInsertSpec(
    kind: CanvasInsertKind.card,
    label: '卡片',
    icon: tabler.Note(strokeWidth: 1.5),
  ),
  CanvasInsertSpec(
    kind: CanvasInsertKind.image,
    label: '图片',
    icon: tabler.Photo(strokeWidth: 1.5),
  ),
  CanvasInsertSpec(
    kind: CanvasInsertKind.shape,
    label: '形状',
    icon: tabler.Shape(strokeWidth: 1.5),
  ),
  CanvasInsertSpec(
    kind: CanvasInsertKind.mindMap,
    label: '思维导图',
    icon: tabler.Hierarchy(strokeWidth: 1.5),
  ),
  CanvasInsertSpec(
    kind: CanvasInsertKind.group,
    label: '分组框',
    icon: tabler.Dashboard(strokeWidth: 1.5),
  ),
];

/// 菜单排版：在这一项之前插分隔线（基础对象 | 结构对象）。
const CanvasInsertKind kCanvasInsertMenuDividerBefore = CanvasInsertKind.mindMap;

/// 按 kind 取规格。所有 [CanvasInsertKind] 都必须登记——漏登记会抛，
/// 在测试里直接暴露（见 `canvas_insert_spec_test.dart`）。
CanvasInsertSpec canvasInsertSpecOf(CanvasInsertKind kind) {
  for (final CanvasInsertSpec spec in kCanvasInsertSpecs) {
    if (spec.kind == kind) return spec;
  }
  throw StateError('CanvasInsertKind.$kind 未登记 CanvasInsertSpec');
}
