import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_camera.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_item_cache.dart';
import 'package:sinan/src/canvas/kernel/canvas_painters.dart';

/// 静态层 Picture 缓存（2026-12-09）：拖拽单项时其余 item 不重绘。
///
/// ⚠️ 不做像素栅格化对比：`picture.toImage` 在 flutter test 里做两次会挂死
/// （见项目约定）：本闸门用**缓存身份 + 指纹**结构断言，同样能证明
/// "静态层复用、活动项排除、命令式改动失效、无缓存路径不复用"四条契约。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final CanvasCamera camera = CanvasCamera(scale: 1);
  // 每次测试重建（rect 就地改会污染共享列表）。
  List<CanvasItem> makeItems() => <CanvasItem>[
    for (int i = 0; i < 40; i++)
      CardItem(
        id: 'card-$i',
        rect: ui.Rect.fromLTWH(
          20.0 + (i % 8) * 180,
          20.0 + (i ~/ 8) * 130,
          160,
          110,
        ),
        blockId: 'blk-$i',
        text: '第 $i 张卡片：测试静态层缓存的指纹稳定性。',
      ),
  ];

  ui.Picture render(
    List<CanvasItem> items, {
    required CanvasItemLayerCache? cache,
    required Set<String> activeIds,
    int contentStamp = 1,
  }) {
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    ItemPainter(
      camera: camera,
      items: items,
      cache: cache,
      contentStamp: contentStamp,
      pinnedIds: activeIds,
    ).paint(canvas, const Size(1600, 1000));
    return rec.endRecording();
  }

  test('静态项 rect 不变时缓存命中（拖动活动项不重录）', () {
    final List<CanvasItem> items = makeItems();
    final CanvasItemLayerCache cache = CanvasItemLayerCache();

    render(
      items,
      cache: cache,
      activeIds: const <String>{'card-0'},
      contentStamp: 7,
    );
    final ui.Picture? staticBefore = cache.debugPicture;
    // 拖动 card-0（活动项就地改 rect）——静态集不变 ⇒ 复用同一张 Picture。
    items.first.rect = items.first.rect.shift(const ui.Offset(10, 5));
    render(
      items,
      cache: cache,
      activeIds: const <String>{'card-0'},
      contentStamp: 7,
    );
    expect(
      identical(cache.debugPicture, staticBefore),
      isTrue,
      reason: '活动项 rect 变化不该让静态层缓存失效',
    );

    // 文档命令式改动（contentStamp++）⇒ 失效重录。
    render(
      items,
      cache: cache,
      activeIds: const <String>{'card-0'},
      contentStamp: 8,
    );
    expect(identical(cache.debugPicture, staticBefore), isFalse, reason: '文档版本号变化必须重录');

    final ui.Picture? staticAfterStamp = cache.debugPicture;
    // 静态项 rect 变化（非活动）⇒ 失效重录。
    items[1].rect = items[1].rect.shift(const ui.Offset(3, 4));
    render(
      items,
      cache: cache,
      activeIds: const <String>{'card-0'},
      contentStamp: 8,
    );
    expect(identical(cache.debugPicture, staticAfterStamp), isFalse, reason: '静态项几何变化必须重录');

    cache.dispose();
  });

  test('无缓存路径（导出/栅格化）不复用 Picture', () {
    final List<CanvasItem> items = makeItems();
    final ui.Picture a = render(items, cache: null, activeIds: const <String>{});
    final ui.Picture b = render(items, cache: null, activeIds: const <String>{});
    expect(identical(a, b), isFalse, reason: '无缓存路径每次独立录制');
    a.dispose();
    b.dispose();
  });

  test('录制回调里 invalidate 不二次 dispose 旧图（实机崩溃回归）', () {
    final CanvasItemLayerCache cache = CanvasItemLayerCache();
    cache.staticPicture('k1', () {
      final ui.PictureRecorder r = ui.PictureRecorder();
      ui.Canvas(r); // 空录制
      return r.endRecording();
    });

    // 第二次 key 失配：staticPicture 内部 dispose 旧图；若 build 里有人
    // 误调 invalidate（真实崩溃路径），不能对同一张图二次 dispose。
    bool threw = false;
    try {
      cache.staticPicture('k2', () {
        cache.invalidate(); // 模拟 ItemPainter 曾经的写法
        final ui.PictureRecorder r = ui.PictureRecorder();
        ui.Canvas(r);
        return r.endRecording();
      });
    } on Object catch (_) {
      threw = true;
    }
    expect(threw, isFalse, reason: '不能二次 dispose 同一张 ui.Picture');
    // first 已在第二次 staticPicture 换 key 时被内部 dispose ⇒ 这里不能再 dispose。
    cache.dispose();
  });

  test('图片 loaded 变化使缓存失效（不靠 revision）', () {
    // 用子类覆写 loaded（ImageItem.loaded 只读、由内部解码结果决定）。
    final _FakeLoadedImage a = _FakeLoadedImage(false);
    final _FakeLoadedImage b = _FakeLoadedImage(true);
    final List<CanvasItem> unloaded = <CanvasItem>[a];
    final List<CanvasItem> loaded = <CanvasItem>[b];

    final CanvasItemLayerCache cache = CanvasItemLayerCache();
    render(unloaded, cache: cache, activeIds: const <String>{});
    final ui.Picture? before = cache.debugPicture;
    render(loaded, cache: cache, activeIds: const <String>{});
    expect(
      identical(cache.debugPicture, before),
      isFalse,
      reason: '图片解码完成（loaded 翻转）必须让缓存失效重录',
    );
    cache.dispose();
  });
}

/// 仅供测试：覆写 loaded 的可控图片项（Id/几何相同，只差加载状态）。
class _FakeLoadedImage extends ImageItem {
  _FakeLoadedImage(this.fakeLoaded)
    : super(id: 'img', rect: const ui.Rect.fromLTWH(0, 0, 100, 80), src: '');

  final bool fakeLoaded;
  @override
  bool get loaded => fakeLoaded;
}
