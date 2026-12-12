import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/canvas_view_bar.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 右下角「更多」菜单弹出位置（2026-12-10）：必须落在按钮**上方**，
/// 不能像 PopupMenuButton(position: over) 那样顶边对齐按钮顶边盖住按钮。
void main() {
  testWidgets('点「更多」：菜单整体在按钮上方，不盖按钮', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final CanvasController c = CanvasController();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: CanvasViewBar(
              controller: c,
              onExport: () {},
              onExportBundle: () {},
              onImport: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder button = find.byTooltip('更多');
    expect(button, findsOneWidget);
    final Rect buttonRect = tester.getRect(button);

    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('导出 PNG'), findsOneWidget);
    // 菜单矩形：从 PopupMenuItem 往上找它的 material 祖先容器。
    final RenderBox menuBox = tester.renderObject<RenderBox>(
      find.ancestor(
        of: find.text('导出 PNG'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    final Rect itemRect = menuBox.localToGlobal(Offset.zero) & menuBox.size;
    expect(
      itemRect.bottom,
      lessThanOrEqualTo(buttonRect.top + 1),
      reason: '菜单必须整体在按钮上方，不能盖住按钮',
    );
    // 最后一项（导入）也不能贴屏幕底部——否则就是移动端 bottom sheet 感。
    final RenderBox lastItemBox = tester.renderObject<RenderBox>(
      find.ancestor(
        of: find.text('导入画布文件（替换当前）'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    final Rect lastRect = lastItemBox.localToGlobal(Offset.zero) & lastItemBox.size;
    expect(
      tester.view.physicalSize.height / tester.view.devicePixelRatio - lastRect.bottom,
      greaterThan(20),
      reason: '菜单整体应浮在按钮上方，不贴屏幕底部',
    );
    // 也不能上抬过头——菜单底边应紧贴按钮顶边（常规悬浮菜单，间距 < 15px）。
    expect(
      buttonRect.top - lastRect.bottom,
      lessThan(15),
      reason: '菜单应挨着按钮上方，不能留大缝',
    );
    c.dispose();
  });
}
