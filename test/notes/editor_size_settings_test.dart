// appflowy 内部用的是官方 material，断言渲染树必须用官方类型（fetch 它同名的
// RichText / TextStyle）；MaterialUiCompatibilityBridge 也是迁移期弃用 API。
// ignore_for_file: deprecated_member_use

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart' as official;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sinan/src/app/pending_saves.dart';
import 'package:sinan/src/app/providers.dart';
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/data/settings_store.dart';
import 'package:sinan/src/domain/note.dart';
import 'package:sinan/src/domain/settings.dart';
import 'package:sinan/src/editor/core/note_document_adapter.dart';
import 'package:sinan/src/notes/note_editor_view_appflowy.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 设置 › 编辑器：三个大小设置（正文字号 / 行高（正文）/ 正文宽度）的实时生效闸门。
///
/// 实测暴露的 bug（vendored `appflowy_editor` 上游问题，补丁 29）：
/// `AppFlowyEditor.didUpdateWidget` 只在 `editorState.service` 变时才换
/// `renderer`；而宿主随设置变化会重建 `blockComponentBuilders`（标题档位样式与
/// 上间距、代码块/折叠块字号、图片块 maxWidth 都捕获了旧 `typography`）⇒ 改字号
/// 后正文跟着变、**标题却停在旧字号**（17→24 时 h2 仍 24，应为 34）。
///
/// 这条闸门同时钉住「三个设置都实时生效」：
/// - 正文字号 → 正文 span 字号 + 标题 span 字号（标题走 builder，最易被漏）；
/// - 行高（正文）→ 正文 span 的 height（标题行高固定 1.4，不跟随——文档口径）；
/// - 正文宽度 → `editorStyle.maxWidth`（800 → 1008）与正文块实际左移。
void main() {
  Note note() => Note(
    id: 'n1',
    kind: NoteKind.note,
    title: '标题',
    content: NoteDocumentAdapter.storedContentFromDocument(
      Document(
        root: pageNode(
          children: <Node>[
            headingNode(level: 2, text: '二级标题'),
            paragraphNode(text: '你好世界'),
          ],
        ),
      ),
    ),
    plainText: '二级标题\n你好世界',
    summary: '二级标题 你好世界',
    contentHash: 'h',
    createdAt: DateTime(2026),
    revisedAt: DateTime(2026),
  );

  testWidgets('三个大小设置都实时作用到编辑器（含标题）', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final Database db = sqlite3.openInMemory();
    addTearDown(db.close);
    AppDatabase.migrateForTesting(db);
    final NoteStore store = NoteStore(db);
    final SettingsStore settings = SettingsStore(db);
    final Note n = note();
    await store.restore(n);

    final ProviderContainer container = ProviderContainer(
      overrides: [
        notesProvider.overrideWith(() => _FakeNotes(<Note>[n])),
        settingsStoreProvider.overrideWithValue(settings),
        noteStoreProvider.overrideWithValue(store),
        pendingSavesProvider.overrideWithValue(PendingSaves()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(notesProvider.future);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            ...GlobalMaterialLocalizations.delegates,
            AppFlowyEditorLocalizations.delegate,
          ],
          supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
          builder: (BuildContext context, Widget? child) =>
              MaterialUiCompatibilityBridge(child: child!),
          home: const Scaffold(body: NoteEditorViewAppFlowy(noteId: 'n1')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final EditorState state = tester
        .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
        .editorState;

    /// 找到含 [needle] 的 RichText 并返回 (style, 左缘)。
    ({official.TextStyle? style, double left}) look(String needle) {
      for (final Element e in find.byType(official.RichText).evaluate()) {
        final official.RichText rich = e.widget as official.RichText;
        if (!rich.text.toPlainText().contains(needle)) continue;
        final RenderBox box = e.renderObject! as RenderBox;
        return (
          style: rich.text.style,
          left: box.localToGlobal(Offset.zero).dx,
        );
      }
      throw StateError('没找到 RichText：$needle');
    }

    // ① 默认档：正文 17px（行盒 26 → height 26/17）；h2 = snap(17×1.4) = 24px。
    expect(look('你好世界').style?.fontSize, 17);
    expect(look('二级标题').style?.fontSize, 24);
    expect(state.editorStyle.maxWidth, 800);

    final double leftBefore = look('你好世界').left;

    // ② 正文字号 17 → 24：正文与**标题**都要跟（标题曾停在旧字号——补丁 29）。
    container.read(settingsProvider.notifier).setFontSize(24);
    await tester.pumpAndSettle();
    expect(look('你好世界').style?.fontSize, 24, reason: '正文没跟字号');
    expect(
      look('二级标题').style?.fontSize,
      34,
      reason: '标题字号没跟设置变（h2 = snap(24×1.4)=34）——'
          'vendored renderer 没随 blockComponentBuilders 重建（补丁 29）',
    );
    expect(look('你好世界').style?.height, closeTo(36 / 24, 1e-9));

    // ③ 行高 1.5 → 2.0：正文行盒 24×2=48 ⇒ height 2.0；标题固定 1.4 不变。
    container.read(settingsProvider.notifier).setLineHeight(2.0);
    await tester.pumpAndSettle();
    expect(look('你好世界').style?.height, closeTo(2.0, 1e-9));
    expect(
      look('二级标题').style?.height,
      closeTo(48 / 34, 0.02),
      reason: '标题行高固定 1.4（lineBox(34,1.4)=48），不跟随正文行高',
    );

    // ④ 正文宽度 标准 → 宽：maxWidth 800 → 1008，正文块实际左移 (1008−800)/2。
    container.read(settingsProvider.notifier).setWidthMode(EditorWidthMode.wide);
    await tester.pumpAndSettle();
    expect(state.editorStyle.maxWidth, 1008);
    expect(
      look('你好世界').left,
      closeTo(leftBefore - (1008 - 800) / 2, 1.0),
      reason: '列宽变大后正文块应跟着重新居中',
    );
  });
}

class _FakeNotes extends NotesNotifier {
  _FakeNotes(this.notes);

  final List<Note> notes;

  @override
  Future<List<Note>> build() async => notes;

  @override
  Future<void> saveContent(
    String id,
    String content, {
    required String plainText,
  }) async {}

  @override
  Future<void> saveTitle(String id, String title) async {}
}
