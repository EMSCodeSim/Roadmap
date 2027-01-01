import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/pages/career/quick_log_launcher.dart';
import 'package:firepath/pages/home/visual_home_page.dart';
import 'package:firepath/services/home_section_preferences_store.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/state/department_inbox_controller.dart';
import 'package:firepath/widgets/public_safety_metric_tile.dart';

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
late Directory _testDocumentsDirectory;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    _testDocumentsDirectory = await Directory.systemTemp.createTemp('roadmap-home-test-');
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    _pathProviderChannel.setMockMethodCallHandler((call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return _testDocumentsDirectory.path;
      }
      return null;
    });
  });

  tearDown(() async {
    _pathProviderChannel.setMockMethodCallHandler(null);
    if (await _testDocumentsDirectory.exists()) {
      await _testDocumentsDirectory.delete(recursive: true);
    }
  });

  testWidgets(
    'Home stays focused on daily priorities',
    (tester) async {
      final app = AppState();
      await tester.runAsync(app.bootstrap);
      final department = DepartmentInboxController();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppModeController>(
              create: (_) => AppModeController(),
            ),
            ChangeNotifierProvider<AppState>.value(value: app),
            ChangeNotifierProvider<DepartmentInboxController>.value(
              value: department,
            ),
          ],
          child: const MaterialApp(home: VisualHomePage()),
        ),
      );
      // Avoid waiting indefinitely for progress indicators and asynchronous sync.
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Text &&
              const {'Good night', 'Good morning', 'Good afternoon', 'Good evening'}
                  .contains(widget.data),
        ),
        findsOneWidget,
      );
      expect(find.text('Shift calendar'), findsOneWidget);
      for (final title in ['Career goal', 'Next best step', 'Needs attention', 'Credentials']) {
        await tester.scrollUntilVisible(
          find.text(title),
          150,
          scrollable: find.descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('YOUR CAREER'), findsNothing);
      expect(find.text('Add detailed career history'), findsNothing);
      expect(find.text('Unfinished records'), findsNothing);
      expect(find.text('Department attention'), findsNothing);
      expect(find.text('Open Career Goals'), findsNothing);
      expect(find.text('Quick actions'), findsNothing);
      expect(find.text('My Progress'), findsNothing);
      expect(find.text('My Goals'), findsNothing);
      expect(find.text('My Learning'), findsNothing);
      expect(find.text('My Achievements'), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets('Home opens each training shortcut and respects hidden preferences', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState();
    await tester.runAsync(app.bootstrap);
    final opened = <Uri>[];
    const links = {
      HomeSectionType.dailyQuiz: 'https://emscodesim.com/quiz/',
      HomeSectionType.fireDailyQuiz: 'https://fireopssim.com/daily-fire-quiz.html',
      HomeSectionType.hazmatDailyQuiz: 'https://fireopssim.com/daily-hazmat-quiz.html',
      HomeSectionType.districtMappingAcademy: 'https://fireopssim.com/district-mapping-academy.html',
    };
    Widget home(Key key) => MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppModeController()),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider(create: (_) => DepartmentInboxController()),
      ],
      child: MaterialApp(home: VisualHomePage(key: key, externalLauncher: (uri) async {
        opened.add(uri);
        return true;
      })),
    );

    await tester.pumpWidget(home(const ValueKey('default')));
    await tester.pump(const Duration(milliseconds: 400));
    for (final entry in links.entries) {
      final tile = find.byKey(ValueKey('home_training_shortcut_${entry.key.name}'));
      await tester.scrollUntilVisible(tile, 180, scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(tile);
      await tester.pump();
      expect(opened.last.toString(), entry.value);
    }
    expect(opened.length, 4);

    // Persist a hidden HazMat shortcut, then rebuild Home like a new session.
    await tester.runAsync(() async {
      final preferences = await HomeSectionPreferencesStore().load();
      expect(await HomeSectionPreferencesStore().save(preferences.map((item) =>
          item.type == HomeSectionType.hazmatDailyQuiz ? item.copyWith(visible: false) : item).toList()), isTrue);
    });
    await tester.pumpWidget(home(const ValueKey('customized')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final mapping = find.byKey(const ValueKey('home_training_shortcut_districtMappingAcademy'));
    await tester.scrollUntilVisible(mapping, 180, scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)));
    expect(mapping, findsOneWidget);
    expect(find.byKey(const ValueKey('home_training_shortcut_hazmatDailyQuiz')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Career Snapshot reflects a Quick Add save without refresh', (
    tester,
  ) async {
    final app = AppState();
    await tester.runAsync(() async {
      await app.bootstrap();
      final saved = await HomeSectionPreferencesStore().save(const [
        HomeSectionPreference(
          type: HomeSectionType.careerSnapshot,
          visible: true,
        ),
      ]);
      expect(saved, isTrue);
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AppModeController()),
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider(create: (_) => DepartmentInboxController()),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [
                Builder(
                  builder: (context) => IconButton(
                    tooltip: 'Quick Add',
                    icon: const Icon(Icons.add),
                    onPressed: () => QuickLogLauncher.open(context),
                  ),
                ),
              ],
            ),
            body: const VisualHomePage(),
          ),
        ),
      ),
    );

    final count = find.byWidgetPredicate(
      (widget) =>
          widget is PublicSafetyMetricTile && widget.label == 'This month',
    );
    String countText() => count.evaluate().isEmpty
        ? ''
        : tester.widget<PublicSafetyMetricTile>(count).value;

    Future<void> waitForCount(String expected) async {
      for (
        var attempt = 0;
        attempt < 30 && countText() != expected;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(countText(), expected);
    }

    await waitForCount('0');
    await tester.tap(find.byTooltip('Quick Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    final training = find.text('TRAINING');
    await tester.ensureVisible(training);
    await tester.tap(training);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    final drill = find.text('Crew drill');
    await tester.ensureVisible(drill);
    await tester.tap(drill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final duration = find.widgetWithText(TextField, 'Duration (minutes)');
    await tester.ensureVisible(duration);
    await tester.enterText(duration, '90');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    final save = find.text('Save Log');
    await tester.ensureVisible(save);
    await tester.tap(save);

    await waitForCount('1');
    expect(save, findsNothing);
    final hours = find.byWidgetPredicate(
      (widget) => widget is PublicSafetyMetricTile && widget.label == 'Hours',
    );
    expect(tester.widget<PublicSafetyMetricTile>(hours).value, '1.5');
    expect(tester.takeException(), isNull);
  });
}
