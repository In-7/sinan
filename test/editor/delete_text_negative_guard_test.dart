// ignore_for_file: deprecated_member_use
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../third_party/appflowy_editor/test/new/util/document_util.dart';

/// 输入法连续标点替换时，AppFlowy 的 deleteSelection 可能算出负 selection.length
/// （跨节点首尾 offset 相减），喂给 deleteText 触发断言崩溃。
/// 与 slash_menu_delete_guard_test 同款：非法 index/length 应 no-op 而非崩溃。
void main() {
  test('deleteText 收到负 length 不抛越界异常、文本不变', () async {
    final Document document = Document.blank().addParagraph(
      initialText: '我在这里。。。。。///');
    final EditorState state = EditorState(document: document);
    final Node node = state.document.root.children.first;
    final String before = node.delta!.toPlainText();

    // 模拟 deleteSelection 算出的负长度：index=4, length=-3（用户实测值）
    final transaction = state.transaction;
    transaction.deleteText(node, 4, -3);
    // 不应抛异常；且非法操作不应改动文本。
    await state.apply(transaction);
    expect(node.delta!.toPlainText(), before);
  });

  test('deleteText 正常删除仍然生效（防护不误伤合法调用）', () async {
    final Document document = Document.blank().addParagraph(
      initialText: '我在这里。。。。。///',
    );
    final EditorState state = EditorState(document: document);
    final Node node = state.document.root.children.first;

    final transaction = state.transaction;
    transaction.deleteText(node, 2, 3); // 删掉 "这里。"
    await state.apply(transaction);
    expect(node.delta!.toPlainText(), '我在。。。。///');
  });
}
