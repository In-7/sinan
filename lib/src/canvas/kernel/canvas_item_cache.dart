import 'dart:ui' as ui;

/// ItemPainter 的**静态层 Picture 缓存**（2026-12-09 性能层）。
///
/// 问题：ItemPainter 是单个 CustomPainter，拖动 1 张卡 ⇒ 所有 item 重绘。
/// 基准实测（1000 项）：全量 4.4ms，静态 Picture + 1 活动项 1.4ms（3.3×）。
///
/// 做法：把"当前不在操作中的 item"录成一张 ui.Picture 复用；选中/拖拽中的
/// item（[activeIds]）每帧单独画——它们就地改 rect，不能进缓存。
///
/// ## 失效键为什么不用 repaintStamp
/// `repaintStamp` 每次 notifyListeners 都 +1，拖动时每帧 +1 ⇒ 缓存每帧失效，
/// 等于没缓存。这里用**精确指纹**：文档的的命令式版本号（增删/属性改）
/// + 静态项自身的 id/rect/angle/可视字段 + 主题色 + LOD 判据。
/// 拖动期间只有活动项 rect 变，而活动项已从静态集排除 ⇒ 指纹不变 ⇒ 命中。
///
/// 生命周期：挂在 CanvasController 上（跨 painter 实例存活），dispose 时释放。
class CanvasItemLayerCache {
  ui.Picture? _picture;
  String _key = '';

  /// 当前缓存的静态层 Picture（测试观测缓存命中用；生产代码别依赖身份）。
  ui.Picture? get debugPicture => _picture;

  /// 取静态层 Picture：key 相同直接复用，否则调用 [build] 重录。
  ui.Picture staticPicture(String key, ui.Picture Function() build) {
    final ui.Picture? cached = _picture;
    if (cached != null && key == _key) return cached;
    // ⚠️ 必须先清空字段再 dispose：build() 期间若有人意外碰到缓存，
    // 不会再对同一张已 dispose 的 Picture 二次 dispose（实测崩溃点）。
    _picture = null;
    _key = '';
    cached?.dispose();
    final ui.Picture next = build();
    _picture = next;
    _key = key;
    return next;
  }

  /// 主题 / 文档整体失效时主动丢弃（正常路径靠 key 自动失配）。
  void invalidate() {
    _picture?.dispose();
    _picture = null;
    _key = '';
  }

  void dispose() => invalidate();
}
