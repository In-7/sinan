import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/widgets.dart' show KeyEventResult;

/// Shift+Tab 提升**非白名单块**（图片 / 代码 / 表格 / callout / 公式…）为兄弟块。
///
/// ## 为什么需要
/// 官方 `outdentCommand` 的 `isOutdentable` 有两道白名单关卡：
/// ① 父块类型 ∈ `indentableBlockTypes`（Paragraph / 三种列表）；
/// ② 被提升的块自身类型也 ∈ 同一白名单。
/// 图片等媒体块两者都不满足 ⇒ handler 直接返回 `handled`（吞掉按键）却不做事——
/// 用户实报「Shift+Tab 按着没反应」。第一派定案后层级只靠 Tab/Shift+Tab，
/// 这条缺口必须补。
///
/// ## 分工（与官方零冲突）
/// 本命令排在 `standardCommandShortcutEvents` **之前**（先命中先赢）：
/// - 选区里的块全是官方白名单类型 ⇒ 返回 `ignored`，交回官方原样处理；
/// - 否则（含任一非白名单块）⇒ 由本命令提升：删掉这些块，插到父块的下一 siblings
///   位置（`parent.path.next`），保持它们彼此顺序与子树。
///
/// 顶层块（path.length == 1）返回 `ignored`——没有父块可提升。
///
/// ⚠️ 不能改成"扩大 vendored 的 indentableBlockTypes"：官方 handler 用
/// `insertNodes(startPath, nodes, deepCopy: true)` 对图片块会重建节点（丢 URL/尺寸），
/// 而这里走 `moveNode`（`deepCopy: false`）是**同节点搬移**，媒体属性原样保留。
final CommandShortcutEvent sinanOutdentCommand = CommandShortcutEvent(
  key: 'sinan.block.outdent',
  getDescription: () => '提升为兄弟块（Shift+Tab）',
  command: 'shift+tab',
  handler: _sinanOutdentHandler,
);

/// 落点路径：把 [nodes] 从父块里搬到 `parent.path.next`（兄弟位置）。
/// 抽成纯函数便于闸门测试，无需搭台编辑器。
///
/// 返回 null 表示不该动（顶层块 / 选区为空 / 不是同一父块的直接子块）。
Path? sinanOutdentTargetPath(Iterable<Node> nodes) {
  final List<Node> list = nodes.toList();
  if (list.isEmpty) return null;
  final Node first = list.first;
  final Node? parent = first.parent;
  if (parent == null) return null;
  // 顶层块（path.length == 1）没有"再上一层"——它的 parent 是 page 根节点，
  // 提升它会把它移出文档，必须拒绝。
  if (first.path.length <= 1) return null;
  // 只提升同一父块的直接子块；跨层（如选区含孙块）交给官方或忽略。
  if (list.any(
    (Node n) =>
        n.parent != parent || n.path.length != parent.path.length + 1,
  )) {
    return null;
  }
  return parent.path.next;
}

KeyEventResult _sinanOutdentHandler(EditorState editorState) {
  final Selection? selection = editorState.selection?.normalized;
  if (selection == null) return KeyEventResult.ignored;

  final List<Node> nodes = editorState.getNodesInSelection(selection).normalized;
  if (nodes.isEmpty) return KeyEventResult.ignored;

  // 官方白名单内的块交回官方（不重复实现 Text/List 的缩进语义）。
  if (nodes.every((Node n) => indentableBlockTypes.contains(n.type))) {
    return KeyEventResult.ignored;
  }

  final Path? newPath = sinanOutdentTargetPath(nodes);
  if (newPath == null) return KeyEventResult.ignored;

  final transaction = editorState.transaction
    ..deleteNodes(nodes)
    ..insertNodes(newPath, nodes, deepCopy: false)
    ..afterSelection = Selection.collapsed(Position(path: newPath));
  unawaited(editorState.apply(transaction));
  return KeyEventResult.handled;
}
