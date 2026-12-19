import 'package:flutter/widgets.dart';

import 'canvas_rich_text.dart';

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
    bool markdown = false,
  }) : controller = markdown
           ? CanvasMarkdownEditingController(text: initialText)
           : TextEditingController(text: initialText);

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

/// 编辑态 markdown 的「所见即所得」文本控制器（卡片专用）。
///
/// 与静态 `RichTextParser` **共用 [parseCanvasInline] 同一份解析**：
/// 定界符（`**`、`*`、`` ` ``、`[`、`](url)`）用极小透明 span 隐藏——字符仍留在
/// 字符串里 ⇒ 光标/选区偏移与正文索引一一对应，不会漂移。
///
/// IME 组合中（`composing`）回退默认 span：组合下划线保留，组合提交后再上样式。
class CanvasMarkdownEditingController extends TextEditingController {
  CanvasMarkdownEditingController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (value.composing.isValid && !value.composing.isCollapsed) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    return buildCanvasMarkdownSpan(text, style);
  }
}

/// 把 markdown 源码转成编辑态 [TextSpan]（与静态渲染同语法、同强调样式）。
///
/// 纯函数、可单测：不依赖 BuildContext / 主题。返回的 span 树 `toPlainText()`
/// 与入参 [source] 逐字节相等（隐藏定界符也在）。
TextSpan buildCanvasMarkdownSpan(String source, TextStyle? base) {
  final TextStyle effective = base ?? const TextStyle();
  final List<InlineSpan> spans = <InlineSpan>[];
  for (final CanvasInlineToken token in parseCanvasInline(source)) {
    switch (token.kind) {
      case CanvasInlineKind.hiddenMarker:
        spans.add(
          TextSpan(
            text: token.text,
            style: effective.copyWith(
              fontSize: 0.01,
              color: const Color(0x00000000),
              letterSpacing: 0,
            ),
          ),
        );
      case CanvasInlineKind.normal:
        spans.add(TextSpan(text: token.text, style: effective));
      case CanvasInlineKind.bold:
        spans.add(
          TextSpan(
            text: token.text,
            style: effective.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      case CanvasInlineKind.italic:
        spans.add(
          TextSpan(
            text: token.text,
            style: effective.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      case CanvasInlineKind.code:
        spans.add(
          TextSpan(
            text: token.text,
            style: effective.copyWith(
              fontFamily: 'monospace',
              backgroundColor: const Color(0x14000000),
            ),
          ),
        );
      case CanvasInlineKind.link:
        spans.add(
          TextSpan(
            text: token.text,
            style: effective.copyWith(
              color: const Color(0xFF1B4FD8),
              decoration: TextDecoration.underline,
              decorationColor: const Color(0xFF1B4FD8),
            ),
          ),
        );
    }
  }
  return TextSpan(style: effective, children: spans);
}

/// 在选区上切换行内 markdown 标记（`**` 粗体 / `*` 斜体）。
///
/// - **空选区**：插入一对标记，光标停在中间（随打随生效）；
/// - **选区已被标记包裹**：去掉外层标记；
/// - **否则**：给选区包上标记并保持内文仍被选中。
///
/// 纯函数（只改 [TextEditingValue]），便于单测；供编辑浮层 Ctrl/Cmd+B·I 用。
/// 斜体 `*` 的包裹检测避开粗体 `**` 的边界（防止把粗体误拆成斜体）。
TextEditingValue toggleMarkdownMarker(TextEditingValue value, String marker) {
  final String text = value.text;
  final TextSelection sel = value.selection;
  if (!sel.isValid) return value;
  final int start = sel.start;
  final int end = sel.end;
  if (start < 0 || end > text.length || start > end) return value;

  if (start == end) {
    final String next = text.replaceRange(
      start,
      start,
      '$marker$marker',
    );
    return value.copyWith(
      text: next,
      selection: TextSelection.collapsed(offset: start + marker.length),
      composing: TextRange.empty,
    );
  }

  final bool wrapped =
      start >= marker.length &&
      end + marker.length <= text.length &&
      text.substring(start - marker.length, start) == marker &&
      text.substring(end, end + marker.length) == marker;
  // 斜体 '*' 的包裹检测避开粗体 '**' 的边界：包裹标记的**外侧**还挨着 '*'
  // （`***x***` / 选区落在 `**粗体**` 内部）说明这不是独立斜体，别误拆。
  final bool boldAdjacent =
      marker == '*' &&
      ((start - marker.length - 1 >= 0 &&
              text[start - marker.length - 1] == '*') ||
          (end + marker.length < text.length &&
              text[end + marker.length] == '*'));

  if (wrapped && !boldAdjacent) {
    final String next =
        text.substring(0, start - marker.length) +
        text.substring(start, end) +
        text.substring(end + marker.length);
    return value.copyWith(
      text: next,
      selection: TextSelection(
        baseOffset: start - marker.length,
        extentOffset: end - marker.length,
      ),
      composing: TextRange.empty,
    );
  }

  final String next =
      text.substring(0, start) +
      marker +
      text.substring(start, end) +
      marker +
      text.substring(end);
  return value.copyWith(
    text: next,
    selection: TextSelection(
      baseOffset: start + marker.length,
      extentOffset: end + marker.length,
    ),
    composing: TextRange.empty,
  );
}
