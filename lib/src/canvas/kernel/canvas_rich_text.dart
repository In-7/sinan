import 'dart:ui' as ui;

/// 行内富文本 token 类型（静态渲染与编辑态**共用同一份解析**）。
///
/// 2026-12-17：编辑态的「所见即所得」要跟静态 `RichTextParser` 完全同语法——
/// 各写一套扫描器迟早漂移。故此文件拆成两步：先 [parseCanvasInline] 出 token，
/// 再由静态 adapter 喂 `ui.ParagraphBuilder`、编辑 adapter 喂 `TextSpan`。
enum CanvasInlineKind {
  /// 普通文字。
  normal,

  /// markdown 定界符（`**`、`*`、`_`、`` ` ``、`[`、`](url)`）。
  ///
  /// 静态渲染**跳过不画**；编辑态用极小透明 span **隐藏**它（但字符仍留在
  /// 字符串里 ⇒ 光标/选区偏移与正文索引一一对应，不会漂移）。
  hiddenMarker,

  /// 粗体（`**…**`）。
  bold,

  /// 斜体（`*…*` / `_…_`）。
  italic,

  /// 行内代码（`` `…` ``）。
  code,

  /// 链接（`[文字](url)`）。
  link,
}

/// 一个行内 token；所有 token 的 `text` 拼接起来**逐字节等于原文**（含隐藏
/// 定界符）——这是编辑态能保持光标/选区偏移不漂移的前提。
class CanvasInlineToken {
  const CanvasInlineToken(this.kind, this.text);

  final CanvasInlineKind kind;
  final String text;
}

/// 把 [text] 拆成行内 token（单遍扫描、无正则、只支持行内格式）。
///
/// 语义与旧版 `_parseInline` 逐分支一致；只是把「画」与「解析」拆开。未闭合的
/// 定界符按普通文字输出（不吞字）。
List<CanvasInlineToken> parseCanvasInline(String text) {
  final List<CanvasInlineToken> out = <CanvasInlineToken>[];
  int i = 0;
  final int n = text.length;

  while (i < n) {
    // 粗体：**text**
    if (i + 1 < n && text[i] == '*' && text[i + 1] == '*') {
      final int end = text.indexOf('**', i + 2);
      if (end != -1) {
        out.add(const CanvasInlineToken(CanvasInlineKind.hiddenMarker, '**'));
        out.add(
          CanvasInlineToken(CanvasInlineKind.bold, text.substring(i + 2, end)),
        );
        out.add(const CanvasInlineToken(CanvasInlineKind.hiddenMarker, '**'));
        i = end + 2;
        continue;
      }
    }

    // 斜体：*text* 或 _text_
    if (i < n && (text[i] == '*' || text[i] == '_')) {
      final String marker = text[i];
      final int end = text.indexOf(marker, i + 1);
      if (end != -1 && end > i + 1) {
        out.add(CanvasInlineToken(CanvasInlineKind.hiddenMarker, marker));
        out.add(
          CanvasInlineToken(
            CanvasInlineKind.italic,
            text.substring(i + 1, end),
          ),
        );
        out.add(CanvasInlineToken(CanvasInlineKind.hiddenMarker, marker));
        i = end + 1;
        continue;
      }
    }

    // 行内代码：`text`
    if (text[i] == '`') {
      final int end = text.indexOf('`', i + 1);
      if (end != -1) {
        out.add(const CanvasInlineToken(CanvasInlineKind.hiddenMarker, '`'));
        out.add(
          CanvasInlineToken(CanvasInlineKind.code, text.substring(i + 1, end)),
        );
        out.add(const CanvasInlineToken(CanvasInlineKind.hiddenMarker, '`'));
        i = end + 1;
        continue;
      }
    }

    // 链接：[text](url)
    if (text[i] == '[') {
      final int closeBracket = text.indexOf(']', i + 1);
      if (closeBracket != -1 &&
          closeBracket + 1 < n &&
          text[closeBracket + 1] == '(') {
        final int closeParen = text.indexOf(')', closeBracket + 2);
        if (closeParen != -1) {
          out.add(const CanvasInlineToken(CanvasInlineKind.hiddenMarker, '['));
          out.add(
            CanvasInlineToken(
              CanvasInlineKind.link,
              text.substring(i + 1, closeBracket),
            ),
          );
          // `](url)` 整段都是定界符（静态渲染里只画 link 文字）。
          out.add(
            CanvasInlineToken(
              CanvasInlineKind.hiddenMarker,
              text.substring(closeBracket, closeParen + 1),
            ),
          );
          i = closeParen + 1;
          continue;
        }
      }
    }

    // 普通文本：累积到下一个特殊字符
    int j = i;
    while (j < n &&
        text[j] != '*' &&
        text[j] != '_' &&
        text[j] != '`' &&
        text[j] != '[') {
      j++;
    }
    if (j == i) j++; // 至少前进一个字符（避免死循环）
    out.add(
      CanvasInlineToken(CanvasInlineKind.normal, text.substring(i, j)),
    );
    i = j;
  }
  return out;
}

/// 轻量 markdown 解析器（Phase 4）：支持粗体/斜体/行内代码/链接。
///
/// 设计目标：
/// - **零依赖**：不引第三方包，保持画布内核轻量
/// - **快速**：单遍扫描，无正则
/// - **安全**：只支持行内格式，不支持块级（标题/列表等）
///
/// 支持的语法：
/// - `**bold**` → 粗体
/// - `*italic*` 或 `_italic_` → 斜体
/// - `` `code` `` → 行内代码（等宽字体）
/// - `[text](url)` → 链接（蓝色 + 下划线）
///
/// 不支持（保持简单）：
/// - 标题（#）
/// - 列表（- / 1.）
/// - 代码块（```）
/// - 图片（![...](...)）
class RichTextParser {
  RichTextParser._();

  /// 解析 markdown 文本为 [ui.Paragraph]。
  ///
  /// [text] 原始文本（可能包含 markdown 标记）
  /// [style] 基础文本样式（颜色等）
  /// [width] 排版宽度
  static ui.Paragraph parse(
    String text,
    ui.TextStyle style,
    double width, {
    ui.ParagraphStyle? paragraphStyle,
  }) {
    final ui.ParagraphBuilder builder = ui.ParagraphBuilder(
      paragraphStyle ??
          ui.ParagraphStyle(
            height: 1.4,
            textAlign: ui.TextAlign.left,
          ),
    );

    _parseInline(builder, text, style);

    final ui.Paragraph paragraph = builder.build();
    paragraph.layout(ui.ParagraphConstraints(width: width));
    return paragraph;
  }

  /// 解析行内格式（粗体/斜体/代码/链接）。
  ///
  /// 基础样式挂在**根上**（push 一次、全程不 pop），各 token 再叠自己的差异
  /// 样式：`ParagraphBuilder` 的样式是**栈叠加**语义 ⇒ 粗体/斜体/代码/链接
  /// 都能继承基样式的颜色 / 字号 / 字体回退（旧版只在普通文字上 push base，
  /// 粗体等丢失基样式颜色）。
  static void _parseInline(
    ui.ParagraphBuilder builder,
    String text,
    ui.TextStyle baseStyle,
  ) {
    builder.pushStyle(baseStyle);
    for (final CanvasInlineToken token in parseCanvasInline(text)) {
      switch (token.kind) {
        case CanvasInlineKind.hiddenMarker:
          break;
        case CanvasInlineKind.normal:
          builder.addText(token.text);
        case CanvasInlineKind.bold:
          builder.pushStyle(ui.TextStyle(fontWeight: ui.FontWeight.bold));
          builder.addText(token.text);
          builder.pop();
        case CanvasInlineKind.italic:
          builder.pushStyle(ui.TextStyle(fontStyle: ui.FontStyle.italic));
          builder.addText(token.text);
          builder.pop();
        case CanvasInlineKind.code:
          builder.pushStyle(
            ui.TextStyle(
              fontFamily: 'monospace',
              background: ui.Paint()..color = const ui.Color(0x14000000),
            ),
          );
          builder.addText(token.text);
          builder.pop();
        case CanvasInlineKind.link:
          builder.pushStyle(
            ui.TextStyle(
              color: const ui.Color(0xFF1B4FD8), // 包豪斯蓝
              decoration: ui.TextDecoration.underline,
              decorationColor: const ui.Color(0xFF1B4FD8),
            ),
          );
          builder.addText(token.text);
          builder.pop();
      }
    }
    builder.pop();
  }
}
