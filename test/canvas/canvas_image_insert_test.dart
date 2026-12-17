import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/canvas/kernel/canvas_item.dart';
import 'package:sinan/src/canvas/canvas_insert_panel.dart';
import 'package:sinan/src/canvas/kernel/canvas_view.dart';

/// 「图片」动作三处统一（2026-12-13）：右键「新建」/ 拉线落空「连接新建」/
/// 插入面板 / 命令面板的「图片」都走 `controller.insertImageBlock()`
/// （宿主注入 `pickImagePaths` 时弹选择器落真图；取消则不建块；没有宿主时
/// 退回占位框）——此前只有插入面板弹选择器，其余入口插一个空占位框。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('有拾取器：insertImageBlock 落真图（保持像素宽高比、选中、可撤销）', () async {
    final CanvasController c = CanvasController();
    c.setViewport(const Size(800, 600));
    final File png = await _writePng(const Size(4, 2)); // 2:1
    addTearDown(() {
      if (png.existsSync()) png.deleteSync();
    });
    c.pickImagePaths = () async => <String>[png.path];

    await c.insertImageBlock();

    expect(c.document.items, hasLength(1));
    final CanvasItem item = c.document.items.single;
    expect(item, isA<ImageItem>());
    expect((item as ImageItem).loaded, isTrue, reason: '应先解码一次，首帧就是真图');
    expect(item.src, png.path);
    expect(item.rect.width / item.rect.height, closeTo(2, 0.02));
    expect(c.selectedItems.single, same(item));

    c.undo();
    expect(c.document.items, isEmpty);
    c.dispose();
  });

  test('有拾取器：worldPosition 落点生效（右键在该处落真图）', () async {
    final CanvasController c = CanvasController();
    final File png = await _writePng(const Size(2, 2));
    addTearDown(() {
      if (png.existsSync()) png.deleteSync();
    });
    c.pickImagePaths = () async => <String>[png.path];

    await c.insertImageBlock(worldPosition: const Offset(300, 200));
    expect(c.document.items.single.rect.center, const Offset(300, 200));
    c.dispose();
  });

  test('拾取器取消（空列表）⇒ 不建任何东西', () async {
    final CanvasController c = CanvasController();
    c.pickImagePaths = () async => <String>[];

    await c.insertImageBlock();
    expect(c.document.items, isEmpty);
    c.dispose();
  });

  test('没有宿主拾取器 ⇒ 退回占位框（旧行为，纯逻辑测试不炸）', () async {
    final CanvasController c = CanvasController();
    expect(c.pickImagePaths, isNull);
    await c.insertImageBlock();
    expect(c.document.items, hasLength(1));
    expect((c.document.items.single as ImageItem).src, '');
    c.dispose();
  });

  test('拉线落空选「图片」：拾取真图 + 自动连边 + 一次撤销全退', () async {
    final CanvasController c = CanvasController();
    final File png = await _writePng(const Size(2, 2));
    addTearDown(() {
      if (png.existsSync()) png.deleteSync();
    });
    final ShapeItem from = ShapeItem(
      id: 'shape-from',
      rect: const Rect.fromLTWH(0, 0, 100, 60),
      kind: CanvasShapeKind.rectangle,
      color: const Color(0xFF000000),
    );
    c.document.addItem(from);
    c.pickImagePaths = () async => <String>[png.path];

    final TestPointer p = TestPointer(33, ui.PointerDeviceKind.mouse);
    c.setTool(CanvasTool.connect);
    c.onPointerDown(p.down(const Offset(100, 30)));
    c.onPointerMove(p.move(const Offset(300, 30)));
    c.onPointerUp(p.up());
    expect(c.pendingConnectDrop, isNotNull);

    await c.completeConnectDrop(CanvasInsertKind.image);
    expect(c.pendingConnectDrop, isNull);
    expect(c.document.items, hasLength(2));
    final CanvasItem created = c.document.items.last;
    expect(created, isA<ImageItem>());
    expect((created as ImageItem).src, png.path);
    expect(created.rect.center, const Offset(300, 30));
    expect(c.document.edges, hasLength(1));
    expect(c.document.edges.single.toItemId, created.id);

    c.undo();
    expect(c.document.items, hasLength(1), reason: '一次撤销块与边一起退');
    expect(c.document.edges, isEmpty);
    c.dispose();
  });

  test('拉线落空选「图片」但取消拾取 ⇒ 不建块也不连边', () async {
    final CanvasController c = CanvasController();
    final ShapeItem from = ShapeItem(
      id: 'shape-from',
      rect: const Rect.fromLTWH(0, 0, 100, 60),
      kind: CanvasShapeKind.rectangle,
      color: const Color(0xFF000000),
    );
    c.document.addItem(from);
    c.pickImagePaths = () async => <String>[];

    final TestPointer p = TestPointer(33, ui.PointerDeviceKind.mouse);
    c.setTool(CanvasTool.connect);
    c.onPointerDown(p.down(const Offset(100, 30)));
    c.onPointerMove(p.move(const Offset(300, 30)));
    c.onPointerUp(p.up());
    await c.completeConnectDrop(CanvasInsertKind.image);

    expect(c.pendingConnectDrop, isNull);
    expect(c.document.items, hasLength(1));
    expect(c.document.edges, isEmpty);
    c.dispose();
  });

  testWidgets('右键「新建」→ 图片弹宿主拾取器（不是插空占位框）', (tester) async {
    final CanvasController c = CanvasController(newBlockId: () => 'uuid-test');
    int calls = 0;
    // 拾取器返回空（用户取消）：若菜单仍走旧的 insertBlock(image) 就会留下
    // 一个空占位框——这条就靠「没建任何东西 + 拾取器被调用」钉住接线。
    c.pickImagePaths = () async {
      calls++;
      return const <String>[];
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: CanvasView(
              controller: c,
              backgroundColor: const Color(0xFFFFFFFF),
              gridColor: const Color(0xFFEEEEEE),
              accentColor: const Color(0xFF3366FF),
              staleColor: const Color(0xFFFF8800),
              inkColor: const Color(0xFF1F1F1F),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final TestGesture gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.addPointer(location: const Offset(100, 100));
    await gesture.down(const Offset(100, 100));
    await tester.pumpAndSettle();

    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();

    expect(calls, 1, reason: '右键「图片」应弹宿主拾取器');
    expect(c.document.items, isEmpty, reason: '取消拾取不该留下空占位框');
    await gesture.up();
    c.dispose();
  });
  testWidgets('插入面板「图片」也走同一拾取器', (tester) async {
    final CanvasController c = CanvasController();
    int calls = 0;
    c.pickImagePaths = () async {
      calls++;
      return const <String>[];
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: CanvasInsertButton(controller: c),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('插入形状（按住拖拽定尺寸）/ 图片'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();

    expect(calls, 1, reason: '插入面板「图片」应走 controller.insertImageBlock 的拾取器');
    expect(c.document.items, isEmpty);
    c.dispose();
  });
}

/// 造一张纯色 PNG（尺寸即断言用的像素宽高比）。
Future<File> _writePng(Size size) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFF0000));
  final ui.Image image = await recorder.endRecording().toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final File file = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}'
    'sinan_img_${DateTime.now().microsecondsSinceEpoch}.png',
  );
  await file.writeAsBytes(data!.buffer.asUint8List());
  return file;
}
