import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:sinan/src/canvas/canvas_view_bar.dart';
import 'package:sinan/src/canvas/kernel/canvas_controller.dart';
import 'package:sinan/src/theme/app_theme.dart';

/// 右下角「更多」菜单（AppPopover above）：面板在按钮**上方紧贴**、
/// 不贴屏幕底、不盖按钮。用项目现成 AppPopover 而非手算菜单高度。
void main() {
  testWidgets('点「更多」：面板在按钮上方紧贴，不盖按钮不贴屏幕底', (tester) async {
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
    // 面板根 = 三项菜单所在的 Column，取它的 rect。
    final Finder panel = find.ancestor(
      of: find.text('导出 PNG'),
      matching: find.byType(Column),
    );
    final Rect panelRect = tester.getRect(panel.last);

    // ① 不盖按钮：面板底边在按钮顶边之上（留 Tokens.spaceXs 间距）。
    expect(
      panelRect.bottom,
      lessThanOrEqualTo(buttonRect.top + 1),
      reason: '面板必须整体在按钮上方',
    );
    // ② 不贴屏幕底：面板整体浮着。
    expect(
      800 - panelRect.bottom,
      greaterThan(20),
      reason: '面板不该贴屏幕底部（bottom sheet 感）',
    );
    // ③ 紧贴：面板底边距按钮顶边 < 15px（不能上抬过头）。
    expect(
      buttonRect.top - panelRect.bottom,
      lessThan(15),
      reason: '面板应挨着按钮上方',
    );

    // 选完即关（AppPopover 契约）。
    await tester.tap(find.text('导出 PNG'));
    await tester.pumpAndSettle();
    expect(find.text('导出 PNG'), findsNothing, reason: '选完菜单应收起');

    c.dispose();
  });
}
