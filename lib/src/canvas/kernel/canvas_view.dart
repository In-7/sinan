import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tabler_icons_next/tabler_icons_next.dart' as tabler;

import 'canvas_controller.dart';
import 'canvas_insert_spec.dart';
import 'canvas_item.dart';
import 'canvas_typography.dart';
import 'canvas_mindmap.dart';
import 'canvas_painters.dart';
import 'canvas_text_metrics.dart';

/// 画布视图：**输入层 + 三层绘制**。
///
/// ```
/// Listener（原始指针事件，含压感/笔类型/接触面）
///   └ MouseRegion（光标）
///     └ ListenableBuilder（控制器变化即重建）
///       ├ CustomPaint 网格层（屏幕坐标，随相机）
///       ├ CustomPaint 笔迹层（世界坐标，按相机变换；只画视口内的）
///       └ CustomPaint 浮层（框选矩形 / 橡皮光标）
/// ```
///
/// 三层拆开是为了**重绘隔离**：平移/缩放时三层的 `shouldRepaint` 都只比相机，
/// 而写字时只有笔迹层与浮层重绘。项目渲染规范要求的高频局部刷新即此。
///
/// ## 2026-09-19 核实：这套隔离已经是**到位**的，不要再往上加东西
/// 逐层 `shouldRepaint` 收窄（网格只认相机快照、item 与笔迹各按 `repaintStamp`）
/// ＋ 视口裁剪（只画 `visibleWorld` 内的）＋ 笔迹烤成 `Picture`，已经把每帧重绘
/// 压到"只画变了的那一层、只画视口内的那部分"。通用的"增量重绘 / 脏区收窄"
/// 类建议在这里属于**已实现**状态。
///
/// 补丁（2026-09-19）：item 层加了 **LOD 代理渲染**（`ItemPainter(lod: true)`）。
/// 这条**不是**上面那套的重复，而是它的缺口——视口裁剪只在 item 落在视口**外**
/// 时有用；缩小时 `visibleWorld` 会包住整张画布 ⇒ 裁剪失效、变成全量全保真绘制。
/// LOD 承接的正是这个裁剪救不了的场景。
///
/// ⚠️ 真要改这里，先确认不会让某层开始**跟着高频事件**（写字、拖 item）一起
/// 重绘——尤其别给网格层接 `repaintStamp`（它是唯一"每帧上千个圆"的重层）。
///
/// 颜色由调用方给（不在这里读 Theme）：本文件刻意不依赖 Material，
/// 保证内核在两套主题（material_ui / 官方 material）下都能用。
class CanvasView extends StatefulWidget {
  const CanvasView({
    super.key,
    required this.controller,
    required this.backgroundColor,
    required this.gridColor,
    required this.accentColor,
    required this.staleColor,
    required this.inkColor,
  });

  final CanvasController controller;

  final Color backgroundColor;

  /// 主题**墨色**：底色既然是主题给的，墨色就必须一起给——否则出现
  /// "黑墨画黑纸"（暗色纸面 `#161616` 上的 `#1F1F1F` 几乎不可识别）。
  /// 哨兵色 [kThemeInk] 的 item 按它绘制，其余 item 用自己的存储色。
  final Color inkColor;

  /// 点阵网格颜色。
  final Color gridColor;

  /// 交互浮层（框选 / 选中框）与选中态的颜色。
  final Color accentColor;

  /// AI 层"输入已变、可重算"标记的颜色（与选中态区分，故单独一支）。
  final Color staleColor;

  @override
  State<CanvasView> createState() => _CanvasViewState();
}

/// 右键菜单动作：删除 / 编辑 / 插入某类块。
sealed class _CanvasMenuAction {
  const _CanvasMenuAction._();
}

final class _CanvasMenuDelete extends _CanvasMenuAction {
  const _CanvasMenuDelete() : super._();
}
final class _CanvasMenuEdit extends _CanvasMenuAction {
  const _CanvasMenuEdit() : super._();
}
final class _CanvasMenuInsert extends _CanvasMenuAction {
  const _CanvasMenuInsert(this.kind) : super._();
  final CanvasInsertKind kind;
}

/// 拉线落空菜单里选的块类型（2026-12-03）：走 completeConnectDrop
/// （建块+自动连边，一条撤销命令），不是普通 insertBlock。
final class _CanvasMenuConnectInsert extends _CanvasMenuAction {
  const _CanvasMenuConnectInsert(this.kind) : super._();
  final CanvasInsertKind kind;
}

class _CanvasViewState extends State<CanvasView> {
  /// 指针是否悬在选中物体的**移动手柄**上（只影响 cursor；仅在翻转时 setState，
  /// 每次 hover 移动都重建画布会把高频输入拖慢）。
  bool _hoveringMoveHandle = false;

  void _updateHover(Offset localPosition) {
    final bool over = widget.controller.isOverMoveHandle(localPosition);
    if (over == _hoveringMoveHandle) return;
    setState(() => _hoveringMoveHandle = over);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = Size(constraints.maxWidth, constraints.maxHeight);
        final CanvasController controller = widget.controller;

        // ⚠️ 不能在 build 里直接 setViewport：它会 notifyListeners ⇒
        // "build 期间 setState/markNeedsBuild"。延到帧末；且只在尺寸真变了
        // 才排（否则每帧都排一个回调）。
        if (controller.viewport != size) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) controller.setViewport(size);
          });
        }

        return ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, Widget? child) {
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                GestureDetector(
                  onSecondaryTapDown: (TapDownDetails details) {
                    _showContextMenu(
                      context,
                      globalPosition: details.globalPosition,
                      localPosition: details.localPosition,
                    );
                  },
                  child: Listener(
                    onPointerDown: controller.onPointerDown,
                    onPointerMove: controller.onPointerMove,
                    onPointerUp: (PointerUpEvent event) {
                      controller.onPointerUp(event);
                      // 拉线落空后内核记了待定请求 ⇒ 此刻（事件回调，不在 build 里）
                      // 弹创建菜单，落点固定在松手的世界坐标。
                      if (controller.pendingConnectDrop != null) {
                        _showConnectDropMenu(context, event.localPosition);
                      }
                    },
                    onPointerCancel: controller.onPointerCancel,
                    onPointerSignal: controller.onPointerSignal,
                  // opaque：空白区域也要能接到 down / 滚轮（Stack 里的 CustomPaint
                  // 自身不参与命中）。
                  behavior: HitTestBehavior.opaque,
                  child: MouseRegion(
                    cursor: _cursorOf(controller),
                    // 悬到顶边中点 ⠿ 移动手柄上 ⇒ cursor 变 move（可拖信号）；
                    // 只在"是否落在手柄上"翻转时 setState，不随每像素 hover 重建。
                    onHover: (PointerHoverEvent event) =>
                        _updateHover(event.localPosition),
                    onExit: (_) {
                      if (_hoveringMoveHandle) {
                        setState(() => _hoveringMoveHandle = false);
                      }
                    },
                    child: ColoredBox(
                      color: widget.backgroundColor,
                      // ⚠️ 裁剪**必须**加在这里，否则笔迹会画到相邻的列表栏上：
                      // `CustomPaint` 不会裁剪绘制内容，而 `Stack` 的 `clipBehavior`
                      // 只在"子件**布局**越界"时才生效——下面这层 Stack 的子件尺寸
                      // 恰好等于它自身，它认为没越界，于是不裁。
                      //
                      // 无限画布画到边界外是**正常**的（指针按住后可以拖出控件，
                      // Flutter 会把后续 move 继续送给本控件；内容也确实存在于视口
                      // 之外的世界坐标上），所以这里要的是"裁掉不可见部分"，而不是
                      // 丢弃那些点。hardEdge 单层裁剪，不嵌套、不走 saveLayer。
                      child: ClipRect(
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            // 网格层最重（整屏点阵）⇒ 刻意**不**接 repaintStamp：
                            // 它只认相机的版本号快照，于是写字/拖 item 时保持不动。
                            CustomPaint(
                              painter: GridPainter(
                                camera: controller.camera,
                                color: widget.gridColor,
                                stamp: controller.camera.revision,
                              ),
                            ),
                            // item 层（图片/形状），画在笔迹下方；只画视口内的。
                            CustomPaint(
                              painter: ItemPainter(
                                camera: controller.camera,
                                // 形状的哨兵色按主题墨色画（与笔迹同一口径）。
                                inkColor: widget.inkColor,
                                // LOD 代理渲染（见 `ItemPainter` 类文档）：缩小时视口
                                // 会包住整张画布 ⇒ 裁剪失效，此时小到看不清的 item
                                // 只画身份色块并跳过图片解码。**只有实时视图开**，
                                // 导出 / AI 栅格化保持默认全保真。
                                lod: true,
                                // 判据用控制器的**稳定缩放**（不是 `camera.scale`）：
                                // 缩放中冻结、停稳才跳一次 ⇒ 不闪变、也不会在
                                // 手势正忙时批量解码图片（见 `lodScale` 的文档）。
                                lodScale: controller.lodScale,
                                // 选中 / 编辑中的 item 保持全保真——照 tldraw
                                // 「正在操作的东西必须看得见」，选中的卡片不该
                                // 突然变成一个色块。
                                pinnedIds: <String>{
                                  for (final CanvasItem selected
                                      in controller.selectedItems)
                                    selected.id,
                                },
                                items: controller.document.itemsIn(
                                  controller.camera.visibleWorld(size),
                                ),
                                // 连线：端点在绘制时由两端卡片**现算**（binding），
                                // 所以拖动卡片时它会自己跟随，无需任何同步代码。
                                edges: controller.document.edgesIn(
                                  controller.camera.visibleWorld(size),
                                ),
                                stamp: controller.repaintStamp,
                                // 静态层 Picture 缓存（拖动单项时其余不重绘）。
                                cache: controller.itemLayerCache,
                                contentStamp: controller.document.revision,
                                staleColor: widget.staleColor,
                                // 懒加载图片：解码完成后下一帧重建重绘，占位框先顶着。
                                onImageMissing: (ImageItem item) {
                                  unawaited(
                                    item.load(
                                      onLoaded: () => WidgetsBinding.instance
                                          .addPostFrameCallback(
                                            (_) => controller.requestRepaint(),
                                          ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            CustomPaint(
                              painter: OverlayPainter(
                                camera: controller.camera,
                                color: widget.accentColor,
                                marquee: controller.marquee,
                                shapeDraft: controller.shapeDraft,
                                shapeDraftKind: controller.shapeKind,
                                selectedItems: controller.selectedItems,
                                // 端点拖改（缺口4）的预览走同一条虚线通道。
                                pendingEdge:
                                    controller.pendingEdgeGeometry ??
                                    controller.edgeGripPreview,
                                selectedEdge: controller.selectedEdgeGeometry,
                                stamp: controller.repaintStamp,
                              ),
                            ),
                            // 吸附对齐线（移动时显示）
                            CustomPaint(
                              painter: SnapLinesPainter(
                                camera: controller.camera,
                                color: widget.accentColor,
                                lines: controller.snapEngine.activeLines,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ),
                // 文本编辑 overlay（双击卡片时显示）
                if (controller.isEditing && controller.textEditController != null)
                  _CardTextEditor(
                    controller: controller,
                    backgroundColor: widget.backgroundColor,
                    accentColor: widget.accentColor,
                    inkColor: widget.inkColor,
                  ),
              ],
            );
          },
        );
      },
    );
  }

  /// 右键菜单：有选中 = 编辑/删除；空白处 = 分组创建各类功能块（2026-12-03）。
  /// 落点用右键的**画布局部坐标**——`globalPosition` 含侧栏/标题栏偏移，
  /// 直接喂 screenToWorld 会错位（且随缩放放大）。
  void _showContextMenu(
    BuildContext context, {
    required Offset globalPosition,
    required Offset localPosition,
  }) {
    final CanvasController controller = widget.controller;
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final Offset world = controller.camera.screenToWorld(localPosition);
    unawaited(
      showMenu<_CanvasMenuAction>(
        context: context,
        position: RelativeRect.fromRect(
          Rect.fromPoints(globalPosition, globalPosition),
          Offset.zero & overlay.size,
        ),
        items: <PopupMenuEntry<_CanvasMenuAction>>[
          if (controller.hasSelection) ...<PopupMenuEntry<_CanvasMenuAction>>[
            const PopupMenuItem<_CanvasMenuAction>(
              value: _CanvasMenuEdit(),
              child: Row(children: [
                tabler.Edit(strokeWidth: 1.5),
                SizedBox(width: 8),
                Text('编辑'),
              ]),
            ),
            const PopupMenuItem<_CanvasMenuAction>(
              value: _CanvasMenuDelete(),
              child: Row(children: [
                tabler.Trash(strokeWidth: 1.5),
                SizedBox(width: 8),
                Text('删除'),
              ]),
            ),
            const PopupMenuDivider(),
          ],
          const PopupMenuItem<_CanvasMenuAction>(
            enabled: false,
            child: Text('新建', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          for (final CanvasInsertSpec spec in kCanvasInsertSpecs) ...<
            PopupMenuEntry<_CanvasMenuAction>
          >[
            if (spec.kind == kCanvasInsertMenuDividerBefore)
              const PopupMenuDivider(),
            _insertItem(spec),
          ],
        ],
      ).then((_CanvasMenuAction? action) {
        if (action == null || !mounted) return;
        switch (action) {
          case _CanvasMenuDelete():
            controller.deleteSelection();
          case _CanvasMenuEdit():
            controller.beginEditOfSelection();
          case _CanvasMenuInsert(:final CanvasInsertKind kind):
            if (kind == CanvasInsertKind.image) {
              unawaited(controller.insertImageBlock(worldPosition: world));
            } else {
              controller.insertBlock(kind, worldPosition: world);
            }
          case _CanvasMenuConnectInsert(:final CanvasInsertKind kind):
            unawaited(controller.completeConnectDrop(kind));
        }
      }),
    );
  }

  static PopupMenuItem<_CanvasMenuAction> _insertItem(CanvasInsertSpec spec) =>
      PopupMenuItem<_CanvasMenuAction>(
        value: _CanvasMenuInsert(spec.kind),
        child: Row(
          children: <Widget>[
            spec.icon,
            const SizedBox(width: 8),
            Text(spec.label),
          ],
        ),
      );

  /// 拉线落空的创建菜单（2026-12-03，Capacities 式）：在松手处列可建块类型，
  /// 选中即在该坐标建块并从原节点连过来；点外部 / Esc 取消。
  void _showConnectDropMenu(BuildContext context, Offset localPosition) {
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final RenderBox self = context.findRenderObject() as RenderBox;
    // localPosition 相对本 widget；转全局再交给 showMenu（它只吃全局坐标）。
    final Offset globalPosition = self.localToGlobal(localPosition);
    unawaited(
      showMenu<_CanvasMenuAction>(
        context: context,
        position: RelativeRect.fromRect(
          Rect.fromPoints(globalPosition, globalPosition),
          Offset.zero & overlay.size,
        ),
        items: <PopupMenuEntry<_CanvasMenuAction>>[
          const PopupMenuItem<_CanvasMenuAction>(
            enabled: false,
            child: Text('连接新建', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          for (final CanvasInsertSpec spec in kCanvasInsertSpecs) ...<
            PopupMenuEntry<_CanvasMenuAction>
          >[
            if (spec.kind == kCanvasInsertMenuDividerBefore)
              const PopupMenuDivider(),
            _connectInsert(spec),
          ],
        ],
      ).then((_CanvasMenuAction? action) {
        if (action == null) {
          // 点外部/Esc = 取消，不留待定请求。
          if (mounted) widget.controller.cancelConnectDrop();
          return;
        }
        if (action case _CanvasMenuConnectInsert(:final CanvasInsertKind kind)) {
          unawaited(widget.controller.completeConnectDrop(kind));
        }
      }),
    );
  }

  static PopupMenuItem<_CanvasMenuAction> _connectInsert(
    CanvasInsertSpec spec,
  ) => PopupMenuItem<_CanvasMenuAction>(
    value: _CanvasMenuConnectInsert(spec.kind),
    child: Row(
      children: <Widget>[
        spec.icon,
        const SizedBox(width: 8),
        Text(spec.label),
      ],
    ),
  );

  MouseCursor _cursorOf(CanvasController controller) =>
      switch (controller.tool) {
        // 悬在选中物体的移动手柄（顶边 ⠿）上 ⇒ move cursor，给"可拖"信号。
        CanvasTool.select =>
          _hoveringMoveHandle && controller.hasSelection
              ? SystemMouseCursors.move
              : SystemMouseCursors.basic,
        CanvasTool.pan => SystemMouseCursors.grab,
        // 十字光标：形状工具是"落点定框"的绘制行为（同笔），不是选择行为。
        CanvasTool.shape => SystemMouseCursors.precise,
        // 连线工具：精确十字光标，提示"从一个 item 拖到另一个"。
        CanvasTool.connect => SystemMouseCursors.precise,
      };
}

/// 文本编辑 overlay：卡片（点选中 → 再点）与导图节点共用。
///
/// 设计要点：
/// - 世界坐标 → 屏幕坐标定位（跟随相机变换）；导图节点定位到**节点矩形**而非整图
/// - Enter 提交、Esc 取消、点击外部提交；导图节点另接 Enter 同级 / Tab 子级 /
///   Shift+Tab 提升 / 空文本 Delete 删除（第一派：层级靠 Tab/Shift+Tab）
/// - 样式跟随宿主（圆角、边框、字号随缩放）；节点是单行渲染 ⇒ 单行输入
class _CardTextEditor extends StatefulWidget {
  const _CardTextEditor({
    required this.controller,
    required this.backgroundColor,
    required this.accentColor,
    required this.inkColor,
  });

  final CanvasController controller;
  final Color backgroundColor;
  final Color accentColor;

  /// 与导图段落同色的墨色（由 CanvasView 的 inkColor 注入）。
  final Color inkColor;

  @override
  State<_CardTextEditor> createState() => _CardTextEditorState();
}

class _CardTextEditorState extends State<_CardTextEditor> {
  /// 编辑焦点：外层键盘守卫（Tab/Enter/Delete/Ctrl+B…）与裸 [EditableText]
  /// 输入共用一枚，保证二者作用于同一焦点、不出现双层 focus 抢键。
  final FocusNode _editFocus = FocusNode();

  @override
  void dispose() {
    _editFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final CanvasController controller = widget.controller;
    final Color backgroundColor = widget.backgroundColor;
    final Color accentColor = widget.accentColor;
    final Color inkColor = widget.inkColor;
    final String? editId = controller.editingItemId;
    if (editId == null) return const SizedBox.shrink();

    final CanvasItem? item = controller.document.itemById(editId);
    if (item == null) return const SizedBox.shrink();

    // 世界坐标 → 屏幕坐标。导图节点用节点矩形（不是整图 rect）。
    final String? nodeId = controller.editingNodeId;
    final bool isNode = nodeId != null;
    final MindMapItem? mind = isNode && item is MindMapItem ? item : null;
    final Rect worldRect = mind != null
        ? mind.nodeRect(nodeId!) ?? item.rect
        : item.rect;
    final Offset topLeft = controller.camera.worldToScreen(worldRect.topLeft);
    final Offset bottomRight = controller.camera.worldToScreen(worldRect.bottomRight);
    final Rect screenRect = Rect.fromPoints(topLeft, bottomRight);

    final double scale = controller.camera.scale;

    // ── 统一渲染管线 P2：导图编辑浮层走唯一度量模块 ──────────────────
    // 旧 bug：字号只乘 cameraScale，漏了导图内部等比因子 s（mapTransform），
    // 且靠 TextField.textAlignVertical.center 定位——静态却按
    // (nodeHeight − fontSize×lineHeight)/2 手算居中。两套口径 ⇒ 置顶 + 变小。
    // 现改为：k = s × cameraScale 统一缩放；用 layoutText 的 origin/lineBox
    // 精确定位，裸 EditableText + SizedBox 钉死行盒。
    final CanvasTextLayout? mindMetrics = mind == null
        ? null
        : layoutText(
            boxW: MindMapMetrics.nodeWidth,
            boxH: MindMapMetrics.nodeHeight,
            fontSize: MindMapMetrics.fontSize,
            lineHeight: MindMapMetrics.lineHeight,
            pad: MindMapMetrics.textPadding,
            mode: CanvasTextMode.singleCentered,
          );
    final double innerS = mind?.mapTransform().scale ?? 1;
    final double k = innerS * scale;
    final double fontSize = isNode
        ? MindMapMetrics.fontSize * k
        : 14 * scale;

    // 导图：左缘 / 顶部 / 行盒全部按 mindMetrics × k 精确对齐静态段落；
    // 卡片：保持原有带边框样式（select→再点编辑），形态不变。
    final double left = mindMetrics == null
        ? screenRect.left
        : screenRect.left + mindMetrics.textBox.left * k;
    final double top = mindMetrics == null
        ? screenRect.top
        : screenRect.top + mindMetrics.origin.dy * k;
    final double width = mindMetrics == null
        ? screenRect.width
        : mindMetrics.textBox.width * k;
    final double height = mindMetrics == null
        ? screenRect.height
        : mindMetrics.lineBox * k; // 单行行盒；SizedBox 钉死，不再靠 center

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: Material(
        color: Colors.transparent,
        child: Focus(
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent) {
              if (event.logicalKey == LogicalKeyboardKey.escape) {
                controller.cancelEdit();
                return KeyEventResult.handled;
              }
              // 导图节点模式：结构操作优先于普通文本提交。
              final String? editingNodeId = controller.editingNodeId;
              if (editingNodeId != null) {
                final bool shift = HardwareKeyboard.instance.isShiftPressed;
                final TextEditingController? tc = controller.textEditController;
                // commitEdit 会清编辑态 ⇒ 先存 itemId，之后重进编辑要用。
                final String? itemId = controller.editingItemId;
                if (itemId == null) return KeyEventResult.ignored;
                if (event.logicalKey == LogicalKeyboardKey.tab) {
                  // Tab 提交当前文本 → 加/提升节点（新节点自动进编辑）。
                  controller.commitEdit();
                  final String? nextId = controller.editMindNode(
                    shift ? 'outdent' : 'child',
                    itemId,
                    editingNodeId,
                  );
                  if (nextId != null) {
                    controller.beginMindNodeEdit(itemId, nextId);
                  }
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.enter &&
                    !HardwareKeyboard.instance.isControlPressed) {
                  controller.commitEdit();
                  final String? nextId = controller.editMindNode(
                    'sibling',
                    itemId,
                    editingNodeId,
                  );
                  if (nextId != null) {
                    controller.beginMindNodeEdit(itemId, nextId);
                  }
                  return KeyEventResult.handled;
                }
                if ((event.logicalKey == LogicalKeyboardKey.delete ||
                        event.logicalKey == LogicalKeyboardKey.backspace) &&
                    (tc?.text.isEmpty ?? false)) {
                  controller.cancelEdit(); // 空文本：丢弃本次改动
                  controller.editMindNode('delete', itemId, editingNodeId);
                  return KeyEventResult.handled;
                }
              }
              if (event.logicalKey == LogicalKeyboardKey.enter &&
                  !HardwareKeyboard.instance.isControlPressed) {
                controller.commitEdit();
                return KeyEventResult.handled;
              }
              // 格式快捷键：Ctrl+B/I/U
              if (HardwareKeyboard.instance.isControlPressed) {
                final TextEditingController? textCtrl = controller.textEditController;
                if (textCtrl == null) return KeyEventResult.ignored;
                final TextSelection sel = textCtrl.selection;
                if (!sel.isValid) return KeyEventResult.ignored;
                final String text = textCtrl.text;
                final int start = sel.start;
                final int end = sel.end;
                String marker = '';
                if (event.logicalKey == LogicalKeyboardKey.keyB) {
                  marker = '**';
                } else if (event.logicalKey == LogicalKeyboardKey.keyI) {
                  marker = '*';
                } else if (event.logicalKey == LogicalKeyboardKey.keyU) {
                  marker = '__';
                } else {
                  return KeyEventResult.ignored;
                }
                // 插入 markdown 标记
                final String newText = text.replaceRange(
                  start,
                  end,
                  '$marker${text.substring(start, end)}$marker',
                );
                textCtrl.text = newText;
                textCtrl.selection = TextSelection.collapsed(
                  offset: end + marker.length * 2,
                );
                return KeyEventResult.handled;
              }
            }
            return KeyEventResult.ignored;
          },
          // 导图节点：裸 EditableText（无 InputDecorator 的 content-height 口径），
          // 行盒由外层 SizedBox(height) 钉死、垂直位置由 layoutText.origin 算好，
          // 与静态 ui.Paragraph 逐像素一致。卡片保留 TextField 的带框样式。
          child: isNode
              ? EditableText(
                  key: const ValueKey<String>('mind-node-editor'),
                  controller: controller.textEditController!,
                  focusNode: _editFocus,
                  autofocus: true,
                  style: TextStyle(
                    fontSize: fontSize,
                    color: inkColor,
                    height: MindMapMetrics.lineHeight,
                    fontFeatures: kCanvasPalt,
                  ),
                  cursorColor: accentColor,
                  backgroundCursorColor: accentColor.withValues(alpha: 0.3),
                  selectionColor: accentColor.withValues(alpha: 0.3),
                  selectionControls: materialTextSelectionControls,
                  textAlign: TextAlign.center,
                  onEditingComplete: controller.commitEdit,
                )
              : TextField(
                  key: const ValueKey<String>('card-text-editor'),
                  controller: controller.textEditController,
                  autofocus: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontSize: fontSize,
                    color: inkColor,
                    height: 1.4,
                    fontFeatures: kCanvasPalt,
                  ),
                  decoration: InputDecoration(
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(color: accentColor, width: 2),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(color: accentColor, width: 2),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(color: accentColor, width: 2),
                    ),
                    contentPadding: EdgeInsets.all(8 * scale),
                    fillColor: backgroundColor,
                    filled: true,
                    isDense: true,
                  ),
                  onTapOutside: (_) => controller.commitEdit(),
                ),
        ),
      ),
    );
  }
}
