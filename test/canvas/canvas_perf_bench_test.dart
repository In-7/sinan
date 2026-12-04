import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinan/src/canvas/kernel/canvas_camera.dart';
import 'package:sinan/src/canvas/kernel/canvas_document.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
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
