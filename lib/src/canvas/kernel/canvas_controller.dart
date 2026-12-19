import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter/widgets.dart';

import 'canvas_ai.dart';
import 'canvas_camera.dart';
import 'canvas_item_cache.dart';
import 'canvas_document.dart';
import 'canvas_edit_session.dart';
import 'canvas_edge.dart';
import 'canvas_insert_defaults.dart';
import 'canvas_item.dart';
import 'canvas_media.dart';
import 'canvas_mindmap.dart';
import 'canvas_palette.dart';
import 'canvas_raster.dart';
import 'canvas_snap.dart';

/// 工具状态机：每种工具的「按下」行为抽成独立处理器（见 `canvas_tool_handler.dart`）。
part 'canvas_tool_handler.dart';

/// 变换手势类型：移动（顶边中点手柄）/ 四角缩放 / 旋转。
enum _GripKind { move, corner, rotate }

/// 手势起点快照（落账时比对 rect + angle）。
class _TransformStart {
  _TransformStart(this.item, this.rect, this.angle);

  final CanvasItem item;
  final Rect rect;
  final double angle;
}

/// 多个 item 的世界并集包围盒。
Rect _unionBounds(List<CanvasItem> items) {
  Rect result = items.first.bounds;
  for (int i = 1; i < items.length; i++) {
    result = result.expandToInclude(items[i].bounds);
  }
  return result;
}

/// 拉线松手落在空白处时的待定请求（2026-12-03，Capacities 式持续生长）。
/// 内核只暴露这个状态，由视图层弹创建菜单——内核不依赖任何 UI 组件。
typedef ConnectDropRequest = ({
  CanvasItem from,
  CanvasSide? fromSide,
  Offset world,
});

/// 可插入的画布块类型（右键创建菜单 / 命令面板 / 快捷键共用）。
///
/// 2026-12-03 定：画布是无限输入图，节点是各类功能块，文本只是其一。
/// `aiImage` 不经这里（走选区生成），故不列入。
enum CanvasInsertKind {
  card,
  image,
  shape,
  mindMap,
  group,
}

/// 当前工具。
enum CanvasTool {
  /// 框选（选中后可整体删除 / 后续移动）。
  select,

  /// 抓手（平移视图）。
  pan,

  /// 画形状：**按住拖拽定尺寸**；点一下则落一个默认大小。
  shape,

  /// 连线：选工具后从一个 **item** 拖到另一个 **item**，松手即建一条
  /// [CanvasEdge]（端点存 itemId，binding）。点已有连线则选中它（再 Delete 删除）。
  connect,
}

/// 画布控制器：相机 + 文档 + 工具状态 + **输入流水线**。
///
/// ## 为什么用裸 [Listener] 而不是 GestureDetector
/// 画布要自己裁决"左键=选择/绘制、中键/空格=平移、滚轮=平移·Ctrl+滚轮=缩放"
/// 这套桌面语义（官方手势栈的竞技场裁决不了）；2026-11-22 移除手写/掌拒后
/// 已不需要 pressure/size，但 Listener 仍是最直接的输入入口。
class CanvasController extends ChangeNotifier {
  CanvasController({
    CanvasCamera? camera,
    CanvasDocument? document,
    this.generator = const LocalStubGenerator(),
    String Function()? newBlockId,
  }) : camera = camera ?? CanvasCamera(),
       document = document ?? CanvasDocument(),
       newBlockId = newBlockId ?? _defaultBlockId;

  /// 新建卡片.txt 时用的 blockId 发生器。内核不依赖 uuid（架构白名单只放行
  /// dart:/flutter/），由宿主注入 `Uuid().v4`；默认实现仅供纯逻辑测试用。
  final String Function() newBlockId;
  static int _blockIdSeq = 0;
  static String _defaultBlockId() => 'block-local-${++_blockIdSeq}';

  final CanvasCamera camera;
  final CanvasDocument document;

  /// 静态层 Picture 缓存（跨 painter 实例存活，见 `CanvasItemLayerCache`）。
  /// 拖动单项时其余 item 不重绘——base bench 实测 3.3× 加速。
  final CanvasItemLayerCache itemLayerCache = CanvasItemLayerCache();

  /// 吸附引擎（移动/缩放时对齐到其他 item）。
  final SnapEngine snapEngine = SnapEngine();

  /// AI 生成器（依赖倒置）：默认离线桩，可替换为网络后端。
  final AiGenerator generator;

  /// 宿主注入的**图片拾取器**（弹文件选择器 + 复制进数据目录），返回要插入的
  /// 绝对路径列表；空列表 = 用户取消。内核不碰文件选择器（依赖倒置，同
  /// [newBlockId] / [generator]）。
  ///
  /// null（默认，纯逻辑测试 / 无宿主）⇒ 图片动作退回 [insertBlock] 的占位框。
  Future<List<String>> Function()? pickImagePaths;

  // ───────────────────────── 工具与笔刷状态 ─────────────────────────

  /// 默认"选择"（2026-12-10）：工具组精简为 选择/连线 后，默认必须落在一枚
  /// 可见按钮上——否则进画布没有任何高亮，用户不知道当前在什么工具。
  /// 行为不变：选择工具的待定按下超阈值即平移（定稿的"任意位置拖动=平移"），
  /// 空格仍可临时切抓手（[spacePanning]）。
  CanvasTool tool = CanvasTool.select;

  /// AI 生成提示词（由宿主页面绑定输入框设置；内核保持 Material-free）。
  String aiPrompt = '';

  /// 空白处是否按空格临时切抓手（由页面按键状态驱动）。
  bool spacePanning = false;

  // ───────────────────────── 交互中的临时状态 ─────────────────────────

  Size _viewport = Size.zero;
  Size get viewport => _viewport;

  // ───────────────────────── 文本编辑态（点选中→再点） ─────────────────────────

  /// 当前编辑会话；null = 未在编辑。编辑目标、文本控制器、原文字隐藏
  /// 全部由它承载（见 [EditSession]），不再各存一个字段。
  EditSession? _edit;

  /// 是否正在编辑。
  bool get isEditing => _edit != null;

  /// 正在编辑的 item id（UI 层据此定位 overlay）。
  String? get editingItemId => _edit?.itemId;

  /// 正在编辑的导图节点 id（UI 层据此定位节点矩形 / 单选行输入）。
  String? get editingNodeId => _edit?.nodeId;

  /// 编辑态的文本控制器（UI 层绑定 TextField）。
  TextEditingController? get textEditController => _edit?.controller;

  /// 进入卡片文本编辑态。非 CardItem 则忽略。
  void beginEdit(String itemId) {
    final CanvasItem? item = document.itemById(itemId);
    if (item is! CardItem) return;
    _beginSession(
      EditSession(
        itemId: itemId,
        nodeId: null,
        initialText: item.text,
        // 卡片静态渲染走 RichTextParser（markdown 行内样式）⇒ 编辑态同语法
        // 所见即所得（定界符隐藏、强调段直接上样式）。
        markdown: true,
      ),
    );
    // 隐藏原静态文字：编辑浮层与静态段落逐像素同口径接管文字区，不隐藏会叠影。
    item.hideText = true;
    notifyListeners();
  }

  /// 进入导图节点编辑态。非 MindMapItem / 节点不存在则忽略。
  ///
  /// 编辑前先克隆整棵旧树作命令的 `oldRoot`——用户改动期间**不就地写** root，
  /// 提交时才一次性替换（保证 cancel 能真正丢弃）。
  void beginMindNodeEdit(String itemId, String nodeId) {
    final CanvasItem? item = document.itemById(itemId);
    if (item is! MindMapItem) return;
    final r = findMindNode(item.root, nodeId);
    if (r.node == null) return;
    _beginSession(
      EditSession(itemId: itemId, nodeId: nodeId, initialText: r.node!.text),
    );
    // 隐藏原节点文字：浮层 TextField 会逐像素接管它的位置。
    item.hiddenTextNodeId = nodeId;
    notifyListeners();
  }

  /// 开启新会话：已有会话则先提交（保存），再替换 ⇒ 任何时刻最多一个会话。
  void _beginSession(EditSession session) {
    if (_edit != null) commitEdit();
    _edit = session;
  }

  /// 提交编辑（保存 + 退出编辑态）。文本没变则直接退出。
  void commitEdit() {
    final EditSession? edit = _edit;
    if (edit == null) return;
    final String newText = edit.controller.text;
    final CanvasItem? item = document.itemById(edit.itemId);
    if (item is CardItem && edit.nodeId == null) {
      final String oldText = item.text;
      if (oldText != newText) {
        final Rect oldRect = item.rect;
        item.text = newText;
        // 卡片随内容长高（多行/长文提交后不被 clipRect 裁掉）：只增不减（缩短
        // 不回缩，避免手动拉大的卡片被文字一提交就弹回去）。与文本同一条撤销命令。
        final double needed =
            CardMetrics.padding * 2 + item.measureTextHeight(newText);
        if (needed > item.rect.height) {
          item.rect = Rect.fromLTWH(
            item.rect.left,
            item.rect.top,
            item.rect.width,
            needed.ceilToDouble(),
          );
        }
        document.updateCardText(
          edit.itemId,
          oldText,
          newText,
          oldRect: oldRect,
          newRect: item.rect,
        );
      }
    } else if (item is MindMapItem && edit.nodeId != null) {
      final r = findMindNode(item.root, edit.nodeId!);
      if (r.node != null && r.node!.text != newText) {
        final MindNode oldRoot = item.root.clone();
        r.node!.text = newText; // 就地改
        item.invalidateLayout();
        document.updateMindMapTree(item.id, oldRoot, item.root.clone());
      }
    }
    _endEdit();
  }

  /// 导图节点的结构编辑（Enter 同级 / Tab 子级 / Shift+Tab 提升 / Delete 删）。
  ///
  /// 统一走"克隆旧树 → 纯函数改 → 落一条命令 → 重排 → 重进新节点编辑态"：
  /// 一次操作一条撤销，不与文本提交混在一起。返回新节点 id（供 UI 重进编辑）。
  String? editMindNode(String op, String itemId, String nodeId) {
    final CanvasItem? item = document.itemById(itemId);
    if (item is! MindMapItem) return null;

    final MindNode oldRoot = item.root.clone();
    MindNode? newNode;
    bool removed = false;
    switch (op) {
      case 'sibling':
        newNode = mindAddSibling(item.root, nodeId);
      case 'child':
        newNode = mindAddChild(item.root, nodeId);
      case 'outdent':
        newNode = mindIndentLess(item.root, nodeId);
      case 'delete':
        removed = mindRemoveNode(item.root, nodeId);
    }
    if (newNode == null && !removed) return null;
    item.invalidateLayout();
    // 固定世界字号后布局不再缩进 rect ⇒ 树变大时把 rect 撑到装得下（只增不减）。
    item.ensureRectFitsLayout();
    document.updateMindMapTree(itemId, oldRoot, item.root.clone());
    // 编辑态由调用方管理（它先 commit/cancel 再重进新节点）。
    return newNode?.id;
  }

  /// 取消编辑（丢弃改动 + 退出编辑态）。导图节点的改动本就没写入 root ⇒ 天然丢弃。
  void cancelEdit() {
    _endEdit();
  }

  void _endEdit() {
    final EditSession? edit = _edit;
    if (edit == null) return;
    final CanvasItem? item = document.itemById(edit.itemId);
    if (item is MindMapItem) item.hiddenTextNodeId = null;
    if (item is CardItem) item.hideText = false;
    _edit = null;
    edit.dispose();
    notifyListeners();
  }

  /// 文档变动后校正编辑态（2026-12-13）：撤销/重做/删除可能让正在编辑的
  /// 目标消失（item 被删、导图节点被移除）⇒ 直接收口，避免向幽灵对象写文本
  /// 或让隐藏标记（hiddenTextNodeId）残留。
  void _reconcileEdit() {
    final EditSession? edit = _edit;
    if (edit == null) return;
    final CanvasItem? item = document.itemById(edit.itemId);
    final bool stillThere = item is MindMapItem && edit.nodeId != null
        ? findMindNode(item.root, edit.nodeId!).node != null
        : item is CardItem && edit.nodeId == null;
    if (!stillThere) _endEdit();
  }

  Rect? _marquee;
  Rect? get marquee => _marquee;

  /// 形状工具当前要画的种类（由插入面板选定）。
  CanvasShapeKind _shapeKind = CanvasShapeKind.rectangle;
  CanvasShapeKind get shapeKind => _shapeKind;

  /// 形状工具**拖拽中的预览框**（世界坐标）；没在拖就是 null。
  Rect? _shapeDraft;
  Rect? get shapeDraft => _shapeDraft;

  /// 本次形状拖拽的起点（世界坐标 + 屏幕坐标）。屏幕那份用来判定"这是点还是拖"
  /// ——世界位移随缩放变化，当阈值不可靠。
  Offset? _shapeStartWorld;
  Offset? _shapeStartScreen;

  /// 选中的 item。
  final List<CanvasItem> _selectedItems = <CanvasItem>[];
  List<CanvasItem> get selectedItems =>
      List<CanvasItem>.unmodifiable(_selectedItems);

  /// 是否有任何选区（页面据此显示删除按钮）。连线选中（[selectedEdge]）也算。
  bool get hasSelection =>
      _selectedItems.isNotEmpty || _selectedEdge != null;

  /// 当前唯一选中的**卡片**（块可迁移 #5 用：把这张卡片发回它的文档）。
  /// 不是恰好一张卡片选中、或选中的不是卡片则返回 null。
  CardItem? get selectedCard {
    if (_selectedItems.length != 1) return null;
    final CanvasItem item = _selectedItems.single;
    return item is CardItem ? item : null;
  }

  /// 把选中的卡片**从画布移除**（内存），并返回它的 `blockId`（供上层把块迁回文档）。
  ///
  /// 只做内存侧：卡片摘除 + 选区清空 + 通知。块内容"搬去文档"的持久化由上层
  /// （持有 [NoteStore] 的宿主）用 `blockId` 调 [NoteStore.moveBlockToDocument] 完成——
  /// 控制器刻意不碰数据库（见 `CanvasController` 类注释的 DB 隔离）。
  /// 没有选中卡片则返回 null、不动任何状态。
  String? detachSelectedCard() {
    final CardItem? card = selectedCard;
    if (card == null) return null;
    document.removeItems(<CanvasItem>[card]);
    _selectedItems.clear();
    notifyListeners();
    return card.blockId;
  }

  /// 收藏 / 取消收藏选中的卡片（2026-11-20 用户定）：翻 `promotedAt`
  /// （同 `Note.promotedAt` 语义——同时充当"是否收藏"与"收藏时间"）。
  ///
  /// 只做内存侧（见类注释的 DB 隔离），持久化由上层防抖保存。收藏卡片在画布
  /// **浮顶**（移到 z 序末尾 = 最后画 = 最上层）。
  void toggleFavoriteSelectedCard() {
    final CardItem? card = selectedCard;
    if (card == null) return;
    card.promotedAt = card.promotedAt == null ? DateTime.now() : null;
    // 浮顶：收藏卡片移到 z 序末尾（最后画 = 最上层）；取消收藏不动 z 序。
    if (card.promotedAt != null) {
      document.removeItems(<CanvasItem>[card]);
      document.addItem(card);
    }
    notifyListeners();
  }

  /// 当前选区的世界包围盒（进行中的框选 + 已选中的 item），无选区返回 null。
  /// UI 的"生成"按钮据此定位并判断是否有有效选区。
  Rect? get selectionBounds {
    Rect? result;
    if (_marquee != null) result = _marquee!;
    for (final CanvasItem item in _selectedItems) {
      result = result == null
          ? item.bounds
          : result.expandToInclude(item.bounds);
    }
    return result;
  }

  // ───────────────────────── 连线（交互中 + 选中） ─────────────────────────

  /// 连线工具下，拖动起点卡片（[onPointerUp] 命中另一张卡片才落账）。
  CanvasItem? _pendingFrom;

  /// 连线预览的当前光标世界坐标（随 pointer move 更新）。
  Offset? _pendingCursor;

  /// 拉线落空的待定请求：有值时视图层弹「新建块」菜单（2026-12-03）。
  ConnectDropRequest? _connectDropRequest;
  ConnectDropRequest? get pendingConnectDrop => _connectDropRequest;

  /// 当前选中的连线（点已有连线选中；Delete 删除）。
  CanvasEdge? _selectedEdge;

  /// 选中的连线（世界几何，供浮层高亮）。
  CanvasEdge? get selectedEdge => _selectedEdge;

  /// 预览连线（世界几何）：从起点卡片朝向光标的端口 → 光标点。
  /// 仅在连线工具拖动中非空。
  EdgeGeometry? get pendingEdgeGeometry {
    final CanvasItem? from = _pendingFrom;
    final Offset? cursor = _pendingCursor;
    if (from == null || cursor == null) return null;
    // 起点端口由**按下位置**决定（缺口1）；缺省才回落到"朝向光标"。
    final CanvasSide side = _pendingFromSide ?? _sideTowards(from.rect, cursor);
    return EdgeGeometry(
      from: CanvasEdges.anchorOf(from.rect, side),
      to: cursor,
      fromSide: side,
    );
  }

  /// 选中连线的世界几何（供浮层高亮）。
  EdgeGeometry? get selectedEdgeGeometry {
    final CanvasEdge? e = _selectedEdge;
    if (e == null) return null;
    // 端点查找：优先用 itemId（任意 item），回落到 blockId（旧存档兼容）。
    final CanvasItem? from = e.fromItemId != null
        ? document.itemById(e.fromItemId!)
        : document.itemByBlockId(e.fromId);
    final CanvasItem? to = e.toItemId != null
        ? document.itemById(e.toItemId!)
        : document.itemByBlockId(e.toId);
    if (from == null || to == null) return null;
    return CanvasEdges.geometryOf(e, from.rect, to.rect);
  }

  /// 连线命中容差（**屏幕像素**，使用时换算成世界单位）。
  static const double _edgeHitTolerance = 6;

  /// 矩形哪条边最朝向 [point]（连线起点端口的选择）。
  static CanvasSide _sideTowards(Rect rect, Offset point) {
    final double dx = point.dx - rect.center.dx;
    final double dy = point.dy - rect.center.dy;
    if (dx.abs() >= dy.abs()) {
      return dx >= 0 ? CanvasSide.right : CanvasSide.left;
    }
    return dy >= 0 ? CanvasSide.bottom : CanvasSide.top;
  }

  /// 端口对边（端点拖改的预览用：活动端沿用固定端口的**反向**）。
  static CanvasSide _opposite(CanvasSide s) => switch (s) {
    CanvasSide.top => CanvasSide.bottom,
    CanvasSide.bottom => CanvasSide.top,
    CanvasSide.left => CanvasSide.right,
    CanvasSide.right => CanvasSide.left,
  };

  /// 端口"边缘带"宽度（**屏幕像素**）：按下/松开落在距某条边这么近的位置，
  /// 就**手动指定**那条边；落在卡片中部则返回 null（交给自动选端口）。
  static const double _portZoneTolerance = 28;

  /// [point] 落在 [rect] 边缘带内 ⇒ 返回那条边；落在中部/外部 ⇒ null（自动）。
  CanvasSide? _portAt(Rect rect, Offset point) {
    final double zone = _edgeZoneOf(rect);
    final double dLeft = point.dx - rect.left;
    final double dRight = rect.right - point.dx;
    final double dTop = point.dy - rect.top;
    final double dBottom = rect.bottom - point.dy;
    final double d = math.min(math.min(dLeft, dRight), math.min(dTop, dBottom));
    if (d < 0 || d > zone) return null;
    if (d == dLeft) return CanvasSide.left;
    if (d == dRight) return CanvasSide.right;
    if (d == dTop) return CanvasSide.top;
    return CanvasSide.bottom;
  }

  /// 边缘带宽度（世界单位）：随缩放保持屏幕观感一致，并封顶到卡片短边的 1/3，
  /// 免得小卡片上四条带叠在一起、方向失去意义。
  double _edgeZoneOf(Rect rect) {
    final double zone = camera.toWorld(_portZoneTolerance);
    final double cap = rect.shortestSide / 3;
    return zone < cap ? zone : cap;
  }

  /// 连线工具下，起点卡片上**按下位置**决定的起始端口（"从哪条边拉出"，缺口1）。
  CanvasSide? _pendingFromSide;

  /// 端点拖改（缺口4）：正在拖的连线、拖的是哪一端、当前光标世界坐标。
  CanvasEdge? _edgeGripEdge;
  bool _edgeGripIsFrom = false;
  Offset? _edgeGripCursor;

  /// 端点把手命中容差（**屏幕像素**）。
  static const double _edgeGripTolerance = 9;

  /// 端点拖改预览（世界几何，虚线）：固定另一端，活动端跟光标。
  /// 非拖动中返回 null。
  EdgeGeometry? get edgeGripPreview {
    final CanvasEdge? edge = _edgeGripEdge;
    final Offset? cursor = _edgeGripCursor;
    if (edge == null || cursor == null) return null;
    final CanvasItem? from = document.itemByBlockId(edge.fromId);
    final CanvasItem? to = document.itemByBlockId(edge.toId);
    if (from == null || to == null) return null;
    final (CanvasSide, CanvasSide) auto = CanvasEdges.autoSides(
      from.rect,
      to.rect,
    );
    if (_edgeGripIsFrom) {
      final CanvasSide ts = edge.toSide ?? auto.$2;
      return EdgeGeometry(
        from: cursor,
        to: CanvasEdges.anchorOf(to.rect, ts),
        fromSide: _opposite(ts),
        toSide: ts,
      );
    }
    final CanvasSide fs = edge.fromSide ?? auto.$1;
    return EdgeGeometry(
      from: CanvasEdges.anchorOf(from.rect, fs),
      to: cursor,
      fromSide: fs,
      toSide: _opposite(fs),
    );
  }

  int? _activePointer;
  int? _panPointer;
  Offset? _panLast;
  Offset? _marqueeStart;

  // 选择工具下的「待定按下」：先记下起点，抬手没动 = tap，动了超阈值才转成
  // 平移或框选。手柄命中不进这里——手柄是固定区域，按下即进入对应变换手势。
  int? _pendingPointer;
  Offset? _pendingScreen;
  bool _pendingShift = false;
  CanvasItem? _pendingItem;

  /// Shift 键状态读取器。默认读全局 [HardwareKeyboard]（有 binding 时）；
  /// 纯逻辑测试无 binding 时回落 false，也可注入确定性实现。
  bool Function() _shiftPressed = _readShiftPressed;
  set shiftPressedForTesting(bool Function() reader) => _shiftPressed = reader;

  static bool _readShiftPressed() {
    // 纯逻辑单测没有 binding ⇒ 回落 false；真机 / widget 测试走正常路径。
    try {
      return HardwareKeyboard.instance.isShiftPressed;
    } on Object {
      return false;
    }
  }

  // item 拖动 / 缩放的交互中状态：
  // 拖动 = 起点快照（多选一起动），缩放 = 单选 + 被拖的角。
  Offset? _moveStartWorld;
  Map<CanvasItem, Rect>? _moveStartRects;
  CanvasHandle? _resizeHandle; // 单选四角缩放
  Rect? _resizeStartRect;
  double _resizeStartAngle = 0;

  // 多选整体缩放 / 旋转手势状态：
  _GripKind? _gripKind;
  Rect? _groupStartRect; // 多选整体缩放的起始并集框
  Offset? _gripFixedCorner; // 缩放锚定的对角（世界）
  Offset? _gripStartCorner; // 被拖动角（世界）
  Offset? _gripGroupCenter; // 旋转中心（世界）
  double? _gripStartPointerAngle; // 旋转起点指针角
  List<_TransformStart>? _transformStarts; // 所有选中 item 的起点
  Offset? _gripStartWorld; // move 手柄的手势起点（世界坐标）

  void setViewport(Size size) {
    if (_viewport == size) return;
    _viewport = size;
    notifyListeners();
  }

  void setTool(CanvasTool value) {
    if (tool == value) return;
    tool = value;
    _selectedItems.clear();
    _selectedEdge = null;
    _pendingFrom = null;
    _pendingCursor = null;
    _pendingFromSide = null;
    _connectDropRequest = null;
    _edgeGripEdge = null;
    _edgeGripCursor = null;
    notifyListeners();
  }

  /// 进入形状工具（插入面板的"矩形 / 椭圆"调它）。
  ///
  /// 与"直接落一个图形"的区别：**不立刻落图形**，而是让接下来的拖拽去定尺寸
  /// ——这才像个工具（见 [CanvasTool.shape] 的说明）。
  void setShapeTool(CanvasShapeKind kind) {
    _shapeKind = kind;
    setTool(CanvasTool.shape);
  }

  void setSpacePanning(bool value) {
    if (spacePanning == value) return;
    spacePanning = value;
    notifyListeners();
  }

  ///
  /// 三个笔刷 setter 都要 `notifyListeners`：工具条上的"当前墨色"圆点靠它刷新
  /// ——只改字段的话用户改完颜色看不到任何反馈。
  void undo() {
    document.undo();
    refreshStaleness();
    _pruneEdgeSelection();
    _reconcileEdit();
    notifyListeners();
  }

  void redo() {
    document.redo();
    refreshStaleness();
    _pruneEdgeSelection();
    _reconcileEdit();
    notifyListeners();
  }

  /// 选中的连线若已不在文档（撤销/重做把它删了）⇒ 清掉——否则浮层会画出
  /// 一条**幽灵高亮**（普通连线已没了，高亮还在），且删除按钮会误显示。
  void _pruneEdgeSelection() {
    final CanvasEdge? e = _selectedEdge;
    if (e == null) return;
    if (!document.edges.any((CanvasEdge other) => other.id == e.id)) {
      _selectedEdge = null;
    }
  }

  /// 缩放（[focal] 缺省取视口中心）。
  void zoomBy(double factor, {Offset? focal}) {
    camera.zoomAt(focal ?? _viewport.center(Offset.zero), factor);
    notifyListeners();
  }

  /// 重置缩放为 **100%**（视口中心不动）。工具栏的倍数徽标点一下就回到这里。
  void resetZoom() {
    camera.setScaleAt(_viewport.center(Offset.zero), 1.0);
    notifyListeners();
  }

  /// 适应内容：把所有内容装进视口（2026-12-10 对标 tldraw/Miro 修正）。
  ///
  /// 三条口径（见 `docs` / 项目约定）：
  /// ① **只缩不放**：`maxScale = 当前 scale`——小内容不会被放大到 400%，
  ///    对应 tldraw `zoomToBounds(..., {targetZoom: 1})` / Miro fit 停在 100%。
  /// ② **留白自适应**：`inset = min(128, 视口宽 × 0.28)`（tldraw 官方口径），
  ///    大屏留白大、小屏留白小；此前写死 24px 在大屏上贴边。
  /// ③ **分组框不主导取景**：group 是容器不是内容，一个空的大 group 不该
  ///    把真正的卡片缩成蚂蚁——从 bounds 里排除（对标 tldraw frame 会主导
  ///    的做法，但我们的 group 语义是「框住一组」而非内容本身，故排除）。
  void fitToContent() {
    final Rect? bounds = _contentBoundsExcludingGroups();
    if (bounds == null || bounds.isEmpty || _viewport.isEmpty) return;
    final double inset = math.min(128, _viewport.width * 0.28);
    camera.fit(bounds, _viewport, padding: inset, maxScale: camera.scale);
    notifyListeners();
  }

  /// 参与「适应内容」的包围盒：排除分组框（容器，不是内容）。
  Rect? _contentBoundsExcludingGroups() {
    Rect? result;
    for (final CanvasItem item in document.items) {
      if (item is CanvasGroupItem) continue;
      result = result == null ? item.bounds : result.expandToInclude(item.bounds);
    }
    return result;
  }

  /// 把某件 item 带到**视口中心**（画布内搜索"带我去看"用，2026-11-21）。
  ///
  /// 缩放策略：**不放大**——保持用户当前比例（突然放大到 400% 会眩晕），
  /// 只有当这件 item 比视口还大时才缩到刚好放下。移动用"中心对齐"而非
  /// `camera.fit`，避免小卡片把视口拉到极限倍率。
  void focusItem(CanvasItem item) {
    final Rect r = item.rect;
    if (r.isEmpty || _viewport.isEmpty) return;
    const double padding = 48;
    final double fitScale = math
        .min(
          (_viewport.width - padding) / r.width,
          (_viewport.height - padding) / r.height,
        )
        .clamp(camera.minScale, camera.maxScale);
    final double nextScale = math.min(camera.scale, fitScale);
    if (nextScale != camera.scale) {
      camera.setScaleAt(_viewport.center(Offset.zero), nextScale);
    }
    final Offset screenCenter = camera.worldToScreen(r.center);
    camera.panBy(_viewport.center(Offset.zero) - screenCenter);
    notifyListeners();
  }

  /// 改**所选形状**的样式（属性面板的唯一入口）。一次调用 = 一条撤销命令。
  ///
  /// 只作用于选中的 [ShapeItem]（笔迹与图片没有这个面板）。参数传 null 表示
  /// "这一项不动"——改色时不该顺带把粗细重置回默认值。
  ///
  /// 值没真变时不记命令（`setItemStyles` 内部按差异过滤），所以拖滑杆不会把
  /// 撤销栈刷满。
  void updateSelectedShapeStyle({
    Color? color,
    double? strokeWidth,
    bool? filled,
  }) {
    final List<(ShapeItem, ShapeStyle)> changes = <(ShapeItem, ShapeStyle)>[];
    for (final CanvasItem item in _selectedItems) {
      if (item is! ShapeItem) continue;
      final ShapeStyle before = item.style;
      item.applyStyle(
        ShapeStyle(
          color: color ?? before.color,
          // 只在**显式传入**时钳制：老存档里的越界值不该因为改个颜色被改掉。
          strokeWidth: strokeWidth == null
              ? before.strokeWidth
              : strokeWidth.clamp(1, 24),
          filled: filled ?? before.filled,
        ),
      );
      changes.add((item, before));
    }
    if (changes.isEmpty) return;
    document.setItemStyles(changes);
    notifyListeners();
  }

  /// 给选中的 item 设置**语义色槽位**（一次操作 = 一条撤销命令）。
  ///
  /// 只有卡片与思维导图支持槽位（覆盖了基类的读写口）；选中的形状/图片会被基类的
  /// 空 setter 忽略，不影响它们自己的颜色面板。`null` = 回到"跟随主题"。
  void setSelectedColorSlot(CanvasColorSlot? slot) {
    if (_selectedItems.isEmpty) return;
    final List<(CanvasItem, CanvasColorSlot?)> changes =
        <(CanvasItem, CanvasColorSlot?)>[];
    for (final CanvasItem item in _selectedItems) {
      final CanvasColorSlot? before = item.colorSlot;
      if (before == slot) continue;
      item.colorSlot = slot;
      changes.add((item, before));
    }
    if (changes.isEmpty) return;
    document.setItemColorSlots(changes);
    notifyListeners();
  }

  /// 改选中连线的**起点**形状（一次操作 = 一条撤销命令）。
  ///
  /// 没选中连线时静默忽略；形状没变也不记命令（避免 Ctrl+Z 刷满）。
  void setSelectedEdgeStartShape(EdgeEndpointShape shape) {
    final CanvasEdge? old = _selectedEdge;
    if (old == null || old.startShape == shape) return;
    final CanvasEdge next = CanvasEdge(
      id: old.id,
      // 2026-12-03：itemId 端点（形状/图片/导图）必须一起带上，否则非卡片
      // 边改一次形状就降级成空 blockId ⇒ 悬空、不画、存储层也丢行。
      fromItemId: old.fromItemId,
      toItemId: old.toItemId,
      fromId: old.fromId,
      toId: old.toId,
      fromSide: old.fromSide,
      toSide: old.toSide,
      startShape: shape,
      endShape: old.endShape,
      props: old.props,
    );
    document.updateEdge(next);
    _selectedEdge = next;
    notifyListeners();
  }

  /// 改选中连线的**终点**形状（一次操作 = 一条撤销命令）。
  void setSelectedEdgeEndShape(EdgeEndpointShape shape) {
    final CanvasEdge? old = _selectedEdge;
    if (old == null || old.endShape == shape) return;
    final CanvasEdge next = CanvasEdge(
      id: old.id,
      fromItemId: old.fromItemId,
      toItemId: old.toItemId,
      fromId: old.fromId,
      toId: old.toId,
      fromSide: old.fromSide,
      toSide: old.toSide,
      startShape: old.startShape,
      endShape: shape,
      props: old.props,
    );
    document.updateEdge(next);
    _selectedEdge = next;
    notifyListeners();
  }

  /// 设置选中连线的**关系标签**（2026-12-03）：写进 `props['label']`，
  /// 一次操作 = 一条撤销命令。标签存在 props 里，不新增字段/不占 DB 列。
  void setSelectedEdgeLabel(String label) {
    final CanvasEdge? old = _selectedEdge;
    if (old == null || old.label == label) return;
    final Map<String, dynamic> props = <String, dynamic>{...old.props};
    if (label.isEmpty) {
      props.remove('label');
    } else {
      props['label'] = label;
    }
    final CanvasEdge next = CanvasEdge(
      id: old.id,
      fromItemId: old.fromItemId,
      toItemId: old.toItemId,
      fromId: old.fromId,
      toId: old.toId,
      fromSide: old.fromSide,
      toSide: old.toSide,
      startShape: old.startShape,
      endShape: old.endShape,
      props: props,
    );
    document.updateEdge(next);
    _selectedEdge = next;
    notifyListeners();
  }

  /// 统一插入入口：右键创建菜单 / 命令面板 / 快捷键都走这里，保证落点、
  /// 尺寸、选中、撤销口径一致（2026-12-03）。
  ///
  /// [worldPosition] 为空时落在视口中心；传入时用调用方给的世界坐标（右键
  /// 落点）。尺寸一律取 [CanvasInsertDefaults] 的固定世界值，与缩放无关。
  ///
  /// **图片**：这里只落**占位框**（`src=''`）。要真正拾取图片请走
  /// [insertImageBlock]（统一入口：有宿主拾取器时弹选择器落真图，没有才退回
  /// 占位框）——右键「新建」/ 拉线落空 / 插入面板 / 命令面板都是走它。
  CanvasItem insertBlock(
    CanvasInsertKind kind, {
    Offset? worldPosition,
    bool silent = false,
  }) {
    final Offset center = worldPosition ??
        camera.screenToWorld(viewport.center(Offset.zero));
    Rect boxFor(Size size) => Rect.fromCenter(
      center: center,
      width: size.width,
      height: size.height,
    );
    final CanvasItem item = switch (kind) {
      CanvasInsertKind.card => CardItem(
        rect: boxFor(CanvasInsertDefaults.card),
        blockId: newBlockId(),
      ),
      CanvasInsertKind.image => ImageItem(
        rect: boxFor(const Size.square(CanvasInsertDefaults.imageLongEdge)),
      ),
      CanvasInsertKind.shape => ShapeItem(
        rect: boxFor(CanvasInsertDefaults.shapeClick),
        kind: _shapeKind,
        color: const Color(0xFF161513),
      ),
      CanvasInsertKind.mindMap => newMindMapItem(
        rect: boxFor(CanvasInsertDefaults.mindMap),
      ),
      CanvasInsertKind.group => CanvasGroupItem(
        rect: boxFor(CanvasInsertDefaults.shapeClick),
      ),
    };
    document.addItem(item); // 进撤销栈，绝不直接改 _items。
    if (!silent) {
      setTool(CanvasTool.select);
      selectItems(<CanvasItem>[item]);
      notifyListeners();
      // 新建卡片立即进入编辑（落下来就能写字，不用再点一下）。silent 路径
      // （拉线落空/程序化建块）不自动聚焦，免得抢焦点。
      if (kind == CanvasInsertKind.card) beginEdit(item.id);
    }
    return item;
  }

  /// 从**已复制进数据目录**的文件插入一张图片，返回该 item（统一图片入口：
  /// 插入面板 / 右键「新建」/ 拉线落空 / 命令面板都落在这里）。
  ///
  /// 初始框按图片**像素宽高比**定（长边取 [CanvasInsertDefaults.imageLongEdge]
  /// 世界单位），所以不会把图拉变形；为此先解码一次（同时让首帧就画出真图，
  /// 不必等懒加载的下一帧）。世界尺寸固定，与插入时的缩放无关。
  ///
  /// 落点：[worldCenter] 给定时落在该世界坐标；空时落视口中心，并可按
  /// [screenOffset]（屏幕像素）错开多张。
  ///
  /// 路径约定：调用方负责把文件复制进应用数据目录（见 [NoteMediaService]），
  /// 传**绝对路径**进来——落盘时由 `MediaResolver` 换算成相对引用，画布因此自包含。
  Future<ImageItem> insertImageFromPath(
    String path, {
    Offset? worldCenter,
    Offset screenOffset = Offset.zero,
  }) async {
    final ImageItem item = await _buildImageItem(
      path,
      worldCenter: worldCenter,
      screenOffset: screenOffset,
    );
    document.addItem(item);
    setTool(CanvasTool.select);
    selectItems(<CanvasItem>[item]);
    return item;
  }

  /// 构造图片 item 并先解码一次（调整成像素宽高比），**不落账**——由调用方
  /// 决定何时 [CanvasDocument.addItem]（拉线落空要把它包进 batch 与连边一条撤销）。
  Future<ImageItem> _buildImageItem(
    String path, {
    Offset? worldCenter,
    Offset screenOffset = Offset.zero,
  }) async {
    const Size box = Size.square(CanvasInsertDefaults.imageLongEdge);
    final Offset center = worldCenter ??
        camera.screenToWorld(viewport.center(Offset.zero) + screenOffset);
    final Rect provisional = Rect.fromCenter(
      center: center,
      width: box.width,
      height: box.height,
    );
    final ImageItem item = ImageItem(rect: provisional, src: path);
    await item.load(onLoaded: () {});

    final ui.Image? img = item.image;
    if (img != null && img.height > 0) {
      final double height = box.width * img.height / img.width;
      item.rect = Rect.fromCenter(
        center: provisional.center,
        width: box.width,
        height: height,
      );
    }
    return item;
  }

  /// 图片插入的统一入口（右键「新建」/ 拉线落空 / 插入面板 / 命令面板共用）。
  ///
  /// - 宿主导入了 [pickImagePaths]：弹拾取器，逐张落**真图**（[worldPosition]
  ///   给定时以该世界坐标为落点、多张按世界偏移错开；否则落视口中心按屏幕
  ///   像素错开）。取消（空列表）⇒ 什么都不建。
  /// - 没注入（纯逻辑测试 / 无宿主）：退回 [insertBlock] 的占位框。
  Future<void> insertImageBlock({Offset? worldPosition}) async {
    final Future<List<String>> Function()? pick = pickImagePaths;
    if (pick == null) {
      insertBlock(CanvasInsertKind.image, worldPosition: worldPosition);
      return;
    }
    final List<String> paths = await pick();
    if (paths.isEmpty) return; // 用户取消
    for (int i = 0; i < paths.length; i++) {
      final Offset stagger = Offset(24.0 * i, 24.0 * i);
      await insertImageFromPath(
        paths[i],
        worldCenter: worldPosition == null ? null : worldPosition + stagger,
        screenOffset: stagger,
      );
    }
  }

  /// 拉线落空后选定类型：在落点建块 + 从原节点连过来，**一条撤销命令**。
  ///
  /// 用 [CanvasDocument.batch] 包住建块与 addEdge——否则 Ctrl+Z
  /// 只删边不删块（用户会以为撤销坏了）。
  ///
  /// 图片：宿主有 [pickImagePaths] 时先弹拾取器（异步）——取消则既不建块也
  /// 不连边；选中则用第一张真图作新节点。
  Future<void> completeConnectDrop(CanvasInsertKind kind) async {
    final ConnectDropRequest? req = _connectDropRequest;
    if (req == null) return;
    _connectDropRequest = null;
    final CanvasItem source = req.from; // record 字段访问不做类型提升，先取局部。

    ImageItem? picked;
    if (kind == CanvasInsertKind.image && pickImagePaths != null) {
      final List<String> paths = await pickImagePaths!();
      if (paths.isEmpty) {
        notifyListeners(); // 待定请求已清，通知 UI 刷新
        return;
      }
      picked = await _buildImageItem(paths.first, worldCenter: req.world);
    }

    late final CanvasItem created;
    document.batch(() {
      if (picked != null) {
        document.addItem(picked);
        created = picked;
      } else {
        created = insertBlock(kind, worldPosition: req.world, silent: true);
      }
      document.addEdge(
        CanvasEdge(
          fromItemId: source.id,
          toItemId: created.id,
          fromId: source.linkTargetId,
          toId: created.linkTargetId,
          fromSide: req.fromSide,
          toSide: _oppositeSide(req.fromSide),
        ),
      );
    });
    setTool(CanvasTool.select);
    selectItems(<CanvasItem>[created]);
    notifyListeners();
  }

  /// 取消拉线落空的待定请求（菜单选「取消」/ 按 Esc）。
  void cancelConnectDrop() {
    if (_connectDropRequest == null) return;
    _connectDropRequest = null;
    notifyListeners();
  }

  static CanvasSide? _oppositeSide(CanvasSide? side) => switch (side) {
    CanvasSide.top => CanvasSide.bottom,
    CanvasSide.bottom => CanvasSide.top,
    CanvasSide.left => CanvasSide.right,
    CanvasSide.right => CanvasSide.left,
    null => null,
  };

  /// 删除当前选中（item + 连线，框选 → Delete）。
  void deleteSelection() {
    if (!hasSelection) return;
    if (_selectedItems.isNotEmpty) document.removeItems(_selectedItems);
    if (_selectedEdge != null) {
      document.removeEdges(<CanvasEdge>[_selectedEdge!]);
      _selectedEdge = null;
    }
    _selectedItems.clear();
    // 删掉的可能是别人的输入 ⇒ 重算过期状态。
    refreshStaleness();
    _reconcileEdit();
    notifyListeners();
  }

  /// 选中给定 item（替换当前选区）。插入形状/图片后"落地即选中"，于是可以马上
  /// 拖动、缩放；也是属性面板将来取"选中了什么"的入口。
  void selectItems(Iterable<CanvasItem> items) {
    _selectedItems
      ..clear()
      ..addAll(items);
    _selectedEdge = null;
    notifyListeners();
  }

  void clearSelection() {
    if (!hasSelection) return;
    _selectedItems.clear();
    _selectedEdge = null;
    notifyListeners();
  }

  /// 以编程方式设定 item 选中集合（如"全选"、测试、或后续分组功能）。
  void setSelection(Iterable<CanvasItem> items) {
    _selectedItems
      ..clear()
      ..addAll(items);
    _selectedEdge = null;
    notifyListeners();
  }

  // ───────────────────────── AI 生成闭环 ─────────────────────────

  /// 由 [Region] 触发一次生成：先以 loading 态落一个 [AiImageItem]（占位框），
  /// 异步拿到结果后注入图像并翻 status。回来的是同一节点 ⇒ 撤销即删该层。
  ///
  /// 这是"region-as-data"主循环：选区 → 配方 → 调模型 → 新层，[generator]
  /// 决定是本地桩还是远程模型，画布侧无需感知。
  ///
  /// img2img：在**加入新层之前**把选区内容栅格化成 PNG 字节喂给生成器
  /// （此时文档里还没有占位框，避免把"正在生成的灰框"喂给自己）。
  Future<AiImageItem> generateFromRegion(
    Region region, {
    String model = 'stub',
    String? prompt,
    String? negativePrompt,
    int? seed,
  }) async {
    // 先栅格化 img2img 输入（文档尚未加入新层，避免把占位框喂给自己）。
    final Map<String, Uint8List> inputImages = await _rasterInputs(region);

    final GenRecipe recipe = GenRecipe(
      model: model,
      prompt: prompt ?? region.prompt ?? '',
      negativePrompt: negativePrompt ?? '',
      // 种子必须落到**具体值**：null 意味着"后端随便挑"，结果不可复现，
      // 缓存键也就失去意义（同键不同图）。这里定下一个随机种子并记进配方，
      // 使每次生成都是"可复现的一次"——重复配方才能可靠命中缓存。
      seed: seed ?? _randomSeed(),
      inputs: <String, String>{
        if (region.nodeRef != null) 'image': region.nodeRef!,
        if (region.maskRef != null) 'mask': region.maskRef!,
      },
      // 只有真有输入时才记指纹：纯文生图无输入可言 ⇒ 永不 stale。
      inputFingerprint: inputImages.isEmpty
          ? null
          : inputFingerprint(document, region.bbox),
    );

    final AiImageItem item = AiImageItem(rect: region.bbox, gen: recipe);
    document.addItem(item); // 显示 loading 占位框，并入撤销栈
    notifyListeners();

    try {
      final GeneratedResult result = await generator.generate(
        recipe,
        region: region,
        inputImages: inputImages,
      );
      result.applyTo(item, onLoaded: requestRepaint);
      item.gen = recipe.copyWith(status: GenStatus.done);
    } on Object catch (_) {
      item.gen = recipe.copyWith(status: GenStatus.error);
    }
    notifyListeners();
    return item;
  }

  /// 32 位随机种子（留在 int 安全区，JSON 往返无损）。
  static int _randomSeed() => math.Random().nextInt(0x7FFFFFFF);

  /// 重算所有 AI 层的**过期**状态：输入变过 ⇒ [GenStatus.stale]（结果还在，
  /// 但已"可重算"）；输入又改回去 ⇒ 自动恢复 [GenStatus.done]（撤销之后不该
  /// 一直挂着过期标记）。
  ///
  /// ## 为什么是"拉"而不是"推"
  /// 不在每次增删改里挨个通知下游（要维护依赖图），而是在**手势落账点**统一
  /// 比对一次指纹——依赖关系由几何重叠直接推出，无需登记。
  ///
  /// 返回是否有状态变化。刻意**不**在这里 [notifyListeners]：调用方（撤销/重做/
  /// 落账）本来就要刷新一次，避免同一次改动通知两遍。
  bool refreshStaleness() {
    // 只挑"有输入可言的生成层"。没有这类层 ⇒ 直接返回：纯写字/画图场景
    // 每次抬手都零成本（指纹计算要遍历覆盖到的笔迹，不该白跑）。
    final List<AiImageItem> tracked = <AiImageItem>[
      for (final CanvasItem item in document.items)
        if (item is AiImageItem && item.gen.inputFingerprint != null) item,
    ];
    if (tracked.isEmpty) return false;

    bool changed = false;
    for (final AiImageItem layer in tracked) {
      final String recorded = layer.gen.inputFingerprint!;
      final bool stale = inputFingerprint(document, layer.rect) != recorded;
      if (stale && layer.gen.status != GenStatus.stale) {
        layer.gen = layer.gen.copyWith(status: GenStatus.stale);
        changed = true;
      } else if (!stale && layer.gen.status == GenStatus.stale) {
        layer.gen = layer.gen.copyWith(status: GenStatus.done);
        changed = true;
      }
    }
    return changed;
  }

  /// 把 [region] 覆盖到的画布内容栅格化为 img2img 输入图：
  /// - `image`：选区自身的世界矩形（有内容时才给，纯 txt2img 留空）；
  /// - `mask`：若 [Region.maskRef] 指向某个节点，则栅格化该节点包围盒。
  Future<Map<String, Uint8List>> _rasterInputs(Region region) async {
    final Map<String, Uint8List> out = <String, Uint8List>{};
    final Rect box = region.bbox;
    if (box.width < 1 || box.height < 1) return out;
    final bool hasContent =
        document.itemsIn(box).isNotEmpty;
    if (!hasContent) return out;
    out['image'] = await rasterizeRegion(document, box);
    if (region.maskRef != null) {
      final CanvasItem? mask = document.itemById(region.maskRef!);
      if (mask != null) {
        out['mask'] = await rasterizeRegion(document, mask.bounds);
      }
    }
    return out;
  }

  /// 便捷入口：拿当前选区（框选矩形 / 已选中 item / 笔迹）的包围盒生成。
  /// 选区过小视为无效。提示词优先用参数 [prompt]，否则取 [aiPrompt]
  /// （由宿主页面输入框设置）。
  Future<AiImageItem?> generateFromSelection({
    String? prompt,
    String model = 'stub',
  }) async {
    final Rect? box = selectionBounds;
    if (box == null || box.width < 4 || box.height < 4) return null;
    final String? p = prompt ?? (aiPrompt.isEmpty ? null : aiPrompt);
    return generateFromRegion(
      Region(id: Region.nextId(), bbox: box, prompt: p),
      model: model,
      prompt: p,
    );
  }

  // ───────────────────────── 输入流水线 ─────────────────────────

  void onPointerDown(PointerDownEvent event) {
    // 右键交给 GestureDetector 的 context menu，不进平移流水线——否则
    // 默认 pan 工具下右键会写 _panPointer 且没有配对 up，永久泄漏。
    if (event.buttons & kSecondaryMouseButton != 0) return;

    // 中键 / 空格 / 抓手工具 ⇒ 平移，优先级最高（不与绘制冲突）。
    final bool wantsPan =
        _isMiddleButton(event) || spacePanning || tool == CanvasTool.pan;
    if (wantsPan) {
      _panPointer = event.pointer;
      _panLast = event.localPosition;
      return;
    }

    final Offset world = camera.screenToWorld(event.localPosition);
    _activePointer = event.pointer;

    // 工具状态机：把「按下」交给当前工具的处理器（见 `canvas_tool_handler.dart`）。
    // 平移已在上面 return，不会到这里；move/up/cancel 仍是共享的手势瞬态判断。
    CanvasToolHandlers.of(tool).onPointerDown(this, event, world);
    notifyListeners();
  }

  void onPointerMove(PointerMoveEvent event) {
    if (event.pointer == _panPointer && _panLast != null) {
      camera.panBy(event.localPosition - _panLast!);
      _panLast = event.localPosition;
      notifyListeners();
      return;
    }
    // 待定按下：移动超阈值才定夺意图——Shift 转框选，否则转平移屏幕。
    // 起点在不在 item 上都一样（2026-12-03：任意位置拖都平移）。
    if (event.pointer == _pendingPointer && _pendingScreen != null) {
      if ((event.localPosition - _pendingScreen!).distance <= _tapSlop) return;
      if (_pendingShift) {
        _marqueeStart = camera.screenToWorld(_pendingScreen!);
        _marquee = Rect.fromPoints(_marqueeStart!, camera.screenToWorld(event.localPosition));
      } else {
        _panPointer = event.pointer;
        _panLast = _pendingScreen;
        camera.panBy(event.localPosition - _pendingScreen!);
        _panLast = event.localPosition;
      }
      _pendingPointer = null;
      _pendingScreen = null;
      notifyListeners();
      return;
    }
    if (event.pointer != _activePointer) return;

    final Offset world = camera.screenToWorld(event.localPosition);

    // 形状工具：拖拽更新预览框（视图据此画出"正在画的那个框"）。
    if (_shapeStartWorld != null) {
      _shapeDraft = Rect.fromPoints(_shapeStartWorld!, world);
      notifyListeners();
      return;
    }

    // 连线拖动中：只更新预览光标（起点卡片已固定）。
    if (_pendingFrom != null) {
      _pendingCursor = world;
      notifyListeners();
      return;
    }

    // 端点拖改中（缺口4）：只更新活动端光标。
    if (_edgeGripEdge != null) {
      _edgeGripCursor = world;
      notifyListeners();
      return;
    }

    // 缩放 / 旋转手势：优先于普通拖动。
    if (_gripKind != null) {
      _applyGrip(world);
      notifyListeners();
      return;
    }

    // item 拖动：全部选中 item 按起点快照整体平移（含多选整体移动）。
    final Map<CanvasItem, Rect>? startRects = _moveStartRects;
    if (startRects != null && _moveStartWorld != null) {
      Offset delta = world - _moveStartWorld!;
      // 吸附：取第一个选中 item 作为参考（多选时整体移动，吸附基于主 item）
      if (startRects.isNotEmpty) {
        final CanvasItem mainItem = startRects.keys.first;
        final Rect mainStartRect = startRects[mainItem]!;
        final List<Rect> otherRects = <Rect>[
          for (final CanvasItem item in document.items)
            if (!startRects.containsKey(item)) item.rect,
        ];
        delta = snapEngine.snapMove(delta, mainStartRect, otherRects, camera.scale);
      }
      for (final MapEntry<CanvasItem, Rect> e in startRects.entries) {
        e.key.rect = e.value.shift(delta);
      }
      notifyListeners();
      return;
    }

    if (_marqueeStart != null) {
      _marquee = Rect.fromPoints(_marqueeStart!, world);
      notifyListeners();
    }
  }

  void onPointerUp(PointerUpEvent event) {
    if (event.pointer == _panPointer) {
      _panPointer = null;
      _panLast = null;
      return;
    }
    // 待定按下没移动 ⇒ 点击：Shift 加/减选，否则选中（再点进编辑）。
    if (event.pointer == _pendingPointer) {
      _handlePendingTap(_pendingItem, _pendingShift, event.localPosition);
      _pendingPointer = null;
      _pendingScreen = null;
      _pendingItem = null;
      _activePointer = null;
      return;
    }
    if (event.pointer != _activePointer) return;
    final Offset world = camera.screenToWorld(event.localPosition);

    // 形状工具：抬手时落账（拖出来的框，或"点一下"的默认大小）。
    if (_shapeStartWorld != null) {
      _commitShape(event);
      return;
    }

    // 连线拖动结束：命中另一张卡片才落账，否则取消。
    if (_pendingFrom != null) {
      _commitConnect(world);
      return;
    }

    // 端点拖改结束（缺口4）：落在卡片上就换端点，否则取消（保持原样）。
    if (_edgeGripEdge != null) {
      _commitEdgeGrip(world);
      return;
    }

    final Rect? box = _marquee;
    if (box != null) {
      // 框选粒度=item（导图作为容器整体选中，内部节点无独立 item）。
      _selectedItems
        ..clear()
        ..addAll(document.itemsIn(box));
    }

    // 缩放 / 旋转落账：一条撤销命令包含本次手势所有 item 的 rect + angle。
    if (_gripKind != null) {
      _commitGrip();
    }

    // item 拖动落账：只记真的动了的。
    final Map<CanvasItem, Rect>? startRects = _moveStartRects;
    if (startRects != null) {
      document.setItemTransforms(<(CanvasItem, Rect, double)>[
        for (final MapEntry<CanvasItem, Rect> e in startRects.entries)
          (e.key, e.value, e.key.angle),
      ]);
      _moveStartRects = null;
      _moveStartWorld = null;
      snapEngine.clear();
    }

    _activePointer = null;
    _marqueeStart = null;
    _marquee = null;
    _pendingFrom = null;
    _pendingCursor = null;
    _pendingFromSide = null;
    _edgeGripEdge = null;
    _edgeGripCursor = null;
    // 一次手势结束、变更全部落账后才重算过期状态（拖动中不做，省掉每帧遍历）。
    refreshStaleness();
    notifyListeners();
  }

  void onPointerCancel(PointerCancelEvent event) {
    if (event.pointer == _pendingPointer) {
      _pendingPointer = null;
      _pendingScreen = null;
      _pendingItem = null;
    }
    // 取消：进行中的那条直接丢弃（不进文档，也就不进撤销栈）。
    if (event.pointer == _activePointer) {
      _marqueeStart = null;
      _marquee = null;
      _cancelShapeDraft();
      _activePointer = null;
      // 连线/端点拖改：丢弃进行中的预览与拖改（不改文档）。
      _pendingFrom = null;
      _pendingCursor = null;
      _pendingFromSide = null;
      _connectDropRequest = null;
      _edgeGripEdge = null;
      _edgeGripCursor = null;
      // item 拖拽/缩放/旋转：就地改过的 rect/angle 弹回起点快照。
      final Map<CanvasItem, Rect>? startRects = _moveStartRects;
      if (startRects != null) {
        for (final MapEntry<CanvasItem, Rect> e in startRects.entries) {
          e.key.rect = e.value;
        }
        _moveStartRects = null;
        _moveStartWorld = null;
      }
      if (_transformStarts != null) {
        for (final _TransformStart s in _transformStarts!) {
          s.item.rect = s.rect;
          s.item.angle = s.angle;
        }
      }
      _gripKind = null;
      _gripStartWorld = null;
      _resizeHandle = null;
      _resizeStartRect = null;
      _groupStartRect = null;
      _gripFixedCorner = null;
      _gripStartCorner = null;
      _gripGroupCenter = null;
      _gripStartPointerAngle = null;
      _transformStarts = null;
      // 就地改过的 rect/angle 已弹回起点 ⇒ 过期状态也要跟着回退。
      refreshStaleness();
      notifyListeners();
    }
    if (event.pointer == _panPointer) {
      _panPointer = null;
      _panLast = null;
    }
  }

  /// 对当前单选的 item 进编辑（右键菜单 / 选中上下文条「编辑」用）。
  ///
  /// 导图这里**编辑根节点（中心主题）**，不取 `nodeAt(rect.center)`——
  /// 导图布局是"根在左、子树在右"，rect.center 落在空白区，实测带子节点的
  /// 导图一律命中不到（右键「编辑」因此长期点了没反应）。双击节点进编辑是
  /// 另一条路径（[_handlePendingTap] 用真实点击位置），不受影响。
  void beginEditOfSelection() {
    if (_selectedItems.length != 1) return;
    final CanvasItem item = _selectedItems.single;
    if (item is CardItem) {
      beginEdit(item.id);
    } else if (item is MindMapItem) {
      beginMindNodeEdit(item.id, item.root.id);
    }
  }

  /// 点击（按下未移动）：Shift 加/减选；否则选中该 item，再点已选中的则进编辑。
  /// 2026-12-03 交互定稿——移动 item 走固定手柄，点本身只负责选中/编辑。
  void _handlePendingTap(CanvasItem? item, bool shift, Offset screen) {
    if (shift) {
      if (item != null) {
        if (_selectedItems.contains(item)) {
          _selectedItems.remove(item);
        } else {
          _selectedItems.add(item);
        }
      }
      notifyListeners();
      return;
    }
    if (item == null) {
      _selectedItems.clear();
      notifyListeners();
      return;
    }
    // 再点已选中的单个 item ⇒ 进编辑（同 Figma / tldraw）。
    if (_selectedItems.length == 1 && _selectedItems.single == item) {
      final Offset world = camera.screenToWorld(screen);
      if (item is CardItem) {
        beginEdit(item.id);
        return;
      }
      if (item is MindMapItem) {
        final MindNode? node = item.nodeAt(world);
        if (node != null) {
          beginMindNodeEdit(item.id, node.id);
          return;
        }
      }
    }
    _selectedItems
      ..clear()
      ..add(item);
    notifyListeners();
  }

  /// 悬停：只维护橡皮光标（笔工具下不画圈，避免干扰）。
  /// 丢掉进行中的形状预览（取消、或已经落账）。
  void _cancelShapeDraft() {
    _shapeStartWorld = null;
    _shapeStartScreen = null;
    _shapeDraft = null;
  }

  /// 连线按下：点中已有连线 ⇒ 选中；否则从卡片起拉（只接受卡片，端点要 blockId）。
  void _beginConnect(Offset world) {
    // 0) 已选中连线时，先看是否抓住了它的端点把手（缺口4：拖端点改接）。
    final CanvasEdge? selected = _selectedEdge;
    if (selected != null) {
      final EdgeGeometry? geo = selectedEdgeGeometry;
      if (geo != null) {
        final double tol = camera.toWorld(_edgeGripTolerance);
        if ((world - geo.from).distance <= tol) {
          _startEdgeGrip(selected, true, world);
          return;
        }
        if ((world - geo.to).distance <= tol) {
          _startEdgeGrip(selected, false, world);
          return;
        }
      }
    }
    // 1) 点中已有连线 ⇒ 选中它。
    final CanvasEdge? hit = document.hitEdgeAt(
      world,
      camera.toWorld(_edgeHitTolerance),
    );
    if (hit != null) {
      _selectedEdge = hit;
      _selectedItems.clear();
        return;
    }
    // 2) 从任意 item 起拉：起点端口由**按下位置**决定（缺口1，"从哪边拉出"）。
    final CanvasItem? item = document.hitItemAt(
      world,
      camera.toWorld(_itemHitTolerance),
    );
    if (item != null) {
      _pendingFrom = item;
      _pendingFromSide = _portAt(item.rect, world);
      _pendingCursor = world;
      _selectedEdge = null;
      _selectedItems.clear();
      } else {
      // 点空白：清掉连线选区（不开始拉）。
      _selectedEdge = null;
      _selectedItems.clear();
      }
  }

  /// 进入端点拖改：记下连线与活动端。
  void _startEdgeGrip(CanvasEdge edge, bool isFrom, Offset world) {
    _edgeGripEdge = edge;
    _edgeGripIsFrom = isFrom;
    _edgeGripCursor = world;
    _selectedEdge = edge;
  }

  /// 端点拖改落账：活动端落在卡片上就换端点，否则取消（保持原样）。
  void _commitEdgeGrip(Offset world) {
    final CanvasEdge? edge = _edgeGripEdge;
    final bool isFrom = _edgeGripIsFrom;
    _edgeGripEdge = null;
    _edgeGripCursor = null;
    if (edge == null) return;

    final CanvasItem? target = document.hitItemAt(
      world,
      camera.toWorld(_itemHitTolerance),
    );
    if (target == null) return; // 没落在 item 上：取消
    final CanvasSide? side = _portAt(target.rect, world);
    final String? newFromItemId = isFrom ? target.id : edge.fromItemId;
    final String? newToItemId = isFrom ? edge.toItemId : target.id;
    final String newFromBlockId = isFrom ? target.linkTargetId : edge.fromId;
    final String newToBlockId = isFrom ? edge.toId : target.linkTargetId;
    if (newFromItemId != null && newFromItemId == newToItemId) return; // 不许自连
    if (newFromBlockId.isNotEmpty && newFromBlockId == newToBlockId) return;
    // 换端点后若与既有边完全同向 ⇒ 放弃（与起拉去重同口径）。
    final bool dup = document.edges.any(
      (CanvasEdge e) =>
          e.id != edge.id &&
          (e.fromItemId == newFromItemId || e.fromId == newFromBlockId) &&
          (e.toItemId == newToItemId || e.toId == newToBlockId),
    );
    if (dup) return;

    final CanvasEdge next = CanvasEdge(
      id: edge.id,
      fromItemId: newFromItemId,
      toItemId: newToItemId,
      fromId: newFromBlockId,
      toId: newToBlockId,
      fromSide: isFrom ? side : edge.fromSide,
      toSide: isFrom ? edge.toSide : side,
      // 2026-12-03：重建别忘形状——否则拖改端点会把用户设的 dot/diamond
      // 悄悄重置回默认箭头。
      startShape: edge.startShape,
      endShape: edge.endShape,
      props: edge.props,
    );
    document.updateEdge(next);
    _selectedEdge = next;
  }

  /// 连线松手：命中另一张 item 则建边；落在空白则记下待定请求，由视图层弹
  /// 创建菜单（Capacities 式持续生长，2026-12-03）。点在起点自己身上仍取消。
  void _commitConnect(Offset world) {
    final CanvasItem? from = _pendingFrom;
    final CanvasSide? fromSide = _pendingFromSide;
    final CanvasItem? to = document.hitItemAt(
      world,
      camera.toWorld(_itemHitTolerance),
    );
    _pendingFrom = null;
    _pendingCursor = null;
    _pendingFromSide = null;
    if (from != null && to == null) {
      _connectDropRequest = (
        from: from,
        fromSide: fromSide,
        world: world,
      );
      notifyListeners();
      return;
    }
    if (from != null && to != null && to != from) {
      // 同向重复不重复建：端点/几何完全重合的两条边在屏幕上分不出来，
      // 删除也只能删中其中一条（"看不见的重复"比"少一条"更糟）。
      final bool exists = document.edges.any(
        (CanvasEdge e) =>
            (e.fromItemId == from.id || e.fromId == from.linkTargetId) &&
            (e.toItemId == to.id || e.toId == to.linkTargetId),
      );
      if (!exists) {
        // 两端端口都由**操作位置**决定（缺口1：从哪边拉出、连到哪边）。
        document.addEdge(
          CanvasEdge(
            fromItemId: from.id,
            toItemId: to.id,
            // 兼容旧存档：CardItem 同时写 blockId（linkTargetId = 库对象身份）
            fromId: from.linkTargetId,
            toId: to.linkTargetId,
            fromSide: fromSide,
            toSide: _portAt(to.rect, world),
          ),
        );
      }
    }
  }

  /// 结束一次形状拖拽并落账：够大就按拖出来的框，几乎没动就落一个默认大小。
  ///
  /// "点一下也要能建"是刻意的（Excalidraw 同款）：只支持拖拽的话，习惯点击的用户
  /// 会以为工具栏坏了。阈值按**屏幕**位移判定（世界位移随缩放变化，不能当阈值）。
  void _commitShape(PointerEvent event) {
    final Offset world = camera.screenToWorld(event.localPosition);
    final Offset? startWorld = _shapeStartWorld;
    final Offset? startScreen = _shapeStartScreen;
    _cancelShapeDraft();
    if (startWorld == null || startScreen == null) return;

    // 屏幕像素：位移小于它算"点一下"（手势判定，不是对象尺寸）。
    const double clickSlop = 4;

    final bool isClick =
        (event.localPosition - startScreen).distance < clickSlop;
    final Rect rect = isClick
        ? Rect.fromCenter(
            // 落点取**按下**的位置：抬手那 1px 抖动不该把形状挪走。
            // 默认尺寸是世界固定值（2026-12-03 用户定），不再 ÷ scale。
            center: startWorld,
            width: CanvasInsertDefaults.shapeClick.width,
            height: CanvasInsertDefaults.shapeClick.height,
          )
        : _clampDraftSize(Rect.fromPoints(startWorld, world));

    final ShapeItem item = ShapeItem(
      rect: rect,
      kind: _shapeKind,
      // 颜色跟随笔刷：形状工具就是"用当前笔刷画个框"（改色在笔刷面板）。
      color: const Color(0xFF161513), // 默认墨色
    );
    document.addItem(item);
    // 画完即选中：接着就能调色/调描边（图形属性面板也正是在选中形状时出现）。
    // 工具**不切回**选择——连续画几个框是常态，切回去才是"矩形像框选"的老毛病。
    selectItems(<CanvasItem>[item]);
    notifyListeners();
  }

  /// 拖出来的框太小时钳到最小（屏幕上约 8px），免得落一个点不中的元素。
  Rect _clampDraftSize(Rect rect) {
    final double minWorld = 8 / camera.scale;
    return Rect.fromLTWH(
      rect.left,
      rect.top,
      rect.width < minWorld ? minWorld : rect.width,
      rect.height < minWorld ? minWorld : rect.height,
    );
  }

  void onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // 极简直觉式交互（2026-11-22）：滚轮直接缩放（以鼠标为中心），
    // 不需要按 Ctrl（同 Google Maps / Figma / tldraw）。
    camera.zoomAt(event.localPosition, math.exp(-event.scrollDelta.dy / 300));
    notifyListeners();
  }

  // ───────────────────────── 手势判定辅助 ─────────────────────────

  /// item 点击命中容差（**屏幕像素**，换算成世界单位使用）——任何缩放级别
  /// 下"好点"程度一致。
  static const double _itemHitTolerance = 4;

  /// tap / drag 判定阈值（屏幕像素）：按下后移动不足这个距离即视为点击。
  static const double _tapSlop = 4;

  /// [screenPoint]（屏幕坐标）是否落在选中集合的**移动手柄**（顶边中点 ⠿）上。
  ///
  /// 给视图层做 cursor 反馈用（悬停移动手柄时 cursor 变 `move`）：纯查询、无状态、
  /// 不 notify。命中判据与拖拽起点 [_gripAtScreen] 同源（`hitMove`，半径 10px）。
  bool isOverMoveHandle(Offset screenPoint) =>
      _gripAtScreen(screenPoint)?.kind == _GripKind.move;

  /// 命中 [screenPoint]（屏幕）是否落在选中集合的手柄 / 旋转手柄上。
  ({_GripKind kind, CanvasHandle? handle})? _gripAtScreen(Offset screenPoint) {
    final List<CanvasItem> sel = _selectedItems;
    if (sel.isEmpty) return null;
    List<Offset> cornersWorld;
    if (sel.length == 1) {
      cornersWorld = CanvasHandles.rotatedCorners(
        sel.single.rect,
        sel.single.angle,
      );
    } else {
      final Rect group = _unionBounds(sel);
      if (group.isEmpty) return null;
      cornersWorld = CanvasHandles.corners(group);
    }
    final List<Offset> cornersScreen = cornersWorld
        .map<Offset>(camera.worldToScreen)
        .toList(growable: false);
    final Offset rot = CanvasHandles.rotationHandlePos(
      cornersScreen,
      CanvasHandles.rotateHandleDistance,
    );
    if (CanvasHandles.hitRotation(rot, screenPoint)) {
      return (kind: _GripKind.rotate, handle: null);
    }
    if (CanvasHandles.hitMove(cornersScreen, screenPoint)) {
      return (kind: _GripKind.move, handle: null);
    }
    // 角点缩放手柄：仅当所选块**都**支持缩放（canResize）。导图固定世界字号/
    // 节点尺寸 ⇒ canResize=false ⇒ 不参与角点缩放（叠加选择含导图则整组不缩）。
    final bool resizable = sel.every((CanvasItem it) => it.canResize);
    final CanvasHandle? h = resizable
        ? CanvasHandles.hitTest(cornersScreen, screenPoint)
        : null;
    if (h != null) return (kind: _GripKind.corner, handle: h);
    return null;
  }

  /// 记录手势起点（所有选中 item 的 rect + angle）。
  void _beginGrip(({_GripKind kind, CanvasHandle? handle}) grip, Offset world) {
    _gripKind = grip.kind;
    _gripStartWorld = grip.kind == _GripKind.move ? world : null;
    _transformStarts = <_TransformStart>[
      for (final CanvasItem it in _selectedItems)
        _TransformStart(it, it.rect, it.angle),
    ];
    if (grip.kind == _GripKind.corner) {
      if (_selectedItems.length == 1 && grip.handle != null) {
        _resizeHandle = grip.handle;
        _resizeStartRect = _selectedItems.single.rect;
        _resizeStartAngle = _selectedItems.single.angle;
      } else {
        final Rect group = _unionBounds(_selectedItems);
        _groupStartRect = group;
        final CanvasHandle h = grip.handle!;
        _gripFixedCorner = switch (h) {
          CanvasHandle.topLeft => group.bottomRight,
          CanvasHandle.topRight => group.bottomLeft,
          CanvasHandle.bottomLeft => group.topRight,
          CanvasHandle.bottomRight => group.bottomLeft,
        };
        _gripStartCorner = switch (h) {
          CanvasHandle.topLeft => group.topLeft,
          CanvasHandle.topRight => group.topRight,
          CanvasHandle.bottomLeft => group.bottomLeft,
          CanvasHandle.bottomRight => group.bottomRight,
        };
      }
    } else {
      final Offset center = _selectedItems.length == 1
          ? _selectedItems.single.rect.center
          : _unionBounds(_selectedItems).center;
      _gripGroupCenter = center;
      _gripStartPointerAngle = (world - center).direction;
    }
  }

  /// 根据当前指针世界坐标应用缩放 / 旋转（绝对值，每次从起点重算）。
  void _applyGrip(Offset world) {
    final List<_TransformStart>? starts = _transformStarts;
    if (starts == null || _gripKind == null) return;
    if (_gripKind == _GripKind.move && _gripStartWorld != null) {
      Offset delta = world - _gripStartWorld!;
      // 吸附：与"点中直接拖"同口径——主 item + 其它 item 的起点矩形。
      if (starts.isNotEmpty) {
        final Rect mainStart = starts.first.rect;
        final List<Rect> otherRects = <Rect>[
          for (final CanvasItem item in document.items)
            if (!_selectedItems.contains(item)) item.rect,
        ];
        delta = snapEngine.snapMove(delta, mainStart, otherRects, camera.scale);
      }
      for (final _TransformStart s in starts) {
        s.item.rect = s.rect.shift(delta);
      }
      return;
    }
    if (_gripKind == _GripKind.corner) {
      if (_selectedItems.length == 1 && _resizeHandle != null) {
        _selectedItems.single.rect = CanvasHandles.resizeRotated(
          _resizeStartRect!,
          _resizeStartAngle,
          _resizeHandle!,
          world,
        );
      } else if (_gripFixedCorner != null && _gripStartCorner != null) {
        final Offset d = world - _gripFixedCorner!;
        final Offset s0 = _gripStartCorner!;
        final double denomX = s0.dx - _gripFixedCorner!.dx;
        final double denomY = s0.dy - _gripFixedCorner!.dy;
        double sx = denomX == 0 ? 1 : d.dx / denomX;
        double sy = denomY == 0 ? 1 : d.dy / denomY;
        final Rect g = _groupStartRect!;
        const double minSize = CanvasHandles.minSize;
        if (sx.abs() * g.width < minSize) sx = sx.sign * minSize / g.width;
        if (sy.abs() * g.height < minSize) sy = sy.sign * minSize / g.height;
        for (final _TransformStart s in starts) {
          s.item.rect = CanvasHandles.scaleAbout(
            s.rect,
            _gripFixedCorner!,
            sx,
            sy,
          );
        }
      }
    } else if (_gripKind == _GripKind.rotate &&
        _gripGroupCenter != null &&
        _gripStartPointerAngle != null) {
      final double cur = (world - _gripGroupCenter!).direction;
      final double delta = cur - _gripStartPointerAngle!;
      for (final _TransformStart s in starts) {
        s.item.rect = CanvasHandles.rotateAbout(
          s.rect,
          _gripGroupCenter!,
          delta,
        );
        s.item.angle = s.angle + delta;
      }
    }
  }

  /// 落账：一条撤销命令包含本次手势所有 item 的 rect + angle 变更。
  void _commitGrip() {
    final List<_TransformStart>? starts = _transformStarts;
    _gripKind = null;
    _gripStartWorld = null;
    _resizeHandle = null;
    _resizeStartRect = null;
    _groupStartRect = null;
    _gripFixedCorner = null;
    _gripStartCorner = null;
    _gripGroupCenter = null;
    _gripStartPointerAngle = null;
    _transformStarts = null;
    if (starts == null) return;
    document.setItemTransforms(<(CanvasItem, Rect, double)>[
      for (final _TransformStart s in starts) (s.item, s.rect, s.angle),
    ]);
  }

  bool _isMiddleButton(PointerEvent event) =>
      event.buttons & kMiddleMouseButton != 0;



  /// 手写笔（含橡皮端）且驱动真的给了压感值。

  /// 滚轮 / 触控板：
  /// 整页序列化（相机 + 文档），供保存/重载/导出。
  ///
  /// [media] 提供时图片路径写成**相对引用**（可移植），并随文档带一份媒体侧表；
  /// 不传则保持旧行为（绝对路径、无侧表）。
  Map<String, dynamic> toJson({MediaResolver? media}) => <String, dynamic>{
    'camera': camera.toJson(),
    'document': document.toJson(media: media),
  };

  /// 反序列化：相机与文档整体重建（两者在控制器内为 final，故用工厂构造）。
  ///
  /// [media] 把文档里的媒体**相对引用**换算回运行时绝对路径；
  /// [generator] 可注入（宿主层装入 [CachingAiGenerator] 等装饰器）；不传则用
  /// 离线桩，保持内核默认零依赖。
  factory CanvasController.fromJson(
    Map<String, dynamic> j, {
    MediaResolver? media,
    AiGenerator? generator,
    String Function()? newBlockId,
  }) {
    final CanvasDocument document = CanvasDocument.fromJson(
      j['document'] as Map<String, dynamic>,
      media: media,
    );
    // 旧存档兜底（2026-12-17）：导图改为固定世界字号后不再按 rect 等比缩放；
    // 老画布里 rect 可能比自然布局小 ⇒ 载入时撑到装得下（零迁移，内存几何自愈）。
    for (final CanvasItem item in document.items) {
      if (item is MindMapItem) item.ensureRectFitsLayout();
    }
    return CanvasController(
      camera: CanvasCamera.fromJson(j['camera'] as Map<String, dynamic>),
      document: document,
      generator: generator ?? const LocalStubGenerator(),
      newBlockId: newBlockId,
    );
  }

  /// 公开封装 [notifyListeners]，供视图层（如图片懒加载完成）在外部触发重绘
  /// —— [notifyListeners] 本身为 protected，不能在视图里直接调用。
  void requestRepaint() => notifyListeners();

  // ─────────────────── LOD：缩放期间冻结判据 ───────────────────

  /// item 数**达到**它才启用"缩放期间冻结 LOD 判据"。
  ///
  /// 与 tldraw 的 `debouncedZoomThreshold`（同为 500）取同一个量级：少量 item 时
  /// 冻结只会让 LOD 显得迟钝（明明能立刻变清晰，却非等停稳），大文档才值得——
  /// 见 [lodScale] 里那两笔代价。
  static const int lodFreezeThreshold = 500;

  /// 停稳判定：相机缩放最后一次变化后等待这么久，才把 LOD 判据切到新缩放。
  static const Duration lodSettleDelay = Duration(milliseconds: 180);

  double? _lodScale;
  Timer? _lodSettleTimer;

  /// LOD 判据用的**稳定缩放**（与 tldraw `getEfficientZoomLevel` 同思路）。
  ///
  /// 与 `camera.scale` 的差别只在**缩放进行中**：相机的缩放逐帧都变，若 LOD
  /// 直接跟它走，手势中途要付两笔代价——① 沿途的 item 在"色块 ⇄ 全保真"之间
  /// 反复翻转（画面闪变）；② 每个跨过阈值的图片 item 会**立刻**触发
  /// `onImageMissing` ⇒ 手势正忙时批量读盘 + 解码几十张原图。
  /// 冻结到停稳再跳一次，两笔都省，且 LOD 只"弹"一次而不是一路闪。
  ///
  /// 未同步过（首帧 / 刚载入存档）⇒ 直接跟随相机，不做冻结：那时并没有手势
  /// 在进行，冻结只会让首帧用错判据。
  double get lodScale => _lodScale ?? camera.scale;

  /// 相机缩放变化后同步 LOD 判据。由 [notifyListeners] 统一驱动，于是**所有**
  /// 改相机缩放的路径都覆盖到，无需在 4 个缩放入口各写一遍。
  void _syncLodScale() {
    final double scale = camera.scale;
    if (_lodScale == null || document.itemCount < lodFreezeThreshold) {
      _lodScale = scale;
      _lodSettleTimer?.cancel();
      _lodSettleTimer = null;
      return;
    }
    if (_lodScale == scale) return; // 已稳定，无未决事项
    _lodSettleTimer?.cancel();
    _lodSettleTimer = Timer(lodSettleDelay, () {
      _lodSettleTimer = null;
      if (_lodScale == camera.scale) return;
      _lodScale = camera.scale;
      // 停稳后必须再通知一次：视图要按新判据重绘（这一帧才从色块变清晰）。
      notifyListeners();
    });
  }

  int _repaintStamp = 0;

  /// 视觉状态版本号：**每次通知（"画面该更新了"）都 +1**，供 painter 在
  /// `shouldRepaint` 里判定"这一帧与上一帧是否不同"。
  ///
  /// ## 为什么必须有它
  /// 相机、item 几何、进行中的笔迹都是**就地修改**的：painter 收到的
  /// `oldDelegate.camera` / `oldDelegate.items[i]` 与当前是**同一批对象**，逐字段
  /// 比较等于"和自己比"，恒等 ⇒ 判定恒为 false。实测三种情况全部返回 false
  /// （平移相机、拖动 item、湿墨生长），表现为画面不更新。
  ///
  /// 用一个单调递增的整数当"内容戳"即可根治，且天然覆盖所有视觉变更（任何视觉
  /// 变更都会经过 [notifyListeners]）。字段比较仍保留：对**跨对象**的调用方
  /// （如离线渲染、测试里各建一个相机）依旧有意义。
  int get repaintStamp => _repaintStamp;

  @override
  void notifyListeners() {
    // LOD 判据在这里统一同步：**所有**改相机缩放的路径都以 notifyListeners
    // 收尾（zoomBy / resetZoom / fitToContent / 滚轮缩放），挂这里就不用在每个
    // 入口各写一遍，将来新增缩放入口也不会漏。
    _syncLodScale();
    _repaintStamp++;
    super.notifyListeners();
  }

  @override
  void dispose() {
    // 未决的 LOD 停稳定时器必须取消：它稍后会在**已 dispose** 的 notifier 上
    // 再通知一次（debug 下直接抛）。
    _lodSettleTimer?.cancel();
    itemLayerCache.dispose();
    _lodSettleTimer = null;
    // 图片 item 持有的 ui.Image 是引擎侧资源，必须显式释放。
    for (final CanvasItem item in document.items) {
      item.dispose();
    }
    // Picture 持有引擎侧资源，必须显式释放（GC 不会及时回收）。
    super.dispose();
  }
}
