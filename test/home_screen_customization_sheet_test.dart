import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:firepath/models/home_section_preference.dart';
import 'package:firepath/services/home_section_preferences_store.dart';
import 'package:firepath/services/local_store.dart';
import 'package:firepath/widgets/home_screen_customization_sheet.dart';

void main() {
  test('new users start with the primary Home sections and all four shortcuts enabled', () {
    final visible = HomeSectionPreferencesStore.defaults
        .where((item) => item.visible)
        .map((item) => item.type)
        .toSet();

    expect(HomeSectionPreferencesStore.defaults.where((item) => item.visible).map((item) => item.type).toList(), [
      HomeSectionType.shiftCalendar, HomeSectionType.goal, HomeSectionType.nextStep,
      HomeSectionType.dailyQuiz, HomeSectionType.fireDailyQuiz, HomeSectionType.hazmatDailyQuiz,
      HomeSectionType.districtMappingAcademy, HomeSectionType.needsAttention, HomeSectionType.trainingIdeas,
    ]);
    expect(
      visible,
      {
        HomeSectionType.shiftCalendar,
        HomeSectionType.goal,
        HomeSectionType.nextStep,
        HomeSectionType.needsAttention,
        HomeSectionType.dailyQuiz,
        HomeSectionType.fireDailyQuiz,
        HomeSectionType.hazmatDailyQuiz,
        HomeSectionType.districtMappingAcademy,
        HomeSectionType.trainingIdeas,
      },
    );
    expect(
      HomeSectionPreferencesStore.defaults
          .where((item) => !item.visible)
          .map((item) => item.type)
          .toSet(),
      {
        HomeSectionType.careerSnapshot,
        HomeSectionType.jobSearch,
        HomeSectionType.department,
      },
    );
  });

  test('legacy visibility and order are preserved, with new shortcuts enabled', () async {
    final storage = _MemoryHomeLocalStore([
      {'type': 'trainingIdeas', 'visible': false},
      {'type': 'dailyQuiz', 'visible': false},
      {'type': 'goal', 'visible': true},
    ]);
    final store = HomeSectionPreferencesStore(store: storage);
    final items = await store.load();
    expect(items.take(7).map((item) => item.type), [
      HomeSectionType.shiftCalendar,
      HomeSectionType.trainingIdeas,
      HomeSectionType.dailyQuiz,
      HomeSectionType.fireDailyQuiz,
      HomeSectionType.hazmatDailyQuiz,
      HomeSectionType.districtMappingAcademy,
      HomeSectionType.goal,
    ]);
    expect(items.firstWhere((item) => item.type == HomeSectionType.dailyQuiz).visible, isFalse);
    for (final type in [
      HomeSectionType.fireDailyQuiz,
      HomeSectionType.hazmatDailyQuiz,
      HomeSectionType.districtMappingAcademy,
    ]) {
      expect(items.firstWhere((item) => item.type == type).visible, isTrue);
    }
    final updated = items.map((item) => item.type == HomeSectionType.hazmatDailyQuiz
        ? item.copyWith(visible: false)
        : item).toList();
    expect(await store.save(updated), isTrue);
    final reloaded = await store.load();
    expect(reloaded.map((item) => item.toJson()), updated.map((item) => item.toJson()));
  });

  test('only untouched previous default order migrates to compact default', () async {
    const oldOrder = [
      HomeSectionType.shiftCalendar, HomeSectionType.goal, HomeSectionType.nextStep,
      HomeSectionType.needsAttention, HomeSectionType.careerSnapshot, HomeSectionType.jobSearch,
      HomeSectionType.dailyQuiz, HomeSectionType.fireDailyQuiz, HomeSectionType.hazmatDailyQuiz,
      HomeSectionType.districtMappingAcademy, HomeSectionType.trainingIdeas, HomeSectionType.department,
    ];
    final defaults = {for (final item in HomeSectionPreferencesStore.defaults) item.type: item};
    final old = oldOrder.map((type) => defaults[type]!).toList();
    final storage = _MemoryHomeLocalStore(old.map((item) => item.toJson()).toList());
    final store = HomeSectionPreferencesStore(store: storage);
    final expected = HomeSectionPreferencesStore.defaults.map((item) => item.toJson());
    expect((await store.load()).map((item) => item.toJson()), expected);
    const introducedShortcuts = {HomeSectionType.fireDailyQuiz,
      HomeSectionType.hazmatDailyQuiz, HomeSectionType.districtMappingAcademy};
    for (final includesShift in [true, false]) {
      for (final includesShortcuts in [true, false]) {
        final historical = old.where((item) =>
          (includesShift || item.type != HomeSectionType.shiftCalendar) &&
          (includesShortcuts || !introducedShortcuts.contains(item.type))).toList();
        expect(await store.save(historical), isTrue);
        expect((await store.load()).map((item) => item.toJson()), expected);
      }
    }

    // Goal visibility and custom reordering are not overwritten.
    final customized = old.map((item) => item.type == HomeSectionType.goal
        ? item.copyWith(visible: false) : item).toList();
    final separate = customized.removeAt(2);
    customized.insert(5, separate);
    expect(await store.save(customized), isTrue);
    expect((await store.load()).map((item) => item.toJson()), customized.map((item) => item.toJson()));
  });

  testWidgets('four shortcuts have independent settings switches', (tester) async {
    final store = _FakeHomeSectionStore();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) {
        return TextButton(
          onPressed: () => showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            builder: (_) => HomeScreenCustomizationSheet(store: store),
          ),
          child: const Text('Open customization'),
        );
      })),
    ));
    await tester.tap(find.text('Open customization'));
    await tester.pumpAndSettle();
    final shortcuts = [
      HomeSectionType.dailyQuiz,
      HomeSectionType.fireDailyQuiz,
      HomeSectionType.hazmatDailyQuiz,
      HomeSectionType.districtMappingAcademy,
    ];
    for (final type in shortcuts) {
      final toggle = find.byKey(Key('home_section_toggle_${type.name}'));
      await tester.scrollUntilVisible(
        toggle,
        150,
        scrollable: find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.byType(Scrollable),
        ),
      );
      // Center the built switch in the list viewport; a lazily built row
      // can otherwise be underneath the modal's fixed heading.
      await Scrollable.ensureVisible(
        tester.element(toggle),
        alignment: 0.5,
        duration: Duration.zero,
      );
      await tester.pumpAndSettle();
      expect(toggle.hitTestable(), findsOneWidget);
      expect(tester.widget<Switch>(toggle).value, isTrue);
      if (type == HomeSectionType.fireDailyQuiz || type == HomeSectionType.districtMappingAcademy) {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, isFalse);
      }
    }
    await tester.tap(find.text('Save Home Screen'));
    await tester.pumpAndSettle();
    for (final type in shortcuts) {
      expect(store.saved!.firstWhere((item) => item.type == type).visible,
          type != HomeSectionType.fireDailyQuiz && type != HomeSectionType.districtMappingAcademy);
    }
  });

  testWidgets('users can choose and save visual Home sections', (tester) async {
    final store = _FakeHomeSectionStore();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeScreenCustomizationSheet(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Customize Home Screen'), findsOneWidget);
    expect(find.text('Shift calendar'), findsOneWidget);
    expect(find.text('Career goal'), findsOneWidget);
    expect(find.text('Next best step'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Needs attention'), 220,
      scrollable: find.descendant(of: find.byType(ReorderableListView), matching: find.byType(Scrollable)),
    );
    expect(find.text('Needs attention'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const Key('home_section_toggle_jobSearch')),
      250,
      scrollable: find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Job search findings'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('home_section_toggle_jobSearch')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Home Screen'));
    await tester.pumpAndSettle();

    expect(store.saved, isNotNull);
    expect(
      store.saved!
          .firstWhere((item) => item.type == HomeSectionType.jobSearch)
          .visible,
      isTrue,
    );
  });
}

class _MemoryHomeLocalStore extends LocalStore {
  _MemoryHomeLocalStore(this.items);
  List<Map<String, dynamic>> items;

  @override
  Future<List<Map<String, dynamic>>> loadJsonList(String key) async => items;

  @override
  Future<bool> saveJsonChecked(String key, Object value) async {
    items = (value as List).cast<Map<String, dynamic>>();
    return true;
  }
}

class _FakeHomeSectionStore extends HomeSectionPreferencesStore {
  List<HomeSectionPreference>? saved;

  @override
  Future<List<HomeSectionPreference>> load() async =>
      List<HomeSectionPreference>.from(HomeSectionPreferencesStore.defaults);

  @override
  Future<bool> save(List<HomeSectionPreference> preferences) async {
    saved = List<HomeSectionPreference>.from(preferences);
    return true;
  }
}
