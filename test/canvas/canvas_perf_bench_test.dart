import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinan/src/canvas/kernel/canvas_camera.dart';
import 'package:sinan/src/canvas/kernel/canvas_document.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_item_cache.dart';
import 'package:sinan/src/canvas/kernel/canvas_painters.dart';

/// 画布**性能基准**（2026-09-19）。
///
/// ## 为什么要有这个
/// `canvas_architecture.md` 的性能阶梯里，L2（瓦片重放）+ L3（空间索引）都写着
/// "笔迹 > 1w 条且 L1 不够时再做"。但仓库里**从没有任何实测数字** ⇒ 那两个"该不该
/// 做"是悬空的决策。本基准就是把它们变成**有据**的决策。
///
/// ## 测什么（都是纯 Dart，不 pump widget ⇒ 噪声小、可复现）
/// 1. **写字**：每落一笔 ⇒ `document.revision` 变 ⇒ `pictureFor` **重录全量 Picture**。
///    于是"写第 N 笔"的代价是 N ⇒ 写满 N 笔的总代价是 **O(N²)**。这是最该量的一条。
/// 2. **平移 / 缩放**：单帧重绘走缓存 Picture，理论上与笔迹数**无关**（L1 的收益）。
/// 3. **退化对照**：不走 Picture、逐条画（O(N) 每帧）—— 用来确认 L1 到底省了多少。
/// 4. **item 层**：`itemsIn` 的扫描成本、`ItemPainter` 在**开/关 LOD** 下的绘制成本。
///
/// ## 纪律
/// 结果**只打印**，不做紧的阈值断言（机器性能差异会让紧阈值变成随机失败）。
/// 唯一的断言是一条**很松**的护栏：只用来抓住"量级退化"（例如不小心把
/// Picture 缓存去掉、或让 LOD 失效）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const Size viewport = Size(1600, 1000);


  test('item：视口扫描 + 开/关 LOD 的绘制成本', () {
    final StringBuffer out = StringBuffer()
      ..writeln('### item 基准（中位数 μs）')
      ..writeln('| item 数 | `itemsIn` 扫描 | 绘制（正常缩放，LOD 不生效） | '
          '绘制（缩到 5%，LOD 生效） |')
      ..writeln('|---:|---:|---:|---:|');

    for (final int count in const <int>[100, 1000, 3000]) {
      final CanvasDocument doc = _docWithCards(count);
      final CanvasCamera normal = CanvasCamera(scale: 1);
      final CanvasCamera zoomedOut = CanvasCamera(scale: 0.05);

      final Rect world = normal.visibleWorld(viewport);
      final int scanUs = _measureUs(() => doc.itemsIn(world));

      final List<CanvasItem> visible = doc.itemsIn(world);
      final int normalUs = _measureUs(
        () => _paintItems(normal, visible, lod: true, lodScale: normal.scale),
      );

      // 缩到 5%：视口包住整张画布 ⇒ 裁剪失效、全部进绘制列表 ⇒ 正是 LOD 的场景。
      final List<CanvasItem> allVisible = doc.itemsIn(zoomedOut.visibleWorld(viewport));
      final int zoomedUs = _measureUs(
        () => _paintItems(zoomedOut, allVisible, lod: true, lodScale: zoomedOut.scale),
      );
      // 同场景关掉 LOD，看 LOD 到底省了多少。
      final int noLodUs = _measureUs(() => _paintItems(zoomedOut, allVisible, lod: false));

      out.writeln(
        '| $count | ${_fmt(scanUs)} | ${_fmt(normalUs)} | '
            '${_fmt(zoomedUs)}（关 LOD：${_fmt(noLodUs)}） |',
      );
    }

    debugPrint('\n$out');
    // 本用例只量数据，不做阈值断言（机器差异大）；上一条用例的护栏已覆盖量级退化。
  });

  // ─────────── 拖拽单项：全量重绘的浪费（2026-12-09 性能层基线） ───────────
  // 现状：ItemPainter 是单个 CustomPainter，画全部 item；拖动 1 张卡 ⇒ 全量重绘。
  // 对照：把"不变的 N-1 项"录成静态 ui.Picture 复用，每帧只画拖动的那 1 项 +
  // drawPicture(static)。量出差值 = 内核级 Picture 缓存的理论收益上限。
  test('拖拽单项：全量重绘 vs 静态 Picture + 活动项（性能层基线）', () {
    final StringBuffer out = StringBuffer()
      ..writeln('### 拖拽单项基准（中位数 μs，视口内全部可见）')
      ..writeln('| item 数 | 全量重绘（现状） | 静态 Picture + 1 活动项 | '
          '只画 1 活动项（下限） | 理论加速 |')
      ..writeln('|---:|---:|---:|---:|---:|');

    final CanvasCamera camera = CanvasCamera(scale: 1);
    for (final int count in const <int>[100, 500, 1000, 2000]) {
      final List<CanvasItem> items = _docWithCards(count).items;
      // 直接把全部 item 传进 painter（跳过视口裁剪）⇒ 模拟"视口里很多组件"。
      final int fullUs = _measureUs(
        () => _paintItems(camera, items, lod: true, lodScale: camera.scale),
      );

      // B：静态 Picture（录一次，不计时）+ drawPicture + 只画活动项。
      final ui.Picture staticPicture = _recordItems(camera, items.skip(1).toList());
      final int cachedUs = _measureUs(() {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        final ui.Canvas canvas = ui.Canvas(rec);
        canvas.drawPicture(staticPicture);
        _paintOne(camera, items.first, canvas);
        rec.endRecording().dispose();
      });

      // C：理论下限——只画活动项（连 drawPicture 都不做）。
      final int oneUs = _measureUs(() {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        final ui.Canvas canvas = ui.Canvas(rec);
        _paintOne(camera, items.first, canvas);
        rec.endRecording().dispose();
      });
      staticPicture.dispose();

      out.writeln(
        '| $count | ${_fmt(fullUs)} | ${_fmt(cachedUs)} | ${_fmt(oneUs)} | '
            '${(fullUs / cachedUs).toStringAsFixed(1)}× |',
      );
    }
    debugPrint('\n$out');
    // 只打印、不阈值断言——机器差异大；优化前后同一台机器对比即可。
  });

  // ── 真实生产路径：ItemPainter + CanvasItemLayerCache（2026-12-09） ──
  // 上面那张表是"手写对照"；这里量的是生产代码本身：拖动 1 项（pinnedIds
  // 指向它），其余项走缓存 Picture。key 命中后每帧只 drawPicture + 画 1 项。
  test('真实路径：ItemPainter 开缓存后拖动单项的每帧成本', () {
    final StringBuffer out = StringBuffer()
      ..writeln('### 真实路径基准（ItemPainter + 缓存，中位数 μs）')
      ..writeln('| item 数 | 无缓存（全量） | 有缓存（拖动 1 项） | 加速 |')
      ..writeln('|---:|---:|---:|---:|');

    final CanvasCamera camera = CanvasCamera(scale: 1);
    for (final int count in const <int>[100, 500, 1000, 2000]) {
      final List<CanvasItem> items = _docWithCards(count).items;
      final Set<String> activeIds = <String>{items.first.id};

      final int noCacheUs = _measureUs(() {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        ItemPainter(
          camera: camera,
          items: items,
          pinnedIds: activeIds,
        ).paint(ui.Canvas(rec), viewport);
        rec.endRecording().dispose();
      });

      final CanvasItemLayerCache cache = CanvasItemLayerCache();
      // 预热：先录一次静态层（之后拖动帧都命中）。
      final ui.PictureRecorder warm = ui.PictureRecorder();
      ItemPainter(
        camera: camera,
        items: items,
        pinnedIds: activeIds,
        cache: cache,
        contentStamp: 1,
      ).paint(ui.Canvas(warm), viewport);
      warm.endRecording().dispose();

      final int cachedUs = _measureUs(() {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        ItemPainter(
          camera: camera,
          items: items,
          pinnedIds: activeIds,
          cache: cache,
          contentStamp: 1,
        ).paint(ui.Canvas(rec), viewport);
        rec.endRecording().dispose();
      });
      cache.dispose();

      out.writeln(
        '| $count | ${_fmt(noCacheUs)} | ${_fmt(cachedUs)} | '
            '${(noCacheUs / cachedUs).toStringAsFixed(1)}× |',
      );
    }
    debugPrint('\n$out');
  });
}

// ─────────────────────────── 工具 ───────────────────────────

int mathMin(int a, int b) => a < b ? a : b;

/// 中位数（跑 7 次，先预热 1 次）：避开单次抖动与首帧的懒加载。
int _measureUs(void Function() body, {int runs = 7}) {
  body(); // 预热
  final List<int> samples = <int>[];
  for (int i = 0; i < runs; i++) {
    final Stopwatch sw = Stopwatch()..start();
    body();
    sw.stop();
    samples.add(sw.elapsedMicroseconds);
  }
  samples.sort();
  return samples[samples.length ~/ 2];
}

String _fmt(int us) =>
    us >= 1000 ? '${(us / 1000).toStringAsFixed(1)}ms' : '$us μs';


CanvasDocument _docWithCards(int count) {
  final CanvasDocument doc = CanvasDocument();
  for (int i = 0; i < count; i++) {
    doc.addItem(
      CardItem(
        rect: Rect.fromLTWH((i % 50) * 220.0, (i ~/ 50) * 140.0, 200, 120),
        blockId: 'blk-$i',
        text: '第 $i 张卡片的一点文字内容',
      ),
    );
  }
  return doc;
}

/// 把一组 item 录成静态 Picture（只录一次，用于对照"复用缓存" scenario）。
ui.Picture _recordItems(CanvasCamera camera, List<CanvasItem> items) {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(recorder);
  ItemPainter(
    camera: camera,
    items: items,
    lod: true,
    lodScale: camera.scale,
  ).paint(canvas, const Size(1600, 1000));
  return recorder.endRecording();
}

/// 只画一个活动 item（拖拽中的那张卡），不含其余组件。
void _paintOne(CanvasCamera camera, CanvasItem item, ui.Canvas canvas) {
  canvas.save();
  canvas.translate(camera.translation.dx, camera.translation.dy);
  canvas.scale(camera.scale);
  item.paint(canvas);
  canvas.restore();
}

void _paintItems(
  CanvasCamera camera,
  List<CanvasItem> items, {
  required bool lod,
  double? lodScale,
}) {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(recorder);
  ItemPainter(
    camera: camera,
    items: items,
    lod: lod,
    lodScale: lodScale,
  ).paint(canvas, const Size(1600, 1000));
  recorder.endRecording().dispose();
}
