import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show Database, ResultSet, Row, sqlite3;

import '../block_store.dart';
import 'block_serializer.dart';

/// 一轮导出的结果：写了几篇、几篇失败、失败原因的第一条。
///
/// 之所以不再只返回"写出的篇数"：目录不可写 / 磁盘满时逐篇异常会被吞掉，
/// 篇数是 0，界面于是把"全部失败"念成「没有需要导出的改动」（2026-11-30 修）。
class MdExportResult {
  const MdExportResult({this.written = 0, this.failed = 0, this.error});

  /// 成功写盘的篇数。
  final int written;

  /// 失败的篇数（磁盘满 / 权限 / 路径被占用…）。
  final int failed;

  /// 第一条失败原因（`toString()` 形态），全成功时为 null。
  final String? error;

  bool get isEmpty => written == 0 && failed == 0;
}

/// Markdown **单向镜像**（2026-10-17 用户定）：权威在 `blocks` 表，磁盘 `.md`
/// 只是导出镜像（Obsidian 可直接打开）。
///
/// ## 三条规矩
/// 1. **只写不读**：用户手改过的 .md 不会被回收，下次保存即以库为准覆写——
///    不做双向合并（那是 Notion/Obsidian 都踩烂的坑）。
/// 2. **幂等可续**：`md_mirror` 侧表记每篇的导出路径 + 导出时的 `revised_at`，
///    扫描条件 = 比记录新（或无记录）。崩溃/重启后靠库状态自愈，不需要内存态。
/// 3. **可预期**：文件名 = 干净化的标题（撞名退 `<标题> <id8>.md`），标题改了就
///    删旧写新（等同改名）。
///
/// ## 不导的
/// - `canvas`：画布是空间排版，压成 Markdown 没有意义；
/// - `stream`：灵感收件箱的系统隐藏容器，不该出现在用户文件系统里。
///
/// ## 图片 / 附件
/// 块里存的是**本机绝对路径**（`<appSupport>/media/<时间戳>.png`）。直接写进
/// `.md` 在 Obsidian 里是死链、换机必断 ⇒ 导出时复制进 `<导出目录>/attachments/`，
/// 链接改写为相对路径（媒体名是时间戳，天然不撞）。删笔记**不**回收附件
/// （要做就得引用计数，不值当）。
///
/// ## 引用 = wikilink
/// `ref` 块导出成 `[[文件名]]`（`ref_view='embed'` ⇒ `![[文件名]]`）：引用边本来
/// 就存在 `blocks`（`ref_type` / `ref_id`），反链读的是同一份数据
/// （`NoteStore.backlinks`）。导出只是把它**投影**成 Obsidian 认得的语法——
/// 不解析正文、不建链接表、不做双向合并。
///
/// ⚠️ 「文件名」必须和落盘**同源**（[_desiredPath]）：撞名时文件会退成
/// `<标题> <id8>.md`，此时引用也必须写 `[[标题 <id8>]]`，否则链到同名的那篇去。
///
/// ## 已知取舍
/// 用户手动删掉的 .md **不会**自动重建（避免"删了又冒出来"）；想全量重生只能
/// 让笔记重新保存（revised_at 变新）或点「立即导出」。
class MdMirror {
  MdMirror(this.db);

  final Database db;

  /// 解析导出目录：用户显式选过就用它，否则落在应用数据目录的 `markdown-mirror`。
  static String resolveDir(String appDataDir, String overrideDir) =>
      overrideDir.trim().isNotEmpty
      ? overrideDir.trim()
      : p.join(appDataDir, 'markdown-mirror');

  /// 扫描并导出所有"比导出记录新"的笔记。
  MdExportResult exportPending({required String dir}) {
    final List<String> ids = db
        .select(
          '''
          SELECT n.id FROM notes n
          LEFT JOIN md_mirror m ON m.note_id = n.id
          WHERE n.deleted_at IS NULL
            AND n.kind IN ('spark', 'note')
            AND (m.note_id IS NULL OR n.revised_at > m.revised_at)
          ORDER BY n.revised_at ASC''',
        )
        .map((Row r) => r['id'] as String)
        .toList(growable: false);
    return _run(ids, dir);
  }

  /// **全量**导出（无视 `revised_at`）：换了导出目录、或用户点「立即导出」时用。
  ///
  /// 与 [exportPending] 的差别只有"选哪些笔记"——都走 [exportOne]，因此改名 /
  /// 撞名 / 删旧文件那套规矩完全一致（换目录时旧目录里的文件会被顺手删掉，
  /// 因为账本里记的还是旧路径）。
  MdExportResult exportAll({required String dir}) {
    final List<String> ids = db
        .select(
          'SELECT id FROM notes WHERE deleted_at IS NULL '
          "AND kind IN ('spark', 'note') ORDER BY revised_at ASC",
        )
        .map((Row r) => r['id'] as String)
        .toList(growable: false);
    return _run(ids, dir);
  }

  /// 逐篇导出，**单篇失败不拖垮整轮**，但失败要计数并带出首个原因——
  /// 早先只吞掉异常、返回成功篇数，UI 于是把"目录不可写"念成「没有需要导出的
  /// 改动」（2026-11-30 修）。
  MdExportResult _run(List<String> ids, String dir) {
    int written = 0;
    int failed = 0;
    String? error;
    for (final String id in ids) {
      try {
        if (exportOne(id, dir: dir)) written++;
      } on Object catch (e) {
        failed++;
        error ??= e.toString();
      }
    }
    return MdExportResult(written: written, failed: failed, error: error);
  }

  /// 导出单篇，返回是否写了文件（笔记不存在 / 是不该导的形态 ⇒ false）。
  bool exportOne(String noteId, {required String dir}) {
    final ResultSet rows = db.select(
      'SELECT title, created_at, revised_at, plain_text, kind, tags FROM notes '
      'WHERE id = ? AND deleted_at IS NULL',
      <Object?>[noteId],
    );
    if (rows.isEmpty) return false;
    final Row note = rows.first;
    final String kind = (note['kind'] as String?) ?? '';
    if (kind != 'spark' && kind != 'note') return false;

    final String title = (note['title'] as String?) ?? '';
    final int createdAt = (note['created_at'] as int?) ?? 0;
    final int revisedAt = (note['revised_at'] as int?) ?? 0;
    final Map<String, Object?>? document = _documentOf(noteId);
    final String markdown = noteToMarkdown(
      noteId: noteId,
      title: title,
      createdAt: createdAt,
      revisedAt: revisedAt,
      document: document,
      // 分组名也是标签（同名标签）⇒ 一起写进 frontmatter，否则在 Obsidian 里
      // 完全看不见"这篇属于哪组"。
      tags: _tagsOf(note['tags']),
      // 存量 Delta 笔记（没有块行）：用快照清洗列兜底，文本不丢。
      plainFallback: (note['plain_text'] as String?) ?? '',
      // 引用块 → `[[文件名]]`：边本来就在库里（`ref` 块的 ref_type/ref_id），
      // 导出只是把它投影成 Obsidian 能认的 wikilink，不解析正文、不建表。
      refLink: _refLinker(dir),
      // 图片 / 附件：本机绝对路径 ⇒ 复制进 attachments/ 并改写相对路径。
      mediaLink: (String url) => _mediaLink(dir, url),
    );

    final String target = _desiredPath(dir: dir, noteId: noteId, title: title);
    _dropStaleFile(noteId, target);
    final File f = File(target);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(markdown, flush: true);
    db.execute(
      'INSERT INTO md_mirror (note_id, path, revised_at) VALUES (?, ?, ?) '
      'ON CONFLICT(note_id) DO UPDATE SET '
      'path = excluded.path, revised_at = excluded.revised_at',
      <Object?>[noteId, target, revisedAt],
    );
    return true;
  }

  /// 笔记**删除前**调：清掉镜像文件（`md_mirror` 行由 CASCADE 清，文件它管不到）。
  ///
  /// 这里**连账本行一起删**：文件没了但行还在 ⇒ "revised_at 没变" 就永远不会
  /// 补写。关着开关删、开回来再从回收站恢复的笔记会永久缺文件（2026-11-30 修）。
  void removeForNote(String noteId) {
    final ResultSet rows = db.select(
      'SELECT path FROM md_mirror WHERE note_id = ?',
      <Object?>[noteId],
    );
    if (rows.isNotEmpty) _deleteFile(rows.first['path'] as String);
    db.execute('DELETE FROM md_mirror WHERE note_id = ?', <Object?>[noteId]);
  }

  // ─────────────────────────── 内部 ───────────────────────────

  /// 引用块解析器（**导出本篇期间**带缓存：同一目标可能被引用多次）。
  ///
  /// 口径与编辑器 `_resolveRefTarget` 一致：块引用（`ref_type='block'`）显示
  /// 它**所属笔记**的标题（块级定位在编辑里也还没做）。
  ///
  /// [dir] 必须传：链接目标要**和落盘文件名同源**（撞名会退 id8）。
  MdRefLink? Function(String, String) _refLinker(String dir) {
    final Map<String, MdRefLink?> cache = <String, MdRefLink?>{};
    return (String refType, String refId) {
      final String key = '$refType:$refId';
      if (cache.containsKey(key)) return cache[key];
      final MdRefLink? link = _resolveRef(refType, refId, dir);
      cache[key] = link;
      return link;
    };
  }

  MdRefLink? _resolveRef(String refType, String refId, String dir) {
    if (refId.isEmpty) return null;
    // 灵感没有镜像文件 ⇒ 落纯文本，不往 Obsidian 图谱里塞死链。
    if (refType == 'stream') {
      final ResultSet rs = db.select(
        'SELECT text FROM stream_items WHERE id = ?',
        <Object?>[refId],
      );
      if (rs.isEmpty) return null;
      final String text = ((rs.first['text'] as String?) ?? '').trim();
      final String first = text.split('\n').first.trim();
      final String label = first.length <= 24
          ? first
          : '${first.substring(0, 24)}…';
      return MdRefLink('灵感：${label.isEmpty ? '（空）' : label}', linked: false);
    }
    final ResultSet rs = refType == 'block'
        ? db.select(
            'SELECT n.id AS id, n.title AS title, n.kind AS kind FROM blocks b '
            'JOIN notes n ON n.id = b.note_id '
            'WHERE b.id = ? AND n.deleted_at IS NULL',
            <Object?>[refId],
          )
        : db.select(
            'SELECT id, title, kind FROM notes '
            'WHERE id = ? AND deleted_at IS NULL',
            <Object?>[refId],
          );
    if (rs.isEmpty) return null;
    final Row r = rs.first;
    final String targetId = (r['id'] as String?) ?? '';
    final String title = ((r['title'] as String?) ?? '').trim();
    final String kind = (r['kind'] as String?) ?? '';
    // 有镜像文件的形态：链接目标**就是它落盘时的文件名**（含撞名的 id8 后缀）。
    // 早先这里写死 `_slug(title)`，撞名那篇实际是 `<标题> <id8>.md` ⇒ 引用会
    // 链到同名的另一篇（2026-11-30 修）。
    if ((kind == 'note' || kind == 'spark') && targetId.isNotEmpty) {
      final String file = _desiredPath(
        dir: dir,
        noteId: targetId,
        title: title,
      );
      return MdRefLink(p.basenameWithoutExtension(file));
    }
    // 画布 / 灵感没有 .md：写纯文本并标出形态，避免在 Obsidian 里长出死链节点。
    final String label = title.isEmpty ? '未命名笔记' : title;
    return MdRefLink('$label（${kind == 'canvas' ? '画布' : '灵感'}）', linked: false);
  }

  /// 块树（v2 文档 JSON 里的 `document` 节点）；无块行 ⇒ null（走纯文本兜底）。
  Map<String, Object?>? _documentOf(String noteId) {
    final String? json = BlockStore(db).readNoteDocument(noteId);
    if (json == null) return null;
    final Object? decoded = jsonDecode(json);
    if (decoded is! Map) return null;
    final Object? doc = decoded['document'];
    return doc is Map<String, Object?> ? doc : null;
  }

  /// 目标路径：`<slug>.md`；被**别的**笔记占用时退 `<slug> <id8>.md`。
  ///
  /// 三条抢占规则（2026-11-30）：
  /// 1. **大小写**：Windows / macOS 默认不区分大小写 ⇒ `Alpha.md` 与 `alpha.md`
  ///    是同一个文件。两篇笔记撞进去时只留**id 最小**的那篇占原名（与导出顺序
  ///    无关，落败方账本一改就稳定），另一篇退 id8——早先两篇会互相覆盖。
  /// 2. **别人的文件**：账本里没有、磁盘上却已经有一个同名文件（用户在 Obsidian
  ///    里自己写的、或别的应用写的）⇒ 不抢它的名字（也不覆盖）。
  /// 3. 判断"这个文件是不是我们给这篇写的"看 frontmatter 的 `id:`——账本丢了
  ///    （换库 / 手工清表）也不会把自己以前导出的文件当外人。
  ///
  /// ⚠️ 已知残余：被引用方**还没导出**、而它的 slug 恰好在同一轮里先被另一篇
  /// 同名笔记抢走时，引用会少一次 id8（下次那篇重导 / 点「立即导出」后修正）。
  /// 彻底消除要给整轮预分配文件名，代价不成比例。
  String _desiredPath({
    required String dir,
    required String noteId,
    required String title,
  }) {
    final String slug = _slug(title);
    final String plain = p.join(dir, '$slug.md');
    final String suffixed = p.join(dir, '$slug ${_shortId(noteId)}.md');
    final Set<String> owners = _ownersOf(plain);
    if (owners.isEmpty) {
      final File f = File(plain);
      if (f.existsSync() && !_headerHasId(f, noteId)) return suffixed;
      return plain;
    }
    if (owners.length > 1) {
      // 历史脏数据：两篇笔记的账本指着同一物理文件 ⇒ 只留 id 最小者。
      final List<String> sorted = owners.toList()..sort();
      return sorted.first == noteId ? plain : suffixed;
    }
    return owners.contains(noteId) ? plain : suffixed;
  }

  /// 账本里**占着这个物理路径**的笔记（大小写不敏感；Linux 上大小写敏感）。
  ///
  /// SQL 用 `COLLATE NOCASE` 取候选（只折叠 ASCII，正好覆盖盘符 / 拉丁标题），
  /// 再在 Dart 侧按当前平台的文件系统语义过滤——不能只靠 SQL：Linux 上
  /// `Alpha.md` 与 `alpha.md` 是**两个**合法文件。
  Set<String> _ownersOf(String path) {
    final ResultSet rows = db.select(
      'SELECT note_id, path FROM md_mirror WHERE path = ? COLLATE NOCASE',
      <Object?>[path],
    );
    return <String>{
      for (final Row r in rows)
        if (_samePath(r['path'] as String, path)) r['note_id'] as String,
    };
  }

  /// 同一物理文件？Windows / macOS 默认文件系统不区分大小写（Linux 区分）。
  static bool _samePath(String a, String b) =>
      Platform.isWindows || Platform.isMacOS
      ? a.toLowerCase() == b.toLowerCase()
      : a == b;

  /// 这个文件是不是**这篇笔记**以前导出的（frontmatter 第一行的 `id:`）。
  ///
  /// 只读前 256 字节：`id` 就在 YAML 头的第一行。读不到（被占用 / 权限）时
  /// 当作自己的——宁可覆盖自己，也不要在旁边另造一个名字。
  static bool _headerHasId(File f, String noteId) {
    try {
      final RandomAccessFile raf = f.openSync();
      try {
        final List<int> head = raf.readSync(256);
        return utf8.decode(head, allowMalformed: true).contains('id: $noteId');
      } finally {
        raf.closeSync();
      }
    } on Object {
      return true;
    }
  }

  /// 标题改过（目标路径 ≠ 上次路径）⇒ 删旧文件，等同改名。
  ///
  /// 两种情况**不删**：① 大小写不同的同一物理文件（写入会覆盖它）；② 旧路径
  /// 已被**别的**笔记接管（历史脏数据：两篇曾指向同一物理文件）——删它就是删
  /// 别人的镜像。
  void _dropStaleFile(String noteId, String target) {
    final ResultSet prev = db.select(
      'SELECT path FROM md_mirror WHERE note_id = ?',
      <Object?>[noteId],
    );
    if (prev.isEmpty) return;
    final String old = prev.first['path'] as String;
    if (_samePath(old, target)) return;
    if (_ownersOf(old).any((String id) => id != noteId)) return;
    _deleteFile(old);
  }

  void _deleteFile(String path) {
    try {
      final File f = File(path);
      if (f.existsSync()) f.deleteSync();
    } on Object {
      // 被占用 / 无权限：留给用户，不阻断主流程。
    }
  }

  // ── 后台导出（UI 线程不碰解析 / 写盘）────────────────────────────────

  /// 上一次后台导出的 Future：**串行化**队列——连点「立即导出」不会两个 isolate
  /// 同时写同一批文件（后一次等前一次收尾）。
  static Future<MdExportResult> _serial = Future<MdExportResult>.value(
    const MdExportResult(),
  );

  /// 在后台 isolate 跑一轮导出，返回本轮结果（写了几篇 / 几篇失败 / 首个原因）。
  ///
  /// 为什么另开连接：`sqlite3` 的 `Database` 句柄**绑定创建它的 isolate**，不能
  /// 直接跨 isolate 传（与 `runStartupBackfill` 同一手法）。WAL + `busy_timeout`
  /// 让第二连接与主连接并行读写。
  ///
  /// [all] = true 时无视 `revised_at` 全量重写（换目录 / 手动触发）。
  static Future<MdExportResult> exportPendingInBackground({
    required String dbPath,
    required String dir,
    bool all = false,
  }) {
    final Future<MdExportResult> run = _serial.then(
      (MdExportResult _) => Isolate.run<MdExportResult>(() {
        final Database worker = sqlite3.open(dbPath);
        try {
          final MdMirror mirror = MdMirror(worker);
          return all
              ? mirror.exportAll(dir: dir)
              : mirror.exportPending(dir: dir);
        } finally {
          worker.close();
        }
      }),
    );
    // 队列自身吞错：一次失败不该卡住后续任务（[run] 本身仍会把错误抛给调用方）。
    _serial = run.catchError((Object _) => const MdExportResult());
    return run;
  }

  /// 标题 → 文件名：去 Windows 非法字符与控制符，压空白，去结尾点/空格，
  /// 上限 60 字（给 id8 后缀与路径留余量）；空标题落「未命名」。
  static String _slug(String title) {
    String s = title.trim();
    if (s.isEmpty) return '未命名';
    s = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'[. ]+$'), '');
    if (s.isEmpty) return '未命名';
    if (s.length > 60) {
      int end = 60;
      // 别把代理对切一半：截在 emoji 中间会写出半个字符（文件名里显示成 �）。
      final int last = s.codeUnitAt(end - 1);
      if (last >= 0xD800 && last <= 0xDBFF) end -= 1;
      s = s.substring(0, end).trim();
    }
    return s;
  }

  static String _shortId(String noteId) =>
      noteId.length >= 8 ? noteId.substring(0, 8) : noteId;

  /// `notes.tags`（JSON 数组）→ 字符串列表；脏数据当作没有标签。
  static List<String> _tagsOf(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const <String>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is List) {
        return <String>[
          for (final Object? t in decoded)
            if (t is String && t.trim().isNotEmpty) t.trim(),
        ];
      }
    } on Object {
      // 脏数据：宁可不写 tags，也别让整篇导出失败。
    }
    return const <String>[];
  }

  /// 图片 / 附件 → 可用的链接目标（[MediaLinkResolver] 的实现）。
  ///
  /// - 网络地址（`http(s)` / `data:`）原样保留；
  /// - 本机文件复制进 `<导出目录>/attachments/`，链接改写为相对路径
  ///   （应用内的媒体名是时间戳，天然唯一；已存在就跳过，重复导出幂等）；
  /// - 源文件不在 / 复制失败 ⇒ 保留原地址：至少在本机还能打开，且**不能**因为
  ///   一张坏图把整篇正文的导出搞失败。
  String _mediaLink(String dir, String url) {
    final String raw = url.trim();
    if (raw.isEmpty) return raw;
    if (raw.startsWith('http://') ||
        raw.startsWith('https://') ||
        raw.startsWith('data:')) {
      return raw;
    }
    final File src = File(raw);
    if (!src.existsSync()) return raw;
    final String name = p.basename(raw);
    try {
      final Directory attachments = Directory(p.join(dir, 'attachments'));
      final File dest = File(p.join(attachments.path, name));
      if (!dest.existsSync()) {
        attachments.createSync(recursive: true);
        src.copySync(dest.path);
      }
      // 正斜杠：Markdown 链接不是文件系统路径（Windows 上 Obsidian 也认）。
      return 'attachments/$name';
    } on Object {
      return raw;
    }
  }
}
