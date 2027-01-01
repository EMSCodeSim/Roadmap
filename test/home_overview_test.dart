import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/models/career_path.dart';
import 'package:firepath/models/user_profile.dart';
import 'package:firepath/models/certification.dart';
import 'package:firepath/pages/career/quick_log_launcher.dart';
import 'package:firepath/pages/home/visual_home_page.dart';
import 'package:firepath/services/home_section_preferences_store.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/nav.dart';
import 'package:go_router/go_router.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/app_state.dart';
import 'package:firepath/state/department_inbox_controller.dart';
import 'package:firepath/widgets/public_safety_metric_tile.dart';

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
late Directory _testDocumentsDirectory;
String? _testFontFamily;

// Keep phone geometry tests offline. Load a system sans-serif fixture when
// available; fall back to Flutter's deterministic test font on other hosts.
Future<void> _loadTestFont() async {
  final paths = <String>[
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf',
    '/System/Library/Fonts/Supplemental/Arial.ttf',
    r'C:\Windows\Fonts\arial.ttf',
  ];
  for (final path in paths) {
    final file = File(path);
    if (!await file.exists()) continue;
    final loader = FontLoader('RoadmapTestSans')
      ..addFont(file.readAsBytes().then(ByteData.sublistView));
    await loader.load();
    _testFontFamily = 'RoadmapTestSans';
    break;
  }
}

ThemeData _homeTestTheme({bool dark = false}) => ThemeData(
  useMaterial3: true,
  fontFamily: _testFontFamily,
  colorScheme: dark ? const ColorScheme.dark(
    primary: DarkModeColors.darkPrimary, secondary: DarkModeColors.darkSecondary,
    surface: DarkModeColors.darkSurface, tertiary: DarkModeColors.darkTertiary,
  ) : const ColorScheme.light(
    primary: LightModeColors.lightPrimary, secondary: LightModeColors.lightSecondary,
    surface: LightModeColors.lightSurface, tertiary: LightModeColors.lightTertiary,
  ),
  textTheme: const TextTheme(
    titleLarge: TextStyle(fontSize: 22), titleMedium: TextStyle(fontSize: 16),
    titleSmall: TextStyle(fontSize: 14), bodySmall: TextStyle(fontSize: 12),
    labelSmall: TextStyle(fontSize: 11), labelLarge: TextStyle(fontSize: 14),
  ),
  textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(
    minimumSize: const Size(0, AppTouchTargets.minButtonHeight))),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadTestFont);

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
      for (final title in ['Career goal', 'Next best step', 'Needs attention']) {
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
      await tester.tap(find.text('Needs attention'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.scrollUntilVisible(find.text('Credentials'), 150,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)));
      expect(find.text('Credentials'), findsOneWidget);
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
      child: MaterialApp(theme: _homeTestTheme(), home: Scaffold(
        bottomNavigationBar: const SizedBox(height: 80),
        floatingActionButton: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: FloatingActionButton(key: const Key('test_home_fab'), onPressed: () {}, child: const Icon(Icons.add)),
        ),
        body: VisualHomePage(key: key, externalLauncher: (uri) async {
          opened.add(uri);
          return true;
        }),
      )),
    );

    await tester.pumpWidget(home(const ValueKey('default')));
    await tester.pump(const Duration(milliseconds: 400));
    // The default phone layout must put all four quick picks in two rows
    // ahead of the urgent summary without scrolling or colliding with the FAB.
    final tiles = links.keys.map((section) =>
      find.byKey(ValueKey('home_training_shortcut_${section.name}'))).toList();
    for (final tile in tiles) {
      expect(tile, findsOneWidget);
      final box = tester.getRect(tile);
      expect(box.width, greaterThanOrEqualTo(44));
      expect(box.height, greaterThanOrEqualTo(44));
      expect(box.bottom, lessThanOrEqualTo(764), reason: '$tile is below the phone viewport: $box');
      expect(tile.hitTestable(), findsOneWidget);
      expect(box.overlaps(tester.getRect(find.byKey(const Key('test_home_fab')))), isFalse, reason: '$tile overlaps the floating Quick Add: $box');
    }
    expect(tester.getTopLeft(tiles[0]).dy, tester.getTopLeft(tiles[1]).dy);
    expect(tester.getTopLeft(tiles[2]).dy, tester.getTopLeft(tiles[3]).dy);
    expect(tester.getTopLeft(tiles[2]).dy, greaterThan(tester.getTopLeft(tiles[0]).dy));
    expect(tester.getTopLeft(tiles[0]).dx, lessThan(tester.getTopLeft(tiles[1]).dx));
    expect(find.byKey(const ValueKey('home_career_true_true')), findsOneWidget);
    expect(find.byKey(const Key('home_today_training_pick')), findsOneWidget);
    expect(opened, isEmpty, reason: 'Recommendations must never launch a website automatically');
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
    expect(find.byKey(const Key('home_today_training_pick')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('personal recommendation follows the existing shortcut, profile, and saved preferences', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = AppState();
    await tester.runAsync(() async {
      await app.bootstrap();
      await app.completeOnboarding(
        profile: UserProfile.empty().copyWith(currentRoles: ['EMT'], careerPath: CareerPath.ems),
        certifications: [Certification.empty(id: 'bls-fixture').copyWith(name: 'BLS', doesNotExpire: true)],
      );
      await app.setPrimaryGoal('ems_paramedic');
    });
    final opened = <Uri>[];
    final marker = find.byKey(const Key('home_today_training_pick'));
    final ems = find.byKey(const ValueKey('home_training_shortcut_dailyQuiz'));
    Future<void> showHome(String session) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AppModeController()),
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider(create: (_) => DepartmentInboxController()),
        ],
        child: MaterialApp(key: ValueKey(session), theme: _homeTestTheme(),
          home: Scaffold(
            bottomNavigationBar: const SizedBox(height: 80),
            floatingActionButton: Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: FloatingActionButton(key: const Key('personal_home_fab'), onPressed: () {}, child: const Icon(Icons.add)),
            ),
            body: VisualHomePage(externalLauncher: (uri) async { opened.add(uri); return true; }),
          ),
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
    Finder scroll() => find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable));

    await showHome('personal-default');
    expect(find.text('Shift calendar'), findsOneWidget);
    expect(find.text('Career goal'), findsOneWidget);
    expect(find.text('Next best step'), findsOneWidget);
    expect(marker, findsOneWidget);
    expect(find.descendant(of: ems, matching: marker), findsOneWidget);
    expect(ems.hitTestable(), findsOneWidget);
    expect(tester.getRect(ems).overlaps(tester.getRect(find.byKey(const Key('personal_home_fab')))), isFalse);
    expect(opened, isEmpty);
    await tester.tap(ems);
    await tester.pump();
    expect(opened.single.toString(), 'https://emscodesim.com/quiz/');

    // Keep a deliberately reordered EMS shortcut in its new position.
    await tester.runAsync(() async {
      final store = HomeSectionPreferencesStore();
      final items = await store.load();
      final index = items.indexWhere((item) => item.type == HomeSectionType.dailyQuiz);
      final moved = items.removeAt(index);
      final attention = items.indexWhere((item) => item.type == HomeSectionType.needsAttention);
      items.insert(attention + 1, moved);
      expect(await store.save(items), isTrue);
    });
    await showHome('personal-reordered');
    await tester.scrollUntilVisible(ems, 130, scrollable: scroll());
    expect(find.descendant(of: ems, matching: marker), findsOneWidget);
    expect(marker, findsOneWidget);
    expect(opened.length, 1);

    // Hiding the personalized pick never resurrects that shortcut. Another
    // enabled tile can be suggested, and hiding all suppresses the suggestion.
    await tester.runAsync(() async {
      final store = HomeSectionPreferencesStore();
      final items = await store.load();
      expect(await store.save(items.map((item) =>
        item.type == HomeSectionType.dailyQuiz ? item.copyWith(visible: false) : item).toList()), isTrue);
    });
    await showHome('personal-hidden');
    final fire = find.byKey(const ValueKey('home_training_shortcut_fireDailyQuiz'));
    await tester.scrollUntilVisible(fire, 130, scrollable: scroll());
    expect(ems, findsNothing);
    expect(marker, findsOneWidget);
    expect(opened.length, 1);
    await tester.runAsync(() async {
      final store = HomeSectionPreferencesStore();
      final items = await store.load();
      expect(await store.save(items.map((item) =>
        item.type.trainingShortcutUri != null ? item.copyWith(visible: false) : item).toList()), isTrue);
    });
    await showHome('personal-all-hidden');
    await tester.scrollUntilVisible(find.text('Needs attention'), 130, scrollable: scroll());
    expect(find.text('Daily training'), findsNothing);
    expect(marker, findsNothing);
    expect(opened.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact Home remains scrollable and individually customizable at large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = AppState();
    await tester.runAsync(() async {
      await app.bootstrap();
      // Hide the goal while leaving next step enabled. All other preferences stay intact.
      final preferences = (await HomeSectionPreferencesStore().load()).map((item) =>
        item.type == HomeSectionType.goal ? item.copyWith(visible: false) : item).toList();
      expect(await HomeSectionPreferencesStore().save(preferences), isTrue);
    });
    final opened = <Uri>[];
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppModeController()),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider(create: (_) => DepartmentInboxController()),
      ],
      child: MaterialApp(theme: _homeTestTheme(dark: true),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)), child: child!),
        home: VisualHomePage(externalLauncher: (uri) async { opened.add(uri); return true; }),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Career goal'), findsNothing);
    final scroll = find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('Next best step'), 150, scrollable: scroll);
    expect(find.byKey(const ValueKey('home_career_false_true')), findsOneWidget);
    final mapping = find.byKey(const ValueKey('home_training_shortcut_districtMappingAcademy'));
    await tester.scrollUntilVisible(mapping, 160, scrollable: scroll);
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getSize(mapping).width, greaterThan(250));
    expect(find.byKey(const Key('home_today_training_pick')), findsOneWidget);
    await tester.tap(mapping);
    await tester.pump();
    expect(opened.single.toString(), 'https://fireopssim.com/district-mapping-academy.html');
    final header = find.text('Training ideas');
    await tester.scrollUntilVisible(header, 130, scrollable: scroll);
    await Scrollable.ensureVisible(tester.element(header), alignment: 0.4);
    await tester.pumpAndSettle();
    expect(header.hitTestable(), findsOneWidget);
    await tester.tap(header);
    await tester.pump();
    await tester.pumpAndSettle();
    final fireLibrary = find.byKey(const Key('home_training_ideas_fire'));
    await tester.scrollUntilVisible(fireLibrary, 130, scrollable: scroll);
    await Scrollable.ensureVisible(tester.element(fireLibrary), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(fireLibrary.hitTestable(), findsOneWidget);
    await tester.tap(fireLibrary);
    await tester.pump();
    expect(opened.last.toString(), 'https://fireopssim.com/roadmap/');
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact Start action uses canonical goal setup route when no goal exists', (tester) async {
    final app = AppState();
    await tester.runAsync(app.bootstrap);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (context, state) => const VisualHomePage()),
      GoRoute(path: AppRoutes.goalSetup, builder: (context, state) => const Scaffold(body: Text('Goal setup route'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppModeController()),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider(create: (_) => DepartmentInboxController()),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    final start = find.byKey(const Key('home_next_step_start'));
    await tester.scrollUntilVisible(start, 150);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.text('Goal setup route'), findsOneWidget);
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
