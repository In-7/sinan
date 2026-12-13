import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/app/note_list_column.dart';
import 'package:sinan/src/domain/note.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 桌面笔记/画布列表行标题可编辑（2026-12-10）：
/// 双击标题 / 右键「重命名」→ 就地 TextField → 提交走 onRename 落库。
/// 之前误改废弃的 HubNav（2026-09-30 已是历史），本闸门钉真组件 NoteListRow。
void main() {
  Note sample() => Note(
    id: 'c1',
    kind: NoteKind.canvas,
    title: '画布标题',
    content: '',
    plainText: '',
    summary: '',
    contentHash: '',
    createdAt: DateTime(2026, 12, 13),
    revisedAt: DateTime(2026, 12, 14),
  );

  Future<List<String>> pumpRow(
    WidgetTester tester, {
    required ValueChanged<String> onRename,
  }) async {
    final List<String> renames = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: NoteListRow(
                note: sample(),
                onOpen: () => renames.add('<open>'),
                onRename: (String t) {
                  renames.add(t);
                  onRename(t);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return renames;
  }

  testWidgets('右键菜单含「重命名」', (tester) async {
    await pumpRow(tester, onRename: (_) {});
    await tester.tap(find.text('画布标题'), buttons: 2);
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
  });

  testWidgets('双击标题 ⇒ TextField 出现，提交走 onRename', (tester) async {
    final List<String> renames = await pumpRow(tester, onRename: (_) {});
    final Offset center = tester.getCenter(find.text('画布标题'));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    final Finder field = find.byType(EditableText);
    expect(field, findsOneWidget, reason: '双击应进入就地改名');
    expect(find.byType(TextField), findsNothing,
        reason: '用裸 EditableText 而非 TextField——后者带 InputDecorator 会画蓝框');
    renames.clear();
    await tester.enterText(field, '新画布名');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(renames, <String>['新画布名'], reason: '提交应把新标题交给父层落库');
    expect(find.byType(EditableText), findsNothing, reason: '提交后退出编辑态');
  });

  testWidgets('单击仍只切换笔记（不误触改名）', (tester) async {
    final List<String> renames = await pumpRow(tester, onRename: (_) {});
    await tester.tap(find.text('画布标题'));
    await tester.pumpAndSettle();
    expect(renames, <String>['<open>']);
    expect(find.byType(EditableText), findsNothing);
  });
}
