import 'package:flutter/widgets.dart';

/// 一次画布文本编辑会话（编辑态状态机，2026-12-13）。
///
/// 把原先散落的三样东西——`_editingItemId` / `_editingNodeId` /
/// `_textEditController`——收成一个**不可拆分的状态单元**：
/// 要么没有会话（不在编辑），要么三样齐全。这样 "有 itemId 却没有 controller"
/// 或 "换会话时忘了清旧 controller" 这类中间态从结构上不存在。
///
/// 生命周期只由 [CanvasController] 的状态机管：
/// begin（建会话）→ commit/cancel（收会话）。本类只持数据 + 释放控制器。
class EditSession {
  EditSession({
    required this.itemId,
    required this.nodeId,
    required String initialText,
  }) : controller = TextEditingController(text: initialText);

  /// 正在编辑的 item id。
  final String itemId;

  /// 正在编辑的导图节点 id；null ⇒ 编辑的是卡片文本。
  final String? nodeId;

  /// 文本控制器（UI 层绑定 EditableText/TextField）。
  final TextEditingController controller;

  /// 编辑的是否为导图节点（而非整张卡片）。
  bool get isMindNode => nodeId != null;

  /// 释放文本控制器。会话对象本身不可复用，结束后直接丢弃。
  void dispose() => controller.dispose();
}
