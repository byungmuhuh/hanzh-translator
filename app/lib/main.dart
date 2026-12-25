import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/settings.dart';
import 'engines/local_llama.dart';
import 'ui/home.dart';

// ignore: unused_element
AppLifecycleListener? _exitListener;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final local = LocalLlama();
  await local.init();
  final state = AppState(prefs, local: local);
  // 연결해 둔 단어장 파일이 바뀌었으면 다시 읽는다.
  await state.reloadGlossaryFile();
  // 앱을 닫을 때 내장 번역 엔진도 끈다.
  _exitListener = AppLifecycleListener(
    onExitRequested: () async {
      await state.stopEngines();
      return AppExitResponse.exit;
    },
    onDetach: () => state.stopEngines(),
    onResume: () => state.reloadGlossaryFile(),
  );
  runApp(HanzhApp(state: state));
  unawaited(state.preload()); // 통역 모델을 미리 올린다
}

class HanzhApp extends StatelessWidget {
  const HanzhApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: MaterialApp(
        title: '한중 통번역',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF1E5AA8), useMaterial3: true),
        darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF1E5AA8), brightness: Brightness.dark, useMaterial3: true),
        home: const HomeScreen(),
      ),
    );
  }
}
