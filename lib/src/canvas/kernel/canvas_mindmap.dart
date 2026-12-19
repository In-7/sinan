import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'canvas_item.dart';
import 'canvas_text_metrics.dart';
import 'canvas_typography.dart';
import 'canvas_media.dart';
import 'canvas_palette.dart';

/// 思维导图节点 id 前缀（存档里 id 的形态：`mn-<递增序号>`）。
const String _nodeIdPrefix = 'mn-';

/// 节点 id 发生器。
///
/// ⚠️ 与 `CanvasItem` 的 id 一样是**进程级**计数器：存档里的 id 是上一个进程
/// 分配的，新进程从 0 开始 ⇒ 载入存档后**必须**用 [advanceMindNodeIdSequence]
/// 把它推到已有 id 之后，否则新增节点会与存档里的节点撞 id。
int _nextNodeId = 0;

/// 把节点 id 发生器推进到所有 [existingIds] 之后（载入存档后必做）。
///
/// 只认 `mn-<数字>` 形式，其它形态原样忽略（唯一性由后续自增继续保证）。
void advanceMindNodeIdSequence(Iterable<String> existingIds) {
  for (final String id in existingIds) {
    if (!id.startsWith(_nodeIdPrefix)) continue;
    final int? seq = int.tryParse(id.substring(_nodeIdPrefix.length));
    if (seq != null && seq >= _nextNodeId) _nextNodeId = seq + 1;
  }
}

/// 思维导图的一个节点：文本 + 子节点（树）。**轻量**——不是 `CardItem`，
/// 没有自己的 rect（位置由 [layoutMindMap] 推导），所以不占画布 item 的份额。
class MindNode {
  MindNode({String? id, this.text = '', List<MindNode>? children})
    : id = id ?? '$_nodeIdPrefix${_nextNodeId++}',
      children = children ?? <MindNode>[];

  final String id;

  /// 节点文本（**可变**：改文本走宿主层，并 [MindMapItem.invalidateLayout]）。
  String text;

  final List<MindNode> children;

  /// 深拷贝（留给"编辑前后快照 / 撤销"用）。
  MindNode clone() => MindNode(
    id: id,
    text: text,
    children: <MindNode>[for (final MindNode c in children) c.clone()],
  );

  /// 先序收集所有节点 id（载入后推进 id 发生器用）。
  void collectIds(List<String> out) {
    out.add(id);
    for (final MindNode c in children) {
      c.collectIds(out);
    }
  }

  /// ⚠️ `children` 为空**不写**这个键（与 `CanvasEdge` 的缺省不写同口径：
  /// 少一个键，行 ⇄ 原文的深比较才不会失配）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'text': text,
    if (children.isNotEmpty)
      'children': <Map<String, dynamic>>[
        for (final MindNode c in children) c.toJson(),
      ],
  };

  factory MindNode.fromJson(Map<String, dynamic> j) => MindNode(
    id: j['id'] as String?,
    text: j['text'] as String? ?? '',
    children: <MindNode>[
      for (final Object? c in (j['children'] as List?) ?? const <Object?>[])
        MindNode.fromJson((c as Map).cast<String, dynamic>()),
    ],
  );
}

/// 思维导图布局常量（**自然坐标**，世界单位；整图按 `MindMapItem.rect` 等比缩放）。
abstract final class MindMapMetrics {
  static const double nodeWidth = 132;
  static const double nodeHeight = 38;

  /// 层间距（父子水平间隙）与兄弟间距（垂直间隙）。
  static const double hGap = 56;
  static const double vGap = 14;

  /// 内容四周留白（自然坐标）。
  static const double padding = 14;

  /// 节点内文本左右留白。
  static const double textPadding = 8;

  /// 文本世界字号/行高统一走 [CanvasBlockText.bodySize]（14 / 1.4）：
  /// 与卡片同档、且**不随 rect 缩放** ⇒ 同一相机缩放下两者文字一样大。
  static const double fontSize = CanvasBlockText.bodySize;
  static const double lineHeight = CanvasBlockText.bodyLineHeight;

  static const double radius = 8;

  /// [CanvasItem.paint] 没给 ink 时的兜底（导出 / AI 路径 ⇒ "白纸黑墨"口径）。
  static const ui.Color fallbackInk = ui.Color(0xFF1F1F1F);
}

/// 布局结果：节点 id → 自然坐标（节点左上角）+ 内容总尺寸。
class MindMapLayout {
  const MindMapLayout({required this.positions, required this.size});

  final Map<String, Offset> positions;
  final Size size;
}

/// **独立实现的 tidy-tree 布局**（Reingold–Tilford 思路，约 40 行）。
///
/// 刻意不引第三方图库：层级 = x（每层固定列宽），垂直位置 = 后序遍历分配
/// （叶子依次排开、父节点**居中于孩子**）⇒ 子树之间自然不重叠、父节点对齐
/// 孩子中心。坐标是**自然坐标**（原点在内容左上角），与画布/相机无关。
MindMapLayout layoutMindMap(MindNode root) {
  final Map<String, Offset> positions = <String, Offset>{};
  double nextLeafY = MindMapMetrics.padding;

  /// 放置 [node] 及其子树，返回该子树的**垂直中心**（供父节点居中）。
  double place(MindNode node, int depth) {
    final double x =
        MindMapMetrics.padding +
        depth * (MindMapMetrics.nodeWidth + MindMapMetrics.hGap);
    if (node.children.isEmpty) {
      final double y = nextLeafY;
      nextLeafY += MindMapMetrics.nodeHeight + MindMapMetrics.vGap;
      positions[node.id] = Offset(x, y);
      return y + MindMapMetrics.nodeHeight / 2;
    }
    final List<double> centers = <double>[
      for (final MindNode c in node.children) place(c, depth + 1),
    ];
    final double center = (centers.first + centers.last) / 2;
    final double y = center - MindMapMetrics.nodeHeight / 2;
    positions[node.id] = Offset(x, y);
    return center;
  }

  place(root, 0);

  double maxX = 0;
  double maxY = 0;
  for (final Offset o in positions.values) {
    maxX = math.max(maxX, o.dx + MindMapMetrics.nodeWidth);
    maxY = math.max(maxY, o.dy + MindMapMetrics.nodeHeight);
  }
  return MindMapLayout(
    positions: positions,
    size: Size(maxX + MindMapMetrics.padding, maxY + MindMapMetrics.padding),
  );
}

/// JSON 矩形 `[left, top, right, bottom]` → [Rect]。
Rect _rectFromJson(List<dynamic> j) => Rect.fromLTRB(
  (j[0] as num).toDouble(),
  (j[1] as num).toDouble(),
  (j[2] as num).toDouble(),
  (j[3] as num).toDouble(),
);

/// 思维导图块：画布上的**容器型 item**。
///
/// ## 为什么内部节点不是 `CardItem`
/// 节点位置是**布局算法派生的**（不是用户手放的），所以不需要各自一份 rect 与
/// 命中/撤销开销——那正是"思维导图复用卡片会太大"的根因。内部节点是轻量
/// [MindNode]（树），整张图作为**一个**画布 item 参与拖动/缩放/选中/连线。
///
/// ## 坐标：自然坐标 == 世界坐标（2026-12-17 起**不再按 rect 等比缩放**）
/// [layoutMindMap] 直接在**世界单位**下排版：节点 132×38、正文 14px/1.4 都是
/// 固定世界尺寸（与卡片同一档，统一令牌 [CanvasBlockText]）⇒ 同一相机缩放下
/// 卡片与导图文字一样大、能一起看完；缩放只由相机管，不随 rect / 树变大变小。
/// 内容在 rect 内居中；树变大（加节点）或旧存档 rect 偏小时由
/// [ensureRectFitsLayout] 把 rect 撑到能装下布局。
///
/// 因此导图**不可角点缩放**（[canResize] = false）：拖框改尺寸只动空壳没有意义，
/// 要看全/放大走相机缩放或「适合内容」。
class MindMapItem extends CanvasItem {
  MindMapItem({
    super.id,
    required super.rect,
    super.angle,
    required this.root,
    this.colorSlot,
    super.meta,
  });

  /// 根节点（整棵树）。改树结构后调 [invalidateLayout]。
  MindNode root;

  /// 语义色槽位（覆盖基类的统一读写口）；`null` = 跟随主题墨色。
  @override
  CanvasColorSlot? colorSlot;

  // 能力声明：导图文本是节点级的，不是整 item 一段。
  @override
  CanvasTextEditKind get textEdit => CanvasTextEditKind.mindNode;

  /// 导图内容固定世界尺寸（字号/节点不随 rect 缩放）⇒ 不开放角点缩放。
  @override
  bool get canResize => false;

  MindMapLayout? _layoutCache;

  /// 编辑态下隐藏文字的节点 id（浮层 TextField 接管绘制，避免两层文字叠加）。
  /// 不进序列化（纯 UI 瞬态）。
  String? hiddenTextNodeId;

  /// 布局（惰性 + 缓存；树变化时由 [invalidateLayout] 失效）。
  MindMapLayout get layout => _layoutCache ??= layoutMindMap(root);

  /// 节点/文本/结构变化后调用：下次绘制重算布局。
  void invalidateLayout() => _layoutCache = null;

  /// 绘制/命中/编辑浮层共用的「自然坐标 → 世界坐标」变换。
  ///
  /// 2026-12-17：**scale 恒为 1**（自然坐标即世界坐标——字号/节点尺寸固定，不随
  /// rect 缩放）。`origin` 只负责把布局在 rect 内居中。保留 `scale` 字段是为了
  /// 让 `nodeAt` / `nodeRect` / 编辑浮层继续用同一套乘除公式（未来若某类视图要
  /// 恢复缩放也只需改这一处）。
  ({double scale, Offset origin}) mapTransform() {
    final MindMapLayout l = layout;
    if (l.size.width <= 0 || l.size.height <= 0) {
      return (scale: 1, origin: rect.topLeft);
    }
    return (
      scale: 1,
      origin: Offset(
        rect.left + (rect.width - l.size.width) / 2,
        rect.top + (rect.height - l.size.height) / 2,
      ),
    );
  }

  /// 把 [rect] 撑到至少能装下当前布局（围绕中心扩张；只增不减）。
  ///
  /// 固定世界尺寸后边界框必须罩住内容，否则 hitTest / 选中框会比节点还小。
  /// 调用时机：树新增节点（`editMindNode`）、AI 建图、旧存档载入。
  void ensureRectFitsLayout() {
    final Size l = layout.size;
    if (l.width <= 0 || l.height <= 0) return;
    final double w = math.max(rect.width, l.width);
    final double h = math.max(rect.height, l.height);
    if (w == rect.width && h == rect.height) return;
    rect = Rect.fromCenter(center: rect.center, width: w, height: h);
  }

  /// 世界坐标命中哪个节点（命中框 = 节点自然矩形经等比缩放后）。
  ///
  /// 先 [toLocal] 逆旋转，再按 [mapTransform] 反算自然坐标。遍历顺序为
  /// **后序**（子节点优先），与绘制顺序一致——重叠时命中最上层的那个。
  MindNode? nodeAt(Offset world) {
    final Offset local = toLocal(world);
    final ({double scale, Offset origin}) t = mapTransform();
    if (t.scale <= 0) return null;
    final Offset natural = (local - t.origin) / t.scale;
    MindNode? hit;
    void walk(MindNode node) {
      for (final MindNode c in node.children) {
        walk(c);
        if (hit != null) return;
      }
      if (hit != null) return;
      final Offset? p = layout.positions[node.id];
      if (p == null) return;
      final Rect box = Rect.fromLTWH(
        p.dx,
        p.dy,
        MindMapMetrics.nodeWidth,
        MindMapMetrics.nodeHeight,
      );
      if (box.contains(natural)) hit = node;
    }

    walk(root);
    return hit;
  }

  /// 节点世界矩形（编辑浮层定位用）；节点不存在返回 null。
  Rect? nodeRect(String nodeId) {
    final Offset? p = layout.positions[nodeId];
    if (p == null) return null;
    final ({double scale, Offset origin}) t = mapTransform();
    if (t.scale <= 0) return null;
    return Rect.fromLTWH(
      t.origin.dx + p.dx * t.scale,
      t.origin.dy + p.dy * t.scale,
      MindMapMetrics.nodeWidth * t.scale,
      MindMapMetrics.nodeHeight * t.scale,
    );
  }

  final Map<String, ui.Paragraph> _paragraphs = <String, ui.Paragraph>{};
  final Map<String, String> _paragraphTexts = <String, String>{};
  ui.Color? _paragraphInk;

  @override
  bool hitTest(Offset world, double radius) =>
      rect.inflate(radius).contains(toLocal(world));

  @override
  void paint(ui.Canvas canvas, {ui.Color? ink, ui.Color? slotColor}) {
    // 语义槽位优先（节点底色与描边按它着色）；无槽位则跟随主题墨色。
    final ui.Color base = slotColor ?? ink ?? MindMapMetrics.fallbackInk;
    final bool marked = slotColor != null;
    // 文本颜色随 base；颜色变了要重建段落（缓存的是上一种颜色）。
    if (_paragraphInk != base) {
      _disposeParagraphs();
      _paragraphInk = base;
    }
    final MindMapLayout l = layout;
    if (l.size.width <= 0 || l.size.height <= 0) return;
    // 自然坐标 == 世界坐标（不再按 rect 等比缩放）：固定世界字号的统一规则，
    // 只把布局在 rect 内居中（origin 与 nodeRect/nodeAt/编辑浮层同源）。
    final ({double scale, Offset origin}) t = mapTransform();
    if (t.scale <= 0) return;
    canvas.save();
    canvas.translate(t.origin.dx, t.origin.dy);
    canvas.scale(t.scale);
    _paintBranches(canvas, base);
    _paintNodes(canvas, base, marked);
    canvas.restore();
  }

  /// 父子之间的连线：从父节点右中点到子节点左中点，横向三次贝塞尔。
  void _paintBranches(ui.Canvas canvas, ui.Color base) {
    final ui.Paint paint = ui.Paint()
      ..color = base.withValues(alpha: 0.45)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = ui.StrokeCap.round;

    void walk(MindNode node) {
      final Offset? p = layout.positions[node.id];
      for (final MindNode c in node.children) {
        final Offset? cp = layout.positions[c.id];
        if (p != null && cp != null) {
          final Offset from = Offset(
            p.dx + MindMapMetrics.nodeWidth,
            p.dy + MindMapMetrics.nodeHeight / 2,
          );
          final Offset to = Offset(
            cp.dx,
            cp.dy + MindMapMetrics.nodeHeight / 2,
          );
          final double dx = (to.dx - from.dx) * 0.5;
          canvas.drawPath(
            ui.Path()
              ..moveTo(from.dx, from.dy)
              ..cubicTo(from.dx + dx, from.dy, to.dx - dx, to.dy, to.dx, to.dy),
            paint,
          );
        }
        walk(c);
      }
    }

    walk(root);
  }

  void _paintNodes(ui.Canvas canvas, ui.Color base, bool marked) {
    // 标了语义色时底色/描边加深一档（否则 6% 淡染看不出颜色）。
    final ui.Paint fill = ui.Paint()
      ..color = base.withValues(alpha: marked ? 0.18 : 0.06);
    final ui.Paint edge = ui.Paint()
      ..color = base.withValues(alpha: marked ? 0.55 : 0.35)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 1;

    void walk(MindNode node) {
      final Offset? p = layout.positions[node.id];
      if (p != null) {
        final RRect box = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            p.dx,
            p.dy,
            MindMapMetrics.nodeWidth,
            MindMapMetrics.nodeHeight,
          ),
          const Radius.circular(MindMapMetrics.radius),
        );
        canvas.drawRRect(box, fill);
        canvas.drawRRect(box, edge);
        // 编辑态下该节点的文字由浮层 TextField 接管，这里不画（否则双层叠加）。
        if (node.text.isNotEmpty && node.id != hiddenTextNodeId) {
          // 统一渲染管线 P1：文字起点走唯一度量模块（与编辑浮层同口径）。
          // 结果与旧公式逐项等价：
          //   origin = (textPadding, (nodeHeight − fontSize×lineHeight)/2)
          final CanvasTextLayout metrics = layoutText(
            boxW: MindMapMetrics.nodeWidth,
            boxH: MindMapMetrics.nodeHeight,
            fontSize: MindMapMetrics.fontSize,
            lineHeight: MindMapMetrics.lineHeight,
            pad: MindMapMetrics.textPadding,
            mode: CanvasTextMode.singleCentered,
          );
          canvas.drawParagraph(
            _paragraphOf(node, base),
            Offset(p.dx + metrics.origin.dx, p.dy + metrics.origin.dy),
          );
        }
      }
      for (final MindNode c in node.children) {
        walk(c);
      }
    }

    walk(root);
  }

  /// 单行居中段落（超长省略）；按 (节点 id, 文本) 缓存，颜色变化时整体重建。
  ui.Paragraph _paragraphOf(MindNode node, ui.Color color) {
    final ui.Paragraph? cached = _paragraphs[node.id];
    if (cached != null && _paragraphTexts[node.id] == node.text) return cached;
    final ui.Paragraph p =
        (ui.ParagraphBuilder(
                ui.ParagraphStyle(
                  fontSize: MindMapMetrics.fontSize,
                  height: MindMapMetrics.lineHeight,
                  textAlign: .center,
                  maxLines: 1,
                  ellipsis: '…',
                ),
              )
              ..pushStyle(
                ui.TextStyle(
                  color: color,
                  fontSize: MindMapMetrics.fontSize,
                  fontFeatures: kCanvasPalt,
                ),
              )
              ..addText(node.text))
            .build()
          ..layout(
            const ui.ParagraphConstraints(
              width: MindMapMetrics.nodeWidth - MindMapMetrics.textPadding * 2,
            ),
          );
    _paragraphs[node.id]?.dispose();
    _paragraphs[node.id] = p;
    _paragraphTexts[node.id] = node.text;
    return p;
  }

  void _disposeParagraphs() {
    for (final ui.Paragraph p in _paragraphs.values) {
      p.dispose();
    }
    _paragraphs.clear();
    _paragraphTexts.clear();
  }

  @override
  void dispose() {
    _disposeParagraphs();
    super.dispose();
  }

  /// ⚠️ 字段与**存储契约**逐项对齐（`data/canvas_store.dart` 的 mindmap 分支）：
  /// 节点树自包含序列化（存档可读、可导出、可往返），与卡片的"文本在 blocks"
  /// 不同——思维导图的树先做自包含，投影到 blocks 留待下一步。
  @override
  Map<String, dynamic> toJson({MediaResolver? media}) => <String, dynamic>{
    'type': 'mindmap',
    'id': id,
    'angle': angle,
    'rect': <double>[rect.left, rect.top, rect.right, rect.bottom],
    'nodes': root.toJson(),
    // 空槽位不写（理由同卡片：老存档没这个键，写了会让深比较失配）。
    if (colorSlot != null) 'colorSlot': colorSlot!.name,
    'meta': meta,
  };

  factory MindMapItem.fromJson(
    Map<String, dynamic> j, {
    MediaResolver? media,
  }) => MindMapItem(
    id: j['id'] as String?,
    rect: _rectFromJson(j['rect'] as List),
    angle: (j['angle'] as num?)?.toDouble() ?? 0,
    root: MindNode.fromJson((j['nodes'] as Map).cast<String, dynamic>()),
    colorSlot: canvasColorSlotOf(j['colorSlot']),
    meta: (j['meta'] as Map?)?.cast<String, dynamic>() ?? const {},
  );
}

// ── 树结构编辑（纯函数，不改原树；调用方负责命令落账 + invalidateLayout） ──

/// 在树里找 [nodeId] 的父节点；根没有父 ⇒ null。
MindNode? _parentOf(MindNode root, String nodeId) {
  for (final MindNode c in root.children) {
    if (c.id == nodeId) return root;
    final MindNode? found = _parentOf(c, nodeId);
    if (found != null) return found;
  }
  return null;
}

/// 找节点及其父（一次遍历，编辑操作都要用）。
({MindNode? node, MindNode? parent}) findMindNode(MindNode root, String id) {
  if (root.id == id) return (node: root, parent: null);
  final MindNode? parent = _parentOf(root, id);
  if (parent == null) return (node: null, parent: null);
  for (final MindNode c in parent.children) {
    if (c.id == id) return (node: c, parent: parent);
  }
  return (node: null, parent: null);
}

/// 在 [targetId] 后插入同级节点，返回新节点；根没有同级 ⇒ 返回 null。
MindNode? mindAddSibling(MindNode root, String targetId, {String text = ''}) {
  final r = findMindNode(root, targetId);
  if (r.node == null || r.parent == null) return null;
  final MindNode node = MindNode(text: text);
  final int at = r.parent!.children.indexOf(r.node!) + 1;
  r.parent!.children.insert(at, node);
  return node;
}

/// 给 [targetId] 加第一个/新的子节点，返回新节点。
MindNode? mindAddChild(MindNode root, String targetId, {String text = ''}) {
  final r = findMindNode(root, targetId);
  if (r.node == null) return null;
  final MindNode node = MindNode(text: text);
  r.node!.children.add(node);
  return node;
}

/// 把 [targetId] 提升为父的兄弟（同 `Shift+Tab`）；根或已是顶层 ⇒ null。
MindNode? mindIndentLess(MindNode root, String targetId) {
  final r = findMindNode(root, targetId);
  if (r.node == null || r.parent == null) return null;
  final MindNode? grand = _parentOf(root, r.parent!.id);
  if (grand == null) return null;
  grand.children.add(r.node!);
  r.parent!.children.remove(r.node!);
  return r.node;
}

/// 删除 [targetId] 及其整棵子树；根不可删 ⇒ false。
bool mindRemoveNode(MindNode root, String targetId) {
  final r = findMindNode(root, targetId);
  if (r.node == null || r.parent == null) return false;
  return r.parent!.children.remove(r.node!);
}

/// 新建一张默认思维导图（"中心主题" + 两个分支），插入即可见、可拖。
MindMapItem newMindMapItem({required Rect rect}) => MindMapItem(
  rect: rect,
  root: MindNode(
    text: '中心主题',
    children: <MindNode>[
      MindNode(text: '分支一'),
      MindNode(text: '分支'),
    ],
  ),
);
