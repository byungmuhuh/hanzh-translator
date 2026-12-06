import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/core/settings.dart';
import 'package:hanzh_translator/engines/local_llama.dart';
import 'package:hanzh_translator/main.dart';

import 'dart:io';

import 'package:hanzh_translator/records/record_model.dart';
import 'package:hanzh_translator/ui/document_view.dart';
import 'package:hanzh_translator/ui/home.dart';
import 'package:hanzh_translator/records/record_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 테스트 안에서는 실제 파일 입출력이 끝나지 않으므로 빈 저장소를 쓴다.
class _NoRecords extends RecordStore {
  @override
  Future<List<RecordSession>> list() async => [];
}

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(HanzhApp(state: AppState(prefs, records: _NoRecords())));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('폰: 실시간 통역 글자 입력', (tester) async {
    await _pump(tester, const Size(400, 860));
    expect(find.text('실시간 통역 시작'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '안녕하세요');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);
    expect(find.byTooltip('되번역으로 확인'), findsOneWidget);
  });

  testWidgets('텍스트 번역 결과를 번역된 언어로 읽기 버튼', (tester) async {
    await _pump(tester, const Size(400, 860));
    await tester.tap(find.text('번역'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '안녕하세요');
    await tester.tap(find.widgetWithText(FilledButton, '번역'));
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);
    expect(find.byTooltip('중국어로 읽어 주기'), findsOneWidget);
  });

  testWidgets('폰: 아래 탭 + 위아래 분할, 문장 통역 동작', (tester) async {
    await _pump(tester, const Size(400, 860));
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('문장 통역'));
    await tester.pumpAndSettle();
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
    await tester.tap(find.text('기록'));
    await tester.pumpAndSettle();
    expect(find.text('회의 녹음'), findsOneWidget);
    expect(find.text('수업 녹음'), findsOneWidget);
    await tester.tap(find.text('설정'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('한국어는 Whisper 로 다시 인식'), 300, scrollable: find.byType(Scrollable).last);
    expect(find.text('음성 인식 (SenseVoice · 한중영 + 언어 판별)'), findsOneWidget);
    expect(find.text('한국어는 Whisper 로 다시 인식'), findsOneWidget);
  });

  testWidgets('끌어다 놓은 한국어 Word 파일을 열고 번역 방향을 중국어로', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs, records: _NoRecords());
    final incoming = ValueNotifier<DroppedFile?>(null);
    final bytes = File('test/fixtures/sample.docx').readAsBytesSync();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          state: state,
          child: Scaffold(body: DocumentTranslateView(incoming: incoming)),
        ),
      ),
    );
    expect(find.text('파일을 여기로 끌어다 놓거나 눌러서 선택하세요'), findsOneWidget);
    incoming.value = DroppedFile('보고서.docx', () async => bytes);
    await tester.pumpAndSettle();
    expect(find.textContaining('파일: 보고서.docx'), findsOneWidget);
    expect(find.textContaining('중국어(으)로 바꿨습니다'), findsOneWidget);
    incoming.value = DroppedFile('memo.txt', () async => bytes);
    await tester.pumpAndSettle();
    expect(find.textContaining('지원하지 않는 형식입니다: memo.txt'), findsOneWidget);
  });

  test('통역 · 번역 모델을 따로 저장', () async {
    SharedPreferences.setMockInitialValues({'mtModel': 'hy-mt3-1.8b'});
    final prefs = await SharedPreferences.getInstance();
    final a = AppState(prefs, records: _NoRecords());
    expect(a.docLocal.model.id, 'hy-mt3-1.8b'); // 처음엔 통역과 같은 모델
    await a.update(mtModelDoc: GgufModel.hyMt3Large);
    expect(a.local.model.id, 'hy-mt3-1.8b');
    expect(a.docLocal.model.id, 'hy-mt3-7b');
    final b = AppState(prefs, records: _NoRecords());
    expect(b.local.model.id, 'hy-mt3-1.8b');
    expect(b.docLocal.model.id, 'hy-mt3-7b');
  });
}
