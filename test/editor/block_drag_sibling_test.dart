import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/editor/blocks/custom_block_components.dart';

/// 块手柄拖拽的**语义闸门**（2026-12-01 用户实报「拖「我在这里」时图片跟着走」）：
///
/// 第一派定案——拖拽**只做兄弟排序**，不制造父子关系。官方 example 把 `right`
/// 折叠成 center 又走 `child(0)`，拖到目标下半部中间就把块变成目标的子块，
/// `moveNode` 搬整棵子树 ⇒ 图片跟着走。这里钉三件事：
/// ① 落点路径函数只返回 `.next` 或原 path，绝不返回 `child(0)`；
/// ② 源码里落点决策处不再有 `child(0)` 分支（防将来偷偷改回去）；
/// ③ 嵌套块的兄弟落点仍与父块同层（不动 path 的深度）。
void main() {
  group('落点路径：只做兄弟排序', () {
    test('下半部 → 目标之后（.next）', () {
      final Path target = <int>[1];
      final Path next = sinanDropPath(target, after: true);
      expect(next, equals(<int>[2]), reason: '插到目标后一位');
      expect(next.length, equals(target.length), reason: '同层兄弟');
    });

    test('上半部 → 目标之前（原 path）', () {
      final Path target = <int>[1];
      expect(sinanDropPath(target, after: false), equals(<int>[1]));
    });

    test('嵌套块的兄弟落点仍与父块同层（不是 child(0)）', () {
      // 目标本身是 [0, 1]（某块的第二个子块）时，兄弟落点是 [0, 2]，
      // 而不是 [0, 1, 0]——后者就是"变成目标的子块"，会带走它的子树。
      expect(
        sinanDropPath(<int>[0, 1], after: true),
        equals(<int>[0, 2]),
        reason: '深度不变：仍是原父块的孩子',
      );
    });
  });

  test('源码闸门：落点决策里不再有 child(0) 嵌套入口', () {
    final String src = File(
      'lib/src/editor/blocks/custom_block_components.dart',
    ).readAsStringSync();
    // 注释里提到历史 bug 的 "child(0)" 允许；只看可执行代码行。
    final List<String> codeLines = src
        .split('\n')
        .where((String line) => !line.trimLeft().startsWith('///'))
        .where((String line) => !line.trimLeft().startsWith('//'))
        .toList();
    final List<String> offenders = codeLines
        .where((String line) => line.contains('.child(0)'))
        .toList();
    expect(offenders, isEmpty, reason: '拖拽落点不得再产生子块：${offenders.join('; ')}');
    expect(src, isNot(contains('_DragHorizontal')), reason: '水平三档已删');
  });
}
