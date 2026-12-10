import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/kernel/canvas_camera.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';

/// 「适应内容」对标 tldraw/Miro 修正（2026-12-10）：
/// ① 只缩不放 ② inset = min(128, 视口宽×0.28) ③ 排除分组框。
void main() {
  const Size viewport = Size(1000, 700);

  CanvasController controllerWith(List<CanvasItem> items, {double scale = 1}) {
    final CanvasController c = CanvasController(
      camera: CanvasCamera(scale: scale),
    );
    c.setViewport(viewport);
    for (final CanvasItem item in items) {
      c.document.addItem(item);
    }
    return c;
  }

  test('小内容不放大：fit 后 scale 不超过当前比例（对标 tldraw targetZoom:1）', () {
    final CanvasController c = controllerWith(<CanvasItem>[
      CardItem(
        rect: const Rect.fromLTWH(0, 0, 40, 30),
        blockId: 'tiny',
      ),
    ]);
    c.fitToContent();
    expect(c.camera.scale, 1.0, reason: '小卡片不该被放大到 400%');
    c.dispose();
  });

  test('大内容仍缩小：超出视口时 scale < 1', () {
    final CanvasController c = controllerWith(<CanvasItem>[
      CardItem(
        rect: const Rect.fromLTWH(0, 0, 5000, 4000),
        blockId: 'huge',
      ),
    ]);
    c.fitToContent();
    expect(c.camera.scale, lessThan(1), reason: '大画布必须缩小才装得下');
    c.dispose();
  });

  test('分组框不主导取景：空的大 group 不把卡片缩成蚂蚁', () {
    // 两张小卡 + 一个远大于卡片的大分组框。
    final List<CanvasItem> withGroup = <CanvasItem>[
      CardItem(rect: const Rect.fromLTWH(0, 0, 100, 80), blockId: 'a'),
      CardItem(rect: const Rect.fromLTWH(200, 0, 100, 80), blockId: 'b'),
      CanvasGroupItem(rect: const Rect.fromLTWH(0, 0, 10000, 8000)),
    ];
    final CanvasController c = controllerWith(withGroup);
    c.fitToContent();
    // 排除 group 后内容宽 ≈ 300，inset=128 ⇒ 可用宽 744 ⇒ fitScale ≈ 2.48，
    // 但「只缩不放」钳到 1.0；若 group 参与则会被缩到 ~0.07。
    expect(c.camera.scale, 1.0, reason: '大 group 不能把内容缩成蚂蚁');
    c.dispose();
  });

  test('inset 用 tldraw 口径：内容略大于可用区时按 min(128, 宽×0.28) 留白', () {
    // 视口 1000 宽 ⇒ inset = min(128, 280) = 128；可用宽 = 744。
    // 内容宽 1500 ⇒ fitScale = 744/1500 ≈ 0.496（高不主导）。
    final CanvasController c = controllerWith(<CanvasItem>[
      CardItem(rect: const Rect.fromLTWH(0, 0, 1500, 100), blockId: 'wide'),
    ]);
    c.fitToContent();
    expect(c.camera.scale, closeTo(744 / 1500, 1e-6));
    c.dispose();
  });

  test('空画布 fit 不动相机', () {
    final CanvasController c = controllerWith(<CanvasItem>[]);
    final Offset before = c.camera.translation;
    final double scaleBefore = c.camera.scale;
    c.fitToContent();
    expect(c.camera.translation, before);
    expect(c.camera.scale, scaleBefore);
    c.dispose();
  });
}
