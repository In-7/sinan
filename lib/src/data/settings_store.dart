import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

/// 应用设置的持久化（settings 表的 key-value 读写）。
///
/// 与 [NoteStore] 同层：只在 SQLite 之上做薄封装，不碰业务语义
/// （含义与默认值归 models/settings.dart 的 [AppSettings]）。
/// 读写都是本地同步的——SQLite 文件在用户数据目录，无网络/异步开销，
/// 因此 Riverpod 的 Notifier 可以**同步**读取初值，无需 AsyncNotifier。
class SettingsStore {
  SettingsStore(this.db);

  final Database db;

  /// 读取设置值；未设置过返回 null（调用方回落到默认值）。
  String? get(String key) {
    final ResultSet rows = db.select(
      'SELECT value FROM settings WHERE key = ?;',
      <Object?>[key],
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  /// 写入设置值（不存在则插入，已存在则覆盖）。
  void set(String key, String value) {
    db.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      <Object?>[key, value],
    );
  }

  /// 读一个字符串列表（值是 JSON 数组）。
  ///
  /// 缺键 / 脏值 / 非数组 ⇒ **空列表**：设置读挂了绝不该把调用方的界面带崩，
  /// 顶多少几个自定义分组（用户重建即可）。
  List<String> getStringList(String key) {
    final String? raw = get(key);
    if (raw == null || raw.trim().isEmpty) return const <String>[];
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>[];
      return <String>[
        for (final Object? v in decoded)
          if (v is String && v.trim().isNotEmpty) v.trim(),
      ];
    } on FormatException {
      return const <String>[];
    }
  }

  /// 写一个字符串列表（JSON 数组）。空列表也写（落一个空数组）。
  void setStringList(String key, List<String> values) {
    set(key, jsonEncode(values));
  }
}
