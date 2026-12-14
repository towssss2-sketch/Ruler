import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ruler_client/main.dart' as client;
import 'online_evidence.dart';
import 'online_widget_test.dart' show tap;
import 'preview_attempt_widget_test.dart' show historyTap;

void main() {
  setUpAll(prepareOnlineFont);
  testWidgets('应用入口手工建案和示例提取，不自动归档；重建应用不保留虚构数据', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    client.main();
    await tester.pumpAndSettle();
    await tap(tester, '开始虚构体验');
    await tap(tester, '新建案件');
    await tester.enterText(find.byType(TextFormField).first, '(2026)虚构民初90号');
    await tap(tester, '创建体验案件');
    expect(find.text('体验案件详情'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('材料待定区'));
    await tester.pumpAndSettle();
    await tap(tester, '添加虚构文件示例');
    await tap(tester, '查看正文示例');
    await tap(tester, '关闭');
    await tap(tester, '提取记录');
    await historyTap(tester, '查看案号匹配');
    expect(find.text('虚构测试法院'), findsOneWidget);
    expect(find.textContaining('找到 1 个候选案件'), findsOneWidget);
    await tap(tester, '刷新匹配');
    await tap(tester, '返回记录');
    await tap(tester, '关闭');
    expect(find.text('查看正文示例'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    client.main();
    await tester.pumpAndSettle();
    await tap(tester, '开始虚构体验');
    expect(find.textContaining('还没有体验案件'), findsOneWidget);
    await tester.tap(find.byTooltip('材料待定区'));
    await tester.pumpAndSettle();
    expect(find.text('查看正文示例'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
