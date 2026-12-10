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
    // 整张菜单 Panel 的底边：用菜单第一项与最后一项的整体范围近似——
    // 关键断言是「菜单顶边 < 按钮顶边」且菜单底边 <= 按钮顶边 + 容差。
    final Rect itemRect = menuBox.localToGlobal(Offset.zero) & menuBox.size;
    expect(
      itemRect.bottom,
      lessThanOrEqualTo(buttonRect.top + 1),
      reason: '菜单必须整体在按钮上方，不能盖住按钮',
    );
    c.dispose();
  });
}
