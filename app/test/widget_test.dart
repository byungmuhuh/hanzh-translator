import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/core/settings.dart';
import 'package:hanzh_translator/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(HanzhApp(state: AppState(prefs)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('폰: 아래 탭 + 위아래 분할, 문장 통역 동작', (tester) async {
    await _pump(tester, const Size(400, 860));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(RotatedBox), findsWidgets);

    await tester.enterText(find.byType(TextField).last, '안녕하세요');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);
  });

  testWidgets('Windows·태블릿: 옆 메뉴 + 좌우 분할', (tester) async {
    await _pump(tester, const Size(1280, 800));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(VerticalDivider), findsWidgets);
  });
}
