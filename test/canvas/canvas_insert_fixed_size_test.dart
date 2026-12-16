import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/canvas/canvas_insert_panel.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_insert_defaults.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/kernel/canvas_mindmap.dart';

/// 固定世界尺寸闸门（2026-12-03 用户定）。
///
/// 钉死一条不变量：**任何缩放级别下新建对象，世界 rect 尺寸恒等于常量**。
/// 屏幕上看到多大 = 世界尺寸 × zoom，这是标杆画布的通例；此前项目把屏幕
/// 尺寸 ÷ scale 落盘，同类组件在不同缩放下世界尺寸差几倍，无法对齐/复用模板。
/// 本测试若把任一 `/scale` 改回去必须变红。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const List<double> scales = <double>[0.5, 1, 2, 4];

  for (final double scale in scales) {
    test('导图：zoom=$scale 时世界尺寸恒为固定常量', () {
      final CanvasController c = CanvasController();
      c.setViewport(const Size(800, 600));
      c.camera.setScaleAt(Offset.zero, scale);

      final MindMapItem item =
          c.insertBlock(CanvasInsertKind.mindMap) as MindMapItem;
      expect(item.rect.width, CanvasInsertDefaults.mindMap.width);
      expect(item.rect.height, CanvasInsertDefaults.mindMap.height);
      c.dispose();
    });
  }

  test('图片：zoom=0.5 与 zoom=4 落同一世界尺寸（2:1 比例不变）', () async {
    final File png = await _writePng(const ui.Size(4, 2)); // 2:1
    addTearDown(() {
      if (png.existsSync()) png.deleteSync();
    });

    final List<double> widths = <double>[];
    for (final double scale in <double>[0.5, 4]) {
      final CanvasController c = CanvasController();
      c.setViewport(const Size(800, 600));
      c.camera.setScaleAt(Offset.zero, scale);
      final ImageItem item = await insertImageFromPath(c, png.path);
      widths.add(item.rect.width);
      expect(item.rect.width / item.rect.height, closeTo(2, 0.02));
      c.dispose();
    }
    expect(widths[0], widths[1], reason: '图片长边固定，与缩放无关');
    expect(widths.first, CanvasInsertDefaults.imageLongEdge);
  });

  test('屏幕家具口径不混：命中容差仍是屏幕恒定（÷scale 的世界量）', () {
    final CanvasController c = CanvasController();
    c.setViewport(const Size(800, 600));
    c.camera.setScaleAt(Offset.zero, 2);
    expect(
      c.camera.toWorld(6),
      closeTo(3, 1e-9),
      reason: '命中容差 6 屏幕像素在 2× 下是世界 3',
    );
    c.dispose();
  });
}

Future<File> _writePng(ui.Size size) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFF0000));
  final ui.Image image = await recorder.endRecording().toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final ByteData? bytes =
      await image.toByteData(format: ui.ImageByteFormat.png);
  final File file = File(
    '${Directory.systemTemp.path}/insert_fixed_${size.width.toInt()}_${size.height.toInt()}.png',
  );
  await file.writeAsBytes(bytes!.buffer.asUint8List());
  image.dispose();
  return file;
}
