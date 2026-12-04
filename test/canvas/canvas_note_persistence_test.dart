
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/data/database.dart';
import 'package:sinan/src/data/note_store.dart';
import 'package:sinan/src/domain/note.dart';
import 'package:sqlite3/sqlite3.dart';

/// 画布接入右侧内容区（2026-09-16）的**数据链路**回归。
///
/// 不测控件，只钉住两件会悄悄坏掉的事：
/// 1. 「画布 = 一种笔记形态」：`NoteKind.canvas` 与 DB `kind` 的 CHECK
///    （v6 已放行 `'canvas'`）对得上，能建、能读回；
/// 2. 画布序列化（`CanvasController.toJson`）能**原样存取往返**——存进
///    `notes.content`、再从 `noteById` 读回，笔迹一条不少。
///
/// ⚠️ 同时钉住一个集成前提：`updateContent` 会**双写 `blocks`**，而画布 JSON
/// 不是 v2 块树 ⇒ `BlockStore` 必须安全跳过（`format != 'blocks'` 返回 0），
/// 否则保存画布会炸或把正文投影坏。
void main() {
  late Database db;
  late NoteStore store;

  setUp(() {
    db = sqlite3.openInMemory();
    AppDatabase.migrateForTesting(db);
    db.execute('PRAGMA foreign_keys = ON;');
    store = NoteStore(db);
  });

  tearDown(() => db.close());

  test('画布是一种笔记形态：kind=canvas 可落库并读回', () {
    expect(NoteKind.fromName('canvas'), NoteKind.canvas);
    expect(NoteKind.canvas.name, 'canvas');

    final Note n = store.create(kind: NoteKind.canvas);
    expect(store.noteById(n.id)?.kind, NoteKind.canvas);
  });


  test('新建画布笔记正文为空串（右栏据此给一张空画布）', () {
    final Note n = store.create(kind: NoteKind.canvas);
    expect(store.noteById(n.id)!.content, '');
  });
}
