import 'package:material_ui/material_ui.dart';

import '../core/settings.dart';
import 'glossary_screen.dart';
import 'interpret_screen.dart';
import 'records_screen.dart';
import 'settings_screen.dart';
import 'translate_screen.dart';

/// 화면 어디서나 AppState 를 꺼내 쓰게 한다.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

/// 가로가 세로보다 넓으면(태블릿·Windows) 좌우 분할, 아니면(폰) 위아래 분할.
bool isWideLayout(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return s.width >= 720 && s.width > s.height;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  static const _pages = <(IconData, String, Widget)>[
    (Icons.record_voice_over, '통역', InterpretScreen()),
    (Icons.translate, '번역', TranslateScreen()),
    (Icons.description, '기록', RecordsScreen()),
    (Icons.menu_book, '단어장', GlossaryScreen()),
    (Icons.settings, '설정', SettingsScreen()),
  ];

  @override
  Widget build(BuildContext context) {
    final body = IndexedStack(index: _index, children: [for (final p in _pages) p.$3]);
    if (isWideLayout(context)) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              labelType: NavigationRailLabelType.all,
              destinations: [for (final p in _pages) NavigationRailDestination(icon: Icon(p.$1), label: Text(p.$2))],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Scaffold(
      body: SafeArea(child: body),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [for (final p in _pages) NavigationDestination(icon: Icon(p.$1), label: p.$2)],
      ),
    );
  }
}
