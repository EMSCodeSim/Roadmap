import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:firepath/pages/home/visual_home_page.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/state/department_inbox_controller.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('home stays focused on daily priorities', (tester) async {
    final app = AppState();
    await tester.runAsync(app.bootstrap);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppModeController>(
            create: (_) => AppModeController(),
          ),
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<DepartmentInboxController>(
            create: (_) => DepartmentInboxController(),
          ),
        ],
        child: const MaterialApp(home: VisualHomePage()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Shift calendar'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Career goal'), 150);
    expect(find.text('Career goal'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Next best step'), 150);
    expect(find.text('Next best step'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Needs attention'), 150);
    expect(find.text('Needs attention'), findsOneWidget);
    await tester.tap(find.text('Needs attention'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.scrollUntilVisible(find.text('Credentials'), 200);
    expect(find.text('Credentials'), findsOneWidget);
    expect(find.text('YOUR CAREER'), findsNothing);
    expect(find.text('Unfinished records'), findsNothing);
    expect(find.text('Department attention'), findsNothing);
    expect(find.text('Start my roadmap'), findsNothing);

    expect(find.text('Open Career Goals'), findsNothing);
  });
}
